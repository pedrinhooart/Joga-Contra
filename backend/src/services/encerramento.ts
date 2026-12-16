import type { RowDataPacket } from 'mysql2';
import { env } from '../config/env.js';
import { pool } from '../config/db.js';
import { consultar, dataSql, marcadores, repetirEmImpasse } from './helpers.js';
import { acordarFilaPush } from './push.js';

/**
 * Encerramento automático das partidas confirmadas (status 'realizada', exibido
 * como "Concluído").
 *
 * Fim previsto = início + duração combinada. As datas são instantes UTC, então
 * a virada de dia, mês, ano ou horário de verão não precisa de tratamento à
 * parte: 23:30 + 90 min = 01:00 do dia seguinte no horário local da partida.
 *
 * Sem timers por partida: a cada minuto a API procura no banco as confirmadas
 * cujo fim previsto já passou e chama `proc_concluir_partida` para cada uma.
 * O procedimento bloqueia a partida, confere de novo o status e o horário,
 * marca realizada, grava o histórico dos times e avisa os dois capitães, numa
 * transação. Por isso reiniciar a API não perde partidas (as vencidas durante a
 * parada são encerradas na primeira passada), vários servidores podem rodar
 * juntos, e uma partida cancelada ou já concluída nunca é tocada de novo.
 *
 * Partidas sem duração (anúncios anteriores à duração obrigatória): o fim é
 * HORAS_PARTIDA_REALIZADA depois do início (regra antiga, só para elas).
 */

/** Fim previsto da partida (instante UTC). */
export function fimPrevisto(inicio: Date, duracaoMinutos: number): Date {
  return new Date(inicio.getTime() + duracaoMinutos * 60_000);
}

/** Minutos considerados para partidas sem duração cadastrada. */
export const minutosSemDuracao = () => env.HORAS_PARTIDA_REALIZADA * 60;

/** Duração efetiva em SQL (partida, anúncio ou o prazo das antigas). `p` e `a` são os aliases. */
export const DURACAO_SQL = 'COALESCE(p.duracao_minutos, a.duracao_minutos, ?)';

/** Encerra uma partida, se ainda couber. Devolve true se esta chamada a encerrou. */
async function concluirPartida(idPartida: string, agora: Date): Promise<boolean> {
  return repetirEmImpasse(async () => {
    const db = await pool.getConnection();
    try {
      await db.query('CALL proc_concluir_partida(?, ?, ?, @jc_concluida)', [idPartida, dataSql(agora), minutosSemDuracao()]);
      const [[r]] = await db.query<RowDataPacket[]>('SELECT @jc_concluida AS concluida');
      return Number(r.concluida) === 1;
    } finally {
      db.release();
    }
  });
}

/**
 * Procura e encerra as partidas vencidas. `agora` é injetável (testes);
 * `apenasPartidas` restringe às partidas dadas (testes, sem tocar em outras).
 * Partidas anteriores a ROTINAS_PRESERVAR_ATE não são tocadas (homologação).
 */
export async function processarEncerramentos(opcoes: { agora?: Date; apenasPartidas?: string[] } = {}) {
  const agora = opcoes.agora ?? new Date();
  const params: unknown[] = [dataSql(agora), minutosSemDuracao(), dataSql(agora)];
  const filtros: string[] = [];
  if (env.ROTINAS_PRESERVAR_ATE) {
    filtros.push('AND p.data_criacao > ?');
    params.push(dataSql(env.ROTINAS_PRESERVAR_ATE));
  }
  if (opcoes.apenasPartidas) {
    if (opcoes.apenasPartidas.length === 0) return { concluidas: 0 };
    filtros.push(`AND p.id_partida IN (${marcadores(opcoes.apenasPartidas.length)})`);
    params.push(...opcoes.apenasPartidas);
  }
  // O índice (status, data_hora_inicio) limita às confirmadas já iniciadas.
  const vencidas = await consultar(
    pool,
    `SELECT p.id_partida
       FROM partidas p
       JOIN anuncios_partidas a ON a.id_anuncio = p.id_anuncio
      WHERE p.status = 'confirmada' AND p.data_hora_inicio <= ?
        AND p.data_hora_inicio + INTERVAL ${DURACAO_SQL} MINUTE <= ? ${filtros.join(' ')}
      ORDER BY p.data_hora_inicio
      LIMIT 500`,
    params,
  );
  let concluidas = 0;
  for (const { id_partida } of vencidas) {
    try {
      if (await concluirPartida(id_partida, agora)) concluidas++;
    } catch (erro: any) {
      // Falha pontual: a partida continua confirmada e a próxima passada tenta de novo.
      console.error(`Encerramento: partida não tratada (${erro?.code ?? 'erro'}).`);
    }
  }
  // Os avisos "Partida concluída!" saem por push na hora.
  if (concluidas > 0) void acordarFilaPush();
  return { concluidas };
}

/** Verifica as partidas vencidas a cada minuto (o estado fica no banco, não aqui). */
export function agendarEncerramentos(intervaloMs = 60_000) {
  let ocupado = false;
  const rodar = async () => {
    if (ocupado) return;
    ocupado = true;
    try {
      const { concluidas } = await processarEncerramentos();
      if (concluidas) console.log(`Encerramento automático: ${concluidas} partida(s) concluída(s).`);
    } catch (erro: any) {
      console.error(`Encerramento: verificação falhou (${erro?.code ?? 'erro'}).`);
    } finally {
      ocupado = false;
    }
  };
  void rodar();
  return setInterval(rodar, intervaloMs);
}
