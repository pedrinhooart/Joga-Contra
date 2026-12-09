import { readFileSync } from 'node:fs';
import { env } from '../config/env.js';
import { pool } from '../config/db.js';
import { consultar, emTransacao, type Linha } from './helpers.js';

/**
 * Notificações push (Firebase Cloud Messaging).
 *
 * Padrão outbox: o gatilho gat_notificacoes_depois_inserir põe cada notificação
 * nova e não lida em `envios_push`, na mesma transação do evento. Esta fila é
 * processada aqui, fora da transação: uma falha do Firebase nunca desfaz o
 * evento nem a notificação interna, e o envio é repetido com espera crescente.
 *
 * Rapidez: a API acorda a fila (acordarFilaPush) assim que cada operação é
 * concluída — depois do COMMIT —, então o push sai em milissegundos. A
 * varredura periódica (PUSH_INTERVALO_MS) é só a rede de segurança: novas
 * tentativas, eventos criados fora da API e servidor reiniciado.
 *
 * Conteúdo enviado: título, texto e só identificadores (notificação, tipo e o
 * conteúdo ligado). O app consulta a API com a sessão para abrir os detalhes.
 */
export type MensagemPush = {
  titulo: string;
  corpo: string;
  /** Como o aparelho deve tratar (prioridade, canal e validade). Não vai nos dados. */
  entrega?: Entrega;
  dados: {
    idNotificacao: string;
    tipo: string;
    referenciaTipo: 'solicitacao' | 'partida' | 'anuncio' | '';
    referenciaId: string;
  };
};

/** Resultado por token. `tokenInvalido`: o aparelho não existe mais para o FCM. */
export type ResultadoToken = { token: string; ok: boolean; tokenInvalido?: boolean; erro?: string };

/** Contrato do provedor (Firebase hoje; outro amanhã, sem mudar a fila). */
export interface EnviadorPush {
  readonly nome: string;
  enviar(tokens: string[], mensagem: MensagemPush): Promise<ResultadoToken[]>;
}

/** Códigos do FCM que significam token morto ou de outro projeto: desativa o aparelho. */
const ERROS_TOKEN_INVALIDO = new Set([
  'messaging/installation-id-not-registered',
  'messaging/registration-token-not-registered',
  'messaging/invalid-registration-token',
  'messaging/mismatched-credential',
  'messaging/invalid-recipient',
]);

/** Canais Android criados pelo app (MainActivity.kt). */
export const CANAL_ANDROID = 'joga_contra_avisos';
export const CANAL_ANDROID_GERAL = 'joga_contra_geral';

/**
 * Prioridade por tipo. Alta (acorda o aparelho em Doze, canal com alerta) só
 * para o que pede ação logo: desafio recebido, aceito, recusado ou encerrado,
 * jogo cancelado, nova mensagem e lembretes de 2 h e 30 min. O resto vai com
 * prioridade normal, no canal geral (sem alerta sonoro destacado).
 */
export type Entrega = { prioridade: 'high' | 'normal'; canal: string; validadeS: number };
const TIPOS_URGENTES = new Set([
  'solicitacao_recebida',
  'partida_confirmada',
  'solicitacao_recusada',
  'solicitacao_encerrada',
  'partida_cancelada',
  'mensagem_recebida',
]);
export function entregaDaNotificacao(tipo: string, chaveEvento?: string | null): Entrega {
  if (tipo === 'lembrete_partida') {
    // Lembrete vencido não serve para nada: expira em 1 h no FCM.
    const urgente = !(chaveEvento ?? '').startsWith('lembrete_24h');
    return { prioridade: urgente ? 'high' : 'normal', canal: urgente ? CANAL_ANDROID : CANAL_ANDROID_GERAL, validadeS: 3600 };
  }
  return TIPOS_URGENTES.has(tipo)
    ? { prioridade: 'high', canal: CANAL_ANDROID, validadeS: 24 * 3600 }
    : { prioridade: 'normal', canal: CANAL_ANDROID_GERAL, validadeS: 24 * 3600 };
}

/** Máximo de alvos por chamada do sendEachForMulticast. */
const LOTE_FCM = 500;

/** Firebase Admin SDK, com a conta de serviço lida só do servidor. */
export class EnviadorFirebase implements EnviadorPush {
  readonly nome = 'firebase';
  private mensageiro?: import('firebase-admin/messaging').Messaging;

  constructor(private readonly arquivoCredenciais: string) {}

  private async obterMensageiro() {
    if (!this.mensageiro) {
      const { initializeApp, cert, getApps } = await import('firebase-admin/app');
      const { getMessaging } = await import('firebase-admin/messaging');
      const conta = JSON.parse(readFileSync(this.arquivoCredenciais, 'utf8'));
      const app = getApps().find((a) => a.name === 'joga-contra') ?? initializeApp({ credential: cert(conta) }, 'joga-contra');
      this.mensageiro = getMessaging(app);
    }
    return this.mensageiro;
  }

  /** O Admin SDK aceita até 500 alvos por chamada: listas maiores vão em lotes. */
  async enviar(tokens: string[], m: MensagemPush): Promise<ResultadoToken[]> {
    const resultados: ResultadoToken[] = [];
    for (let i = 0; i < tokens.length; i += LOTE_FCM) {
      resultados.push(...(await this.enviarLote(tokens.slice(i, i + LOTE_FCM), m)));
    }
    return resultados;
  }

  private async enviarLote(tokens: string[], m: MensagemPush): Promise<ResultadoToken[]> {
    const mensageiro = await this.obterMensageiro();
    // O app registra o aparelho com register()/onRegistered, que entrega o
    // FID (Firebase Installation ID): o alvo atual do FCM (campo fids).
    const entrega = m.entrega ?? entregaDaNotificacao(m.dados.tipo);
    const resposta = await mensageiro.sendEachForMulticast({
      fids: tokens,
      notification: { title: m.titulo, body: m.corpo },
      data: m.dados,
      android: {
        priority: entrega.prioridade,
        ttl: entrega.validadeS * 1000,
        // Reenvio substitui a anterior no aparelho; mensagens da mesma conversa
        // também (uma por conversa na barra, não uma por mensagem).
        notification: { channelId: entrega.canal, icon: 'ic_notificacao', color: '#123D2B', tag: etiquetaAndroid(m) },
      },
      apns: {
        headers: { 'apns-priority': entrega.prioridade === 'high' ? '10' : '5' },
        payload: { aps: { sound: 'default', threadId: m.dados.tipo } },
      },
    });
    return resposta.responses.map((r, i) => ({
      token: tokens[i],
      ok: r.success,
      tokenInvalido: !r.success && ERROS_TOKEN_INVALIDO.has(r.error?.code ?? ''),
      erro: r.success ? undefined : (r.error?.code ?? 'erro desconhecido'),
    }));
  }
}

/** Etiqueta da notificação no Android: a mesma etiqueta substitui a anterior. */
export const etiquetaAndroid = (m: MensagemPush) =>
  m.dados.tipo === 'mensagem_recebida' && m.dados.referenciaId ? `chat-${m.dados.referenciaId}` : m.dados.idNotificacao;

let enviadorAtual: EnviadorPush | null | undefined;

/** Provedor configurado no ambiente, ou null (push desligado). */
export function enviadorPush(): EnviadorPush | null {
  if (enviadorAtual === undefined) {
    enviadorAtual = env.FIREBASE_CREDENCIAIS ? new EnviadorFirebase(env.FIREBASE_CREDENCIAIS) : null;
  }
  return enviadorAtual;
}

/** Troca o provedor (testes). `undefined` volta ao do ambiente. */
export function definirEnviadorPush(enviador: EnviadorPush | null | undefined) {
  enviadorAtual = enviador;
}

/** Tentativas e espera entre elas (segundos). Depois disso, o envio fica como falhou. */
const ESPERAS_S = [10, 30, 120, 600, 1800];
export const MAXIMO_TENTATIVAS = ESPERAS_S.length;
/** Reserva de um lote: se o servidor cair no meio, o envio volta para a fila depois disso. */
const RESERVA_S = 120;
/** Notificação mais antiga que isso não vira push (chegaria fora de hora). */
const VALIDADE_HORAS = 24;

const referencia = (n: Linha): Pick<MensagemPush['dados'], 'referenciaTipo' | 'referenciaId'> =>
  n.id_solicitacao
    ? { referenciaTipo: 'solicitacao', referenciaId: n.id_solicitacao }
    : n.id_partida
      ? { referenciaTipo: 'partida', referenciaId: n.id_partida }
      : n.id_anuncio
        ? { referenciaTipo: 'anuncio', referenciaId: n.id_anuncio }
        : { referenciaTipo: '', referenciaId: '' };

export const mensagemDaNotificacao = (n: Linha): MensagemPush => ({
  titulo: n.titulo,
  corpo: n.mensagem,
  entrega: entregaDaNotificacao(n.tipo, n.chave_evento),
  dados: { idNotificacao: n.id_notificacao, tipo: n.tipo, ...referencia(n) },
});

/**
 * Log técnico de cada envio: tipo, ids e tempos — nunca token, título ou texto.
 * `total_ms` = evento registrado → Firebase aceitou. Acima de
 * PUSH_ALERTA_ATRASO_MS a linha sai como "Push ATRASADO".
 */
function registrarEnvio(
  envio: Linha,
  n: Linha,
  t: { inicio: number; aceito: number; aparelhos: number },
) {
  const criado = new Date(envio.data_criacao).getTime();
  const total = t.aceito - criado;
  const linha =
    `tipo=${n.tipo} envio=${envio.id_envio} tentativa=${envio.tentativas} aparelhos=${t.aparelhos} ` +
    `fila_ms=${t.inicio - criado} firebase_ms=${t.aceito - t.inicio} total_ms=${total}`;
  if (env.NODE_ENV === 'test' && !process.env.PUSH_LOG) return;
  if (total > env.PUSH_ALERTA_ATRASO_MS) console.warn(`Push ATRASADO: ${linha}`);
  else console.log(`Push enviado: ${linha}`);
}

type Conclusao = { status: 'enviado' | 'ignorado' | 'falhou' | 'pendente'; erro?: string; enviados?: number; tentativas: number };

async function concluir(idEnvio: string, c: Conclusao) {
  const espera = ESPERAS_S[Math.min(c.tentativas, ESPERAS_S.length) - 1] ?? ESPERAS_S.at(-1)!;
  await pool.execute(
    `UPDATE envios_push
        SET status = ?, ultimo_erro = ?, dispositivos_enviados = ?,
            proxima_tentativa = IF(? = 'pendente', UTC_TIMESTAMP(3) + INTERVAL ? SECOND, proxima_tentativa),
            data_conclusao = IF(? IN ('enviado', 'ignorado', 'falhou'), UTC_TIMESTAMP(3), NULL)
      WHERE id_envio = ?`,
    [c.status, c.erro?.slice(0, 200) ?? null, c.enviados ?? 0, c.status, espera, c.status, idEnvio],
  );
}

async function processarEnvio(envio: Linha, enviador: EnviadorPush | null): Promise<Conclusao['status']> {
  const tentativas = Number(envio.tentativas);
  const [n] = await consultar(pool, 'SELECT * FROM notificacoes WHERE id_notificacao = ?', [envio.id_notificacao]);
  const ignorar = async (erro: string) => {
    await concluir(envio.id_envio, { status: 'ignorado', erro, tentativas });
    return 'ignorado' as const;
  };
  if (!n) return ignorar('notificacao_inexistente');
  if (n.data_leitura) return ignorar('ja_lida');
  // Lembrete de uma partida que foi cancelada enquanto o envio esperava.
  if (n.tipo === 'lembrete_partida' && n.id_partida) {
    const [p] = await consultar(pool, 'SELECT status FROM partidas WHERE id_partida = ?', [n.id_partida]);
    if (p?.status !== 'confirmada') return ignorar('partida_nao_confirmada');
  }
  if (Date.now() - new Date(n.data_criacao).getTime() > VALIDADE_HORAS * 3_600_000) return ignorar('expirada');
  if (!enviador) return ignorar('push_desligado');

  // Só aparelhos ativos e com permissão do capitão destinatário.
  const aparelhos = await consultar(
    pool,
    `SELECT id_dispositivo, token_fcm FROM dispositivos_push
      WHERE id_usuario = ? AND ativo = 1 AND permissao_notificacoes = 1 AND token_fcm IS NOT NULL`,
    [n.id_usuario_destinatario],
  );
  if (aparelhos.length === 0) return ignorar('sem_dispositivo');

  let resultados: ResultadoToken[];
  const inicio = Date.now();
  try {
    resultados = await enviador.enviar(aparelhos.map((a) => a.token_fcm), mensagemDaNotificacao(n));
  } catch (erro: any) {
    // Falha geral (rede, credencial, Firebase fora do ar): tenta de novo depois.
    return reagendar(envio.id_envio, tentativas, `${erro?.code ?? erro?.name ?? 'erro'}`);
  }

  const porToken = new Map(aparelhos.map((a) => [a.token_fcm as string, a.id_dispositivo as string]));
  const invalidos = resultados.filter((r) => r.tokenInvalido).map((r) => porToken.get(r.token)!);
  if (invalidos.length) {
    await pool.execute(
      `UPDATE dispositivos_push SET ativo = 0, motivo_desativacao = 'token_invalido'
        WHERE id_dispositivo IN (${invalidos.map(() => '?').join(', ')}) AND ativo = 1`,
      invalidos,
    );
  }
  const enviados = resultados.filter((r) => r.ok);
  if (enviados.length) {
    await pool.execute(
      `UPDATE dispositivos_push SET data_ultimo_envio = UTC_TIMESTAMP(3)
        WHERE id_dispositivo IN (${enviados.map(() => '?').join(', ')})`,
      enviados.map((r) => porToken.get(r.token)!),
    );
    const aceito = Date.now();
    await concluir(envio.id_envio, { status: 'enviado', enviados: enviados.length, tentativas });
    registrarEnvio(envio, n, { inicio, aceito, aparelhos: enviados.length });
    return 'enviado';
  }
  const transitorios = resultados.filter((r) => !r.ok && !r.tokenInvalido);
  if (transitorios.length === 0) return ignorar('tokens_invalidos');
  return reagendar(envio.id_envio, tentativas, transitorios[0].erro ?? 'erro');
}

async function reagendar(idEnvio: string, tentativas: number, erro: string): Promise<Conclusao['status']> {
  const status = tentativas >= MAXIMO_TENTATIVAS ? 'falhou' : 'pendente';
  await concluir(idEnvio, { status, erro, tentativas });
  return status;
}

/**
 * Processa um lote da fila. Vários servidores podem rodar ao mesmo tempo: cada
 * envio é reservado com FOR UPDATE SKIP LOCKED, então nenhum é enviado duas vezes.
 */
export async function processarFilaPush(opcoes: { limite?: number; apenasUsuarios?: string[] } = {}) {
  const limite = Math.trunc(opcoes.limite ?? 50);
  // Lista de destinatários dada, mas vazia: nada a processar (nunca "todos").
  if (opcoes.apenasUsuarios && opcoes.apenasUsuarios.length === 0) return {};
  // Testes: só os envios das contas criadas pelo teste.
  const filtro = opcoes.apenasUsuarios?.length
    ? `AND id_notificacao IN (SELECT id_notificacao FROM notificacoes
                               WHERE id_usuario_destinatario IN (${opcoes.apenasUsuarios.map(() => '?').join(', ')}))`
    : '';
  const reservados = await emTransacao(async (db) => {
    const linhas = await consultar(
      db,
      `SELECT id_envio, id_notificacao, tentativas, data_criacao FROM envios_push
        WHERE status IN ('pendente', 'enviando') AND proxima_tentativa <= UTC_TIMESTAMP(3) ${filtro}
        ORDER BY proxima_tentativa
        LIMIT ${limite}
        FOR UPDATE SKIP LOCKED`,
      opcoes.apenasUsuarios ?? [],
    );
    if (linhas.length) {
      await db.execute(
        `UPDATE envios_push
            SET status = 'enviando', tentativas = tentativas + 1,
                data_inicio_processamento = COALESCE(data_inicio_processamento, UTC_TIMESTAMP(3)),
                proxima_tentativa = UTC_TIMESTAMP(3) + INTERVAL ${RESERVA_S} SECOND
          WHERE id_envio IN (${linhas.map(() => '?').join(', ')})`,
        linhas.map((l) => l.id_envio),
      );
    }
    return linhas.map((l): Linha => ({ ...l, tentativas: Number(l.tentativas) + 1 }));
  });
  const enviador = enviadorPush();
  const contagem: Record<string, number> = {};
  // Envios independentes vão em paralelo (poucos por vez): um lote cheio não
  // faz o último esperar por todas as chamadas anteriores ao Firebase.
  const fila = [...reservados];
  const trabalhar = async () => {
    for (let envio = fila.shift(); envio; envio = fila.shift()) {
      let status: string;
      try {
        status = await processarEnvio(envio, enviador);
      } catch (erro: any) {
        status = await reagendar(envio.id_envio, envio.tentativas, `${erro?.code ?? 'erro_interno'}`);
      }
      contagem[status] = (contagem[status] ?? 0) + 1;
    }
  };
  await Promise.all(Array.from({ length: Math.min(CONCORRENCIA, fila.length) }, trabalhar));
  return contagem;
}

/** Envios processados ao mesmo tempo dentro de um lote. */
const CONCORRENCIA = 8;

/**
 * Envios pendentes há mais que a validade viram 'ignorado' (expirada), sem
 * apagar nada. Mantém a fila curta mesmo com o push desligado por muito tempo.
 */
export async function expirarEnviosAntigos() {
  const [r] = await pool.execute<import('mysql2/promise').ResultSetHeader>(
    `UPDATE envios_push
        SET status = 'ignorado', ultimo_erro = 'expirada', data_conclusao = UTC_TIMESTAMP(3)
      WHERE status = 'pendente' AND data_criacao < UTC_TIMESTAMP(3) - INTERVAL ${VALIDADE_HORAS} HOUR`,
  );
  return r.affectedRows;
}

/**
 * Uma execução por vez neste processo. Pedido feito durante uma execução marca
 * "de novo": ao terminar, a fila roda mais uma vez (nada fica esperando a
 * próxima varredura). Lote cheio também roda de novo, até esvaziar.
 */
type Despertador = { opcoes: Parameters<typeof processarFilaPush>[0]; rodando: Promise<void> | null; deNovo: boolean };
let despertador: Despertador | null = null;

async function rodarFila(d: Despertador) {
  do {
    d.deNovo = false;
    const r = await processarFilaPush(d.opcoes);
    const total = Object.values(r).reduce((a, b) => a + b, 0);
    if (total >= Math.trunc(d.opcoes?.limite ?? 50)) d.deNovo = true;
    const falhas = (r.pendente ?? 0) + (r.falhou ?? 0);
    if (falhas && env.NODE_ENV !== 'test') {
      console.log(`Push: ${r.enviado ?? 0} enviado(s), ${r.pendente ?? 0} reagendado(s), ${r.falhou ?? 0} com falha.`);
    }
  } while (d.deNovo);
}

/**
 * Processa a fila agora (sem esperar a varredura). Chamado depois de cada
 * operação concluída na API, dos lembretes e das rotinas. Não faz nada se o
 * despertador não estiver ligado (agendarFilaPush/ligarDespertadorPush) ou se o
 * push estiver desligado — nesse caso a fila fica como está.
 */
export function acordarFilaPush(): Promise<void> {
  const d = despertador;
  if (!d || !enviadorPush()) return Promise.resolve();
  if (d.rodando) {
    d.deNovo = true;
    return d.rodando;
  }
  d.rodando = rodarFila(d)
    .catch((erro: any) => console.error(`Push: fila não processada (${erro?.code ?? 'erro'}).`))
    .finally(() => {
      d.rodando = null;
    });
  return d.rodando;
}

/**
 * Liga o despertador. `apenasUsuarios` restringe aos destinatários dados (testes
 * no banco real: nunca processa envios de outras contas).
 */
export function ligarDespertadorPush(opcoes: Parameters<typeof processarFilaPush>[0] = {}) {
  despertador = { opcoes, rodando: null, deNovo: false };
}

/** Desliga o despertador (testes) e espera a execução em andamento terminar. */
export async function desligarDespertadorPush() {
  const emAndamento = despertador?.rodando;
  despertador = null;
  await emAndamento;
}

/**
 * Varredura de segurança em intervalos e despertador ligado. Com o push
 * desligado a fila não é enviada: os envios esperam até a validade (24 h) e
 * depois expiram.
 */
export function agendarFilaPush() {
  ligarDespertadorPush();
  let ultimaExpiracao = 0;
  const varrer = async () => {
    try {
      if (Date.now() - ultimaExpiracao > 10 * 60_000) {
        ultimaExpiracao = Date.now();
        await expirarEnviosAntigos();
      }
    } catch (erro: any) {
      console.error(`Push: expiração não executada (${erro?.code ?? 'erro'}).`);
    }
    await acordarFilaPush();
  };
  // Servidor reiniciado: o que ficou pendente sai já na subida.
  void varrer();
  return setInterval(varrer, env.PUSH_INTERVALO_MS);
}
