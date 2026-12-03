import 'package:central_app/widgets/dinheiro.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// Digita (ou apaga) como no teclado: sempre no fim do texto.
TextEditingValue _teclar(TextEditingValue v, String tecla) => FormatoDeDinheiro().formatEditUpdate(
      v,
      TextEditingValue(text: tecla == '<' ? v.text.substring(0, v.text.length - 1) : v.text + tecla),
    );

List<String> _sequencia(String teclas) {
  var v = TextEditingValue(text: textoDeDinheiro(0));
  return [for (final t in teclas.split('')) (v = _teclar(v, t)).text];
}

void main() {
  test('os numeros entram pelos centavos, da direita para a esquerda', () {
    expect(_sequencia('5000'), ['0,05', '0,50', '5,00', '50,00']);
    expect(_sequencia('1250'), ['0,01', '0,12', '1,25', '12,50']);
    expect(_sequencia('123456'), ['0,01', '0,12', '1,23', '12,34', '123,45', '1.234,56']);
  });

  test('apagar volta um digito; zero a esquerda, letra e virgula nao contam', () {
    expect(_sequencia('125<<<<'), ['0,01', '0,12', '1,25', '0,12', '0,01', '0,00', '0,00']);
    expect(_sequencia('00,a5'), ['0,00', '0,00', '0,00', '0,00', '0,05']);
  });

  test('teto de 9.999.999,99: o digito a mais e ignorado', () {
    expect(_sequencia('9999999999').last, '9.999.999,99');
  });

  test('colar um valor escrito aproveita os digitos', () {
    final r = FormatoDeDinheiro().formatEditUpdate(TextEditingValue.empty, const TextEditingValue(text: 'R\$ 1.234,56'));
    expect(r.text, '1.234,56');
    expect(r.selection.baseOffset, r.text.length);
  });

  test('controle le e escreve em centavos', () {
    final c = ControleDeDinheiro(1250);
    expect(c.text, '12,50');
    expect(c.cents, 1250);
    c.cents = 100000;
    expect(c.text, '1.000,00');
    c.clear();
    expect(c.text, '0,00');
    expect(c.cents, 0);
  });

  testWidgets('campo: comeca em 0,00 e avisa o valor em centavos', (tester) async {
    final c = ControleDeDinheiro();
    final vistos = <int>[];
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: CampoDinheiro(controller: c, rotulo: 'Valor', aoMudar: vistos.add))));
    expect(find.text('0,00'), findsOneWidget);
    await tester.enterText(find.byType(TextField), '5000');
    await tester.pump();
    expect(c.text, '50,00');
    await tester.enterText(find.byType(TextField), '');
    await tester.pump();
    expect(c.text, '0,00');
    expect(vistos, [5000, 0]);
  });
}
