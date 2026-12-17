import 'dart:async';

import 'package:flutter/material.dart';

import '../core/formatters.dart';
import '../core/uuid.dart';
import '../models/local_esportivo.dart';
import '../repositories/contratos.dart';
import '../services/api_client.dart';
import '../services/localizacao.dart';
import '../state/app_state.dart';
import '../theme/app_theme.dart';
import '../widgets/common.dart';
import '../widgets/mapa_local.dart';

/// Lista vazia (texto exigido pela especificação).
const mensagemSemEstabelecimentos =
    'Não encontramos estabelecimentos esportivos para essa pesquisa. '
    'Tente outro nome ou endereço.';

enum _Modo { inicio, sugestoes, pesquisa, proximos }

/// Pesquisa do local da partida no Google Places (pela API). Só devolve um
/// estabelecimento conferido nos detalhes e confirmado pelo capitão: não há
/// como digitar um endereço nem marcar um ponto no mapa.
class PesquisaLocalScreen extends StatefulWidget {
  const PesquisaLocalScreen({
    super.key,
    this.localizacao = const LocalizacaoGeolocator(),
  });

  final ServicoLocalizacao localizacao;

  /// Espera entre a digitação e a consulta de sugestões.
  static const espera = Duration(milliseconds: 400);
  static const minimoCaracteres = 3;

  static Future<LocalSelecionado?> abrir(
    BuildContext context, {
    ServicoLocalizacao? localizacao,
  }) => Navigator.of(context).push<LocalSelecionado>(
    MaterialPageRoute(
      builder: (_) => PesquisaLocalScreen(
        localizacao: localizacao ?? const LocalizacaoGeolocator(),
      ),
    ),
  );

  @override
  State<PesquisaLocalScreen> createState() => _PesquisaLocalScreenState();
}

class _PesquisaLocalScreenState extends State<PesquisaLocalScreen> {
  final _texto = TextEditingController();
  Timer? _espera;

  /// Token da sessão de autocomplete: o mesmo nas sugestões até os detalhes
  /// do escolhido, quando o Google encerra a sessão (cobrança única).
  String _sessao = novoUuid();
  Coordenadas? _origem;
  _Modo _modo = _Modo.inicio;
  List<ResultadoLocal> _resultados = const [];
  String? _regiao;
  bool _carregando = false;
  String? _erro;
  Future<void> Function()? _repetir;

  /// Descarta respostas que chegaram depois de uma consulta mais nova.
  int _geracao = 0;
  bool _localizando = false;
  FalhaLocalizacao? _falhaGps;
  String? _abrindo;
  LocalSelecionado? _escolhido;

  // Nesta tela, a mesma pesquisa ou o mesmo estabelecimento não consultam o
  // Google de novo (economia de chamadas).
  final _memoSugestoes = <String, List<ResultadoLocal>>{};
  final _memoDetalhes = <String, LocalSelecionado>{};

  LocalRepository get _repo => AppScope.repos(context).locais;

  @override
  void dispose() {
    _espera?.cancel();
    _texto.dispose();
    super.dispose();
  }

  static String _limpo(String v) => v.trim().replaceAll(RegExp(r'\s+'), ' ');

  static String _mensagem(Object e) => switch (e) {
    ApiException(:final message) when message.trim().isNotEmpty => message,
    _ =>
      'Não foi possível consultar os estabelecimentos agora. '
          'Tente novamente.',
  };

  String get _chaveOrigem => _origem == null
      ? ''
      : '${_origem!.latitude.toStringAsFixed(3)},'
            '${_origem!.longitude.toStringAsFixed(3)}';

  void _textoMudou(String valor) {
    _espera?.cancel();
    final texto = _limpo(valor);
    if (texto.length < PesquisaLocalScreen.minimoCaracteres) {
      if (_modo == _Modo.sugestoes || _modo == _Modo.pesquisa) {
        setState(() {
          _geracao++;
          _modo = _Modo.inicio;
          _resultados = const [];
          _carregando = false;
          _erro = null;
        });
      }
      return;
    }
    _espera = Timer(PesquisaLocalScreen.espera, () {
      final chave = '$texto|$_chaveOrigem';
      _executar(_Modo.sugestoes, () async {
        final memo = _memoSugestoes[chave];
        if (memo != null) return (memo, null);
        final lista = await _repo.sugestoes(
          texto,
          sessao: _sessao,
          origem: _origem,
        );
        _memoSugestoes[chave] = lista;
        return (lista, null);
      });
    });
  }

  void _pesquisar() {
    _espera?.cancel();
    final texto = _limpo(_texto.text);
    if (texto.length < PesquisaLocalScreen.minimoCaracteres) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Digite pelo menos 3 letras do nome ou do endereço.'),
        ),
      );
      return;
    }
    FocusScope.of(context).unfocus();
    final origem = _origem;
    _executar(_Modo.pesquisa, () async {
      final p = await _repo.pesquisar(texto, origem: origem);
      return (p.resultados, p.regiao);
    });
  }

  Future<void> _usarLocalizacao() async {
    _espera?.cancel();
    FocusScope.of(context).unfocus();
    setState(() {
      _localizando = true;
      _falhaGps = null;
    });
    try {
      final origem = await widget.localizacao.atual();
      if (!mounted) return;
      setState(() {
        _origem = origem;
        _localizando = false;
      });
      _texto.clear();
      await _executar(
        _Modo.proximos,
        () async => (await _repo.proximos(origem), null),
      );
    } on LocalizacaoException catch (e) {
      if (!mounted) return;
      setState(() {
        _localizando = false;
        _falhaGps = e.falha;
      });
    }
  }

  Future<void> _executar(
    _Modo modo,
    Future<(List<ResultadoLocal>, String?)> Function() consulta,
  ) async {
    final geracao = ++_geracao;
    _repetir = () => _executar(modo, consulta);
    setState(() {
      _modo = modo;
      _carregando = true;
      _erro = null;
    });
    try {
      final (lista, regiao) = await consulta();
      if (!mounted || geracao != _geracao) return;
      setState(() {
        _resultados = lista;
        _regiao = regiao;
        _carregando = false;
      });
    } catch (e) {
      if (!mounted || geracao != _geracao) return;
      setState(() {
        _resultados = const [];
        _regiao = null;
        _carregando = false;
        _erro = _mensagem(e);
      });
    }
  }

  Future<void> _selecionar(ResultadoLocal r) async {
    if (_abrindo != null) return;
    final memo = _memoDetalhes[r.placeId];
    if (memo != null) {
      setState(() => _escolhido = memo);
      return;
    }
    final sessao = _modo == _Modo.sugestoes ? _sessao : null;
    setState(() => _abrindo = r.placeId);
    try {
      final local = await _repo.detalhes(r.placeId, sessao: sessao);
      if (!mounted) return;
      _memoDetalhes[r.placeId] = local;
      setState(() {
        _escolhido = local;
        _abrindo = null;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _abrindo = null);
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(_mensagem(e))));
    } finally {
      // A sessão do autocomplete termina nos detalhes: a próxima é nova.
      if (sessao != null) _sessao = novoUuid();
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    // Voltar na confirmação retorna à lista, sem fechar a pesquisa.
    canPop: _escolhido == null,
    onPopInvokedWithResult: (saiu, _) {
      if (!saiu) setState(() => _escolhido = null);
    },
    child: Scaffold(
      backgroundColor: AppColors.canvas,
      appBar: AppBar(
        title: Text(
          _escolhido == null ? 'Local da partida' : 'Confirme o local',
        ),
      ),
      body: SafeArea(
        child: _escolhido == null
            ? _pesquisa()
            : _Confirmacao(
                _escolhido!,
                onConfirmar: () => Navigator.of(context).pop(_escolhido),
                onOutro: () => setState(() => _escolhido = null),
              ),
      ),
    ),
  );

  Widget _pesquisa() => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 4),
        child: TextField(
          key: const Key('pesquisa-local'),
          controller: _texto,
          autofocus: true,
          textInputAction: TextInputAction.search,
          onChanged: _textoMudou,
          onSubmitted: (_) => _pesquisar(),
          decoration: InputDecoration(
            hintText: 'Nome, endereço, bairro ou cidade',
            prefixIcon: const Icon(Icons.search),
            suffixIcon: ValueListenableBuilder(
              valueListenable: _texto,
              builder: (_, valor, _) => valor.text.isEmpty
                  ? const SizedBox.shrink()
                  : IconButton(
                      tooltip: 'Limpar',
                      icon: const Icon(Icons.close),
                      onPressed: () {
                        _texto.clear();
                        _textoMudou('');
                      },
                    ),
            ),
          ),
        ),
      ),
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8),
        child: Row(
          children: [
            TextButton.icon(
              onPressed: _localizando ? null : _usarLocalizacao,
              icon: _localizando
                  ? const SizedBox.square(
                      dimension: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.my_location, size: 18),
              label: const Text('Perto de mim'),
            ),
            const Spacer(),
            TextButton(onPressed: _pesquisar, child: const Text('Pesquisar')),
          ],
        ),
      ),
      if (_falhaGps != null)
        _AvisoLocalizacao(
          _falhaGps!,
          onTentar: _usarLocalizacao,
          onConfiguracoes: () => _falhaGps == FalhaLocalizacao.servicoDesligado
              ? widget.localizacao.abrirConfiguracoesLocalizacao()
              : widget.localizacao.abrirConfiguracoesApp(),
        ),
      Expanded(child: _lista()),
    ],
  );

  Widget _lista() {
    if (_carregando) {
      return const Center(child: CircularProgressIndicator());
    }
    final padding = const EdgeInsets.fromLTRB(16, 8, 16, 16);
    if (_erro != null) {
      return ListView(
        padding: padding,
        children: [
          EmptyState(
            title: 'Pesquisa indisponível',
            message: _erro!,
            action: ActionButton(
              'Tentar novamente',
              icon: Icons.refresh,
              onPressed: _repetir,
            ),
          ),
        ],
      );
    }
    if (_modo == _Modo.inicio) {
      return ListView(
        padding: padding,
        children: const [
          Text(
            'Pesquise o estabelecimento onde será o jogo pelo nome (ex.: '
            'arena, quadra, clube), pelo endereço ou pela cidade, ou toque em '
            '"Perto de mim". Só é possível escolher estabelecimentos '
            'encontrados no Google Maps.',
            style: TextStyle(fontSize: 12, color: AppColors.muted, height: 1.5),
          ),
        ],
      );
    }
    if (_resultados.isEmpty) {
      return ListView(
        padding: padding,
        children: const [
          EmptyState(
            title: 'Nenhum estabelecimento encontrado',
            message: mensagemSemEstabelecimentos,
          ),
        ],
      );
    }
    final titulo = switch (_modo) {
      _Modo.proximos => 'Estabelecimentos perto de você',
      _Modo.pesquisa when _regiao != null => 'Estabelecimentos em $_regiao',
      _ => null,
    };
    return ListView.separated(
      padding: padding,
      itemCount: _resultados.length + (titulo == null ? 1 : 2),
      separatorBuilder: (_, _) => const SizedBox(height: 8),
      itemBuilder: (context, i) {
        if (titulo != null && i == 0) {
          return Text(
            titulo,
            style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13),
          );
        }
        final indice = i - (titulo == null ? 0 : 1);
        if (indice == _resultados.length) {
          return const Text(
            'Resultados do Google Maps',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 10, color: AppColors.muted),
          );
        }
        final r = _resultados[indice];
        return _ItemResultado(
          r,
          carregando: _abrindo == r.placeId,
          onTap: () => _selecionar(r),
        );
      },
    );
  }
}

class _ItemResultado extends StatelessWidget {
  const _ItemResultado(
    this.resultado, {
    required this.carregando,
    required this.onTap,
  });
  final ResultadoLocal resultado;
  final bool carregando;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final r = resultado;
    final linha = [?r.enderecoResumido, ?r.cidadeUf].join(' · ');
    return Material(
      color: Colors.white,
      shape: RoundedRectangleBorder(
        side: const BorderSide(color: AppColors.border),
        borderRadius: BorderRadius.circular(10),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Row(
            children: [
              Icon(
                r.esportivo ? Icons.sports_soccer : Icons.place_outlined,
                color: AppColors.green,
                size: 22,
              ),
              const SizedBox(width: 11),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      r.nome,
                      style: const TextStyle(
                        fontWeight: FontWeight.w700,
                        fontSize: 13,
                      ),
                    ),
                    if (linha.isNotEmpty)
                      Text(
                        linha,
                        style: const TextStyle(
                          fontSize: 11,
                          color: AppColors.muted,
                        ),
                      ),
                    if (r.distanciaMetros != null)
                      Text(
                        '${Formatos.distanciaMetros(r.distanciaMetros!)} '
                        'de você',
                        style: const TextStyle(
                          fontSize: 11,
                          color: AppColors.green,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              carregando
                  ? const SizedBox.square(
                      dimension: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.chevron_right, color: AppColors.muted),
            ],
          ),
        ),
      ),
    );
  }
}

class _AvisoLocalizacao extends StatelessWidget {
  const _AvisoLocalizacao(
    this.falha, {
    required this.onTentar,
    required this.onConfiguracoes,
  });
  final FalhaLocalizacao falha;
  final VoidCallback onTentar, onConfiguracoes;

  @override
  Widget build(BuildContext context) {
    final (rotulo, acao) = switch (falha) {
      FalhaLocalizacao.servicoDesligado => (
        'Ativar localização',
        onConfiguracoes,
      ),
      FalhaLocalizacao.negadaPermanentemente => (
        'Abrir configurações',
        onConfiguracoes,
      ),
      FalhaLocalizacao.negada ||
      FalhaLocalizacao.indisponivel => ('Tentar de novo', onTentar),
    };
    return Container(
      margin: const EdgeInsets.fromLTRB(16, 0, 16, 6),
      padding: const EdgeInsets.all(11),
      decoration: BoxDecoration(
        color: const Color(0xFFFFF6E5),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            falha.mensagem,
            style: const TextStyle(fontSize: 11, height: 1.45),
          ),
          Align(
            alignment: Alignment.centerRight,
            child: TextButton(onPressed: acao, child: Text(rotulo)),
          ),
        ],
      ),
    );
  }
}

/// Dados conferidos do estabelecimento e o mapa, antes de usar no anúncio.
class _Confirmacao extends StatelessWidget {
  const _Confirmacao(
    this.selecionado, {
    required this.onConfirmar,
    required this.onOutro,
  });
  final LocalSelecionado selecionado;
  final VoidCallback onConfirmar, onOutro;

  @override
  Widget build(BuildContext context) {
    final l = selecionado.local;
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Panel(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                l.nome,
                style: const TextStyle(
                  fontWeight: FontWeight.w800,
                  fontSize: 16,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                l.endereco,
                style: const TextStyle(fontSize: 12, height: 1.45),
              ),
              const SizedBox(height: 2),
              Text(
                [l.cidadeUf, if (l.cep != null) 'CEP ${l.cep}'].join(' · '),
                style: const TextStyle(fontSize: 11, color: AppColors.muted),
              ),
              const SizedBox(height: 12),
              MapaLocal(
                coordenadas: Coordenadas(l.latitude, l.longitude),
                nome: l.nome,
                altura: 220,
              ),
              const SizedBox(height: 6),
              const Text(
                'Dados do local: Google Maps',
                style: TextStyle(fontSize: 10, color: AppColors.muted),
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        ActionButton(
          'Usar este local',
          icon: Icons.check,
          expand: true,
          onPressed: onConfirmar,
        ),
        const SizedBox(height: 8),
        ActionButton(
          'Escolher outro',
          outline: true,
          expand: true,
          onPressed: onOutro,
        ),
      ],
    );
  }
}
