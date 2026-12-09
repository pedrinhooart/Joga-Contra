import 'dotenv/config';
import mysql from 'mysql2/promise';

// Somente leitura: mede a fila de push (envios_push) sem ler conteúdo, token
// ou conta. Tempos:
//   fila    = data_criacao → data_inicio_processamento (espera até a fila pegar)
//   firebase = data_inicio_processamento → data_conclusao (envio e resposta)
//   total   = data_criacao → data_conclusao (evento confirmado → Firebase aceitou)
// Uso: npm run push:latencia [-- --horas=24 --limite-ms=5000]
const argumento = (nome: string, padrao: number) => {
  const valor = process.argv.find((a) => a.startsWith(`--${nome}=`))?.split('=')[1];
  const n = Number(valor);
  return Number.isFinite(n) && n > 0 ? n : padrao;
};
const HORAS = argumento('horas', 24);
const LIMITE_MS = argumento('limite-ms', Number(process.env.PUSH_ALERTA_ATRASO_MS ?? 5000));

const conexao = {
  host: process.env.DB_HOST ?? '127.0.0.1',
  port: Number(process.env.DB_PORT ?? 3306),
  user: process.env.DB_USER ?? '',
  password: process.env.DB_PASSWORD ?? '',
  database: process.env.DB_NAME ?? '',
};

const percentil = (ordenados: number[], p: number) =>
  ordenados.length ? ordenados[Math.min(ordenados.length - 1, Math.ceil((p / 100) * ordenados.length) - 1)] : null;

async function main() {
  const db = await mysql.createConnection(conexao);
  try {
    await db.query('SET SESSION TRANSACTION READ ONLY');
    const [situacao] = await db.execute<any[]>(
      `SELECT status, COALESCE(ultimo_erro, '') AS motivo, COUNT(*) AS envios
         FROM envios_push WHERE data_criacao >= NOW(3) - INTERVAL ? HOUR
        GROUP BY status, motivo ORDER BY envios DESC`,
      [HORAS],
    );
    console.log(`Envios das últimas ${HORAS} h por situação:`);
    console.table(situacao);

    const [linhas] = await db.execute<any[]>(
      `SELECT n.tipo, e.tentativas,
              TIMESTAMPDIFF(MICROSECOND, e.data_criacao, e.data_inicio_processamento) DIV 1000 AS fila_ms,
              TIMESTAMPDIFF(MICROSECOND, e.data_inicio_processamento, e.data_conclusao) DIV 1000 AS firebase_ms,
              TIMESTAMPDIFF(MICROSECOND, e.data_criacao, e.data_conclusao) DIV 1000 AS total_ms
         FROM envios_push e JOIN notificacoes n ON n.id_notificacao = e.id_notificacao
        WHERE e.status = 'enviado' AND e.data_inicio_processamento IS NOT NULL
          AND e.data_criacao >= NOW(3) - INTERVAL ? HOUR`,
      [HORAS],
    );
    if (!linhas.length) {
      console.log('Nenhum envio concluído com medição no período.');
      return;
    }
    const porTipo = new Map<string, any[]>();
    for (const l of linhas) porTipo.set(l.tipo, [...(porTipo.get(l.tipo) ?? []), l]);
    porTipo.set('(todos)', linhas);
    const resumo = [...porTipo].map(([tipo, ls]) => {
      const total = ls.map((l) => Number(l.total_ms)).sort((a, b) => a - b);
      const fila = ls.map((l) => Number(l.fila_ms)).sort((a, b) => a - b);
      return {
        tipo,
        envios: ls.length,
        fila_p50_ms: percentil(fila, 50),
        total_p50_ms: percentil(total, 50),
        total_p95_ms: percentil(total, 95),
        total_max_ms: total.at(-1),
        atrasados: total.filter((t) => t > LIMITE_MS).length,
        com_retentativa: ls.filter((l) => Number(l.tentativas) > 1).length,
      };
    });
    console.log(`Evento → Firebase (atrasado = acima de ${LIMITE_MS} ms):`);
    console.table(resumo);
  } finally {
    await db.end();
  }
}

main().catch((erro) => {
  console.error('Falha ao medir a fila de push:', erro instanceof Error ? erro.message : erro);
  process.exitCode = 1;
});
