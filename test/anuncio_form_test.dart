import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:joga_contra/core/formatters.dart';
import 'package:joga_contra/models/anuncio_partida.dart';
import 'package:joga_contra/models/referencia.dart';
import 'package:joga_contra/models/time.dart';
import 'package:joga_contra/screens/activity_screens.dart';
import 'package:joga_contra/services/municipios.dart';
import 'package:joga_contra/widgets/campo_local.dart';

import 'apoio_locais_falsos.dart';

late LocaisFalsos _locais;
RascunhoAnuncio? _enviado;

/// Campos que a API recusa (LOCAL_MANUAL): o app nunca os envia.
const _camposLocalManual = [
  'nomeLocal',
  'endereco',
  'latitude',
  'longitude',
  'cidade',
  'siglaEstado',
  'bairro',
  'cep',
  'googlePlaceId',
];

Future<void> _abrirFormulario(
  WidgetTester tester, {
  AnuncioPartida? editando,
}) async {
  await tester.runAsync(Municipios.carregar);
  _locais = LocaisFalsos();
  final state = await estadoComLocais(_locais);
  _enviado = null;
  await montar(
    tester,
    state,
    Scaffold(
      body: CreateGameScreen(
        editando: editando,
        onSalvar: (r) async => _enviado = r,
      ),
    ),
  );
}

Future<void> _escolherNoMenu(
  WidgetTester tester,
  String campo,
  String opcao,
) async {
  final menu = find.widgetWithText(DropdownButtonFormField<int>, campo);
  await tester.ensureVisible(menu);
  await tester.pumpAndSettle();
  await tester.tap(menu);
  await tester.pumpAndSettle();
  await tester.tap(find.text(opcao).last);
  await tester.pumpAndSettle();
}

Future<void> _tocar(WidgetTester tester, Finder alvo) async {
  await tester.ensureVisible(alvo);
  await tester.pumpAndSettle();
  await tester.tap(alvo);
  await tester.pumpAndSettle();
}

Future<void> _publicar(
  WidgetTester tester, {
  String rotulo = 'Publicar anúncio',
}) => _tocar(tester, find.text(rotulo));

/// Pesquisa "arena" no Google (simulado) e confirma o primeiro resultado.
Future<void> _escolherArena(WidgetTester tester, Finder abrir) async {
  await _tocar(tester, abrir);
  expect(find.text('Local da partida'), findsOneWidget); // título da pesquisa
  await tester.enterText(find.byKey(const Key('pesquisa-local')), 'arena');
  await tester.pump(const Duration(milliseconds: 400));
  await tester.pumpAndSettle();
  await tester.tap(find.text('Arena Teste Society'));
  await tester.pumpAndSettle();
  expect(find.text('Confirme o local'), findsOneWidget);
  await tester.tap(find.text('Usar este local'));
  await tester.pumpAndSettle();
}

Future<void> _preencherJogo(WidgetTester tester) async {
  await _escolherNoMenu(tester, 'Modalidade', 'Futsal');
  await _escolherNoMenu(tester, 'Nível do time', 'Avançado');
  await _tocar(tester, find.widgetWithText(TextFormField, 'Data'));
  final amanha = DateUtils.dateOnly(
    DateTime.now(),
  ).add(const Duration(days: 1));
  await tester.tap(find.byIcon(Icons.edit_outlined).last); // digitar a data
  await tester.pumpAndSettle();
  await tester.enterText(
    find.byType(TextField).last,
    Formatos.dataNumerica(amanha),
  );
  await tester.tap(find.text('OK'));
  await tester.pumpAndSettle();
  await _tocar(tester, find.widgetWithText(TextFormField, 'Horário'));
  await tester.tap(find.text('OK'));
  await tester.pumpAndSettle();
  await _escolherNoMenu(tester, 'Duração da partida', '1 h 30 min');
}

/// Anúncio publicado antes da pesquisa no Google: sem Place ID nem CEP.
final _anuncioAntigo = AnuncioPartida(
  id: 'anuncio-antigo-teste',
  time: const ResumoTime(id: 't1', nome: 'Time Teste'),
  modalidade: const ItemReferencia(id: 2, codigo: 'futsal', nome: 'Futsal'),
  nivelTecnico: const ItemReferencia(
    id: 3,
    codigo: 'avancado',
    nome: 'Avançado',
  ),
  dataHoraInicio: DateTime.now().add(const Duration(days: 4)),
  duracaoMinutos: 60,
  cidade: 'Campinas',
  siglaEstado: 'SP',
  nomeLocal: 'Campo do Bairro Antigo',
  endereco: 'Rua Antiga, 5',
);

void main() {
  testWidgets('formulário só com os campos do jogo e sem local manual', (
    tester,
  ) async {
    await _abrirFormulario(tester);
    for (final campo in [
      'Modalidade',
      'Nível do time',
      'Data',
      'Horário',
      'Duração da partida',
      'Local da partida',
      'Pesquisar estabelecimento esportivo',
    ]) {
      expect(find.text(campo), findsWidgets, reason: campo);
    }
    for (final removido in [
      'Categoria',
      'Quantidade de jogadores',
      'Mando de campo',
      'Bairro / região',
      // Cidade e estado vêm do estabelecimento do Google.
      'Estado',
      'Cidade',
      'Cadastrar local manualmente',
      'Não encontrou? Informe o endereço',
    ]) {
      expect(find.text(removido), findsNothing, reason: removido);
    }
    // Não há campo de texto para o local: só a pesquisa.
    expect(
      find.widgetWithText(TextFormField, 'Local da partida'),
      findsNothing,
    );
  });

  testWidgets('sem preencher, avisa data, horário, duração e local', (
    tester,
  ) async {
    await _abrirFormulario(tester);
    await _publicar(tester);
    expect(find.text('Escolha a data'), findsOneWidget);
    expect(find.text('Escolha o horário'), findsOneWidget);
    expect(find.text('Escolha a duração da partida'), findsOneWidget);
    expect(find.text(mensagemLocalObrigatorio), findsOneWidget);
    expect(_enviado, isNull);
  });

  testWidgets('data no calendário, a partir de hoje, em DD/MM/AAAA', (
    tester,
  ) async {
    await _abrirFormulario(tester);
    await tester.tap(find.widgetWithText(TextFormField, 'Data'));
    await tester.pumpAndSettle();
    final calendario = tester.widget<DatePickerDialog>(
      find.byType(DatePickerDialog),
    );
    final hoje = DateUtils.dateOnly(DateTime.now());
    expect(calendario.firstDate, hoje); // nada antes de hoje
    expect(find.text('Data da partida'), findsOneWidget);
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    expect(find.text(Formatos.dataNumerica(hoje)), findsOneWidget);
    expect(
      RegExp(r'^\d{2}/\d{2}/\d{4}$').hasMatch(Formatos.dataNumerica(hoje)),
      isTrue,
    );
  });

  testWidgets('horário no relógio de 24 horas, em HH:mm', (tester) async {
    await _abrirFormulario(tester);
    await tester.tap(find.widgetWithText(TextFormField, 'Horário'));
    await tester.pumpAndSettle();
    expect(find.byType(TimePickerDialog), findsOneWidget);
    expect(find.text('AM'), findsNothing); // sem AM/PM
    expect(find.text('PM'), findsNothing);
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    expect(find.text('16:00'), findsOneWidget);
  });

  testWidgets('duração: opções de 30 min a 3 h e personalizada', (
    tester,
  ) async {
    await _abrirFormulario(tester);
    final menu = find.widgetWithText(
      DropdownButtonFormField<int>,
      'Duração da partida',
    );
    await tester.ensureVisible(menu);
    await tester.pumpAndSettle();
    await tester.tap(menu);
    await tester.pumpAndSettle();
    for (final opcao in [
      '30 min',
      '1 h',
      '1 h 30 min',
      '2 h',
      '2 h 30 min',
      '3 h',
      'Outra duração…',
    ]) {
      expect(find.text(opcao), findsWidgets, reason: opcao);
    }
    await tester.tap(find.text('Outra duração…').last);
    await tester.pumpAndSettle();
    await _escolherNoMenu(tester, 'Horas', '2 h');
    await _escolherNoMenu(tester, 'Minutos', '15 min');
    await tester.tap(find.text('Usar 2 h 15 min'));
    await tester.pumpAndSettle();
    expect(find.text('2 h 15 min'), findsOneWidget);
  });

  testWidgets(
    'local: pesquisa no Google, seleção, publicação só com o comprovante',
    (tester) async {
      await _abrirFormulario(tester);
      await _escolherArena(tester, find.byKey(const Key('campo-local')));

      // A sugestão e os detalhes usaram a mesma sessão (cobrança única).
      expect(_locais.sugestoesPedidas, hasLength(1));
      final sessao = _locais.sugestoesPedidas.single.$2;
      expect(
        RegExp(r'^[0-9a-f-]{36}$').hasMatch(sessao),
        isTrue,
        reason: sessao,
      );
      expect(_locais.detalhesPedidos.single, (
        LocaisFalsos.arena.placeId,
        sessao,
      ));

      // O formulário mostra o estabelecimento escolhido.
      expect(find.text('Estabelecimento selecionado'), findsOneWidget);
      expect(find.text('Arena Teste Society'), findsOneWidget);
      expect(find.text('Rua A, 10 - Centro'), findsOneWidget);
      expect(find.text('São Paulo/SP'), findsOneWidget);
      expect(find.text('Alterar'), findsOneWidget);
      expect(find.text('Remover'), findsOneWidget);

      await _preencherJogo(tester);
      await _publicar(tester);

      final r = _enviado!;
      expect(r.local!.local.placeId, LocaisFalsos.arena.placeId);
      expect(r.duracaoMinutos, 90);
      final json = r.toJson();
      expect(json['comprovanteLocal'], 'comprovante-ChIJteste_arena_0001');
      for (final campo in _camposLocalManual) {
        expect(json.containsKey(campo), isFalse, reason: campo);
      }
      expect(json['idCategoriaEtaria'], isNull);
      expect(json['quantidadeJogadores'], isNull);
      expect(json['idMandoCampo'], isNull);

      // Alterar abre a pesquisa com uma sessão nova (a anterior terminou
      // nos detalhes).
      await _tocar(tester, find.text('Alterar'));
      await tester.enterText(find.byKey(const Key('pesquisa-local')), 'quadra');
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();
      expect(_locais.sugestoesPedidas.last.$2, isNot(sessao));
      await tester.tap(find.text('Quadra Teste Bairro'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Usar este local'));
      await tester.pumpAndSettle();
      expect(find.text('Quadra Teste Bairro'), findsOneWidget);
      expect(find.text('Arena Teste Society'), findsNothing);

      // Remover limpa o local: sem estabelecimento, não publica.
      await _tocar(tester, find.text('Remover'));
      expect(find.text('Estabelecimento selecionado'), findsNothing);
      expect(find.text('Pesquisar estabelecimento esportivo'), findsOneWidget);
      _enviado = null;
      await _publicar(tester);
      expect(find.text(mensagemLocalObrigatorio), findsOneWidget);
      expect(_enviado, isNull);
    },
  );

  testWidgets('fechar a pesquisa sem escolher não preenche o local', (
    tester,
  ) async {
    await _abrirFormulario(tester);
    await _tocar(tester, find.byKey(const Key('campo-local')));
    await tester.enterText(find.byKey(const Key('pesquisa-local')), 'arena');
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    expect(find.text('Estabelecimento selecionado'), findsNothing);
    expect(_locais.detalhesPedidos, isEmpty);
  });

  testWidgets(
    'anúncio antigo, sem Place ID: continua válido e não reenvia o local',
    (tester) async {
      await _abrirFormulario(tester, editando: _anuncioAntigo);
      expect(find.text('Local atual'), findsOneWidget);
      expect(find.text('Campo do Bairro Antigo'), findsOneWidget);
      expect(find.text('Campinas/SP'), findsOneWidget);
      expect(
        find.textContaining('Local cadastrado antes da pesquisa no Google'),
        findsOneWidget,
      );

      // Salvar sem trocar: a API mantém o local gravado.
      await _escolherNoMenu(tester, 'Duração da partida', '2 h');
      await _publicar(tester, rotulo: 'Salvar alterações');
      final json = _enviado!.toJson();
      expect(_enviado!.local, isNull);
      expect(json.containsKey('comprovanteLocal'), isFalse);
      for (final campo in _camposLocalManual) {
        expect(json.containsKey(campo), isFalse, reason: campo);
      }

      // Removido, só volta com um estabelecimento do Google.
      await _tocar(tester, find.text('Remover'));
      _enviado = null;
      await _publicar(tester, rotulo: 'Salvar alterações');
      expect(find.text(mensagemLocalObrigatorio), findsOneWidget);
      expect(_enviado, isNull);
      await _escolherArena(tester, find.byKey(const Key('campo-local')));
      expect(find.text('Estabelecimento selecionado'), findsOneWidget);
      await _publicar(tester, rotulo: 'Salvar alterações');
      expect(
        _enviado!.toJson()['comprovanteLocal'],
        'comprovante-ChIJteste_arena_0001',
      );
    },
  );

  testWidgets('cancelar a duração personalizada mantém a escolha anterior', (
    tester,
  ) async {
    await _abrirFormulario(tester);
    await _escolherNoMenu(tester, 'Duração da partida', '1 h 30 min');
    await _escolherNoMenu(tester, 'Duração da partida', 'Outra duração…');
    expect(find.text('Duração da partida'), findsWidgets);
    await tester.tap(find.text('Cancelar'));
    await tester.pumpAndSettle();
    expect(find.text('1 h 30 min'), findsOneWidget);
    expect(find.text('Outra duração…'), findsNothing);
  });
}
