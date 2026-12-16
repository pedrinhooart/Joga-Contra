import 'dart:convert';
import 'package:flutter/material.dart';
import '../core/formatters.dart';
import '../models/anuncio_partida.dart';
import '../models/notificacao.dart';
import '../models/partida.dart';
import '../models/referencia.dart';
import '../models/usuario.dart';
import '../repositories/contratos.dart';
import '../services/api_client.dart';
import '../services/municipios.dart';
import '../state/app_state.dart';
import '../theme/app_theme.dart';
import '../widgets/campo_cidade.dart';
import '../widgets/carregador.dart';
import '../widgets/cartoes_jogo.dart';
import '../widgets/common.dart';

void _avisar(BuildContext context, String mensagem) =>
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(mensagem),
        behavior: SnackBarBehavior.floating,
        duration: const Duration(seconds: 3),
      ),
    );

class AdsScreen extends StatelessWidget {
  const AdsScreen({
    super.key,
    required this.onCreate,
    required this.onEdit,
    required this.onAbrir,
  });
  final VoidCallback onCreate;

  /// [onAbrir]: detalhes do anúncio e times interessados.
  final ValueChanged<AnuncioPartida> onEdit, onAbrir;

  @override
  Widget build(BuildContext context) {
    final repo = AppScope.repos(context).anuncios;
    return Carregador<List<AnuncioPartida>>(
      carregar: repo.listarDoMeuTime,
      builder: (context, ads, recarregar) => ListView(
        padding: const EdgeInsets.fromLTRB(18, 22, 18, 26),
        children: [
          const PageTitle(
            'Seus anúncios, suas próximas partidas.',
            subtitle:
                'Gerencie seus jogos e encontre quem está pronto para jogar.',
          ),
          ActionButton('Novo anúncio', icon: Icons.add, onPressed: onCreate),
          const SizedBox(height: 12),
          if (ads.isEmpty)
            EmptyState(
              title: 'Seu próximo jogo começa aqui.',
              message: 'Você ainda não publicou um anúncio.',
              action: ActionButton('Anunciar jogo', onPressed: onCreate),
            ),
          for (final ad in ads)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: _AnuncioPainel(
                ad: ad,
                onEdit: () => onEdit(ad),
                onToggle: () async {
                  try {
                    await repo.alterarStatus(
                      ad.id,
                      ad.status == StatusAnuncio.pausado
                          ? StatusAnuncio.ativo
                          : StatusAnuncio.pausado,
                    );
                    recarregar();
                  } catch (e) {
                    if (context.mounted) _avisar(context, '$e');
                  }
                },
                onDelete: () => _excluir(context, ad, recarregar),
                onAbrir: () => onAbrir(ad),
              ),
            ),
        ],
      ),
    );
  }

  Future<void> _excluir(
    BuildContext context,
    AnuncioPartida ad,
    VoidCallback recarregar,
  ) async {
    final yes = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Excluir este anúncio?'),
        content: const Text(
          'Esta ação não pode ser desfeita. Os interessados não poderão mais encontrar este jogo.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Agora não'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Sim, excluir'),
          ),
        ],
      ),
    );
    if (yes != true || !context.mounted) return;
    try {
      await AppScope.repos(context).anuncios.excluir(ad.id);
      recarregar();
      if (context.mounted) _avisar(context, 'Anúncio excluído.');
    } catch (e) {
      if (context.mounted) _avisar(context, '$e');
    }
  }
}

class _AnuncioPainel extends StatelessWidget {
  const _AnuncioPainel({
    required this.ad,
    required this.onEdit,
    required this.onToggle,
    required this.onDelete,
    required this.onAbrir,
  });
  final AnuncioPartida ad;
  final VoidCallback onEdit, onToggle, onDelete, onAbrir;

  @override
  Widget build(BuildContext context) {
    final pausado = ad.status == StatusAnuncio.pausado;
    return Panel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Crest(
                imagem: ad.time.urlEscudo,
                label: ad.time.siglaExibicao,
                small: true,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '${ad.time.nome} · ${Formatos.dataCurta(ad.dataHoraInicio)} · ${Formatos.hora(ad.dataHoraInicio)}',
                      style: const TextStyle(
                        fontWeight: FontWeight.w800,
                        fontSize: 13,
                      ),
                    ),
                    Text(
                      [
                        ad.modalidade.nome,
                        ?ad.categoriaEtaria?.nome,
                        ad.localExibicao,
                      ].join(' · '),
                      style: const TextStyle(
                        fontSize: 10,
                        color: AppColors.muted,
                      ),
                    ),
                  ],
                ),
              ),
              seloDaSituacao(situacaoDoAnuncio(ad)),
            ],
          ),
          const Divider(height: 20),
          Wrap(
            spacing: 6,
            runSpacing: 5,
            children: [
              // Mesmas regras do banco: encerrado e expirado ficam congelados.
              if (ad.podeEditar)
                TextButton.icon(
                  onPressed: onEdit,
                  icon: const Icon(Icons.edit_outlined, size: 15),
                  label: const Text('Editar'),
                ),
              if (ad.podeEditar)
                TextButton(
                  onPressed: onToggle,
                  child: Text(pausado ? 'Reativar anúncio' : 'Pausar anúncio'),
                ),
              TextButton.icon(
                onPressed: onAbrir,
                icon: const Icon(Icons.person_outline, size: 15),
                label: Text('Interessados · ${ad.totalSolicitacoes}'),
              ),
              // Com partida confirmada, o anúncio não pode ser excluído.
              if (ad.podeExcluir)
                TextButton.icon(
                  onPressed: onDelete,
                  icon: const Icon(
                    Icons.delete_outline,
                    size: 15,
                    color: Colors.red,
                  ),
                  label: const Text(
                    'Excluir',
                    style: TextStyle(color: Colors.red),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

class ProfileScreen extends StatelessWidget {
  const ProfileScreen({
    super.key,
    required this.onEdit,
    required this.onEditFoto,
    required this.onEditDescricao,
    required this.onGames,
    required this.onLogout,
  });
  final VoidCallback onEdit, onEditFoto, onEditDescricao, onGames, onLogout;

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final time = app.time!;
    final repos = app.repositorios;
    return Carregador<(List<Partida>, List<AvaliacaoRecebida>)>(
      carregar: () async => (
        (await repos.partidas.listarDoMeuTime())
            .where((p) => p.status == StatusPartida.realizada)
            .toList(),
        await repos.partidas.avaliacoesDoTime(time.id),
      ),
      builder: (context, dados, _) {
        final (historico, avaliacoes) = dados;
        final avaliacao = avaliacoes.firstOrNull;
        final local = [
          time.localExibicao,
          if (time.anoFundacao != null) 'Desde ${time.anoFundacao}',
        ].join(' · ');
        return ListView(
          padding: const EdgeInsets.fromLTRB(18, 22, 18, 26),
          children: [
            const PageTitle(
              'Seu time. Sua identidade.',
              subtitle:
                  'Dentro e fora de campo, esse é o seu cartão de visita.',
            ),
            Container(
              height: 84,
              clipBehavior: Clip.antiAlias,
              decoration: BoxDecoration(
                color: AppColors.forest,
                borderRadius: BorderRadius.circular(12),
              ),
              child: const CustomPaint(
                painter: PitchLinesPainter(),
                size: Size.infinite,
              ),
            ),
            Transform.translate(
              offset: const Offset(0, -20),
              child: Panel(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        // Tocar no escudo troca a foto do time.
                        Semantics(
                          button: true,
                          label: 'Alterar foto do time',
                          child: GestureDetector(
                            onTap: onEditFoto,
                            child: Stack(
                              clipBehavior: Clip.none,
                              children: [
                                Crest(
                                  imagem: time.urlEscudo,
                                  label: time.siglaExibicao,
                                  ano: time.anoFundacao,
                                ),
                                Positioned(
                                  right: -6,
                                  bottom: -6,
                                  child: Container(
                                    width: 26,
                                    height: 26,
                                    decoration: BoxDecoration(
                                      color: AppColors.forest,
                                      shape: BoxShape.circle,
                                      border: Border.all(
                                        color: Colors.white,
                                        width: 2,
                                      ),
                                    ),
                                    child: const Icon(
                                      Icons.photo_camera_outlined,
                                      size: 13,
                                      color: AppColors.lime,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                time.nome,
                                style: const TextStyle(
                                  fontWeight: FontWeight.w800,
                                  fontSize: 19,
                                ),
                              ),
                              Text(
                                '⌖  $local',
                                style: const TextStyle(
                                  color: AppColors.muted,
                                  fontSize: 11,
                                ),
                              ),
                            ],
                          ),
                        ),
                        IconButton(
                          onPressed: onEdit,
                          tooltip: 'Editar nome do time',
                          icon: const Icon(
                            Icons.edit_outlined,
                            color: AppColors.green,
                          ),
                        ),
                      ],
                    ),
                    // Modalidade, categoria, nível e quantidade são de cada
                    // anúncio, não do time: não aparecem no perfil.
                    const Divider(height: 28),
                    Row(
                      children: [
                        const Expanded(
                          child: Text(
                            'Sobre o time',
                            style: TextStyle(
                              fontWeight: FontWeight.w800,
                              fontSize: 15,
                            ),
                          ),
                        ),
                        IconButton(
                          onPressed: onEditDescricao,
                          tooltip: 'Editar descrição',
                          visualDensity: VisualDensity.compact,
                          icon: const Icon(
                            Icons.edit_outlined,
                            size: 18,
                            color: AppColors.green,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 2),
                    Text(
                      (time.descricao?.trim().isNotEmpty ?? false)
                          ? time.descricao!
                          : 'Conte a história do seu time para os adversários.',
                      style: const TextStyle(
                        color: AppColors.muted,
                        fontSize: 12,
                        height: 1.55,
                      ),
                    ),
                    const SizedBox(height: 15),
                    // Sem telefone no perfil: o contato entre os times é
                    // feito pelo chat, liberado depois do aceite.
                    Row(
                      children: [
                        const Icon(
                          Icons.person_outline,
                          size: 18,
                          color: AppColors.muted,
                        ),
                        const SizedBox(width: 8),
                        const Text(
                          'Responsável',
                          style: TextStyle(
                            fontSize: 11,
                            color: AppColors.muted,
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            time.nomeCapitao ?? app.usuario!.nome,
                            style: const TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const Divider(height: 22),
                    const Text(
                      'Histórico de jogos',
                      style: TextStyle(fontWeight: FontWeight.w800),
                    ),
                    const SizedBox(height: 8),
                    if (historico.isEmpty)
                      const Text(
                        'Nenhuma partida realizada ainda.',
                        style: TextStyle(fontSize: 10, color: AppColors.muted),
                      ),
                    for (final p in historico.take(2)) ...[
                      Text(
                        '${time.nome}   ${p.placarPara(time.id)}   ${p.adversarioDe(time.id).nome}     ${Formatos.dataHistorico(p.dataHoraInicio)}',
                        style: const TextStyle(
                          fontSize: 10,
                          color: AppColors.muted,
                        ),
                      ),
                      const SizedBox(height: 4),
                    ],
                    const SizedBox(height: 11),
                    Row(
                      children: [
                        Expanded(
                          child: _ProfileStat(
                            value: '${time.totalPartidasRealizadas}',
                            label: 'Jogos realizados',
                          ),
                        ),
                        Expanded(
                          child: _ProfileStat(
                            // Sem avaliações: nenhuma nota automática.
                            value: time.mediaAvaliacao == null
                                ? 'Sem avaliações'
                                : '${Formatos.decimal(time.mediaAvaliacao!)} ★',
                            label: time.totalAvaliacoes == 0
                                ? 'Avaliação geral'
                                : 'Avaliação geral · ${time.totalAvaliacoes} ${time.totalAvaliacoes == 1 ? 'avaliação' : 'avaliações'}',
                          ),
                        ),
                      ],
                    ),
                    if (avaliacao != null) ...[
                      const SizedBox(height: 12),
                      const Text(
                        'Quem já jogou com a gente',
                        style: TextStyle(fontWeight: FontWeight.w800),
                      ),
                      const SizedBox(height: 7),
                      Text(
                        '${'★' * avaliacao.notaMedia.round()}${avaliacao.comentario == null ? '' : '\n“${avaliacao.comentario}”'}',
                        style: const TextStyle(
                          color: AppColors.green,
                          fontSize: 12,
                          height: 1.5,
                        ),
                      ),
                    ],
                    const SizedBox(height: 14),
                    ActionButton(
                      'Ver todos os jogos',
                      icon: Icons.arrow_forward,
                      outline: true,
                      expand: true,
                      onPressed: onGames,
                    ),
                    const SizedBox(height: 8),
                    TextButton.icon(
                      onPressed: onLogout,
                      icon: const Icon(Icons.logout, size: 16),
                      label: const Text('Sair da conta'),
                      style: TextButton.styleFrom(
                        foregroundColor: AppColors.muted,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

class _ProfileStat extends StatelessWidget {
  const _ProfileStat({required this.value, required this.label});
  final String value, label;
  @override
  Widget build(BuildContext context) => Column(
    children: [
      Text(
        value,
        style: const TextStyle(
          fontWeight: FontWeight.w800,
          fontSize: 19,
          color: AppColors.forest,
        ),
      ),
      Text(label, style: const TextStyle(color: AppColors.muted, fontSize: 9)),
    ],
  );
}

/// Central de notificações: mais recentes primeiro, em páginas. Não lidas têm
/// fundo e marcador próprios; tocar abre o conteúdo e marca como lida.
class NotificationsScreen extends StatefulWidget {
  const NotificationsScreen({
    super.key,
    required this.onOpen,
    this.onPreferencias,
  });
  final ValueChanged<Notificacao> onOpen;

  /// Abre as preferências de notificação.
  final VoidCallback? onPreferencias;

  /// Tamanho de cada página pedida à API.
  static const tamanhoPagina = 20;

  @override
  State<NotificationsScreen> createState() => _NotificationsScreenState();
}

class _NotificationsScreenState extends State<NotificationsScreen> {
  final _itens = <Notificacao>[];
  int _pagina = 0;
  bool _temMais = false, _carregando = true, _carregandoMais = false;
  bool _marcandoTodas = false;
  String? _erro;

  NotificacaoRepository get _repo => AppScope.repos(context).notificacoes;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _recarregar());
  }

  /// Primeira página de novo (abrir a tela, puxar para atualizar, tentar de novo).
  Future<void> _recarregar() async {
    setState(() {
      _carregando = _itens.isEmpty;
      _erro = null;
    });
    try {
      final p = await _repo.listar(limite: NotificationsScreen.tamanhoPagina);
      if (!mounted) return;
      setState(() {
        _itens
          ..clear()
          ..addAll(p.itens);
        _pagina = 1;
        _temMais = p.temMais;
      });
      AppScope.of(
        context,
      ).definirNotificacoesNaoLidas(p.naoLidas, total: p.total);
    } catch (e) {
      if (mounted) setState(() => _erro = '$e');
    } finally {
      if (mounted) setState(() => _carregando = false);
    }
  }

  Future<void> _carregarMais() async {
    setState(() => _carregandoMais = true);
    try {
      final p = await _repo.listar(
        pagina: _pagina + 1,
        limite: NotificationsScreen.tamanhoPagina,
      );
      if (!mounted) return;
      final ids = _itens.map((n) => n.id).toSet();
      setState(() {
        // Sem repetir as que mudaram de página porque chegou uma nova.
        _itens.addAll(p.itens.where((n) => !ids.contains(n.id)));
        _pagina++;
        _temMais = p.temMais;
      });
    } catch (e) {
      if (mounted) _avisar(context, '$e');
    } finally {
      if (mounted) setState(() => _carregandoMais = false);
    }
  }

  void _trocar(Notificacao lida) {
    final i = _itens.indexWhere((n) => n.id == lida.id);
    if (i >= 0) setState(() => _itens[i] = lida);
  }

  /// Abre o destino. A marcação vai para a API em seguida; se falhar, a
  /// notificação volta a aparecer como não lida.
  void _abrir(Notificacao n) {
    if (!n.lida) _marcarLida(n);
    widget.onOpen(n);
  }

  Future<void> _marcarLida(Notificacao n) async {
    final app = AppScope.of(context);
    final repo = _repo;
    _trocar(n.comoLida());
    app.definirNotificacoesNaoLidas(
      (app.notificacoesNaoLidas - 1).clamp(0, 1 << 30),
    );
    try {
      await repo.marcarComoLida(n.id);
    } catch (_) {
      if (mounted) _trocar(n);
    }
    // O valor da API prevalece (inclusive se a marcação falhou).
    await app.atualizarNotificacoes();
  }

  Future<void> _marcarTodas() async {
    final app = AppScope.of(context);
    setState(() => _marcandoTodas = true);
    try {
      await _repo.marcarTodasComoLidas();
      if (!mounted) return;
      setState(() {
        for (var i = 0; i < _itens.length; i++) {
          if (!_itens[i].lida) _itens[i] = _itens[i].comoLida();
        }
      });
      app.definirNotificacoesNaoLidas(0);
      _avisar(context, 'Todas as notificações foram marcadas como lidas.');
    } catch (e) {
      if (mounted) _avisar(context, '$e');
    } finally {
      if (mounted) setState(() => _marcandoTodas = false);
    }
  }

  IconData _icone(TipoNotificacao t) => switch (t) {
    TipoNotificacao.partidaConfirmada => Icons.check,
    TipoNotificacao.mensagemRecebida ||
    TipoNotificacao.solicitacaoRecebida => Icons.chat_bubble_outline,
    TipoNotificacao.solicitacaoEnviada => Icons.send_outlined,
    TipoNotificacao.solicitacaoRecusada ||
    TipoNotificacao.solicitacaoEncerrada => Icons.block,
    TipoNotificacao.partidaCancelada => Icons.event_busy,
    TipoNotificacao.lembretePartida => Icons.alarm,
    _ => Icons.notifications_none,
  };

  @override
  Widget build(BuildContext context) {
    const padding = EdgeInsets.fromLTRB(18, 22, 18, 26);
    if (_carregando) {
      return const Center(
        child: Padding(
          padding: EdgeInsets.all(40),
          child: CircularProgressIndicator(color: AppColors.green),
        ),
      );
    }
    if (_erro != null && _itens.isEmpty) {
      return ListView(
        padding: padding,
        children: [ErroCarregamento(mensagem: _erro!, onTentar: _recarregar)],
      );
    }
    final naoLidas = AppScope.of(context).notificacoesNaoLidas;
    return RefreshIndicator(
      color: AppColors.green,
      onRefresh: _recarregar,
      child: ListView(
        padding: padding,
        physics: const AlwaysScrollableScrollPhysics(),
        children: [
          const PageTitle(
            'O jogo não para.',
            subtitle: 'Fique por dentro de tudo que acontece com o seu time.',
          ),
          if (widget.onPreferencias != null)
            Align(
              alignment: Alignment.centerRight,
              child: TextButton.icon(
                onPressed: widget.onPreferencias,
                icon: const Icon(Icons.tune, size: 18),
                label: const Text('Preferências'),
              ),
            ),
          if (_itens.isEmpty)
            const EmptyState(
              title: 'Tudo tranquilo por aqui.',
              message: 'Avisaremos quando houver novidades do seu time.',
            )
          else ...[
            // Em telas estreitas (ou com fonte grande) o botão desce de linha.
            Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(
                  naoLidas == 0
                      ? 'Nenhuma não lida'
                      : naoLidas == 1
                      ? '1 não lida'
                      : '$naoLidas não lidas',
                  style: const TextStyle(color: AppColors.muted, fontSize: 12),
                ),
                if (naoLidas > 0)
                  TextButton(
                    onPressed: _marcandoTodas ? null : _marcarTodas,
                    child: Text(
                      _marcandoTodas ? 'Marcando…' : 'Marcar todas como lidas',
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 6),
            Panel(
              padding: EdgeInsets.zero,
              child: Column(
                children: [
                  for (var i = 0; i < _itens.length; i++) ...[
                    _ItemNotificacao(
                      notificacao: _itens[i],
                      icone: _icone(_itens[i].tipo),
                      onTap: () => _abrir(_itens[i]),
                    ),
                    if (i < _itens.length - 1)
                      const Divider(height: 1, indent: 14, endIndent: 14),
                  ],
                ],
              ),
            ),
            if (_temMais) ...[
              const SizedBox(height: 12),
              Center(
                child: _carregandoMais
                    ? const Padding(
                        padding: EdgeInsets.all(8),
                        child: CircularProgressIndicator(
                          color: AppColors.green,
                        ),
                      )
                    : OutlinedButton(
                        onPressed: _carregarMais,
                        child: const Text('Ver notificações anteriores'),
                      ),
              ),
            ],
          ],
        ],
      ),
    );
  }
}

class _ItemNotificacao extends StatelessWidget {
  const _ItemNotificacao({
    required this.notificacao,
    required this.icone,
    required this.onTap,
  });
  final Notificacao notificacao;
  final IconData icone;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final n = notificacao;
    final quando = n.dataCriacao;
    return Semantics(
      label: n.lida ? null : 'Não lida',
      child: Material(
        // Não lidas com fundo verde-claro, como os destaques do app.
        color: n.lida ? Colors.transparent : const Color(0xFFF1F8EC),
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Row(
              children: [
                CircleAvatar(
                  backgroundColor: n.lida
                      ? const Color(0xFFF0F2F0)
                      : const Color(0xFFEAF4E8),
                  child: Icon(
                    icone,
                    size: 18,
                    color: n.lida ? AppColors.muted : AppColors.green,
                  ),
                ),
                const SizedBox(width: 11),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        n.titulo,
                        style: TextStyle(
                          fontWeight: n.lida
                              ? FontWeight.w600
                              : FontWeight.w800,
                          fontSize: 12,
                          color: n.lida ? AppColors.muted : AppColors.ink,
                        ),
                      ),
                      Text(
                        n.mensagem,
                        style: const TextStyle(
                          color: AppColors.muted,
                          fontSize: 10,
                          height: 1.45,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        '${Formatos.relativo(quando)} · '
                        '${Formatos.dataNumerica(quando)} às ${Formatos.hora(quando)}',
                        style: const TextStyle(
                          color: AppColors.muted,
                          fontSize: 9,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                if (!n.lida)
                  Container(
                    key: const ValueKey('marcador-nao-lida'),
                    width: 9,
                    height: 9,
                    decoration: const BoxDecoration(
                      color: AppColors.green,
                      shape: BoxShape.circle,
                    ),
                  )
                else
                  const Icon(
                    Icons.chevron_right,
                    size: 18,
                    color: AppColors.muted,
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Mapa ilustrativo: os marcadores não usam coordenadas reais. Integração com
/// mapa e geolocalização é decisão pendente.
class MapScreen extends StatefulWidget {
  const MapScreen({super.key, required this.onSelect});
  final ValueChanged<AnuncioPartida> onSelect;
  @override
  State<MapScreen> createState() => _MapScreenState();
}

class _MapScreenState extends State<MapScreen> {
  AnuncioPartida? selected;

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    return Carregador<List<AnuncioPartida>>(
      carregar: () => app.repositorios.anuncios.buscar(const FiltroAnuncios()),
      builder: (context, anuncios, _) {
        final atual = anuncios.contains(selected)
            ? selected
            : anuncios.firstOrNull;
        final marcadores = anuncios.take(5).toList();
        return ListView(
          padding: const EdgeInsets.fromLTRB(18, 22, 18, 25),
          children: [
            const PageTitle(
              'O futebol acontece perto de você.',
              subtitle: 'Explore os campos, quadras e times da sua região.',
            ),
            Container(
              height: 300,
              clipBehavior: Clip.antiAlias,
              decoration: BoxDecoration(
                color: const Color(0xFFE8EFE4),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Stack(
                children: [
                  Positioned(
                    left: 40,
                    right: 25,
                    top: 80,
                    child: Transform.rotate(
                      angle: -.2,
                      child: Container(height: 20, color: Colors.white),
                    ),
                  ),
                  Positioned(
                    left: -30,
                    right: -20,
                    top: 180,
                    child: Transform.rotate(
                      angle: .12,
                      child: Container(height: 24, color: Colors.white),
                    ),
                  ),
                  const Positioned(
                    left: 22,
                    top: 145,
                    child: Chip(
                      avatar: Icon(Icons.my_location, size: 14),
                      label: Text(
                        'Você está aqui',
                        style: TextStyle(fontSize: 9),
                      ),
                    ),
                  ),
                  for (var i = 0; i < marcadores.length; i++)
                    Positioned(
                      left: 35.0 + i * 65,
                      top: 80.0 + (i % 2) * 95,
                      child: GestureDetector(
                        onTap: () => setState(() => selected = marcadores[i]),
                        child: const CircleAvatar(
                          backgroundColor: AppColors.forest,
                          child: Text('⚽', style: TextStyle(fontSize: 17)),
                        ),
                      ),
                    ),
                  Positioned(
                    left: 10,
                    bottom: 10,
                    child: Text(
                      'Mapa ilustrativo · ${app.time!.localExibicao}',
                      style: const TextStyle(
                        fontSize: 9,
                        color: AppColors.muted,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 13),
            if (atual == null)
              const EmptyState(
                title: 'Nenhum rival por aqui. Ainda.',
                message:
                    'Assim que novos jogos forem anunciados, eles aparecem aqui.',
              )
            else ...[
              Text(
                'Perto de você · ${atual.time.nome}',
                style: const TextStyle(
                  fontWeight: FontWeight.w800,
                  fontSize: 14,
                ),
              ),
              const SizedBox(height: 8),
              AnuncioCard(anuncio: atual, onTap: () => widget.onSelect(atual)),
              for (final g in anuncios.where((g) => g.id != atual.id).take(2))
                ListTile(
                  leading: Crest(
                    imagem: g.time.urlEscudo,
                    label: g.time.siglaExibicao,
                    small: true,
                  ),
                  title: Text(
                    g.time.nome,
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  subtitle: Text(
                    [
                      if (g.distanciaKm != null)
                        Formatos.distancia(g.distanciaKm!),
                      g.modalidade.nome,
                    ].join(' · '),
                    style: const TextStyle(fontSize: 10),
                  ),
                  onTap: () => setState(() => selected = g),
                ),
            ],
          ],
        );
      },
    );
  }
}

class ConfirmationScreen extends StatelessWidget {
  const ConfirmationScreen({
    super.key,
    required this.idPartida,
    required this.onChat,
    required this.onCancel,
    this.onAvaliar,
  });
  final String idPartida;
  final ValueChanged<String> onChat;
  final ValueChanged<Partida> onCancel;

  /// Partida concluída e ainda sem a avaliação do meu time.
  final ValueChanged<Partida>? onAvaliar;

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final meuTime = app.time!;
    return Carregador<Partida>(
      carregar: () => app.repositorios.partidas.obter(idPartida),
      builder: (context, partida, _) {
        final adversario = partida.adversarioDe(meuTime.id);
        final cancelada = partida.status == StatusPartida.cancelada;
        // Concluída: nome e escudo do meu time no dia do jogo (histórico).
        final eu = partida.concluida
            ? (partida.timeAnunciante.id == meuTime.id
                  ? partida.timeAnunciante
                  : partida.timeAdversario)
            : null;
        return ListView(
          padding: const EdgeInsets.fromLTRB(18, 28, 18, 28),
          children: [
            Icon(
              cancelada ? Icons.cancel : Icons.check_circle,
              color: cancelada ? AppColors.muted : AppColors.green,
              size: 52,
            ),
            const SizedBox(height: 9),
            Text(
              switch (partida.status) {
                StatusPartida.confirmada => 'AGORA É SÓ ENTRAR EM CAMPO',
                StatusPartida.realizada => 'APITO FINAL',
                StatusPartida.cancelada => 'PARTIDA CANCELADA',
              },
              textAlign: TextAlign.center,
              style: const TextStyle(
                color: AppColors.muted,
                fontSize: 9,
                letterSpacing: 1.2,
                fontWeight: FontWeight.w800,
              ),
            ),
            const SizedBox(height: 5),
            Text(
              switch (partida.status) {
                StatusPartida.confirmada => 'Partida confirmada!',
                StatusPartida.realizada => 'Partida concluída',
                StatusPartida.cancelada => 'Partida cancelada',
              },
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 23, fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: 4),
            if (partida.status == StatusPartida.confirmada)
              const Text(
                'Chame a equipe. Seu próximo jogo já tem dia e hora.',
                textAlign: TextAlign.center,
                style: TextStyle(color: AppColors.muted, fontSize: 11),
              ),
            if (partida.concluida)
              Text(
                partida.avaliacaoPendente
                    ? 'Encerrada no horário previsto. Que tal avaliar o adversário?'
                    : 'Encerrada no horário previsto. Obrigado por avaliar!',
                textAlign: TextAlign.center,
                style: const TextStyle(color: AppColors.muted, fontSize: 11),
              ),
            const SizedBox(height: 18),
            Panel(
              child: Column(
                children: [
                  TagPill('Amistoso · ${partida.modalidade.nome}', green: true),
                  const SizedBox(height: 17),
                  Row(
                    children: [
                      Expanded(
                        child: Column(
                          children: [
                            Crest(
                              imagem: eu?.urlEscudo ?? meuTime.urlEscudo,
                              label: eu?.siglaExibicao ?? meuTime.siglaExibicao,
                            ),
                            Text(
                              eu?.nome ?? meuTime.nome,
                              textAlign: TextAlign.center,
                              style: const TextStyle(
                                fontWeight: FontWeight.w700,
                                fontSize: 11,
                              ),
                            ),
                            Text(
                              meuTime.localExibicao,
                              style: const TextStyle(
                                fontSize: 9,
                                color: AppColors.muted,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const Text(
                        'VS',
                        style: TextStyle(
                          fontWeight: FontWeight.w800,
                          color: AppColors.muted,
                        ),
                      ),
                      Expanded(
                        child: Column(
                          children: [
                            Crest(
                              imagem: adversario.urlEscudo,
                              label: adversario.siglaExibicao,
                            ),
                            Text(
                              adversario.nome,
                              textAlign: TextAlign.center,
                              style: const TextStyle(
                                fontWeight: FontWeight.w700,
                                fontSize: 11,
                              ),
                            ),
                            Text(
                              adversario.localExibicao,
                              style: const TextStyle(
                                fontSize: 9,
                                color: AppColors.muted,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const Divider(height: 24),
                  _Info(
                    icon: Icons.calendar_today_outlined,
                    label: 'Data',
                    value: Formatos.dataComAno(partida.dataHoraInicio),
                  ),
                  _Info(
                    icon: Icons.access_time,
                    label: 'Horário',
                    value: horarioDaPartidaTexto(partida),
                  ),
                  if (partida.concluida)
                    _Info(
                      icon: Icons.flag_outlined,
                      label: 'Status',
                      value: StatusPartida.realizada.rotulo,
                    ),
                  _Info(
                    icon: Icons.place_outlined,
                    label: 'Local',
                    value: [
                      partida.nomeLocal,
                      [
                        if (partida.endereco != null) partida.endereco!,
                        '${partida.cidade}, ${partida.siglaEstado}',
                      ].join(' · '),
                    ].join('\n'),
                  ),
                  if (partida.concluida) ...[
                    const Divider(height: 22),
                    _SituacaoAvaliacao(
                      partida: partida,
                      onAvaliar: onAvaliar == null
                          ? null
                          : () => onAvaliar!(partida),
                    ),
                  ],
                  const SizedBox(height: 8),
                  ActionButton(
                    'Abrir localização',
                    outline: true,
                    icon: Icons.place_outlined,
                    expand: true,
                    // Pendente: abrir app de mapas (requer url_launcher).
                    onPressed: () => _avisar(
                      context,
                      'Abrir no mapa estará disponível em breve.',
                    ),
                  ),
                  const SizedBox(height: 8),
                  ActionButton(
                    'Conversar',
                    icon: Icons.chat_bubble_outline,
                    expand: true,
                    onPressed: () => onChat(partida.idSolicitacao),
                  ),
                  if (partida.status == StatusPartida.confirmada)
                    TextButton(
                      onPressed: () => onCancel(partida),
                      child: const Text(
                        'Cancelar partida',
                        style: TextStyle(color: Colors.red, fontSize: 11),
                      ),
                    ),
                ],
              ),
            ),
          ],
        );
      },
    );
  }
}

/// Avaliação de uma partida concluída: pendente (com o botão) ou já feita.
class _SituacaoAvaliacao extends StatelessWidget {
  const _SituacaoAvaliacao({required this.partida, this.onAvaliar});
  final Partida partida;
  final VoidCallback? onAvaliar;

  @override
  Widget build(BuildContext context) {
    final minha = partida.minhaAvaliacao;
    if (partida.avaliacaoPendente) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Align(
            alignment: Alignment.centerLeft,
            child: TagPill('Avaliação pendente', orange: true),
          ),
          const SizedBox(height: 6),
          const Text(
            'Conte como foi jogar contra esse time. A avaliação é opcional.',
            style: TextStyle(color: AppColors.muted, fontSize: 11),
          ),
          if (onAvaliar != null) ...[
            const SizedBox(height: 10),
            ActionButton(
              'Avaliar equipe',
              icon: Icons.star,
              expand: true,
              onPressed: onAvaliar,
            ),
          ],
        ],
      );
    }
    final nota = minha?.nota?.round();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const TagPill('Avaliada', green: true),
        if (nota != null) ...[
          const SizedBox(height: 6),
          Text(
            '${'★' * nota}${'☆' * (5 - nota)}  ${NovaAvaliacao.descricao(nota)}',
            style: const TextStyle(color: AppColors.green, fontSize: 13),
          ),
        ],
        if (minha?.comentario?.isNotEmpty ?? false)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(
              '“${minha!.comentario}”',
              style: const TextStyle(color: AppColors.muted, fontSize: 11),
            ),
          ),
      ],
    );
  }
}

class _Info extends StatelessWidget {
  const _Info({required this.icon, required this.label, required this.value});
  final IconData icon;
  final String label, value;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, size: 18, color: AppColors.green),
        const SizedBox(width: 10),
        // Valor longo (local, endereço) quebra a linha, sem estourar.
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                label,
                style: const TextStyle(fontSize: 9, color: AppColors.muted),
              ),
              Text(
                value,
                style: const TextStyle(
                  fontSize: 11,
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

/// Avaliação da equipe adversária: 1 a 5 estrelas e comentário opcional.
/// Não é obrigatória; pode ser feita depois, pelo histórico.
class ReviewScreen extends StatefulWidget {
  const ReviewScreen({
    super.key,
    required this.partida,
    required this.onSubmit,
  });
  final Partida partida;
  final Future<void> Function(NovaAvaliacao) onSubmit;
  @override
  State<ReviewScreen> createState() => _ReviewScreenState();
}

class _ReviewScreenState extends State<ReviewScreen> {
  int nota = 0;
  final comentario = TextEditingController();
  bool enviando = false;

  @override
  void dispose() {
    comentario.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final p = widget.partida;
    final adversario = p.adversarioDe(app.time!.id);
    return ListView(
      padding: const EdgeInsets.fromLTRB(18, 22, 18, 28),
      children: [
        const PageTitle(
          'Como foi o jogo?',
          subtitle:
              'Avalie a equipe adversária. Sua opinião ajuda a comunidade a encontrar bons jogos.',
        ),
        Panel(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Crest(
                    imagem: adversario.urlEscudo,
                    label: adversario.siglaExibicao,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'Equipe adversária',
                          style: TextStyle(
                            color: AppColors.muted,
                            fontSize: 10,
                          ),
                        ),
                        Text(
                          adversario.nome,
                          style: const TextStyle(
                            fontWeight: FontWeight.w800,
                            fontSize: 15,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const Divider(height: 24),
              _Info(
                icon: Icons.sports_soccer_outlined,
                label: 'Partida',
                value: 'Amistoso · ${p.modalidade.nome}',
              ),
              _Info(
                icon: Icons.calendar_today_outlined,
                label: 'Data',
                value: Formatos.dataComAno(p.dataHoraInicio),
              ),
              _Info(
                icon: Icons.access_time,
                label: 'Horário',
                value: horarioDaPartidaTexto(p),
              ),
              _Info(
                icon: Icons.place_outlined,
                label: 'Local',
                value: '${p.nomeLocal}\n${p.cidade}, ${p.siglaEstado}',
              ),
              const Divider(height: 24),
              const Text(
                'Sua nota',
                style: TextStyle(fontWeight: FontWeight.w800),
              ),
              const SizedBox(height: 6),
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  for (var estrela = 1; estrela <= 5; estrela++)
                    IconButton(
                      key: Key('estrela-$estrela'),
                      tooltip:
                          '$estrela ${estrela == 1 ? 'estrela' : 'estrelas'}: ${NovaAvaliacao.descricao(estrela)}',
                      onPressed: enviando
                          ? null
                          : () => setState(() => nota = estrela),
                      icon: Icon(
                        nota >= estrela ? Icons.star : Icons.star_border,
                        size: 36,
                        color: nota >= estrela
                            ? const Color(0xFFF2B844)
                            : const Color(0xFFB9C2BA),
                      ),
                    ),
                ],
              ),
              Center(
                child: Text(
                  nota == 0
                      ? 'Toque nas estrelas para dar sua nota.'
                      : '$nota de 5 · ${NovaAvaliacao.descricao(nota)}',
                  key: const Key('descricao-nota'),
                  style: TextStyle(
                    color: nota == 0 ? AppColors.muted : AppColors.green,
                    fontWeight: nota == 0 ? FontWeight.w500 : FontWeight.w800,
                    fontSize: 13,
                  ),
                ),
              ),
              const SizedBox(height: 16),
              TextField(
                controller: comentario,
                enabled: !enviando,
                minLines: 2,
                maxLines: 5,
                maxLength: NovaAvaliacao.limiteComentario,
                textCapitalization: TextCapitalization.sentences,
                decoration: const InputDecoration(
                  labelText: 'Comentário (opcional)',
                  hintText:
                      'Conte como foi a experiência de jogar contra esse time.',
                ),
              ),
              const SizedBox(height: 12),
              if (enviando)
                const Padding(
                  padding: EdgeInsets.only(bottom: 10),
                  child: LinearProgressIndicator(minHeight: 3),
                ),
              ActionButton(
                enviando ? 'Enviando…' : 'Enviar avaliação',
                icon: Icons.star,
                expand: true,
                onPressed: enviando ? null : _enviar,
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        const Text(
          'A avaliação não é obrigatória. Se preferir, avalie depois pelo histórico em Meus Jogos.',
          textAlign: TextAlign.center,
          style: TextStyle(color: AppColors.muted, fontSize: 11),
        ),
      ],
    );
  }

  Future<void> _enviar() async {
    if (nota == 0) {
      _avisar(context, 'Escolha de 1 a 5 estrelas antes de enviar.');
      return;
    }
    setState(() => enviando = true);
    try {
      final texto = comentario.text.trim();
      await widget.onSubmit(
        NovaAvaliacao(
          idPartida: widget.partida.id,
          nota: nota,
          comentario: texto.isEmpty ? null : texto,
        ),
      );
    } finally {
      if (mounted) setState(() => enviando = false);
    }
  }
}

class AuthScreen extends StatefulWidget {
  const AuthScreen({
    super.key,
    required this.page,
    required this.onPage,
    required this.onDone,
  });
  final String page;
  final ValueChanged<String> onPage;

  /// Chamado após sucesso com a mensagem a exibir.
  final ValueChanged<String> onDone;
  @override
  State<AuthScreen> createState() => _AuthScreenState();
}

class _AuthScreenState extends State<AuthScreen> {
  final form = GlobalKey<FormState>();
  final nome = TextEditingController(),
      email = TextEditingController(),
      senha = TextEditingController(),
      nomeTime = TextEditingController(),
      cidade = TextEditingController();
  String? estado;
  bool enviando = false;

  /// Recuperação pedida: a tela mostra a orientação no lugar do formulário.
  bool linkEnviado = false;

  static const _senhaMinima = 8;

  @override
  void didUpdateWidget(AuthScreen anterior) {
    super.didUpdateWidget(anterior);
    if (anterior.page != widget.page) linkEnviado = false;
  }

  @override
  void dispose() {
    for (final c in [nome, email, senha, nomeTime, cidade]) {
      c.dispose();
    }
    super.dispose();
  }

  String? _obrigatorio(String? v) =>
      (v == null || v.trim().isEmpty) ? 'Campo obrigatório' : null;

  String? _email(String? v) =>
      RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(v?.trim() ?? '')
      ? null
      : 'Informe um e-mail válido';

  @override
  Widget build(BuildContext context) {
    final page = widget.page;
    if (page == 'forgot' && linkEnviado) return _linkEnviado();
    final refs = AppScope.of(context).referencias;
    final title = page == 'login'
        ? 'Seu time em campo.'
        : page == 'forgot'
        ? 'Recupere seu acesso'
        : 'Vamos começar?';
    return Form(
      key: form,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(22, 40, 22, 30),
        children: [
          const Center(child: BrandMark()),
          const SizedBox(height: 38),
          Container(
            padding: const EdgeInsets.all(20),
            decoration: BoxDecoration(
              color: AppColors.forest,
              borderRadius: BorderRadius.circular(13),
            ),
            child: const Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'O próximo rival.\nA próxima história.',
                  style: TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.w800,
                    fontSize: 23,
                    height: 1.2,
                  ),
                ),
                SizedBox(height: 8),
                Text(
                  'O futebol conecta. A gente dá o primeiro passe.',
                  style: TextStyle(color: Colors.white70, fontSize: 11),
                ),
              ],
            ),
          ),
          const SizedBox(height: 23),
          Text(
            title,
            style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 22),
          ),
          const SizedBox(height: 5),
          Text(
            page == 'forgot'
                ? 'Informe seu e-mail para receber um link de recuperação.'
                : page == 'register'
                ? 'Cadastre os dados do responsável e do seu time.'
                : 'Entre e encontre o próximo adversário.',
            style: const TextStyle(color: AppColors.muted, fontSize: 12),
          ),
          const SizedBox(height: 17),
          if (page == 'register') ...[
            TextFormField(
              controller: nome,
              decoration: const InputDecoration(
                labelText: 'Nome do responsável',
                hintText: 'Seu nome',
              ),
              validator: _obrigatorio,
            ),
            const SizedBox(height: 10),
          ],
          TextFormField(
            controller: email,
            keyboardType: TextInputType.emailAddress,
            autofillHints: const [AutofillHints.email],
            decoration: const InputDecoration(
              labelText: 'E-mail',
              hintText: 'voce@email.com',
            ),
            validator: _email,
          ),
          if (page != 'forgot') ...[
            const SizedBox(height: 10),
            TextFormField(
              controller: senha,
              obscureText: true,
              autofillHints: const [AutofillHints.password],
              decoration: const InputDecoration(
                labelText: 'Senha',
                hintText: 'Pelo menos $_senhaMinima caracteres',
              ),
              validator: (v) =>
                  page == 'register' && (v ?? '').length < _senhaMinima
                  ? 'A senha precisa de pelo menos $_senhaMinima caracteres'
                  : (v ?? '').isEmpty
                  ? 'Informe a senha'
                  : null,
            ),
          ],
          if (page == 'register') ..._camposTime(refs),
          if (page == 'login')
            Align(
              alignment: Alignment.centerRight,
              child: TextButton(
                onPressed: () => widget.onPage('forgot'),
                child: const Text('Esqueci minha senha'),
              ),
            )
          else
            const SizedBox(height: 14),
          ActionButton(
            enviando
                ? 'Aguarde…'
                : page == 'forgot'
                ? 'Enviar link'
                : page == 'register'
                ? 'Criar perfil do time'
                : 'Entrar',
            icon: Icons.arrow_forward,
            expand: true,
            onPressed: enviando ? null : _enviar,
          ),
          const SizedBox(height: 8),
          if (page == 'login')
            OutlinedButton(
              onPressed: () => _avisar(
                context,
                'O login com Google estará disponível na versão conectada.',
              ),
              child: const Text('G   Entrar com Google'),
            ),
          Center(
            child: TextButton(
              onPressed: () =>
                  widget.onPage(page == 'login' ? 'register' : 'login'),
              child: Text(
                page == 'register'
                    ? 'Já tem conta? Entrar'
                    : page == 'forgot'
                    ? 'Lembrou a senha? Entrar'
                    : 'Ainda não tem conta? Criar conta',
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// Pedido de recuperação feito. A mensagem é a mesma para qualquer e-mail:
  /// o app não sabe (nem diz) se a conta existe.
  Widget _linkEnviado() => ListView(
    padding: const EdgeInsets.fromLTRB(22, 40, 22, 30),
    children: [
      const Center(child: BrandMark()),
      const SizedBox(height: 38),
      const Icon(
        Icons.mark_email_read_outlined,
        size: 56,
        color: AppColors.green,
      ),
      const SizedBox(height: 14),
      const Text(
        'Confira seu e-mail',
        textAlign: TextAlign.center,
        style: TextStyle(fontWeight: FontWeight.w800, fontSize: 22),
      ),
      const SizedBox(height: 10),
      // O endereço em linha própria: endereços longos não quebram no meio
      // do texto corrido.
      const Text(
        'Se este e-mail estiver cadastrado:',
        textAlign: TextAlign.center,
        style: TextStyle(fontSize: 14, height: 1.4),
      ),
      const SizedBox(height: 4),
      Text(
        email.text.trim().toLowerCase(),
        textAlign: TextAlign.center,
        style: const TextStyle(
          fontSize: 14,
          height: 1.4,
          fontWeight: FontWeight.w700,
        ),
      ),
      const SizedBox(height: 4),
      const Text(
        'você vai receber um link para criar uma nova senha. '
        'O link vale por 30 minutos.',
        textAlign: TextAlign.center,
        style: TextStyle(fontSize: 14, height: 1.4),
      ),
      const SizedBox(height: 10),
      const Text(
        'Abra o e-mail neste celular e toque em "Redefinir minha senha". '
        'Não chegou? Veja a caixa de spam ou peça de novo em alguns minutos.',
        textAlign: TextAlign.center,
        style: TextStyle(color: AppColors.muted, fontSize: 12, height: 1.4),
      ),
      const SizedBox(height: 24),
      ActionButton(
        'Voltar para o login',
        icon: Icons.arrow_forward,
        expand: true,
        onPressed: () => widget.onPage('login'),
      ),
      const SizedBox(height: 8),
      Center(
        child: TextButton(
          onPressed: () => setState(() => linkEnviado = false),
          child: const Text('Usar outro e-mail'),
        ),
      ),
    ],
  );

  /// Só o necessário para a conta. Modalidade, categoria, nível e quantidade
  /// de jogadores são informados em cada anúncio de partida.
  List<Widget> _camposTime(Referencias refs) {
    return [
      const SizedBox(height: 10),
      TextFormField(
        controller: nomeTime,
        decoration: const InputDecoration(
          labelText: 'Nome do time',
          hintText: 'Ex.: União FC',
        ),
        validator: _obrigatorio,
      ),
      const SizedBox(height: 10),
      DropdownButtonFormField<String>(
        initialValue: estado,
        decoration: const InputDecoration(labelText: 'Estado'),
        items: refs.estados
            .map((e) => DropdownMenuItem(value: e.sigla, child: Text(e.sigla)))
            .toList(),
        onChanged: (v) => setState(() {
          // Cidade de outro estado nunca fica selecionada por engano.
          if (v != estado) cidade.clear();
          estado = v;
        }),
        validator: (v) => v == null ? 'Selecione o estado' : null,
      ),
      const SizedBox(height: 10),
      CampoCidade(controller: cidade, siglaEstado: estado),
    ];
  }

  Future<void> _enviar() async {
    if (!form.currentState!.validate()) return;
    final app = AppScope.of(context);
    setState(() => enviando = true);
    try {
      switch (widget.page) {
        case 'forgot':
          await app.repositorios.auth.solicitarRecuperacaoSenha(
            email.text.trim().toLowerCase(),
          );
          if (mounted) setState(() => linkEnviado = true);
        case 'register':
          // O validador da cidade já exigiu a lista carregada.
          final municipios = Municipios.carregado!;
          await app.cadastrar(
            CadastroCapitao(
              nome: nome.text.trim(),
              email: email.text.trim().toLowerCase(),
              senha: senha.text,
              nomeTime: nomeTime.text.trim(),
              // Nome oficial do IBGE, mesmo se digitado sem acento.
              cidade: municipios.oficial(estado!, cidade.text)!,
              siglaEstado: estado!,
            ),
          );
          widget.onDone('Bem-vindo ao Joga Contra!');
        default:
          await app.entrar(email.text.trim().toLowerCase(), senha.text);
          widget.onDone('Bem-vindo ao Joga Contra!');
      }
    } catch (e) {
      if (mounted) _avisar(context, '$e');
    } finally {
      if (mounted) setState(() => enviando = false);
    }
  }
}

/// Nova senha a partir do link do e-mail de recuperação. Mostra também o que
/// fazer quando o link expirou, já foi usado, foi substituído ou é inválido.
class RedefinirSenhaScreen extends StatefulWidget {
  const RedefinirSenhaScreen({
    super.key,
    required this.onPedirNovoLink,
    required this.onConcluir,
  });

  /// Leva à tela "Esqueci minha senha".
  final VoidCallback onPedirNovoLink;

  /// Senha trocada ou desistência: volta para o login.
  final VoidCallback onConcluir;

  @override
  State<RedefinirSenhaScreen> createState() => _RedefinirSenhaScreenState();
}

class _RedefinirSenhaScreenState extends State<RedefinirSenhaScreen> {
  final form = GlobalKey<FormState>();
  final nova = TextEditingController(), confirmacao = TextEditingController();
  bool enviando = false, ocultar = true, concluido = false;

  /// Link que não serve mais: título e explicação vinda da API.
  (String, String)? problemaLink;

  /// Outros erros (validação, sem conexão): exibidos sob o formulário.
  String? erro;

  static const _senhaMinima = 8;

  /// Mesmo limite da API: o bcrypt considera só 72 bytes.
  static const _senhaMaximaBytes = 72;
  static const _titulosProblema = {
    'TOKEN_EXPIRADO': 'Link expirado',
    'TOKEN_UTILIZADO': 'Link já utilizado',
    'TOKEN_SUBSTITUIDO': 'Link substituído',
    'TOKEN_INVALIDO': 'Link inválido',
  };

  @override
  void dispose() {
    nova.dispose();
    confirmacao.dispose();
    super.dispose();
  }

  String? _validarNova(String? v) {
    final senha = v ?? '';
    if (senha.trim().length < _senhaMinima) {
      return 'A senha precisa de pelo menos $_senhaMinima caracteres';
    }
    if (utf8.encode(senha).length > _senhaMaximaBytes) {
      return 'Senha longa demais';
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final token = AppScope.of(context).tokenRedefinicao ?? '';
    final problema =
        problemaLink ??
        (token.isEmpty
            ? (
                'Link inválido',
                'Este link está incompleto. Abra de novo o e-mail ou peça um novo link.',
              )
            : null);
    return Form(
      key: form,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(22, 40, 22, 30),
        children: [
          const Center(child: BrandMark()),
          const SizedBox(height: 38),
          if (concluido)
            ..._resultado(
              icone: Icons.check_circle_outline,
              cor: AppColors.green,
              titulo: 'Senha alterada!',
              texto:
                  'Sua nova senha já vale. Por segurança, as sessões abertas '
                  'em outros aparelhos foram encerradas.',
              acoes: [
                ActionButton(
                  'Voltar para o login',
                  icon: Icons.arrow_forward,
                  expand: true,
                  onPressed: widget.onConcluir,
                ),
              ],
            )
          else if (problema != null)
            ..._resultado(
              icone: Icons.link_off,
              cor: AppColors.muted,
              titulo: problema.$1,
              texto: problema.$2,
              acoes: [
                ActionButton(
                  'Pedir novo link',
                  icon: Icons.mail_outline,
                  expand: true,
                  onPressed: widget.onPedirNovoLink,
                ),
                const SizedBox(height: 8),
                Center(
                  child: TextButton(
                    onPressed: widget.onConcluir,
                    child: const Text('Voltar para o login'),
                  ),
                ),
              ],
            )
          else
            ..._formulario(),
        ],
      ),
    );
  }

  List<Widget> _formulario() => [
    const Text(
      'Crie uma nova senha',
      style: TextStyle(fontWeight: FontWeight.w800, fontSize: 22),
    ),
    const SizedBox(height: 5),
    const Text(
      'Use pelo menos 8 caracteres. Depois, entre com a nova senha.',
      style: TextStyle(color: AppColors.muted, fontSize: 12),
    ),
    const SizedBox(height: 17),
    TextFormField(
      controller: nova,
      obscureText: ocultar,
      autofillHints: const [AutofillHints.newPassword],
      decoration: InputDecoration(
        labelText: 'Nova senha',
        hintText: 'Pelo menos $_senhaMinima caracteres',
        suffixIcon: IconButton(
          tooltip: ocultar ? 'Mostrar senha' : 'Ocultar senha',
          onPressed: () => setState(() => ocultar = !ocultar),
          icon: Icon(ocultar ? Icons.visibility : Icons.visibility_off),
        ),
      ),
      validator: _validarNova,
    ),
    const SizedBox(height: 10),
    TextFormField(
      controller: confirmacao,
      obscureText: ocultar,
      autofillHints: const [AutofillHints.newPassword],
      decoration: const InputDecoration(labelText: 'Confirmar nova senha'),
      validator: (v) => v != nova.text ? 'As senhas não são iguais' : null,
    ),
    if (erro != null) ...[
      const SizedBox(height: 12),
      Text(
        erro!,
        style: TextStyle(
          color: Theme.of(context).colorScheme.error,
          fontSize: 13,
        ),
      ),
    ],
    const SizedBox(height: 18),
    ActionButton(
      enviando ? 'Salvando…' : 'Salvar nova senha',
      icon: Icons.check,
      expand: true,
      onPressed: enviando ? null : _salvar,
    ),
    if (enviando) ...[
      const SizedBox(height: 10),
      const LinearProgressIndicator(color: AppColors.green),
    ],
    const SizedBox(height: 8),
    Center(
      child: TextButton(
        onPressed: enviando ? null : widget.onConcluir,
        child: const Text('Cancelar'),
      ),
    ),
  ];

  List<Widget> _resultado({
    required IconData icone,
    required Color cor,
    required String titulo,
    required String texto,
    required List<Widget> acoes,
  }) => [
    Icon(icone, size: 56, color: cor),
    const SizedBox(height: 14),
    Text(
      titulo,
      textAlign: TextAlign.center,
      style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 22),
    ),
    const SizedBox(height: 10),
    Text(
      texto,
      textAlign: TextAlign.center,
      style: const TextStyle(fontSize: 14, height: 1.4),
    ),
    const SizedBox(height: 24),
    ...acoes,
  ];

  Future<void> _salvar() async {
    if (!form.currentState!.validate()) return;
    final app = AppScope.of(context);
    setState(() {
      enviando = true;
      erro = null;
    });
    try {
      await app.redefinirSenha(nova.text, confirmacao.text);
      if (mounted) setState(() => concluido = true);
    } on ApiException catch (e) {
      if (!mounted) return;
      final titulo = _titulosProblema[e.code];
      setState(() {
        if (titulo != null) {
          problemaLink = (titulo, e.message);
        } else {
          erro = e.message;
        }
      });
    } catch (e) {
      if (mounted) setState(() => erro = '$e');
    } finally {
      if (mounted) setState(() => enviando = false);
    }
  }
}

/// Preferências de notificação por categoria. Salva a cada toque; se a API
/// falhar, a opção volta ao que era.
class PreferenciasNotificacoesScreen extends StatefulWidget {
  const PreferenciasNotificacoesScreen({super.key});

  @override
  State<PreferenciasNotificacoesScreen> createState() =>
      _PreferenciasNotificacoesScreenState();
}

class _PreferenciasNotificacoesScreenState
    extends State<PreferenciasNotificacoesScreen> {
  PreferenciasNotificacoes? _atuais;
  bool _salvando = false;

  Future<void> _alterar(PreferenciasNotificacoes novas) async {
    final antes = _atuais;
    setState(() {
      _atuais = novas;
      _salvando = true;
    });
    try {
      final salvas = await AppScope.repos(
        context,
      ).notificacoes.salvarPreferencias(novas);
      if (mounted) setState(() => _atuais = salvas);
    } catch (e) {
      if (!mounted) return;
      setState(() => _atuais = antes);
      _avisar(context, '$e');
    } finally {
      if (mounted) setState(() => _salvando = false);
    }
  }

  Widget _opcao(
    String titulo,
    String descricao,
    bool valor,
    PreferenciasNotificacoes Function(bool) mudar,
  ) => SwitchListTile(
    value: valor,
    onChanged: _salvando ? null : (v) => _alterar(mudar(v)),
    activeThumbColor: AppColors.green,
    title: Text(
      titulo,
      style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13),
    ),
    subtitle: Text(
      descricao,
      style: const TextStyle(color: AppColors.muted, fontSize: 11),
    ),
  );

  @override
  Widget build(BuildContext context) => Carregador<PreferenciasNotificacoes>(
    carregar: () async =>
        _atuais ??= await AppScope.repos(context).notificacoes.preferencias(),
    builder: (context, _, _) {
      final p = _atuais!;
      return ListView(
        padding: const EdgeInsets.fromLTRB(18, 22, 18, 26),
        children: [
          const PageTitle(
            'Do seu jeito.',
            subtitle: 'Escolha sobre o que o Joga Contra deve te avisar.',
          ),
          Panel(
            padding: EdgeInsets.zero,
            // Material próprio: o efeito de toque das opções aparece sobre o painel.
            child: Material(
              type: MaterialType.transparency,
              child: Column(
                children: [
                  _opcao(
                    'Desafios',
                    'Desafio recebido, recusado ou encerrado.',
                    p.desafios,
                    (v) => p.copiar(desafios: v),
                  ),
                  const Divider(height: 1),
                  _opcao(
                    'Jogos',
                    'Desafio aceito, jogo cancelado e avaliação.',
                    p.jogos,
                    (v) => p.copiar(jogos: v),
                  ),
                  const Divider(height: 1),
                  _opcao(
                    'Chat',
                    'Novas mensagens dos capitães.',
                    p.chat,
                    (v) => p.copiar(chat: v),
                  ),
                  const Divider(height: 1),
                  _opcao(
                    'Lembretes de jogo',
                    '24 horas, 2 horas e 30 minutos antes.',
                    p.lembretes,
                    (v) => p.copiar(lembretes: v),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
          const Text(
            'Desativadas, as notificações continuam no histórico, mas '
            'chegam como lidas: não contam no sino nem aparecem no celular. '
            'Avisos sobre a segurança da sua conta continuam chegando.',
            style: TextStyle(
              color: AppColors.muted,
              fontSize: 11,
              height: 1.45,
            ),
          ),
        ],
      );
    },
  );
}
