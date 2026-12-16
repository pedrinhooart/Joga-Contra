import 'package:flutter/material.dart';
import '../core/formatters.dart';
import '../models/anuncio_partida.dart';
import '../models/partida.dart';
import '../models/solicitacao_confronto.dart';
import '../models/time.dart';
import '../theme/app_theme.dart';
import 'common.dart';

/// Rótulo do selo de status e a cor dele.
typedef Situacao = ({String texto, bool verde, bool laranja});

/// Situação de um anúncio do meu time a partir do status real da API.
/// [partida] é a partida ativa (confirmada ou realizada), se já carregada.
Situacao situacaoDoAnuncio(AnuncioPartida a, {Partida? partida}) {
  if (partida?.status == StatusPartida.realizada) {
    return (texto: 'Realizado', verde: false, laranja: false);
  }
  if (partida?.status == StatusPartida.confirmada ||
      (partida == null && a.temPartidaAtiva)) {
    return (texto: 'Partida confirmada', verde: true, laranja: false);
  }
  return switch (a.status) {
    StatusAnuncio.ativo => (texto: 'Disponível', verde: true, laranja: false),
    StatusAnuncio.pausado => (texto: 'Pausado', verde: false, laranja: true),
    StatusAnuncio.encerrado => (
      texto: 'Encerrado',
      verde: false,
      laranja: false,
    ),
    StatusAnuncio.expirado => (texto: 'Expirado', verde: false, laranja: false),
  };
}

/// Situação de um desafio que o meu time enviou. A partida, quando existe,
/// prevalece sobre o status da solicitação (que continua "confirmada").
Situacao situacaoDoDesafio(SolicitacaoConfronto s, {Partida? partida}) {
  if (partida != null) {
    return (
      texto: partida.status.rotulo,
      verde: partida.status == StatusPartida.confirmada,
      laranja: false,
    );
  }
  return switch (s.status) {
    StatusSolicitacao.pendente => (
      texto: 'Aguardando aceite',
      verde: false,
      laranja: true,
    ),
    StatusSolicitacao.confirmada => (
      texto: 'Aceito',
      verde: true,
      laranja: false,
    ),
    StatusSolicitacao.recusada => (
      texto: 'Recusado',
      verde: false,
      laranja: false,
    ),
    StatusSolicitacao.cancelada => (
      texto: 'Desafio cancelado',
      verde: false,
      laranja: false,
    ),
    StatusSolicitacao.encerrada => (
      texto: 'Encerrado',
      verde: false,
      laranja: false,
    ),
  };
}

/// Situação de um desafio recebido, do ponto de vista do dono do anúncio.
/// [idPartidaAtiva] distingue o aceite vigente de um aceite cuja partida foi
/// cancelada depois.
Situacao situacaoDoInteressado(
  SolicitacaoConfronto s, {
  String? idPartidaAtiva,
}) => switch (s.status) {
  StatusSolicitacao.pendente => (
    texto: 'Aguardando sua resposta',
    verde: false,
    laranja: true,
  ),
  StatusSolicitacao.confirmada
      when s.idPartida != null && s.idPartida != idPartidaAtiva =>
    (texto: 'Partida cancelada', verde: false, laranja: false),
  StatusSolicitacao.confirmada => (
    texto: 'Aceito',
    verde: true,
    laranja: false,
  ),
  StatusSolicitacao.recusada => (
    texto: 'Recusado',
    verde: false,
    laranja: false,
  ),
  StatusSolicitacao.cancelada => (
    texto: 'Desafio retirado',
    verde: false,
    laranja: false,
  ),
  StatusSolicitacao.encerrada => (
    texto: 'Encerrado',
    verde: false,
    laranja: false,
  ),
};

/// Por que o desafio saiu de "pendente", em texto para a pessoa.
String? motivoDoDesafio(SolicitacaoConfronto s, {Partida? partida}) {
  if (partida?.status == StatusPartida.cancelada) {
    return 'A partida foi cancelada.';
  }
  if (s.motivoEncerramento?.trim().isNotEmpty ?? false) {
    return s.motivoEncerramento;
  }
  return switch (s.status) {
    StatusSolicitacao.recusada => 'O time recusou o desafio.',
    StatusSolicitacao.cancelada => 'O desafio foi retirado.',
    _ => null,
  };
}

TagPill seloDaSituacao(Situacao s) =>
    TagPill(s.texto, green: s.verde, orange: s.laranja);

String dataEHora(DateTime d) =>
    '${Formatos.dataCurta(d)} · ${Formatos.hora(d)}';

String enviadoEm(DateTime d) =>
    'Desafio enviado em ${Formatos.dataNumerica(d)} às ${Formatos.hora(d)}';

/// Ícone pequeno + texto; quebra a linha em vez de cortar.
class LinhaInfo extends StatelessWidget {
  const LinhaInfo(this.icone, this.texto, {super.key, this.destaque = false});
  final IconData icone;
  final String texto;
  final bool destaque;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 5),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icone, size: 15, color: AppColors.green),
        const SizedBox(width: 6),
        Expanded(
          child: Text(
            texto,
            style: TextStyle(
              fontSize: 11,
              color: destaque ? AppColors.ink : AppColors.muted,
              fontWeight: destaque ? FontWeight.w700 : FontWeight.w400,
            ),
          ),
        ),
      ],
    ),
  );
}

/// Aviso discreto dentro de um cartão (motivo, reabertura etc.).
class NotaCartao extends StatelessWidget {
  const NotaCartao(this.texto, {super.key, this.icone = Icons.info_outline});
  final String texto;
  final IconData icone;

  @override
  Widget build(BuildContext context) => Container(
    width: double.infinity,
    margin: const EdgeInsets.only(top: 6),
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
    decoration: BoxDecoration(
      color: const Color(0xFFF2F4F2),
      borderRadius: BorderRadius.circular(8),
    ),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icone, size: 15, color: AppColors.muted),
        const SizedBox(width: 6),
        Expanded(
          child: Text(
            texto,
            style: const TextStyle(fontSize: 11, color: AppColors.muted),
          ),
        ),
      ],
    ),
  );
}

/// Contadores de desafios de um anúncio.
class ContadoresDesafios extends StatelessWidget {
  const ContadoresDesafios(this.anuncio, {super.key});
  final AnuncioPartida anuncio;

  @override
  Widget build(BuildContext context) {
    Widget item(String rotulo, int n) => Expanded(
      child: Column(
        children: [
          Text(
            '$n',
            style: const TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w800,
              color: AppColors.forest,
            ),
          ),
          Text(
            rotulo,
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 10, color: AppColors.muted),
          ),
        ],
      ),
    );
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 8),
      decoration: BoxDecoration(
        color: const Color(0xFFF7F9F6),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        children: [
          item('Recebidos', anuncio.totalSolicitacoesRecebidas),
          item('Pendentes', anuncio.totalSolicitacoes),
          item('Aceitos', anuncio.totalSolicitacoesAceitas),
        ],
      ),
    );
  }
}

/// Texto da reabertura / bloqueio do anúncio, quando cabe explicar.
String? notaDoAnuncio(AnuncioPartida a) {
  if (a.temPartidaAtiva) return null;
  final cancelada = a.totalPartidasCanceladas > 0;
  return switch (a.status) {
    StatusAnuncio.ativo when cancelada =>
      'A partida combinada foi cancelada. O anúncio voltou a receber desafios.',
    StatusAnuncio.encerrado when cancelada =>
      'A partida foi cancelada e o anúncio não recebe novos desafios.',
    StatusAnuncio.encerrado => 'Este anúncio não recebe novos desafios.',
    StatusAnuncio.expirado =>
      'O horário do jogo passou sem partida confirmada.',
    StatusAnuncio.pausado => 'Pausado: o anúncio não aparece na busca.',
    _ => null,
  };
}

/// Cartão de "Meus Anúncios".
class CartaoMeuAnuncio extends StatelessWidget {
  const CartaoMeuAnuncio({
    super.key,
    required this.anuncio,
    this.partida,
    required this.idMeuTime,
    required this.onAbrir,
    this.onPartida,
    this.onAvaliar,
  });
  final AnuncioPartida anuncio;

  /// Partida ativa do anúncio (confirmada ou realizada).
  final Partida? partida;
  final String idMeuTime;
  final VoidCallback onAbrir;
  final VoidCallback? onPartida, onAvaliar;

  @override
  Widget build(BuildContext context) {
    final a = anuncio;
    final situacao = situacaoDoAnuncio(a, partida: partida);
    final adversario = partida?.adversarioDe(idMeuTime);
    final avaliar =
        partida?.status == StatusPartida.realizada &&
        !partida!.avaliadaPeloMeuTime;
    final nota = notaDoAnuncio(a);
    return Panel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Crest(
                imagem: a.time.urlEscudo,
                label: a.time.siglaExibicao,
                small: true,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      a.time.nome,
                      style: const TextStyle(
                        fontWeight: FontWeight.w800,
                        fontSize: 13,
                      ),
                    ),
                    Text(
                      [
                        a.modalidade.nome,
                        ?a.nivelTecnico?.nome,
                        ?a.categoriaEtaria?.nome,
                      ].join(' · '),
                      style: const TextStyle(
                        fontSize: 10,
                        color: AppColors.muted,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Flexible(child: seloDaSituacao(situacao)),
            ],
          ),
          const Divider(height: 20),
          LinhaInfo(
            Icons.calendar_today_outlined,
            [
              dataEHora(a.dataHoraInicio),
              if (a.duracaoMinutos != null) Formatos.duracao(a.duracaoMinutos!),
            ].join(' · '),
            destaque: true,
          ),
          LinhaInfo(
            Icons.place_outlined,
            '${a.nomeLocal} · ${a.localExibicao}',
          ),
          if (adversario != null) ...[
            const SizedBox(height: 4),
            Row(
              children: [
                const Text(
                  'vs',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w800,
                    color: AppColors.muted,
                  ),
                ),
                const SizedBox(width: 8),
                Crest(
                  imagem: adversario.urlEscudo,
                  label: adversario.siglaExibicao,
                  small: true,
                ),
                const SizedBox(width: 7),
                Expanded(
                  child: Text(
                    adversario.nome,
                    style: const TextStyle(
                      fontWeight: FontWeight.w700,
                      fontSize: 12,
                    ),
                  ),
                ),
              ],
            ),
          ],
          const SizedBox(height: 10),
          ContadoresDesafios(a),
          if (nota != null) NotaCartao(nota),
          const SizedBox(height: 10),
          Align(
            alignment: Alignment.centerRight,
            child: Wrap(
              alignment: WrapAlignment.end,
              spacing: 8,
              runSpacing: 8,
              children: [
                ActionButton('Ver anúncio', outline: true, onPressed: onAbrir),
                if (avaliar && onAvaliar != null)
                  ActionButton('Avaliar', onPressed: onAvaliar)
                else if (partida != null && onPartida != null)
                  ActionButton('Ver partida', onPressed: onPartida),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Cartão de "Meus Desafios": o anúncio de outro time que o meu desafiou.
class CartaoMeuDesafio extends StatelessWidget {
  const CartaoMeuDesafio({
    super.key,
    required this.solicitacao,
    this.partida,
    required this.acao,
    required this.onAcao,
  });
  final SolicitacaoConfronto solicitacao;
  final Partida? partida;
  final String acao;
  final VoidCallback onAcao;

  @override
  Widget build(BuildContext context) {
    final s = solicitacao;
    final a = s.anuncio;
    final adversario = s.timeAnunciante;
    final motivo = motivoDoDesafio(s, partida: partida);
    return Panel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _CabecalhoTime(
            time: adversario,
            situacao: situacaoDoDesafio(s, partida: partida),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              TagPill(a.modalidade.nome, green: true),
              if (a.nivelTecnico != null) TagPill(a.nivelTecnico!.nome),
            ],
          ),
          const Divider(height: 20),
          LinhaInfo(
            Icons.calendar_today_outlined,
            dataEHora(a.dataHoraInicio),
            destaque: true,
          ),
          LinhaInfo(
            Icons.place_outlined,
            '${a.nomeLocal} · ${a.localExibicao}',
          ),
          LinhaInfo(Icons.send_outlined, enviadoEm(s.dataSolicitacao)),
          if (motivo != null) NotaCartao(motivo),
          const SizedBox(height: 10),
          Align(
            alignment: Alignment.centerRight,
            child: ActionButton(acao, outline: true, onPressed: onAcao),
          ),
        ],
      ),
    );
  }
}

/// Cartão de uma partida sem anúncio/solicitação na lista (histórico antigo
/// ou anúncio excluído depois do cancelamento).
class CartaoPartida extends StatelessWidget {
  const CartaoPartida({
    super.key,
    required this.partida,
    required this.idMeuTime,
    required this.acao,
    required this.onAcao,
  });
  final Partida partida;
  final String idMeuTime;
  final String acao;
  final VoidCallback onAcao;

  @override
  Widget build(BuildContext context) {
    final p = partida;
    return Panel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _CabecalhoTime(
            time: p.adversarioDe(idMeuTime),
            situacao: (
              texto: p.status.rotulo,
              verde: p.status == StatusPartida.confirmada,
              laranja: false,
            ),
          ),
          const SizedBox(height: 10),
          Wrap(children: [TagPill(p.modalidade.nome, green: true)]),
          const Divider(height: 20),
          LinhaInfo(
            Icons.calendar_today_outlined,
            dataEHora(p.dataHoraInicio),
            destaque: true,
          ),
          LinhaInfo(
            Icons.place_outlined,
            '${p.nomeLocal} · ${p.cidade}, ${p.siglaEstado}',
          ),
          const SizedBox(height: 10),
          Align(
            alignment: Alignment.centerRight,
            child: ActionButton(acao, outline: true, onPressed: onAcao),
          ),
        ],
      ),
    );
  }
}

class _CabecalhoTime extends StatelessWidget {
  const _CabecalhoTime({required this.time, required this.situacao});
  final ResumoTime time;
  final Situacao situacao;

  @override
  Widget build(BuildContext context) => Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Crest(imagem: time.urlEscudo, label: time.siglaExibicao, small: true),
      const SizedBox(width: 10),
      Expanded(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              time.nome,
              style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13),
            ),
            if (time.localExibicao.isNotEmpty)
              Text(
                time.localExibicao,
                style: const TextStyle(fontSize: 10, color: AppColors.muted),
              ),
          ],
        ),
      ),
      const SizedBox(width: 8),
      Flexible(child: seloDaSituacao(situacao)),
    ],
  );
}

/// Horário da partida: "21:00 às 22:00 (1h)", ou só o início nas antigas.
String horarioDaPartidaTexto(Partida p) => [
  if (p.dataHoraFim != null)
    '${Formatos.hora(p.dataHoraInicio)} às ${Formatos.hora(p.dataHoraFim!)}'
  else
    Formatos.hora(p.dataHoraInicio),
  if (p.duracaoMinutos != null) '(${Formatos.duracao(p.duracaoMinutos!)})',
].join(' ');

/// Selo da avaliação de uma partida concluída.
TagPill seloDaAvaliacao(Partida p) {
  if (p.avaliacaoPendente) {
    return const TagPill('Avaliação pendente', orange: true);
  }
  final nota = p.minhaAvaliacao?.nota?.round();
  return TagPill(nota == null ? 'Avaliada' : 'Avaliada · $nota ★', green: true);
}

/// Cartão do histórico: partida concluída (nome e escudo do dia do jogo), com
/// a situação da avaliação do meu time.
class CartaoHistorico extends StatelessWidget {
  const CartaoHistorico({
    super.key,
    required this.partida,
    required this.idMeuTime,
    required this.onVer,
    required this.onAvaliar,
  });
  final Partida partida;
  final String idMeuTime;
  final VoidCallback onVer, onAvaliar;

  @override
  Widget build(BuildContext context) {
    final p = partida;
    final euAnunciei = p.timeAnunciante.id == idMeuTime;
    final eu = euAnunciei ? p.timeAnunciante : p.timeAdversario;
    final outro = euAnunciei ? p.timeAdversario : p.timeAnunciante;
    Widget time(ResumoTime t) => Row(
      children: [
        Crest(imagem: t.urlEscudo, label: t.siglaExibicao, small: true),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            t.nome,
            style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13),
          ),
        ),
      ],
    );
    return Panel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Quebra a linha com fontes grandes em vez de estourar.
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            spacing: 8,
            runSpacing: 6,
            children: [
              TagPill('Amistoso · ${p.modalidade.nome}', green: true),
              TagPill(p.status.rotulo),
            ],
          ),
          const SizedBox(height: 10),
          time(eu),
          const Padding(
            padding: EdgeInsets.only(left: 12, top: 2, bottom: 2),
            child: Text(
              'vs',
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w800,
                color: AppColors.muted,
              ),
            ),
          ),
          time(outro),
          const Divider(height: 20),
          LinhaInfo(
            Icons.calendar_today_outlined,
            Formatos.dataComAno(p.dataHoraInicio),
            destaque: true,
          ),
          LinhaInfo(Icons.access_time, horarioDaPartidaTexto(p)),
          LinhaInfo(
            Icons.place_outlined,
            '${p.nomeLocal} · ${p.cidade}, ${p.siglaEstado}',
          ),
          const SizedBox(height: 8),
          seloDaAvaliacao(p),
          const SizedBox(height: 10),
          Align(
            alignment: Alignment.centerRight,
            child: Wrap(
              alignment: WrapAlignment.end,
              spacing: 8,
              runSpacing: 8,
              children: [
                ActionButton('Ver partida', outline: true, onPressed: onVer),
                if (p.avaliacaoPendente)
                  ActionButton(
                    'Avaliar equipe',
                    icon: Icons.star,
                    onPressed: onAvaliar,
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
