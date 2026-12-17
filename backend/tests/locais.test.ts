import { beforeEach, describe, expect, it, vi } from 'vitest';

const SEGREDO = 'segredo-de-teste-com-mais-de-32-caracteres';
vi.mock('../src/config/env.js', () => ({
  env: { NODE_ENV: 'test', CORS_ORIGIN: '*', JWT_SECRET: 'segredo-de-teste-com-mais-de-32-caracteres', JWT_EXPIRES_IN: '1d' },
}));
vi.mock('../src/config/db.js', () => ({ pool: { execute: vi.fn() }, checkDatabase: vi.fn() }));
vi.mock('../src/services/google-places.js', async (original) => ({
  ...(await original<typeof import('../src/services/google-places.js')>()),
  googlePlaces: { sugestoes: vi.fn(), pesquisar: vi.fn(), proximos: vi.fn(), detalhes: vi.fn() },
}));

import jwt from 'jsonwebtoken';
import request from 'supertest';
import { createApp } from '../src/app.js';
import { pool } from '../src/config/db.js';
import { ApiError } from '../src/middlewares/error-handler.js';
import { lerComprovante } from '../src/services/comprovante-local.js';
import { googlePlaces, type LocalGoogle } from '../src/services/google-places.js';

const app = createApp();
const USUARIO = '0b7e2f1a-1c2d-4e3f-8a9b-0c1d2e3f4a5b';
const SESSAO = '6f1c2d3e-4a5b-4c6d-8e7f-001122334455';
const token = jwt.sign({}, SEGREDO, { subject: USUARIO });
const g = vi.mocked(googlePlaces);
const LOCAL: LocalGoogle = {
  placeId: 'ChIJArenaSocietyCascavel01', nome: 'Arena Society Cascavel',
  endereco: 'R. Paraná, 2000 - Centro, Cascavel - PR, 85810-010, Brasil', enderecoResumido: 'R. Paraná, 2000 - Centro',
  bairro: 'Centro', cidade: 'Cascavel', siglaEstado: 'PR', cep: '85810-010', latitude: -24.955789, longitude: -53.455211,
};
const get = (caminho: string) => request(app).get(`/api/locais${caminho}`).set('Authorization', `Bearer ${token}`);

beforeEach(() => {
  vi.mocked(pool.execute).mockReset();
  // Sessão válida: conta ativa com time.
  vi.mocked(pool.execute).mockResolvedValue([[{ status_conta: 'ativa', hash_senha: 'x', id_time: 'a1111111-1111-4111-8111-111111111111', ultima_redefinicao: null }], []] as never);
  for (const fn of Object.values(g)) vi.mocked(fn).mockReset();
});

describe('rotas de locais (Google Places)', () => {
  it.each(['/sugestoes?texto=arena&sessao=' + SESSAO, '/pesquisa?texto=arena', '/proximos?lat=-24.9&lng=-53.4', '/detalhes/ChIJArenaSocietyCascavel01'])(
    '%s exige login',
    async (caminho) => {
      expect((await request(app).get(`/api/locais${caminho}`)).status).toBe(401);
    },
  );

  it('a rota antiga (OpenStreetMap por cidade) não existe mais', async () => {
    expect((await get('?uf=PR&cidade=Cascavel')).status).toBe(404);
  });

  it('sugestões: repassa texto, sessão e origem e devolve a atribuição do Google', async () => {
    g.sugestoes.mockResolvedValue([{ placeId: LOCAL.placeId, nome: LOCAL.nome, enderecoResumido: null, cidade: 'Cascavel', siglaEstado: 'PR', distanciaMetros: 120, esportivo: true }]);
    const r = await get(`/sugestoes?texto=${encodeURIComponent('  arena   society ')}&sessao=${SESSAO}&lat=-24.95&lng=-53.45`);
    expect(r.status).toBe(200);
    expect(g.sugestoes).toHaveBeenCalledWith('arena society', SESSAO, { latitude: -24.95, longitude: -53.45 });
    expect(r.body.data).toMatchObject({ atribuicao: 'Google Maps', resultados: [{ placeId: LOCAL.placeId, distanciaMetros: 120 }] });
  });

  it.each([
    ['menos de 3 letras', `/sugestoes?texto=ab&sessao=${SESSAO}`],
    ['sem sessão', '/sugestoes?texto=arena'],
    ['sessão fora do formato', '/sugestoes?texto=arena&sessao=123'],
    ['só latitude', `/sugestoes?texto=arena&sessao=${SESSAO}&lat=-24.9`],
    ['latitude fora da faixa', '/pesquisa?texto=arena&lat=-99&lng=-53'],
    ['texto longo demais', `/pesquisa?texto=${'a'.repeat(121)}`],
    ['perto de mim sem localização', '/proximos'],
    ['Place ID inválido', '/detalhes/abc'],
  ])('rejeita %s sem consultar o Google', async (_caso, caminho) => {
    const r = await get(caminho);
    expect(r.status).toBe(400);
    expect(r.body.error.code).toBe('VALIDATION_ERROR');
    for (const fn of Object.values(g)) expect(fn).not.toHaveBeenCalled();
  });

  it('pesquisa sem localização não manda origem; devolve a região quando houver', async () => {
    g.pesquisar.mockResolvedValue({ resultados: [], regiao: 'Cascavel - PR, Brasil' });
    const r = await get('/pesquisa?texto=Cascavel');
    expect(g.pesquisar).toHaveBeenCalledWith('Cascavel', undefined);
    expect(r.body.data).toEqual({ resultados: [], regiao: 'Cascavel - PR, Brasil', atribuicao: 'Google Maps' });
  });

  it('perto de mim usa a localização enviada (só quando o capitão pede)', async () => {
    g.proximos.mockResolvedValue([]);
    await get('/proximos?lat=-24.95&lng=-53.45').expect(200);
    expect(g.proximos).toHaveBeenCalledWith({ latitude: -24.95, longitude: -53.45 });
  });

  it('detalhes devolvem o local conferido e um comprovante só deste capitão', async () => {
    g.detalhes.mockResolvedValue(LOCAL);
    const r = await get(`/detalhes/${LOCAL.placeId}?sessao=${SESSAO}`);
    expect(r.status).toBe(200);
    expect(g.detalhes).toHaveBeenCalledWith(LOCAL.placeId, SESSAO);
    expect(r.body.data.local).toEqual(LOCAL);
    expect(lerComprovante(r.body.data.comprovante, USUARIO)).toMatchObject({ ...LOCAL });
    expect(() => lerComprovante(r.body.data.comprovante, '9f8e7d6c-5b4a-4321-8fed-cba987654321')).toThrow();
  });

  it.each([
    [503, 'GOOGLE_PLACES_INDISPONIVEL'],
    [503, 'GOOGLE_PLACES_DESATIVADO'],
    [503, 'GOOGLE_PLACES_LIMITE'],
    [422, 'LOCAL_INVALIDO'],
    [404, 'LOCAL_NAO_ENCONTRADO'],
  ])('erro do Google chega ao app com status %i e código %s', async (status, code) => {
    g.detalhes.mockRejectedValue(new ApiError(status, 'mensagem para o usuário', code));
    const r = await get(`/detalhes/${LOCAL.placeId}`);
    expect(r.status).toBe(status);
    expect(r.body.error).toEqual({ code, message: 'mensagem para o usuário' });
  });
});
