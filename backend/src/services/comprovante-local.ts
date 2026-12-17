import { createHmac, timingSafeEqual } from 'node:crypto';
import { z } from 'zod';
import { env } from '../config/env.js';
import { ApiError } from '../middlewares/error-handler.js';
import { FUSO_POR_UF } from './fuso.js';
import { PLACE_ID, type LocalGoogle } from './google-places.js';

/**
 * Comprovante do local: o Place Details (servidor) assina o estabelecimento que
 * conferiu e o app devolve a assinatura ao publicar o anúncio. Assim o local
 * gravado é exatamente o que veio do Google: nome, endereço e coordenadas não
 * podem ser digitados nem alterados no aparelho, e não existe local sem Place ID.
 *
 * Formato: base64url(JSON) + "." + base64url(HMAC-SHA256). Vale 24 h e só para
 * o usuário que fez a seleção. Não é segredo (o app já vê esses dados), só não
 * pode ser forjado.
 */

export const VALIDADE_COMPROVANTE_MS = 24 * 60 * 60_000;

const chave = () => createHmac('sha256', env.JWT_SECRET).update('joga-contra:comprovante-local-google:v1').digest();
const assinar = (dados: string) => createHmac('sha256', chave()).update(dados).digest('base64url');

const texto = (max: number) => z.string().trim().min(1).max(max);
const conteudo = z.object({
  v: z.literal(1),
  u: z.string().uuid(),
  em: z.number().int().positive(),
  l: z.object({
    placeId: z.string().regex(PLACE_ID),
    nome: texto(160),
    endereco: texto(255),
    enderecoResumido: texto(255).nullable(),
    bairro: texto(100).nullable(),
    cidade: texto(100),
    siglaEstado: z.string().refine((uf) => Boolean(FUSO_POR_UF[uf])),
    cep: z.string().regex(/^\d{5}-\d{3}$/).nullable(),
    latitude: z.number().min(-90).max(90),
    longitude: z.number().min(-180).max(180),
  }),
});

/** Local conferido e o momento em que os dados vieram do Google. */
export interface LocalComprovado extends LocalGoogle {
  dataConsulta: Date;
}

export function gerarComprovante(local: LocalGoogle, idUsuario: string, agora = new Date()) {
  const dados = Buffer.from(JSON.stringify({ v: 1, u: idUsuario, em: agora.getTime(), l: local })).toString('base64url');
  return `${dados}.${assinar(dados)}`;
}

const invalido = () =>
  new ApiError(400, 'Selecione novamente o local da partida na pesquisa de estabelecimentos.', 'LOCAL_INVALIDO');

/** Confere assinatura, validade e dono do comprovante e devolve o local. */
export function lerComprovante(comprovante: string, idUsuario: string, agora = new Date()): LocalComprovado {
  const [dados, assinatura, sobra] = String(comprovante).split('.');
  if (!dados || !assinatura || sobra !== undefined) throw invalido();
  const esperada = Buffer.from(assinar(dados));
  const recebida = Buffer.from(assinatura);
  if (esperada.length !== recebida.length || !timingSafeEqual(esperada, recebida)) throw invalido();
  let lido: z.infer<typeof conteudo>;
  try {
    lido = conteudo.parse(JSON.parse(Buffer.from(dados, 'base64url').toString('utf8')));
  } catch {
    throw invalido();
  }
  if (lido.u !== idUsuario) throw invalido();
  const idade = agora.getTime() - lido.em;
  if (idade > VALIDADE_COMPROVANTE_MS || idade < -60_000) {
    throw new ApiError(400, 'A seleção do local expirou. Pesquise e selecione o estabelecimento de novo.', 'LOCAL_EXPIRADO');
  }
  return { ...lido.l, dataConsulta: new Date(lido.em) };
}
