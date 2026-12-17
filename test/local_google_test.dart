import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:joga_contra/core/formatters.dart';
import 'package:joga_contra/models/anuncio_partida.dart';
import 'package:joga_contra/models/local_esportivo.dart';
import 'package:joga_contra/models/partida.dart';
import 'package:joga_contra/repositories/api/api_repositories.dart';
import 'package:joga_contra/repositories/demo/demo_repositories.dart';
import 'package:joga_contra/services/api_client.dart';
import 'package:joga_contra/widgets/mapa_local.dart';

import 'apoio_locais_falsos.dart';

/// Campos que a API recusa (LOCAL_MANUAL).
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

Map<String, dynamic> _anuncioJson([Map<String, dynamic> extra = const {}]) => {
  'idAnuncio': 'a1',
  'time': {'idTime': 't1', 'nome': 'Time Teste'},
  'modalidade': {'id': 1, 'codigo': 'society', 'nome': 'Society'},
  'dataHoraInicio': '2026-12-20T23:00:00.000Z',
  'dataHoraLocal': '2026-12-20T20:00:00',
  'cidade': 'São Paulo',
  'siglaEstado': 'SP',
  'nomeLocal': 'Campo Antigo',
  ...extra,
};

Map<String, dynamic> _partidaJson([Map<String, dynamic> extra = const {}]) => {
  'idPartida': 'p1',
  'idSolicitacao': 's1',
  'timeAnunciante': {'idTime': 't1', 'nome': 'Time A'},
  'timeAdversario': {'idTime': 't2', 'nome': 'Time B'},
  'modalidade': {'id': 1, 'codigo': 'society', 'nome': 'Society'},
  'dataHoraInicio': '2026-12-20T23:00:00.000Z',
  'dataHoraLocal': '2026-12-20T20:00:00',
  'nomeLocal': 'Campo Antigo',
  'cidade': 'São Paulo',
  'siglaEstado': 'SP',
  'status': 'confirmada',
  ...extra,
};

const _doGoogle = {
  'nomeLocal': 'Arena Teste Society',
  'endereco': 'Rua A, 10 - Centro, São Paulo - SP, 01000-000',
  'cep': '01000-000',
  'latitude': '-23.500000', // DECIMAL do MySQL chega como texto
  'longitude': -46.6,
  'googlePlaceId': 'ChIJteste_arena_0001',
};

RascunhoAnuncio _rascunho({LocalSelecionado? local}) => RascunhoAnuncio(
  idModalidade: 1,
  idNivelTecnico: 2,
  dataHoraInicio: DateTime.now().add(const Duration(days: 2)),
  duracaoMinutos: 60,
  local: local,
);

void main() {
  group('Modelos', () {
    test('anúncio antigo (sem Place ID) continua legível', () {
      final a = AnuncioPartida.fromJson(_anuncioJson());
      expect(a.googlePlaceId, isNull);
      expect(a.cep, isNull);
      expect(a.latitude, isNull);
      final l = a.localDaPartida;
      expect(l.doGoogle, isFalse);
      expect(l.coordenadas, isNull);
      expect(l.cidadeUf, 'São Paulo/SP');
    });

    test('anúncio com estabelecimento do Google', () {
      final a = AnuncioPartida.fromJson(_anuncioJson(_doGoogle));
      expect(a.googlePlaceId, 'ChIJteste_arena_0001');
      expect(a.cep, '01000-000');
      expect((a.latitude, a.longitude), (-23.5, -46.6));
      expect(a.localDaPartida.doGoogle, isTrue);
      expect(a.localDaPartida.enderecoCurto, 'Rua A, 10');
    });

    test('partida traz o local copiado do anúncio; antigas sem ele', () {
      final nova = Partida.fromJson(_partidaJson(_doGoogle));
      expect(nova.googlePlaceId, 'ChIJteste_arena_0001');
      expect(nova.localDaPartida.coordenadas?.latitude, -23.5);
      // Mantido ao mudar o status (cancelamento, avaliação).
      final cancelada = nova.copyWith(status: StatusPartida.cancelada);
      expect(cancelada.googlePlaceId, nova.googlePlaceId);
      expect(cancelada.cep, '01000-000');
      expect(cancelada.longitude, -46.6);

      final antiga = Partida.fromJson(_partidaJson());
      expect(antiga.googlePlaceId, isNull);
      expect(antiga.localDaPartida.coordenadas, isNull);
      // Coordenadas apagadas pela retenção: o resto continua.
      final expurgada = Partida.fromJson(
        _partidaJson({..._doGoogle, 'latitude': null, 'longitude': null}),
      );
      expect(expurgada.localDaPartida.doGoogle, isTrue);
      expect(expurgada.localDaPartida.coordenadas, isNull);
    });

    test('resultados e detalhes do Google vindos da API', () {
      final r = ResultadoLocal.fromJson({
        'placeId': 'ChIJteste_arena_0001',
        'nome': 'Arena',
        'enderecoResumido': 'Rua A, 10',
        'cidade': 'São Paulo',
        'siglaEstado': 'SP',
        'distanciaMetros': 349.6,
        'esportivo': true,
      });
      expect(r.cidadeUf, 'São Paulo/SP');
      expect(r.distanciaMetros, 350);
      expect(
        ResultadoLocal.fromJson({'placeId': 'x', 'nome': 'Y'}).cidadeUf,
        isNull,
      );
      final l = LocalGoogle.fromJson({
        'placeId': 'ChIJteste_arena_0001',
        'nome': 'Arena',
        'endereco': 'Rua A, 10 - Centro, São Paulo - SP, 01000-000',
        'cidade': 'São Paulo',
        'siglaEstado': 'SP',
        'latitude': -23.5,
        'longitude': '-46.6',
      });
      expect((l.latitude, l.longitude), (-23.5, -46.6));
      expect(l.localDaPartida.googlePlaceId, l.placeId);
    });

    test('rascunho envia só o comprovante, nunca o local como texto', () {
      final com = _rascunho(
        local: const LocalSelecionado(LocaisFalsos.arena, 'comprovante-x'),
      ).toJson();
      expect(com['comprovanteLocal'], 'comprovante-x');
      final sem = _rascunho().toJson();
      expect(sem.containsKey('comprovanteLocal'), isFalse);
      for (final json in [com, sem]) {
        for (final campo in _camposLocalManual) {
          expect(json.containsKey(campo), isFalse, reason: campo);
        }
      }
    });
  });

  group('Exibição', () {
    test('link do Google Maps: Place ID, coordenadas antigas ou texto', () {
      final google = linkGoogleMaps(
        AnuncioPartida.fromJson(_anuncioJson(_doGoogle)).localDaPartida,
      );
      expect(google.host, 'www.google.com');
      expect(google.path, '/maps/search/');
      expect(google.queryParameters['api'], '1');
      expect(google.queryParameters['query_place_id'], 'ChIJteste_arena_0001');
      expect(
        google.queryParameters['query'],
        startsWith('Arena Teste Society'),
      );
      expect(google.toString(), isNot(contains('key=')));

      final antigoComPonto = linkGoogleMaps(
        AnuncioPartida.fromJson(
          _anuncioJson({'latitude': -23.1, 'longitude': -46.2}),
        ).localDaPartida,
      );
      expect(antigoComPonto.queryParameters['query'], '-23.100000,-46.200000');
      expect(
        antigoComPonto.queryParameters.containsKey('query_place_id'),
        isFalse,
      );

      final antigo = linkGoogleMaps(
        AnuncioPartida.fromJson(_anuncioJson()).localDaPartida,
      );
      expect(antigo.queryParameters['query'], 'Campo Antigo, São Paulo/SP');
    });

    test('descrição do local sem repetir cidade e CEP', () {
      expect(
        descricaoDoLocal(
          AnuncioPartida.fromJson(_anuncioJson(_doGoogle)).localDaPartida,
        ),
        'Arena Teste Society\nRua A, 10 - Centro, São Paulo - SP, 01000-000',
      );
      expect(
        descricaoDoLocal(
          AnuncioPartida.fromJson(
            _anuncioJson({'bairro': 'Vila', 'endereco': 'Rua X, 1'}),
          ).localDaPartida,
        ),
        'Campo Antigo · Vila\nRua X, 1\nSão Paulo/SP',
      );
    });

    test('distâncias', () {
      expect(Formatos.distanciaMetros(350), '350 m');
      expect(Formatos.distanciaMetros(1200), '1,2 km');
      final umGrau = distanciaMetros(
        const Coordenadas(0, 0),
        const Coordenadas(0, 1),
      );
      expect(umGrau, closeTo(111195, 5));
      expect(const Coordenadas(-23.5, -46.6).toQuery(), {
        'lat': '-23.500000',
        'lng': '-46.600000',
      });
    });

    testWidgets('mapa só com coordenadas; antigo sem elas só tem o link', (
      tester,
    ) async {
      Future<void> mostrar(Map<String, dynamic> json) => tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: LocalNoMapa(AnuncioPartida.fromJson(json).localDaPartida),
          ),
        ),
      );
      await mostrar(_anuncioJson(_doGoogle));
      expect(find.textContaining('Mapa indisponível'), findsOneWidget);
      expect(find.text('Abrir no Google Maps'), findsOneWidget);
      expect(find.text('Dados do local: Google Maps'), findsOneWidget);

      await mostrar(_anuncioJson());
      expect(find.textContaining('Mapa indisponível'), findsNothing);
      expect(find.text('Abrir no Google Maps'), findsOneWidget);
      expect(find.text('Dados do local: Google Maps'), findsNothing);
    });
  });

  group('Repositório da API', () {
    test('rotas, sessão, origem e comprovante', () async {
      final pedidos = <Uri>[];
      final api = ApiClient(
        baseUrl: 'http://api.teste/api',
        client: MockClient((req) async {
          pedidos.add(req.url);
          final data = switch (req.url.path) {
            '/api/locais/sugestoes' || '/api/locais/proximos' => {
              'resultados': [
                {'placeId': 'ChIJteste_arena_0001', 'nome': 'Arena'},
              ],
              'atribuicao': 'Google Maps',
            },
            '/api/locais/pesquisa' => {
              'resultados': <Object>[],
              'regiao': 'Moema, São Paulo/SP',
              'atribuicao': 'Google Maps',
            },
            _ => {
              'local': {
                'placeId': 'ChIJteste_arena_0001',
                'nome': 'Arena',
                'endereco': 'Rua A, 10 - Centro, São Paulo - SP, 01000-000',
                'cidade': 'São Paulo',
                'siglaEstado': 'SP',
                'cep': '01000-000',
                'latitude': -23.5,
                'longitude': -46.6,
              },
              'comprovante': 'comprovante-assinado',
              'atribuicao': 'Google Maps',
            },
          };
          return http.Response.bytes(
            utf8.encode(jsonEncode({'data': data})),
            200,
            headers: {'content-type': 'application/json; charset=utf-8'},
          );
        }),
      );
      final repo = ApiLocalRepository(api);
      const sessao = '0f8fad5b-d9cb-469f-a165-70867728950e';
      const origem = Coordenadas(-23.55, -46.63);

      final sugestoes = await repo.sugestoes(
        'arena',
        sessao: sessao,
        origem: origem,
      );
      expect(sugestoes.single.nome, 'Arena');
      expect(pedidos.last.queryParameters, {
        'texto': 'arena',
        'sessao': sessao,
        'lat': '-23.550000',
        'lng': '-46.630000',
      });

      final pesquisa = await repo.pesquisar('moema');
      expect(pesquisa.regiao, 'Moema, São Paulo/SP');
      expect(pedidos.last.queryParameters, {'texto': 'moema'});

      await repo.proximos(origem);
      expect(pedidos.last.path, '/api/locais/proximos');

      final escolhido = await repo.detalhes(
        'ChIJteste_arena_0001',
        sessao: sessao,
      );
      expect(pedidos.last.path, '/api/locais/detalhes/ChIJteste_arena_0001');
      expect(pedidos.last.queryParameters, {'sessao': sessao});
      expect(escolhido.comprovante, 'comprovante-assinado');
      expect(escolhido.local.cep, '01000-000');

      await repo.detalhes('ChIJteste_arena_0001');
      expect(pedidos.last.queryParameters, isEmpty);
      // A chave do Google nunca passa pelo app.
      expect(pedidos.any((u) => u.toString().contains('key')), isFalse);
    });

    test('erro do Google chega com o código da API', () async {
      final api = ApiClient(
        baseUrl: 'http://api.teste/api',
        client: MockClient(
          (_) async => http.Response.bytes(
            utf8.encode(
              jsonEncode({
                'error': {
                  'code': 'GOOGLE_PLACES_DESATIVADO',
                  'message':
                      'A pesquisa de estabelecimentos do Google ainda não está configurada.',
                },
              }),
            ),
            503,
            headers: {'content-type': 'application/json; charset=utf-8'},
          ),
        ),
      );
      await expectLater(
        ApiLocalRepository(api).pesquisar('arena'),
        throwsA(
          isA<ApiException>()
              .having((e) => e.code, 'code', 'GOOGLE_PLACES_DESATIVADO')
              .having((e) => e.statusCode, 'status', 503),
        ),
      );
    });
  });

  group('Modo demonstração', () {
    test(
      'publica só com estabelecimento; edição sem troca mantém o local',
      () async {
        final repos = criarRepositoriosDemo();
        await expectLater(
          repos.anuncios.criar(_rascunho()),
          throwsA(isA<StateError>()),
        );

        final achados = await repos.locais.sugestoes('quadra', sessao: 's');
        expect(achados.single.nome, contains('Demonstração'));
        final escolhido = await repos.locais.detalhes(achados.single.placeId);
        final criado = await repos.anuncios.criar(_rascunho(local: escolhido));
        expect(criado.googlePlaceId, escolhido.local.placeId);
        expect(criado.cidade, escolhido.local.cidade);
        expect(criado.cep, escolhido.local.cep);
        expect(criado.latitude, escolhido.local.latitude);

        final editado = await repos.anuncios.atualizar(criado.id, _rascunho());
        expect(editado.googlePlaceId, criado.googlePlaceId);
        expect(editado.nomeLocal, criado.nomeLocal);
        expect(editado.latitude, criado.latitude);

        final perto = await repos.locais.proximos(
          const Coordenadas(-23.589, -46.6345),
        );
        expect(perto.first.distanciaMetros, 0);
      },
    );
  });
}
