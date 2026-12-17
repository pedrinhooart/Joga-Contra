import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';

vi.mock('../src/config/env.js', () => ({ env: { NODE_ENV: 'test' } }));

import {
  cidadeUfDoTexto,
  distanciaMetros,
  GooglePlaces,
  normalizarCep,
  siglaUf,
  validarDetalhes,
} from '../src/services/google-places.js';

/** Chave fictícia: só para conferir que vai no cabeçalho e nunca vaza. */
const CHAVE = 'chave-ficticia-de-teste-0123456789abcdef';
const SESSAO = '6f1c2d3e-4a5b-4c6d-8e7f-001122334455';
const ORIGEM = { latitude: -24.9555, longitude: -53.4552 };

type Chamada = { url: string; init: RequestInit; corpo: any; cabecalhos: Record<string, string> };

function falso(...respostas: (object | (() => Response | Promise<Response>))[]) {
  const chamadas: Chamada[] = [];
  const fetch = vi.fn(async (url: string, init: RequestInit) => {
    chamadas.push({
      url,
      init,
      corpo: init.body ? JSON.parse(String(init.body)) : undefined,
      cabecalhos: init.headers as Record<string, string>,
    });
    const r = respostas.length > 1 ? respostas.shift()! : respostas[0];
    return typeof r === 'function' ? r() : new Response(JSON.stringify(r), { status: 200 });
  });
  return { fetch, chamadas };
}

const erroHttp = (status: number, corpo: object) => () => new Response(JSON.stringify(corpo), { status });

const componentes = (extra: object[] = []) => [
  { longText: 'Centro', shortText: 'Centro', types: ['sublocality_level_1', 'sublocality', 'political'] },
  { longText: 'Cascavel', shortText: 'Cascavel', types: ['locality', 'political'] },
  { longText: 'Paraná', shortText: 'PR', types: ['administrative_area_level_1', 'political'] },
  { longText: 'Brasil', shortText: 'BR', types: ['country', 'political'] },
  { longText: '85810-010', shortText: '85810-010', types: ['postal_code'] },
  ...extra,
];

const DETALHES = {
  id: 'ChIJArenaSocietyCascavel01',
  displayName: { text: 'Arena Society Cascavel', languageCode: 'pt-BR' },
  formattedAddress: 'R. Paraná, 2000 - Centro, Cascavel - PR, 85810-010, Brasil',
  shortFormattedAddress: 'R. Paraná, 2000 - Centro, Cascavel',
  addressComponents: componentes(),
  location: { latitude: -24.95578912345, longitude: -53.45521098765 },
  types: ['sports_complex', 'point_of_interest', 'establishment'],
  businessStatus: 'OPERATIONAL',
};

describe('conversões', () => {
  it('UF pela sigla ou pelo nome do estado', () => {
    expect(siglaUf('pr')).toBe('PR');
    expect(siglaUf('São Paulo')).toBe('SP');
    expect(siglaUf('Estado do Rio de Janeiro')).toBe('RJ');
    expect(siglaUf('Mato Grosso do Sul')).toBe('MS');
    expect(siglaUf('Buenos Aires')).toBeNull();
    expect(siglaUf('XX')).toBeNull();
  });

  it('CEP só completo, no formato 00000-000', () => {
    expect(normalizarCep('85810010')).toBe('85810-010');
    expect(normalizarCep('85810-010')).toBe('85810-010');
    expect(normalizarCep('85810')).toBeNull();
    expect(normalizarCep(undefined)).toBeNull();
  });

  it('cidade e UF do texto das sugestões', () => {
    expect(cidadeUfDoTexto('R. Paraná, 2000 - Centro, Cascavel - PR, Brasil')).toEqual({ cidade: 'Cascavel', siglaEstado: 'PR' });
    expect(cidadeUfDoTexto('Av. Paulista, 1000 - Bela Vista, São Paulo - SP, 01310-100, Brasil')).toEqual({ cidade: 'São Paulo', siglaEstado: 'SP' });
    expect(cidadeUfDoTexto('Cascavel - PR')).toEqual({ cidade: 'Cascavel', siglaEstado: 'PR' });
    expect(cidadeUfDoTexto('Brasil')).toEqual({ cidade: null, siglaEstado: null });
  });

  it('distância em metros', () => {
    expect(distanciaMetros(ORIGEM, ORIGEM)).toBe(0);
    const d = distanciaMetros({ latitude: -23.5505, longitude: -46.6333 }, { latitude: -22.9068, longitude: -43.1729 });
    expect(d).toBeGreaterThan(355_000);
    expect(d).toBeLessThan(362_000);
  });
});

describe('Google Places: sugestões (Autocomplete New)', () => {
  const resposta = {
    suggestions: [
      { placePrediction: { placeId: 'ChIJBarDoZeCascavel0001', text: { text: 'Bar do Zé' },
        structuredFormat: { mainText: { text: 'Bar do Zé' }, secondaryText: { text: 'Rua A, 10 - Centro, Cascavel - PR, Brasil' } },
        types: ['bar', 'food', 'point_of_interest', 'establishment'], distanceMeters: 500 } },
      { placePrediction: { placeId: 'ChIJArenaSocietyCascavel01',
        structuredFormat: { mainText: { text: 'Arena Society Cascavel' }, secondaryText: { text: 'R. Paraná, 2000 - Centro, Cascavel - PR, Brasil' } },
        types: ['sports_complex', 'point_of_interest', 'establishment'], distanceMeters: 1200 } },
      { placePrediction: { placeId: 'ChIJRuaParanaCascavel0001',
        structuredFormat: { mainText: { text: 'Rua Paraná' }, secondaryText: { text: 'Cascavel - PR, Brasil' } }, types: ['route', 'geocode'] } },
      { placePrediction: { placeId: 'ChIJCidadeCascavel000001',
        structuredFormat: { mainText: { text: 'Cascavel' }, secondaryText: { text: 'PR, Brasil' } }, types: ['locality', 'political', 'geocode'] } },
      { placePrediction: { placeId: 'id inválido!', structuredFormat: { mainText: { text: 'X' } }, types: ['establishment'] } },
    ],
  };

  it('envia texto, token de sessão, Brasil e máscara de campos; a chave só no cabeçalho', async () => {
    const { fetch, chamadas } = falso(resposta);
    const g = new GooglePlaces({ chave: CHAVE, fetch });
    await g.sugestoes('arena cascavel', SESSAO, ORIGEM);
    const [c] = chamadas;
    expect(c.url).toBe('https://places.googleapis.com/v1/places:autocomplete');
    expect(c.url).not.toContain(CHAVE);
    expect(c.init.method).toBe('POST');
    expect(c.cabecalhos['X-Goog-Api-Key']).toBe(CHAVE);
    expect(c.cabecalhos['X-Goog-FieldMask']).toContain('suggestions.placePrediction.placeId');
    expect(c.cabecalhos['X-Goog-FieldMask']).not.toContain('*');
    expect(c.corpo).toMatchObject({
      input: 'arena cascavel',
      sessionToken: SESSAO,
      languageCode: 'pt-BR',
      includedRegionCodes: ['br'],
      includeQueryPredictions: false,
      origin: ORIGEM,
      locationBias: { circle: { center: ORIGEM, radius: 30_000 } },
    });
  });

  it('só estabelecimentos (sem ruas, cidades ou ids inválidos), esportivos primeiro', async () => {
    const g = new GooglePlaces({ chave: CHAVE, fetch: falso(resposta).fetch });
    const r = await g.sugestoes('cascavel', SESSAO);
    expect(r.map((x) => x.placeId)).toEqual(['ChIJArenaSocietyCascavel01', 'ChIJBarDoZeCascavel0001']);
    expect(r[0]).toEqual({
      placeId: 'ChIJArenaSocietyCascavel01',
      nome: 'Arena Society Cascavel',
      enderecoResumido: 'R. Paraná, 2000 - Centro, Cascavel - PR, Brasil',
      cidade: 'Cascavel',
      siglaEstado: 'PR',
      distanciaMetros: 1200,
      esportivo: true,
    });
    // Não exclui o estabelecimento não esportivo (pode ter quadra): só vem depois.
    expect(r[1]).toMatchObject({ nome: 'Bar do Zé', esportivo: false });
  });

  it('sem origem não manda origin nem viés', async () => {
    const { fetch, chamadas } = falso({ suggestions: [] });
    await new GooglePlaces({ chave: CHAVE, fetch }).sugestoes('quadra', SESSAO);
    expect(chamadas[0].corpo.origin).toBeUndefined();
    expect(chamadas[0].corpo.locationBias).toBeUndefined();
  });
});

describe('Google Places: pesquisa por texto e perto de mim', () => {
  const lugar = (id: string, nome: string, tipos: string[], extra: object = {}) => ({
    id, displayName: { text: nome }, shortFormattedAddress: `${nome}, Centro, Cascavel`, formattedAddress: `${nome} - Cascavel - PR, Brasil`,
    addressComponents: componentes(), location: { latitude: -24.96, longitude: -53.46 }, types: tipos, businessStatus: 'OPERATIONAL', ...extra,
  });

  it('pesquisa por nome: filtra fechados e fora do Brasil, calcula distância e prioriza esportivos', async () => {
    const { fetch, chamadas } = falso({
      places: [
        lugar('ChIJEscolaEstadual000001', 'Escola Estadual', ['school', 'establishment', 'point_of_interest']),
        lugar('ChIJGinasioMunicipal0001', 'Ginásio Municipal', ['gym', 'establishment', 'point_of_interest']),
        lugar('ChIJFechadoDefinitivo001', 'Campo Fechado', ['athletic_field', 'establishment'], { businessStatus: 'CLOSED_PERMANENTLY' }),
        lugar('ChIJParaguaiCampo000001', 'Campo Paraguai', ['athletic_field', 'establishment'], {
          addressComponents: [{ longText: 'Paraguay', shortText: 'PY', types: ['country'] }] }),
        lugar('ChIJGinasioMunicipal0001', 'Ginásio Municipal', ['gym', 'establishment']), // repetido
      ],
    });
    const r = await new GooglePlaces({ chave: CHAVE, fetch }).pesquisar('ginásio', ORIGEM);
    expect(chamadas).toHaveLength(1);
    expect(chamadas[0].url).toBe('https://places.googleapis.com/v1/places:searchText');
    expect(chamadas[0].corpo).toMatchObject({ textQuery: 'ginásio', regionCode: 'BR', pageSize: 20, locationBias: { circle: { center: ORIGEM } } });
    expect(chamadas[0].cabecalhos['X-Goog-FieldMask']).toContain('places.addressComponents');
    expect(r.regiao).toBeNull();
    expect(r.resultados.map((x) => x.nome)).toEqual(['Ginásio Municipal', 'Escola Estadual']);
    expect(r.resultados[0].distanciaMetros).toBe(distanciaMetros(ORIGEM, { latitude: -24.96, longitude: -53.46 }));
    expect(r.resultados[0]).toMatchObject({ cidade: 'Cascavel', siglaEstado: 'PR', esportivo: true });
  });

  it('texto que é cidade ou endereço: pesquisa estabelecimentos esportivos dentro da região', async () => {
    const viewport = { low: { latitude: -25.1, longitude: -53.6 }, high: { latitude: -24.8, longitude: -53.3 } };
    const { fetch, chamadas } = falso(
      { places: [{ id: 'ChIJCidadeCascavel000001', displayName: { text: 'Cascavel' }, formattedAddress: 'Cascavel - PR, Brasil',
        location: { latitude: -24.95, longitude: -53.45 }, viewport, types: ['locality', 'political'] }] },
      { places: [lugar('ChIJArenaSocietyCascavel01', 'Arena Society Cascavel', ['sports_complex', 'establishment'])] },
    );
    const r = await new GooglePlaces({ chave: CHAVE, fetch }).pesquisar('Cascavel PR');
    expect(chamadas).toHaveLength(2);
    expect(chamadas[1].corpo).toMatchObject({ textQuery: 'quadras e campos esportivos', locationRestriction: { rectangle: viewport } });
    expect(r).toMatchObject({ regiao: 'Cascavel - PR, Brasil', resultados: [{ placeId: 'ChIJArenaSocietyCascavel01' }] });
  });

  it('sem nenhum resultado não faz segunda consulta', async () => {
    const { fetch, chamadas } = falso({});
    expect(await new GooglePlaces({ chave: CHAVE, fetch }).pesquisar('xyzxyz')).toEqual({ resultados: [], regiao: null });
    expect(chamadas).toHaveLength(1);
  });

  it('perto de mim: tipos esportivos, raio configurado e ordem por distância do Google', async () => {
    const { fetch, chamadas } = falso({
      places: [
        lugar('ChIJCampoPerto000000001', 'Campo Perto', ['athletic_field', 'establishment']),
        lugar('ChIJClubeLonge000000001', 'Clube Longe', ['sports_club', 'establishment']),
      ],
    });
    const g = new GooglePlaces({ chave: CHAVE, fetch, tiposProximos: ['sports_complex', 'athletic_field'], raioProximosM: 5000 });
    const r = await g.proximos(ORIGEM);
    expect(chamadas[0].url).toBe('https://places.googleapis.com/v1/places:searchNearby');
    expect(chamadas[0].corpo).toMatchObject({
      includedTypes: ['sports_complex', 'athletic_field'],
      rankPreference: 'DISTANCE',
      maxResultCount: 20,
      locationRestriction: { circle: { center: ORIGEM, radius: 5000 } },
    });
    expect(r.map((x) => x.nome)).toEqual(['Campo Perto', 'Clube Longe']);
  });
});

describe('Google Places: detalhes (o local que pode ir para o anúncio)', () => {
  it('pede só os campos necessários, encerra a sessão e devolve o local validado', async () => {
    const { fetch, chamadas } = falso(DETALHES);
    const local = await new GooglePlaces({ chave: CHAVE, fetch }).detalhes('ChIJArenaSocietyCascavel01', SESSAO);
    const url = new URL(chamadas[0].url);
    expect(url.pathname).toBe('/v1/places/ChIJArenaSocietyCascavel01');
    expect(url.searchParams.get('sessionToken')).toBe(SESSAO);
    expect(url.searchParams.get('languageCode')).toBe('pt-BR');
    expect(chamadas[0].url).not.toContain(CHAVE);
    expect(chamadas[0].init.method).toBe('GET');
    expect(chamadas[0].cabecalhos['X-Goog-FieldMask'].split(',').sort()).toEqual(
      ['addressComponents', 'businessStatus', 'displayName', 'formattedAddress', 'id', 'location', 'shortFormattedAddress', 'types'],
    );
    expect(local).toEqual({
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
    });
  });

  it('UF pelo nome do estado e cidade pelo município quando falta a localidade', () => {
    const local = validarDetalhes({
      ...DETALHES,
      addressComponents: [
        { longText: 'Toledo', types: ['administrative_area_level_2', 'political'] },
        { longText: 'Paraná', types: ['administrative_area_level_1', 'political'] },
        { longText: 'Brasil', shortText: 'BR', types: ['country'] },
      ],
    }, DETALHES.id);
    expect(local).toMatchObject({ cidade: 'Toledo', siglaEstado: 'PR', cep: null, bairro: null });
  });

  it.each([
    ['endereço (não estabelecimento)', { types: ['street_address', 'geocode'] }, 'não um endereço'],
    ['fechado definitivamente', { businessStatus: 'CLOSED_PERMANENTLY' }, 'fechado'],
    ['sem localização', { location: undefined }, 'localização'],
    ['coordenada fora da faixa', { location: { latitude: 95, longitude: 10 } }, 'localização'],
    ['fora do Brasil', { addressComponents: [{ longText: 'Argentina', shortText: 'AR', types: ['country'] }] }, 'Brasil'],
    ['sem cidade', { addressComponents: [{ shortText: 'BR', types: ['country'] }, { shortText: 'PR', types: ['administrative_area_level_1'] }] }, 'cidade'],
    ['sem nome', { displayName: { text: '  ' } }, 'nome'],
    ['sem endereço', { formattedAddress: undefined, shortFormattedAddress: undefined }, 'endereço'],
    ['outro Place ID', { id: 'ChIJOutroLugarQualquer001' }, 'inválido'],
  ])('rejeita %s', (_caso, alteracao, trecho) => {
    let erro: any;
    try {
      validarDetalhes({ ...DETALHES, ...alteracao }, DETALHES.id);
    } catch (e) {
      erro = e;
    }
    expect(erro).toMatchObject({ status: 422, code: 'LOCAL_INVALIDO' });
    expect(erro.message).toContain(trecho);
  });

  it('Place ID inválido não chega ao Google', async () => {
    const { fetch } = falso(DETALHES);
    await expect(new GooglePlaces({ chave: CHAVE, fetch }).detalhes('../outra-api')).rejects.toMatchObject({ code: 'LOCAL_INVALIDO' });
    expect(fetch).not.toHaveBeenCalled();
  });

  it('404 (ou Place ID que o Google não reconhece) vira LOCAL_NAO_ENCONTRADO', async () => {
    for (const r of [erroHttp(404, { error: { status: 'NOT_FOUND' } }), erroHttp(400, { error: { status: 'INVALID_ARGUMENT' } })]) {
      const g = new GooglePlaces({ chave: CHAVE, fetch: falso(r).fetch });
      await expect(g.detalhes('ChIJArenaSocietyCascavel01')).rejects.toMatchObject({ status: 404, code: 'LOCAL_NAO_ENCONTRADO' });
    }
  });

  it('toques repetidos no mesmo resultado fazem uma única consulta', async () => {
    const { fetch } = falso(DETALHES);
    const g = new GooglePlaces({ chave: CHAVE, fetch });
    const [a, b] = await Promise.all([g.detalhes(DETALHES.id, SESSAO), g.detalhes(DETALHES.id, SESSAO)]);
    expect(a).toEqual(b);
    expect(fetch).toHaveBeenCalledTimes(1);
    await g.detalhes(DETALHES.id, SESSAO); // depois de terminar, nova seleção consulta de novo
    expect(fetch).toHaveBeenCalledTimes(2);
  });
});

describe('Google Places: falhas, chave e custo', () => {
  let erros: ReturnType<typeof vi.spyOn>;
  let avisos: ReturnType<typeof vi.spyOn>;
  beforeEach(() => {
    erros = vi.spyOn(console, 'error').mockImplementation(() => {});
    avisos = vi.spyOn(console, 'warn').mockImplementation(() => {});
  });
  afterEach(() => vi.restoreAllMocks());

  it('sem chave: indisponível e nenhuma chamada ao Google', async () => {
    const { fetch } = falso({});
    const g = new GooglePlaces({ fetch });
    expect(g.ativo).toBe(false);
    await expect(g.sugestoes('arena', SESSAO)).rejects.toMatchObject({ status: 503, code: 'GOOGLE_PLACES_DESATIVADO' });
    await expect(g.pesquisar('arena')).rejects.toMatchObject({ status: 503, code: 'GOOGLE_PLACES_DESATIVADO' });
    await expect(g.proximos(ORIGEM)).rejects.toMatchObject({ status: 503 });
    await expect(g.detalhes(DETALHES.id)).rejects.toMatchObject({ status: 503 });
    expect(fetch).not.toHaveBeenCalled();
  });

  it('chave recusada (403): indisponível para o app, motivo no log sem a chave', async () => {
    const g = new GooglePlaces({
      chave: CHAVE,
      fetch: falso(erroHttp(403, { error: { status: 'PERMISSION_DENIED', message: `API key ${CHAVE} not valid` } })).fetch,
    });
    const erro = await g.pesquisar('arena').catch((e) => e);
    expect(erro).toMatchObject({ status: 503, code: 'GOOGLE_PLACES_INDISPONIVEL' });
    expect(erro.message).not.toContain(CHAVE);
    const log = erros.mock.calls.flat().join(' ');
    expect(log).toContain('403');
    expect(log).toContain('PERMISSION_DENIED');
    expect(log).not.toContain(CHAVE);
    expect(log).not.toContain('arena'); // nem o texto pesquisado
  });

  it.each([
    ['falha de rede', () => Promise.reject(new TypeError('fetch failed'))],
    ['tempo esgotado', () => Promise.reject(Object.assign(new Error('timeout'), { name: 'TimeoutError' }))],
    ['cota do Google (429)', erroHttp(429, { error: { status: 'RESOURCE_EXHAUSTED' } })],
    ['erro do Google (500)', erroHttp(500, {})],
    ['resposta que não é JSON', () => new Response('<html>', { status: 200 })],
  ])('%s vira indisponível (o app oferece tentar novamente)', async (_caso, resposta) => {
    const g = new GooglePlaces({ chave: CHAVE, fetch: falso(resposta).fetch });
    await expect(g.sugestoes('arena', SESSAO)).rejects.toMatchObject({ status: 503, code: 'GOOGLE_PLACES_INDISPONIVEL' });
  });

  it('teto diário: bloqueia ao atingir e libera no dia seguinte (UTC)', async () => {
    let agora = new Date('2026-12-16T10:00:00Z');
    const { fetch } = falso({ suggestions: [] });
    const g = new GooglePlaces({ chave: CHAVE, fetch, limiteDiario: 2, agora: () => agora });
    await g.sugestoes('arena', SESSAO);
    await g.sugestoes('arena 2', SESSAO);
    await expect(g.sugestoes('arena 3', SESSAO)).rejects.toMatchObject({ status: 503, code: 'GOOGLE_PLACES_LIMITE' });
    expect(fetch).toHaveBeenCalledTimes(2);
    expect(avisos).toHaveBeenCalled();
    agora = new Date('2026-12-17T00:00:01Z');
    await g.sugestoes('arena 4', SESSAO);
    expect(fetch).toHaveBeenCalledTimes(3);
    expect(g.consumoHoje).toEqual({ dia: '2026-12-17', chamadas: 1, limite: 2 });
  });
});
