import { Router } from 'express';
import { pool } from '../config/db.js';
import { meuTime, requireAuth } from '../middlewares/auth.js';
import { ApiError } from '../middlewares/error-handler.js';
import { avaliacaoSchema, cancelamentoPartidaSchema } from '../schemas/api.js';
import { id, paginacao } from '../schemas/common.js';
import {
  listarAvaliacoesPendentes,
  listarHistorico,
  listarPartidas,
  obterPartida,
  proximaPartida,
} from '../services/consultas.js';
import { consultar, dataIso, emTransacao, limiteSql, repetirEmImpasse, uuid } from '../services/helpers.js';

export const partidasRouter = Router();
partidasRouter.use(requireAuth);

partidasRouter.get('/minhas', async (req, res) => {
  const { pagina, limite } = paginacao.parse(req.query);
  res.json({
    data: await listarPartidas(pool, meuTime(req), limiteSql(pagina, limite)),
    meta: { pagina, limite },
  });
});

partidasRouter.get('/proxima', async (req, res) => {
  res.json({ data: await proximaPartida(pool, meuTime(req)) });
});

/** Partidas concluídas do meu time (com a situação da avaliação de cada uma). */
partidasRouter.get('/historico', async (req, res) => {
  const { pagina, limite } = paginacao.parse(req.query);
  res.json({
    data: await listarHistorico(pool, meuTime(req), limiteSql(pagina, limite)),
    meta: { pagina, limite },
  });
});

/** Concluídas que o meu time ainda não avaliou. */
partidasRouter.get('/avaliacoes/pendentes', async (req, res) => {
  res.json({ data: await listarAvaliacoesPendentes(pool, meuTime(req)) });
});

partidasRouter.get('/:idPartida', async (req, res) => {
  res.json({ data: await obterPartida(pool, id.parse(req.params.idPartida), meuTime(req)) });
});

partidasRouter.patch('/:idPartida/cancelar', async (req, res) => {
  const idPartida = id.parse(req.params.idPartida);
  const { motivo, reabrirAnuncio } = cancelamentoPartidaSchema.parse(req.body ?? {});
  const idTime = meuTime(req);
  await obterPartida(pool, idPartida, idTime);
  // O procedimento cancela, reabre o anúncio quando permitido (antes do início,
  // não excluído, sem outra partida ativa) e avisa os dois capitães, numa
  // transação. Cancelar de novo: 409, sem mudar nada nem duplicar avisos.
  const [conjuntos] = (await repetirEmImpasse(() =>
    pool.query('CALL proc_cancelar_partida(?, ?, ?, ?)', [idPartida, req.auth!.idUsuario, motivo, reabrirAnuncio]),
  )) as any;
  const anuncioReaberto = Boolean(conjuntos?.[0]?.[0]?.anuncio_reaberto);
  res.json({ data: await obterPartida(pool, idPartida, idTime), meta: { anuncioReaberto } });
});

/** Avaliações da partida (as duas, quando houver). Só os dois times têm acesso. */
partidasRouter.get('/:idPartida/avaliacoes', async (req, res) => {
  const idPartida = id.parse(req.params.idPartida);
  const idTime = meuTime(req);
  const partida = await obterPartida(pool, idPartida, idTime);
  const times = { [partida.timeAnunciante.idTime]: partida.timeAnunciante, [partida.timeAdversario.idTime]: partida.timeAdversario };
  const linhas = await consultar(
    pool,
    `SELECT id_avaliacao, id_time_avaliador, id_time_avaliado, nota, comentario, data_criacao
       FROM vis_notas_avaliacoes WHERE id_partida = ? ORDER BY data_criacao`,
    [idPartida],
  );
  res.json({ data: linhas.map((r) => mapearAvaliacao(r, times, idTime)) });
});

const mapearAvaliacao = (r: any, times: Record<string, unknown>, idTime: string) => ({
  idAvaliacao: r.id_avaliacao,
  nota: r.nota == null ? null : Math.round(Number(r.nota) * 10) / 10,
  comentario: r.comentario,
  dataAvaliacao: dataIso(r.data_criacao),
  timeAvaliador: times[r.id_time_avaliador],
  timeAvaliado: times[r.id_time_avaliado],
  doMeuTime: r.id_time_avaliador === idTime,
});

/**
 * Avaliação da equipe adversária, por estrelas (1 a 5) e comentário opcional.
 * Quem avalia é sempre o capitão autenticado, pelo time dele; o time avaliado
 * é o adversário daquela partida, calculado aqui (nunca vem do app). Uma por
 * time e partida: a UNIQUE do banco barra a segunda, inclusive simultânea, e
 * nada é sobrescrito. O gatilho confere de novo partida realizada, os dois
 * times e o capitão. Critérios (`notas`) são opcionais; versões antigas do app
 * que só mandam critérios têm a nota geral calculada pela média.
 */
partidasRouter.post('/:idPartida/avaliacoes', async (req, res) => {
  const idPartida = id.parse(req.params.idPartida);
  const entrada = avaliacaoSchema.parse(req.body ?? {});
  const idTime = meuTime(req);
  const partida = await obterPartida(pool, idPartida, idTime); // 404 para quem não jogou

  if (partida.status === 'cancelada') {
    throw new ApiError(409, 'Partida cancelada não pode ser avaliada.', 'BUSINESS_RULE');
  }
  if (partida.status !== 'realizada') {
    throw new ApiError(409, 'A avaliação abre quando a partida for concluída.', 'BUSINESS_RULE');
  }
  const idTimeAvaliado =
    partida.timeAnunciante.idTime === idTime ? partida.timeAdversario.idTime : partida.timeAnunciante.idTime;
  if (entrada.idTimeAvaliado && entrada.idTimeAvaliado !== idTimeAvaliado) {
    throw new ApiError(400, 'Você só pode avaliar a equipe adversária desta partida.', 'VALIDATION_ERROR');
  }
  if (partida.avaliadaPeloMeuTime) {
    throw new ApiError(409, 'Seu time já avaliou esta partida.', 'CONFLICT');
  }

  const notas = entrada.notas ?? [];
  if (notas.length) {
    const criterios = await consultar(pool, 'SELECT id_criterio FROM criterios_avaliacao WHERE ativo = TRUE');
    const informados = new Set(notas.map((n) => n.idCriterio));
    if (informados.size !== notas.length || criterios.some((c) => !informados.has(c.id_criterio))) {
      throw new ApiError(400, 'Avalie cada critério uma vez.', 'VALIDATION_ERROR');
    }
  }
  const notaGeral = entrada.nota ?? Math.round(notas.reduce((t, n) => t + n.nota, 0) / notas.length);

  const idAvaliacao = uuid();
  await emTransacao(async (db) => {
    await db.execute(
      `INSERT INTO avaliacoes (id_avaliacao, id_partida, id_time_avaliador, id_time_avaliado,
                               id_usuario_avaliador, nota, comentario)
       VALUES (?, ?, ?, ?, ?, ?, ?)`,
      [idAvaliacao, idPartida, idTime, idTimeAvaliado, req.auth!.idUsuario, notaGeral, entrada.comentario],
    );
    if (notas.length) {
      await db.execute(
        `INSERT INTO notas_avaliacao (id_avaliacao, id_criterio, nota)
         VALUES ${notas.map(() => '(?, ?, ?)').join(', ')}`,
        notas.flatMap((n) => [idAvaliacao, n.idCriterio, n.nota]),
      );
    }
  });
  const [criada] = await consultar(
    pool,
    'SELECT id_avaliacao, id_time_avaliador, id_time_avaliado, nota, comentario, data_criacao FROM vis_notas_avaliacoes WHERE id_avaliacao = ?',
    [idAvaliacao],
  );
  const times = { [partida.timeAnunciante.idTime]: partida.timeAnunciante, [partida.timeAdversario.idTime]: partida.timeAdversario };
  res.status(201).json({ data: mapearAvaliacao(criada, times, idTime) });
});
