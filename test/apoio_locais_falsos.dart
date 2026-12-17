import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:joga_contra/models/local_esportivo.dart';
import 'package:joga_contra/repositories/contratos.dart';
import 'package:joga_contra/repositories/demo/demo_repositories.dart';
import 'package:joga_contra/services/localizacao.dart';
import 'package:joga_contra/state/app_state.dart';

/// Google Places simulado para os testes de tela (dados de exemplo só para
/// o teste; nenhuma chamada sai do aparelho).
class LocaisFalsos implements LocalRepository {
  static const arena = LocalGoogle(
    placeId: 'ChIJteste_arena_0001',
    nome: 'Arena Teste Society',
    endereco: 'Rua A, 10 - Centro, São Paulo - SP, 01000-000',
    enderecoResumido: 'Rua A, 10 - Centro',
    bairro: 'Centro',
    cidade: 'São Paulo',
    siglaEstado: 'SP',
    cep: '01000-000',
    latitude: -23.5,
    longitude: -46.6,
  );
  static const quadra = LocalGoogle(
    placeId: 'ChIJteste_quadra_0002',
    nome: 'Quadra Teste Bairro',
    endereco: 'Rua B, 20 - Moema, São Paulo - SP, 04000-000',
    enderecoResumido: 'Rua B, 20 - Moema',
    cidade: 'São Paulo',
    siglaEstado: 'SP',
    latitude: -23.6,
    longitude: -46.66,
  );

  static ResultadoLocal resultado(LocalGoogle l, {int? metros}) =>
      ResultadoLocal(
        placeId: l.placeId,
        nome: l.nome,
        enderecoResumido: l.enderecoResumido,
        cidade: l.cidade,
        siglaEstado: l.siglaEstado,
        distanciaMetros: metros,
        esportivo: true,
      );

  final sugestoesPedidas = <(String, String, Coordenadas?)>[];
  final pesquisas = <(String, Coordenadas?)>[];
  final proximosPedidos = <Coordenadas>[];
  final detalhesPedidos = <(String, String?)>[];

  List<ResultadoLocal> resultados = [resultado(arena), resultado(quadra)];
  String? regiao;

  /// Lançado pelas consultas de lista enquanto não for nulo.
  Object? erro;
  Object? erroDetalhes;

  List<ResultadoLocal> _lista() {
    if (erro case final e?) throw e;
    return resultados;
  }

  @override
  Future<List<ResultadoLocal>> sugestoes(
    String texto, {
    required String sessao,
    Coordenadas? origem,
  }) async {
    sugestoesPedidas.add((texto, sessao, origem));
    return _lista();
  }

  @override
  Future<PesquisaLocais> pesquisar(String texto, {Coordenadas? origem}) async {
    pesquisas.add((texto, origem));
    return PesquisaLocais(_lista(), regiao: regiao, atribuicao: 'Google Maps');
  }

  @override
  Future<List<ResultadoLocal>> proximos(Coordenadas origem) async {
    proximosPedidos.add(origem);
    if (erro case final e?) throw e;
    return [resultado(arena, metros: 350), resultado(quadra, metros: 1200)];
  }

  @override
  Future<LocalSelecionado> detalhes(String placeId, {String? sessao}) async {
    detalhesPedidos.add((placeId, sessao));
    if (erroDetalhes case final e?) throw e;
    final local = [arena, quadra].firstWhere((l) => l.placeId == placeId);
    return LocalSelecionado(local, 'comprovante-$placeId');
  }
}

/// GPS simulado: devolve [posicao] ou lança a [falha] configurada.
class GpsFalso implements ServicoLocalizacao {
  GpsFalso({this.falha});
  FalhaLocalizacao? falha;
  Coordenadas posicao = const Coordenadas(-23.55, -46.63);
  int pedidos = 0, configuracoesLocalizacao = 0, configuracoesApp = 0;

  @override
  Future<Coordenadas> atual() async {
    pedidos++;
    if (falha case final f?) throw LocalizacaoException(f);
    return posicao;
  }

  @override
  Future<bool> abrirConfiguracoesLocalizacao() async {
    configuracoesLocalizacao++;
    return true;
  }

  @override
  Future<bool> abrirConfiguracoesApp() async {
    configuracoesApp++;
    return true;
  }
}

/// Estado do app em modo demonstração, com a pesquisa de locais simulada.
Future<AppState> estadoComLocais(LocalRepository locais) async {
  final demo = criarRepositoriosDemo();
  final state = AppState(
    Repositorios(
      auth: demo.auth,
      referencias: demo.referencias,
      times: demo.times,
      anuncios: demo.anuncios,
      solicitacoes: demo.solicitacoes,
      partidas: demo.partidas,
      notificacoes: demo.notificacoes,
      locais: locais,
    ),
  );
  await state.inicializar();
  return state;
}

Future<void> montar(WidgetTester tester, AppState state, Widget home) async {
  tester.view.physicalSize = const Size(700, 1400);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    AppScope(
      state: state,
      child: MaterialApp(
        locale: const Locale('pt', 'BR'),
        supportedLocales: const [Locale('pt', 'BR')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        home: home,
      ),
    ),
  );
  await tester.pumpAndSettle();
}
