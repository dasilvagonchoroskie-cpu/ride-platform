// O motorista marca o que recebe, no cadastro e no perfil (Evandro, 27/11/2026).

import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mobile_driver/core/api/api_client.dart';
import 'package:mobile_driver/core/avisos.dart';
import 'package:mobile_driver/data/models/driver_models.dart';
import 'package:mobile_driver/screens/onboarding_screen.dart';
import 'package:mobile_driver/screens/perfil_screen.dart';
import 'package:mobile_driver/state/driver_state.dart';
import 'package:mobile_driver/widgets/formas_de_pagamento.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

http.Response _ok(Object data) => http.Response(
      jsonEncode({'success': true, 'data': data}),
      200,
      headers: {'content-type': 'application/json; charset=utf-8'},
    );

/// Guarda o que foi enviado em PATCH e responde como o servidor.
class _Servidor {
  _Servidor({this.formas = const ['CASH', 'PIX', 'CARD'], this.recusa = false});

  final List<String>? formas;
  final bool recusa;
  final enviados = <List<dynamic>>[];

  late final cliente = MockClient((r) async {
    if (r.method == 'PATCH' && r.url.path == '/api/drivers/me/formas-de-pagamento') {
      enviados.add((jsonDecode(r.body) as Map)['formasDePagamento'] as List);
      if (recusa) {
        return http.Response(jsonEncode({'success': false, 'error': {'message': 'Nao deu para salvar.'}}), 400,
            headers: {'content-type': 'application/json'});
      }
      return _ok(<String, dynamic>{});
    }
    if (r.url.path == '/api/drivers/me') {
      return _ok({'status': 'APPROVED', if (formas != null) 'formasDePagamento': formas});
    }
    return _ok(<String, dynamic>{});
  });
}

Future<void> _abrir(WidgetTester tester, _Servidor servidor, Widget tela) async {
  tester.view.physicalSize = const Size(1080, 6000);
  tester.view.devicePixelRatio = 2;
  addTearDown(tester.view.reset);
  final d = DriverState(client: ApiClient(client: servidor.cliente));
  d.profile = const DriverProfile(id: 'u1', name: 'Maria', phone: '+5564999990000');
  await tester.pumpWidget(
    ChangeNotifierProvider<DriverState>.value(
      value: d,
      child: MaterialApp(scaffoldMessengerKey: avisos, home: tela),
    ),
  );
  await tester.pumpAndSettle();
}

bool? _marcada(WidgetTester tester, String codigo) =>
    tester.widget<CheckboxListTile>(find.byKey(ValueKey('forma-$codigo'))).value;

Future<void> _tocar(WidgetTester tester, String codigo) async {
  await tester.ensureVisible(find.byKey(ValueKey('forma-$codigo')));
  await tester.tap(find.byKey(ValueKey('forma-$codigo')));
  await tester.pumpAndSettle();
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues(
        {'ride.accessToken': 'token-de-teste', 'ride.refreshToken': 'refresh-de-teste'},
      ));

  test('as escolhidas saem sempre na mesma ordem', () {
    expect(formasEmOrdem({'CARD', 'CASH', 'OUTRA'}), ['CASH', 'CARD']);
  });

  testWidgets('o cadastro comeca com as tres marcadas', (tester) async {
    await _abrir(tester, _Servidor(), const OnboardingScreen());
    expect([_marcada(tester, 'CASH'), _marcada(tester, 'PIX'), _marcada(tester, 'CARD')], [true, true, true]);
    await _tocar(tester, 'PIX');
    expect(_marcada(tester, 'PIX'), isFalse);
  });

  testWidgets('no perfil, desmarcar salva no servidor', (tester) async {
    final servidor = _Servidor();
    await _abrir(tester, servidor, const PerfilScreen());
    await _tocar(tester, 'CASH');
    expect(servidor.enviados, [
      ['PIX', 'CARD'],
    ]);
    expect(_marcada(tester, 'CASH'), isFalse);
  });

  testWidgets('nao deixa ficar sem nenhuma', (tester) async {
    final servidor = _Servidor(formas: const ['PIX']);
    await _abrir(tester, servidor, const PerfilScreen());
    await _tocar(tester, 'PIX');
    expect(servidor.enviados, isEmpty);
    expect(_marcada(tester, 'PIX'), isTrue);
    expect(find.text('Deixe pelo menos uma forma marcada.'), findsOneWidget);
  });

  testWidgets('se o servidor recusar, a marca volta e aparece o motivo', (tester) async {
    final servidor = _Servidor(recusa: true);
    await _abrir(tester, servidor, const PerfilScreen());
    await _tocar(tester, 'CARD');
    expect(_marcada(tester, 'CARD'), isTrue);
    expect(find.text('Nao deu para salvar.'), findsOneWidget);
  });

  testWidgets('com o servidor antigo o bloco nao aparece', (tester) async {
    await _abrir(tester, _Servidor(formas: null), const PerfilScreen());
    expect(find.text('Como você recebe'), findsNothing);
  });
}
