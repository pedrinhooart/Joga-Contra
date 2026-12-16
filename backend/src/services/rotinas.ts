import type { RowDataPacket } from 'mysql2';
import { pool } from '../config/db.js';
import { acordarFilaPush } from './push.js';
import { env } from '../config/env.js';

const UMA_HORA_MS = 60 * 60_000;

/**
 * Quantos anúncios anteriores a ROTINAS_PRESERVAR_ATE a expiração alteraria agora.
 * O procedimento do banco é global e não aceita filtro, por isso a proteção é aqui.
 * (O encerramento das partidas, em services/encerramento.ts, filtra os
 * registros preservados na própria consulta e não precisa ser suspenso.)
 */
export async function registrosPreservadosAfetados() {
  const corte = env.ROTINAS_PRESERVAR_ATE;
  if (!corte) return { anuncios: 0 };
  const [linhas] = await pool.query<RowDataPacket[]>(
    `SELECT COUNT(*) AS anuncios FROM anuncios_partidas
      WHERE status IN ('ativo', 'pausado') AND data_exclusao IS NULL
        AND data_hora_inicio <= UTC_TIMESTAMP(3) AND data_criacao <= ?`,
    [corte],
  );
  return { anuncios: Number(linhas[0].anuncios) };
}

/** Expira anúncios vencidos, sem tocar nos registros preservados. */
export async function executarRotinas() {
  const { anuncios } = await registrosPreservadosAfetados();
  if (anuncios > 0) {
    console.warn(`Expiração de anúncios suspensa: alteraria ${anuncios} registro(s) preservado(s).`);
    return;
  }
  await pool.query('CALL proc_expirar_anuncios()');
  // Anúncios expirados avisam os desafiantes: push na hora.
  void acordarFilaPush();
}

/** Agenda as rotinas: ao iniciar e a cada hora. Falhas só são registradas. */
export function agendarRotinas() {
  const rodar = () =>
    executarRotinas().catch((erro) => console.error('Falha nas rotinas agendadas:', erro?.code ?? erro?.message));
  rodar();
  return setInterval(rodar, UMA_HORA_MS);
}
