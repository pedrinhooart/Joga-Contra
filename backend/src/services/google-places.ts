import { env } from '../config/env.js';
import { ApiError } from '../middlewares/error-handler.js';
import { FUSO_POR_UF } from './fuso.js';

/**
 * Google Places API (New): a ÚNICA origem do local da partida. A chave fica só
 * aqui no servidor (cabeçalho X-Goog-Api-Key, nunca na URL, em respostas ou em
 * logs). Custos sob controle: máscaras de campos mínimas, tokens de sessão no
 * autocompletar (a sessão termina no Place Details), teto diário de chamadas
 * e nenhuma consulta automática (só quando o capitão pesquisa ou seleciona).
 */

const BASE = 'https://places.googleapis.com/v1';
const TEMPO_LIMITE_MS = 8_000;
/** Raio do viés de localização (o Google aceita até 50 km). */
const RAIO_VIES_M = 30_000;
/** Pesquisa feita quando o texto é um endereço ou uma região (nenhum estabelecimento). */
const TERMO_ESPORTIVO = 'quadras e campos esportivos';

export const PLACE_ID = /^[A-Za-z0-9_-]{10,255}$/;

/** Tipos do Google que indicam local esportivo (para priorizar, nunca para excluir). */
const TIPOS_ESPORTIVOS = new Set([
  'sports_complex', 'stadium', 'athletic_field', 'sports_club', 'sports_activity_location', 'arena',
  'gym', 'fitness_center', 'swimming_pool', 'sports_coaching', 'ice_skating_rink', 'golf_course',
]);
const NOME_ESPORTIVO =
  /\b(quadras?|campos?|arena|society|futsal|futebol|fut|esportes?|esportiv[oa]s?|gin[aá]sio|est[aá]dio|clube|poliesportiv[oa]|soccer|sport)\b/i;
/** Resultados que são endereço ou região, nunca estabelecimento. */
const TIPOS_ENDERECO = new Set([
  'street_address', 'route', 'premise', 'subpremise', 'postal_code', 'plus_code', 'intersection',
  'locality', 'sublocality', 'sublocality_level_1', 'neighborhood', 'political', 'country',
  'administrative_area_level_1', 'administrative_area_level_2', 'administrative_area_level_3', 'geocode',
]);

const MASCARA_SUGESTOES = [
  'suggestions.placePrediction.placeId',
  'suggestions.placePrediction.text.text',
  'suggestions.placePrediction.structuredFormat',
  'suggestions.placePrediction.types',
  'suggestions.placePrediction.distanceMeters',
].join(',');
const CAMPOS_LISTA = ['id', 'displayName', 'shortFormattedAddress', 'formattedAddress', 'addressComponents', 'location', 'types', 'businessStatus'];
const MASCARA_LISTA = CAMPOS_LISTA.map((c) => `places.${c}`).join(',');
const MASCARA_PESQUISA = `${MASCARA_LISTA},places.viewport`;
const MASCARA_DETALHES = CAMPOS_LISTA.join(',');

export interface Coordenadas {
  latitude: number;
  longitude: number;
}

/** Estabelecimento numa lista de resultados (sugestões, pesquisa, perto de mim). */
export interface ResultadoLocal {
  placeId: string;
  nome: string;
  enderecoResumido: string | null;
  cidade: string | null;
  siglaEstado: string | null;
  distanciaMetros: number | null;
  esportivo: boolean;
}

/** Local conferido pelo Place Details: o único que pode ir para um anúncio. */
export interface LocalGoogle {
  placeId: string;
  nome: string;
  endereco: string;
  enderecoResumido: string | null;
  bairro: string | null;
  cidade: string;
  siglaEstado: string;
  cep: string | null;
  latitude: number;
  longitude: number;
}

export interface Pesquisa {
  resultados: ResultadoLocal[];
  /** Preenchido quando o texto era uma cidade, bairro ou endereço: mostra estabelecimentos dali. */
  regiao: string | null;
}

type Fetch = (url: string, init: RequestInit) => Promise<Response>;

export interface OpcoesGooglePlaces {
  chave?: string;
  fetch?: Fetch;
  limiteDiario?: number;
  tiposProximos?: string[];
  raioProximosM?: number;
  agora?: () => Date;
}

// --- Conversões -------------------------------------------------------------

const semAcento = (v: string) => v.normalize('NFD').replace(/[̀-ͯ]/g, '').toLowerCase().trim();
const UF_POR_NOME: Record<string, string> = Object.fromEntries(
  Object.entries({
    Acre: 'AC', Alagoas: 'AL', Amapá: 'AP', Amazonas: 'AM', Bahia: 'BA', Ceará: 'CE', 'Distrito Federal': 'DF',
    'Espírito Santo': 'ES', Goiás: 'GO', Maranhão: 'MA', 'Mato Grosso': 'MT', 'Mato Grosso do Sul': 'MS',
    'Minas Gerais': 'MG', Pará: 'PA', Paraíba: 'PB', Paraná: 'PR', Pernambuco: 'PE', Piauí: 'PI',
    'Rio de Janeiro': 'RJ', 'Rio Grande do Norte': 'RN', 'Rio Grande do Sul': 'RS', Rondônia: 'RO',
    Roraima: 'RR', 'Santa Catarina': 'SC', 'São Paulo': 'SP', Sergipe: 'SE', Tocantins: 'TO',
  }).map(([nome, uf]) => [semAcento(nome), uf]),
);

/** Sigla da UF a partir da sigla ou do nome do estado; null se não for uma UF brasileira. */
export function siglaUf(valor: string | null | undefined): string | null {
  if (!valor) return null;
  const v = valor.trim();
  const sigla = v.toUpperCase();
  if (sigla.length === 2 && FUSO_POR_UF[sigla]) return sigla;
  return UF_POR_NOME[semAcento(v.replace(/^estado d[eo]s?\s+/i, ''))] ?? null;
}

/** CEP completo no formato 00000-000; parcial ou inválido vira null. */
export function normalizarCep(valor: string | null | undefined): string | null {
  const d = (valor ?? '').replace(/\D/g, '');
  return d.length === 8 ? `${d.slice(0, 5)}-${d.slice(5)}` : null;
}

/** Distância em metros entre dois pontos (fórmula de haversine). */
export function distanciaMetros(a: Coordenadas, b: Coordenadas) {
  const rad = (g: number) => (g * Math.PI) / 180;
  const dLat = rad(b.latitude - a.latitude);
  const dLng = rad(b.longitude - a.longitude);
  const h = Math.sin(dLat / 2) ** 2 + Math.cos(rad(a.latitude)) * Math.cos(rad(b.latitude)) * Math.sin(dLng / 2) ** 2;
  return Math.round(2 * 6_371_000 * Math.asin(Math.sqrt(h)));
}

type Componente = { longText?: string; shortText?: string; types?: string[] };

function lerComponentes(lista: Componente[] | undefined) {
  const achar = (...tipos: string[]) => {
    for (const tipo of tipos) {
      const c = lista?.find((x) => x.types?.includes(tipo));
      if (c) return c;
    }
    return undefined;
  };
  const estado = achar('administrative_area_level_1');
  return {
    pais: achar('country')?.shortText?.toUpperCase() ?? null,
    cidade: (achar('locality', 'administrative_area_level_2')?.longText ?? '').trim() || null,
    siglaEstado: siglaUf(estado?.shortText) ?? siglaUf(estado?.longText),
    cep: normalizarCep(achar('postal_code')?.longText),
    bairro: (achar('sublocality_level_1', 'sublocality', 'neighborhood')?.longText ?? '').trim() || null,
  };
}

/** "R. X, 10 - Centro, Cascavel - PR, Brasil" -> cidade e UF (texto das sugestões). */
export function cidadeUfDoTexto(texto: string | null | undefined): { cidade: string | null; siglaEstado: string | null } {
  const m = (texto ?? '').match(/(?:^|,\s*)([^,]+?)\s+-\s+([A-Z]{2})(?:\s*,|\s*$)/);
  const uf = siglaUf(m?.[2]);
  return uf ? { cidade: m![1].trim(), siglaEstado: uf } : { cidade: null, siglaEstado: null };
}

const ehEstabelecimento = (tipos: string[] = []) => tipos.includes('establishment') || tipos.includes('point_of_interest');
const ehEsportivo = (tipos: string[] = [], nome = '') => tipos.some((t) => TIPOS_ESPORTIVOS.has(t)) || NOME_ESPORTIVO.test(nome);
const coordenadaValida = (c: any): c is Coordenadas =>
  Number.isFinite(c?.latitude) && Number.isFinite(c?.longitude)
  && Math.abs(c.latitude) <= 90 && Math.abs(c.longitude) <= 180;
const arredondar = (v: number) => Math.round(v * 1e6) / 1e6;
const recortar = (v: unknown, max: number) => (typeof v === 'string' && v.trim() ? v.trim().slice(0, max) : null);

/** Esportivos primeiro, mantendo a relevância do Google dentro de cada grupo. */
const priorizarEsportivos = (lista: ResultadoLocal[]) =>
  lista.map((r, i) => ({ r, i })).sort((a, b) => Number(b.r.esportivo) - Number(a.r.esportivo) || a.i - b.i).map((x) => x.r);

function circulo(centro: Coordenadas, raio: number) {
  return { circle: { center: { latitude: centro.latitude, longitude: centro.longitude }, radius: raio } };
}

const indisponivel = () =>
  new ApiError(503, 'Não foi possível consultar o Google agora. Tente novamente em instantes.', 'GOOGLE_PLACES_INDISPONIVEL');
const localInvalido = (mensagem: string) => new ApiError(422, mensagem, 'LOCAL_INVALIDO');

// --- Cliente ----------------------------------------------------------------

export class GooglePlaces {
  private readonly chave?: string;
  private readonly fetch: Fetch;
  private readonly limiteDiario: number;
  private readonly tiposProximos: string[];
  private readonly raioProximosM: number;
  private readonly agora: () => Date;
  private dia = '';
  private chamadasHoje = 0;
  private readonly detalhesEmAndamento = new Map<string, Promise<LocalGoogle>>();

  constructor(o: OpcoesGooglePlaces = {}) {
    this.chave = o.chave;
    this.fetch = o.fetch ?? ((url, init) => fetch(url, init));
    this.limiteDiario = o.limiteDiario ?? 1000;
    this.tiposProximos = o.tiposProximos ?? ['sports_complex', 'stadium', 'athletic_field', 'sports_club'];
    this.raioProximosM = o.raioProximosM ?? 10_000;
    this.agora = o.agora ?? (() => new Date());
  }

  get ativo() {
    return Boolean(this.chave);
  }

  /** Chamadas feitas hoje (UTC), para acompanhar o consumo. */
  get consumoHoje() {
    return { dia: this.dia, chamadas: this.chamadasHoje, limite: this.limiteDiario };
  }

  /** Sugestões enquanto o capitão digita (Autocomplete New, com token de sessão). */
  async sugestoes(texto: string, sessao: string, origem?: Coordenadas): Promise<ResultadoLocal[]> {
    const corpo: Record<string, unknown> = {
      input: texto,
      sessionToken: sessao,
      languageCode: 'pt-BR',
      regionCode: 'br',
      includedRegionCodes: ['br'],
      includeQueryPredictions: false,
    };
    if (origem) Object.assign(corpo, { origin: origem, locationBias: circulo(origem, RAIO_VIES_M) });
    const r = await this.chamar('places:autocomplete', { corpo, mascara: MASCARA_SUGESTOES });
    const lista: ResultadoLocal[] = [];
    for (const s of r?.suggestions ?? []) {
      const p = s?.placePrediction;
      const placeId = p?.placeId;
      // Só estabelecimentos: endereços, ruas e cidades não viram local de partida.
      if (typeof placeId !== 'string' || !PLACE_ID.test(placeId) || !ehEstabelecimento(p.types)) continue;
      const nome = recortar(p.structuredFormat?.mainText?.text ?? p.text?.text, 160);
      if (!nome) continue;
      const secundario = recortar(p.structuredFormat?.secondaryText?.text, 255);
      lista.push({
        placeId,
        nome,
        enderecoResumido: secundario,
        ...cidadeUfDoTexto(secundario),
        distanciaMetros: Number.isFinite(p.distanceMeters) ? p.distanceMeters : null,
        esportivo: ehEsportivo(p.types, nome),
      });
    }
    return priorizarEsportivos(lista);
  }

  /**
   * Pesquisa por nome, endereço, cidade ou região (Text Search New). Se o texto
   * for só um endereço ou uma região, pesquisa estabelecimentos esportivos ali.
   */
  async pesquisar(texto: string, origem?: Coordenadas): Promise<Pesquisa> {
    const corpo: Record<string, unknown> = { textQuery: texto, languageCode: 'pt-BR', regionCode: 'BR', pageSize: 20 };
    if (origem) corpo.locationBias = circulo(origem, RAIO_VIES_M);
    const r = await this.chamar('places:searchText', { corpo, mascara: MASCARA_PESQUISA });
    const lugares: any[] = r?.places ?? [];
    const resultados = this.listar(lugares, origem);
    if (resultados.length || !lugares.length) return { resultados, regiao: null };

    // Texto era endereço/região: estabelecimentos esportivos dentro (ou perto) dela.
    const area = lugares[0];
    if (!coordenadaValida(area?.location) || !(area.types ?? []).some((t: string) => TIPOS_ENDERECO.has(t))) {
      return { resultados: [], regiao: null };
    }
    const vp = area.viewport;
    const segunda: Record<string, unknown> = { textQuery: TERMO_ESPORTIVO, languageCode: 'pt-BR', regionCode: 'BR', pageSize: 20 };
    if (vp?.low && vp?.high && coordenadaValida(vp.low) && coordenadaValida(vp.high)) {
      segunda.locationRestriction = { rectangle: { low: vp.low, high: vp.high } };
    } else {
      segunda.locationBias = circulo(area.location, 3_000);
    }
    const r2 = await this.chamar('places:searchText', { corpo: segunda, mascara: MASCARA_LISTA });
    return {
      resultados: this.listar(r2?.places ?? [], origem),
      regiao: recortar(area.formattedAddress ?? area.displayName?.text, 160),
    };
  }

  /** Estabelecimentos esportivos perto de um ponto (Nearby Search New), do mais perto ao mais longe. */
  async proximos(origem: Coordenadas): Promise<ResultadoLocal[]> {
    const corpo = {
      includedTypes: this.tiposProximos,
      maxResultCount: 20,
      rankPreference: 'DISTANCE',
      languageCode: 'pt-BR',
      regionCode: 'BR',
      locationRestriction: circulo(origem, this.raioProximosM),
    };
    const r = await this.chamar('places:searchNearby', { corpo, mascara: MASCARA_LISTA });
    return this.listar(r?.places ?? [], origem, false);
  }

  /**
   * Place Details (New): confere o estabelecimento escolhido. Só um local que
   * passa por aqui pode ser salvo. Encerra a sessão do autocompletar.
   */
  detalhes(placeId: string, sessao?: string): Promise<LocalGoogle> {
    if (!PLACE_ID.test(placeId)) return Promise.reject(localInvalido('Estabelecimento inválido. Pesquise novamente.'));
    const chave = `${placeId}|${sessao ?? ''}`;
    const emAndamento = this.detalhesEmAndamento.get(chave);
    if (emAndamento) return emAndamento; // toques repetidos: uma consulta só
    const consulta = this.buscarDetalhes(placeId, sessao).finally(() => this.detalhesEmAndamento.delete(chave));
    this.detalhesEmAndamento.set(chave, consulta);
    return consulta;
  }

  private async buscarDetalhes(placeId: string, sessao?: string): Promise<LocalGoogle> {
    const query: Record<string, string> = { languageCode: 'pt-BR', regionCode: 'BR' };
    if (sessao) query.sessionToken = sessao;
    const p = await this.chamar(`places/${encodeURIComponent(placeId)}`, { metodo: 'GET', query, mascara: MASCARA_DETALHES, ehDetalhes: true });
    return validarDetalhes(p, placeId);
  }

  private listar(lugares: any[], origem?: Coordenadas, priorizar = true): ResultadoLocal[] {
    const lista: ResultadoLocal[] = [];
    const vistos = new Set<string>();
    for (const p of lugares) {
      const placeId = p?.id;
      const nome = recortar(p?.displayName?.text, 160);
      if (typeof placeId !== 'string' || !PLACE_ID.test(placeId) || !nome || vistos.has(placeId)) continue;
      if (!ehEstabelecimento(p.types) || p.businessStatus === 'CLOSED_PERMANENTLY') continue;
      const comp = lerComponentes(p.addressComponents);
      if (comp.pais && comp.pais !== 'BR') continue;
      vistos.add(placeId);
      lista.push({
        placeId,
        nome,
        enderecoResumido: recortar(p.shortFormattedAddress ?? p.formattedAddress, 255),
        cidade: comp.cidade,
        siglaEstado: comp.siglaEstado,
        distanciaMetros: origem && coordenadaValida(p.location) ? distanciaMetros(origem, p.location) : null,
        esportivo: ehEsportivo(p.types, nome),
      });
    }
    return priorizar ? priorizarEsportivos(lista) : lista;
  }

  private contarChamada() {
    const hoje = this.agora().toISOString().slice(0, 10);
    if (hoje !== this.dia) {
      this.dia = hoje;
      this.chamadasHoje = 0;
    }
    if (this.chamadasHoje >= this.limiteDiario) {
      throw new ApiError(503, 'A pesquisa de estabelecimentos atingiu o limite de hoje. Tente novamente amanhã.', 'GOOGLE_PLACES_LIMITE');
    }
    this.chamadasHoje++;
    if (this.chamadasHoje === Math.ceil(this.limiteDiario * 0.8) || this.chamadasHoje === this.limiteDiario) {
      console.warn(`Google Places: ${this.chamadasHoje} de ${this.limiteDiario} chamadas do limite diário (${hoje}, UTC).`);
    }
  }

  /** Registro sem a chave, sem o texto pesquisado e sem coordenadas. */
  private registrar(operacao: string, motivo: unknown) {
    let texto = String(motivo ?? '').slice(0, 200);
    if (this.chave) texto = texto.split(this.chave).join('[chave]');
    console.error(`Google Places (${operacao}): ${texto}`);
  }

  private async chamar(
    caminho: string,
    o: { metodo?: 'GET' | 'POST'; corpo?: unknown; query?: Record<string, string>; mascara: string; ehDetalhes?: boolean },
  ): Promise<any> {
    if (!this.chave) {
      throw new ApiError(503, 'A pesquisa de estabelecimentos do Google ainda não está configurada.', 'GOOGLE_PLACES_DESATIVADO');
    }
    this.contarChamada();
    const operacao = caminho.startsWith('places/') ? 'detalhes' : caminho.replace('places:', '');
    const url = `${BASE}/${caminho}${o.query ? `?${new URLSearchParams(o.query)}` : ''}`;
    let resposta: Response;
    try {
      resposta = await this.fetch(url, {
        method: o.metodo ?? 'POST',
        headers: { 'Content-Type': 'application/json', 'X-Goog-Api-Key': this.chave, 'X-Goog-FieldMask': o.mascara },
        body: o.corpo === undefined ? undefined : JSON.stringify(o.corpo),
        signal: AbortSignal.timeout(TEMPO_LIMITE_MS),
      });
    } catch (erro: any) {
      this.registrar(operacao, erro?.name === 'TimeoutError' ? 'tempo esgotado' : `falha de rede (${erro?.name ?? 'erro'})`);
      throw indisponivel();
    }
    if (resposta.ok) {
      try {
        return await resposta.json();
      } catch {
        this.registrar(operacao, 'resposta inválida');
        throw indisponivel();
      }
    }
    const erro = (await resposta.json().catch(() => null))?.error;
    if (o.ehDetalhes && (resposta.status === 404 || (resposta.status === 400 && erro?.status === 'INVALID_ARGUMENT'))) {
      throw new ApiError(404, 'Estabelecimento não encontrado no Google. Pesquise novamente.', 'LOCAL_NAO_ENCONTRADO');
    }
    const dica =
      resposta.status === 403 ? ' (confira a chave, a restrição de APIs/IP e se a Places API (New) e o faturamento estão ativos)'
      : resposta.status === 429 ? ' (cota do Google atingida)'
      : '';
    this.registrar(operacao, `HTTP ${resposta.status} ${erro?.status ?? ''}${dica}: ${erro?.message ?? ''}`);
    throw indisponivel();
  }
}

/** Confere e converte a resposta do Place Details. */
export function validarDetalhes(p: any, placeIdPedido: string): LocalGoogle {
  const placeId = p?.id;
  if (typeof placeId !== 'string' || !PLACE_ID.test(placeId) || placeId !== placeIdPedido) {
    throw localInvalido('Estabelecimento inválido. Pesquise novamente.');
  }
  const nome = recortar(p.displayName?.text, 160);
  if (!nome) throw localInvalido('O Google não informou o nome deste estabelecimento. Escolha outro.');
  if (!ehEstabelecimento(p.types)) {
    throw localInvalido('Selecione um estabelecimento (quadra, campo, clube), não um endereço ou uma região.');
  }
  if (p.businessStatus === 'CLOSED_PERMANENTLY') throw localInvalido('Este estabelecimento está fechado definitivamente.');
  if (!coordenadaValida(p.location)) throw localInvalido('O Google não informou a localização deste estabelecimento. Escolha outro.');
  const comp = lerComponentes(p.addressComponents);
  if (comp.pais !== 'BR') throw localInvalido('Selecione um estabelecimento no Brasil.');
  if (!comp.cidade || !comp.siglaEstado) {
    throw localInvalido('O Google não informou a cidade deste estabelecimento. Escolha outro.');
  }
  const endereco = recortar(p.formattedAddress ?? p.shortFormattedAddress, 255);
  if (!endereco) throw localInvalido('O Google não informou o endereço deste estabelecimento. Escolha outro.');
  return {
    placeId,
    nome,
    endereco,
    enderecoResumido: recortar(p.shortFormattedAddress, 255),
    bairro: comp.bairro ? comp.bairro.slice(0, 100) : null,
    cidade: comp.cidade.slice(0, 100),
    siglaEstado: comp.siglaEstado,
    cep: comp.cep,
    latitude: arredondar(p.location.latitude),
    longitude: arredondar(p.location.longitude),
  };
}

export const googlePlaces = new GooglePlaces({
  chave: env.GOOGLE_PLACES_API_KEY,
  limiteDiario: env.GOOGLE_PLACES_LIMITE_DIARIO,
  tiposProximos: env.GOOGLE_PLACES_TIPOS_PROXIMOS,
  raioProximosM: env.GOOGLE_PLACES_RAIO_PROXIMOS_M,
});
