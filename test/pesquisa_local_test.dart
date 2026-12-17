import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:joga_contra/models/local_esportivo.dart';
import 'package:joga_contra/screens/pesquisa_local_screen.dart';
import 'package:joga_contra/services/api_client.dart';
import 'package:joga_contra/services/localizacao.dart';

import 'apoio_locais_falsos.dart';

late LocaisFalsos _locais;
late GpsFalso _gps;
LocalSelecionado? _devolvido;
bool _fechou = false;

final _campo = find.byKey(const Key('pesquisa-local'));

/// Abre a pesquisa a partir de um botão, como o formulário faz.
Future<void> _abrir(WidgetTester tester, {FalhaLocalizacao? falhaGps}) async {
  _locais = LocaisFalsos();
  _gps = GpsFalso(falha: falhaGps);
  _devolvido = null;
  _fechou = false;
  final state = await estadoComLocais(_locais);
  await montar(
    tester,
    state,
    Scaffold(
      body: Builder(
        builder: (context) => TextButton(
          onPressed: () async {
            _devolvido = await PesquisaLocalScreen.abrir(
              context,
              localizacao: _gps,
            );
            _fechou = true;
          },
          child: const Text('abrir pesquisa'),
        ),
      ),
    ),
  );
  await tester.tap(find.text('abrir pesquisa'));
  await tester.pumpAndSettle();
}

Future<void> _digitar(WidgetTester tester, String texto) async {
  await tester.enterText(_campo, texto);
  await tester.pump(PesquisaLocalScreen.espera);
  await tester.pumpAndSettle();
}

ApiException _erroGoogle() => ApiException(
  'Não foi possível consultar o Google agora. Tente novamente em instantes.',
  statusCode: 503,
  code: 'GOOGLE_PLACES_INDISPONIVEL',
);

void main() {
  testWidgets('sugestões: mínimo de 3 letras e espera de 400 ms', (
    tester,
  ) async {
    await _abrir(tester);
    await tester.enterText(_campo, 'ar');
    await tester.pump(const Duration(seconds: 1));
    expect(_locais.sugestoesPedidas, isEmpty);

    // Digitação rápida: uma consulta só, depois da espera.
    await tester.enterText(_campo, 'are');
    await tester.pump(const Duration(milliseconds: 200));
    await tester.enterText(_campo, 'aren');
    await tester.pump(const Duration(milliseconds: 200));
    await tester.enterText(_campo, 'arena');
    await tester.pump(const Duration(milliseconds: 399));
    expect(_locais.sugestoesPedidas, isEmpty);
    await tester.pump(const Duration(milliseconds: 1));
    await tester.pumpAndSettle();
    expect(_locais.sugestoesPedidas.map((s) => s.$1), ['arena']);
    expect(find.text('Arena Teste Society'), findsOneWidget);
    expect(find.text('Rua A, 10 - Centro · São Paulo/SP'), findsOneWidget);
    expect(find.text('Resultados do Google Maps'), findsOneWidget);

    // O mesmo texto de novo não consulta o Google outra vez.
    await _digitar(tester, 'aren');
    await _digitar(tester, 'arena');
    expect(_locais.sugestoesPedidas.map((s) => s.$1), ['arena', 'aren']);
  });

  testWidgets('pesquisa por texto (Enter) e região encontrada', (tester) async {
    await _abrir(tester);
    _locais.regiao = 'Moema, São Paulo/SP';
    await tester.enterText(_campo, 'moema');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();
    expect(_locais.pesquisas.single.$1, 'moema');
    expect(
      find.text('Estabelecimentos em Moema, São Paulo/SP'),
      findsOneWidget,
    );
    expect(find.text('Quadra Teste Bairro'), findsOneWidget);
  });

  testWidgets('lista vazia mostra a mensagem combinada', (tester) async {
    await _abrir(tester);
    _locais.resultados = [];
    await _digitar(tester, 'lugar inexistente');
    expect(find.text(mensagemSemEstabelecimentos), findsOneWidget);
  });

  testWidgets('Google indisponível: mensagem e "Tentar novamente"', (
    tester,
  ) async {
    await _abrir(tester);
    _locais.erro = _erroGoogle();
    await _digitar(tester, 'arena');
    expect(find.text('Pesquisa indisponível'), findsOneWidget);
    expect(
      find.textContaining('Não foi possível consultar o Google'),
      findsOne,
    );
    expect(find.text('Arena Teste Society'), findsNothing);

    _locais.erro = null;
    await tester.tap(find.text('Tentar novamente'));
    await tester.pumpAndSettle();
    expect(_locais.sugestoesPedidas, hasLength(2));
    expect(find.text('Arena Teste Society'), findsOneWidget);
  });

  testWidgets('resultado recusado nos detalhes não é selecionado', (
    tester,
  ) async {
    await _abrir(tester);
    await _digitar(tester, 'arena');
    _locais.erroDetalhes = ApiException(
      'Este resultado não é um estabelecimento válido para a partida.',
      statusCode: 422,
      code: 'LOCAL_INVALIDO',
    );
    await tester.tap(find.text('Arena Teste Society'));
    await tester.pumpAndSettle();
    expect(
      find.text(
        'Este resultado não é um estabelecimento válido para a partida.',
      ),
      findsOneWidget,
    );
    expect(find.text('Confirme o local'), findsNothing);
    expect(_fechou, isFalse);

    // A sessão terminou nos detalhes: a próxima sugestão usa outra.
    final primeira = _locais.sugestoesPedidas.single.$2;
    await _digitar(tester, 'arena society');
    expect(_locais.sugestoesPedidas.last.$2, isNot(primeira));
  });

  testWidgets('confirmação: dados, mapa e voltar para a lista', (tester) async {
    await _abrir(tester);
    await _digitar(tester, 'arena');
    await tester.tap(find.text('Arena Teste Society'));
    await tester.pumpAndSettle();
    expect(find.text('Confirme o local'), findsOneWidget);
    expect(
      find.text('Rua A, 10 - Centro, São Paulo - SP, 01000-000'),
      findsOneWidget,
    );
    expect(find.text('São Paulo/SP · CEP 01000-000'), findsOneWidget);
    // Sem a chave do Maps no build de teste, o quadro neutro ocupa o lugar.
    expect(find.textContaining('Mapa indisponível'), findsOneWidget);

    // Voltar na confirmação retorna à lista, sem fechar a pesquisa.
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    expect(find.text('Arena Teste Society'), findsOneWidget);
    expect(_fechou, isFalse);

    // Os detalhes já conferidos não são pedidos de novo.
    await tester.tap(find.text('Arena Teste Society'));
    await tester.pumpAndSettle();
    expect(_locais.detalhesPedidos, hasLength(1));
    await tester.tap(find.text('Usar este local'));
    await tester.pumpAndSettle();
    expect(_fechou, isTrue);
    expect(_devolvido!.local.placeId, LocaisFalsos.arena.placeId);
    expect(_devolvido!.comprovante, 'comprovante-ChIJteste_arena_0001');
  });

  testWidgets('perto de mim: localização sob demanda e distâncias', (
    tester,
  ) async {
    await _abrir(tester);
    expect(_gps.pedidos, 0); // nada de GPS ao abrir
    await tester.tap(find.text('Perto de mim'));
    await tester.pumpAndSettle();
    expect(_gps.pedidos, 1);
    expect(_locais.proximosPedidos.single.latitude, -23.55);
    expect(find.text('Estabelecimentos perto de você'), findsOneWidget);
    expect(find.text('350 m de você'), findsOneWidget);
    expect(find.text('1,2 km de você'), findsOneWidget);

    // A pesquisa seguinte usa a localização para priorizar e medir.
    await _digitar(tester, 'quadra');
    expect(_locais.sugestoesPedidas.single.$3?.longitude, -46.63);
  });

  for (final (falha, acao) in [
    (FalhaLocalizacao.servicoDesligado, 'Ativar localização'),
    (FalhaLocalizacao.negada, 'Tentar de novo'),
    (FalhaLocalizacao.negadaPermanentemente, 'Abrir configurações'),
    (FalhaLocalizacao.indisponivel, 'Tentar de novo'),
  ]) {
    testWidgets('sem localização (${falha.name}): avisa e a pesquisa segue', (
      tester,
    ) async {
      await _abrir(tester, falhaGps: falha);
      await tester.tap(find.text('Perto de mim'));
      await tester.pumpAndSettle();
      expect(find.text(falha.mensagem), findsOneWidget);
      expect(_locais.proximosPedidos, isEmpty);

      await tester.tap(find.text(acao));
      await tester.pumpAndSettle();
      switch (falha) {
        case FalhaLocalizacao.servicoDesligado:
          expect(_gps.configuracoesLocalizacao, 1);
        case FalhaLocalizacao.negadaPermanentemente:
          expect(_gps.configuracoesApp, 1);
        case FalhaLocalizacao.negada || FalhaLocalizacao.indisponivel:
          expect(_gps.pedidos, 2);
      }

      // Sem GPS, a pesquisa por nome continua funcionando.
      await _digitar(tester, 'arena');
      expect(find.text('Arena Teste Society'), findsOneWidget);
      expect(_locais.sugestoesPedidas.single.$3, isNull);
    });
  }

  testWidgets('GPS volta a funcionar depois de negado', (tester) async {
    await _abrir(tester, falhaGps: FalhaLocalizacao.negada);
    await tester.tap(find.text('Perto de mim'));
    await tester.pumpAndSettle();
    _gps.falha = null;
    await tester.tap(find.text('Tentar de novo'));
    await tester.pumpAndSettle();
    expect(find.text(FalhaLocalizacao.negada.mensagem), findsNothing);
    expect(find.text('350 m de você'), findsOneWidget);
  });
}
