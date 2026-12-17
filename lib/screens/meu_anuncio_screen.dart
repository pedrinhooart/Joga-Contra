import 'package:flutter/material.dart';
import '../core/formatters.dart';
import '../models/anuncio_partida.dart';
import '../models/partida.dart';
import '../models/solicitacao_confronto.dart';
import '../state/app_state.dart';
import '../theme/app_theme.dart';
import '../widgets/carregador.dart';
import '../widgets/cartoes_jogo.dart';
import '../widgets/common.dart';
import '../widgets/mapa_local.dart';

typedef _DadosMeuAnuncio = ({
  AnuncioPartida anuncio,
  List<SolicitacaoConfronto> solicitacoes,
  Partida? partida,
});

/// Anúncio do meu time: detalhes completos, situação real (API) e os times
/// que enviaram desafio, com aceitar/recusar enquanto o anúncio está ativo.
class MeuAnuncioScreen extends StatelessWidget {
  const MeuAnuncioScreen({
    super.key,
    required this.idAnuncio,
    required this.onAceitar,
    required this.onVerPartida,
    required this.onConversa,
  });
  final String idAnuncio;

  /// Mesmo fluxo de aceite do chat (diálogo + `confirmar`).
  final Future<void> Function(SolicitacaoConfronto) onAceitar;
  final ValueChanged<String> onVerPartida, onConversa;

  Future<_DadosMeuAnuncio> _carregar(BuildContext context) async {
    final repos = AppScope.repos(context);
    final anuncio = await repos.anuncios.obter(idAnuncio);
    final solicitacoes = await repos.solicitacoes.listarDoAnuncio(idAnuncio);
    final partida = anuncio.idPartidaAtiva == null
        ? null
        : await repos.partidas.obter(anuncio.idPartidaAtiva!);
    // Pendentes primeiro; depois, as mais recentes.
    solicitacoes.sort((a, b) {
      if (a.status.emAberto != b.status.emAberto) {
        return a.status.emAberto ? -1 : 1;
      }
      return b.dataSolicitacao.compareTo(a.dataSolicitacao);
    });
    return (anuncio: anuncio, solicitacoes: solicitacoes, partida: partida);
  }

  Future<void> _recusar(
    BuildContext context,
    SolicitacaoConfronto s,
    VoidCallback recarregar,
  ) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Recusar o desafio?'),
        content: Text(
          '${s.timeSolicitante.nome} será avisado de que o desafio foi recusado. O anúncio continua recebendo outros desafios.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Agora não'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Recusar desafio'),
          ),
        ],
      ),
    );
    if (ok != true || !context.mounted) return;
    try {
      await AppScope.repos(context).solicitacoes.recusar(s.id);
      if (context.mounted) _avisar(context, 'Desafio recusado.');
    } catch (e) {
      if (context.mounted) _avisar(context, '$e');
    }
    if (context.mounted) recarregar();
  }

  static void _avisar(BuildContext context, String mensagem) =>
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(mensagem),
          behavior: SnackBarBehavior.floating,
          duration: const Duration(seconds: 3),
        ),
      );

  @override
  Widget build(BuildContext context) => Carregador<_DadosMeuAnuncio>(
    carregar: () => _carregar(context),
    builder: (context, dados, recarregar) {
      final a = dados.anuncio;
      final partida = dados.partida;
      final idMeuTime = AppScope.of(context).time?.id ?? a.time.id;
      final nota = notaDoAnuncio(a);
      return ListView(
        padding: const EdgeInsets.fromLTRB(18, 20, 18, 28),
        children: [
          const PageTitle(
            'Seu jogo, seus desafiantes.',
            subtitle: 'Confira os detalhes e responda aos times interessados.',
          ),
          Panel(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Crest(
                      imagem: a.time.urlEscudo,
                      label: a.time.siglaExibicao,
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          seloDaSituacao(
                            situacaoDoAnuncio(a, partida: partida),
                          ),
                          const SizedBox(height: 7),
                          Text(
                            a.time.nome,
                            style: const TextStyle(
                              fontWeight: FontWeight.w800,
                              fontSize: 17,
                            ),
                          ),
                          Text(
                            a.localExibicao,
                            style: const TextStyle(
                              fontSize: 11,
                              color: AppColors.muted,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 15),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    TagPill(a.modalidade.nome, green: true),
                    if (a.nivelTecnico != null) TagPill(a.nivelTecnico!.nome),
                    if (a.categoriaEtaria != null)
                      TagPill(a.categoriaEtaria!.nome),
                  ],
                ),
                const Divider(height: 24),
                for (final linha in [
                  (
                    Icons.calendar_today_outlined,
                    'Data',
                    Formatos.dataComAno(a.dataHoraInicio),
                  ),
                  (
                    Icons.access_time,
                    'Horário',
                    Formatos.hora(a.dataHoraInicio),
                  ),
                  if (a.duracaoMinutos != null)
                    (
                      Icons.timelapse,
                      'Duração',
                      Formatos.duracao(a.duracaoMinutos!),
                    ),
                  (
                    Icons.place_outlined,
                    'Local',
                    descricaoDoLocal(a.localDaPartida),
                  ),
                  if (a.valorAluguelPorTime != null)
                    (
                      Icons.sports_soccer,
                      'Aluguel do espaço',
                      a.valorAluguelPorTime == 0
                          ? 'Sem custo'
                          : '${Formatos.moeda(a.valorAluguelPorTime!)} por time',
                    ),
                ])
                  _Detalhe(linha.$1, linha.$2, linha.$3),
                Padding(
                  padding: const EdgeInsets.only(bottom: 14),
                  child: LocalNoMapa(a.localDaPartida),
                ),
                if (a.descricao?.trim().isNotEmpty ?? false) ...[
                  const Text(
                    'Sobre o jogo',
                    style: TextStyle(fontWeight: FontWeight.w800, fontSize: 14),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    a.descricao!,
                    style: const TextStyle(
                      height: 1.55,
                      color: AppColors.muted,
                      fontSize: 12,
                    ),
                  ),
                  const SizedBox(height: 13),
                ],
                ContadoresDesafios(a),
                if (nota != null) NotaCartao(nota),
              ],
            ),
          ),
          if (partida != null) ...[
            const SizedBox(height: 12),
            _PartidaAtiva(
              partida: partida,
              idMeuTime: idMeuTime,
              onVer: () => onVerPartida(partida.id),
            ),
          ],
          const SizedBox(height: 18),
          const Text(
            'Times interessados',
            style: TextStyle(fontWeight: FontWeight.w800, fontSize: 15),
          ),
          const SizedBox(height: 10),
          if (dados.solicitacoes.isEmpty)
            const EmptyState(
              title: 'Nenhum desafio recebido ainda.',
              message: 'Quando um time demonstrar interesse, ele aparece aqui.',
            ),
          for (final s in dados.solicitacoes)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: _CartaoInteressado(
                solicitacao: s,
                anuncio: a,
                onAceitar: () async {
                  await onAceitar(s);
                  // Após o aceite o app abre a partida e esta tela sai.
                  if (context.mounted) recarregar();
                },
                onRecusar: () => _recusar(context, s, recarregar),
                onConversa: () => onConversa(s.id),
                onPartida: s.idPartida == null
                    ? null
                    : () => onVerPartida(s.idPartida!),
              ),
            ),
        ],
      );
    },
  );
}

class _Detalhe extends StatelessWidget {
  const _Detalhe(this.icone, this.rotulo, this.valor);
  final IconData icone;
  final String rotulo, valor;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 13),
    child: Row(
      children: [
        Icon(icone, size: 18, color: AppColors.green),
        const SizedBox(width: 11),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                rotulo,
                style: const TextStyle(fontSize: 10, color: AppColors.muted),
              ),
              Text(
                valor,
                style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
        ),
      ],
    ),
  );
}

class _PartidaAtiva extends StatelessWidget {
  const _PartidaAtiva({
    required this.partida,
    required this.idMeuTime,
    required this.onVer,
  });
  final Partida partida;
  final String idMeuTime;
  final VoidCallback onVer;

  @override
  Widget build(BuildContext context) {
    final adversario = partida.adversarioDe(idMeuTime);
    return Panel(
      child: Row(
        children: [
          Crest(
            imagem: adversario.urlEscudo,
            label: adversario.siglaExibicao,
            small: true,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  partida.status == StatusPartida.realizada
                      ? 'Jogo realizado'
                      : 'Partida confirmada',
                  style: const TextStyle(fontSize: 10, color: AppColors.muted),
                ),
                Text(
                  'vs ${adversario.nome}',
                  style: const TextStyle(
                    fontWeight: FontWeight.w800,
                    fontSize: 13,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          ActionButton('Ver partida', onPressed: onVer),
        ],
      ),
    );
  }
}

class _CartaoInteressado extends StatelessWidget {
  const _CartaoInteressado({
    required this.solicitacao,
    required this.anuncio,
    required this.onAceitar,
    required this.onRecusar,
    required this.onConversa,
    required this.onPartida,
  });
  final SolicitacaoConfronto solicitacao;
  final AnuncioPartida anuncio;
  final VoidCallback onAceitar, onRecusar, onConversa;
  final VoidCallback? onPartida;

  @override
  Widget build(BuildContext context) {
    final s = solicitacao;
    final t = s.timeSolicitante;
    final pendente = s.status.emAberto;
    final motivo = s.motivoEncerramento?.trim().isNotEmpty ?? false
        ? s.motivoEncerramento
        : null;
    return Panel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Crest(imagem: t.urlEscudo, label: t.siglaExibicao, small: true),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      t.nome,
                      style: const TextStyle(
                        fontWeight: FontWeight.w800,
                        fontSize: 13,
                      ),
                    ),
                    Text(
                      [
                        if (t.localExibicao.isNotEmpty) t.localExibicao,
                        if (t.nomeCapitao != null) 'Capitão: ${t.nomeCapitao}',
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
              Flexible(
                child: seloDaSituacao(
                  situacaoDoInteressado(
                    s,
                    idPartidaAtiva: anuncio.idPartidaAtiva,
                  ),
                ),
              ),
            ],
          ),
          const Divider(height: 20),
          LinhaInfo(
            Icons.calendar_today_outlined,
            'Jogo: ${dataEHora(anuncio.dataHoraInicio)}',
          ),
          LinhaInfo(Icons.send_outlined, enviadoEm(s.dataSolicitacao)),
          if (s.mensagemInicial?.trim().isNotEmpty ?? false)
            LinhaInfo(Icons.chat_bubble_outline, '"${s.mensagemInicial!}"'),
          if (motivo != null) NotaCartao(motivo),
          if (pendente && !anuncio.aceitaSolicitacoes)
            const NotaCartao(
              'Reative o anúncio para responder a este desafio.',
            ),
          if ((pendente && anuncio.aceitaSolicitacoes) ||
              s.chatLiberado ||
              onPartida != null) ...[
            const SizedBox(height: 10),
            Align(
              alignment: Alignment.centerRight,
              child: Wrap(
                alignment: WrapAlignment.end,
                spacing: 8,
                runSpacing: 8,
                children: [
                  if (pendente && anuncio.aceitaSolicitacoes) ...[
                    ActionButton(
                      'Recusar',
                      outline: true,
                      onPressed: onRecusar,
                    ),
                    ActionButton('Aceitar desafio', onPressed: onAceitar),
                  ],
                  if (s.chatLiberado)
                    ActionButton(
                      'Conversa',
                      outline: true,
                      onPressed: onConversa,
                    ),
                  if (onPartida != null)
                    ActionButton(
                      'Ver partida',
                      outline: true,
                      onPressed: onPartida,
                    ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}
