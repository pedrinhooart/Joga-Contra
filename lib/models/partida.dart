import 'local_esportivo.dart';
import 'referencia.dart';
import 'time.dart';

enum StatusPartida {
  confirmada('confirmada', 'Confirmado'),

  /// Encerrada automaticamente em início + duração.
  realizada('realizada', 'Concluído'),
  cancelada('cancelada', 'Cancelado');

  const StatusPartida(this.codigo, this.rotulo);
  final String codigo, rotulo;

  static StatusPartida deCodigo(String? c) =>
      values.firstWhere((s) => s.codigo == c, orElse: () => confirmada);
}

/// Partida confirmada pelos dois times. Guarda cópia dos dados combinados
/// para que edições posteriores no anúncio não alterem o histórico.
class Partida {
  const Partida({
    required this.id,
    this.idAnuncio,
    required this.idSolicitacao,
    required this.timeAnunciante,
    required this.timeAdversario,
    required this.modalidade,
    required this.dataHoraInicio,
    required this.nomeLocal,
    this.endereco,
    required this.cidade,
    required this.siglaEstado,
    this.cep,
    this.latitude,
    this.longitude,
    this.googlePlaceId,
    required this.status,
    this.golsAnunciante,
    this.golsAdversario,
    this.avaliadaPeloMeuTime = false,
    this.duracaoMinutos,
    this.dataHoraFim,
    this.dataRealizacao,
    bool? avaliacaoPendente,
    this.minhaAvaliacao,
  }) : avaliacaoPendente =
           avaliacaoPendente ??
           (status == StatusPartida.realizada && !avaliadaPeloMeuTime);

  final String id;
  final String? idAnuncio;
  final String idSolicitacao;
  final ResumoTime timeAnunciante, timeAdversario;
  final ItemReferencia modalidade;
  final DateTime dataHoraInicio;
  final String nomeLocal;
  final String? endereco, cep;
  final String cidade, siglaEstado;

  /// Copiados do anúncio na confirmação. Coordenadas nulas em partidas
  /// antigas e depois do prazo de retenção do Google (30 dias).
  final double? latitude, longitude;
  final String? googlePlaceId;
  final StatusPartida status;

  /// Placar opcional (exibido no histórico do perfil). Decisão pendente.
  final int? golsAnunciante, golsAdversario;
  final bool avaliadaPeloMeuTime;

  /// Duração combinada; nula nas partidas antigas, sem duração cadastrada.
  final int? duracaoMinutos;

  /// Fim previsto (início + duração), no horário local da partida.
  final DateTime? dataHoraFim;

  /// Quando a partida foi concluída (encerramento automático).
  final DateTime? dataRealizacao;

  /// Concluída e ainda sem a avaliação do meu time.
  final bool avaliacaoPendente;
  final MinhaAvaliacao? minhaAvaliacao;

  bool get concluida => status == StatusPartida.realizada;

  LocalDaPartida get localDaPartida => LocalDaPartida(
    nome: nomeLocal,
    endereco: endereco,
    cidade: cidade,
    siglaEstado: siglaEstado,
    cep: cep,
    latitude: latitude,
    longitude: longitude,
    googlePlaceId: googlePlaceId,
  );

  ResumoTime adversarioDe(String idMeuTime) =>
      timeAnunciante.id == idMeuTime ? timeAdversario : timeAnunciante;

  /// "2 × 1" do ponto de vista do meu time, ou "– × –" sem placar.
  String placarPara(String idMeuTime) {
    if (golsAnunciante == null || golsAdversario == null) return '– × –';
    final meu = timeAnunciante.id == idMeuTime;
    return meu
        ? '$golsAnunciante × $golsAdversario'
        : '$golsAdversario × $golsAnunciante';
  }

  Partida copyWith({
    StatusPartida? status,
    bool? avaliadaPeloMeuTime,
    DateTime? dataRealizacao,
    MinhaAvaliacao? minhaAvaliacao,
  }) {
    final novoStatus = status ?? this.status;
    final avaliada = avaliadaPeloMeuTime ?? this.avaliadaPeloMeuTime;
    return Partida(
      id: id,
      idAnuncio: idAnuncio,
      idSolicitacao: idSolicitacao,
      timeAnunciante: timeAnunciante,
      timeAdversario: timeAdversario,
      modalidade: modalidade,
      dataHoraInicio: dataHoraInicio,
      nomeLocal: nomeLocal,
      endereco: endereco,
      cidade: cidade,
      siglaEstado: siglaEstado,
      cep: cep,
      latitude: latitude,
      longitude: longitude,
      googlePlaceId: googlePlaceId,
      status: novoStatus,
      golsAnunciante: golsAnunciante,
      golsAdversario: golsAdversario,
      avaliadaPeloMeuTime: avaliada,
      duracaoMinutos: duracaoMinutos,
      dataHoraFim: dataHoraFim,
      dataRealizacao: dataRealizacao ?? this.dataRealizacao,
      minhaAvaliacao: minhaAvaliacao ?? this.minhaAvaliacao,
    );
  }

  factory Partida.fromJson(Map<String, dynamic> json) => Partida(
    id: json['idPartida'] as String,
    idAnuncio: json['idAnuncio'] as String?,
    idSolicitacao: json['idSolicitacao'] as String,
    timeAnunciante: ResumoTime.fromJson(
      json['timeAnunciante'] as Map<String, dynamic>,
    ),
    timeAdversario: ResumoTime.fromJson(
      json['timeAdversario'] as Map<String, dynamic>,
    ),
    modalidade: ItemReferencia.fromJson(
      json['modalidade'] as Map<String, dynamic>,
    ),
    dataHoraInicio: horarioDaPartida(json),
    nomeLocal: json['nomeLocal'] as String,
    endereco: json['endereco'] as String?,
    cidade: json['cidade'] as String,
    siglaEstado: json['siglaEstado'] as String,
    cep: json['cep'] as String?,
    latitude: numeroOuNulo(json['latitude']),
    longitude: numeroOuNulo(json['longitude']),
    googlePlaceId: json['googlePlaceId'] as String?,
    status: StatusPartida.deCodigo(json['status'] as String?),
    golsAnunciante: (json['golsAnunciante'] as num?)?.toInt(),
    golsAdversario: (json['golsAdversario'] as num?)?.toInt(),
    avaliadaPeloMeuTime: json['avaliadaPeloMeuTime'] as bool? ?? false,
    duracaoMinutos: (json['duracaoMinutos'] as num?)?.toInt(),
    dataHoraFim: switch ((
      json['dataHoraFimLocal'],
      json['dataHoraFimPrevista'],
    )) {
      (final String local, _) when local.isNotEmpty => DateTime.parse(local),
      (_, final String utc) => DateTime.parse(utc).toLocal(),
      _ => null,
    },
    dataRealizacao: switch (json['dataRealizacao']) {
      final String d => DateTime.parse(d).toLocal(),
      _ => null,
    },
    avaliacaoPendente: json['avaliacaoPendente'] as bool?,
    minhaAvaliacao: switch (json['minhaAvaliacao']) {
      final Map<String, dynamic> m => MinhaAvaliacao.fromJson(m),
      _ => null,
    },
  );
}

/// A avaliação que o meu time deu ao adversário nesta partida.
class MinhaAvaliacao {
  const MinhaAvaliacao({this.nota, this.comentario});

  /// 1 a 5 (nas avaliações antigas, média dos critérios; pode ser decimal).
  final double? nota;
  final String? comentario;

  factory MinhaAvaliacao.fromJson(Map<String, dynamic> json) => MinhaAvaliacao(
    nota: numeroOuNulo(json['nota']),
    comentario: json['comentario'] as String?,
  );
}

/// Resultado de `PATCH /partidas/:id/cancelar`.
class CancelamentoPartida {
  const CancelamentoPartida({
    required this.partida,
    this.anuncioReaberto = false,
  });
  final Partida partida;

  /// A partida foi cancelada antes do início e o anúncio voltou a aceitar
  /// desafios de outros times.
  final bool anuncioReaberto;
}

/// Avaliação da equipe adversária, enviada após a partida concluída.
class NovaAvaliacao {
  const NovaAvaliacao({
    required this.idPartida,
    required this.nota,
    this.comentario,
  });
  final String idPartida;

  /// 1 a 5 estrelas.
  final int nota;
  final String? comentario;

  /// Limite do comentário (o mesmo da API).
  static const limiteComentario = 500;

  /// O que cada nota significa, de 1 a 5 estrelas.
  static const escala = [
    'Experiência muito ruim',
    'Experiência ruim',
    'Experiência regular',
    'Boa experiência',
    'Excelente experiência',
  ];

  static String descricao(int nota) => escala[nota.clamp(1, 5) - 1];

  Map<String, dynamic> toJson() => {'nota': nota, 'comentario': comentario};
}

/// Avaliação recebida por um time (exibida no perfil).
class AvaliacaoRecebida {
  const AvaliacaoRecebida({
    required this.notaMedia,
    this.comentario,
    required this.timeAvaliador,
    required this.dataAvaliacao,
  });
  final double notaMedia;
  final String? comentario;
  final ResumoTime timeAvaliador;
  final DateTime dataAvaliacao;

  factory AvaliacaoRecebida.fromJson(Map<String, dynamic> json) =>
      AvaliacaoRecebida(
        notaMedia: numeroOuNulo(json['nota'] ?? json['notaMedia']) ?? 0,
        comentario: json['comentario'] as String?,
        timeAvaliador: ResumoTime.fromJson(
          json['timeAvaliador'] as Map<String, dynamic>,
        ),
        dataAvaliacao: DateTime.parse(
          json['dataAvaliacao'] as String,
        ).toLocal(),
      );
}
