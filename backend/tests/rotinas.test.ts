import { beforeEach, describe, expect, it, vi } from 'vitest';

const { env, query } = vi.hoisted(() => ({
  env: { ROTINAS_PRESERVAR_ATE: undefined as Date | undefined },
  query: vi.fn(),
}));
vi.mock('../src/config/env.js', () => ({ env }));
vi.mock('../src/config/db.js', () => ({ pool: { query } }));
vi.mock('../src/services/push.js', () => ({ acordarFilaPush: vi.fn() }));

import { executarRotinas } from '../src/services/rotinas.js';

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
