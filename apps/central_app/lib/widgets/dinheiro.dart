import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';

import '../core/theme/central_theme.dart';

/// Centavos como se escreve: 123456 -> "1.234,56".
String textoDeDinheiro(int cents) => NumberFormat('#,##0.00', 'pt_BR').format(cents / 100);

/// Campo de dinheiro (Evandro, 27/11/2026): comeca em 0,00 e os numeros
/// entram pelos centavos, da direita para a esquerda (5000 -> 0,05, 0,50,
/// 5,00, 50,00). Ninguem precisa digitar virgula, e um "50" nao vira
/// cinquenta reais sem querer.
class FormatoDeDinheiro extends TextInputFormatter {
  /// Ate 9.999.999,99.
  static const _maximoDeDigitos = 9;

  @override
  TextEditingValue formatEditUpdate(TextEditingValue antes, TextEditingValue depois) {
    final digitos = depois.text.replaceAll(RegExp(r'\D'), '').replaceFirst(RegExp(r'^0+'), '');
    if (digitos.length > _maximoDeDigitos) return antes;
    final texto = textoDeDinheiro(digitos.isEmpty ? 0 : int.parse(digitos));
    return TextEditingValue(text: texto, selection: TextSelection.collapsed(offset: texto.length));
  }
}

/// Texto de um campo de dinheiro, lido e escrito em centavos.
class ControleDeDinheiro extends TextEditingController {
  ControleDeDinheiro([int cents = 0]) : super(text: textoDeDinheiro(cents));

  int get cents => int.tryParse(text.replaceAll(RegExp(r'\D'), '')) ?? 0;

  set cents(int v) {
    final t = textoDeDinheiro(v);
    value = TextEditingValue(text: t, selection: TextSelection.collapsed(offset: t.length));
  }

  @override
  void clear() => cents = 0;
}

class CampoDinheiro extends StatelessWidget {
  const CampoDinheiro({super.key, required this.controller, required this.rotulo, this.ajuda, this.enabled, this.aoMudar});

  final ControleDeDinheiro controller;
  final String rotulo;
  final String? ajuda;
  final bool? enabled;
  final ValueChanged<int>? aoMudar;

  @override
  Widget build(BuildContext context) => TextField(
        controller: controller,
        enabled: enabled,
        keyboardType: TextInputType.number,
        inputFormatters: [FormatoDeDinheiro()],
        // O cursor fica sempre no fim: os numeros entram pela direita.
        onTap: () => controller.selection = TextSelection.collapsed(offset: controller.text.length),
        onChanged: aoMudar == null ? null : (_) => aoMudar!(controller.cents),
        style: AppText.body,
        decoration: InputDecoration(labelText: rotulo, prefixText: 'R\$ ', helperText: ajuda, helperMaxLines: 3),
      );
}
