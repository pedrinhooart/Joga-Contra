import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:joga_contra/core/formatters.dart';
import 'package:joga_contra/main.dart';
import 'package:joga_contra/models/anuncio_partida.dart';
import 'package:joga_contra/repositories/contratos.dart';
import 'package:joga_contra/repositories/demo/demo_repositories.dart';
import 'package:joga_contra/services/municipios.dart';
import 'package:joga_contra/state/app_state.dart';
import 'package:joga_contra/widgets/common.dart';

/// Busca de jogos (Bloco 1): "Jogos perto de você" pela cidade do time,
/// data e horário por calendário/relógio, filtros que persistem ao fechar e
/// reabrir a folha e ao trocar de aba, e o que vai de fato para a API.

/// Repositório de anúncios que registra cada consulta (o que iria para a API).
class _Espiao implements AnuncioRepository {
  _Espiao(this._real);
  final AnuncioRepository _real;
  final consultas = <Map<String, Object?>>[];

  Map<String, Object?> get ultima => consultas.last;

  @override
  Future<List<AnuncioPartida>> buscar(FiltroAnuncios filtro) {
    consultas.add(
      Map.fromEntries(filtro.toQuery().entries.where((e) => e.value != null)),
    );
    return _real.buscar(filtro);
  }

  @override
  Future<AnuncioPartida> obter(String id) => _real.obter(id);
  @override
  Future<List<AnuncioPartida>> listarDoMeuTime() => _real.listarDoMeuTime();
  @override
  Future<AnuncioPartida> criar(RascunhoAnuncio d) => _real.criar(d);
  @override
  Future<AnuncioPartida> atualizar(String id, RascunhoAnuncio d) =>
      _real.atualizar(id, d);
  @override
  Future<AnuncioPartida> alterarStatus(String id, StatusAnuncio s) =>
      _real.alterarStatus(id, s);
  @override
  Future<void> excluir(String id) => _real.excluir(id);
}

Future<_Espiao> _abrirApp(WidgetTester tester) async {
  await tester.runAsync(Municipios.carregar);
  tester.view.physicalSize = const Size(600, 1600);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  final demo = criarRepositoriosDemo();
  final espiao = _Espiao(demo.anuncios);
  final repos = Repositorios(
    auth: demo.auth,
    referencias: demo.referencias,
    times: demo.times,
    anuncios: espiao,
    solicitacoes: demo.solicitacoes,
    partidas: demo.partidas,
    notificacoes: demo.notificacoes,
    locais: demo.locais,
  );
  await tester.pumpWidget(JogaContraApp(state: AppState(repos)));
  await tester.pumpAndSettle();
  return espiao;
}

Future<void> _aba(WidgetTester tester, String nome) async {
  await tester.tap(find.text(nome).last);
  await tester.pumpAndSettle();
}

Future<void> _abrirFiltros(WidgetTester tester) async {
  await tester.tap(find.text('Filtros'));
  await tester.pumpAndSettle();
}

/// Fecha a folha sem tocar em "Aplicar" (toque fora dela).
Future<void> _fecharFolhaPorFora(WidgetTester tester) async {
  await tester.tapAt(const Offset(300, 20));
  await tester.pumpAndSettle();
}

String _texto(WidgetTester tester, String rotulo) => tester
    .widget<TextField>(find.widgetWithText(TextField, rotulo))
    .controller!
    .text;

void main() {
  final hoje = DateUtils.dateOnly(DateTime.now());
  final hojeTexto = Formatos.dataNumerica(hoje);
  final hojeApi =
      '${hoje.year}-${hoje.month.toString().padLeft(2, '0')}-${hoje.day.toString().padLeft(2, '0')}';

  testWidgets('jogos perto de você: pede os jogos da cidade do time', (
    tester,
  ) async {
    final espiao = await _abrirApp(tester);
    // A Home pede "perto do meu time" (a API usa a cidade e a UF do time no
    // banco), sem cidade fixa e sem filtros de outra tela.
    expect(espiao.consultas.single, {'pertoDoMeuTime': 'true'});
    expect(find.text('Jogos perto de você'), findsOneWidget);
    expect(find.text('São Paulo, SP'), findsWidgets);
  });

  testWidgets(
    'data e horário por calendário e relógio, sem teclado; filtros vão juntos para a API',
    (tester) async {
      final espiao = await _abrirApp(tester);
      await _aba(tester, 'Buscar');
      await tester.tap(find.widgetWithText(ChipFiltro, 'Futsal'));
      await tester.pumpAndSettle();
      await _abrirFiltros(tester);

      // Data: tocar abre o calendário; o teclado não abre.
      await tester.tap(find.widgetWithText(TextField, 'Data disponível'));
      await tester.pumpAndSettle();
      expect(tester.testTextInput.isVisible, isFalse);
      expect(find.byType(DatePickerDialog), findsOneWidget);
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
      expect(_texto(tester, 'Data disponível'), hojeTexto);

      // Horário: relógio de 24 h; o teclado não abre.
      await tester.tap(find.widgetWithText(TextField, 'Horário a partir de'));
      await tester.pumpAndSettle();
      expect(tester.testTextInput.isVisible, isFalse);
      expect(find.byType(TimePickerDialog), findsOneWidget);
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
      expect(_texto(tester, 'Horário a partir de'), '16:00');

      // Estado, cidade (da lista do estado) e nível.
      await tester.tap(find.byType(DropdownButtonFormField<String>));
      await tester.pumpAndSettle();
      await tester.tap(find.text('PR').last);
      await tester.pumpAndSettle();
      await tester.enterText(find.widgetWithText(TextField, 'Cidade'), 'tole');
      await tester.pumpAndSettle();
      await tester.tap(find.text('Toledo').last);
      await tester.pumpAndSettle();
      await tester.tap(find.byType(DropdownButtonFormField<int?>));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Intermediário').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Aplicar filtros'));
      await tester.pumpAndSettle();

      expect(espiao.ultima, {
        'idModalidade': 2,
        'idNivelTecnico': 2,
        'data': hojeApi,
        'siglaEstado': 'PR',
        'cidade': 'Toledo',
        'horario': '16:00',
      });
      // As etiquetas mostram exatamente o que foi aplicado.
      for (final t in [hojeTexto, 'Toledo, PR', 'A partir de 16:00']) {
        expect(find.text(t), findsOneWidget, reason: t);
      }
    },
  );

  testWidgets(
    'fechar e reabrir, trocar de aba e voltar: os filtros continuam; limpar zera',
    (tester) async {
      final espiao = await _abrirApp(tester);
      await _aba(tester, 'Buscar');
      await tester.tap(find.widgetWithText(ChipFiltro, 'Futsal'));
      await tester.pumpAndSettle();
      await _abrirFiltros(tester);
      await tester.tap(find.widgetWithText(TextField, 'Data disponível'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
      await tester.tap(find.byType(DropdownButtonFormField<String>));
      await tester.pumpAndSettle();
      await tester.tap(find.text('PR').last);
      await tester.pumpAndSettle();
      await tester.enterText(
        find.widgetWithText(TextField, 'Cidade'),
        'cascavel',
      );
      await tester.tap(find.text('Aplicar filtros'));
      await tester.pumpAndSettle();
      final aplicada = Map.of(espiao.ultima);
      expect(aplicada['cidade'], 'Cascavel'); // nome oficial da lista

      // Reabrir: tudo preenchido. Fechar por fora sem mudar nada não busca de novo.
      await _abrirFiltros(tester);
      expect(_texto(tester, 'Data disponível'), hojeTexto);
      expect(_texto(tester, 'Cidade'), 'Cascavel');
      expect(find.text('PR'), findsWidgets);
      final total = espiao.consultas.length;
      await _fecharFolhaPorFora(tester);
      expect(espiao.consultas.length, total);

      // Outra aba e de volta: os mesmos filtros, aplicados de novo à busca.
      await _aba(tester, 'Início');
      await _aba(tester, 'Buscar');
      expect(espiao.ultima, aplicada);
      expect(find.text('Cascavel, PR'), findsOneWidget);
      await _abrirFiltros(tester);
      expect(_texto(tester, 'Cidade'), 'Cascavel');
      expect(_texto(tester, 'Data disponível'), hojeTexto);

      // Alterar depois de uma busca: limpar só a data e fechar por fora aplica
      // a mudança (o que a tela mostra é o que a busca usa).
      await tester.tap(find.byTooltip('Limpar data'));
      await tester.pumpAndSettle();
      await _fecharFolhaPorFora(tester);
      expect(espiao.ultima, {...aplicada}..remove('data'));
      expect(find.text(hojeTexto), findsNothing);

      // Limpar filtros: a folha volta vazia; o tipo de jogo fica (está fora dela).
      await _abrirFiltros(tester);
      await tester.tap(find.text('Limpar filtros').last);
      await tester.pumpAndSettle();
      expect(espiao.ultima, {'idModalidade': 2});
      await _abrirFiltros(tester);
      expect(_texto(tester, 'Cidade'), '');
      expect(_texto(tester, 'Data disponível'), '');
    },
  );

  testWidgets('cidade fora da lista do estado: avisa em vez de aplicar', (
    tester,
  ) async {
    final espiao = await _abrirApp(tester);
    await _aba(tester, 'Buscar');
    await _abrirFiltros(tester);
    await tester.tap(find.byType(DropdownButtonFormField<String>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('PR').last);
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextField, 'Cidade'), 'Casca');
    final total = espiao.consultas.length;
    await tester.tap(find.text('Aplicar filtros'));
    await tester.pumpAndSettle();
    expect(find.text('Escolha uma cidade de PR na lista'), findsOneWidget);
    expect(
      find.text('Filtrar jogos'),
      findsOneWidget,
    ); // a folha continua aberta
    expect(espiao.consultas.length, total);
  });

  testWidgets('sair da conta: a próxima sessão começa sem os filtros', (
    tester,
  ) async {
    final espiao = await _abrirApp(tester);
    await _aba(tester, 'Buscar');
    await tester.tap(find.widgetWithText(ChipFiltro, 'Futsal'));
    await tester.pumpAndSettle();
    expect(espiao.ultima['idModalidade'], 2);

    await _aba(tester, 'Perfil');
    await tester.ensureVisible(find.text('Sair da conta'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Sair da conta'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextField, 'E-mail'),
      'outra@exemplo.com',
    );
    await tester.enterText(find.widgetWithText(TextField, 'Senha'), 'senha123');
    await tester.tap(find.text('Entrar').last);
    await tester.pumpAndSettle();
    await _aba(tester, 'Buscar');
    expect(espiao.ultima, isEmpty);
  });
}
