import '../core/formatters.dart';
import 'local_esportivo.dart';
import 'referencia.dart';
import 'time.dart';

enum StatusAnuncio {
  ativo('ativo', 'Ativo'),
  pausado('pausado', 'Pausado'),

  /// Partida confirmada: o anúncio não aceita novas solicitações. Se a
  /// partida for cancelada antes do início, a API reabre o anúncio (ativo).
  encerrado('encerrado', 'Encerrado'),
  expirado('expirado', 'Expirado');

  const StatusAnuncio(this.codigo, this.rotulo);
  final String codigo, rotulo;

  static StatusAnuncio deCodigo(String? c) =>
      values.firstWhere((s) => s.codigo == c, orElse: () => ativo);
}

/// Anúncio publicado por um time procurando adversário.
class AnuncioPartida {
  const AnuncioPartida({
    required this.id,
    required this.time,
    required this.modalidade,
    this.categoriaEtaria,
    this.nivelTecnico,
    this.mandoCampo,
    this.quantidadeJogadores,
    required this.dataHoraInicio,
    this.duracaoMinutos,
    required this.cidade,
    required this.siglaEstado,
    this.bairro,
    required this.nomeLocal,
    this.endereco,
    this.cep,
    this.latitude,
    this.longitude,
    this.googlePlaceId,
    this.valorAluguelPorTime,
    this.descricao,
    this.status = StatusAnuncio.ativo,
    this.totalSolicitacoes = 0,
    this.totalSolicitacoesRecebidas = 0,
    this.totalSolicitacoesAceitas = 0,
    this.idPartidaAtiva,
    this.totalPartidasCanceladas = 0,
    this.distanciaKm,
  });

  final String id;
  final ResumoTime time;
  final ItemReferencia modalidade;

  /// Só em anúncios antigos: o formulário atual não pede categoria, mando,
  /// quantidade nem bairro.
  final ItemReferencia? categoriaEtaria, nivelTecnico, mandoCampo;
  final int? quantidadeJogadores;
  final DateTime dataHoraInicio;

  /// Duração prevista, em minutos (anúncios antigos não têm).
  final int? duracaoMinutos;
  final String cidade, siglaEstado;
  final String? bairro;
  final String nomeLocal;
  final String? endereco, cep;

  /// Coordenadas do estabelecimento (Google Places). Nulas em anúncios
  /// antigos e depois do prazo de retenção (a API apaga após 30 dias).
  final double? latitude, longitude;

  /// Place ID do estabelecimento; nulo só em anúncios antigos, anteriores à
  /// pesquisa no Google (continuam válidos e visíveis).
  final String? googlePlaceId;
  final double? valorAluguelPorTime;
  final String? descricao;
  final StatusAnuncio status;

  /// Calculado pela API: solicitações pendentes (aguardando o aceite).
  final int totalSolicitacoes;

  /// Todas as solicitações que o anúncio já recebeu e as aceitas (uma por
  /// partida confirmada, inclusive as que depois foram canceladas).
  final int totalSolicitacoesRecebidas, totalSolicitacoesAceitas;

  /// Partida confirmada ou realizada deste anúncio; nulo se não houver.
  final String? idPartidaAtiva;

  /// Partidas deste anúncio que foram canceladas (histórico).
  final int totalPartidasCanceladas;

  /// Calculado pela API a partir da localização do usuário, quando houver.
  final double? distanciaKm;

  bool get aceitaSolicitacoes => status == StatusAnuncio.ativo;
  String get localExibicao => '$cidade, $siglaEstado';

  bool get temPartidaAtiva => idPartidaAtiva != null;

  LocalDaPartida get localDaPartida => LocalDaPartida(
    nome: nomeLocal,
    endereco: endereco,
    bairro: bairro,
    cidade: cidade,
    siglaEstado: siglaEstado,
    cep: cep,
    latitude: latitude,
    longitude: longitude,
    googlePlaceId: googlePlaceId,
  );

  /// Mesmas regras do banco: só ativo ou pausado pode ser editado e
  /// pausado/reativado; encerrado e expirado ficam congelados.
  bool get podeEditar =>
      status == StatusAnuncio.ativo || status == StatusAnuncio.pausado;

  /// Excluir só é bloqueado enquanto houver partida ativa.
  bool get podeExcluir => idPartidaAtiva == null;

  AnuncioPartida copyWith({
    StatusAnuncio? status,
    int? totalSolicitacoes,
    int? totalSolicitacoesRecebidas,
    int? totalSolicitacoesAceitas,
    String? Function()? idPartidaAtiva,
    int? totalPartidasCanceladas,
  }) => AnuncioPartida(
    id: id,
    time: time,
    modalidade: modalidade,
    categoriaEtaria: categoriaEtaria,
    nivelTecnico: nivelTecnico,
    mandoCampo: mandoCampo,
    quantidadeJogadores: quantidadeJogadores,
    dataHoraInicio: dataHoraInicio,
    duracaoMinutos: duracaoMinutos,
    cidade: cidade,
    siglaEstado: siglaEstado,
    bairro: bairro,
    nomeLocal: nomeLocal,
    endereco: endereco,
    cep: cep,
    latitude: latitude,
    longitude: longitude,
    googlePlaceId: googlePlaceId,
    valorAluguelPorTime: valorAluguelPorTime,
    descricao: descricao,
    status: status ?? this.status,
    totalSolicitacoes: totalSolicitacoes ?? this.totalSolicitacoes,
    totalSolicitacoesRecebidas:
        totalSolicitacoesRecebidas ?? this.totalSolicitacoesRecebidas,
    totalSolicitacoesAceitas:
        totalSolicitacoesAceitas ?? this.totalSolicitacoesAceitas,
    idPartidaAtiva: idPartidaAtiva == null
        ? this.idPartidaAtiva
        : idPartidaAtiva(),
    totalPartidasCanceladas:
        totalPartidasCanceladas ?? this.totalPartidasCanceladas,
    distanciaKm: distanciaKm,
  );

  factory AnuncioPartida.fromJson(Map<String, dynamic> json) => AnuncioPartida(
    id: json['idAnuncio'] as String,
    time: ResumoTime.fromJson(json['time'] as Map<String, dynamic>),
    modalidade: ItemReferencia.fromJson(
      json['modalidade'] as Map<String, dynamic>,
    ),
    categoriaEtaria: itemOuNulo(json['categoriaEtaria']),
    nivelTecnico: itemOuNulo(json['nivelTecnico']),
    mandoCampo: itemOuNulo(json['mandoCampo']),
    quantidadeJogadores: (json['quantidadeJogadores'] as num?)?.toInt(),
    dataHoraInicio: horarioDaPartida(json),
    duracaoMinutos: (json['duracaoMinutos'] as num?)?.toInt(),
    cidade: json['cidade'] as String,
    siglaEstado: json['siglaEstado'] as String,
    bairro: json['bairro'] as String?,
    nomeLocal: json['nomeLocal'] as String,
    endereco: json['endereco'] as String?,
    cep: json['cep'] as String?,
    latitude: numeroOuNulo(json['latitude']),
    longitude: numeroOuNulo(json['longitude']),
    googlePlaceId: json['googlePlaceId'] as String?,
    valorAluguelPorTime: numeroOuNulo(json['valorAluguelPorTime']),
    descricao: json['descricao'] as String?,
    status: StatusAnuncio.deCodigo(json['status'] as String?),
    totalSolicitacoes: (json['totalSolicitacoes'] as num?)?.toInt() ?? 0,
    totalSolicitacoesRecebidas:
        (json['totalSolicitacoesRecebidas'] as num?)?.toInt() ?? 0,
    totalSolicitacoesAceitas:
        (json['totalSolicitacoesAceitas'] as num?)?.toInt() ?? 0,
    idPartidaAtiva: json['idPartidaAtiva'] as String?,
    totalPartidasCanceladas:
        (json['totalPartidasCanceladas'] as num?)?.toInt() ?? 0,
    distanciaKm: numeroOuNulo(json['distanciaKm']),
  );
}

/// Dados do formulário "Anunciar jogo" (`POST /anuncios`, `PUT /anuncios/:id`).
class RascunhoAnuncio {
  const RascunhoAnuncio({
    required this.idModalidade,
    required this.idNivelTecnico,
    required this.dataHoraInicio,
    required this.duracaoMinutos,
    this.local,
    this.valorAluguelPorTime,
    this.descricao,
    this.idCategoriaEtaria,
    this.idMandoCampo,
    this.quantidadeJogadores,
  });

  final int idModalidade, idNivelTecnico;
  final DateTime dataHoraInicio;
  final int duracaoMinutos;

  /// Estabelecimento escolhido na pesquisa do Google Places. Obrigatório ao
  /// publicar; nulo ao editar sem trocar o local (a API mantém o atual).
  /// O local nunca é enviado como texto: só o comprovante da API.
  final LocalSelecionado? local;
  final double? valorAluguelPorTime;
  final String? descricao;

  /// Fora do formulário atual. Só repassados ao editar um anúncio antigo,
  /// para não apagar o que ele já tinha.
  final int? idCategoriaEtaria, idMandoCampo, quantidadeJogadores;

  Map<String, dynamic> toJson() => {
    'idModalidade': idModalidade,
    'idNivelTecnico': idNivelTecnico,
    // Horário local da partida; a API converte pelo fuso da UF do anúncio.
    'dataHoraLocal': Formatos.dataHoraLocal(dataHoraInicio),
    'duracaoMinutos': duracaoMinutos,
    if (local != null) 'comprovanteLocal': local!.comprovante,
    'valorAluguelPorTime': valorAluguelPorTime,
    'descricao': descricao,
    'idCategoriaEtaria': idCategoriaEtaria,
    'idMandoCampo': idMandoCampo,
    'quantidadeJogadores': quantidadeJogadores,
  };
}

/// Filtros da busca (`GET /anuncios`).
class FiltroAnuncios {
  const FiltroAnuncios({
    this.texto,
    this.idModalidade,
    this.idCategoriaEtaria,
    this.idNivelTecnico,
    this.data,
    this.siglaEstado,
    this.cidade,
    this.horario,
    this.pertoDoMeuTime = false,
  });

  /// "Jogos perto de você": a API usa a cidade e a UF do time autenticado
  /// (lidas no banco) e ignora [cidade] e [siglaEstado].
  final bool pertoDoMeuTime;
  final String? texto;
  final int? idModalidade, idCategoriaEtaria, idNivelTecnico;
  final DateTime? data;
  final String? siglaEstado, cidade;

  /// Partidas a partir deste horário (HH:mm), no fuso do aparelho.
  final String? horario;

  Map<String, Object?> toQuery() => {
    'texto': texto,
    'idModalidade': idModalidade,
    'idCategoriaEtaria': idCategoriaEtaria,
    'idNivelTecnico': idNivelTecnico,
    'data': data == null
        ? null
        : '${data!.year}-${data!.month.toString().padLeft(2, '0')}-${data!.day.toString().padLeft(2, '0')}',
    'siglaEstado': siglaEstado,
    'cidade': cidade,
    // Data e horário são os locais da partida (UF do anúncio), não os do
    // aparelho: a API compara com o horário local de cada anúncio.
    'horario': horario,
    'pertoDoMeuTime': pertoDoMeuTime ? 'true' : null,
  };
}
