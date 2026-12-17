import { randomUUID } from 'node:crypto';
import request from 'supertest';
import { afterAll, beforeAll, describe, expect, it } from 'vitest';
import { comLocalGoogle } from './dados-teste.js';

/**
 * Ciclo de vida do anúncio (Bloco 2): partida confirmada e cancelada antes do
 * início reabre o anúncio; depois do início, ou por decisão do capitão do
 * anúncio, não reabre; solicitações encerradas não voltam; concorrência.
 * API + MySQL real, só contas de teste (teste.homologacao.*@example.com), que
 * permanecem no banco. O "depois do início" usa o relógio da sessão do MySQL
 * (SET timestamp), sem alterar nenhum dado.
 */
const ativo = process.env.TESTE_INTEGRACAO === '1';
if (ativo && (process.env.DB_PORT ?? '3306') === '3306' && process.env.TESTE_BANCO_REAL_AUTORIZADO !== '1') {
  throw new Error('Testes de integração bloqueados no servidor padrão: defina TESTE_BANCO_REAL_AUTORIZADO=1 para rodar nele.');
}

type Conta = { token: string; idUsuario: string; idTime: string; nome: string };
const H = 3_600_000;

describe.runIf(ativo)('ciclo de vida do anúncio: cancelamento e reabertura', () => {
  let app: any;
  let pool: any;
  const marca = `Ciclo${randomUUID().slice(0, 6)}`;

  async function conta(rotulo: string): Promise<Conta> {
    const nome = `${marca} ${rotulo}`;
    const r = await request(app).post('/api/auth/cadastro').send({
      usuario: { nome: `Capitão ${rotulo}`, email: `teste.homologacao.${randomUUID()}@example.com`, senha: 'senha-de-teste-123', cidade: 'Cascavel', siglaEstado: 'PR' },
      time: { nome, idsModalidades: [1], idCategoriaEtaria: 4, cidade: 'Cascavel', siglaEstado: 'PR' },
    });
    expect(r.status).toBe(201);
    return { token: r.body.data.token, idUsuario: r.body.data.usuario.idUsuario, idTime: r.body.data.time.idTime, nome };
  }
  const api = (c: Conta) => ({
    get: (p: string) => request(app).get(`/api${p}`).set('Authorization', `Bearer ${c.token}`),
    post: (p: string) => request(app).post(`/api${p}`).set('Authorization', `Bearer ${c.token}`),
    patch: (p: string) => request(app).patch(`/api${p}`).set('Authorization', `Bearer ${c.token}`),
    del: (p: string) => request(app).delete(`/api${p}`).set('Authorization', `Bearer ${c.token}`),
  });

  /** Anúncio (data e hora locais de Cascavel/PR, UTC-3) daqui a `horas` horas, em minutos redondos. */
  async function anunciar(dono: Conta, horas = 24 * 10) {
    const inicio = new Date(Math.ceil((Date.now() + horas * H) / 60_000) * 60_000);
    const local = new Date(inicio.getTime() - 3 * H).toISOString().slice(0, 16);
    const r = await api(dono).post('/anuncios').send(await comLocalGoogle(dono.idUsuario, {
      idModalidade: 1, idNivelTecnico: 2, quantidadeJogadores: 7, duracaoMinutos: 90,
      dataHoraLocal: local, cidade: 'Cascavel', siglaEstado: 'PR', nomeLocal: `Arena ${marca}`,
    }));
    expect(r.status).toBe(201);
    return { idAnuncio: r.body.data.idAnuncio as string, inicio };
  }
  async function desafiar(c: Conta, idAnuncio: string) {
    const r = await api(c).post('/solicitacoes').send({ idAnuncio });
    return { status: r.status, id: r.body?.data?.idSolicitacao as string, erro: r.body?.error };
  }
  const aceitar = (dono: Conta, idSolicitacao: string) => api(dono).patch(`/solicitacoes/${idSolicitacao}/confirmar`);
  const cancelar = (c: Conta, idPartida: string, corpo: object = {}) => api(c).patch(`/partidas/${idPartida}/cancelar`).send(corpo);
  const anuncio = async (dono: Conta, idAnuncio: string) => (await api(dono).get(`/anuncios/${idAnuncio}`)).body.data;
  const statusNoBanco = async (idAnuncio: string) =>
    (await pool.query('SELECT status FROM anuncios_partidas WHERE id_anuncio = ?', [idAnuncio]))[0][0].status as string;
  const naBusca = async (c: Conta, idAnuncio: string) =>
    ((await api(c).get(`/anuncios?texto=${marca}&limite=100`)).body.data as any[]).some((a) => a.idAnuncio === idAnuncio);
  const avisosDeCancelamento = async (idPartida: string) =>
    (
      await pool.query(
        `SELECT n.id_usuario_destinatario AS para, n.mensagem, n.data_leitura IS NOT NULL AS lida, e.status AS push
           FROM notificacoes n LEFT JOIN envios_push e USING (id_notificacao)
          WHERE n.id_partida = ? AND n.tipo = 'partida_cancelada'`,
        [idPartida],
      )
    )[0] as { para: string; mensagem: string; lida: number; push: string | null }[];

  /** Anúncio do dono com desafio aceito do `desafiante`: devolve a partida. */
  async function jogoConfirmado(dono: Conta, desafiante: Conta, horas?: number) {
    const a = await anunciar(dono, horas);
    const s = await desafiar(desafiante, a.idAnuncio);
    expect(s.status).toBe(201);
    const r = await aceitar(dono, s.id);
    expect(r.status).toBe(200);
    return { ...a, idSolicitacao: s.id, idPartida: r.body.data.idPartida as string };
  }

  beforeAll(async () => {
    app = (await import('../src/app.js')).createApp();
    ({ pool } = await import('../src/config/db.js'));
  });
  afterAll(async () => {
    await pool?.end();
  });

  it('A: cancelada antes do horário, o anúncio volta a aceitar desafios (e um novo aceite cria outra partida)', async () => {
    const [dono, b, c, d] = [await conta('Dono A'), await conta('Time B'), await conta('Time C'), await conta('Time D')];
    const jogo = await jogoConfirmado(dono, b);
    expect(await statusNoBanco(jogo.idAnuncio)).toBe('encerrado');
    expect(await naBusca(c, jogo.idAnuncio)).toBe(false);
    expect((await desafiar(c, jogo.idAnuncio)).status).toBe(409);
    expect(await anuncio(dono, jogo.idAnuncio)).toMatchObject({ idPartidaAtiva: jogo.idPartida, totalSolicitacoesAceitas: 1 });

    // B (o desafiante) cancela; o anúncio do dono reabre.
    const r = await cancelar(b, jogo.idPartida, { motivo: 'Faltou gente' });
    expect(r.status).toBe(200);
    expect(r.body.data.status).toBe('cancelada');
    expect(r.body.meta.anuncioReaberto).toBe(true);
    expect(await statusNoBanco(jogo.idAnuncio)).toBe('ativo');
    expect(await naBusca(c, jogo.idAnuncio)).toBe(true);
    expect(await anuncio(dono, jogo.idAnuncio)).toMatchObject({
      status: 'ativo', idPartidaAtiva: null, totalPartidasCanceladas: 1, totalSolicitacoesAceitas: 1,
    });

    // Avisos: os dois capitães, uma vez cada; o dono sabe da reabertura; push só para quem não cancelou.
    const avisos = await avisosDeCancelamento(jogo.idPartida);
    expect(avisos).toHaveLength(2);
    const paraDono = avisos.find((n) => n.para === dono.idUsuario)!;
    expect(paraDono.mensagem).toContain('Motivo: Faltou gente');
    expect(paraDono.mensagem).toContain('voltou a receber desafios');
    expect([paraDono.lida, paraDono.push]).toEqual([0, 'pendente']);
    const paraB = avisos.find((n) => n.para === b.idUsuario)!;
    expect([paraB.lida, paraB.push]).toEqual([1, null]);
    expect(paraB.mensagem).not.toContain('anúncio');
    // Nenhum outro time é avisado da reabertura.
    const [[outros]] = await pool.query(
      'SELECT COUNT(*) AS n FROM notificacoes WHERE id_usuario_destinatario IN (?, ?)', [c.idUsuario, d.idUsuario]);
    expect(outros.n).toBe(0);

    // C desafia o anúncio reaberto; o pedido fica registrado e o dono vê os números.
    const novo = await desafiar(c, jogo.idAnuncio);
    expect(novo.status).toBe(201);
    const lista = (await api(dono).get(`/anuncios/${jogo.idAnuncio}/solicitacoes`)).body.data as any[];
    expect(lista.map((s) => [s.timeSolicitante.nome, s.status])).toEqual([[b.nome, 'confirmada'], [c.nome, 'pendente']]);
    expect(await anuncio(dono, jogo.idAnuncio)).toMatchObject({
      totalSolicitacoesRecebidas: 2, totalSolicitacoes: 1, totalSolicitacoesAceitas: 1,
    });

    // O dono aceita C: uma segunda partida, ativa; a cancelada continua no histórico.
    const aceiteC = await aceitar(dono, novo.id);
    expect(aceiteC.status).toBe(200);
    const [partidas] = await pool.query(
      'SELECT id_solicitacao, status FROM partidas WHERE id_anuncio = ? ORDER BY data_criacao', [jogo.idAnuncio]);
    expect(partidas.map((p: any) => [p.id_solicitacao, p.status])).toEqual([
      [jogo.idSolicitacao, 'cancelada'], [novo.id, 'confirmada'],
    ]);
    expect(await statusNoBanco(jogo.idAnuncio)).toBe('encerrado');
    // Cancelar de novo a primeira partida: nada muda, nenhum aviso a mais.
    expect((await cancelar(dono, jogo.idPartida)).status).toBe(409);
    expect(await avisosDeCancelamento(jogo.idPartida)).toHaveLength(2);
    expect(await statusNoBanco(jogo.idAnuncio)).toBe('encerrado');
  });

  it('B: cancelada depois do horário de início, o anúncio não é reaberto', async () => {
    const [dono, b, c] = [await conta('Dono B'), await conta('Time B2'), await conta('Time C2')];
    const jogo = await jogoConfirmado(dono, b, 2);
    // Relógio da sessão 1 min depois do início (só esta conexão; nenhum dado é alterado).
    const conexao = await pool.getConnection();
    try {
      await conexao.query('SET timestamp = ?', [Math.floor(jogo.inicio.getTime() / 1000) + 60]);
      const [[relogio]] = await conexao.query('SELECT UTC_TIMESTAMP(3) > ? AS depois', [jogo.inicio]);
      expect(relogio.depois).toBe(1);
      const [conjuntos] = await conexao.query('CALL proc_cancelar_partida(?, ?, ?, ?)', [jogo.idPartida, b.idUsuario, null, true]);
      expect(conjuntos[0][0].anuncio_reaberto).toBe(0);
    } finally {
      await conexao.query('SET timestamp = DEFAULT');
      conexao.release();
    }
    const [[p]] = await pool.query('SELECT status FROM partidas WHERE id_partida = ?', [jogo.idPartida]);
    expect(p.status).toBe('cancelada');
    expect(await statusNoBanco(jogo.idAnuncio)).toBe('encerrado');
    expect((await desafiar(c, jogo.idAnuncio)).status).toBe(409);
    const paraDono = (await avisosDeCancelamento(jogo.idPartida)).find((n) => n.para === dono.idUsuario)!;
    expect(paraDono.mensagem).toContain('não recebe novos desafios');
  });

  it('C: o capitão do anúncio cancela e decide não reabrir; quem desafiou não decide por ele', async () => {
    const [dono, b, c] = [await conta('Dono C'), await conta('Time B3'), await conta('Time C3')];
    const jogo = await jogoConfirmado(dono, b);
    // Com a partida confirmada, o anúncio não pode ser excluído (regra mantida).
    expect((await api(dono).del(`/anuncios/${jogo.idAnuncio}`)).status).toBe(409);

    const r = await cancelar(dono, jogo.idPartida, { reabrirAnuncio: false });
    expect(r.status).toBe(200);
    expect(r.body.meta.anuncioReaberto).toBe(false);
    expect(await statusNoBanco(jogo.idAnuncio)).toBe('encerrado');
    expect(await naBusca(c, jogo.idAnuncio)).toBe(false);
    expect((await desafiar(c, jogo.idAnuncio)).status).toBe(409);
    const paraDono = (await avisosDeCancelamento(jogo.idPartida)).find((n) => n.para === dono.idUsuario)!;
    expect(paraDono.mensagem).toContain('não recebe novos desafios');
    // Sem partida ativa, o dono pode excluir (encerrar de vez) o anúncio.
    expect((await api(dono).del(`/anuncios/${jogo.idAnuncio}`)).status).toBe(204);
    // A partida cancelada continua no histórico dos dois.
    for (const quem of [dono, b]) {
      expect((await api(quem).get(`/partidas/${jogo.idPartida}`)).body.data.status).toBe('cancelada');
    }

    // Quem desafiou pede para não reabrir: não vale (o anúncio é do outro time).
    const [dono2, b2] = [await conta('Dono C4'), await conta('Time B4')];
    const jogo2 = await jogoConfirmado(dono2, b2);
    const r2 = await cancelar(b2, jogo2.idPartida, { reabrirAnuncio: false });
    expect(r2.body.meta.anuncioReaberto).toBe(true);
    expect(await statusNoBanco(jogo2.idAnuncio)).toBe('ativo');
  });

  it('D: solicitações encerradas no aceite não voltam com o cancelamento', async () => {
    const [dono, b, c, d] = [await conta('Dono D'), await conta('Time B5'), await conta('Time C5'), await conta('Time D5')];
    const { idAnuncio } = await anunciar(dono);
    const sB = await desafiar(b, idAnuncio);
    const sC = await desafiar(c, idAnuncio);
    const sD = await desafiar(d, idAnuncio);
    const aceite = await aceitar(dono, sB.id);
    expect(aceite.status).toBe(200);
    const estado = async (id: string) =>
      (await pool.query('SELECT status, motivo_encerramento AS motivo FROM solicitacoes_confronto WHERE id_solicitacao = ?', [id]))[0][0];
    for (const s of [sC, sD]) expect(await estado(s.id)).toEqual({ status: 'encerrada', motivo: 'Partida confirmada com outro time.' });

    expect((await cancelar(dono, aceite.body.data.idPartida)).body.meta.anuncioReaberto).toBe(true);
    // Continuam encerradas, e não podem ser aceitas.
    for (const s of [sC, sD]) expect((await estado(s.id)).status).toBe('encerrada');
    expect((await aceitar(dono, sC.id)).status).toBe(409);
    expect(await estado(sB.id)).toMatchObject({ status: 'confirmada' }); // o aceite de B é histórico
    // C pode pedir de novo: um pedido novo, separado do antigo.
    const sC2 = await desafiar(c, idAnuncio);
    expect(sC2.status).toBe(201);
    expect(sC2.id).not.toBe(sC.id);
    const lista = (await api(dono).get(`/anuncios/${idAnuncio}/solicitacoes`)).body.data as any[];
    expect(lista.map((s) => s.status)).toEqual(['confirmada', 'encerrada', 'encerrada', 'pendente']);
    // Meus Desafios do C: o pedido antigo (encerrado, com motivo) e o novo.
    const meus = (await api(c).get('/solicitacoes/minhas?papel=solicitante')).body.data as any[];
    const doAnuncio = meus.filter((s) => s.anuncio.idAnuncio === idAnuncio);
    expect(doAnuncio.map((s) => [s.status, s.motivoEncerramento]).sort()).toEqual([
      ['encerrada', 'Partida confirmada com outro time.'], ['pendente', null],
    ]);
  });

  it('E: aceites simultâneos confirmam só um; cancelamentos simultâneos cancelam uma vez', async () => {
    const [dono, b, c] = [await conta('Dono E'), await conta('Time B6'), await conta('Time C6')];
    const { idAnuncio } = await anunciar(dono);
    const sB = await desafiar(b, idAnuncio);
    const sC = await desafiar(c, idAnuncio);
    const aceites = await Promise.all([aceitar(dono, sB.id), aceitar(dono, sC.id)]);
    expect(aceites.map((r) => r.status).sort()).toEqual([200, 409]);
    const [ativas] = await pool.query("SELECT id_partida FROM partidas WHERE id_anuncio = ? AND status = 'confirmada'", [idAnuncio]);
    expect(ativas).toHaveLength(1);
    const idPartida = ativas[0].id_partida;

    const cancelamentos = await Promise.all([cancelar(dono, idPartida), cancelar(b, idPartida), cancelar(c, idPartida)]);
    const codigos = cancelamentos.map((r) => r.status);
    expect(codigos.filter((s) => s === 200)).toHaveLength(1);
    expect(codigos.filter((s) => s !== 200).every((s) => s === 409 || s === 404)).toBe(true);
    expect(await avisosDeCancelamento(idPartida)).toHaveLength(2);
    expect(await statusNoBanco(idAnuncio)).toBe('ativo');

    // Reaberto: dois novos pedidos e aceites simultâneos de novo -> uma única partida ativa.
    const [x, y] = [await conta('Time X6'), await conta('Time Y6')];
    const sX = await desafiar(x, idAnuncio);
    const sY = await desafiar(y, idAnuncio);
    const novos = await Promise.all([aceitar(dono, sX.id), aceitar(dono, sY.id)]);
    expect(novos.map((r) => r.status).sort()).toEqual([200, 409]);
    const [[n]] = await pool.query("SELECT COUNT(*) AS n FROM partidas WHERE id_anuncio = ? AND chave_ativa = 1", [idAnuncio]);
    expect(n.n).toBe(1);
  });

  it('o banco garante uma partida ativa por anúncio e só reabre quando pode', async () => {
    const [dono, b] = [await conta('Dono F'), await conta('Time B7')];
    const jogo = await jogoConfirmado(dono, b);
    // Reabrir com a partida ainda ativa: o gatilho recusa.
    await expect(pool.query("UPDATE anuncios_partidas SET status = 'ativo' WHERE id_anuncio = ?", [jogo.idAnuncio]))
      .rejects.toThrow(/não pode ser reaberto/);
    expect(await statusNoBanco(jogo.idAnuncio)).toBe('encerrado');
  });
});
