import { randomBytes, randomUUID } from 'node:crypto';
import request from 'supertest';
import { afterAll, beforeAll, beforeEach, describe, expect, it } from 'vitest';
import { comLocalGoogle } from './dados-teste.js';

/**
 * Bloco 3: push imediato. Cada evento real da API acorda a fila logo depois
 * do COMMIT — sem esperar a varredura periódica, que aqui nem roda. O Firebase
 * é substituído por um provedor de teste (nada sai da máquina) que anota a hora
 * de cada chamada. O despertador só processa envios das contas criadas por
 * este arquivo (teste.homologacao.*@example.com, que permanecem no banco).
 */
const ativo = process.env.TESTE_INTEGRACAO === '1';
if (ativo && (process.env.DB_PORT ?? '3306') === '3306' && process.env.TESTE_BANCO_REAL_AUTORIZADO !== '1') {
  throw new Error('Testes de integração bloqueados no servidor padrão: defina TESTE_BANCO_REAL_AUTORIZADO=1 para rodar nele.');
}

type Conta = { token: string; idUsuario: string; idTime: string; nomeTime: string; aparelho: string };
type Chamada = { quando: number; tokens: string[]; mensagem: any };

class ProvedorDeTeste {
  readonly nome = 'teste';
  chamadas: Chamada[] = [];
  falhaGeral: Error | null = null;
  async enviar(tokens: string[], mensagem: any) {
    if (this.falhaGeral) throw this.falhaGeral;
    // Uma chamada real ao FCM leva dezenas de milissegundos.
    await new Promise((r) => setTimeout(r, 30));
    this.chamadas.push({ quando: Date.now(), tokens, mensagem });
    return tokens.map((token) => ({ token, ok: true }));
  }
}

const tokenFcm = () => `teste-${randomBytes(24).toString('base64url')}:APA91b${randomBytes(30).toString('base64url')}`;
const H = 3_600_000;

describe.runIf(ativo)('push em tempo real: eventos da API → Firebase', () => {
  let app: any;
  let pool: any;
  let push: typeof import('../src/services/push.js');
  let processarLembretes: typeof import('../src/services/lembretes.js').processarLembretes;
  let provedor: ProvedorDeTeste;
  const contas: string[] = [];
  /** Tempos medidos, impressos no fim. */
  const medidas: { evento: string; api_ate_firebase_ms: number; fila_ms: number; total_db_ms: number }[] = [];

  async function novaConta(nomeTime: string, aparelhos = 1): Promise<Conta> {
    const email = `teste.homologacao.${randomUUID()}@example.com`;
    const r = await request(app).post('/api/auth/cadastro').send({
      usuario: { nome: `Capitão ${nomeTime}`, email, senha: 'senha-de-teste-123', cidade: 'São Paulo', siglaEstado: 'SP' },
      time: { nome: nomeTime, idsModalidades: [1], idCategoriaEtaria: 4, cidade: 'São Paulo', siglaEstado: 'SP' },
    });
    expect(r.status).toBe(201);
    contas.push(r.body.data.usuario.idUsuario);
    const c = {
      token: r.body.data.token,
      idUsuario: r.body.data.usuario.idUsuario,
      idTime: r.body.data.time?.idTime,
      nomeTime,
      aparelho: tokenFcm(),
    };
    for (let i = 0; i < aparelhos; i++) {
      await api(c).put('/dispositivos').send({ token: i === 0 ? c.aparelho : tokenFcm(), plataforma: 'android', permitido: true }).expect(200);
    }
    return c;
  }

  const api = (c: { token: string }) => ({
    get: (p: string) => request(app).get(`/api${p}`).set('Authorization', `Bearer ${c.token}`),
    put: (p: string) => request(app).put(`/api${p}`).set('Authorization', `Bearer ${c.token}`),
    post: (p: string) => request(app).post(`/api${p}`).set('Authorization', `Bearer ${c.token}`),
    patch: (p: string) => request(app).patch(`/api${p}`).set('Authorization', `Bearer ${c.token}`),
  });

  async function publicar(dono: Conta, inicio = new Date(Date.now() + 9 * 86_400_000)) {
    const r = await api(dono).post('/anuncios').send(await comLocalGoogle(dono.idUsuario, {
      idModalidade: 1, idNivelTecnico: 2, dataHoraInicio: inicio.toISOString(), duracaoMinutos: 90,
      cidade: 'São Paulo', siglaEstado: 'SP', nomeLocal: 'Arena Tempo Real',
    }));
    expect(r.status).toBe(201);
    return r.body.data.idAnuncio as string;
  }
  async function desafiar(c: Conta, idAnuncio: string) {
    const r = await api(c).post('/solicitacoes').send({ idAnuncio });
    expect(r.status).toBe(201);
    return r.body.data.idSolicitacao as string;
  }

  /** Espera o push (no provedor) que satisfaz o filtro; falha se não vier a tempo. */
  async function esperarPush(filtro: (c: Chamada) => boolean, limiteMs = 3000) {
    const fim = Date.now() + limiteMs;
    for (;;) {
      const achou = provedor.chamadas.find(filtro);
      if (achou) return achou;
      if (Date.now() > fim) throw new Error('push não chegou ao provedor a tempo');
      await new Promise((r) => setTimeout(r, 5));
    }
  }
  const para = (c: Conta, tipo: string) => (ch: Chamada) => ch.tokens.includes(c.aparelho) && ch.mensagem.dados.tipo === tipo;
  /** Fila parada: nada em processamento para as contas do teste. */
  const filaParada = async () => {
    await push.acordarFilaPush();
    await new Promise((r) => setTimeout(r, 50));
    await push.acordarFilaPush();
  };

  /** Executa a ação, espera o push e registra os tempos (API concluída → provedor; e no banco). */
  async function medir(evento: string, acao: () => Promise<unknown>, filtro: (c: Chamada) => boolean) {
    await acao();
    const concluida = Date.now();
    const chamada = await esperarPush(filtro);
    const [[e]] = await pool.query(
      `SELECT TIMESTAMPDIFF(MICROSECOND, data_criacao, data_inicio_processamento) / 1000 AS fila_ms,
              TIMESTAMPDIFF(MICROSECOND, data_criacao, data_conclusao) / 1000 AS total_ms, tentativas, status
         FROM envios_push WHERE id_notificacao = ?`,
      [chamada.mensagem.dados.idNotificacao],
    );
    // Concluído no banco logo depois da resposta do provedor.
    for (let i = 0; i < 100 && e.status !== 'enviado'; i++) {
      await new Promise((r) => setTimeout(r, 5));
      Object.assign(e, (await pool.query('SELECT status, tentativas, TIMESTAMPDIFF(MICROSECOND, data_criacao, data_conclusao) / 1000 AS total_ms FROM envios_push WHERE id_notificacao = ?', [chamada.mensagem.dados.idNotificacao]))[0][0]);
    }
    expect(e).toMatchObject({ status: 'enviado', tentativas: 1 });
    const m = {
      evento,
      api_ate_firebase_ms: chamada.quando - concluida,
      fila_ms: Math.round(Number(e.fila_ms)),
      total_db_ms: Math.round(Number(e.total_ms)),
    };
    medidas.push(m);
    // Sem varredura periódica neste teste: só o despertador explica a rapidez.
    expect(m.api_ate_firebase_ms).toBeLessThan(1500);
    return chamada;
  }

  const enviosDe = async (c: Conta, tipo?: string) =>
    (
      await pool.query(
        `SELECT e.status, e.ultimo_erro, n.tipo FROM envios_push e JOIN notificacoes n USING (id_notificacao)
          WHERE n.id_usuario_destinatario = ? ${tipo ? 'AND n.tipo = ?' : ''}`,
        tipo ? [c.idUsuario, tipo] : [c.idUsuario],
      )
    )[0];

  beforeAll(async () => {
    app = (await import('../src/app.js')).createApp();
    ({ pool } = await import('../src/config/db.js'));
    push = await import('../src/services/push.js');
    ({ processarLembretes } = await import('../src/services/lembretes.js'));
    push.ligarDespertadorPush({ apenasUsuarios: contas });
  });

  beforeEach(() => {
    provedor = new ProvedorDeTeste();
    push.definirEnviadorPush(provedor);
  });

  afterAll(async () => {
    await push?.desligarDespertadorPush();
    push?.definirEnviadorPush(undefined);
    if (medidas.length) {
      console.log('\nTempos medidos (provedor de teste no lugar do Firebase):');
      console.table(medidas);
    }
    await pool?.end();
  });

  it('desafio recebido, aceito, encerrado, conflito de horário e recusa: na hora e só aos destinatários', async () => {
    const dono = await novaConta('TR Dono');
    const outroDono = await novaConta('TR Outro Dono');
    const joga = await novaConta('TR Joga', 2); // dois aparelhos
    const perdedor = await novaConta('TR Perdedor');
    const recusado = await novaConta('TR Recusado');
    const inicio = new Date(Date.now() + 10 * 86_400_000);
    inicio.setUTCSeconds(0, 0);
    const anuncio = await publicar(dono, inicio);
    const mesmoHorario = await publicar(outroDono, inicio);

    // Novo desafio recebido → dono do anúncio.
    const recebido = await medir('desafio recebido', () => desafiar(joga, anuncio), para(dono, 'solicitacao_recebida'));
    expect(recebido.mensagem.entrega).toEqual({ prioridade: 'high', canal: 'joga_contra_avisos', validadeS: 86_400 });
    const sPerdedor = await desafiar(perdedor, anuncio);
    await desafiar(joga, mesmoHorario);
    const sJoga = (await api(joga).get('/solicitacoes/minhas?papel=solicitante')).body.data.find(
      (s: any) => s.anuncio.idAnuncio === anuncio,
    ).idSolicitacao;

    // Aceite → "Desafio aceito!" ao desafiante, nos dois aparelhos.
    const aceito = await medir(
      'desafio aceito',
      () => api(dono).patch(`/solicitacoes/${sJoga}/confirmar`).expect(200),
      para(joga, 'partida_confirmada'),
    );
    expect(aceito.tokens).toHaveLength(2);
    expect(aceito.mensagem.dados.referenciaTipo).toBe('partida');
    // Mesma transação: o outro desafiante e o conflito de horário do Joga.
    await esperarPush(para(perdedor, 'solicitacao_encerrada'));
    await esperarPush(para(joga, 'solicitacao_encerrada'));
    await filaParada();
    // Quem aceitou não recebe push da própria ação (registro já lido).
    expect(provedor.chamadas.filter((c) => c.tokens.includes(dono.aparelho) && c.mensagem.dados.tipo !== 'solicitacao_recebida')).toEqual([]);
    expect(provedor.chamadas.some((c) => c.tokens.includes(outroDono.aparelho) && c.mensagem.dados.tipo === 'partida_confirmada')).toBe(false);
    // Um push por notificação, nunca repetido.
    const ids = provedor.chamadas.map((c) => c.mensagem.dados.idNotificacao);
    expect(new Set(ids).size).toBe(ids.length);
    expect(sPerdedor).toBeTruthy();

    // Recusa → desafiante recusado.
    const outro = await publicar(outroDono);
    const sRecusado = await desafiar(recusado, outro);
    await medir(
      'desafio recusado',
      () => api(outroDono).patch(`/solicitacoes/${sRecusado}/recusar`).expect(200),
      para(recusado, 'solicitacao_recusada'),
    );
  });

  it('mensagem: push com o chat fechado; nenhum com a conversa aberta', async () => {
    const dono = await novaConta('TR Chat Dono');
    const joga = await novaConta('TR Chat Joga');
    const s = await desafiar(joga, await publicar(dono));
    await api(dono).patch(`/solicitacoes/${s}/confirmar`).expect(200);
    await filaParada();

    const chamada = await medir(
      'nova mensagem (chat fechado)',
      () => api(dono).post(`/solicitacoes/${s}/mensagens`).send({ texto: 'Bora!' }).expect(201),
      para(joga, 'mensagem_recebida'),
    );
    expect(chamada.mensagem.dados).toMatchObject({ referenciaTipo: 'solicitacao', referenciaId: s });
    expect(JSON.stringify(chamada.mensagem)).not.toContain('Bora!');

    // Destinatário com a conversa aberta (consultar marca a presença).
    await api(joga).get(`/solicitacoes/${s}/mensagens`).expect(200);
    const antes = provedor.chamadas.length;
    await api(dono).post(`/solicitacoes/${s}/mensagens`).send({ texto: 'Chegando.' }).expect(201);
    await filaParada();
    expect(provedor.chamadas.length).toBe(antes);
  });

  it('cancelamento: só o outro capitão, lembrete na fila não sai, anúncio reaberto', async () => {
    const dono = await novaConta('TR Cancela Dono');
    const joga = await novaConta('TR Cancela Joga');
    const estranho = await novaConta('TR Estranho');
    const inicio = new Date(Date.now() + 9 * 86_400_000);
    const idAnuncio = await publicar(dono, inicio);
    const s = await desafiar(joga, idAnuncio);
    await api(dono).patch(`/solicitacoes/${s}/confirmar`).expect(200);
    await filaParada();
    const [[{ id_partida: idPartida }]] = await pool.query('SELECT id_partida FROM partidas WHERE id_solicitacao = ?', [s]);

    // Lembrete de 2 h já na fila (gerado sem acordar a fila) quando o jogo é cancelado.
    expect(await processarLembretes({ agora: new Date(new Date(inicio).getTime() - 2 * H + 60_000), apenasPartidas: [idPartida] })).toEqual({ '2h': 1 });
    provedor.chamadas = [];

    await medir(
      'jogo cancelado',
      () => api(joga).patch(`/partidas/${idPartida}/cancelar`).send({ motivo: 'Chuva' }).expect(200),
      para(dono, 'partida_cancelada'),
    );
    await filaParada();
    expect(provedor.chamadas.map((c) => c.mensagem.dados.tipo)).toEqual(['partida_cancelada']);
    expect(provedor.chamadas.some((c) => c.tokens.includes(joga.aparelho) || c.tokens.includes(estranho.aparelho))).toBe(false);
    expect(await enviosDe(dono, 'lembrete_partida')).toEqual([{ status: 'ignorado', ultimo_erro: 'partida_nao_confirmada', tipo: 'lembrete_partida' }]);
    expect(await enviosDe(joga, 'lembrete_partida')).toEqual([{ status: 'ignorado', ultimo_erro: 'partida_nao_confirmada', tipo: 'lembrete_partida' }]);
    // Lembretes futuros não são criados; o anúncio voltou a receber desafios.
    expect(await processarLembretes({ agora: new Date(new Date(inicio).getTime() - 29 * 60_000), apenasPartidas: [idPartida] })).toEqual({});
    expect((await api(dono).get(`/anuncios/${idAnuncio}`)).body.data.status).toBe('ativo');
    // A reabertura não avisa ninguém além do dono (dentro do próprio cancelamento).
    expect(await enviosDe(estranho)).toEqual([]);
  });

  it('preferências desativadas: sem push, com o registro na central', async () => {
    const dono = await novaConta('TR Pref Dono');
    const joga = await novaConta('TR Pref Joga');
    await api(dono).put('/notificacoes/preferencias').send({ desafios: false }).expect(200);
    await api(joga).put('/notificacoes/preferencias').send({ chat: false, jogos: false }).expect(200);
    const s = await desafiar(joga, await publicar(dono));
    await api(dono).patch(`/solicitacoes/${s}/confirmar`).expect(200);
    await api(dono).post(`/solicitacoes/${s}/mensagens`).send({ texto: 'Oi' }).expect(201);
    await filaParada();
    expect(provedor.chamadas.filter((c) => c.tokens.includes(dono.aparelho) || c.tokens.includes(joga.aparelho))).toEqual([]);
    const central = async (c: Conta) => (await api(c).get('/notificacoes')).body.data.map((n: any) => [n.tipo, n.lida]);
    expect(await central(dono)).toContainEqual(['solicitacao_recebida', true]);
    expect(await central(joga)).toEqual(expect.arrayContaining([['partida_confirmada', true], ['mensagem_recebida', true]]));
    // Persistem (a preferência fica no servidor).
    expect((await api(joga).get('/notificacoes/preferencias')).body.data).toMatchObject({ chat: false, jogos: false });
  });

  it('Firebase fora do ar: operação concluída, notificação na central, envio sai ao voltar', async () => {
    const dono = await novaConta('TR Falha Dono');
    const joga = await novaConta('TR Falha Joga');
    provedor.falhaGeral = Object.assign(new Error('fora'), { code: 'messaging/unavailable' });
    const s = await desafiar(joga, await publicar(dono));
    await filaParada();
    const [[e]] = await pool.query(
      `SELECT e.id_envio, e.status, e.tentativas, e.ultimo_erro FROM envios_push e JOIN notificacoes n USING (id_notificacao)
        WHERE n.id_usuario_destinatario = ? AND n.tipo = 'solicitacao_recebida'`,
      [dono.idUsuario],
    );
    expect(e).toMatchObject({ status: 'pendente', tentativas: 1, ultimo_erro: 'messaging/unavailable' });
    expect((await api(dono).get('/notificacoes')).body.data[0]).toMatchObject({ tipo: 'solicitacao_recebida', lida: false });
    expect((await api(joga).get(`/solicitacoes/${s}`)).status).toBe(200);

    // Firebase de volta e a espera da nova tentativa vencida (só este envio de teste).
    provedor.falhaGeral = null;
    await pool.query('UPDATE envios_push SET proxima_tentativa = UTC_TIMESTAMP(3) WHERE id_envio = ?', [e.id_envio]);
    await push.acordarFilaPush();
    await esperarPush(para(dono, 'solicitacao_recebida'));
    expect((await pool.query('SELECT status, tentativas FROM envios_push WHERE id_envio = ?', [e.id_envio]))[0][0]).toEqual({ status: 'enviado', tentativas: 2 });
  });

  it('servidor reiniciado no meio do envio: o envio reservado volta e sai uma vez', async () => {
    const dono = await novaConta('TR Reinicio Dono');
    const joga = await novaConta('TR Reinicio Joga');
    provedor.falhaGeral = new Error('servidor caiu'); // nada sai antes da "queda"
    await desafiar(joga, await publicar(dono));
    await filaParada();
    // Simula a reserva de um servidor que caiu (status enviando, reserva vencida).
    const [[{ id_envio: idEnvio }]] = await pool.query(
      `SELECT e.id_envio FROM envios_push e JOIN notificacoes n USING (id_notificacao)
        WHERE n.id_usuario_destinatario = ? AND n.tipo = 'solicitacao_recebida'`,
      [dono.idUsuario],
    );
    await pool.query("UPDATE envios_push SET status = 'enviando', proxima_tentativa = UTC_TIMESTAMP(3) WHERE id_envio = ?", [idEnvio]);
    provedor.falhaGeral = null;
    // Na subida, agendarFilaPush acorda a fila; aqui, duas vezes ao mesmo tempo.
    await Promise.all([push.acordarFilaPush(), push.acordarFilaPush(), push.acordarFilaPush()]);
    await filaParada();
    expect(provedor.chamadas.filter(para(dono, 'solicitacao_recebida'))).toHaveLength(1);
    expect((await pool.query('SELECT status FROM envios_push WHERE id_envio = ?', [idEnvio]))[0][0].status).toBe('enviado');
  });

  it('eventos simultâneos: cada notificação vira exatamente um push', async () => {
    const dono = await novaConta('TR Rajada Dono');
    const desafiantes = await Promise.all([1, 2, 3, 4, 5].map((i) => novaConta(`TR Rajada ${i}`)));
    const idAnuncio = await publicar(dono);
    await Promise.all(desafiantes.map((d) => desafiar(d, idAnuncio)));
    const fim = Date.now() + 3000;
    while (provedor.chamadas.filter(para(dono, 'solicitacao_recebida')).length < 5 && Date.now() < fim) {
      await new Promise((r) => setTimeout(r, 10));
    }
    await filaParada();
    const doDono = provedor.chamadas.filter(para(dono, 'solicitacao_recebida'));
    expect(doDono).toHaveLength(5);
    expect(new Set(doDono.map((c) => c.mensagem.dados.idNotificacao)).size).toBe(5);
  });

  it('prioridade por tipo: urgente no canal de alerta; o resto, normal no canal geral', () => {
    const urgente = { prioridade: 'high', canal: 'joga_contra_avisos', validadeS: 86_400 };
    for (const tipo of ['solicitacao_recebida', 'partida_confirmada', 'solicitacao_recusada', 'solicitacao_encerrada', 'partida_cancelada', 'mensagem_recebida']) {
      expect(push.entregaDaNotificacao(tipo)).toEqual(urgente);
    }
    for (const tipo of ['anuncio_expirando', 'avaliacao_pendente', 'aviso']) {
      expect(push.entregaDaNotificacao(tipo)).toEqual({ prioridade: 'normal', canal: 'joga_contra_geral', validadeS: 86_400 });
    }
    expect(push.entregaDaNotificacao('lembrete_partida', 'lembrete_24h:x:1')).toEqual({ prioridade: 'normal', canal: 'joga_contra_geral', validadeS: 3600 });
    expect(push.entregaDaNotificacao('lembrete_partida', 'lembrete_2h:x:1')).toEqual({ prioridade: 'high', canal: 'joga_contra_avisos', validadeS: 3600 });
    expect(push.entregaDaNotificacao('lembrete_partida', 'lembrete_30min:x:1')).toEqual({ prioridade: 'high', canal: 'joga_contra_avisos', validadeS: 3600 });
  });
});
