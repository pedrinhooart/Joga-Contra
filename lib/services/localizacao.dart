import 'package:geolocator/geolocator.dart';

import '../models/local_esportivo.dart';

/// Por que a localização não veio. A pesquisa de locais continua funcionando
/// sem ela (por nome ou endereço): o GPS nunca é obrigatório.
enum FalhaLocalizacao {
  servicoDesligado(
    'A localização do aparelho está desligada. Ative-a ou pesquise pelo '
    'nome ou endereço do estabelecimento.',
  ),
  negada(
    'Sem permissão de localização. Pesquise pelo nome ou endereço do '
    'estabelecimento ou permita o acesso para ver os locais próximos.',
  ),
  negadaPermanentemente(
    'A permissão de localização foi negada. Para ver os locais próximos, '
    'libere o acesso nas configurações do aplicativo ou pesquise pelo '
    'nome ou endereço.',
  ),
  indisponivel(
    'Não foi possível obter sua localização agora. Tente de novo ou '
    'pesquise pelo nome ou endereço.',
  );

  const FalhaLocalizacao(this.mensagem);
  final String mensagem;
}

class LocalizacaoException implements Exception {
  const LocalizacaoException(this.falha);
  final FalhaLocalizacao falha;

  @override
  String toString() => falha.mensagem;
}

/// Localização do aparelho, pedida só quando o capitão toca em "Usar minha
/// localização". Interface para os testes trocarem o GPS por um simulado.
abstract interface class ServicoLocalizacao {
  /// Posição atual; lança [LocalizacaoException] quando não houver.
  Future<Coordenadas> atual();

  /// Abre as configurações de localização do aparelho.
  Future<bool> abrirConfiguracoesLocalizacao();

  /// Abre as configurações do aplicativo (permissão negada de vez).
  Future<bool> abrirConfiguracoesApp();
}

class LocalizacaoGeolocator implements ServicoLocalizacao {
  const LocalizacaoGeolocator();

  @override
  Future<Coordenadas> atual() async {
    try {
      if (!await Geolocator.isLocationServiceEnabled()) {
        throw const LocalizacaoException(FalhaLocalizacao.servicoDesligado);
      }
      var permissao = await Geolocator.checkPermission();
      if (permissao == LocationPermission.denied) {
        permissao = await Geolocator.requestPermission();
      }
      switch (permissao) {
        case LocationPermission.denied:
          throw const LocalizacaoException(FalhaLocalizacao.negada);
        case LocationPermission.deniedForever:
          throw const LocalizacaoException(
            FalhaLocalizacao.negadaPermanentemente,
          );
        case LocationPermission.whileInUse ||
            LocationPermission.always ||
            LocationPermission.unableToDetermine:
          break;
      }
      // Precisão média basta para "locais próximos" e responde mais rápido.
      final posicao = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.medium,
          timeLimit: Duration(seconds: 15),
        ),
      );
      return Coordenadas(posicao.latitude, posicao.longitude);
    } on LocalizacaoException {
      rethrow;
    } on LocationServiceDisabledException {
      throw const LocalizacaoException(FalhaLocalizacao.servicoDesligado);
    } on PermissionDeniedException {
      throw const LocalizacaoException(FalhaLocalizacao.negada);
    } catch (_) {
      throw const LocalizacaoException(FalhaLocalizacao.indisponivel);
    }
  }

  @override
  Future<bool> abrirConfiguracoesLocalizacao() =>
      Geolocator.openLocationSettings();

  @override
  Future<bool> abrirConfiguracoesApp() => Geolocator.openAppSettings();
}
