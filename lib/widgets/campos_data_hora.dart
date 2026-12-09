import 'package:flutter/material.dart';
import '../core/formatters.dart';

/// Campos de data e horário escolhidos por calendário e relógio (nunca
/// digitados): os mesmos no formulário de anúncio e nos filtros da busca.

/// "16:00" (sempre 24 horas).
String textoHorario(TimeOfDay h) =>
    '${h.hour.toString().padLeft(2, '0')}:${h.minute.toString().padLeft(2, '0')}';

/// Calendário a partir de hoje (nada antes de hoje), até um ano à frente.
Future<DateTime?> escolherData(
  BuildContext context, {
  DateTime? atual,
  String titulo = 'Data da partida',
}) {
  final hoje = DateUtils.dateOnly(DateTime.now());
  return showDatePicker(
    context: context,
    initialDate: atual != null && !atual.isBefore(hoje) ? atual : hoje,
    firstDate: hoje,
    lastDate: DateTime(hoje.year + 1, hoje.month, hoje.day),
    helpText: titulo,
    cancelText: 'Cancelar',
    confirmText: 'OK',
    fieldLabelText: 'Data',
    fieldHintText: 'DD/MM/AAAA',
    errorFormatText: 'Use o formato DD/MM/AAAA',
    errorInvalidText: 'Escolha uma data de hoje em diante',
  );
}

/// Relógio sempre em 24 horas, independente da configuração do aparelho.
Future<TimeOfDay?> escolherHorario(
  BuildContext context, {
  TimeOfDay? atual,
  String titulo = 'Horário da partida',
}) => showTimePicker(
  context: context,
  initialTime: atual ?? const TimeOfDay(hour: 16, minute: 0),
  helpText: titulo,
  cancelText: 'Cancelar',
  confirmText: 'OK',
  hourLabelText: 'Hora',
  minuteLabelText: 'Minuto',
  errorInvalidText: 'Horário inválido',
  builder: (context, filho) => MediaQuery(
    data: MediaQuery.of(context).copyWith(alwaysUse24HourFormat: true),
    child: filho!,
  ),
);

/// Campo de data (DD/MM/AAAA): tocar abre o calendário; o teclado não abre.
/// Com [podeLimpar], um "x" apaga a data escolhida.
class CampoData extends StatelessWidget {
  const CampoData({
    super.key,
    required this.valor,
    required this.onChanged,
    this.rotulo = 'Data',
    this.tituloCalendario = 'Data da partida',
    this.podeLimpar = false,
    this.validator,
  });

  final DateTime? valor;
  final ValueChanged<DateTime?> onChanged;
  final String rotulo, tituloCalendario;
  final bool podeLimpar;
  final FormFieldValidator<String>? validator;

  @override
  Widget build(BuildContext context) => _CampoSeletor(
    texto: valor == null ? '' : Formatos.dataNumerica(valor!),
    rotulo: rotulo,
    dica: 'DD/MM/AAAA',
    icone: Icons.calendar_today_outlined,
    rotuloLimpar: 'Limpar data',
    onLimpar: podeLimpar && valor != null ? () => onChanged(null) : null,
    validator: validator,
    onTap: () async {
      final escolhida = await escolherData(
        context,
        atual: valor,
        titulo: tituloCalendario,
      );
      if (escolhida != null) onChanged(escolhida);
    },
  );
}

/// Campo de horário (HH:mm, 24 horas): tocar abre o relógio.
class CampoHorario extends StatelessWidget {
  const CampoHorario({
    super.key,
    required this.valor,
    required this.onChanged,
    this.rotulo = 'Horário',
    this.tituloRelogio = 'Horário da partida',
    this.podeLimpar = false,
    this.validator,
  });

  final TimeOfDay? valor;
  final ValueChanged<TimeOfDay?> onChanged;
  final String rotulo, tituloRelogio;
  final bool podeLimpar;
  final FormFieldValidator<String>? validator;

  @override
  Widget build(BuildContext context) => _CampoSeletor(
    texto: valor == null ? '' : textoHorario(valor!),
    rotulo: rotulo,
    dica: 'HH:mm',
    icone: Icons.schedule,
    rotuloLimpar: 'Limpar horário',
    onLimpar: podeLimpar && valor != null ? () => onChanged(null) : null,
    validator: validator,
    onTap: () async {
      final escolhido = await escolherHorario(
        context,
        atual: valor,
        titulo: tituloRelogio,
      );
      if (escolhido != null) onChanged(escolhido);
    },
  );
}

/// Campo só de leitura que abre um seletor ao ser tocado. Sem controller: o
/// campo é recriado (chave = texto) quando o valor muda, sem notificar o Form
/// no meio de um build.
class _CampoSeletor extends StatelessWidget {
  const _CampoSeletor({
    required this.texto,
    required this.rotulo,
    required this.dica,
    required this.icone,
    required this.rotuloLimpar,
    required this.onTap,
    this.onLimpar,
    this.validator,
  });

  final String texto, rotulo, dica, rotuloLimpar;
  final IconData icone;
  final VoidCallback onTap;
  final VoidCallback? onLimpar;
  final FormFieldValidator<String>? validator;

  @override
  Widget build(BuildContext context) => TextFormField(
    key: ValueKey('$rotulo:$texto'),
    initialValue: texto,
    readOnly: true,
    onTap: onTap,
    validator: validator,
    decoration: InputDecoration(
      labelText: rotulo,
      hintText: dica,
      suffixIcon: onLimpar == null
          ? Icon(icone)
          : IconButton(
              tooltip: rotuloLimpar,
              icon: const Icon(Icons.close),
              onPressed: onLimpar,
            ),
    ),
  );
}
