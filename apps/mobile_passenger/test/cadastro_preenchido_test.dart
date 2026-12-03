// Quem ja se cadastrou no app do motorista abre o do passageiro com os dados
// preenchidos (Evandro, 27/11/2026).

import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mobile_passenger/core/api/api_client.dart';
import 'package:mobile_passenger/data/models/models.dart';
import 'package:mobile_passenger/screens/signup_screen.dart';
import 'package:mobile_passenger/state/app_state.dart';
import 'package:mobile_passenger/state/auth_state.dart';
import 'package:mobile_passenger/state/config_state.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

MockClient _servidor() => MockClient((r) async {
      final dados = r.url.path == '/api/auth/me'
          ? {
              'id': 'u1',
              'name': 'Maria da Silva',
              'phone': '+5564999990000',
              'email': 'maria@exemplo.com',
              'cpf': '52998224725',
            }
          : <String, dynamic>{'cidades': <String>[]};
      return http.Response(jsonEncode({'success': true, 'data': dados}), 200,
          headers: {'content-type': 'application/json; charset=utf-8'});
    });

Future<void> _abrir(WidgetTester tester, Completer<void> liberar) async {
  tester.view.physicalSize = const Size(360, 2400);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final servidor = _servidor();
  final api = ApiClient(
    client: MockClient((r) async {
      if (r.url.path == '/api/auth/me') await liberar.future;
      return http.Response.fromStream(await servidor.send(http.Request(r.method, r.url)));
    }),
  );
  final auth = AuthState(client: api)
    ..user = const UserProfile(id: 'u1', name: 'Passageiro 1234', phone: '', telefonePendente: true);
  await tester.pumpWidget(
    MultiProvider(
      providers: [
        ChangeNotifierProvider<AppState>(create: (_) => AppState(client: api)..dataSource = DataSource.api),
        ChangeNotifierProvider<AuthState>.value(value: auth),
        ChangeNotifierProvider<ConfigState>(create: (_) => ConfigState(client: api)),
      ],
      child: const MaterialApp(home: SignupScreen()),
    ),
  );
  await tester.pump();
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({'ride.accessToken': 'token', 'ride.refreshToken': 'refresh'}));

  testWidgets('Completa os campos com a conta do servidor', (tester) async {
    final liberar = Completer<void>()..complete();
    await _abrir(tester, liberar);
    await tester.pumpAndSettle();
    expect(find.text('Maria da Silva'), findsOneWidget);
    expect(find.text('maria@exemplo.com'), findsOneWidget);
    expect(find.text('529.982.247-25'), findsOneWidget);
  });

  testWidgets('Nao apaga o que a pessoa ja digitou enquanto o servidor responde', (tester) async {
    final liberar = Completer<void>();
    await _abrir(tester, liberar);
    await tester.enterText(find.byType(TextField).first, 'Maria Souza');
    liberar.complete();
    await tester.pumpAndSettle();
    expect(find.text('Maria Souza'), findsOneWidget);
    expect(find.text('Maria da Silva'), findsNothing);
    expect(find.text('529.982.247-25'), findsOneWidget);
  });
}
