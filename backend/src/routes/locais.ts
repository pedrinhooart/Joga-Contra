import { Router, type Request, type RequestHandler } from 'express';
import rateLimit from 'express-rate-limit';
import { z } from 'zod';
import { env } from '../config/env.js';
import { requireAuth } from '../middlewares/auth.js';
import { gerarComprovante } from '../services/comprovante-local.js';
import { googlePlaces, PLACE_ID, type Coordenadas } from '../services/google-places.js';

/**
 * Pesquisa do local da partida no Google Places (New). Não existe cadastro de
 * local à mão: o anúncio só aceita um estabelecimento conferido em /detalhes.
 * Texto pesquisado e coordenadas vão na query string, que o log de acesso não grava.
 */
export const locaisRouter = Router();
locaisRouter.use(requireAuth);

/** Atribuição exigida pelo Google ao mostrar resultados do Places. */
const ATRIBUICAO = 'Google Maps';

// Limite por capitão (não por IP): protege a cota e o custo do Google.
const limitar = (limit: number, mensagem: string) =>
  rateLimit({
    windowMs: 15 * 60_000,
    limit,
    keyGenerator: (req: Request) => `usuario:${req.auth!.idUsuario}`,
    standardHeaders: true,
    legacyHeaders: false,
    message: { error: { code: 'RATE_LIMIT', message: mensagem } },
  });
const semLimite: RequestHandler = (_req, _res, next) => next();
const limiteSugestoes = env.NODE_ENV === 'test' ? semLimite : limitar(300, 'Muitas pesquisas de locais. Aguarde alguns minutos.');
const limiteConsultas = env.NODE_ENV === 'test' ? semLimite : limitar(90, 'Muitas pesquisas de locais. Aguarde alguns minutos.');

const textoPesquisa = z.string().trim().min(3, 'Digite pelo menos 3 letras.').max(120).transform((v) => v.replace(/\s+/g, ' '));
/** Token de sessão do autocompletar: UUID gerado pelo app a cada pesquisa. */
const sessao = z.string().regex(/^[0-9a-fA-F-]{36}$/);
const latitude = z.coerce.number().min(-90).max(90);
const longitude = z.coerce.number().min(-180).max(180);
const origemOpcional = z
  .object({ lat: latitude.optional(), lng: longitude.optional() })
  .refine((o) => (o.lat === undefined) === (o.lng === undefined), 'Informe lat e lng juntas.')
  .transform((o): Coordenadas | undefined => (o.lat === undefined ? undefined : { latitude: o.lat, longitude: o.lng! }));

// lat/lng (opcionais) são lidas à parte por origemDe.
const sugestoesSchema = z.object({ texto: textoPesquisa, sessao });
const pesquisaSchema = z.object({ texto: textoPesquisa });
const proximosSchema = z.object({ lat: latitude, lng: longitude });
const detalhesSchema = z.object({ sessao: sessao.optional() });

const origemDe = (q: unknown) => origemOpcional.parse(q);

/** Sugestões enquanto o capitão digita (o app espera ~400 ms entre teclas e pede a partir de 3 letras). */
locaisRouter.get('/sugestoes', limiteSugestoes, async (req, res) => {
  const { texto, sessao: token } = sugestoesSchema.parse(req.query);
  const resultados = await googlePlaces.sugestoes(texto, token, origemDe(req.query));
  res.json({ data: { resultados, atribuicao: ATRIBUICAO } });
});

/** Pesquisa por nome, endereço, cidade ou região. */
locaisRouter.get('/pesquisa', limiteConsultas, async (req, res) => {
  const { texto } = pesquisaSchema.parse(req.query);
  const { resultados, regiao } = await googlePlaces.pesquisar(texto, origemDe(req.query));
  res.json({ data: { resultados, regiao, atribuicao: ATRIBUICAO } });
});

/** Estabelecimentos esportivos perto da localização atual (só quando o capitão pede). */
locaisRouter.get('/proximos', limiteConsultas, async (req, res) => {
  const { lat, lng } = proximosSchema.parse(req.query);
  const resultados = await googlePlaces.proximos({ latitude: lat, longitude: lng });
  res.json({ data: { resultados, atribuicao: ATRIBUICAO } });
});

/**
 * Confere o estabelecimento escolhido (Place Details) e devolve o local com o
 * comprovante que o anúncio exige. Encerra a sessão do autocompletar.
 */
locaisRouter.get('/detalhes/:placeId', limiteConsultas, async (req, res) => {
  const placeId = z.string().regex(PLACE_ID).parse(req.params.placeId);
  const { sessao: token } = detalhesSchema.parse(req.query);
  const local = await googlePlaces.detalhes(placeId, token);
  res.json({ data: { local, comprovante: gerarComprovante(local, req.auth!.idUsuario), atribuicao: ATRIBUICAO } });
});
