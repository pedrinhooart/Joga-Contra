import { beforeEach, describe, expect, it, vi } from 'vitest';

const { env, query } = vi.hoisted(() => ({
  env: { ROTINAS_PRESERVAR_ATE: undefined as Date | undefined, GOOGLE_PLACES_DIAS_COORDENADAS: 30 },
  query: vi.fn(),
}));
vi.mock('../src/config/env.js', () => ({ env }));
vi.mock('../src/config/db.js', () => ({ pool: { query } }));
vi.mock('../src/services/push.js', () => ({ acordarFilaPush: vi.fn() }));

import { executarRotinas, expurgarCoordenadasGoogle } from '../src/services/rotinas.js';

const CORTE = new Date('2026-11-05T14:00:00.000Z');
const chamadas = () => query.mock.calls.map(([sql]) => sql as string).filter((sql) => sql.startsWith('CALL'));

function preservados(anuncios: number) {
  query.mockImplementation(async (sql: string) => (sql.startsWith('CALL') ? [[]] : [[{ anuncios }]]));
}

describe('proteção das rotinas', () => {
  beforeEach(() => {
    query.mockReset();
    vi.spyOn(console, 'warn').mockImplementation(() => {});
    env.ROTINAS_PRESERVAR_ATE = CORTE;
  });

  it('expira anúncios quando nenhum registro preservado seria alterado', async () => {
    preservados(0);
    await executarRotinas();
    expect(chamadas()).toEqual(['CALL proc_expirar_anuncios()']);
  });

  it('suspende a expiração quando atingiria um anúncio preservado', async () => {
    preservados(1);
    await executarRotinas();
    expect(chamadas()).toEqual([]);
  });

  it('não marca partidas: o encerramento é do serviço próprio (pela duração)', async () => {
    preservados(0);
    await executarRotinas();
    expect(chamadas().some((sql) => sql.includes('partidas'))).toBe(false);
  });

  it('sem data de corte funciona sem consulta prévia', async () => {
    env.ROTINAS_PRESERVAR_ATE = undefined;
    preservados(9);
    await executarRotinas();
    expect(query).toHaveBeenCalledTimes(1);
    expect(chamadas()).toHaveLength(1);
  });
});

describe('retenção das coordenadas do Google (termos: até 30 dias)', () => {
  const AGORA = new Date('2026-12-16T12:00:00.000Z');
  const updates = () => query.mock.calls.filter(([sql]) => String(sql).startsWith('UPDATE'));

  beforeEach(() => {
    query.mockReset();
    query.mockResolvedValue([{ affectedRows: 2 }]);
    vi.spyOn(console, 'log').mockImplementation(() => {});
    env.ROTINAS_PRESERVAR_ATE = undefined;
    env.GOOGLE_PLACES_DIAS_COORDENADAS = 30;
  });

  it('apaga só latitude e longitude dos locais do Google com mais de 30 dias, em anúncios e partidas', async () => {
    expect(await expurgarCoordenadasGoogle(AGORA)).toBe(4);
    const [anuncios, partidas] = updates();
    expect(anuncios[0]).toMatch(/^UPDATE anuncios_partidas SET latitude = NULL, longitude = NULL, data_atualizacao = data_atualizacao WHERE/);
    expect(partidas[0]).toMatch(/^UPDATE partidas SET latitude = NULL, longitude = NULL, data_atualizacao = data_atualizacao WHERE/);
    for (const [sql, params] of [anuncios, partidas]) {
      // Só locais do Google (local antigo, digitado, não tem data_local_google).
      expect(sql).toContain('data_local_google IS NOT NULL AND data_local_google < ?');
      expect(sql).not.toMatch(/google_place_id\s*=|nome_local|endereco|cep/);
      expect(params).toEqual([new Date('2026-11-16T12:00:00.000Z')]);
    }
  });

  it('respeita o prazo configurado e os registros preservados', async () => {
    env.GOOGLE_PLACES_DIAS_COORDENADAS = 7;
    env.ROTINAS_PRESERVAR_ATE = CORTE;
    await expurgarCoordenadasGoogle(AGORA);
    for (const [sql, params] of updates()) {
      expect(sql).toContain('AND data_criacao > ?');
      expect(params).toEqual([new Date('2026-12-09T12:00:00.000Z'), CORTE]);
    }
  });

  it('não chama procedimentos nem mexe em outras tabelas', async () => {
    await expurgarCoordenadasGoogle(AGORA);
    expect(query).toHaveBeenCalledTimes(2);
    expect(chamadas()).toEqual([]);
  });
});
