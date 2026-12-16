import { randomUUID } from 'node:crypto';
import express, { Router, type NextFunction, type Request, type Response } from 'express';
import rateLimit from 'express-rate-limit';
import { pool } from '../config/db.js';
import { env } from '../config/env.js';
import { meuTime, requireAuth } from '../middlewares/auth.js';
import { ApiError } from '../middlewares/error-handler.js';
import { atualizacaoTimeSchema } from '../schemas/api.js';
import { id } from '../schemas/common.js';
import { armazenamento, LIMITE_IMAGEM_BYTES, TIPOS_IMAGEM, tipoDaImagem } from '../services/armazenamento.js';
import { obterTime } from '../services/consultas.js';
import { consultar, dataIso, emTransacao } from '../services/helpers.js';

export const timesRouter = Router();
timesRouter.use(requireAuth);

const COLUNAS: Record<string, string> = {
  nome: 'nome',
  descricao: 'descricao',
  quantidadeJogadores: 'quantidade_jogadores',
  idCategoriaEtaria: 'id_categoria_etaria',
  idNivelTecnico: 'id_nivel_tecnico',
  cidade: 'cidade',
  siglaEstado: 'sigla_estado',
  telefoneContato: 'telefone_contato',
};

timesRouter.get('/:idTime', async (req, res) => {
  const idTime = id.parse(req.params.idTime);
  res.json({ data: await obterTime(pool, idTime, idTime === req.auth!.idTime) });
});

// Somente o capitão altera o próprio time.
timesRouter.patch('/:idTime', async (req, res) => {
  const idTime = id.parse(req.params.idTime);
  if (idTime !== meuTime(req)) throw new ApiError(403, 'Somente o capitão pode alterar este time.', 'FORBIDDEN');
  const { idsModalidades, ...campos } = atualizacaoTimeSchema.parse(req.body);

  const alterados = Object.entries(campos).filter(([, valor]) => valor !== undefined);
  if (!alterados.length && !idsModalidades) throw new ApiError(400, 'Informe ao menos um campo.', 'VALIDATION_ERROR');

  await emTransacao(async (db) => {
    if (alterados.length) {
      // As colunas vêm da lista fixa acima, nunca do corpo da requisição.
      await db.execute(
        `UPDATE times SET ${alterados.map(([campo]) => `${COLUNAS[campo]} = ?`).join(', ')} WHERE id_time = ?`,
        [...alterados.map(([, valor]) => valor as string | number), idTime],
      );
    }
    if (idsModalidades) {
      await db.execute('DELETE FROM times_modalidades WHERE id_time = ?', [idTime]);
      await db.execute(
        `INSERT INTO times_modalidades (id_time, id_modalidade) VALUES ${idsModalidades.map(() => '(?, ?)').join(', ')}`,
        idsModalidades.flatMap((modalidade) => [idTime, modalidade]),
      );
    }
  });

  res.json({ data: await obterTime(pool, idTime, true) });
});

// Foto (escudo) do time: corpo binário JPEG, PNG ou WebP de até 2 MB.
// Ordem segura: grava o arquivo novo, troca a referência no banco e só então
// apaga o antigo. Qualquer falha antes disso mantém a foto atual.
const imagemNoCorpo = express.raw({ type: Object.keys(TIPOS_IMAGEM), limit: LIMITE_IMAGEM_BYTES });
const limitarEnvios =
  env.NODE_ENV === 'test'
    ? (_req: Request, _res: Response, next: NextFunction) => next()
    : rateLimit({
        windowMs: 15 * 60_000,
        limit: 20,
        standardHeaders: true,
        legacyHeaders: false,
        message: { error: { code: 'RATE_LIMIT', message: 'Muitos envios. Aguarde alguns minutos.' } },
      });

timesRouter.put('/:idTime/escudo', limitarEnvios, imagemNoCorpo, async (req, res) => {
  const idTime = id.parse(req.params.idTime);
  if (idTime !== meuTime(req)) throw new ApiError(403, 'Somente o capitão pode alterar este time.', 'FORBIDDEN');
  if (!Buffer.isBuffer(req.body) || req.body.length === 0) {
    throw new ApiError(415, 'Envie uma imagem JPEG, PNG ou WebP.', 'UNSUPPORTED_MEDIA_TYPE');
  }
  const tipo = tipoDaImagem(req.body);
  if (!tipo) throw new ApiError(400, 'O arquivo enviado não é uma imagem JPEG, PNG ou WebP válida.', 'VALIDATION_ERROR');

  const [atual] = await consultar(pool, 'SELECT url_escudo FROM times WHERE id_time = ?', [idTime]);
  const endereco = await armazenamento.salvar('escudos', `${idTime}-${randomUUID()}.${TIPOS_IMAGEM[tipo]}`, req.body);
  try {
    await pool.execute('UPDATE times SET url_escudo = ? WHERE id_time = ?', [endereco, idTime]);
  } catch (erro) {
    await armazenamento.remover(endereco).catch(() => {});
    throw erro;
  }
  // O escudo antigo fica guardado se aparece no histórico de alguma partida concluída.
  const [noHistorico] = atual?.url_escudo
    ? await consultar(
        pool,
        'SELECT 1 FROM partidas WHERE url_escudo_anunciante = ? OR url_escudo_adversario = ? LIMIT 1',
        [atual.url_escudo, atual.url_escudo],
      )
    : [];
  if (atual?.url_escudo && !noHistorico) {
    await armazenamento.remover(atual.url_escudo).catch((e) => console.warn('Escudo antigo não removido:', e?.code));
  }
  res.json({ data: await obterTime(pool, idTime, true) });
});


/**
 * Avaliações recebidas (mais recentes primeiro), com o nome do time avaliador
 * no dia do jogo. `nota`: estrelas (nas antigas, média dos critérios).
 */
timesRouter.get('/:idTime/avaliacoes', async (req, res) => {
  const idTime = id.parse(req.params.idTime);
  const linhas = await consultar(
    pool,
    `SELECT v.nota, v.comentario, v.data_criacao, t.id_time, t.sigla_estado, t.cidade,
            COALESCE(IF(p.id_time_anunciante = v.id_time_avaliador, p.nome_time_anunciante, p.nome_time_adversario), t.nome) AS nome,
            IF(COALESCE(p.nome_time_anunciante, p.nome_time_adversario) IS NULL, t.sigla,
               IF(p.id_time_anunciante = v.id_time_avaliador, p.sigla_time_anunciante, p.sigla_time_adversario)) AS sigla,
            IF(COALESCE(p.nome_time_anunciante, p.nome_time_adversario) IS NULL, t.url_escudo,
               IF(p.id_time_anunciante = v.id_time_avaliador, p.url_escudo_anunciante, p.url_escudo_adversario)) AS url_escudo
       FROM vis_notas_avaliacoes v
       JOIN partidas p ON p.id_partida = v.id_partida
       JOIN times t ON t.id_time = v.id_time_avaliador
      WHERE v.id_time_avaliado = ? AND v.nota IS NOT NULL
      ORDER BY v.data_criacao DESC
      LIMIT 50`,
    [idTime],
  );
  res.json({
    data: linhas.map((r) => {
      const nota = Math.round(Number(r.nota) * 10) / 10;
      return {
        nota,
        notaMedia: nota, // nome anterior, mantido para versões antigas do app
        comentario: r.comentario,
        dataAvaliacao: dataIso(r.data_criacao),
        timeAvaliador: {
          idTime: r.id_time,
          nome: r.nome,
          sigla: r.sigla,
          urlEscudo: r.url_escudo,
          cidade: r.cidade,
          siglaEstado: r.sigla_estado,
        },
      };
    }),
  });
});

/**
 * Reputação: média das estrelas recebidas e quantidade de avaliações. Só conta
 * avaliações registradas com nota; sem nenhuma, a média é null ("Sem
 * avaliações"), nunca uma nota automática.
 */
timesRouter.get('/:idTime/reputacao', async (req, res) => {
  const idTime = id.parse(req.params.idTime);
  const [time] = await consultar(pool, 'SELECT media_avaliacao, total_avaliacoes FROM vis_estatisticas_times WHERE id_time = ?', [idTime]);
  if (!time) throw new ApiError(404, 'Time não encontrado.', 'NOT_FOUND');
  const faixas = await consultar(
    pool,
    `SELECT ROUND(nota) AS estrelas, COUNT(*) AS total FROM vis_notas_avaliacoes
      WHERE id_time_avaliado = ? AND nota IS NOT NULL GROUP BY ROUND(nota)`,
    [idTime],
  );
  const distribuicao = Object.fromEntries([1, 2, 3, 4, 5].map((e) => [e, 0]));
  for (const f of faixas) distribuicao[Number(f.estrelas)] = Number(f.total);
  res.json({
    data: {
      idTime,
      mediaAvaliacao: time.media_avaliacao == null ? null : Number(time.media_avaliacao),
      totalAvaliacoes: Number(time.total_avaliacoes),
      distribuicao,
    },
  });
});
