import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:joga_contra/main.dart';
import 'package:joga_contra/models/partida.dart';
import 'package:joga_contra/repositories/demo/demo_repositories.dart';
import 'package:joga_contra/services/push.dart';
import 'package:joga_contra/state/app_state.dart';
import 'package:joga_contra/widgets/common.dart';

/// Histórico de partidas concluídas e avaliação da equipe adversária.
/// Dados de demonstração: p-realizada-1 (União x Real Amigos, sem avaliação
/// do União) e p-realizada-2 (Atlético x União, já avaliada com 4 estrelas).
Future<AppState> _abrirApp(WidgetTester tester) async {
  tester.view.physicalSize = const Size(600, 2600);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  final state = AppState(criarRepositoriosDemo());
  await tester.pumpWidget(JogaContraApp(state: state));
  await tester.pumpAndSettle();
  return state;
}

Future<void> _abrirHistorico(WidgetTester tester) async {
  await tester.tap(find.text('Meus Jogos').last);
  await tester.pumpAndSettle();
  await tester.tap(find.widgetWithText(ChipFiltro, 'Histórico'));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets(
    'Histórico: concluídas com equipes, horário, local e situação da avaliação',
    (tester) async {
      await _abrirApp(tester);
      await _abrirHistorico(tester);

      expect(find.text('Concluído'), findsNWidgets(2));
      expect(find.text('1 partida espera a sua avaliação.'), findsOneWidget);
      expect(find.text('Avaliação pendente'), findsOneWidget);
      expect(find.text('Avaliada · 4 ★'), findsOneWidget);
      // Uma ação de avaliar só na pendente; as duas podem ser abertas.
      expect(find.text('Avaliar equipe'), findsOneWidget);
      expect(find.text('Ver partida'), findsNWidgets(2));
      // Duas equipes, modalidade, horário com fim e duração, local.
      expect(find.text('Real Amigos FC'), findsOneWidget);
      expect(find.text('Atlético da Zona Sul'), findsOneWidget);
      expect(find.text('União FC'), findsNWidgets(2));
      expect(find.textContaining('(1 h)'), findsOneWidget);
      expect(find.textContaining('(1 h 30 min)'), findsOneWidget);
      expect(find.textContaining(' às '), findsNWidgets(2));
      expect(find.textContaining('Campo do Ibirapuera'), findsOneWidget);
      expect(find.textContaining('Campo Santo Amaro'), findsOneWidget);
    },
  );

  testWidgets(
    'avaliar depois pelo histórico: estrelas, descrição, comentário e sem segunda avaliação',
    (tester) async {
      final state = await _abrirApp(tester);
      await _abrirHistorico(tester);
      await tester.tap(find.text('Avaliar equipe'));
      await tester.pumpAndSettle();

      expect(find.text('Como foi o jogo?'), findsOneWidget);
      expect(find.text('Real Amigos FC'), findsOneWidget);
      expect(
        find.text('Toque nas estrelas para dar sua nota.'),
        findsOneWidget,
      );
      // Sem nota: não envia e explica.
      await tester.tap(find.text('Enviar avaliação'));
      await tester.pumpAndSettle();
      expect(
        find.text('Escolha de 1 a 5 estrelas antes de enviar.'),
        findsOneWidget,
      );

      // A nota escolhida fica clara (estrelas e descrição).
      for (final (n, texto) in [
        (1, '1 de 5 · Experiência muito ruim'),
        (5, '5 de 5 · Excelente experiência'),
        (4, '4 de 5 · Boa experiência'),
      ]) {
        await tester.tap(find.byKey(Key('estrela-$n')));
        await tester.pump();
        expect(find.text(texto), findsOneWidget);
      }
      expect(find.byIcon(Icons.star), findsWidgets);
      await tester.enterText(
        find.byType(TextField),
        '  Time pontual e respeitoso.  ',
      );
      await tester.tap(find.text('Enviar avaliação'));
      await tester.pumpAndSettle();
      expect(find.text('Avaliação enviada!'), findsOneWidget);
      await tester.tap(find.text('Fechar'));
      await tester.pumpAndSettle();

      // De volta ao histórico: avaliada, sem pendência e sem botão de avaliar.
      expect(
        find.text('Todas as partidas concluídas já foram avaliadas.'),
        findsOneWidget,
      );
      expect(find.text('Avaliação pendente'), findsNothing);
      expect(find.text('Avaliar equipe'), findsNothing);
      expect(find.text('Avaliada · 4 ★'), findsNWidgets(2));
      final salva = await state.repositorios.partidas.obter('p-realizada-1');
      expect(salva.avaliadaPeloMeuTime, isTrue);
      expect(salva.minhaAvaliacao?.nota, 4);
      expect(salva.minhaAvaliacao?.comentario, 'Time pontual e respeitoso.');
      // Uma segunda avaliação é recusada.
      await expectLater(
        state.repositorios.partidas.avaliar(
          const NovaAvaliacao(idPartida: 'p-realizada-1', nota: 2),
        ),
        throwsA(isA<StateError>()),
      );
    },
  );

  testWidgets(
    'detalhe da partida concluída: Concluído, horário de término e "Avaliar equipe"',
    (tester) async {
      await _abrirApp(tester);
      await _abrirHistorico(tester);
      // A pendente (Real Amigos) é a mais recente: o primeiro "Ver partida".
      await tester.tap(find.text('Ver partida').first);
      await tester.pumpAndSettle();
      expect(find.text('Partida concluída'), findsOneWidget);
      expect(find.text('Concluído'), findsOneWidget);
      expect(find.textContaining(' às '), findsOneWidget);
      expect(find.text('Avaliação pendente'), findsOneWidget);
      expect(find.text('Cancelar partida'), findsNothing);
      await tester.tap(find.text('Avaliar equipe'));
      await tester.pumpAndSettle();
      expect(find.text('Como foi o jogo?'), findsOneWidget);
    },
  );

  testWidgets('partida já avaliada: o detalhe mostra a nota dada, sem botão', (
    tester,
  ) async {
    await _abrirApp(tester);
    await _abrirHistorico(tester);
    await tester.tap(find.text('Ver partida').last);
    await tester.pumpAndSettle();
    expect(find.text('Avaliada'), findsOneWidget);
    expect(find.textContaining('Boa experiência'), findsOneWidget);
    expect(find.text('Avaliar equipe'), findsNothing);
  });

  testWidgets(
    'tocar no push "Partida concluída!" abre a partida com acesso à avaliação',
    (tester) async {
      final state = await _abrirApp(tester);
      state.abrirPush(
        const MensagemPush(
          idNotificacao: 'n-concluida',
          tipo: 'avaliacao_pendente',
          referenciaTipo: 'partida',
          referenciaId: 'p-realizada-1',
          titulo: 'Partida concluída!',
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Partida concluída'), findsOneWidget);
      expect(find.text('Avaliar equipe'), findsOneWidget);
    },
  );
}
