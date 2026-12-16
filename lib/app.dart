import 'dart:async';
import 'package:flutter/material.dart';
import 'core/formatters.dart';
import 'models/anuncio_partida.dart';
import 'models/notificacao.dart';
import 'models/partida.dart';
import 'models/solicitacao_confronto.dart';
import 'models/time.dart';
import 'screens/account_screens.dart';
import 'screens/activity_screens.dart';
import 'screens/discover_screen.dart';
import 'screens/game_detail_screen.dart';
import 'screens/home_screen.dart';
import 'screens/meu_anuncio_screen.dart';
import 'services/push.dart';
import 'services/selecao_imagem.dart';
import 'state/app_state.dart';
import 'theme/app_theme.dart';
import 'widgets/carregador.dart';
import 'widgets/dialogo_foto_time.dart';

class AppShell extends StatefulWidget {
  const AppShell({super.key});
  @override
  State<AppShell> createState() => _AppShellState();
}

class _AppShellState extends State<AppShell> with WidgetsBindingObserver {
  /// Com o app aberto, avisa a API de tempos em tempos que as mensagens
  /// recebidas chegaram ao aparelho (indicador "entregue" para quem enviou).
  static const intervaloSincronizacao = Duration(seconds: 30);
  Timer? _sincronizacao;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _sincronizacao = Timer.periodic(
      intervaloSincronizacao,
      (_) => _sincronizar(),
    );
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState estado) {
    if (estado == AppLifecycleState.resumed) _sincronizar();
  }

  StreamSubscription<MensagemPush>? _avisosPush;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _avisosPush ??= app.avisosPush.listen(_avisarPush);
  }

  /// Push com o app aberto: o sistema não mostra nada, então um aviso discreto
  /// na própria tela (com "Ver") substitui a notificação, sem duplicar.
  void _avisarPush(MensagemPush m) {
    if (!mounted || !app.autenticado) return;
    // Mensagem da conversa que já está na tela: ela mesma se atualiza.
    if (page == 'chat' &&
        m.tipo == 'mensagem_recebida' &&
        m.referenciaId == idSolicitacao) {
      return;
    }
    if (page == 'notifications') _recarregar();
    // O evento chegou agora: Meus Jogos, Conversas e o anúncio aberto se
    // atualizam já, sem esperar a próxima sincronização (30 s).
    _sincronizar();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(m.corpo.isEmpty ? m.titulo : '${m.titulo}\n${m.corpo}'),
        behavior: SnackBarBehavior.floating,
        duration: const Duration(seconds: 5),
        action: SnackBarAction(label: 'Ver', onPressed: () => app.abrirPush(m)),
      ),
    );
  }

  /// Push tocado: marca como lida e abre o conteúdo, como na central. As telas
  /// buscam os dados na API, que confere se a conta participa deles.
  void _abrirPushPendente() {
    final m = app.consumirPush();
    if (m == null || !mounted) return;
    ScaffoldMessenger.of(context).hideCurrentSnackBar();
    app.repositorios.notificacoes
        .marcarComoLida(m.idNotificacao)
        .then((_) => app.atualizarNotificacoes(), onError: (_) => false);
    _abrirNotificacao(m.comoNotificacao());
  }

  /// Última versão das solicitações e partidas do meu time vista pelo app.
  String? _versaoDados;

  /// Telas de lista que se atualizam sozinhas quando a versão muda (ex.: outro
  /// time aceitou um desafio e os pedidos no mesmo horário foram encerrados).
  static const _paginasQueAtualizam = {'games', 'conversations', 'my-ad'};

  Future<void> _sincronizar() async {
    if (!mounted || !app.autenticado) return;
    // Contador do sino; com a central aberta, a lista recarrega se chegou
    // notificação nova.
    final chegouNotificacao = await app.atualizarNotificacoes();
    if (!mounted) return;
    if (chegouNotificacao && page == 'notifications') _recarregar();
    try {
      final r = await app.repositorios.solicitacoes.sincronizar();
      if (!mounted) return;
      final mudou = _versaoDados != null && r.versao != _versaoDados;
      _versaoDados = r.versao;
      if (mudou && _paginasQueAtualizam.contains(page)) _recarregar();
    } catch (_) {
      // Sem conexão: tenta de novo no próximo ciclo.
    }
  }

  // Vivem com a tela: os diálogos ainda os usam durante a animação de fechar.
  final _nomeTime = TextEditingController();
  final _descricaoTime = TextEditingController();

  /// Mesmo limite exibido no campo; a API aceita até 2000.
  static const _limiteDescricao = 500;

  static const _paginasAuth = {'login', 'register', 'forgot', 'reset'};

  String page = 'home', gameTab = GamesScreen.meusAnuncios;
  FiltrosBusca filtrosBusca = const FiltrosBusca();
  String? _donoFiltrosBusca;
  AnuncioPartida? anuncioSelecionado, anuncioEditando;
  String? idSolicitacao, idPartida;
  Partida? partidaAvaliada;

  /// Anúncio do meu time aberto (detalhes e interessados) e de onde veio.
  String? idMeuAnuncio;
  String _origemMeuAnuncio = 'games';

  /// Incrementado após alterações para recarregar a tela atual.
  int versao = 0;

  @override
  void dispose() {
    _sincronizacao?.cancel();
    _avisosPush?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    _nomeTime.dispose();
    _descricaoTime.dispose();
    super.dispose();
  }

  static const titles = <String, String>{
    'home': 'Início',
    'search': 'Buscar adversário',
    'create': 'Anunciar jogo',
    'conversations': 'Conversas',
    'chat': 'Conversa',
    'games': 'Meus jogos',
    'ads': 'Meus anúncios',
    'map': 'Mapa de jogos',
    'profile': 'Perfil do time',
    'notifications': 'Notificações',
    'notification-settings': 'Preferências de notificação',
    'details': 'Detalhes do jogo',
    'my-ad': 'Meu anúncio',
    'confirmed': 'Partida confirmada',
    'review': 'Avaliar partida',
    'login': 'Entrar',
    'register': 'Criar conta',
    'forgot': 'Recuperar acesso',
    'reset': 'Nova senha',
  };

  AppState get app => AppScope.of(context);

  void go(String next) {
    setState(() {
      if (next == 'create') anuncioEditando = null;
      page = next;
    });
    // A lista acabou de ser carregada: a versão atual vira a referência.
    if (_paginasQueAtualizam.contains(next)) {
      _versaoDados = null;
      _sincronizar();
    }
  }

  void _recarregar() => setState(() => versao++);

  void openAnuncio(AnuncioPartida anuncio) => setState(() {
    anuncioSelecionado = anuncio;
    page = 'details';
  });

  void openMeuAnuncio(String id) => setState(() {
    if (page != 'my-ad') _origemMeuAnuncio = page == 'ads' ? 'ads' : 'games';
    idMeuAnuncio = id;
    page = 'my-ad';
  });

  void openChat(String id) => setState(() {
    idSolicitacao = id;
    page = 'chat';
  });

  void openPartida(String id) => setState(() {
    idPartida = id;
    page = 'confirmed';
  });

  void notify(String message) => ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(
      content: Text(message),
      behavior: SnackBarBehavior.floating,
      duration: const Duration(seconds: 3),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    // Filtros da busca são da conta: outra conta (ou nenhuma) começa do zero.
    if (app.usuario?.id != _donoFiltrosBusca) {
      _donoFiltrosBusca = app.usuario?.id;
      filtrosBusca = const FiltrosBusca();
    }
    if (app.inicializando) {
      return const Scaffold(
        body: Center(child: CircularProgressIndicator(color: AppColors.green)),
      );
    }
    if (app.erroInicial != null) {
      return Scaffold(
        body: SafeArea(
          child: ListView(
            padding: const EdgeInsets.all(22),
            children: [
              const SizedBox(height: 60),
              ErroCarregamento(
                mensagem: app.erroInicial!,
                onTentar: app.inicializar,
              ),
            ],
          ),
        ),
      );
    }
    // Push tocado (inclusive com o app fechado): abre quando houver sessão; sem
    // sessão, espera o login.
    if (app.pushParaAbrir != null &&
        app.autenticado &&
        app.tokenRedefinicao == null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _abrirPushPendente());
    }
    // Link de redefinição de senha aberto: a tela de nova senha vem antes de
    // tudo, com ou sem sessão. Sem sessão, só as telas de autenticação.
    final atual = app.tokenRedefinicao != null
        ? 'reset'
        : app.autenticado || _paginasAuth.contains(page)
        ? page
        : 'login';
    // "Anunciar" saiu da barra: continua no Início (Anunciar jogo) e em Meus anúncios.
    final tabs = const ['home', 'search', 'games', 'conversations', 'profile'];
    final tabIndex = tabs.indexOf(atual);
    final telaAuth = _paginasAuth.contains(atual);
    return PopScope(
      canPop: atual == 'home' || atual == 'login',
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        if (atual == 'reset') return _fecharRedefinicao();
        go(telaAuth ? 'login' : _backFor(atual));
      },
      child: Scaffold(
        appBar: telaAuth
            ? null
            : AppBar(
                leading: atual == 'home'
                    ? null
                    : IconButton(
                        onPressed: () => go(_backFor(atual)),
                        icon: const Icon(Icons.arrow_back),
                      ),
                title: Text(
                  titles[atual] ?? 'Joga Contra',
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                actions: [
                  IconButton(
                    tooltip: 'Notificações',
                    onPressed: () => go('notifications'),
                    // Contador de não lidas, no padrão das conversas.
                    icon: Badge(
                      isLabelVisible: app.notificacoesNaoLidas > 0,
                      backgroundColor: AppColors.forest,
                      textColor: AppColors.lime,
                      label: Text(
                        app.notificacoesNaoLidas > 99
                            ? '99+'
                            : '${app.notificacoesNaoLidas}',
                        semanticsLabel: app.notificacoesNaoLidas == 1
                            ? '1 não lida'
                            : '${app.notificacoesNaoLidas} não lidas',
                      ),
                      child: const Icon(Icons.notifications_none),
                    ),
                  ),
                  IconButton(
                    tooltip: 'Perfil',
                    onPressed: () => go('profile'),
                    icon: CircleAvatar(
                      radius: 14,
                      backgroundColor: const Color(0xFFEAF2E8),
                      child: Text(
                        app.usuario?.inicial ?? '',
                        style: const TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w800,
                          color: AppColors.forest,
                        ),
                      ),
                    ),
                  ),
                ],
                bottom: PreferredSize(
                  preferredSize: const Size.fromHeight(1),
                  child: Container(height: 1, color: AppColors.border),
                ),
              ),
        body: SafeArea(
          top: false,
          child: KeyedSubtree(
            key: ValueKey('$atual#$versao'),
            child: _screen(atual),
          ),
        ),
        bottomNavigationBar: telaAuth
            ? null
            : _BarraInferior(
                child: NavigationBar(
                  selectedIndex: tabIndex < 0 ? 0 : tabIndex,
                  onDestinationSelected: (i) => go(tabs[i]),
                  destinations: const [
                    NavigationDestination(
                      icon: Icon(Icons.home_outlined),
                      selectedIcon: Icon(Icons.home),
                      label: 'Início',
                    ),
                    NavigationDestination(
                      icon: Icon(Icons.search),
                      label: 'Buscar',
                    ),
                    NavigationDestination(
                      icon: Icon(Icons.sports_soccer_outlined),
                      selectedIcon: Icon(Icons.sports_soccer),
                      label: 'Meus Jogos',
                    ),
                    NavigationDestination(
                      icon: Icon(Icons.chat_bubble_outline),
                      selectedIcon: Icon(Icons.chat_bubble),
                      label: 'Conversas',
                    ),
                    NavigationDestination(
                      icon: Icon(Icons.person_outline),
                      selectedIcon: Icon(Icons.person),
                      label: 'Perfil',
                    ),
                  ],
                ),
              ),
      ),
    );
  }

  String _backFor(String route) => switch (route) {
    'details' => 'search',
    'my-ad' => _origemMeuAnuncio,
    'chat' => 'conversations',
    'confirmed' => 'games',
    'review' => 'games',
    'notifications' => 'home',
    'notification-settings' => 'notifications',
    'map' => 'search',
    _ => 'home',
  };

  Widget _home() => HomeScreen(
    onNavigate: go,
    onSelectAnuncio: openAnuncio,
    onOpenPartida: (p) => openPartida(p.id),
  );

  Widget _screen(String atual) => switch (atual) {
    'home' => _home(),
    'search' => DiscoverScreen(
      filtros: filtrosBusca,
      onFiltros: (f) => filtrosBusca = f,
      onSelectAnuncio: openAnuncio,
      onMap: () => go('map'),
    ),
    'details' when anuncioSelecionado != null => GameDetailScreen(
      anuncio: anuncioSelecionado!,
      onInterest: () => _demonstrarInteresse(anuncioSelecionado!),
    ),
    'create' => CreateGameScreen(
      editando: anuncioEditando,
      onSalvar: _salvarAnuncio,
    ),
    'conversations' => ConversationsScreen(onOpen: (s) => openChat(s.id)),
    'chat' when idSolicitacao != null => ChatScreen(
      idSolicitacao: idSolicitacao!,
      onConfirmar: _confirmarPartida,
      onVerPartida: openPartida,
    ),
    'confirmed' when idPartida != null => ConfirmationScreen(
      idPartida: idPartida!,
      onChat: openChat,
      onCancel: _cancelarPartida,
      onAvaliar: _abrirAvaliacao,
    ),
    'games' => GamesScreen(
      tab: gameTab,
      onTab: (v) => setState(() => gameTab = v),
      onAnuncios: () => go('ads'),
      onAnunciar: () => go('create'),
      onBuscar: () => go('search'),
      onAbrirAnuncio: (a) => openMeuAnuncio(a.id),
      onChat: (s) => openChat(s.id),
      onPartida: (p) => openPartida(p.id),
      onAvaliar: _abrirAvaliacao,
    ),
    'ads' => AdsScreen(
      onCreate: () => go('create'),
      onEdit: (ad) => setState(() {
        anuncioEditando = ad;
        page = 'create';
      }),
      onAbrir: (ad) => openMeuAnuncio(ad.id),
    ),
    'my-ad' when idMeuAnuncio != null => MeuAnuncioScreen(
      idAnuncio: idMeuAnuncio!,
      onAceitar: _confirmarPartida,
      onVerPartida: openPartida,
      onConversa: openChat,
    ),
    'profile' => ProfileScreen(
      onEdit: _editProfile,
      onEditFoto: _alterarFoto,
      onEditDescricao: _editarDescricao,
      onGames: () => go('games'),
      onLogout: _sair,
    ),
    'notifications' => NotificationsScreen(
      onOpen: _abrirNotificacao,
      onPreferencias: () => go('notification-settings'),
    ),
    'notification-settings' => const PreferenciasNotificacoesScreen(),
    'map' => MapScreen(onSelect: openAnuncio),
    'review' when partidaAvaliada != null => ReviewScreen(
      partida: partidaAvaliada!,
      onSubmit: _avaliar,
    ),
    'login' || 'register' || 'forgot' => AuthScreen(
      page: atual,
      onPage: go,
      onDone: (mensagem) {
        notify(mensagem);
        go(atual == 'forgot' ? 'login' : 'home');
      },
    ),
    'reset' => RedefinirSenhaScreen(
      key: ValueKey(app.tokenRedefinicao),
      onPedirNovoLink: () {
        app.fecharRedefinicao();
        go('forgot');
      },
      onConcluir: _fecharRedefinicao,
    ),
    _ => _home(),
  };

  /// Sai da tela de nova senha (concluída ou não).
  void _fecharRedefinicao() {
    app.fecharRedefinicao();
    go(app.autenticado ? 'home' : 'login');
  }

  Future<bool> _perguntar(String title, String body, String positive) async =>
      await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(title),
          content: Text(body),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Agora não'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(positive),
            ),
          ],
        ),
      ) ==
      true;

  /// Executa uma ação de dados mostrando o erro da API, se houver.
  Future<T?> _executar<T>(Future<T> Function() acao) async {
    try {
      return await acao();
    } catch (e) {
      if (mounted) notify('$e');
      return null;
    }
  }

  Future<void> _demonstrarInteresse(AnuncioPartida anuncio) async {
    final ok = await _perguntar(
      'Bora marcar esse jogo?',
      'Vamos enviar sua solicitação ao capitão do time. O chat entre vocês é liberado quando ele aceitar o desafio.',
      'Sim, tenho interesse',
    );
    if (!ok || !mounted) return;
    final s = await _executar(
      () => app.repositorios.solicitacoes.solicitar(anuncio.id),
    );
    if (s == null || !mounted) return;
    openChat(s.id);
    notify('Solicitação enviada! Avisaremos quando o time aceitar.');
  }

  Future<void> _confirmarPartida(SolicitacaoConfronto s) async {
    final meuTime = app.time!;
    final adversario = s.adversario(meuTime.id);
    final ok = await _perguntar(
      'Aceitar o desafio?',
      'A partida de ${meuTime.nome} contra ${adversario.nome}, ${Formatos.dataCurta(s.anuncio.dataHoraInicio)} às ${Formatos.hora(s.anuncio.dataHoraInicio)}, fica confirmada. O chat é liberado e as demais solicitações são encerradas.',
      'Aceitar desafio',
    );
    if (!ok || !mounted) return;
    final atualizada = await _executar(
      () => app.repositorios.solicitacoes.confirmar(s.id),
    );
    if (atualizada == null || !mounted) return;
    if (atualizada.idPartida != null) {
      openPartida(atualizada.idPartida!);
      notify('Desafio aceito! Partida confirmada e chat liberado.');
    } else {
      notify('Confirmação registrada. Aguardando o outro time confirmar.');
      _recarregar();
    }
  }

  Future<void> _cancelarPartida(Partida p) async {
    // Só o dono do anúncio decide se ele volta a receber desafios, e só faz
    // sentido antes do jogo (a API confere as duas coisas de novo).
    final decideReabertura =
        p.timeAnunciante.id == app.time?.id &&
        p.idAnuncio != null &&
        p.dataHoraInicio.isAfter(DateTime.now());
    var reabrir = true;
    final ok =
        await showDialog<bool>(
          context: context,
          builder: (ctx) => StatefulBuilder(
            builder: (ctx, setDialogo) => AlertDialog(
              title: const Text('Cancelar a partida?'),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'O outro time será avisado. Tenha certeza antes de cancelar.',
                  ),
                  if (decideReabertura) ...[
                    const SizedBox(height: 8),
                    CheckboxListTile(
                      value: reabrir,
                      onChanged: (v) => setDialogo(() => reabrir = v ?? true),
                      contentPadding: EdgeInsets.zero,
                      controlAffinity: ListTileControlAffinity.leading,
                      title: const Text(
                        'Reabrir o anúncio para outros times',
                        style: TextStyle(fontSize: 13),
                      ),
                      subtitle: const Text(
                        'O jogo volta a aparecer na busca e recebe novos desafios.',
                        style: TextStyle(fontSize: 11),
                      ),
                    ),
                  ],
                ],
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(ctx, false),
                  child: const Text('Agora não'),
                ),
                FilledButton(
                  onPressed: () => Navigator.pop(ctx, true),
                  child: const Text('Cancelar partida'),
                ),
              ],
            ),
          ),
        ) ==
        true;
    if (!ok || !mounted) return;
    final cancelada = await _executar(
      () => app.repositorios.partidas.cancelar(p.id, reabrirAnuncio: reabrir),
    );
    if (cancelada == null || !mounted) return;
    go('games');
    notify(
      cancelada.anuncioReaberto && decideReabertura
          ? 'Partida cancelada. O time adversário será avisado e o anúncio voltou a receber desafios.'
          : 'Partida cancelada. O time adversário será avisado.',
    );
  }

  Future<void> _salvarAnuncio(RascunhoAnuncio dados) async {
    final editando = anuncioEditando;
    final salvo = await _executar(
      () => editando == null
          ? app.repositorios.anuncios.criar(dados)
          : app.repositorios.anuncios.atualizar(editando.id, dados),
    );
    if (salvo == null || !mounted) return;
    setState(() {
      anuncioEditando = null;
      page = 'ads';
    });
    notify('Anúncio salvo! Os times da sua região já podem encontrá-lo.');
  }

  void _abrirAvaliacao(Partida p) => setState(() {
    partidaAvaliada = p;
    page = 'review';
  });

  Future<void> _avaliar(NovaAvaliacao avaliacao) async {
    final ok = await _executar(() async {
      await app.repositorios.partidas.avaliar(avaliacao);
      return true;
    });
    if (ok != true || !mounted) return;
    // Volta ao histórico (já com a partida avaliada) e confirma o envio.
    setState(() => gameTab = GamesScreen.historico);
    go('games');
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Avaliação enviada!'),
        content: const Text(
          'Valeu pelo feedback! Sua avaliação ajuda todo mundo a encontrar bons adversários.',
        ),
        actions: [
          FilledButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Fechar'),
          ),
        ],
      ),
    );
  }

  void _abrirNotificacao(Notificacao n) {
    // Aviso geral sem conteúdo ligado: só é marcado como lido, e a pessoa
    // continua na central.
    if (n.tipo == TipoNotificacao.aviso &&
        n.idSolicitacao == null &&
        n.idPartida == null &&
        n.idAnuncio == null) {
      return;
    }
    // Cada tela busca o conteúdo na API, que confere se a conta participa
    // dele (404 caso contrário): a notificação só indica o destino.
    switch (n.tipo) {
      // Desafio recebido, enviado ou mensagem: abre a solicitação (conversa).
      case TipoNotificacao.solicitacaoRecebida ||
              TipoNotificacao.solicitacaoEnviada ||
              TipoNotificacao.mensagemRecebida
          when n.idSolicitacao != null:
        openChat(n.idSolicitacao!);
      // Desafio aceito e jogo cancelado: abre o jogo.
      case TipoNotificacao.partidaConfirmada ||
              TipoNotificacao.partidaCancelada ||
              TipoNotificacao.lembretePartida
          when n.idPartida != null:
        openPartida(n.idPartida!);
      // Partida concluída: abre o jogo, com o botão "Avaliar equipe".
      case TipoNotificacao.avaliacaoPendente when n.idPartida != null:
        openPartida(n.idPartida!);
      case TipoNotificacao.avaliacaoPendente:
        setState(() => gameTab = GamesScreen.historico);
        go('games');
      // Solicitação recusada ou encerrada: Meus Desafios mostra o motivo.
      case TipoNotificacao.solicitacaoRecusada ||
          TipoNotificacao.solicitacaoEncerrada:
        setState(() => gameTab = GamesScreen.meusDesafios);
        go('games');
      case TipoNotificacao.anuncioExpirando:
        go('ads');
      case TipoNotificacao.solicitacaoRecebida ||
          TipoNotificacao.mensagemRecebida:
        go('conversations');
      default:
        go('games');
    }
  }

  Future<void> _editProfile() async {
    _nomeTime.text = app.time!.nome;
    final value = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Seu time, do seu jeito.'),
        content: TextField(
          controller: _nomeTime,
          decoration: const InputDecoration(labelText: 'Nome do time'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, _nomeTime.text),
            child: const Text('Salvar perfil'),
          ),
        ],
      ),
    );
    if (value == null || value.trim().isEmpty || !mounted) return;
    final ok = await _executar(() async {
      await app.atualizarTime(AtualizacaoTime(nome: value.trim()));
      return true;
    });
    if (ok == true && mounted) notify('Perfil atualizado com sucesso!');
  }

  /// Galeria → prévia → confirmar envia; cancelar mantém a foto atual.
  Future<void> _alterarFoto() async {
    final ImagemSelecionada? imagem;
    try {
      imagem = await SelecaoDeImagem.selecionar();
    } catch (e) {
      if (mounted) notify('$e');
      return;
    }
    if (imagem == null || !mounted) return; // fechou a galeria sem escolher
    final salvou = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => DialogoFotoTime(
        imagem: imagem!,
        enviar: () => app.enviarEscudo(imagem!),
      ),
    );
    if (salvou == true && mounted) notify('Foto do time atualizada!');
  }

  Future<void> _editarDescricao() async {
    final atual = app.time!.descricao ?? '';
    _descricaoTime.text = atual;
    final value = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Sobre o time'),
        content: TextField(
          controller: _descricaoTime,
          minLines: 3,
          maxLines: 6,
          maxLength: _limiteDescricao,
          textCapitalization: TextCapitalization.sentences,
          decoration: const InputDecoration(
            hintText: 'Conte a história do seu time para os adversários.',
            helperText: 'Deixe em branco para remover a descrição.',
            helperMaxLines: 2,
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, _descricaoTime.text.trim()),
            child: const Text('Salvar'),
          ),
        ],
      ),
    );
    if (value == null || value == atual.trim() || !mounted) return;
    final ok = await _executar(() async {
      await app.atualizarTime(AtualizacaoTime(descricao: value));
      return true;
    });
    if (ok == true && mounted) notify('Descrição atualizada!');
  }

  Future<void> _sair() async {
    await _executar(app.sair);
    if (mounted) go('login');
  }
}

/// Em telas estreitas (até ~380 dp) cada aba tem uns 72 dp: o rótulo fica um
/// pouco menor para "Meus Jogos" e "Conversas" caberem numa linha só.
class _BarraInferior extends StatelessWidget {
  const _BarraInferior({required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (MediaQuery.sizeOf(context).width >= 380) return child;
    final tema = NavigationBarTheme.of(context);
    return NavigationBarTheme(
      data: tema.copyWith(
        labelTextStyle: WidgetStateProperty.resolveWith(
          (estados) =>
              tema.labelTextStyle?.resolve(estados)?.copyWith(fontSize: 9.6),
        ),
      ),
      child: child,
    );
  }
}
