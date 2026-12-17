import { randomBytes, randomUUID } from 'node:crypto';
import request from 'supertest';
import { afterAll, beforeAll, describe, expect, it } from 'vitest';
import { comLocalGoogle } from './dados-teste.js';

/**
 * Encerramento automático pela duração e avaliação entre as equipes.
 * API + MySQL real, só contas de teste (teste.homologacao.*@example.com), que
 * permanecem no banco. O relógio é injetado em processarEncerramentos (nada de
 * esperar horas) e cada chamada fica restrita às partidas do próprio teste.
 * Push: provedor de teste no lugar do Firebase (nada sai da máquina).
 */
const ativo = process.env.TESTE_INTEGRACAO === '1';
if (ativo && (process.env.DB_PORT ?? '3306') === '3306' && process.env.TESTE_BANCO_REAL_AUTORIZADO !== '1') {
  throw new Error('Testes de integração bloqueados no servidor padrão: defina TESTE_BANCO_REAL_AUTORIZADO=1 para rodar nele.');
}

type Conta = { token: string; idUsuario: string; idTime: string; nome: string };
const MIN = 60_000;
const H = 60 * MIN;
const tokenFcm = () => `teste-${randomBytes(24).toString('base64url')}:APA91b${randomBytes(30).toString('base64url')}`;

class ProvedorDeTeste {
  readonly nome = 'teste';
  envios: { tokens: string[]; mensagem: any }[] = [];
  async enviar(tokens: string[], mensagem: any) {
    this.envios.push({ tokens, mensagem });
    return tokens.map((token) => ({ token, ok: true }));
  }
}

describe.runIf(ativo)('encerramento automático e avaliação entre equipes', () => {
  let app: any;
  let pool: any;
  let encerrar: (o: { agora?: Date; apenasPartidas?: string[] }) => Promise<{ concluidas: number }>;
  let push: any;
  const marca = `Fim${randomUUID().slice(0, 6)}`;
  const contas: string[] = [];

  async function conta(rotulo: string): Promise<Conta> {
    const nome = `${marca} ${rotulo}`;
    const r = await request(app).post('/api/auth/cadastro').send({
      usuario: { nome: `Capitão ${rotulo}`, email: `teste.homologacao.${randomUUID()}@example.com`, senha: 'senha-de-teste-123', cidade: 'Cascavel', siglaEstado: 'PR' },
      time: { nome, idsModalidades: [1], idCategoriaEtaria: 4, cidade: 'Cascavel', siglaEstado: 'PR' },
    });
    expect(r.status).toBe(201);
    const c = { token: r.body.data.token, idUsuario: r.body.data.usuario.idUsuario, idTime: r.body.data.time.idTime, nome };
    contas.push(c.idUsuario);
    await api(c).put('/dispositivos').send({ token: tokenFcm(), plataforma: 'android', permitido: true }).expect(200);
    return c;
  }
  const api = (c: Conta) => ({
    get: (p: string) => request(app).get(`/api${p}`).set('Authorization', `Bearer ${c.token}`),
    post: (p: string) => request(app).post(`/api${p}`).set('Authorization', `Bearer ${c.token}`),
    put: (p: string) => request(app).put(`/api${p}`).set('Authorization', `Bearer ${c.token}`),
    patch: (p: string) => request(app).patch(`/api${p}`).set('Authorization', `Bearer ${c.token}`),
  });

  /**
   * Partida confirmada entre `dono` e `rival`, em data e hora LOCAIS de
   * Cascavel/PR (UTC-3), `dias` à frente. Devolve o início em UTC.
   */
  async function partida(dono: Conta, rival: Conta, o: { hora?: string; duracao?: number; dias?: number } = {}) {
    const dia = new Date(Date.now() + (o.dias ?? 20) * 24 * H).toISOString().slice(0, 10);
    const local = `${dia}T${o.hora ?? '21:00'}`;
    const a = await api(dono).post('/anuncios').send(await comLocalGoogle(dono.idUsuario, {
      idModalidade: 1, idNivelTecnico: 2, quantidadeJogadores: 7, duracaoMinutos: o.duracao ?? 60,
      dataHoraLocal: local, cidade: 'Cascavel', siglaEstado: 'PR', nomeLocal: `Arena ${marca}`,
    }));
    expect(a.status).toBe(201);
    const s = await api(rival).post('/solicitacoes').send({ idAnuncio: a.body.data.idAnuncio });
    expect(s.status).toBe(201);
    const c = await api(dono).patch(`/solicitacoes/${s.body.data.idSolicitacao}/confirmar`);
    expect(c.status).toBe(200);
    const idPartida = c.body.data.idPartida as string;
    const inicio = new Date((await api(dono).get(`/partidas/${idPartida}`)).body.data.dataHoraInicio);
    return { idPartida, inicio, idAnuncio: a.body.data.idAnuncio as string, local };
  }
  /** Conclui pelo relógio dado, só esta partida. */
  const concluir = (idPartida: string, agora: Date) => encerrar({ agora, apenasPartidas: [idPartida] });
  const concluirNoFim = async (p: { idPartida: string; inicio: Date }, duracao = 60) =>
    expect((await concluir(p.idPartida, new Date(p.inicio.getTime() + duracao * MIN))).concluidas).toBe(1);
  const avaliar = (c: Conta, idPartida: string, corpo: object) => api(c).post(`/partidas/${idPartida}/avaliacoes`).send(corpo);
  const convites = async (idPartida: string) =>
    (
      await pool.query(
        `SELECT n.id_usuario_destinatario AS para, n.titulo, n.mensagem, n.chave_evento AS chave,
                n.data_leitura IS NOT NULL AS lida, e.status AS push
           FROM notificacoes n LEFT JOIN envios_push e USING (id_notificacao)
          WHERE n.id_partida = ? AND n.tipo = 'avaliacao_pendente' ORDER BY n.id_usuario_destinatario`,
        [idPartida],
      )
    )[0] as any[];

  beforeAll(async () => {
    app = (await import('../src/app.js')).createApp();
    ({ pool } = await import('../src/config/db.js'));
    ({ processarEncerramentos: encerrar } = await import('../src/services/encerramento.js'));
    push = await import('../src/services/push.js');
  });
  afterAll(async () => {
    push?.definirEnviadorPush(undefined);
    await pool?.end();
  });

  it('cálculo do fim: 21:00 + 30 min, 21:00 + 60 min e 23:30 + 90 min (01:00 do dia seguinte), no horário local', async () => {
    const [dono, rival] = [await conta('Calc A'), await conta('Calc B')];
    const casos = [
      { hora: '21:00', duracao: 30, fim: '21:30', dias: 20 },
      { hora: '21:00', duracao: 60, fim: '22:00', dias: 21 },
      { hora: '23:30', duracao: 90, fim: '01:00', dias: 22 },
    ];
    for (const caso of casos) {
      const p = await partida(dono, rival, caso);
      const dados = (await api(dono).get(`/partidas/${p.idPartida}`)).body.data;
      expect(dados.duracaoMinutos).toBe(caso.duracao);
      expect(new Date(dados.dataHoraFimPrevista).getTime() - p.inicio.getTime()).toBe(caso.duracao * MIN);
      const diaFim = caso.fim === '01:00'
        ? new Date(new Date(`${p.local.slice(0, 10)}T12:00:00Z`).getTime() + 24 * H).toISOString().slice(0, 10)
        : p.local.slice(0, 10);
      expect(dados.dataHoraFimLocal).toBe(`${diaFim}T${caso.fim}:00`);
      // A duração foi copiada para a partida no aceite.
      const [[linha]] = await pool.query('SELECT duracao_minutos FROM partidas WHERE id_partida = ?', [p.idPartida]);
      expect(linha.duracao_minutos).toBe(caso.duracao);
    }
  });

  it('encerra no fim previsto: Concluído, sai dos jogos ativos, entra no histórico e convida os dois capitães (uma vez)', async () => {
    const provedor = new ProvedorDeTeste();
    push.definirEnviadorPush(provedor);
    const [dono, rival] = [await conta('Dono'), await conta('Rival')];
    const p = await partida(dono, rival, { duracao: 60 });
    const fim = new Date(p.inicio.getTime() + 60 * MIN);

    // Um minuto antes do fim: nada muda.
    expect((await concluir(p.idPartida, new Date(fim.getTime() - MIN))).concluidas).toBe(0);
    expect((await api(dono).get(`/partidas/${p.idPartida}`)).body.data.status).toBe('confirmada');
    expect(await convites(p.idPartida)).toEqual([]);

    // No fim previsto: concluída.
    expect((await concluir(p.idPartida, fim)).concluidas).toBe(1);
    const concluida = (await api(dono).get(`/partidas/${p.idPartida}`)).body.data;
    expect(concluida).toMatchObject({ status: 'realizada', avaliacaoPendente: true, minhaAvaliacao: null });
    expect(concluida.dataRealizacao).toBe(fim.toISOString());
    // Fora dos jogos ativos (próxima partida) e no histórico dos dois.
    expect((await api(dono).get('/partidas/proxima')).body.data?.idPartida).not.toBe(p.idPartida);
    for (const c of [dono, rival]) {
      const historico = (await api(c).get('/partidas/historico')).body.data as any[];
      expect(historico.map((x) => x.idPartida)).toContain(p.idPartida);
      expect(historico.every((x) => x.status === 'realizada')).toBe(true);
      const pendentes = (await api(c).get('/partidas/avaliacoes/pendentes')).body.data as any[];
      expect(pendentes.map((x) => x.idPartida)).toEqual([p.idPartida]);
    }

    // Um convite por capitão, com o nome do adversário, na central e na fila de push.
    const avisos = await convites(p.idPartida);
    expect(avisos).toHaveLength(2);
    const doDono = avisos.find((a) => a.para === dono.idUsuario)!;
    expect(doDono).toMatchObject({
      titulo: 'Partida concluída!',
      mensagem: `A partida contra o time ${rival.nome} foi concluída. Avalie a equipe adversária e compartilhe sua experiência.`,
      chave: `partida_concluida:${p.idPartida}`,
      lida: 0,
    });
    expect(avisos.find((a) => a.para === rival.idUsuario)!.mensagem).toContain(`contra o time ${dono.nome}`);
    const naCentral = (await api(rival).get('/notificacoes')).body.data as any[];
    expect(naCentral.find((n) => n.tipo === 'avaliacao_pendente')).toMatchObject({ idPartida: p.idPartida, lida: false });

    await push.processarFilaPush({ apenasUsuarios: [dono.idUsuario, rival.idUsuario] });
    const enviados = provedor.envios.filter(
      (e) => e.mensagem.dados.referenciaId === p.idPartida && e.mensagem.dados.tipo === 'avaliacao_pendente',
    );
    expect(enviados).toHaveLength(2);
    for (const e of enviados) {
      expect(e.mensagem.titulo).toBe('Partida concluída!');
      expect(e.mensagem.dados).toMatchObject({ tipo: 'avaliacao_pendente', referenciaTipo: 'partida', referenciaId: p.idPartida });
    }

    // Repetir (inclusive ao mesmo tempo) não encerra de novo nem duplica avisos.
    const repeticoes = await Promise.all([concluir(p.idPartida, fim), concluir(p.idPartida, new Date(fim.getTime() + H))]);
    expect(repeticoes.map((r) => r.concluidas)).toEqual([0, 0]);
    expect(await convites(p.idPartida)).toHaveLength(2);
    expect((await api(dono).get(`/partidas/${p.idPartida}`)).body.data.dataRealizacao).toBe(fim.toISOString());
  });

  it('duas rotinas simultâneas na mesma partida: uma conclusão e dois avisos', async () => {
    const [dono, rival] = [await conta('Simul A'), await conta('Simul B')];
    const p = await partida(dono, rival, { duracao: 90 });
    const fim = new Date(p.inicio.getTime() + 90 * MIN);
    const r = await Promise.all([concluir(p.idPartida, fim), concluir(p.idPartida, fim), concluir(p.idPartida, fim)]);
    expect(r.reduce((t, x) => t + x.concluidas, 0)).toBe(1);
    expect(await convites(p.idPartida)).toHaveLength(2);
  });

  it('API fora do ar no horário: a partida vencida é encerrada na primeira passada depois da volta', async () => {
    const [dono, rival] = [await conta('Volta A'), await conta('Volta B')];
    const p = await partida(dono, rival, { duracao: 120 });
    const volta = new Date(p.inicio.getTime() + 7 * H); // fim previsto há 5 h
    expect((await concluir(p.idPartida, volta)).concluidas).toBe(1);
    const dados = (await api(dono).get(`/partidas/${p.idPartida}`)).body.data;
    expect(dados.status).toBe('realizada');
    expect(dados.dataRealizacao).toBe(volta.toISOString()); // momento efetivo do encerramento
  });

  it('partida cancelada não é concluída, não gera convite e não pode ser avaliada', async () => {
    const [dono, rival] = [await conta('Canc A'), await conta('Canc B')];
    const p = await partida(dono, rival);
    expect((await api(rival).patch(`/partidas/${p.idPartida}/cancelar`).send({ motivo: 'Chuva' })).status).toBe(200);
    expect((await concluir(p.idPartida, new Date(p.inicio.getTime() + 30 * 24 * H))).concluidas).toBe(0);
    expect((await api(dono).get(`/partidas/${p.idPartida}`)).body.data.status).toBe('cancelada');
    expect(await convites(p.idPartida)).toEqual([]);
    expect((await api(dono).get('/partidas/historico')).body.data.map((x: any) => x.idPartida)).not.toContain(p.idPartida);
    const r = await avaliar(dono, p.idPartida, { nota: 5 });
    expect(r.status).toBe(409);
    expect(r.body.error.message).toBe('Partida cancelada não pode ser avaliada.');
  });

  it('preferência "jogos" desativada: o convite fica registrado já lido e não vira push', async () => {
    const [dono, rival] = [await conta('Pref A'), await conta('Pref B')];
    await api(rival).put('/notificacoes/preferencias').send({ jogos: false }).expect(200);
    const p = await partida(dono, rival);
    await concluirNoFim(p);
    const avisos = await convites(p.idPartida);
    expect(avisos.find((a) => a.para === rival.idUsuario)).toMatchObject({ lida: 1, push: null });
    expect(avisos.find((a) => a.para === dono.idUsuario)).toMatchObject({ lida: 0, push: 'pendente' });
  });

  it('avaliações: cada capitão avalia o adversário de forma independente, com ou sem comentário', async () => {
    const [a, b] = [await conta('Aval A'), await conta('Aval B')];
    const p = await partida(a, b);
    // Antes de concluída: ainda não.
    const cedo = await avaliar(a, p.idPartida, { nota: 5 });
    expect(cedo.status).toBe(409);
    expect(cedo.body.error.message).toBe('A avaliação abre quando a partida for concluída.');
    await concluirNoFim(p);

    // 1 e 5: A avalia B com comentário (acentos e emoji preservados).
    const comentario = 'Ótimo jogo, pontualíssimos e respeitosos! ⚽';
    const ra = await avaliar(a, p.idPartida, { nota: 5, comentario });
    expect(ra.status).toBe(201);
    expect(ra.body.data).toMatchObject({ nota: 5, comentario, doMeuTime: true, timeAvaliado: { idTime: b.idTime } });
    // 3: só A avaliou; para B continua pendente.
    expect((await api(b).get(`/partidas/${p.idPartida}`)).body.data.avaliacaoPendente).toBe(true);
    expect((await api(a).get(`/partidas/${p.idPartida}`)).body.data).toMatchObject({
      avaliacaoPendente: false, avaliadaPeloMeuTime: true, minhaAvaliacao: { nota: 5, comentario },
    });
    // 2 e 4: B avalia A sem comentário (só espaços vira "sem comentário").
    const rb = await avaliar(b, p.idPartida, { nota: 3, comentario: '   ' });
    expect(rb.status).toBe(201);
    expect(rb.body.data).toMatchObject({ nota: 3, comentario: null, timeAvaliado: { idTime: a.idTime } });

    // As duas aparecem para os dois participantes.
    const lista = (await api(b).get(`/partidas/${p.idPartida}/avaliacoes`)).body.data as any[];
    expect(lista.map((x) => [x.timeAvaliador.idTime, x.nota, x.doMeuTime])).toEqual([
      [a.idTime, 5, false],
      [b.idTime, 3, true],
    ]);
    // Persistência no MySQL: avaliador, avaliado, capitão e nota.
    const [linhas] = await pool.query(
      'SELECT id_time_avaliador, id_time_avaliado, id_usuario_avaliador, nota, comentario FROM avaliacoes WHERE id_partida = ? ORDER BY data_criacao',
      [p.idPartida],
    );
    expect(linhas).toEqual([
      { id_time_avaliador: a.idTime, id_time_avaliado: b.idTime, id_usuario_avaliador: a.idUsuario, nota: 5, comentario },
      { id_time_avaliador: b.idTime, id_time_avaliado: a.idTime, id_usuario_avaliador: b.idUsuario, nota: 3, comentario: null },
    ]);
  });

  it('avaliações inválidas: nota fora de 1–5, duplicada, de quem não jogou e da própria equipe', async () => {
    const [a, b, estranho] = [await conta('Inv A'), await conta('Inv B'), await conta('Inv Fora')];
    const p = await partida(a, b);
    await concluirNoFim(p);

    // 6 e 7: notas fora da escala (e não inteiras) são recusadas.
    for (const nota of [0, -1, 6, 3.5]) expect((await avaliar(a, p.idPartida, { nota })).status).toBe(400);
    expect((await avaliar(a, p.idPartida, {})).status).toBe(400);
    expect((await avaliar(a, p.idPartida, { nota: 4, comentario: 'x'.repeat(501) })).status).toBe(400);
    // 9: quem não participou não vê nem avalia a partida.
    expect((await avaliar(estranho, p.idPartida, { nota: 1 })).status).toBe(404);
    expect((await api(estranho).get(`/partidas/${p.idPartida}/avaliacoes`)).status).toBe(404);
    // 10: não dá para avaliar a própria equipe (nem apontar outro time).
    const propria = await avaliar(a, p.idPartida, { nota: 5, idTimeAvaliado: a.idTime });
    expect(propria.status).toBe(400);
    expect((await avaliar(a, p.idPartida, { nota: 5, idTimeAvaliado: estranho.idTime })).status).toBe(400);
    expect((await api(a).get(`/partidas/${p.idPartida}/avaliacoes`)).body.data).toEqual([]);

    // 8: a segunda avaliação é recusada e a primeira não é sobrescrita.
    expect((await avaliar(a, p.idPartida, { nota: 4, comentario: 'Primeira' })).status).toBe(201);
    const dup = await avaliar(a, p.idPartida, { nota: 1, comentario: 'Segunda' });
    expect(dup.status).toBe(409);
    expect(dup.body.error.message).toBe('Seu time já avaliou esta partida.');
    const [[salva]] = await pool.query('SELECT COUNT(*) AS n, MIN(nota) AS nota, MIN(comentario) AS c FROM avaliacoes WHERE id_partida = ? AND id_time_avaliador = ?', [p.idPartida, a.idTime]);
    expect(salva).toMatchObject({ n: 1, nota: 4, c: 'Primeira' });
  });

  it('13: duas requisições simultâneas do mesmo capitão geram uma única avaliação', async () => {
    const [a, b] = [await conta('Conc A'), await conta('Conc B')];
    const p = await partida(a, b);
    await concluirNoFim(p);
    const r = await Promise.all([1, 2, 3].map((n) => avaliar(a, p.idPartida, { nota: n + 2 })));
    expect(r.map((x) => x.status).sort()).toEqual([201, 409, 409]);
    const [[{ n }]] = await pool.query('SELECT COUNT(*) AS n FROM avaliacoes WHERE id_partida = ?', [p.idPartida]);
    expect(n).toBe(1);
  });

  it('12: avaliação posterior pelo histórico; o histórico guarda o nome do time no dia do jogo', async () => {
    const [a, b] = [await conta('Hist A'), await conta('Hist B')];
    const p = await partida(a, b);
    await concluirNoFim(p);
    // O time B muda de nome depois do jogo: o histórico mantém o nome da época.
    expect((await api(b).patch(`/times/${b.idTime}`).send({ nome: `${marca} Renomeado` })).status).toBe(200);
    const doHistorico = ((await api(a).get('/partidas/historico')).body.data as any[]).find((x) => x.idPartida === p.idPartida);
    expect(doHistorico).toMatchObject({ avaliacaoPendente: true, timeAdversario: { idTime: b.idTime, nome: b.nome } });
    expect((await api(a).get('/partidas/avaliacoes/pendentes')).body.data.map((x: any) => x.idPartida)).toEqual([p.idPartida]);

    // Dias depois, avalia pelo histórico.
    expect((await avaliar(a, p.idPartida, { nota: 4 })).status).toBe(201);
    expect((await api(a).get('/partidas/avaliacoes/pendentes')).body.data).toEqual([]);
    const depois = ((await api(a).get('/partidas/historico')).body.data as any[]).find((x) => x.idPartida === p.idPartida);
    expect(depois).toMatchObject({ status: 'realizada', avaliacaoPendente: false, minhaAvaliacao: { nota: 4 } });
  });

  it('reputação: média e quantidade só das avaliações registradas; sem avaliações, sem média', async () => {
    const [alvo, x, y, novato] = [await conta('Rep Alvo'), await conta('Rep X'), await conta('Rep Y'), await conta('Rep Novo')];
    const p1 = await partida(alvo, x, { dias: 20 });
    const p2 = await partida(y, alvo, { dias: 21 });
    await concluirNoFim(p1);
    await concluirNoFim(p2);
    expect((await avaliar(x, p1.idPartida, { nota: 5, comentario: 'Excelente' })).status).toBe(201);
    expect((await avaliar(y, p2.idPartida, { nota: 2 })).status).toBe(201);
    // O alvo avaliar os outros não conta para ele.
    expect((await avaliar(alvo, p1.idPartida, { nota: 1 })).status).toBe(201);

    const rep = (await api(novato).get(`/times/${alvo.idTime}/reputacao`)).body.data;
    expect(rep).toMatchObject({ mediaAvaliacao: 3.5, totalAvaliacoes: 2, distribuicao: { 1: 0, 2: 1, 3: 0, 4: 0, 5: 1 } });
    expect((await api(novato).get(`/times/${alvo.idTime}`)).body.data).toMatchObject({
      mediaAvaliacao: 3.5, totalAvaliacoes: 2, totalPartidasRealizadas: 2,
    });
    const comentarios = (await api(novato).get(`/times/${alvo.idTime}/avaliacoes`)).body.data as any[];
    expect(comentarios.map((c) => [c.nota, c.comentario, c.timeAvaliador.idTime])).toEqual([
      [2, null, y.idTime],
      [5, 'Excelente', x.idTime],
    ]);
    // Time sem avaliações: nenhuma nota automática.
    expect((await api(alvo).get(`/times/${novato.idTime}/reputacao`)).body.data).toMatchObject({
      mediaAvaliacao: null, totalAvaliacoes: 0,
    });
  });
});
