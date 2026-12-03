// Primeira tela com "Entrar" e "Criar conta" (aprovado em 27/11/2026).

import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mobile_passenger/core/api/api_client.dart';
import 'package:mobile_passenger/core/theme/app_theme.dart';
import 'package:mobile_passenger/screens/email_login_screen.dart';
import 'package:mobile_passenger/screens/welcome_screen.dart';
import 'package:mobile_passenger/state/app_state.dart';
import 'package:mobile_passenger/state/auth_state.dart';
import 'package:mobile_passenger/state/config_state.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

ApiClient _api() => ApiClient(
      client: MockClient((r) async => http.Response(jsonEncode({'success': true, 'data': <String, dynamic>{}}), 200,
          headers: {'content-type': 'application/json; charset=utf-8'})),
    );

Widget _app(Widget tela) => MultiProvider(
      providers: [
        ChangeNotifierProvider(create: (_) => AppState()),
        ChangeNotifierProvider(create: (_) => ConfigState(client: _api())),
        ChangeNotifierProvider(create: (_) => AuthState(client: _api())),
      ],
      child: MaterialApp(theme: AppTheme.light, home: tela),
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('a primeira tela tem Entrar e Criar conta', (tester) async {
    await tester.pumpWidget(_app(const WelcomeScreen()));
    await tester.pump();
    expect(find.text('Entrar'), findsOneWidget);
    expect(find.text('Criar conta'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('tela pequena com letra grande: rola, sem cortar nada', (tester) async {
    tester.view.physicalSize = const Size(320, 480);
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = 1.6;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpWidget(_app(const WelcomeScreen()));
    await tester.pump();
    expect(tester.takeException(), isNull);
    await tester.ensureVisible(find.text('Criar conta'));
    await tester.pump();
    await tester.tap(find.text('Criar conta'));
    await tester.pumpAndSettle();
    expect(find.byType(EmailLoginScreen), findsOneWidget);
  });

  testWidgets('Criar conta: so o codigo no e-mail, sem opcao de senha, e volta', (tester) async {
    await tester.pumpWidget(_app(const WelcomeScreen()));
    await tester.pump();
    await tester.tap(find.text('Criar conta'));
    await tester.pumpAndSettle();
    expect(find.text('Receber código'), findsOneWidget);
    expect(find.text('Prefiro entrar com a minha senha'), findsNothing);
    expect(find.text('Senha'), findsNothing);

    // Campo vazio e e-mail invalido: avisa e nao segue.
    await tester.tap(find.text('Receber código'));
    await tester.pump();
    expect(find.text('Digite um e-mail válido.'), findsOneWidget);
    await tester.enterText(find.byType(TextField).first, 'sem-arroba');
    await tester.tap(find.text('Receber código'));
    await tester.pump();
    expect(find.text('Digite um e-mail válido.'), findsOneWidget);

    await tester.tap(find.byTooltip('Voltar'));
    await tester.pumpAndSettle();
    expect(find.byType(WelcomeScreen), findsOneWidget);
  });
}
