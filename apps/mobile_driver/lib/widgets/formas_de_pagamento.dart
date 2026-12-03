import 'package:flutter/material.dart';

/// O que o motorista pode receber: codigo do servidor e o nome na tela.
const formasQueOMotoristaRecebe = [
  ('CASH', 'Dinheiro'),
  ('PIX', 'Pix'),
  ('CARD', 'Cartão (débito ou crédito, na sua maquininha)'),
];

/// As escolhidas, sempre na mesma ordem.
List<String> formasEmOrdem(Set<String> escolhidas) => [
      for (final (codigo, _) in formasQueOMotoristaRecebe)
        if (escolhidas.contains(codigo)) codigo,
    ];

/// Caixas de marcar usadas no cadastro e no perfil.
class EscolhaDeFormas extends StatelessWidget {
  const EscolhaDeFormas({super.key, required this.escolhidas, required this.aoMudar});

  final Set<String> escolhidas;

  /// Nulo = travado (salvando).
  final ValueChanged<Set<String>>? aoMudar;

  @override
  Widget build(BuildContext context) {
    final mudar = aoMudar;
    return Material(
      type: MaterialType.transparency,
      child: Column(
        children: [
          for (final (codigo, nome) in formasQueOMotoristaRecebe)
            CheckboxListTile(
              key: ValueKey('forma-$codigo'),
              contentPadding: EdgeInsets.zero,
              dense: true,
              controlAffinity: ListTileControlAffinity.leading,
              title: Text(nome),
              value: escolhidas.contains(codigo),
              onChanged: mudar == null
                  ? null
                  : (marcada) => mudar(marcada == true ? {...escolhidas, codigo} : ({...escolhidas}..remove(codigo))),
            ),
        ],
      ),
    );
  }
}
