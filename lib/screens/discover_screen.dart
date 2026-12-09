import 'dart:async';
import 'package:flutter/material.dart';
import '../core/formatters.dart';
import '../models/anuncio_partida.dart';
import '../models/referencia.dart';
import '../services/municipios.dart';
import '../state/app_state.dart';
import '../theme/app_theme.dart';
import '../widgets/carregador.dart';
import '../widgets/campo_cidade.dart';
import '../widgets/campos_data_hora.dart';
import '../widgets/common.dart';

/// Filtros escolhidos na busca. Guardado pelo AppShell para sobreviver à
/// navegação entre abas.
class FiltrosBusca {
  const FiltrosBusca({
    this.texto = '',
    this.idModalidade,
    this.idCategoriaEtaria,
    this.idNivelTecnico,
    this.data,
    this.siglaEstado = '',
    this.cidade = '',
    this.horario = '',
  });

  /// [cidade] é sempre o nome oficial de um município de [siglaEstado]
  /// (escolhido na lista): cidade e UF vão juntas para evitar homônimos.
  final String texto, siglaEstado, cidade;

  /// "HH:mm" (24 h) ou vazio.
  final String horario;
  final int? idModalidade, idCategoriaEtaria, idNivelTecnico;
  final DateTime? data;

  FiltroAnuncios get consulta => FiltroAnuncios(
    texto: texto.trim().isEmpty ? null : texto.trim(),
    idModalidade: idModalidade,
    idCategoriaEtaria: idCategoriaEtaria,
    idNivelTecnico: idNivelTecnico,
    data: data,
    siglaEstado: siglaEstado.isEmpty ? null : siglaEstado,
    cidade: cidade.isEmpty ? null : cidade,
    horario: horario.isEmpty ? null : horario,
  );

  /// Horário escolhido, para o relógio.
  TimeOfDay? get hora => horario.isEmpty
      ? null
      : TimeOfDay(
          hour: int.parse(horario.substring(0, 2)),
          minute: int.parse(horario.substring(3, 5)),
        );

  /// Filtros da folha (data, horário, estado, cidade, nível) limpos; a busca
  /// por texto e o tipo de jogo ficam fora da folha e são mantidos.
  FiltrosBusca semFiltrosDaFolha() =>
      FiltrosBusca(texto: texto, idModalidade: idModalidade);

  FiltrosBusca copia({
    String? texto,
    int? Function()? idModalidade,
    int? Function()? idNivelTecnico,
    DateTime? Function()? data,
    String? siglaEstado,
    String? cidade,
    String? horario,
  }) => FiltrosBusca(
    texto: texto ?? this.texto,
    idModalidade: idModalidade != null ? idModalidade() : this.idModalidade,
    idCategoriaEtaria: idCategoriaEtaria,
    idNivelTecnico: idNivelTecnico != null
        ? idNivelTecnico()
        : this.idNivelTecnico,
    data: data != null ? data() : this.data,
    siglaEstado: siglaEstado ?? this.siglaEstado,
    cidade: cidade ?? this.cidade,
    horario: horario ?? this.horario,
  );

  /// Local escolhido, para exibir: "Toledo, PR", "PR" ou vazio.
  String get localTexto =>
      cidade.isNotEmpty ? '$cidade, $siglaEstado' : siglaEstado;

  (String, int?, int?, int?, DateTime?, String, String, String) get _campos => (
    texto,
    idModalidade,
    idCategoriaEtaria,
    idNivelTecnico,
    data,
    siglaEstado,
    cidade,
    horario,
  );

  @override
  bool operator ==(Object other) =>
      other is FiltrosBusca && other._campos == _campos;

  @override
  int get hashCode => _campos.hashCode;
}

class DiscoverScreen extends StatefulWidget {
  const DiscoverScreen({
    super.key,
    required this.filtros,
    required this.onFiltros,
    required this.onSelectAnuncio,
    required this.onMap,
  });
  final FiltrosBusca filtros;
  final ValueChanged<FiltrosBusca> onFiltros;
  final ValueChanged<AnuncioPartida> onSelectAnuncio;
  final VoidCallback onMap;

  @override
  State<DiscoverScreen> createState() => _DiscoverScreenState();
}

class _DiscoverScreenState extends State<DiscoverScreen> {
  late FiltrosBusca f = widget.filtros;
  late final texto = TextEditingController(text: f.texto);
  // Vive com a tela: a folha de filtros ainda o usa durante a animação de fechar.
  final cidadeController = TextEditingController();
  Future<List<AnuncioPartida>>? _resultados;
  Timer? _debounce;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _resultados ??= _buscar();
  }

  @override
  void dispose() {
    _debounce?.cancel();
    texto.dispose();
    cidadeController.dispose();
    super.dispose();
  }

  Future<List<AnuncioPartida>> _buscar() =>
      AppScope.repos(context).anuncios.buscar(f.consulta);

  void _rebuscar() {
    setState(() {
      _resultados = _buscar();
    });
  }

  void _aplicar(FiltrosBusca novo, {bool imediato = true}) {
    setState(() => f = novo);
    widget.onFiltros(novo);
    _debounce?.cancel();
    if (imediato) {
      _rebuscar();
    } else {
      _debounce = Timer(
        const Duration(milliseconds: 400),
        () => mounted ? _rebuscar() : null,
      );
    }
  }

  String _nome(List<ItemReferencia> lista, int? id, String todos) =>
      lista.where((i) => i.id == id).map((i) => i.nome).firstOrNull ?? todos;

  @override
  Widget build(BuildContext context) {
    final refs = AppScope.of(context).referencias;
    final dataTexto = f.data == null ? null : Formatos.dataNumerica(f.data!);
    return ListView(
      padding: const EdgeInsets.fromLTRB(18, 22, 18, 28),
      children: [
        const PageTitle(
          'Tem jogo esperando pelo seu time.',
          subtitle: 'Encontre um adversário e dê o primeiro passe.',
        ),
        TextField(
          controller: texto,
          onChanged: (v) => _aplicar(f.copia(texto: v), imediato: false),
          decoration: const InputDecoration(
            prefixIcon: Icon(Icons.search),
            hintText: 'Busque um time, cidade ou região',
            // Em telas estreitas, quebra a linha em vez de cortar o texto.
            hintMaxLines: 2,
          ),
        ),
        const SizedBox(height: 14),
        const _Rotulo('TIPO DE JOGO'),
        const SizedBox(height: 6),
        // Todas as opções à vista, quebrando a linha quando preciso: nenhum
        // nome fica cortado nem escondido atrás da rolagem.
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final (id, nome) in [
              (null, 'Todos'),
              for (final m in refs.modalidades) (m.id, m.nome),
            ])
              ChipFiltro(
                nome,
                selecionado: f.idModalidade == id,
                onTap: () => _aplicar(f.copia(idModalidade: () => id)),
              ),
          ],
        ),
        const SizedBox(height: 12),
        // Com fonte grande (acessibilidade), os botões descem para a linha de
        // baixo em vez de transbordar.
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          runSpacing: 8,
          children: [
            const _Rotulo('FILTROS'),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                OutlinedButton.icon(
                  onPressed: () => _showFilters(refs),
                  icon: const Icon(Icons.tune, size: 16),
                  label: const Text('Filtros'),
                ),
                OutlinedButton.icon(
                  onPressed: widget.onMap,
                  icon: const Icon(Icons.map_outlined, size: 16),
                  label: const Text('Mapa'),
                ),
              ],
            ),
          ],
        ),
        const SizedBox(height: 3),
        Wrap(
          spacing: 7,
          children: [
            TagPill(
              _nome(refs.niveisTecnicos, f.idNivelTecnico, 'Todos os níveis'),
            ),
            if (dataTexto != null) TagPill(dataTexto),
            if (f.localTexto.isNotEmpty) TagPill(f.localTexto),
            if (f.horario.isNotEmpty) TagPill('A partir de ${f.horario}'),
          ],
        ),
        const SizedBox(height: 13),
        FutureBuilder<List<AnuncioPartida>>(
          future: _resultados,
          builder: (context, snap) {
            if (snap.connectionState != ConnectionState.done) {
              return const Padding(
                padding: EdgeInsets.all(30),
                child: Center(
                  child: CircularProgressIndicator(color: AppColors.green),
                ),
              );
            }
            if (snap.hasError) {
              return ErroCarregamento(
                mensagem: '${snap.error}',
                onTentar: () => _rebuscar(),
              );
            }
            final results = snap.data!;
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '${results.length} jogos disponíveis · ${dataTexto ?? 'Qualquer data'}',
                  style: const TextStyle(color: AppColors.muted, fontSize: 11),
                ),
                const SizedBox(height: 10),
                if (results.isEmpty)
                  EmptyState(
                    title: 'Nenhum rival por aqui. Ainda.',
                    message: 'Tente outro tipo de jogo, data ou cidade.',
                    action: TextButton(
                      onPressed: _clear,
                      child: const Text('Limpar filtros'),
                    ),
                  ),
                for (final anuncio in results)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 11),
                    child: AnuncioCard(
                      anuncio: anuncio,
                      onTap: () => widget.onSelectAnuncio(anuncio),
                    ),
                  ),
              ],
            );
          },
        ),
      ],
    );
  }

  /// Folha de filtros. Começa com os filtros aplicados e, ao fechar (por
  /// "Aplicar", "Limpar", arrastando ou tocando fora), aplica o que está nela:
  /// o que a tela mostra é sempre o que a busca usa, e reabrir a folha traz
  /// tudo de volta.
  Future<void> _showFilters(Referencias refs) async {
    var rascunho = f;
    cidadeController.text = f.cidade;
    final formulario = GlobalKey<FormState>();
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (context) => StatefulBuilder(
        builder: (context, update) => Padding(
          padding: EdgeInsets.fromLTRB(
            20,
            8,
            20,
            MediaQuery.viewInsetsOf(context).bottom + 24,
          ),
          child: Form(
            key: formulario,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Filtrar jogos',
                    style: TextStyle(fontWeight: FontWeight.w800, fontSize: 19),
                  ),
                  const SizedBox(height: 14),
                  CampoData(
                    rotulo: 'Data disponível',
                    tituloCalendario: 'Data do jogo',
                    valor: rascunho.data,
                    podeLimpar: true,
                    onChanged: (v) =>
                        update(() => rascunho = rascunho.copia(data: () => v)),
                  ),
                  const SizedBox(height: 10),
                  CampoHorario(
                    rotulo: 'Horário a partir de',
                    tituloRelogio: 'Jogos a partir de',
                    valor: rascunho.hora,
                    podeLimpar: true,
                    onChanged: (v) => update(
                      () => rascunho = rascunho.copia(
                        horario: v == null ? '' : textoHorario(v),
                      ),
                    ),
                  ),
                  const SizedBox(height: 10),
                  // Cidade sempre com o estado: há municípios com o mesmo nome
                  // em estados diferentes.
                  DropdownButtonFormField<String>(
                    initialValue: rascunho.siglaEstado,
                    decoration: const InputDecoration(labelText: 'Estado'),
                    items: [
                      const DropdownMenuItem(value: '', child: Text('Todos')),
                      for (final s in refs.estados)
                        DropdownMenuItem(value: s.sigla, child: Text(s.sigla)),
                    ],
                    onChanged: (v) => update(() {
                      if ((v ?? '') != rascunho.siglaEstado) {
                        cidadeController.clear();
                      }
                      rascunho = rascunho.copia(
                        siglaEstado: v ?? '',
                        cidade: '',
                      );
                    }),
                  ),
                  const SizedBox(height: 10),
                  CampoCidade(
                    controller: cidadeController,
                    siglaEstado: rascunho.siglaEstado.isEmpty
                        ? null
                        : rascunho.siglaEstado,
                    obrigatoria: false,
                  ),
                  // Sem filtro de categoria: os anúncios novos não têm categoria.
                  const SizedBox(height: 10),
                  DropdownButtonFormField<int?>(
                    initialValue: rascunho.idNivelTecnico,
                    decoration: const InputDecoration(
                      labelText: 'Nível do time',
                    ),
                    items: [
                      const DropdownMenuItem(value: null, child: Text('Todos')),
                      for (final n in refs.niveisTecnicos)
                        DropdownMenuItem(value: n.id, child: Text(n.nome)),
                    ],
                    onChanged: (v) => update(
                      () => rascunho = rascunho.copia(idNivelTecnico: () => v),
                    ),
                  ),
                  const SizedBox(height: 14),
                  // Fonte grande: "Aplicar" desce para a linha de baixo, sem transbordar.
                  SizedBox(
                    width: double.infinity,
                    child: Wrap(
                      alignment: WrapAlignment.spaceBetween,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      runSpacing: 8,
                      children: [
                        TextButton(
                          onPressed: () {
                            rascunho = rascunho.semFiltrosDaFolha();
                            cidadeController.clear();
                            Navigator.pop(context);
                          },
                          child: const Text('Limpar filtros'),
                        ),
                        FilledButton(
                          onPressed: () {
                            // Cidade digitada e não escolhida da lista: avisa
                            // em vez de aplicar algo diferente do que se vê.
                            if (formulario.currentState?.validate() ?? true) {
                              Navigator.pop(context);
                            }
                          },
                          child: const Text('Aplicar filtros'),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    if (!mounted) return;
    // A cidade aplicada é sempre o nome oficial da UF escolhida. Fechada sem
    // "Aplicar" com uma cidade que não está na lista: mantém a anterior.
    final uf = rascunho.siglaEstado;
    final digitada = cidadeController.text.trim();
    final cidade = digitada.isEmpty || uf.isEmpty
        ? ''
        : Municipios.carregado?.oficial(uf, digitada) ??
              (uf == f.siglaEstado ? f.cidade : '');
    final novo = rascunho.copia(cidade: cidade);
    if (novo != f) _aplicar(novo);
  }

  void _clear() {
    texto.clear();
    _aplicar(const FiltrosBusca());
  }
}

/// Título de seção da busca ("TIPO DE JOGO", "FILTROS").
class _Rotulo extends StatelessWidget {
  const _Rotulo(this.texto);
  final String texto;

  @override
  Widget build(BuildContext context) => Text(
    texto,
    style: const TextStyle(
      fontSize: 9,
      fontWeight: FontWeight.w800,
      color: AppColors.muted,
      letterSpacing: 1,
    ),
  );
}
