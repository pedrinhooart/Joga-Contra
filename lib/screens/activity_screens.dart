import 'dart:async';
import 'package:flutter/material.dart';
import '../core/formatters.dart';
import '../core/uuid.dart';
import '../models/anuncio_partida.dart';
import '../models/local_esportivo.dart';
import '../models/partida.dart';
import '../models/referencia.dart';
import '../models/solicitacao_confronto.dart';
import '../models/time.dart';
import '../repositories/contratos.dart';
import '../services/municipios.dart';
import '../state/app_state.dart';
import '../theme/app_theme.dart';
import '../widgets/campo_cidade.dart';
import '../widgets/campo_local.dart';
import '../widgets/campos_data_hora.dart';
import '../widgets/carregador.dart';
import '../widgets/cartoes_jogo.dart';
import '../widgets/common.dart';

class CreateGameScreen extends StatefulWidget {
  const CreateGameScreen({super.key, required this.onSalvar, this.editando});
  final Future<void> Function(RascunhoAnuncio dados) onSalvar;
  final AnuncioPartida? editando;
  @override
  State<CreateGameScreen> createState() => _CreateGameScreenState();
}

class _CreateGameScreenState extends State<CreateGameScreen> {
  final form = GlobalKey<FormState>();
  late final AnuncioPartida? e = widget.editando;

  // Data e horário são escolhidos no calendário e no relógio; os campos só
  // mostram o resultado (DD/MM/AAAA e HH:mm).
  late DateTime? dia = e == null
      ? null
      : DateUtils.dateOnly(e!.dataHoraInicio.toLocal());
  late TimeOfDay? horario = e == null
      ? null
      : TimeOfDay.fromDateTime(e!.dataHoraInicio.toLocal());
  late final cidade = TextEditingController(text: e?.cidade ?? '');
  late final local = TextEditingController(text: e?.nomeLocal ?? '');
  late final taxa = TextEditingController(
    text: e?.valorAluguelPorTime == null
        ? ''
        : Formatos.decimal(e!.valorAluguelPorTime!, casas: 2),
  );
  late final observacoes = TextEditingController(text: e?.descricao ?? '');
  int? modalidade, nivel, duracao;
  String? siglaEstado;

  /// Endereço e coordenadas do local escolhido nas sugestões.
  late String? endereco = e?.endereco;
  late double? latitude = e?.latitude, longitude = e?.longitude;
  bool salvando = false;
  bool _iniciado = false;

  static const _duracoes = [30, 60, 90, 120, 150, 180];
  static const _outraDuracao = -1;
  int _versaoDuracao = 0;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_iniciado) return;
    _iniciado = true;
    final time = AppScope.of(context).time!;
    // O cadastro não pede esses dados: sem eles no time, o capitão escolhe
    // os do jogo (nada pré-marcado por engano). Times antigos mantêm o padrão.
    modalidade = e?.modalidade.id ?? time.modalidades.firstOrNull?.id;
    nivel = e?.nivelTecnico?.id ?? time.nivelTecnico?.id;
    duracao = e?.duracaoMinutos;
    siglaEstado = e?.siglaEstado ?? time.siglaEstado;
    if (cidade.text.isEmpty) cidade.text = time.cidade;
    cidade.addListener(_cidadeMudou);
  }

  @override
  void dispose() {
    for (final c in [cidade, local, taxa, observacoes]) {
      c.dispose();
    }
    super.dispose();
  }

  /// Nome oficial da cidade digitada/escolhida, ou nulo se ainda não é válida.
  String? get _cidadeOficial => siglaEstado == null
      ? null
      : Municipios.carregado?.oficial(siglaEstado!, cidade.text);

  String? _ultimaCidade;
  void _cidadeMudou() {
    final atual = _cidadeOficial;
    if (atual == _ultimaCidade) return;
    _ultimaCidade = atual;
    setState(() {}); // atualiza as sugestões de locais
  }

  void _localEscolhido(LocalEsportivo? l) {
    endereco = l?.endereco;
    latitude = l?.latitude;
    longitude = l?.longitude;
  }

  DateTime? get _inicio => dia == null || horario == null
      ? null
      : DateTime(
          dia!.year,
          dia!.month,
          dia!.day,
          horario!.hour,
          horario!.minute,
        );

  /// Duração fora da lista: horas e minutos, de 15 min a 10 h.
  Future<void> _outraDuracaoPersonalizada() async {
    var horas = (duracao ?? 60) ~/ 60,
        minutos = ((duracao ?? 60) % 60) ~/ 15 * 15;
    final escolhida = await showDialog<int>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, atualizar) {
          final total = horas * 60 + minutos;
          final valida = total >= 15 && total <= 600;
          return AlertDialog(
            title: const Text('Duração da partida'),
            // Um embaixo do outro: cabe em telas estreitas com fonte maior.
            content: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                DropdownButtonFormField<int>(
                  initialValue: horas,
                  decoration: const InputDecoration(labelText: 'Horas'),
                  items: [
                    for (var h = 0; h <= 10; h++)
                      DropdownMenuItem(value: h, child: Text('$h h')),
                  ],
                  onChanged: (v) => atualizar(() => horas = v ?? 0),
                ),
                const SizedBox(height: 10),
                DropdownButtonFormField<int>(
                  initialValue: minutos,
                  decoration: const InputDecoration(labelText: 'Minutos'),
                  items: [
                    for (final m in [0, 15, 30, 45])
                      DropdownMenuItem(value: m, child: Text('$m min')),
                  ],
                  onChanged: (v) => atualizar(() => minutos = v ?? 0),
                ),
              ],
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('Cancelar'),
              ),
              FilledButton(
                onPressed: valida ? () => Navigator.pop(ctx, total) : null,
                child: Text(
                  valida
                      ? 'Usar ${Formatos.duracao(total)}'
                      : 'De 15 min a 10 h',
                ),
              ),
            ],
          );
        },
      ),
    );
    // Cancelou ou escolheu: o seletor volta a mostrar a duração real
    // (e não "Outra duração…").
    setState(() {
      if (escolhida != null) duracao = escolhida;
      _versaoDuracao++;
    });
  }

  DropdownButtonFormField<int> _dropdown(
    String label,
    List<ItemReferencia> itens,
    int? valor,
    ValueChanged<int?> onChanged,
  ) => DropdownButtonFormField<int>(
    initialValue: itens.any((i) => i.id == valor) ? valor : null,
    decoration: InputDecoration(labelText: label),
    items: itens
        .map((s) => DropdownMenuItem(value: s.id, child: Text(s.nome)))
        .toList(),
    onChanged: (v) => setState(() => onChanged(v)),
    validator: (v) => v == null ? 'Selecione uma opção' : null,
  );

  @override
  Widget build(BuildContext context) {
    final refs = AppScope.of(context).referencias;
    final editing = e != null;
    final opcoesDuracao = [
      ..._duracoes,
      if (duracao != null && !_duracoes.contains(duracao)) duracao!,
    ]..sort();
    return Form(
      key: form,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(18, 22, 18, 30),
        children: [
          PageTitle(
            editing ? 'Edite seu anúncio' : 'O seu time procura um rival?',
            subtitle:
                'Publique um jogo em poucos passos. Deixe o resto com a gente.',
          ),
          const _SectionTitle(
            number: '01',
            title: 'Como vai ser o jogo?',
            subtitle: 'Conte um pouco sobre a sua equipe.',
          ),
          _dropdown(
            'Modalidade',
            refs.modalidades,
            modalidade,
            (v) => modalidade = v,
          ),
          const SizedBox(height: 10),
          _dropdown(
            'Nível do time',
            refs.niveisTecnicos,
            nivel,
            (v) => nivel = v,
          ),
          const SizedBox(height: 20),
          const _SectionTitle(
            number: '02',
            title: 'Quando e onde?',
            subtitle: 'O primeiro passo para uma partida marcada.',
          ),
          CampoData(
            valor: dia,
            onChanged: (v) => setState(() => dia = v),
            validator: (_) => dia == null ? 'Escolha a data' : null,
          ),
          const SizedBox(height: 10),
          CampoHorario(
            valor: horario,
            onChanged: (v) => setState(() => horario = v),
            validator: (_) {
              if (horario == null) return 'Escolha o horário';
              final inicio = _inicio;
              if (inicio != null && !inicio.isAfter(DateTime.now())) {
                return 'Escolha um horário futuro';
              }
              return null;
            },
          ),
          const SizedBox(height: 10),
          DropdownButtonFormField<int>(
            key: ValueKey('duracao-$duracao-$_versaoDuracao'),
            initialValue: duracao,
            decoration: const InputDecoration(labelText: 'Duração da partida'),
            items: [
              for (final d in opcoesDuracao)
                DropdownMenuItem(value: d, child: Text(Formatos.duracao(d))),
              const DropdownMenuItem(
                value: _outraDuracao,
                child: Text('Outra duração…'),
              ),
            ],
            onChanged: (v) {
              if (v == _outraDuracao) {
                _outraDuracaoPersonalizada();
              } else {
                setState(() => duracao = v);
              }
            },
            validator: (v) =>
                (duracao ?? 0) <= 0 ? 'Escolha a duração da partida' : null,
          ),
          const SizedBox(height: 10),
          DropdownButtonFormField<String>(
            initialValue: siglaEstado,
            decoration: const InputDecoration(labelText: 'Estado'),
            items: refs.estados
                .map(
                  (s) => DropdownMenuItem(value: s.sigla, child: Text(s.sigla)),
                )
                .toList(),
            onChanged: (v) => setState(() {
              // Cidade e local de outro estado nunca ficam por engano.
              if (v != siglaEstado) {
                cidade.clear();
                local.clear();
                _localEscolhido(null);
              }
              siglaEstado = v;
            }),
            validator: (v) => v == null ? 'Selecione o estado' : null,
          ),
          const SizedBox(height: 10),
          CampoCidade(controller: cidade, siglaEstado: siglaEstado),
          const SizedBox(height: 10),
          CampoLocal(
            controller: local,
            siglaEstado: siglaEstado,
            cidade: _cidadeOficial,
            onLocal: _localEscolhido,
          ),
          const SizedBox(height: 10),
          TextFormField(
            controller: taxa,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: const InputDecoration(
              labelText: 'Taxa de aluguel por time (R\$)',
              hintText: '0',
            ),
            validator: (v) =>
                (v == null ||
                    v.trim().isEmpty ||
                    (double.tryParse(v.replaceAll(',', '.')) ?? -1) >= 0)
                ? null
                : 'Informe um valor válido',
          ),
          const SizedBox(height: 10),
          TextFormField(
            controller: observacoes,
            maxLines: 3,
            maxLength: 1000,
            decoration: const InputDecoration(
              labelText: 'Observações',
              hintText: 'Conte mais sobre o jogo, as regras e a estrutura.',
            ),
          ),
          const SizedBox(height: 16),
          const Row(
            children: [
              Icon(Icons.shield_outlined, size: 17, color: AppColors.green),
              SizedBox(width: 7),
              Expanded(
                child: Text(
                  'Um bom jogo começa com compromisso.',
                  style: TextStyle(color: AppColors.muted, fontSize: 11),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          ActionButton(
            salvando
                ? 'Salvando…'
                : editing
                ? 'Salvar alterações'
                : 'Publicar anúncio',
            icon: editing ? Icons.save_outlined : Icons.add,
            expand: true,
            onPressed: salvando ? null : _salvar,
          ),
        ],
      ),
    );
  }

  Future<void> _salvar() async {
    if (!form.currentState!.validate()) return;
    final taxaTexto = taxa.text.trim().replaceAll(',', '.');
    String? opcional(TextEditingController c) =>
        c.text.trim().isEmpty ? null : c.text.trim();
    setState(() => salvando = true);
    try {
      await widget.onSalvar(
        RascunhoAnuncio(
          idModalidade: modalidade!,
          idNivelTecnico: nivel!,
          dataHoraInicio: _inicio!,
          duracaoMinutos: duracao!,
          // Nome oficial do IBGE (o validador da cidade já garantiu).
          cidade: _cidadeOficial!,
          siglaEstado: siglaEstado!,
          nomeLocal: local.text.trim(),
          endereco: endereco,
          latitude: latitude,
          longitude: longitude,
          valorAluguelPorTime: taxaTexto.isEmpty
              ? null
              : double.parse(taxaTexto),
          descricao: opcional(observacoes),
          // Fora do formulário: um anúncio antigo editado mantém o que tinha.
          idCategoriaEtaria: e?.categoriaEtaria?.id,
          idMandoCampo: e?.mandoCampo?.id,
          quantidadeJogadores: e?.quantidadeJogadores,
          bairro: e?.bairro,
        ),
      );
    } finally {
      if (mounted) setState(() => salvando = false);
    }
  }
}

class _SectionTitle extends StatelessWidget {
  const _SectionTitle({
    required this.number,
    required this.title,
    required this.subtitle,
  });
  final String number, title, subtitle;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: Row(
      children: [
        Container(
          width: 29,
          height: 29,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: AppColors.forest,
            borderRadius: BorderRadius.circular(8),
          ),
          child: Text(
            number,
            style: const TextStyle(
              color: AppColors.lime,
              fontWeight: FontWeight.w800,
              fontSize: 11,
            ),
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: const TextStyle(
                  fontWeight: FontWeight.w800,
                  fontSize: 14,
                ),
              ),
              Text(
                subtitle,
                style: const TextStyle(color: AppColors.muted, fontSize: 10),
              ),
            ],
          ),
        ),
      ],
    ),
  );
}

class ConversationsScreen extends StatelessWidget {
  const ConversationsScreen({super.key, required this.onOpen});
  final ValueChanged<SolicitacaoConfronto> onOpen;
  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final idMeuTime = app.time!.id;
    return Carregador<List<SolicitacaoConfronto>>(
      carregar: () => app.repositorios.solicitacoes.listarDoMeuTime(),
      builder: (context, todas, _) {
        // Pendentes ainda não têm chat: ficam numa seção à parte, para o dono
        // analisar e o desafiante acompanhar. Conversas = chat liberado.
        final pendentes = todas.where((s) => s.status.emAberto).toList();
        final conversas = todas
            .where((s) => s.chatLiberado && s.idPartida != null)
            .toList();
        Widget secao(String titulo) => Padding(
          padding: const EdgeInsets.only(bottom: 10, top: 4),
          child: Text(
            titulo,
            style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 14),
          ),
        );
        return ListView(
          padding: const EdgeInsets.fromLTRB(18, 22, 18, 26),
          children: [
            const PageTitle(
              'A conversa que vira jogo.',
              subtitle: 'Combine os detalhes com os responsáveis de cada time.',
            ),
            if (pendentes.isEmpty && conversas.isEmpty)
              const EmptyState(
                title: 'Nenhuma conversa por enquanto.',
                message:
                    'Demonstre interesse em um jogo ou aguarde solicitações para o seu anúncio. O chat abre quando o desafio é aceito.',
              ),
            if (pendentes.isNotEmpty) secao('Aguardando aceite'),
            for (final s in pendentes)
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: _ConversaTile(
                  solicitacao: s,
                  adversario: s.adversario(idMeuTime),
                  onTap: () => onOpen(s),
                ),
              ),
            if (conversas.isNotEmpty) secao('Conversas'),
            for (final s in conversas)
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: _ConversaTile(
                  solicitacao: s,
                  adversario: s.adversario(idMeuTime),
                  onTap: () => onOpen(s),
                ),
              ),
          ],
        );
      },
    );
  }
}

class _ConversaTile extends StatelessWidget {
  const _ConversaTile({
    required this.solicitacao,
    required this.adversario,
    required this.onTap,
  });
  final SolicitacaoConfronto solicitacao;
  final ResumoTime adversario;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final s = solicitacao;
    final quando = s.dataUltimaMensagem ?? s.dataSolicitacao;
    return Material(
      color: Colors.white,
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Row(
            children: [
              Crest(
                imagem: adversario.urlEscudo,
                label: adversario.siglaExibicao,
              ),
              const SizedBox(width: 11),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      adversario.nome,
                      style: const TextStyle(
                        fontWeight: FontWeight.w800,
                        fontSize: 13,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      s.ultimaMensagem ??
                          s.mensagemInicial ??
                          (s.aguardandoAceite
                              ? (s.timeAnunciante.id == adversario.id
                                    ? 'Aguardando o aceite para o jogo de ${Formatos.dataCurta(s.anuncio.dataHoraInicio)}.'
                                    : 'Quer jogar contra vocês em ${Formatos.dataCurta(s.anuncio.dataHoraInicio)}. Toque para analisar.')
                              : 'Jogo de ${Formatos.dataCurta(s.anuncio.dataHoraInicio)}.'),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: AppColors.muted,
                        fontSize: 11,
                      ),
                    ),
                    const SizedBox(height: 7),
                    TagPill(s.status.rotulo, green: true),
                  ],
                ),
              ),
              Column(
                children: [
                  Text(
                    Formatos.horaOuDia(quando),
                    style: const TextStyle(fontSize: 9, color: AppColors.muted),
                  ),
                  const SizedBox(height: 5),
                  if (s.mensagensNaoLidas > 0)
                    CircleAvatar(
                      radius: 10,
                      backgroundColor: AppColors.forest,
                      child: Text(
                        '${s.mensagensNaoLidas}',
                        style: const TextStyle(
                          fontSize: 9,
                          color: AppColors.lime,
                        ),
                      ),
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class ChatScreen extends StatefulWidget {
  const ChatScreen({
    super.key,
    required this.idSolicitacao,
    required this.onConfirmar,
    required this.onVerPartida,
  });
  final String idSolicitacao;

  /// Pede confirmação ao usuário e registra a concordância do time.
  final Future<void> Function(SolicitacaoConfronto) onConfirmar;
  final ValueChanged<String> onVerPartida;
  @override
  State<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends State<ChatScreen> with WidgetsBindingObserver {
  final input = TextEditingController();
  final mensagens = <Mensagem>[];
  bool enviando = false;

  /// Com a conversa aberta, busca de novo a cada poucos segundos: traz as
  /// mensagens novas, marca as recebidas como visualizadas e atualiza os
  /// indicadores das enviadas (entregue/visualizada). Cada busca também diz à
  /// API que a conversa está na tela (sem push para mensagens dela).
  static const intervaloAtualizacao = Duration(seconds: 4);
  Timer? _atualizacao;
  bool _chatLiberado = false;
  late final _repo = AppScope.repos(context).solicitacoes;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _atualizacao?.cancel();
    if (_chatLiberado) _avisarSaida();
    input.dispose();
    super.dispose();
  }

  /// Em segundo plano a conversa não está sendo vista: para de buscar (não
  /// marca como visualizadas mensagens que ninguém viu) e as novas geram push.
  /// Ao voltar, busca na hora e retoma.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (!_chatLiberado) return;
    if (state == AppLifecycleState.resumed) {
      _atualizar();
      _atualizacao?.cancel();
      _atualizacao = Timer.periodic(intervaloAtualizacao, (_) => _atualizar());
    } else if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden) {
      if (_atualizacao == null) return;
      _atualizacao?.cancel();
      _atualizacao = null;
      _avisarSaida();
    }
  }

  void _avisarSaida() => _repo
      .marcarPresenca(widget.idSolicitacao, aberta: false)
      .catchError((_) {}); // sem conexão: a presença vence sozinha em 12 s

  Future<SolicitacaoConfronto> _carregar() async {
    final repo =
        _repo; // resolvido aqui (dispose não pode consultar o contexto)
    final s = await repo.obter(widget.idSolicitacao);
    // Antes do aceite não há chat: nem pede as mensagens (a API recusaria).
    final lista = s.chatLiberado
        ? await repo.mensagens(widget.idSolicitacao)
        : const <Mensagem>[];
    mensagens
      ..clear()
      ..addAll(lista);
    _atualizacao?.cancel();
    _chatLiberado = s.chatLiberado;
    if (s.chatLiberado) {
      _atualizacao = Timer.periodic(intervaloAtualizacao, (_) => _atualizar());
    }
    return s;
  }

  bool _atualizando = false;
  Future<void> _atualizar() async {
    if (_atualizando || !mounted) return;
    _atualizando = true;
    try {
      final lista = await AppScope.repos(
        context,
      ).solicitacoes.mensagens(widget.idSolicitacao);
      if (!mounted) return;
      final mudou =
          lista.length != mensagens.length ||
          [
            for (var i = 0; i < lista.length; i++)
              lista[i].id != mensagens[i].id ||
                  lista[i].status != mensagens[i].status,
          ].any((x) => x);
      if (mudou) {
        setState(() {
          mensagens
            ..clear()
            ..addAll(lista);
        });
      }
    } catch (_) {
      // Sem conexão: tenta de novo no próximo ciclo, sem incomodar.
    } finally {
      _atualizando = false;
    }
  }

  /// Encerrada, recusada ou cancelada: não volta a ficar em aberto.
  static bool _finalizada(SolicitacaoConfronto s) =>
      !s.status.emAberto && s.status != StatusSolicitacao.confirmada;

  /// Texto no lugar das mensagens enquanto o chat não está liberado.
  String _avisoSemChat(
    SolicitacaoConfronto s,
    bool souAnunciante,
  ) => switch (s.status) {
    StatusSolicitacao.pendente when souAnunciante =>
      '${s.timeSolicitante.nome} quer jogar contra vocês. Aceite o desafio para liberar o chat entre os capitães.',
    StatusSolicitacao.pendente =>
      'Solicitação enviada. O chat é liberado quando ${s.timeAnunciante.nome} aceitar o desafio.',
    _ when s.motivoEncerramento != null =>
      'Solicitação ${s.status.rotulo.toLowerCase()}: ${s.motivoEncerramento!} O chat entre os capitães não está disponível.',
    _ =>
      'Solicitação ${s.status.rotulo.toLowerCase()}. O chat entre os capitães não está disponível.',
  };

  @override
  Widget build(BuildContext context) {
    final idMeuTime = AppScope.of(context).time!.id;
    return Carregador<SolicitacaoConfronto>(
      padding: const EdgeInsets.fromLTRB(18, 16, 18, 26),
      carregar: _carregar,
      builder: (context, s, _) {
        final adversario = s.adversario(idMeuTime);
        final eu = s.souAnunciante(idMeuTime)
            ? s.timeAnunciante
            : s.timeSolicitante;
        final hoje = DateUtils.isSameDay(s.dataSolicitacao, DateTime.now());
        final souAnunciante = s.souAnunciante(idMeuTime);
        // Só o dono do anúncio aceita; o aceite confirma a partida e libera o chat.
        final (rotulo, acao) = switch (s) {
          _ when s.idPartida != null => (
            'Ver partida',
            () => widget.onVerPartida(s.idPartida!),
          ),
          _ when !s.status.emAberto => (s.status.rotulo, null),
          _ when souAnunciante => (
            'Aceitar desafio',
            () => widget.onConfirmar(s),
          ),
          _ => ('Aguardando o aceite', null),
        };
        return ListView(
          padding: const EdgeInsets.fromLTRB(18, 16, 18, 26),
          children: [
            Panel(
              padding: EdgeInsets.zero,
              child: Column(
                children: [
                  ListTile(
                    leading: Crest(
                      imagem: adversario.urlEscudo,
                      label: adversario.siglaExibicao,
                      small: true,
                    ),
                    title: Text(
                      adversario.nome,
                      style: const TextStyle(
                        fontWeight: FontWeight.w800,
                        fontSize: 13,
                      ),
                    ),
                    subtitle: Text(
                      '●  ${adversario.nomeCapitao ?? 'Capitão'} · Responsável pelo time',
                      style: const TextStyle(
                        fontSize: 10,
                        color: AppColors.green,
                      ),
                    ),
                    trailing: const Icon(
                      Icons.verified_user_outlined,
                      color: AppColors.green,
                    ),
                  ),
                  const Divider(height: 1),
                  Container(
                    constraints: const BoxConstraints(minHeight: 240),
                    padding: const EdgeInsets.all(13),
                    child: Column(
                      children: [
                        TagPill(
                          hoje ? 'Hoje' : Formatos.dataCurta(s.dataSolicitacao),
                        ),
                        const SizedBox(height: 10),
                        Container(
                          padding: const EdgeInsets.all(8),
                          decoration: BoxDecoration(
                            color: AppColors.canvas,
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Text(
                            '${s.timeSolicitante.nome} demonstrou interesse no jogo de ${s.timeAnunciante.nome}.',
                            textAlign: TextAlign.center,
                            style: const TextStyle(
                              fontSize: 10,
                              color: AppColors.muted,
                            ),
                          ),
                        ),
                        const SizedBox(height: 12),
                        if (!s.chatLiberado)
                          Padding(
                            padding: const EdgeInsets.symmetric(vertical: 20),
                            child: Column(
                              children: [
                                const Icon(
                                  Icons.lock_outline,
                                  color: AppColors.muted,
                                ),
                                const SizedBox(height: 8),
                                Text(
                                  _avisoSemChat(s, souAnunciante),
                                  textAlign: TextAlign.center,
                                  style: const TextStyle(
                                    fontSize: 12,
                                    color: AppColors.muted,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        for (final m in mensagens)
                          _Balao(
                            mensagem: m,
                            mine: m.idTimeRemetente == idMeuTime,
                          ),
                      ],
                    ),
                  ),
                  if (s.chatLiberado) ...[
                    const Divider(height: 1),
                    Padding(
                      padding: const EdgeInsets.all(9),
                      child: Row(
                        children: [
                          Expanded(
                            child: TextField(
                              controller: input,
                              maxLength: 1000,
                              decoration: const InputDecoration(
                                hintText: 'Escreva sua mensagem…',
                                border: InputBorder.none,
                                filled: false,
                                counterText: '',
                              ),
                              onSubmitted: (_) => _send(),
                            ),
                          ),
                          IconButton(
                            onPressed: enviando ? null : _send,
                            icon: const Icon(
                              Icons.send,
                              color: AppColors.forest,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(height: 12),
            Panel(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // Encerrada, recusada ou cancelada: selo neutro e o motivo,
                  // sem convite para seguir em frente.
                  TagPill(
                    s.status.emAberto ? 'Aguardando aceite' : s.status.rotulo,
                    green: !_finalizada(s),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    _finalizada(s)
                        ? 'Solicitação ${s.status.rotulo.toLowerCase()}.'
                        : 'Quase tudo pronto!',
                    style: const TextStyle(
                      fontWeight: FontWeight.w800,
                      fontSize: 16,
                    ),
                  ),
                  if (_finalizada(s) && s.motivoEncerramento != null) ...[
                    const SizedBox(height: 4),
                    Text(
                      s.motivoEncerramento!,
                      style: const TextStyle(
                        color: AppColors.muted,
                        fontSize: 12,
                      ),
                    ),
                  ],
                  const SizedBox(height: 12),
                  Text(
                    '${eu.nome}  VS  ${adversario.nome}',
                    style: const TextStyle(
                      fontWeight: FontWeight.w700,
                      fontSize: 12,
                    ),
                  ),
                  const SizedBox(height: 10),
                  Text(
                    '▦  ${Formatos.dataCurta(s.anuncio.dataHoraInicio)} · ${Formatos.hora(s.anuncio.dataHoraInicio)}\n⌖  ${s.anuncio.nomeLocal}',
                    style: const TextStyle(
                      color: AppColors.muted,
                      fontSize: 12,
                      height: 1.8,
                    ),
                  ),
                  const SizedBox(height: 10),
                  ActionButton(
                    rotulo,
                    icon: Icons.check,
                    expand: true,
                    onPressed: acao,
                  ),
                ],
              ),
            ),
          ],
        );
      },
    );
  }

  /// Envio que falhou: tentar de novo com o mesmo texto reaproveita o id, e a
  /// API não duplica a mensagem se a primeira tentativa tiver chegado.
  (String, String)? _pendente;

  Future<void> _send() async {
    final texto = input.text.trim();
    if (texto.isEmpty) return;
    final idMensagem = _pendente?.$1 == texto ? _pendente!.$2 : novoUuid();
    _pendente = (texto, idMensagem);
    setState(() => enviando = true);
    try {
      final m = await AppScope.repos(context).solicitacoes.enviarMensagem(
        widget.idSolicitacao,
        texto,
        idMensagem: idMensagem,
      );
      _pendente = null;
      if (!mounted) return;
      setState(() {
        if (!mensagens.any((x) => x.id == m.id)) mensagens.add(m);
        input.clear();
      });
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('$e')));
      }
    } finally {
      if (mounted) setState(() => enviando = false);
    }
  }
}

class _Balao extends StatelessWidget {
  const _Balao({required this.mensagem, required this.mine});
  final Mensagem mensagem;
  final bool mine;

  /// ✓ enviada · ✓✓ entregue · ✓✓ em destaque visualizada (só nas minhas).
  Widget _indicador() {
    final (icone, cor) = switch (mensagem.status) {
      StatusMensagem.enviada => (Icons.done, Colors.white60),
      StatusMensagem.entregue => (Icons.done_all, Colors.white60),
      StatusMensagem.visualizada => (Icons.done_all, AppColors.lime),
    };
    return Semantics(
      label: mensagem.status.rotulo,
      child: Icon(icone, size: 13, color: cor),
    );
  }

  @override
  Widget build(BuildContext context) => Align(
    alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
    child: Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.fromLTRB(11, 9, 11, 6),
      constraints: const BoxConstraints(maxWidth: 250),
      decoration: BoxDecoration(
        color: mine ? AppColors.forest : const Color(0xFFF0F3F0),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.end,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            mensagem.texto,
            style: TextStyle(
              color: mine ? Colors.white : AppColors.ink,
              fontSize: 12,
            ),
          ),
          const SizedBox(height: 2),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                Formatos.hora(mensagem.dataEnvio),
                style: TextStyle(
                  fontSize: 9,
                  color: mine ? Colors.white60 : AppColors.muted,
                ),
              ),
              if (mine) ...[const SizedBox(width: 3), _indicador()],
            ],
          ),
        ],
      ),
    ),
  );
}

/// Item da tela "Meus jogos": a data ordena a lista; o cartão já vem pronto.
/// Quantas partidas concluídas ainda esperam a avaliação do meu time.
class _ResumoAvaliacoes extends StatelessWidget {
  const _ResumoAvaliacoes({required this.pendentes});
  final int pendentes;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(2, 12, 2, 12),
    child: Text(
      switch (pendentes) {
        0 => 'Todas as partidas concluídas já foram avaliadas.',
        1 => '1 partida espera a sua avaliação.',
        _ => '$pendentes partidas esperam a sua avaliação.',
      },
      style: TextStyle(
        fontSize: 12,
        color: pendentes == 0 ? AppColors.muted : AppColors.green,
        fontWeight: FontWeight.w700,
      ),
    ),
  );
}

class _ItemJogo {
  const _ItemJogo(this.data, this.cartao);
  final DateTime data;
  final Widget cartao;
}

/// "Meus Jogos": três filtros, cada um buscado na API.
/// - Meus Anúncios: anúncios do meu time (`/anuncios/meus`, inclusive os
///   encerrados e expirados), com a partida ativa de cada um.
/// - Meus Desafios: anúncios de outros times que eu desafiei
///   (`/solicitacoes/minhas?papel=solicitante`).
/// - Histórico: partidas concluídas (`/partidas/historico`), com a avaliação
///   pendente ou feita. Uma partida concluída sai dos dois primeiros filtros.
/// Partidas sem anúncio ou solicitação na lista (histórico antigo, anúncio
/// excluído) continuam aparecendo.
class GamesScreen extends StatelessWidget {
  const GamesScreen({
    super.key,
    required this.tab,
    required this.onTab,
    required this.onAnuncios,
    required this.onAnunciar,
    required this.onBuscar,
    required this.onAbrirAnuncio,
    required this.onChat,
    required this.onPartida,
    required this.onAvaliar,
  });
  final String tab;
  final ValueChanged<String> onTab;
  final VoidCallback onAnuncios, onAnunciar, onBuscar;
  final ValueChanged<AnuncioPartida> onAbrirAnuncio;
  final ValueChanged<SolicitacaoConfronto> onChat;
  final ValueChanged<Partida> onPartida, onAvaliar;

  static const meusAnuncios = 'Meus Anúncios';
  static const meusDesafios = 'Meus Desafios';
  static const historico = 'Histórico';
  static const tabs = [meusAnuncios, meusDesafios, historico];

  bool _avaliar(Partida p) => p.avaliacaoPendente;

  _ItemJogo _daPartida(Partida p, String idMeuTime) => _ItemJogo(
    p.dataHoraInicio,
    CartaoPartida(
      partida: p,
      idMeuTime: idMeuTime,
      acao: _avaliar(p) ? 'Avaliar' : 'Ver partida',
      onAcao: _avaliar(p) ? () => onAvaliar(p) : () => onPartida(p),
    ),
  );

  Future<List<_ItemJogo>> _anuncios(
    Repositorios repos,
    String idMeuTime,
  ) async {
    final anuncios = await repos.anuncios.listarDoMeuTime();
    final todas = (await repos.partidas.listarDoMeuTime())
        .where((p) => p.timeAnunciante.id == idMeuTime)
        .toList();
    // Concluídas ficam no Histórico.
    final concluidas = {
      for (final p in todas)
        if (p.concluida) p.id,
    };
    final partidas = todas.where((p) => !p.concluida).toList();
    final porId = {for (final p in partidas) p.id: p};
    final comAnuncio = {for (final a in anuncios) a.id};
    final itens = <_ItemJogo>[
      for (final a in anuncios)
        if (!concluidas.contains(a.idPartidaAtiva))
          _ItemJogo(a.dataHoraInicio, () {
            final partida = porId[a.idPartidaAtiva];
            return CartaoMeuAnuncio(
              anuncio: a,
              partida: partida,
              idMeuTime: idMeuTime,
              onAbrir: () => onAbrirAnuncio(a),
              onPartida: partida == null ? null : () => onPartida(partida),
              onAvaliar: partida == null ? null : () => onAvaliar(partida),
            );
          }()),
      // Anúncio excluído (ou anterior ao vínculo): a partida segue no histórico.
      for (final p in partidas)
        if (p.idAnuncio == null || !comAnuncio.contains(p.idAnuncio))
          _daPartida(p, idMeuTime),
    ];
    return itens;
  }

  Future<List<_ItemJogo>> _desafios(
    Repositorios repos,
    String idMeuTime,
  ) async {
    final desafios = await repos.solicitacoes.listarDoMeuTime(
      papel: PapelSolicitacao.solicitante,
    );
    final todas = (await repos.partidas.listarDoMeuTime())
        .where((p) => p.timeAdversario.id == idMeuTime)
        .toList();
    // Concluídas ficam no Histórico (o desafio também sai daqui).
    final concluidas = {
      for (final p in todas)
        if (p.concluida) p.idSolicitacao,
    };
    final partidas = todas.where((p) => !p.concluida).toList();
    // Um item por anúncio: vale a solicitação mais recente do meu time.
    final porAnuncio = <String, SolicitacaoConfronto>{};
    for (final s in desafios) {
      if (concluidas.contains(s.id)) continue;
      final atual = porAnuncio[s.anuncio.id];
      if (atual == null || s.dataSolicitacao.isAfter(atual.dataSolicitacao)) {
        porAnuncio[s.anuncio.id] = s;
      }
    }
    final partidaDa = {for (final p in partidas) p.idSolicitacao: p};
    final mostradas = <String>{};
    final itens = <_ItemJogo>[];
    for (final s in porAnuncio.values) {
      final p = partidaDa[s.id];
      if (p != null) mostradas.add(p.id);
      final (acao, abrir) = switch (p) {
        final Partida p when _avaliar(p) => ('Avaliar', () => onAvaliar(p)),
        final Partida p => ('Ver partida', () => onPartida(p)),
        null => ('Ver solicitação', () => onChat(s)),
      };
      itens.add(
        _ItemJogo(
          s.anuncio.dataHoraInicio,
          CartaoMeuDesafio(
            solicitacao: s,
            partida: p,
            acao: acao,
            onAcao: abrir,
          ),
        ),
      );
    }
    // Partidas cuja solicitação não está entre as mais recentes (desafiei de
    // novo depois de um cancelamento) ou não veio na lista.
    for (final p in partidas) {
      if (!mostradas.contains(p.id)) itens.add(_daPartida(p, idMeuTime));
    }
    return itens;
  }

  Future<List<_ItemJogo>> _historico(
    Repositorios repos,
    String idMeuTime,
  ) async => [
    for (final p in await repos.partidas.historico())
      _ItemJogo(
        p.dataHoraInicio,
        CartaoHistorico(
          partida: p,
          idMeuTime: idMeuTime,
          onVer: () => onPartida(p),
          onAvaliar: () => onAvaliar(p),
        ),
      ),
  ];

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final time = app.time!;
    final repos = app.repositorios;
    final desafios = tab == meusDesafios;
    final noHistorico = tab == historico;
    return Carregador<List<_ItemJogo>>(
      // Trocar de filtro busca de novo na API.
      key: ValueKey(tab),
      carregar: () async {
        final itens = switch (tab) {
          historico => await _historico(repos, time.id),
          meusDesafios => await _desafios(repos, time.id),
          _ => await _anuncios(repos, time.id),
        };
        return itens..sort((a, b) => b.data.compareTo(a.data));
      },
      builder: (context, items, _) {
        return ListView(
          padding: const EdgeInsets.fromLTRB(18, 22, 18, 26),
          children: [
            const PageTitle(
              'Toda partida tem uma história.',
              subtitle:
                  'Acompanhe seus jogos, da primeira conversa ao apito final.',
            ),
            // Mesmo estilo dos tipos de jogo na busca.
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final x in tabs)
                  ChipFiltro(x, selecionado: tab == x, onTap: () => onTab(x)),
              ],
            ),
            if (noHistorico && items.isNotEmpty)
              _ResumoAvaliacoes(
                pendentes: items
                    .where(
                      (i) => (i.cartao as CartaoHistorico)
                          .partida
                          .avaliacaoPendente,
                    )
                    .length,
              )
            else if (!desafios && items.isNotEmpty)
              Align(
                alignment: Alignment.centerRight,
                child: TextButton.icon(
                  onPressed: onAnuncios,
                  icon: const Icon(Icons.tune, size: 15),
                  label: const Text('Gerenciar anúncios'),
                ),
              )
            else
              const SizedBox(height: 12),
            if (items.isEmpty && noHistorico)
              const EmptyState(
                title: 'Nenhuma partida concluída ainda.',
                message:
                    'Depois do horário de término, o jogo aparece aqui e você pode avaliar o adversário.',
              )
            else if (items.isEmpty)
              desafios
                  ? EmptyState(
                      title: 'Nenhum desafio enviado ainda.',
                      message:
                          'Encontre um jogo de outro time e toque em "Tenho interesse".',
                      action: TextButton(
                        onPressed: onBuscar,
                        child: const Text('Buscar adversário'),
                      ),
                    )
                  : EmptyState(
                      title: 'Você ainda não publicou um anúncio.',
                      message: 'Anuncie um jogo e encontre um adversário.',
                      action: TextButton(
                        onPressed: onAnunciar,
                        child: const Text('Anunciar jogo'),
                      ),
                    ),
            for (final item in items)
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: item.cartao,
              ),
          ],
        );
      },
    );
  }
}
