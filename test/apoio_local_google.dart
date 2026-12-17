import 'package:joga_contra/models/local_esportivo.dart';
import 'package:joga_contra/repositories/contratos.dart';

/// Testes com a API de verdade que publicam anúncios: o local precisa vir do
/// Google Places pela própria API (o comprovante é assinado no servidor, não
/// há como simular no app). Informe o Place ID de um estabelecimento
/// esportivo real com `--dart-define=PLACE_ID_TESTE=...` e configure
/// `GOOGLE_PLACES_API_KEY` na API; sem isso, esses testes são pulados.
const placeIdTeste = String.fromEnvironment('PLACE_ID_TESTE');

/// Motivo do `skip` quando não há Place ID de teste (nulo: roda).
const String? semLocalGoogle = placeIdTeste == ''
    ? 'defina PLACE_ID_TESTE (e GOOGLE_PLACES_API_KEY na API)'
    : null;

/// Estabelecimento conferido pela API, com o comprovante para publicar.
Future<LocalSelecionado> localGoogleTeste(Repositorios repos) =>
    repos.locais.detalhes(placeIdTeste);
