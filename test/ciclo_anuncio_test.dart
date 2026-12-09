import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:joga_contra/main.dart';
import 'package:joga_contra/models/anuncio_partida.dart';
import 'package:joga_contra/models/partida.dart';
import 'package:joga_contra/repositories/demo/demo_repositories.dart';
import 'package:joga_contra/state/app_state.dart';
import 'package:joga_contra/widgets/cartoes_jogo.dart';
import 'package:joga_contra/widgets/common.dart';

/// Bloco 2: ciclo anúncio → desafio → partida em Meus Jogos.
/// Dados de demonstração: o União tem "a-uniao" (ativo, com o desafio
/// pendente do Vila Nova) e "a-uniao-antigo" (encerrado, partida confirmada
/// contra o Real Amigos, ainda no futuro).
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

Future<void> _tocar(WidgetTester tester, Finder alvo) async {
  await tester.ensureVisible(alvo);
  await tester.pumpAndSettle();
  await tester.tap(alvo);
  await tester.pumpAndSettle();
}

Future<void> _abrirMeusJogos(WidgetTester tester) =>
    _tocar(tester, find.text('Meus Jogos').last);

/// Cartão de Meus Anúncios do anúncio realizado em [local].
Finder _cartao(String local) => find.ancestor(
  of: find.textContaining(local),
  matching: find.byType(CartaoMeuAnuncio),
);

Finder _no(Finder cartao, String texto) =>
    find.descendant(of: cartao, matching: find.text(texto));

const _localAtivo = 'Society Vila Mariana';
const _localEncerrado = 'Campo do Ibirapuera';

void main() {
  test('o anúncio lê os contadores e a partida ativa da API', () {
    final a = AnuncioPartida.fromJson({
      'idAnuncio': 'a1',
      'time': {'idTime': 't1', 'nome': 'Time'},
      'modalidade': {'id': 1, 'codigo': 'society', 'nome': 'Society'},
      'dataHoraInicio': '2026-12-20T21:00:00.000Z',
      'cidade': 'Cascavel',
      'siglaEstado': 'PR',
      'nomeLocal': 'Arena',
      'status': 'ativo',
      'totalSolicitacoes': 1,
      'totalSolicitacoesRecebidas': 4,
      'totalSolicitacoesAceitas': 1,
      'idPartidaAtiva': null,
      'totalPartidasCanceladas': 1,
    });
    expect(a.totalSolicitacoes, 1);
    expect(a.totalSolicitacoesRecebidas, 4);
    expect(a.totalSolicitacoesAceitas, 1);
    expect(a.totalPartidasCanceladas, 1);
    expect(a.temPartidaAtiva, isFalse);
    expect(a.podeEditar, isTrue);
    expect(a.podeExcluir, isTrue);
    expect(situacaoDoAnuncio(a).texto, 'Disponível');
    expect(notaDoAnuncio(a), contains('voltou a receber desafios'));

    final encerrado = AnuncioPartida.fromJson({
      'idAnuncio': 'a2',
      'time': {'idTime': 't1', 'nome': 'Time'},
      'modalidade': {'id': 1, 'codigo': 'society', 'nome': 'Society'},
      'dataHoraInicio': '2026-12-20T21:00:00.000Z',
      'cidade': 'Cascavel',
      'siglaEstado': 'PR',
      'nomeLocal': 'Arena',
      'status': 'encerrado',
      'idPartidaAtiva': 'p1',
    });
    expect(encerrado.temPartidaAtiva, isTrue);
    expect(encerrado.podeEditar, isFalse);
    expect(encerrado.podeExcluir, isFalse);
    expect(situacaoDoAnuncio(encerrado).texto, 'Partida confirmada');
    // API antiga, sem os campos novos: zeros, nunca erro.
    expect(encerrado.totalSolicitacoesRecebidas, 0);
  });

  test('demonstração: cancelar antes do jogo reabre, a não ser que o '
      'anunciante peça para não reabrir', () async {
    final repos = criarRepositoriosDemo();
    final primeira = await repos.partidas.cancelar(
      'p-confirmada',
      reabrirAnuncio: false,
    );
    expect(primeira.partida.status, StatusPartida.cancelada);
    expect(primeira.anuncioReaberto, isFalse);
    var antigo = await repos.anuncios.obter('a-uniao-antigo');
    expect(antigo.status, StatusAnuncio.encerrado);
    expect(antigo.temPartidaAtiva, isFalse);
    expect(antigo.podeExcluir, isTrue);
    // Cancelar de novo não é possível.
    await expectLater(
      repos.partidas.cancelar('p-confirmada'),
      throwsA(isA<StateError>()),
    );

    // a-uniao: aceite e cancelamento com a reabertura padrão.
    final aceita = await repos.solicitacoes.confirmar('s-vila');
    final cancelamento = await repos.partidas.cancelar(aceita.idPartida!);
    expect(cancelamento.anuncioReaberto, isTrue);
    final reaberto = await repos.anuncios.obter('a-uniao');
    expect(reaberto.status, StatusAnuncio.ativo);
    expect(reaberto.totalSolicitacoesAceitas, 1);
    expect(reaberto.totalPartidasCanceladas, 1);
    // A solicitação aceita continua confirmada (histórico).
    final doAnuncio = await repos.solicitacoes.listarDoAnuncio('a-uniao');
    expect(doAnuncio.single.status.codigo, 'confirmada');
    antigo = await repos.anuncios.obter('a-uniao-antigo');
    expect(antigo.status, StatusAnuncio.encerrado);
  });

  group('Meus Anúncios', () {
    testWidgets('cartões trazem os dados do jogo, contadores e o status real', (
      tester,
    ) async {
      await _abrirApp(tester);
      await _abrirMeusJogos(tester);

      final ativo = _cartao(_localAtivo);
      expect(ativo, findsOneWidget);
      expect(_no(ativo, 'Disponível'), findsOneWidget);
      expect(_no(ativo, 'União FC'), findsWidgets);
      expect(
        find.descendant(
          of: ativo,
          matching: find.textContaining('São Paulo, SP'),
        ),
        findsOneWidget,
      );
      expect(_no(ativo, 'Recebidos'), findsOneWidget);
      expect(_no(ativo, 'Ver anúncio'), findsOneWidget);
      expect(_no(ativo, 'Ver partida'), findsNothing);

      final encerrado = _cartao(_localEncerrado);
      expect(_no(encerrado, 'Partida confirmada'), findsOneWidget);
      expect(_no(encerrado, 'Real Amigos FC'), findsOneWidget);
      expect(_no(encerrado, 'Ver partida'), findsOneWidget);
    });

    testWidgets('detalhe do anúncio: interessados e recusa', (tester) async {
      await _abrirApp(tester);
      await _abrirMeusJogos(tester);
      await _tocar(tester, _no(_cartao(_localAtivo), 'Ver anúncio'));

      expect(find.text('Times interessados'), findsOneWidget);
      expect(find.text('Vila Nova Futsal'), findsOneWidget);
      expect(find.text('Aguardando sua resposta'), findsOneWidget);
      expect(find.textContaining('Desafio enviado em'), findsOneWidget);
      expect(find.textContaining('Jogo: '), findsOneWidget);
      expect(find.text('Duração'), findsNothing); // anúncio antigo, sem duração
      expect(find.text('Aceitar desafio'), findsOneWidget);

      await _tocar(tester, find.text('Recusar'));
      expect(find.text('Recusar o desafio?'), findsOneWidget);
      await _tocar(tester, find.text('Recusar desafio'));
      expect(find.text('Recusado'), findsOneWidget);
      expect(find.text('Aceitar desafio'), findsNothing);
      expect(find.text('Recusar'), findsNothing);
    });

    testWidgets('aceitar, cancelar antes do jogo e o anúncio volta a receber '
        'desafios; o histórico continua acessível', (tester) async {
      await _abrirApp(tester);
      await _abrirMeusJogos(tester);
      await _tocar(tester, _no(_cartao(_localAtivo), 'Ver anúncio'));

      await _tocar(tester, find.text('Aceitar desafio'));
      await _tocar(
        tester,
        find.widgetWithText(FilledButton, 'Aceitar desafio'),
      );
      // O aceite abre a partida.
      expect(find.text('Cancelar partida'), findsOneWidget);

      await _tocar(tester, find.text('Cancelar partida'));
      final opcao = find.widgetWithText(
        CheckboxListTile,
        'Reabrir o anúncio para outros times',
      );
      expect(opcao, findsOneWidget);
      expect(tester.widget<CheckboxListTile>(opcao).value, isTrue);
      await _tocar(
        tester,
        find.widgetWithText(FilledButton, 'Cancelar partida'),
      );
      expect(find.textContaining('voltou a receber desafios'), findsOneWidget);

      // De volta a Meus Jogos: disponível de novo, com o aviso.
      final cartao = _cartao(_localAtivo);
      expect(_no(cartao, 'Disponível'), findsOneWidget);
      expect(
        find.descendant(
          of: cartao,
          matching: find.textContaining('A partida combinada foi cancelada'),
        ),
        findsOneWidget,
      );
      await _tocar(tester, _no(cartao, 'Ver anúncio'));
      // O aceite antigo aparece como partida cancelada, com acesso à partida.
      expect(find.text('Partida cancelada'), findsOneWidget);
      expect(find.text('Ver partida'), findsOneWidget);
      expect(find.text('Aceitar desafio'), findsNothing);
    });

    testWidgets('o anunciante pode cancelar sem reabrir o anúncio', (
      tester,
    ) async {
      await _abrirApp(tester);
      await _abrirMeusJogos(tester);
      await _tocar(tester, _no(_cartao(_localEncerrado), 'Ver partida'));
      await _tocar(tester, find.text('Cancelar partida'));
      await _tocar(
        tester,
        find.widgetWithText(
          CheckboxListTile,
          'Reabrir o anúncio para outros times',
        ),
      );
      await _tocar(
        tester,
        find.widgetWithText(FilledButton, 'Cancelar partida'),
      );
      expect(find.textContaining('voltou a receber desafios'), findsNothing);

      final cartao = _cartao(_localEncerrado);
      expect(_no(cartao, 'Encerrado'), findsOneWidget);
      expect(_no(cartao, 'Ver partida'), findsNothing);
      expect(
        find.descendant(
          of: cartao,
          matching: find.textContaining('não recebe novos desafios'),
        ),
        findsOneWidget,
      );
    });

    testWidgets('gerenciar anúncios: ações conforme o status real', (
      tester,
    ) async {
      await _abrirApp(tester);
      await _abrirMeusJogos(tester);
      await _tocar(tester, find.text('Gerenciar anúncios'));
      // Encerrado com partida confirmada: sem editar, pausar nem excluir.
      expect(find.text('Partida confirmada'), findsOneWidget);
      expect(find.text('Editar'), findsOneWidget);
      expect(find.text('Pausar anúncio'), findsOneWidget);
      expect(find.text('Excluir'), findsOneWidget);

      await _tocar(tester, find.text('Interessados · 1'));
      expect(find.text('Times interessados'), findsOneWidget);
      // Voltar retorna para a lista de anúncios.
      await _tocar(tester, find.byIcon(Icons.arrow_back));
      expect(find.text('Novo anúncio'), findsOneWidget);
    });
  });

  testWidgets('Meus Desafios: adversário, jogo, local, envio e status', (
    tester,
  ) async {
    await _abrirApp(tester);
    await _abrirMeusJogos(tester);
    await _tocar(tester, find.widgetWithText(ChipFiltro, 'Meus Desafios'));
    final cartao = find.byType(CartaoMeuDesafio);
    expect(cartao, findsOneWidget);
    expect(_no(cartao, 'Real Amigos FC'), findsOneWidget);
    expect(_no(cartao, 'Aguardando aceite'), findsOneWidget);
    expect(
      find.descendant(
        of: cartao,
        matching: find.textContaining('Desafio enviado em'),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: cartao,
        matching: find.textContaining('Campo do Ibirapuera · São Paulo, SP'),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(of: cartao, matching: find.byType(TagPill)),
      findsNWidgets(3), // status, modalidade e nível
    );
  });
}
