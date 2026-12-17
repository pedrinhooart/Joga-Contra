import 'dart:math' as math;

import 'referencia.dart';

/// Ponto geográfico (localização do aparelho ou de um estabelecimento).
class Coordenadas {
  const Coordenadas(this.latitude, this.longitude);
  final double latitude, longitude;

  Map<String, Object> toQuery() => {
    'lat': latitude.toStringAsFixed(6),
    'lng': longitude.toStringAsFixed(6),
  };
}

/// Distância em linha reta (fórmula de Haversine), em metros.
int distanciaMetros(Coordenadas a, Coordenadas b) {
  const raioTerra = 6371000.0;
  double rad(double g) => g * math.pi / 180;
  final dLat = rad(b.latitude - a.latitude);
  final dLng = rad(b.longitude - a.longitude);
  final h =
      math.pow(math.sin(dLat / 2), 2) +
      math.cos(rad(a.latitude)) *
          math.cos(rad(b.latitude)) *
          math.pow(math.sin(dLng / 2), 2);
  return (2 * raioTerra * math.asin(math.min(1, math.sqrt(h)))).round();
}

/// Estabelecimento numa lista de resultados do Google Places (sugestões,
/// pesquisa ou "perto de mim"). Só vira local da partida depois de conferido
/// pelos detalhes ([LocalSelecionado]).
class ResultadoLocal {
  const ResultadoLocal({
    required this.placeId,
    required this.nome,
    this.enderecoResumido,
    this.cidade,
    this.siglaEstado,
    this.distanciaMetros,
    this.esportivo = false,
  });

  final String placeId, nome;
  final String? enderecoResumido, cidade, siglaEstado;
  final int? distanciaMetros;

  /// Tipo esportivo no Google (quadra, campo, complexo, clube…).
  final bool esportivo;

  String? get cidadeUf =>
      cidade == null || siglaEstado == null ? null : '$cidade/$siglaEstado';

  factory ResultadoLocal.fromJson(Map<String, dynamic> json) => ResultadoLocal(
    placeId: json['placeId'] as String,
    nome: json['nome'] as String,
    enderecoResumido: json['enderecoResumido'] as String?,
    cidade: json['cidade'] as String?,
    siglaEstado: json['siglaEstado'] as String?,
    distanciaMetros: (json['distanciaMetros'] as num?)?.round(),
    esportivo: json['esportivo'] as bool? ?? false,
  );
}

/// Resultado da pesquisa por texto. [regiao] vem preenchida quando o texto era
/// uma cidade, bairro ou endereço: a lista traz os estabelecimentos dali.
class PesquisaLocais {
  const PesquisaLocais(this.resultados, {this.regiao, this.atribuicao});
  final List<ResultadoLocal> resultados;
  final String? regiao, atribuicao;
}

/// Estabelecimento conferido pelo Google Places (Place Details).
class LocalGoogle {
  const LocalGoogle({
    required this.placeId,
    required this.nome,
    required this.endereco,
    this.enderecoResumido,
    this.bairro,
    required this.cidade,
    required this.siglaEstado,
    this.cep,
    required this.latitude,
    required this.longitude,
  });

  final String placeId, nome, endereco;
  final String? enderecoResumido, bairro, cep;
  final String cidade, siglaEstado;
  final double latitude, longitude;

  String get cidadeUf => '$cidade/$siglaEstado';

  LocalDaPartida get localDaPartida => LocalDaPartida(
    nome: nome,
    endereco: endereco,
    enderecoResumido: enderecoResumido,
    bairro: bairro,
    cidade: cidade,
    siglaEstado: siglaEstado,
    cep: cep,
    latitude: latitude,
    longitude: longitude,
    googlePlaceId: placeId,
  );

  factory LocalGoogle.fromJson(Map<String, dynamic> json) => LocalGoogle(
    placeId: json['placeId'] as String,
    nome: json['nome'] as String,
    endereco: json['endereco'] as String,
    enderecoResumido: json['enderecoResumido'] as String?,
    bairro: json['bairro'] as String?,
    cidade: json['cidade'] as String,
    siglaEstado: json['siglaEstado'] as String,
    cep: json['cep'] as String?,
    latitude: numeroOuNulo(json['latitude'])!,
    longitude: numeroOuNulo(json['longitude'])!,
  );
}

/// Local escolhido e confirmado pelo capitão, com o comprovante que a API
/// exige para publicar o anúncio (o local nunca é digitado no aparelho).
class LocalSelecionado {
  const LocalSelecionado(this.local, this.comprovante);
  final LocalGoogle local;
  final String comprovante;
}

/// Local gravado no anúncio ou na partida, como é exibido nas telas. Vem do
/// MySQL (nunca de uma nova consulta ao Google). Anúncios antigos não têm
/// [googlePlaceId]; as coordenadas somem após o prazo de retenção.
class LocalDaPartida {
  const LocalDaPartida({
    required this.nome,
    this.endereco,
    this.enderecoResumido,
    this.bairro,
    required this.cidade,
    required this.siglaEstado,
    this.cep,
    this.latitude,
    this.longitude,
    this.googlePlaceId,
  });

  final String nome, cidade, siglaEstado;
  final String? endereco, enderecoResumido, bairro, cep, googlePlaceId;
  final double? latitude, longitude;

  String get cidadeUf => '$cidade/$siglaEstado';

  /// Endereço curto para cartões e listas: o resumo do Google ou o começo
  /// do endereço completo (até a cidade).
  String? get enderecoCurto {
    if (enderecoResumido case final r? when r.trim().isNotEmpty) return r;
    final e = endereco?.trim();
    if (e == null || e.isEmpty) return null;
    final partes = e.split(' - ');
    return partes.length > 1 ? partes.first.trim() : e;
  }

  Coordenadas? get coordenadas => latitude == null || longitude == null
      ? null
      : Coordenadas(latitude!, longitude!);

  bool get doGoogle => googlePlaceId != null;
}
