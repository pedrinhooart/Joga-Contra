import type { ResultSetHeader, RowDataPacket } from 'mysql2';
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

/**
 * Termos do Google: coordenadas do Places ficam gravadas por no máximo 30 dias.
 * Apaga latitude e longitude dos locais do Google consultados há mais de
 * GOOGLE_PLACES_DIAS_COORDENADAS dias. Place ID, nome, endereço, cidade e CEP
 * ficam ("Abrir no Google Maps" segue funcionando pelo Place ID). Locais
 * antigos, digitados (sem Place ID), e os registros preservados não mudam.
 */
export async function expurgarCoordenadasGoogle(agora = new Date()) {
  const limite = new Date(agora.getTime() - env.GOOGLE_PLACES_DIAS_COORDENADAS * 24 * UMA_HORA_MS);
  const corte = env.ROTINAS_PRESERVAR_ATE;
  const filtro = 'data_local_google IS NOT NULL AND data_local_google < ? AND latitude IS NOT NULL'
    + (corte ? ' AND data_criacao > ?' : '');
  let total = 0;
  for (const tabela of ['anuncios_partidas', 'partidas']) {
    // data_atualizacao = data_atualizacao: a retenção não conta como edição.
    const [r] = await pool.query<ResultSetHeader>(
      `UPDATE ${tabela} SET latitude = NULL, longitude = NULL, data_atualizacao = data_atualizacao WHERE ${filtro}`,
      corte ? [limite, corte] : [limite],
    );
    total += r.affectedRows;
  }
  if (total) console.log(`Retenção do Google Places: coordenadas apagadas em ${total} registro(s).`);
  return total;
}

/** Agenda as rotinas: ao iniciar e a cada hora. Falhas só são registradas. */
export function agendarRotinas() {
  const rodar = () => {
    executarRotinas().catch((erro) => console.error('Falha nas rotinas agendadas:', erro?.code ?? erro?.message));
    expurgarCoordenadasGoogle().catch((erro) =>
      console.error('Falha na retenção das coordenadas do Google:', erro?.code ?? erro?.message));
  };
  rodar();
  return setInterval(rodar, UMA_HORA_MS);
}
