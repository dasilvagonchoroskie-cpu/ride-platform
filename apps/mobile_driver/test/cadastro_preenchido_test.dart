// Quem ja tem cadastro no app do passageiro abre o do motorista com os dados
// preenchidos, mesmo depois de o aplicativo fechar (Evandro, 27/11/2026).

import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mobile_driver/core/api/api_client.dart';
import 'package:mobile_driver/core/utils/cidade.dart';
import 'package:mobile_driver/data/models/driver_models.dart';
import 'package:mobile_driver/screens/onboarding_screen.dart';
import 'package:mobile_driver/state/driver_state.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

http.Response _ok(Object data) => http.Response(
      jsonEncode({'success': true, 'data': data}),
      200,
      headers: {'content-type': 'application/json; charset=utf-8'},
    );

MockClient _servidor({bool semRede = false}) => MockClient((r) async {
      if (semRede) throw http.ClientException('sem rede');
      if (r.url.path == '/api/auth/me') {
        return _ok({
          'name': 'Maria da Silva',
          'email': 'maria@exemplo.com',
          'cpf': '52998224725',
          'phone': '+5564999990000',
          'cidade': 'Goiatuba',
        });
      }
      if (r.url.path == '/api/app/config') {
        return _ok({
          'pracas': [
            {'id': 'goiatuba', 'nome': 'Goiatuba', 'uf': 'GO'},
            {'id': 'teutonia', 'nome': 'Teutônia', 'uf': 'RS'},
          ],
        });
      }
      return _ok(<String, dynamic>{});
    });

Future<void> _abrir(WidgetTester tester, MockClient servidor) async {
  tester.view.physicalSize = const Size(1080, 4000);
  tester.view.devicePixelRatio = 2;
  addTearDown(tester.view.reset);
  final d = DriverState(client: ApiClient(client: servidor));
  // Como depois de reabrir o aplicativo: sem e-mail nem CPF na memoria.
  d.profile = const DriverProfile(id: 'u1', name: 'Motorista 1234', phone: '+5564999990000');
  await tester.pumpWidget(
    ChangeNotifierProvider<DriverState>.value(value: d, child: const MaterialApp(home: OnboardingScreen())),
  );
  await tester.pumpAndSettle();
}

String _texto(WidgetTester tester, String valor) =>
    find.text(valor, skipOffstage: false).evaluate().isEmpty ? '' : valor;

void main() {
  setUp(() => SharedPreferences.setMockInitialValues(
        {'ride.accessToken': 'token-de-teste', 'ride.refreshToken': 'refresh-de-teste'},
      ));

  test('Cidade da conta casa com a cidade de trabalho', () {
    const pracas = [(id: 'goiatuba', nome: 'Goiatuba - GO'), (id: 'teutonia', nome: 'Teutônia - RS')];
    expect(pracaDaCidade('Goiatuba', pracas), 'goiatuba');
    expect(pracaDaCidade('goiatuba - go', pracas), 'goiatuba');
    expect(pracaDaCidade('TEUTONIA', pracas), 'teutonia');
    expect(pracaDaCidade('Uberlândia', pracas), isNull);
    expect(pracaDaCidade('', pracas), isNull);
    expect(pracaDaCidade(null, pracas), isNull);
    // Mesmo nome em dois estados: nao escolhe sozinho.
    expect(pracaDaCidade('Bom Jesus', const [(id: 'a', nome: 'Bom Jesus - GO'), (id: 'b', nome: 'Bom Jesus - RS')]), isNull);
  });

  testWidgets('Preenche nome, e-mail, CPF e cidade com a conta do servidor', (tester) async {
    await _abrir(tester, _servidor());
    expect(_texto(tester, 'Maria da Silva'), 'Maria da Silva');
    expect(_texto(tester, 'maria@exemplo.com'), 'maria@exemplo.com');
    expect(_texto(tester, '529.982.247-25'), '529.982.247-25');
    final chip = tester.widget<ChoiceChip>(find.widgetWithText(ChoiceChip, 'Goiatuba - GO'));
    expect(chip.selected, isTrue);
  });

  testWidgets('Sem internet a tela abre normalmente, com os campos vazios', (tester) async {
    await _abrir(tester, _servidor(semRede: true));
    // Deixa terminar as novas tentativas do cliente quando nao ha rede.
    await tester.pump(const Duration(seconds: 15));
    await tester.pumpAndSettle();
    expect(find.text('Seus dados'), findsOneWidget);
    expect(find.text('maria@exemplo.com'), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
