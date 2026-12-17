import { describe, expect, it, vi } from 'vitest';

vi.mock('../src/config/env.js', () => ({ env: { NODE_ENV: 'test', JWT_SECRET: 'segredo-de-teste-com-mais-de-32-caracteres' } }));

import { gerarComprovante, lerComprovante, VALIDADE_COMPROVANTE_MS } from '../src/services/comprovante-local.js';
import type { LocalGoogle } from '../src/services/google-places.js';

const USUARIO = '0b7e2f1a-1c2d-4e3f-8a9b-0c1d2e3f4a5b';
const OUTRO = '9f8e7d6c-5b4a-4321-8fed-cba987654321';
const AGORA = new Date('2026-12-16T15:00:00.000Z');
const LOCAL: LocalGoogle = {
  placeId: 'ChIJArenaSocietyCascavel01',
  nome: 'Arena Society Cascavel',
  endereco: 'R. Paraná, 2000 - Centro, Cascavel - PR, 85810-010, Brasil',
  enderecoResumido: 'R. Paraná, 2000 - Centro, Cascavel',
  bairro: 'Centro',
  cidade: 'Cascavel',
  siglaEstado: 'PR',
  cep: '85810-010',
  latitude: -24.955789,
  longitude: -53.455211,
};

const codigo = (fn: () => unknown) => {
  try {
    fn();
  } catch (e: any) {
    return e.code;
  }
  return 'ACEITO';
};

describe('comprovante do local (Google Places)', () => {
  it('devolve exatamente o local conferido e o momento da consulta', () => {
    const c = gerarComprovante(LOCAL, USUARIO, AGORA);
    expect(c).toMatch(/^[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+$/);
    expect(lerComprovante(c, USUARIO, new Date(AGORA.getTime() + 60_000))).toEqual({ ...LOCAL, dataConsulta: AGORA });
  });

  it('local alterado no aparelho (nome, coordenadas ou Place ID) é recusado', () => {
    const [dados, assinatura] = gerarComprovante(LOCAL, USUARIO, AGORA).split('.');
    const conteudo = JSON.parse(Buffer.from(dados, 'base64url').toString());
    for (const mudanca of [{ nome: 'Local digitado' }, { latitude: -10 }, { placeId: 'ChIJOutroLugarQualquer001' }]) {
      const adulterado = Buffer.from(JSON.stringify({ ...conteudo, l: { ...conteudo.l, ...mudanca } })).toString('base64url');
      expect(codigo(() => lerComprovante(`${adulterado}.${assinatura}`, USUARIO, AGORA))).toBe('LOCAL_INVALIDO');
    }
  });

  it('comprovante de outro capitão não vale', () => {
    expect(codigo(() => lerComprovante(gerarComprovante(LOCAL, OUTRO, AGORA), USUARIO, AGORA))).toBe('LOCAL_INVALIDO');
  });

  it('vale por 24 horas', () => {
    const c = gerarComprovante(LOCAL, USUARIO, AGORA);
    expect(codigo(() => lerComprovante(c, USUARIO, new Date(AGORA.getTime() + VALIDADE_COMPROVANTE_MS)))).toBe('ACEITO');
    expect(codigo(() => lerComprovante(c, USUARIO, new Date(AGORA.getTime() + VALIDADE_COMPROVANTE_MS + 1)))).toBe('LOCAL_EXPIRADO');
  });

  it.each(['', 'abc', 'a.b', 'a.b.c', '..', `${'x'.repeat(40)}.${'y'.repeat(43)}`])('formato inválido (%s) é recusado', (c) => {
    expect(codigo(() => lerComprovante(c, USUARIO, AGORA))).toBe('LOCAL_INVALIDO');
  });

  it('mesmo assinado, local fora das regras é recusado (UF, CEP, coordenadas)', () => {
    for (const ruim of [{ siglaEstado: 'XX' }, { cep: '85810' }, { latitude: 120 }, { placeId: 'curto' }, { nome: '' }]) {
      const c = gerarComprovante({ ...LOCAL, ...ruim } as LocalGoogle, USUARIO, AGORA);
      expect(codigo(() => lerComprovante(c, USUARIO, AGORA))).toBe('LOCAL_INVALIDO');
    }
  });
});
