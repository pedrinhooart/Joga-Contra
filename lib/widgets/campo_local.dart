import 'package:flutter/material.dart';

import '../models/local_esportivo.dart';
import '../screens/pesquisa_local_screen.dart';
import '../services/localizacao.dart';
import '../theme/app_theme.dart';

/// Mensagem de validação: o anúncio não é publicado sem estabelecimento.
const mensagemLocalObrigatorio =
    'Escolha o local da partida na pesquisa de estabelecimentos.';

/// "Local da partida": só um estabelecimento encontrado no Google Places e
/// confirmado na [PesquisaLocalScreen]. Não há texto livre, endereço digitado
/// nem ponto marcado no mapa.
///
/// [selecionado] é o escolhido agora (com o comprovante para a API);
/// [atual], o local já gravado no anúncio em edição, mantido enquanto o
/// capitão não trocar nem remover.
class CampoLocal extends StatelessWidget {
  const CampoLocal({
    super.key,
    required this.selecionado,
    required this.atual,
    required this.onSelecionado,
    required this.onRemover,
    this.localizacao,
  });

  final LocalSelecionado? selecionado;
  final LocalDaPartida? atual;
  final ValueChanged<LocalSelecionado> onSelecionado;
  final VoidCallback onRemover;

  /// Só para testes: GPS simulado na pesquisa.
  final ServicoLocalizacao? localizacao;

  LocalDaPartida? get _exibido => selecionado?.local.localDaPartida ?? atual;

  Future<void> _pesquisar(
    BuildContext context,
    FormFieldState<void> campo,
  ) async {
    final escolhido = await PesquisaLocalScreen.abrir(
      context,
      localizacao: localizacao,
    );
    // Fechou sem escolher, ou o formulário saiu da tela enquanto pesquisava.
    if (escolhido == null || !campo.mounted) return;
    onSelecionado(escolhido);
    campo.didChange(null);
  }

  @override
  Widget build(BuildContext context) => FormField<void>(
    autovalidateMode: AutovalidateMode.onUserInteraction,
    validator: (_) => _exibido == null ? mensagemLocalObrigatorio : null,
    builder: (campo) {
      final local = _exibido;
      final erro = campo.errorText;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (local == null)
            _BotaoPesquisar(
              erro: erro != null,
              onTap: () => _pesquisar(context, campo),
            )
          else
            _LocalEscolhido(
              local,
              antigo: selecionado == null && !local.doGoogle,
              onAlterar: () => _pesquisar(context, campo),
              onRemover: () {
                onRemover();
                campo.didChange(null);
              },
            ),
          if (erro != null)
            Padding(
              padding: const EdgeInsets.only(left: 12, top: 6),
              child: Text(
                erro,
                style: TextStyle(
                  fontSize: 12,
                  color: Theme.of(context).colorScheme.error,
                ),
              ),
            ),
        ],
      );
    },
  );
}

class _BotaoPesquisar extends StatelessWidget {
  const _BotaoPesquisar({required this.erro, required this.onTap});
  final bool erro;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    child: InkWell(
      key: const Key('campo-local'),
      onTap: onTap,
      borderRadius: BorderRadius.circular(8),
      child: InputDecorator(
        isEmpty: true,
        decoration: InputDecoration(
          labelText: 'Local da partida',
          hintText: 'Pesquisar estabelecimento esportivo',
          floatingLabelBehavior: FloatingLabelBehavior.always,
          prefixIcon: const Icon(Icons.search),
          suffixIcon: const Icon(Icons.chevron_right),
          enabledBorder: erro
              ? OutlineInputBorder(
                  borderSide: BorderSide(
                    color: Theme.of(context).colorScheme.error,
                  ),
                )
              : null,
        ),
        child: const SizedBox.shrink(),
      ),
    ),
  );
}

class _LocalEscolhido extends StatelessWidget {
  const _LocalEscolhido(
    this.local, {
    required this.antigo,
    required this.onAlterar,
    required this.onRemover,
  });
  final LocalDaPartida local;
  final bool antigo;
  final VoidCallback onAlterar, onRemover;

  @override
  Widget build(BuildContext context) => Container(
    key: const Key('local-escolhido'),
    padding: const EdgeInsets.fromLTRB(12, 10, 4, 4),
    decoration: BoxDecoration(
      color: Colors.white,
      border: Border.all(color: antigo ? AppColors.border : AppColors.green),
      borderRadius: BorderRadius.circular(8),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Icon(
              antigo ? Icons.place_outlined : Icons.check_circle,
              size: 16,
              color: AppColors.green,
            ),
            const SizedBox(width: 6),
            Text(
              antigo ? 'Local atual' : 'Estabelecimento selecionado',
              style: const TextStyle(
                fontSize: 11,
                color: AppColors.green,
                fontWeight: FontWeight.w700,
              ),
            ),
          ],
        ),
        const SizedBox(height: 6),
        Text(
          local.nome,
          style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 14),
        ),
        if (local.enderecoCurto != null)
          Text(
            local.enderecoCurto!,
            style: const TextStyle(fontSize: 12, color: AppColors.ink),
          ),
        Text(
          local.cidadeUf,
          style: const TextStyle(fontSize: 11, color: AppColors.muted),
        ),
        if (antigo)
          const Padding(
            padding: EdgeInsets.only(top: 6, right: 8),
            child: Text(
              'Local cadastrado antes da pesquisa no Google. Ele continua '
              'valendo; para trocar, escolha um estabelecimento na pesquisa.',
              style: TextStyle(
                fontSize: 11,
                color: AppColors.muted,
                height: 1.4,
              ),
            ),
          ),
        Row(
          mainAxisAlignment: MainAxisAlignment.end,
          children: [
            TextButton(onPressed: onAlterar, child: const Text('Alterar')),
            TextButton(onPressed: onRemover, child: const Text('Remover')),
          ],
        ),
      ],
    ),
  );
}
