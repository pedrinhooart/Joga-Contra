import '../../models/anuncio_partida.dart';
import '../../models/local_esportivo.dart';
import '../../models/notificacao.dart';
import '../../models/partida.dart';
import '../../models/referencia.dart';
import '../../models/solicitacao_confronto.dart';
import '../../models/time.dart';
import '../../models/usuario.dart';
import '../../services/api_client.dart';
import '../../services/armazenamento_sessao.dart';
import '../contratos.dart';

/// Implementações que consomem a API REST (ver backend/README.md).

typedef _Json = Map<String, dynamic>;

List<T> _lista<T>(Object? data, T Function(_Json) parse) =>
    ((data as List?) ?? const []).map((e) => parse(e as _Json)).toList();

Repositorios criarRepositoriosApi(
  ApiClient api, {
  ArmazenamentoSessao armazenamento = const ArmazenamentoSeguro(),
}) => Repositorios(
  auth: ApiAuthRepository(api, armazenamento),
  referencias: ApiReferenciaRepository(api),
  times: ApiTimeRepository(api),
  anuncios: ApiAnuncioRepository(api),
  solicitacoes: ApiSolicitacaoRepository(api),
  partidas: ApiPartidaRepository(api),
  notificacoes: ApiNotificacaoRepository(api),
  dispositivos: ApiDispositivoRepository(api),
  locais: ApiLocalRepository(api),
);

class ApiAuthRepository implements AuthRepository {
  ApiAuthRepository(this._api, this._armazenamento);
  final ApiClient _api;
  final ArmazenamentoSessao _armazenamento;

  Future<Sessao> _sessao(Object? data) async {
    final json = data as _Json;
    final token = json['token'] as String?;
    if (token != null) {
      _api.setToken(token);
      await _armazenamento.salvarToken(token);
    }
    return Sessao(
      usuario: Usuario.fromJson(json['usuario'] as _Json),
      time: Time.fromJson(json['time'] as _Json),
      token: token,
    );
  }

  @override
  Future<Sessao?> sessaoAtual() async {
    final token = await _armazenamento.lerToken();
    if (token == null) return null;
    _api.setToken(token);
    try {
      return await _sessao(await _api.get('/auth/eu'));
    } on ApiException catch (e) {
      if (!e.isUnauthorized) rethrow;
      await _armazenamento.apagarToken();
      return null;
    }
  }

  @override
  Future<Sessao> entrar({required String email, required String senha}) async =>
      _sessao(await _api.post('/auth/login', {'email': email, 'senha': senha}));

  @override
  Future<Sessao> cadastrar(CadastroCapitao dados) async =>
      _sessao(await _api.post('/auth/cadastro', dados.toJson()));

  @override
  Future<void> solicitarRecuperacaoSenha(String email) =>
      _api.post('/auth/forgot-password', {'email': email});

  @override
  Future<void> redefinirSenha({
    required String token,
    required String novaSenha,
    required String confirmacaoSenha,
  }) => _api.post('/auth/reset-password', {
    'token': token,
    'novaSenha': novaSenha,
    'confirmacaoSenha': confirmacaoSenha,
  });

  @override
  Future<void> sair() async {
    _api.setToken(null);
    await _armazenamento.apagarToken();
  }
}

class ApiReferenciaRepository implements ReferenciaRepository {
  ApiReferenciaRepository(this._api);
  final ApiClient _api;
  @override
  Future<Referencias> carregar() async =>
      Referencias.fromJson(await _api.get('/referencias') as _Json);
}

class ApiTimeRepository implements TimeRepository {
  ApiTimeRepository(this._api);
  final ApiClient _api;
  @override
  Future<Time> buscar(String idTime) async =>
      Time.fromJson(await _api.get('/times/$idTime') as _Json);
  @override
  Future<Time> atualizar(String idTime, AtualizacaoTime dados) async =>
      Time.fromJson(
        await _api.patch('/times/$idTime', dados.toJson()) as _Json,
      );
  @override
  Future<Time> enviarEscudo(String idTime, ImagemSelecionada imagem) async =>
      Time.fromJson(
        await _api.putBytes('/times/$idTime/escudo', imagem.bytes, imagem.tipo)
            as _Json,
      );
}

class ApiAnuncioRepository implements AnuncioRepository {
  ApiAnuncioRepository(this._api);
  final ApiClient _api;

  @override
  Future<List<AnuncioPartida>> buscar(FiltroAnuncios filtro) async => _lista(
    await _api.get('/anuncios', query: filtro.toQuery()),
    AnuncioPartida.fromJson,
  );
  @override
  Future<AnuncioPartida> obter(String idAnuncio) async =>
      AnuncioPartida.fromJson(await _api.get('/anuncios/$idAnuncio') as _Json);
  @override
  Future<List<AnuncioPartida>> listarDoMeuTime() async =>
      _lista(await _api.get('/anuncios/meus'), AnuncioPartida.fromJson);
  @override
  Future<AnuncioPartida> criar(RascunhoAnuncio dados) async =>
      AnuncioPartida.fromJson(
        await _api.post('/anuncios', dados.toJson()) as _Json,
      );
  @override
  Future<AnuncioPartida> atualizar(
    String idAnuncio,
    RascunhoAnuncio dados,
  ) async => AnuncioPartida.fromJson(
    await _api.put('/anuncios/$idAnuncio', dados.toJson()) as _Json,
  );
  @override
  Future<AnuncioPartida> alterarStatus(
    String idAnuncio,
    StatusAnuncio status,
  ) async => AnuncioPartida.fromJson(
    await _api.patch('/anuncios/$idAnuncio/status', {'status': status.codigo})
        as _Json,
  );
  @override
  Future<void> excluir(String idAnuncio) => _api.delete('/anuncios/$idAnuncio');
}

class ApiSolicitacaoRepository implements SolicitacaoRepository {
  ApiSolicitacaoRepository(this._api);
  final ApiClient _api;
  @override
  Future<Sincronizacao> sincronizar() async => Sincronizacao.fromJson(
    await _api.get('/solicitacoes/sincronizar') as _Json,
  );

  SolicitacaoConfronto _s(Object? d) =>
      SolicitacaoConfronto.fromJson(d as _Json);

  @override
  Future<List<SolicitacaoConfronto>> listarDoMeuTime({
    PapelSolicitacao? papel,
  }) async => _lista(
    await _api.get('/solicitacoes/minhas', query: {'papel': papel?.name}),
    SolicitacaoConfronto.fromJson,
  );
  @override
  Future<List<SolicitacaoConfronto>> listarDoAnuncio(String idAnuncio) async =>
      _lista(
        await _api.get('/anuncios/$idAnuncio/solicitacoes'),
        SolicitacaoConfronto.fromJson,
      );
  @override
  Future<SolicitacaoConfronto> obter(String id) async =>
      _s(await _api.get('/solicitacoes/$id'));
  @override
  Future<SolicitacaoConfronto> solicitar(
    String idAnuncio, {
    String? mensagem,
  }) async => _s(
    await _api.post('/solicitacoes', {
      'idAnuncio': idAnuncio,
      'mensagemInicial': mensagem,
    }),
  );
  @override
  Future<SolicitacaoConfronto> confirmar(String id) async =>
      _s(await _api.patch('/solicitacoes/$id/confirmar'));
  @override
  Future<SolicitacaoConfronto> recusar(String id) async =>
      _s(await _api.patch('/solicitacoes/$id/recusar'));
  @override
  Future<SolicitacaoConfronto> cancelar(String id) async =>
      _s(await _api.patch('/solicitacoes/$id/cancelar'));
  @override
  Future<List<Mensagem>> mensagens(String id) async =>
      _lista(await _api.get('/solicitacoes/$id/mensagens'), Mensagem.fromJson);
  @override
  Future<Mensagem> enviarMensagem(
    String id,
    String texto, {
    String? idMensagem,
  }) async => Mensagem.fromJson(
    await _api.post('/solicitacoes/$id/mensagens', {
          'texto': texto,
          'idMensagem': ?idMensagem,
        })
        as _Json,
  );

  @override
  Future<void> marcarPresenca(String id, {required bool aberta}) =>
      _api.patch('/solicitacoes/$id/presenca', {'aberta': aberta});
}

class ApiPartidaRepository implements PartidaRepository {
  ApiPartidaRepository(this._api);
  final ApiClient _api;

  @override
  Future<List<Partida>> listarDoMeuTime() async =>
      _lista(await _api.get('/partidas/minhas'), Partida.fromJson);
  @override
  Future<Partida?> proximaDoMeuTime() async {
    final data = await _api.get('/partidas/proxima');
    return data == null ? null : Partida.fromJson(data as _Json);
  }

  @override
  Future<Partida> obter(String id) async =>
      Partida.fromJson(await _api.get('/partidas/$id') as _Json);
  @override
  Future<List<Partida>> historico() async => _lista(
    await _api.get('/partidas/historico?limite=100'),
    Partida.fromJson,
  );
  @override
  Future<CancelamentoPartida> cancelar(
    String id, {
    String? motivo,
    bool reabrirAnuncio = true,
  }) async {
    final r = await _api.patchComMeta('/partidas/$id/cancelar', {
      'motivo': motivo,
      'reabrirAnuncio': reabrirAnuncio,
    });
    return CancelamentoPartida(
      partida: Partida.fromJson(r.data as _Json),
      anuncioReaberto: r.meta['anuncioReaberto'] == true,
    );
  }

  @override
  Future<void> avaliar(NovaAvaliacao a) =>
      _api.post('/partidas/${a.idPartida}/avaliacoes', a.toJson());
  @override
  Future<List<AvaliacaoRecebida>> avaliacoesDoTime(String idTime) async =>
      _lista(
        await _api.get('/times/$idTime/avaliacoes'),
        AvaliacaoRecebida.fromJson,
      );
}

class ApiDispositivoRepository implements DispositivoRepository {
  ApiDispositivoRepository(this._api);
  final ApiClient _api;

  @override
  Future<void> registrar({
    required String token,
    required String plataforma,
    required bool permitido,
    String? tokenAnterior,
  }) => _api.put('/dispositivos', {
    'token': token,
    'plataforma': plataforma,
    'permitido': permitido,
    if (tokenAnterior != null && tokenAnterior != token)
      'tokenAnterior': tokenAnterior,
  });

  @override
  Future<void> desativar(String token) =>
      _api.patch('/dispositivos/desativar', {'token': token});
}

class ApiNotificacaoRepository implements NotificacaoRepository {
  ApiNotificacaoRepository(this._api);
  final ApiClient _api;
  @override
  Future<PaginaNotificacoes> listar({int pagina = 1, int limite = 20}) async {
    final r = await _api.getComMeta(
      '/notificacoes',
      query: {'pagina': pagina, 'limite': limite},
    );
    final itens = _lista(r.data, Notificacao.fromJson);
    int numero(String campo) => (r.meta[campo] as num?)?.toInt() ?? 0;
    return PaginaNotificacoes(
      itens: itens,
      temMais: r.meta['temMais'] as bool? ?? false,
      total: numero('total'),
      naoLidas: numero('naoLidas'),
    );
  }

  @override
  Future<({int naoLidas, int total})> resumo() async {
    final json = await _api.get('/notificacoes/nao-lidas') as _Json;
    return (
      naoLidas: (json['naoLidas'] as num).toInt(),
      total: (json['total'] as num).toInt(),
    );
  }

  @override
  Future<int> marcarTodasComoLidas() async =>
      ((await _api.patch('/notificacoes/lidas') as _Json)['marcadas'] as num)
          .toInt();

  @override
  Future<void> marcarComoLida(String id) =>
      _api.patch('/notificacoes/$id/lida');

  @override
  Future<PreferenciasNotificacoes> preferencias() async =>
      PreferenciasNotificacoes.fromJson(
        await _api.get('/notificacoes/preferencias') as _Json,
      );

  @override
  Future<PreferenciasNotificacoes> salvarPreferencias(
    PreferenciasNotificacoes p,
  ) async => PreferenciasNotificacoes.fromJson(
    await _api.put('/notificacoes/preferencias', p.toJson()) as _Json,
  );
}

/// A API consulta a fonte externa (com cache); o app filtra a lista localmente.
class ApiLocalRepository implements LocalRepository {
  ApiLocalRepository(this._api);
  final ApiClient _api;
  @override
  Future<List<ResultadoLocal>> sugestoes(
    String texto, {
    required String sessao,
    Coordenadas? origem,
  }) async {
    final dados =
        await _api.get(
              '/locais/sugestoes',
              query: {'texto': texto, 'sessao': sessao, ...?origem?.toQuery()},
            )
            as _Json;
    return _lista(dados['resultados'], ResultadoLocal.fromJson);
  }

  @override
  Future<PesquisaLocais> pesquisar(String texto, {Coordenadas? origem}) async {
    final dados =
        await _api.get(
              '/locais/pesquisa',
              query: {'texto': texto, ...?origem?.toQuery()},
            )
            as _Json;
    return PesquisaLocais(
      _lista(dados['resultados'], ResultadoLocal.fromJson),
      regiao: dados['regiao'] as String?,
      atribuicao: dados['atribuicao'] as String?,
    );
  }

  @override
  Future<List<ResultadoLocal>> proximos(Coordenadas origem) async {
    final dados =
        await _api.get('/locais/proximos', query: origem.toQuery()) as _Json;
    return _lista(dados['resultados'], ResultadoLocal.fromJson);
  }

  @override
  Future<LocalSelecionado> detalhes(String placeId, {String? sessao}) async {
    final dados =
        await _api.get(
              '/locais/detalhes/${Uri.encodeComponent(placeId)}',
              query: {'sessao': ?sessao},
            )
            as _Json;
    return LocalSelecionado(
      LocalGoogle.fromJson(dados['local'] as _Json),
      dados['comprovante'] as String,
    );
  }
}
