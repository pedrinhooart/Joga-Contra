import { randomUUID } from 'node:crypto';
import request from 'supertest';
import { afterAll, beforeAll, describe, expect, it } from 'vitest';
import { comLocalGoogle } from './dados-teste.js';

/**
 * Busca de jogos (API + MySQL): "Jogos perto de você" pela cidade do time e
 * cada filtro, sozinho e combinado. Só contas e anúncios novos de teste
 * (teste.homologacao.*@example.com), que permanecem no banco.
 *
 * O banco tem outros anúncios: cada caso confere que (1) todo resultado
 * atende aos critérios e (2) os anúncios do teste que atendem aparecem e os
 * que não atendem, não. Os anúncios do teste ficam numa data distante e
 * sorteada, para não depender dos demais.
 */
const ativo = process.env.TESTE_INTEGRACAO === '1';
if (ativo && (process.env.DB_PORT ?? '3306') === '3306' && process.env.TESTE_BANCO_REAL_AUTORIZADO !== '1') {
  throw new Error('Testes de integração bloqueados no servidor padrão: defina TESTE_BANCO_REAL_AUTORIZADO=1 para rodar nele.');
}

type Conta = { token: string; idUsuario: string; idTime: string };
type Anuncio = {
  idAnuncio: string;
  cidade: string;
  siglaEstado: string;
  dataHoraLocal: string;
  modalidade: { id: number };
  nivelTecnico: { id: number };
  time: { idTime: string; nome: string };
};

const H = 3_600_000;
const deslocamento = 150 + Math.floor(Math.random() * 150);
/** Data local (AAAA-MM-DD) daqui a `dias` dias (dias distantes e sorteados). */
const dia = (extra = 0) =>
  new Date(Date.now() - 3 * H + (deslocamento + extra) * 24 * H).toISOString().slice(0, 10);
const D = dia(0);
const D1 = dia(1);

describe.runIf(ativo)('busca de jogos: localização e filtros', () => {
  let app: any;
  let pool: any;
  const marca = `Busca${randomUUID().slice(0, 6)}`;
  const ids: Record<string, string> = {};
  let buscador: Conta;

  async function novaConta(rotulo: string, cidade: string, uf: string): Promise<Conta> {
    const r = await request(app).post('/api/auth/cadastro').send({
      usuario: { nome: `Capitão ${rotulo}`, email: `teste.homologacao.${randomUUID()}@example.com`, senha: 'senha-de-teste-123', cidade, siglaEstado: uf },
      time: { nome: `${marca} ${rotulo}`, idsModalidades: [1], idCategoriaEtaria: 4, cidade, siglaEstado: uf },
    });
    expect(r.status).toBe(201);
    return { token: r.body.data.token, idUsuario: r.body.data.usuario.idUsuario, idTime: r.body.data.time.idTime };
  }

  const get = (c: Conta, query: Record<string, string | number>) =>
    request(app).get('/api/anuncios').query({ limite: 100, ...query }).set('Authorization', `Bearer ${c.token}`);

  async function anunciar(dono: Conta, a: { cidade: string; uf: string; local: string; modalidade: number; nivel: number }) {
    const r = await request(app).post('/api/anuncios').set('Authorization', `Bearer ${dono.token}`).send(await comLocalGoogle(dono.idUsuario, {
      idModalidade: a.modalidade, idNivelTecnico: a.nivel, quantidadeJogadores: 7, duracaoMinutos: 90,
      dataHoraLocal: a.local, cidade: a.cidade, siglaEstado: a.uf, nomeLocal: `Campo ${marca}`,
    }));
    expect(r.status).toBe(201);
    return r.body.data.idAnuncio as string;
  }

  /**
   * Busca (todas as páginas: o banco tem muitos anúncios e os do teste ficam
   * no fim, por data) e devolve os resultados e quais anúncios do teste vieram.
   */
  async function buscar(c: Conta, query: Record<string, string | number>) {
    const lista: Anuncio[] = [];
    let r: any;
    for (let pagina = 1; pagina <= 50; pagina++) {
      r = await get(c, { ...query, pagina });
      expect(r.status).toBe(200);
      lista.push(...(r.body.data as Anuncio[]));
      if (r.body.data.length < 100) break;
    }
    const nossos = Object.entries(ids)
      .filter(([, id]) => lista.some((a) => a.idAnuncio === id))
      .map(([nome]) => nome)
      .sort();
    return { lista, nossos, meta: r.body.meta };
  }

  beforeAll(async () => {
    app = (await import('../src/app.js')).createApp();
    ({ pool } = await import('../src/config/db.js'));
    buscador = await novaConta('Cascavel Buscador', 'Cascavel', 'PR');
    const cascavel = await novaConta('Cascavel', 'Cascavel', 'PR');
    const toledoPr = await novaConta('Toledo PR', 'Toledo', 'PR');
    const toledoMg = await novaConta('Toledo MG', 'Toledo', 'MG');
    const saoPaulo = await novaConta('São Paulo', 'São Paulo', 'SP');
    // Society = 1, Futsal = 2; Iniciante = 1, Intermediário = 2, Avançado = 3.
    ids.cascavelSociety = await anunciar(cascavel, { cidade: 'Cascavel', uf: 'PR', local: `${D}T19:00`, modalidade: 1, nivel: 2 });
    ids.cascavelFutsal = await anunciar(cascavel, { cidade: 'Cascavel', uf: 'PR', local: `${D1}T21:30`, modalidade: 2, nivel: 3 });
    ids.toledoPr = await anunciar(toledoPr, { cidade: 'Toledo', uf: 'PR', local: `${D}T20:00`, modalidade: 1, nivel: 2 });
    ids.toledoMg = await anunciar(toledoMg, { cidade: 'Toledo', uf: 'MG', local: `${D}T20:00`, modalidade: 1, nivel: 2 });
    ids.saoPaulo = await anunciar(saoPaulo, { cidade: 'São Paulo', uf: 'SP', local: `${D}T19:00`, modalidade: 1, nivel: 1 });
    // Indisponíveis: pausado, excluído e o do próprio time de quem busca.
    ids.cascavelPausado = await anunciar(cascavel, { cidade: 'Cascavel', uf: 'PR', local: `${D}T18:00`, modalidade: 1, nivel: 2 });
    await request(app).patch(`/api/anuncios/${ids.cascavelPausado}/status`).set('Authorization', `Bearer ${cascavel.token}`).send({ status: 'pausado' }).expect(200);
    ids.cascavelExcluido = await anunciar(cascavel, { cidade: 'Cascavel', uf: 'PR', local: `${D}T18:30`, modalidade: 1, nivel: 2 });
    await request(app).delete(`/api/anuncios/${ids.cascavelExcluido}`).set('Authorization', `Bearer ${cascavel.token}`).expect(204);
    ids.doBuscador = await anunciar(buscador, { cidade: 'Cascavel', uf: 'PR', local: `${D}T19:00`, modalidade: 1, nivel: 2 });
  });

  afterAll(async () => {
    await pool?.end();
  });

  const disponiveis = ['cascavelFutsal', 'cascavelSociety', 'saoPaulo', 'toledoMg', 'toledoPr'];

  it('sem filtros: nada restringe (anúncios de todas as cidades), só os disponíveis de outros times', async () => {
    const { nossos } = await buscar(buscador, { texto: marca });
    expect(nossos).toEqual(disponiveis);
  });

  it('jogos perto de você: cidade e UF do time de quem busca (Cascavel/PR)', async () => {
    const { lista, nossos } = await buscar(buscador, { pertoDoMeuTime: 'true' });
    expect(lista.length).toBeGreaterThan(0);
    for (const a of lista) expect([a.cidade, a.siglaEstado]).toEqual(['Cascavel', 'PR']);
    expect(nossos).toEqual(['cascavelFutsal', 'cascavelSociety']);
    // Cidade e UF enviadas pelo aparelho não mudam a referência.
    const forcado = await buscar(buscador, { pertoDoMeuTime: 'true', cidade: 'São Paulo', siglaEstado: 'SP' });
    for (const a of forcado.lista) expect([a.cidade, a.siglaEstado]).toEqual(['Cascavel', 'PR']);
  });

  it('jogos perto de você acompanha a mudança de cidade do time (Toledo/PR, sem o Toledo/MG)', async () => {
    const viajante = await novaConta('Viajante', 'Cascavel', 'PR');
    // Para outro time, o anúncio do buscador (Cascavel) também é um jogo disponível.
    expect((await buscar(viajante, { pertoDoMeuTime: 'true' })).nossos).toEqual(['cascavelFutsal', 'cascavelSociety', 'doBuscador']);
    await request(app).patch(`/api/times/${viajante.idTime}`).set('Authorization', `Bearer ${viajante.token}`)
      .send({ cidade: 'Toledo', siglaEstado: 'PR' }).expect(200);
    const { lista, nossos } = await buscar(viajante, { pertoDoMeuTime: 'true' });
    for (const a of lista) expect([a.cidade, a.siglaEstado]).toEqual(['Toledo', 'PR']);
    expect(nossos).toEqual(['toledoPr']);
  });

  it('time sem cidade não existe: o banco recusa (a API ainda devolve vazio, nunca jogos aleatórios)', async () => {
    const t = await novaConta('Sem Cidade', 'Cascavel', 'PR');
    await expect(pool.query("UPDATE times SET cidade = '' WHERE id_time = ?", [t.idTime])).rejects.toThrow(/vr_times_cidade/);
    await request(app).patch(`/api/times/${t.idTime}`).set('Authorization', `Bearer ${t.token}`).send({ cidade: '  ' }).expect(400);
    expect((await buscar(t, { pertoDoMeuTime: 'true' })).nossos).toEqual(['cascavelFutsal', 'cascavelSociety', 'doBuscador']);
  });

  it('somente cidade (com UF): cidade inteira, sem acento/maiúsculas/espaços fazerem diferença', async () => {
    for (const cidade of ['Cascavel', '  cascavel ', 'CASCAVEL']) {
      const { lista, nossos } = await buscar(buscador, { cidade, siglaEstado: 'pr' });
      for (const a of lista) expect([a.cidade, a.siglaEstado]).toEqual(['Cascavel', 'PR']);
      expect(nossos).toEqual(['cascavelFutsal', 'cascavelSociety']);
    }
    const sp = await buscar(buscador, { cidade: 'sao   paulo', siglaEstado: 'SP' });
    for (const a of sp.lista) expect([a.cidade, a.siglaEstado]).toEqual(['São Paulo', 'SP']);
    expect(sp.nossos).toEqual(['saoPaulo']);
    // Pedaço do nome não é a cidade (antes "Casca" trazia Cascavel; "São" trazia todas as "São ...").
    expect((await buscar(buscador, { cidade: 'Casca', siglaEstado: 'PR' })).nossos).toEqual([]);
  });

  it('homônimos: Toledo/PR não traz Toledo/MG', async () => {
    expect((await buscar(buscador, { cidade: 'Toledo', siglaEstado: 'PR' })).nossos).toEqual(['toledoPr']);
    expect((await buscar(buscador, { cidade: 'Toledo', siglaEstado: 'MG' })).nossos).toEqual(['toledoMg']);
    // Somente o estado.
    const pr = await buscar(buscador, { siglaEstado: 'PR', data: D });
    for (const a of pr.lista) expect(a.siglaEstado).toBe('PR');
    expect(pr.nossos).toEqual(['cascavelSociety', 'toledoPr']);
  });

  it('somente data: dia local da partida', async () => {
    const { lista, nossos } = await buscar(buscador, { data: D });
    for (const a of lista) expect(a.dataHoraLocal.slice(0, 10)).toBe(D);
    expect(nossos).toEqual(['cascavelSociety', 'saoPaulo', 'toledoMg', 'toledoPr']);
  });

  it('somente horário: a partir do horário local escolhido', async () => {
    const { lista, nossos } = await buscar(buscador, { horario: '21:00', texto: marca });
    for (const a of lista) expect(a.dataHoraLocal.slice(11, 16) >= '21:00').toBe(true);
    expect(nossos).toEqual(['cascavelFutsal']);
    const semTexto = await buscar(buscador, { horario: '21:00' });
    for (const a of semTexto.lista) expect(a.dataHoraLocal.slice(11, 16) >= '21:00').toBe(true);
  });

  it('somente modalidade e somente nível', async () => {
    const futsal = await buscar(buscador, { idModalidade: 2 });
    for (const a of futsal.lista) expect(a.modalidade.id).toBe(2);
    expect(futsal.nossos).toEqual(['cascavelFutsal']);
    const iniciante = await buscar(buscador, { idNivelTecnico: 1 });
    for (const a of iniciante.lista) expect(a.nivelTecnico.id).toBe(1);
    expect(iniciante.nossos).toEqual(['saoPaulo']);
  });

  it('dois filtros juntos e vários filtros juntos', async () => {
    const dois = await buscar(buscador, { cidade: 'Cascavel', siglaEstado: 'PR', data: D });
    for (const a of dois.lista) {
      expect([a.cidade, a.siglaEstado, a.dataHoraLocal.slice(0, 10)]).toEqual(['Cascavel', 'PR', D]);
    }
    expect(dois.nossos).toEqual(['cascavelSociety']);

    const varios = { cidade: 'Toledo', siglaEstado: 'PR', data: D, horario: '19:30', idModalidade: 1, idNivelTecnico: 2 };
    const r = await buscar(buscador, varios);
    for (const a of r.lista) {
      expect([a.cidade, a.siglaEstado, a.dataHoraLocal.slice(0, 10), a.modalidade.id, a.nivelTecnico.id]).toEqual(['Toledo', 'PR', D, 1, 2]);
      expect(a.dataHoraLocal.slice(11, 16) >= '19:30').toBe(true);
    }
    expect(r.nossos).toEqual(['toledoPr']);
    // Um critério a mais que ninguém atende: nada.
    expect((await buscar(buscador, { ...varios, idNivelTecnico: 3 })).nossos).toEqual([]);
  });

  it('cada busca usa só os próprios filtros (nada da anterior) e filtro limpo deixa de restringir', async () => {
    expect((await buscar(buscador, { texto: marca, idModalidade: 2 })).nossos).toEqual(['cascavelFutsal']);
    expect((await buscar(buscador, { texto: marca, idNivelTecnico: 1 })).nossos).toEqual(['saoPaulo']);
    expect((await buscar(buscador, { texto: marca })).nossos).toEqual(disponiveis);
  });

  it('filtros inválidos são recusados (não ignorados em silêncio)', async () => {
    for (const query of [{ data: '18/07/2026' }, { horario: '1600' }, { horario: '25:00' }, { siglaEstado: 'PRR' }, { pertoDoMeuTime: 'sim' }]) {
      expect((await get(buscador, query)).status, JSON.stringify(query)).toBe(400);
    }
  });
});
