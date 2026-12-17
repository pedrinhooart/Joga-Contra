import { beforeEach, describe, expect, it, vi } from 'vitest';

const SEGREDO = 'segredo-de-teste-com-mais-de-32-caracteres';
vi.mock('../src/config/env.js', () => ({
  env: { NODE_ENV: 'test', CORS_ORIGIN: '*', JWT_SECRET: 'segredo-de-teste-com-mais-de-32-caracteres', JWT_EXPIRES_IN: '1d' },
}));
vi.mock('../src/config/db.js', () => ({ pool: { execute: vi.fn() }, checkDatabase: vi.fn() }));
vi.mock('../src/services/push.js', () => ({ acordarFilaPush: vi.fn() }));

import jwt from 'jsonwebtoken';
import request from 'supertest';
import { createApp } from '../src/app.js';
import { pool } from '../src/config/db.js';
import { gerarComprovante } from '../src/services/comprovante-local.js';
import type { LocalGoogle } from '../src/services/google-places.js';

/**
 * Regras do local no anúncio, sem banco: o local só entra pelo comprovante do
 * Google Places (Place ID, nome, endereço e coordenadas assinados pela API).
 */
const app = createApp();
const USUARIO = '0b7e2f1a-1c2d-4e3f-8a9b-0c1d2e3f4a5b';
const TIME = 'a1111111-1111-4111-8111-111111111111';
const ANUNCIO = 'b1111111-1111-4111-8111-111111111111';
const token = jwt.sign({}, SEGREDO, { subject: USUARIO });
const LOCAL: LocalGoogle = {
  placeId: 'ChIJArenaManaus000000001', nome: 'Arena Manaus',
  endereco: 'Av. Djalma Batista, 100 - Chapada, Manaus - AM, 69050-010, Brasil', enderecoResumido: 'Av. Djalma Batista, 100',
  bairro: 'Chapada', cidade: 'Manaus', siglaEstado: 'AM', cep: '69050-010', latitude: -3.1, longitude: -60.02,
};
const CONSULTA = new Date(Date.now() - 60_000);

/** Linha do anúncio como o banco devolve (Google ou antiga, digitada). */
const linha = (extra: object = {}) => ({
  id_anuncio: ANUNCIO, id_time: TIME, nome_time: 'Teste FC', data_hora_inicio: new Date('2027-01-11T00:00:00Z'),
  sigla_estado: 'AM', cidade: 'Manaus', nome_local: 'Arena Manaus', endereco: LOCAL.endereco, cep: '69050-010',
  latitude: -3.1, longitude: -60.02, google_place_id: LOCAL.placeId, status: 'ativo', id_modalidade: 1, id_nivel_tecnico: 2,
  ...extra,
});
let anuncioNoBanco: Record<string, unknown>;
const escritas = () =>
  vi.mocked(pool.execute).mock.calls.map(([sql, params]) => ({ sql: String(sql), params: params as unknown[] }))
    .filter((c) => /^(INSERT|UPDATE)/.test(c.sql));

beforeEach(() => {
  anuncioNoBanco = linha();
  vi.mocked(pool.execute).mockReset();
  vi.mocked(pool.execute).mockImplementation((async (sql: string) => {
    if (sql.includes('codigos_recuperacao_senha')) {
      return [[{ status_conta: 'ativa', hash_senha: 'x', id_time: TIME, ultima_redefinicao: null }], []];
    }
    if (/^(INSERT|UPDATE)/.test(sql)) return [{ affectedRows: 1 }, []];
    if (sql.includes('FROM anuncios_partidas a')) return [[anuncioNoBanco], []];
    return [[], []];
  }) as never);
});

const jogo = { idModalidade: 1, idNivelTecnico: 2, duracaoMinutos: 90, dataHoraLocal: '2027-01-10T20:00' };
const publicar = (corpo: object) => request(app).post('/api/anuncios').set('Authorization', `Bearer ${token}`).send(corpo);
const editar = (corpo: object) => request(app).put(`/api/anuncios/${ANUNCIO}`).set('Authorization', `Bearer ${token}`).send(corpo);

describe('anúncio: local só do Google Places', () => {
  it.each([
    ['nome digitado', { nomeLocal: 'Campo do Zé' }],
    ['endereço livre', { endereco: 'Rua A, 10' }],
    ['coordenadas livres', { latitude: -3.1, longitude: -60 }],
    ['cidade e UF digitadas', { cidade: 'Manaus', siglaEstado: 'AM' }],
    ['Place ID solto (sem comprovante)', { googlePlaceId: LOCAL.placeId }],
  ])('publicar com %s é recusado (LOCAL_MANUAL)', async (_caso, manual) => {
    const r = await publicar({ ...jogo, comprovanteLocal: gerarComprovante(LOCAL, USUARIO, CONSULTA), ...manual });
    expect(r.status).toBe(400);
    expect(r.body.error.code).toBe('LOCAL_MANUAL');
    expect(escritas()).toEqual([]);
  });

  it('publicar sem estabelecimento selecionado é recusado (LOCAL_OBRIGATORIO)', async () => {
    const r = await publicar(jogo);
    expect(r.status).toBe(400);
    expect(r.body.error).toMatchObject({ code: 'LOCAL_OBRIGATORIO', message: 'Selecione o local da partida na pesquisa de estabelecimentos.' });
    expect(escritas()).toEqual([]);
  });

  it('comprovante forjado ou de outro capitão é recusado', async () => {
    const outro = gerarComprovante(LOCAL, '9f8e7d6c-5b4a-4321-8fed-cba987654321', CONSULTA);
    const [dados, assinatura] = gerarComprovante(LOCAL, USUARIO, CONSULTA).split('.');
    const forjado = `${Buffer.from(Buffer.from(dados, 'base64url').toString().replace('Arena Manaus', 'Local Inventado')).toString('base64url')}.${assinatura}`;
    for (const comprovanteLocal of [outro, forjado, 'texto-qualquer-com-mais-de-vinte.letras']) {
      const r = await publicar({ ...jogo, comprovanteLocal });
      expect(r.status).toBe(400);
      expect(r.body.error.code).toBe('LOCAL_INVALIDO');
    }
    expect(escritas()).toEqual([]);
  });

  it('publica com o local do comprovante: Place ID, CEP, coordenadas e fuso da UF do local', async () => {
    const r = await publicar({ ...jogo, comprovanteLocal: gerarComprovante(LOCAL, USUARIO, CONSULTA) });
    expect(r.status).toBe(201);
    const [insert] = escritas();
    const colunas = insert.sql.match(/\(([^)]+)\) VALUES/)![1].split(',').map((c) => c.trim());
    const gravado = Object.fromEntries(colunas.map((c, i) => [c, insert.params[i]]));
    expect(gravado).toMatchObject({
      id_time: TIME,
      nome_local: 'Arena Manaus',
      endereco: LOCAL.endereco,
      bairro: 'Chapada',
      cidade: 'Manaus',
      sigla_estado: 'AM',
      cep: '69050-010',
      latitude: -3.1,
      longitude: -60.02,
      google_place_id: LOCAL.placeId,
      data_local_google: CONSULTA.toISOString().slice(0, 23).replace('T', ' '),
      // 20h em Manaus (UTC-4) = 00h UTC do dia seguinte.
      data_hora_inicio: '2027-01-11 00:00:00.000',
    });
    expect(r.body.data).toMatchObject({ googlePlaceId: LOCAL.placeId, cep: '69050-010', latitude: -3.1, longitude: -60.02 });
  });

  it('editar sem comprovante mantém o local atual (inclusive o antigo, digitado)', async () => {
    anuncioNoBanco = linha({ google_place_id: null, cep: null, nome_local: 'Campo antigo', sigla_estado: 'SP', cidade: 'São Paulo' });
    const r = await editar({ ...jogo, descricao: 'Nova descrição' });
    expect(r.status).toBe(200);
    const [update] = escritas();
    expect(update.sql).not.toMatch(/nome_local|google_place_id|latitude|cidade/);
    // Horário pelo fuso da UF do local que já estava no anúncio (SP, UTC-3).
    expect(update.params).toContain('2027-01-10 23:00:00.000');
    expect(r.body.data).toMatchObject({ googlePlaceId: null, nomeLocal: 'Campo antigo' });
  });

  it('editar com novo comprovante troca o local inteiro', async () => {
    const r = await editar({ ...jogo, comprovanteLocal: gerarComprovante(LOCAL, USUARIO, CONSULTA) });
    expect(r.status).toBe(200);
    const [update] = escritas();
    for (const coluna of ['nome_local', 'endereco', 'cep', 'latitude', 'longitude', 'google_place_id', 'data_local_google', 'cidade', 'sigla_estado']) {
      expect(update.sql).toContain(`${coluna} = ?`);
    }
    expect(update.params).toContain(LOCAL.placeId);
  });

  it('editar com local digitado é recusado', async () => {
    const r = await editar({ ...jogo, nomeLocal: 'Outro nome' });
    expect(r.body.error.code).toBe('LOCAL_MANUAL');
    expect(escritas()).toEqual([]);
  });
});
