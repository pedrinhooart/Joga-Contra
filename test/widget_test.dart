import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:joga_contra/main.dart';
import 'package:joga_contra/repositories/demo/demo_repositories.dart';
import 'package:joga_contra/services/municipios.dart';
import 'package:joga_contra/state/app_state.dart';

Future<void> _abrirApp(WidgetTester tester) async {
  await tester.runAsync(Municipios.carregar);
  tester.view.physicalSize = const Size(390, 844);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    JogaContraApp(state: AppState(criarRepositoriosDemo())),
  );
  await tester.pumpAndSettle();
}

Finder get _listaVertical => find
    .byWidgetPredicate(
      (widget) =>
          widget is Scrollable && widget.axisDirection == AxisDirection.down,
    )
    .first;

/// Rola a lista (preguiçosa) até [alvo] ser montado.
Future<void> _rolarAte(WidgetTester tester, Finder alvo) async {
  for (var i = 0; i < 20 && alvo.evaluate().isEmpty; i++) {
    await tester.drag(_listaVertical, const Offset(0, -150));
    await tester.pumpAndSettle();
  }
}

void main() {
  testWidgets('abre o início com dados da sessão e navega para a busca', (
    tester,
  ) async {
    await _abrirApp(tester);
    expect(find.text('Seu time entra em campo.'), findsOneWidget);
    expect(find.text('BOM TE VER, JOÃO'), findsOneWidget);
    expect(
      find.text('Encontre o próximo adversário para o União FC.'),
      findsOneWidget,
    );

    await tester.tap(find.text('Buscar').last);
    await tester.pumpAndSettle();
    expect(find.text('Tem jogo esperando pelo seu time.'), findsOneWidget);
    await _rolarAte(tester, find.text('Real Amigos FC'));
    expect(find.text('Real Amigos FC'), findsWidgets);
    // Modalidades vêm dos cadastros de referência, não de listas fixas.
    expect(find.text('Futsal'), findsWidgets);
  });

  testWidgets(
    'interesse fica em análise; o aceite do dono confirma e libera o chat',
    (tester) async {
      await _abrirApp(tester);
      await tester.tap(find.text('Buscar').last);
      await tester.pumpAndSettle();
      await _rolarAte(tester, find.text('Ver detalhes'));
      // Textos maiores: garante o botão inteiro acima da barra de navegação.
      await tester.ensureVisible(find.text('Ver detalhes').first);
      await tester.pumpAndSettle();
      final y = tester.getCenter(find.text('Ver detalhes').first).dy;
      await tester.drag(_listaVertical, Offset(0, 420 - y));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Ver detalhes').first);
      await tester.pumpAndSettle();
      await tester.drag(find.byType(ListView).first, const Offset(0, -600));
      await tester.pumpAndSettle();
      // O local (mapa e "Abrir no Google Maps") fica antes do botão.
      await tester.ensureVisible(find.text('Tenho interesse'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Tenho interesse'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Sim, tenho interesse'));
      await tester.pumpAndSettle();
      // Pedido enviado: sem chat até o dono do anúncio aceitar.
      expect(find.text('Quase tudo pronto!'), findsOneWidget);
      expect(find.text('Aguardando o aceite'), findsOneWidget);
      expect(find.byIcon(Icons.send), findsNothing);
      await tester.pump(const Duration(seconds: 4));
      await tester.pumpAndSettle();

      // Como dono de anúncio: abre a solicitação recebida e aceita.
      await tester.tap(find.text('Conversas').last);
      await tester.pumpAndSettle();
      expect(find.text('Aguardando aceite'), findsWidgets);
      await tester.tap(find.text('Vila Nova Futsal').first);
      await tester.pumpAndSettle();
      expect(find.byIcon(Icons.send), findsNothing);
      await tester.ensureVisible(find.text('Aceitar desafio'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Aceitar desafio'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Aceitar desafio'));
      await tester.pumpAndSettle();
      expect(find.text('Partida confirmada!'), findsOneWidget);

      // Chat liberado depois do aceite.
      await tester.pump(const Duration(seconds: 4));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Conversar'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Conversar'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).first, 'Fechado!');
      await tester.tap(find.byIcon(Icons.send));
      await tester.pumpAndSettle();
      expect(find.text('Fechado!'), findsOneWidget);
    },
  );

  testWidgets('aplicar filtros com o teclado aberto não quebra a tela', (
    tester,
  ) async {
    await _abrirApp(tester);
    // A fonte de teste é mais larga que a real: sem isto, os botões da folha transbordam.
    tester.view.physicalSize = const Size(700, 900);
    await tester.tap(find.text('Buscar').last);
    await tester.pumpAndSettle();

    await tester.tap(find.text('Filtros'));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(DropdownButtonFormField<String>));
    await tester.pumpAndSettle();
    // Tela baixa: o menu de estados rola até o SP.
    await tester.scrollUntilVisible(
      find.text('SP'),
      100,
      scrollable: find.byType(Scrollable).last,
    );
    await tester.tap(find.text('SP').last);
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextField, 'Cidade'),
      'São Paulo',
    );
    await tester.tap(find.text('Aplicar filtros'));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.text('Filtrar jogos'), findsNothing);
    expect(find.text('Tem jogo esperando pelo seu time.'), findsOneWidget);

    // Reabrir mostra o filtro aplicado.
    await tester.tap(find.text('Filtros'));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(TextField, 'São Paulo'), findsOneWidget);
  });

  testWidgets('editar o nome do time no diálogo não quebra a tela', (
    tester,
  ) async {
    await _abrirApp(tester);
    await tester.tap(find.text('Perfil').last);
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('Editar nome do time'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextField, 'Nome do time'),
      'Novo Nome FC',
    );
    await tester.tap(find.text('Salvar perfil'));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.text('Novo Nome FC'), findsWidgets);
  });

  testWidgets('sair da conta leva para a tela de entrar', (tester) async {
    await _abrirApp(tester);
    await tester.tap(find.text('Perfil').last);
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Sair da conta'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Sair da conta'));
    await tester.pumpAndSettle();
    expect(find.text('Seu time em campo.'), findsOneWidget);
    expect(find.byType(NavigationBar), findsNothing);
  });
}
