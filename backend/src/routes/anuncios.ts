import { Router } from 'express';
import { pool } from '../config/db.js';
import { meuTime, requireAuth } from '../middlewares/auth.js';
import { ApiError } from '../middlewares/error-handler.js';
import {
  anuncioSchema,
  CAMPOS_LOCAL_MANUAL,
  filtroAnunciosSchema,
  inicioDoAnuncio,
  statusAnuncioSchema,
  type DadosAnuncio,
} from '../schemas/api.js';
import { lerComprovante, type LocalComprovado } from '../services/comprovante-local.js';
import { sqlHorarioLocal } from '../services/fuso.js';
import { id } from '../schemas/common.js';
import {
  listarSolicitacoesDoAnuncio,
  obterAnuncio,
  obterAnuncioProprio,
  SELECT_ANUNCIO,
} from '../services/consultas.js';
import { consultar, dataSql, escaparLike, limiteSql, marcadores, uuid } from '../services/helpers.js';
import { mapearAnuncio } from '../services/mapeadores.js';

export const anunciosRouter = Router();
anunciosRouter.use(requireAuth);


/**
 * Busca de adversários: somente anúncios disponíveis de outros times.
 * Faixa etária e nível técnico são filtros independentes.
 */
anunciosRouter.get('/', async (req, res) => {
  const f = filtroAnunciosSchema.parse(req.query);
  const condicoes = ['a.id_time <> ?'];
  const params: unknown[] = [meuTime(req)];
  const filtrar = (condicao: string, ...valores: unknown[]) => {
    condicoes.push(condicao);
    params.push(...valores);
  };

  if (f.texto) {
    filtrar(
      "CONCAT_WS(' ', a.nome_time, a.cidade, a.bairro, a.nome_local) LIKE ?",
      `%${escaparLike(f.texto)}%`,
    );
  }
  if (f.pertoDoMeuTime) {
    // Sempre a cidade e a UF atuais do time no banco (nunca as do aparelho,
    // de um cache ou de outra conta). Time sem cidade: nenhum jogo, em vez de
    // jogos de qualquer lugar.
    const [time] = await consultar(pool, 'SELECT cidade, sigla_estado FROM times WHERE id_time = ?', [meuTime(req)]);
    const cidade = String(time?.cidade ?? '').trim();
    if (!cidade || !time?.sigla_estado) {
      res.json({ data: [], meta: { pagina: f.pagina, limite: f.limite, semCidade: true } });
      return;
    }
    filtrar('a.cidade = ? AND a.sigla_estado = ?', cidade, time.sigla_estado);
  } else {
    // Cidade inteira e com a UF (homônimos: Toledo/PR × Toledo/MG). A collation
    // da coluna (utf8mb4_0900_ai_ci) ignora acentos e maiúsculas.
    if (f.cidade) filtrar('a.cidade = ?', f.cidade);
    if (f.siglaEstado) filtrar('a.sigla_estado = ?', f.siglaEstado);
  }
  if (f.idModalidade) filtrar('a.id_modalidade = ?', f.idModalidade);
  if (f.idCategoriaEtaria) filtrar('a.id_categoria_etaria = ?', f.idCategoriaEtaria);
  if (f.idNivelTecnico) filtrar('a.id_nivel_tecnico = ?', f.idNivelTecnico);
  // Data e horário são os locais da partida (UF do anúncio), como o capitão vê,
  // e não os do aparelho de quem busca.
  const inicioLocal = sqlHorarioLocal('a.data_hora_inicio', 'a.sigla_estado');
  if (f.data) filtrar(`DATE(${inicioLocal}) = ?`, f.data);
  if (f.horario) filtrar(`TIME(${inicioLocal}) >= ?`, `${f.horario}:00`);

  const linhas = await consultar(
    pool,
    `SELECT a.* FROM vis_anuncios_disponiveis a
      WHERE ${condicoes.join(' AND ')}
      ORDER BY a.data_hora_inicio
      ${limiteSql(f.pagina, f.limite)}`,
    params,
  );
  res.json({ data: linhas.map(mapearAnuncio), meta: { pagina: f.pagina, limite: f.limite } });
});

anunciosRouter.get('/meus', async (req, res) => {
  const linhas = await consultar(
    pool,
    `${SELECT_ANUNCIO}
      WHERE a.id_time = ? AND a.data_exclusao IS NULL
      ORDER BY a.data_hora_inicio DESC`,
    [meuTime(req)],
  );
  res.json({ data: linhas.map(mapearAnuncio) });
});

anunciosRouter.get('/:idAnuncio', async (req, res) => {
  res.json({ data: mapearAnuncio(await obterAnuncio(pool, id.parse(req.params.idAnuncio))) });
});

// O capitão dono analisa quem solicitou o confronto.
anunciosRouter.get('/:idAnuncio/solicitacoes', async (req, res) => {
  const idAnuncio = id.parse(req.params.idAnuncio);
  const idTime = meuTime(req);
  await obterAnuncioProprio(pool, idAnuncio, idTime);
  res.json({ data: await listarSolicitacoesDoAnuncio(pool, idAnuncio, idTime) });
});

/** Recusa o local digitado (apps antigos): o local só vem do Google Places, pelo comprovante. */
function lerAnuncio(corpo: unknown): DadosAnuncio {
  if (corpo && typeof corpo === 'object' && CAMPOS_LOCAL_MANUAL.some((campo) => campo in corpo)) {
    throw new ApiError(
      400,
      'O local da partida deve ser escolhido na pesquisa de estabelecimentos do Google. Atualize o aplicativo, se necessário.',
      'LOCAL_MANUAL',
    );
  }
  return anuncioSchema.parse(corpo);
}

/** Dados do jogo (sem o local), na ordem de COLUNAS_JOGO. */
const COLUNAS_JOGO = [
  'id_modalidade', 'id_categoria_etaria', 'id_nivel_tecnico', 'id_mando_campo', 'quantidade_jogadores',
  'data_hora_inicio', 'duracao_minutos', 'valor_aluguel_por_time', 'descricao',
];
const valoresJogo = (a: DadosAnuncio, inicio: Date) => [
  a.idModalidade, a.idCategoriaEtaria, a.idNivelTecnico, a.idMandoCampo, a.quantidadeJogadores,
  dataSql(inicio), a.duracaoMinutos, a.valorAluguelPorTime, a.descricao,
];

/** Local conferido no Google Places, na ordem de COLUNAS_LOCAL. */
const COLUNAS_LOCAL = [
  'cidade', 'sigla_estado', 'bairro', 'nome_local', 'endereco', 'cep', 'latitude', 'longitude',
  'google_place_id', 'data_local_google',
];
const valoresLocal = (l: LocalComprovado) => [
  l.cidade, l.siglaEstado, l.bairro, l.nome, l.endereco, l.cep, l.latitude, l.longitude,
  l.placeId, dataSql(l.dataConsulta),
];

// O anúncio sempre pertence ao time do capitão logado e o local sempre é um
// estabelecimento conferido no Google Places (Place ID obrigatório).
anunciosRouter.post('/', async (req, res) => {
  const dados = lerAnuncio(req.body);
  if (!dados.comprovanteLocal) {
    throw new ApiError(400, 'Selecione o local da partida na pesquisa de estabelecimentos.', 'LOCAL_OBRIGATORIO');
  }
  const local = lerComprovante(dados.comprovanteLocal, req.auth!.idUsuario);
  const colunas = ['id_anuncio', 'id_time', ...COLUNAS_JOGO, ...COLUNAS_LOCAL];
  const idAnuncio = uuid();
  await pool.execute(
    `INSERT INTO anuncios_partidas (${colunas.join(', ')}) VALUES (${marcadores(colunas.length)})`,
    [idAnuncio, meuTime(req), ...valoresJogo(dados, inicioDoAnuncio(dados, local.siglaEstado)), ...valoresLocal(local)],
  );
  res.status(201).json({ data: mapearAnuncio(await obterAnuncio(pool, idAnuncio)) });
});

// Sem comprovanteLocal o local atual é mantido (inclusive o de anúncios antigos,
// sem Place ID). Com ele, o local é trocado pelo estabelecimento conferido.
anunciosRouter.put('/:idAnuncio', async (req, res) => {
  const idAnuncio = id.parse(req.params.idAnuncio);
  const dados = lerAnuncio(req.body);
  const atual = await obterAnuncioProprio(pool, idAnuncio, meuTime(req));
  const local = dados.comprovanteLocal ? lerComprovante(dados.comprovanteLocal, req.auth!.idUsuario) : null;
  const colunas = [...COLUNAS_JOGO, ...(local ? COLUNAS_LOCAL : [])];
  const valores = [
    ...valoresJogo(dados, inicioDoAnuncio(dados, local?.siglaEstado ?? atual.sigla_estado)),
    ...(local ? valoresLocal(local) : []),
  ];
  await pool.execute(
    `UPDATE anuncios_partidas SET ${colunas.map((c) => `${c} = ?`).join(', ')} WHERE id_anuncio = ?`,
    [...valores, idAnuncio],
  );
  res.json({ data: mapearAnuncio(await obterAnuncio(pool, idAnuncio)) });
});

anunciosRouter.patch('/:idAnuncio/status', async (req, res) => {
  const idAnuncio = id.parse(req.params.idAnuncio);
  const { status } = statusAnuncioSchema.parse(req.body);
  await obterAnuncioProprio(pool, idAnuncio, meuTime(req));
  await pool.execute('UPDATE anuncios_partidas SET status = ? WHERE id_anuncio = ?', [status, idAnuncio]);
  res.json({ data: mapearAnuncio(await obterAnuncio(pool, idAnuncio)) });
});

// Exclusão lógica: encerra as solicitações pendentes e notifica (procedimento do banco).
anunciosRouter.delete('/:idAnuncio', async (req, res) => {
  const idAnuncio = id.parse(req.params.idAnuncio);
  await obterAnuncioProprio(pool, idAnuncio, meuTime(req));
  await pool.execute('CALL proc_excluir_anuncio(?, ?)', [idAnuncio, req.auth!.idUsuario]);
  res.status(204).end();
});
