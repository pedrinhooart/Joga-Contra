import { describe, expect, it, vi } from 'vitest';

vi.mock('../src/config/env.js', () => ({ env: { HORAS_PARTIDA_REALIZADA: 3 } }));
vi.mock('../src/config/db.js', () => ({ pool: {} }));
vi.mock('../src/services/push.js', () => ({ acordarFilaPush: vi.fn() }));

import { fimPrevisto, minutosSemDuracao } from '../src/services/encerramento.js';
import { horarioLocal } from '../src/services/fuso.js';

/** Instante UTC de uma data/hora local de São Paulo (UTC-3, sem horário de verão). */
const deSaoPaulo = (local: string) => new Date(`${local}:00-03:00`);
const fimLocal = (inicioLocal: string, minutos: number, uf = 'SP') =>
  horarioLocal(fimPrevisto(deSaoPaulo(inicioLocal), minutos), uf);

describe('encerramento: fim previsto = início + duração', () => {
  it('21:00 + 30 min = 21:30', () => {
    expect(fimLocal('2026-12-20T21:00', 30)).toBe('2026-12-20T21:30:00');
  });
  it('21:00 + 60 min = 22:00 (exemplo do anúncio de 20/12/2026)', () => {
    expect(fimLocal('2026-12-20T21:00', 60)).toBe('2026-12-20T22:00:00');
  });
  it('23:30 + 90 min = 01:00 do dia seguinte', () => {
    expect(fimLocal('2026-12-20T23:30', 90)).toBe('2026-12-21T01:00:00');
  });
  it('vira o mês e o ano', () => {
    expect(fimLocal('2026-11-30T23:00', 120)).toBe('2026-12-01T01:00:00');
    expect(fimLocal('2026-12-31T23:30', 60)).toBe('2027-01-01T00:30:00');
  });
  it('usa a duração cadastrada, não um valor fixo', () => {
    const inicio = deSaoPaulo('2026-12-20T21:00');
    expect([15, 45, 75, 600].map((m) => (fimPrevisto(inicio, m).getTime() - inicio.getTime()) / 60_000)).toEqual([15, 45, 75, 600]);
  });
  it('mesmo instante em qualquer fuso; o horário local é o da UF da partida', () => {
    const fim = fimPrevisto(new Date('2026-12-21T00:00:00Z'), 60); // 21:00 em SP = 20:00 em Manaus
    expect(fim.toISOString()).toBe('2026-12-21T01:00:00.000Z');
    expect(horarioLocal(fim, 'SP')).toBe('2026-12-20T22:00:00');
    expect(horarioLocal(fim, 'AM')).toBe('2026-12-20T21:00:00');
  });
  it('partidas antigas sem duração: prazo de HORAS_PARTIDA_REALIZADA', () => {
    expect(minutosSemDuracao()).toBe(180);
  });
});
