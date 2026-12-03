// A Visao Geral abre mostrando a cidade toda, e a legenda recolhe pela
// setinha (Evandro, 27/11/2026).

import 'dart:convert';

import 'package:central_app/core/api/api_client.dart';
import 'package:central_app/core/theme/central_theme.dart';
import 'package:central_app/data/painel.dart';
import 'package:central_app/painel/comuns.dart';
import 'package:central_app/painel/painel_state.dart';
import 'package:central_app/painel/visao_geral.dart';
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

Map<String, dynamic> _praca(String id, double lat, double lng) => {
      'id': id,
      'nome': id,
      'uf': 'GO',
      'latitude': lat,
      'longitude': lng,
      'raioKm': 20,
      'ativa': true,
    };

MockClient _servidor(List<Map<String, dynamic>> pracas) => MockClient((r) async {
      final Object dados = switch (r.url.path) {
        '/api/admin/eu' => {'dono': true, 'praca': null, 'pracaNome': null, 'pracas': pracas},
        // Dois motoristas colados um no outro, longe do centro da cidade.
        '/api/admin/dispatch/drivers' => {
            'items': [
              for (final i in [1, 2])
                {'driverId': 'm$i', 'name': 'M$i', 'latitude': -18.0500 - i / 10000, 'longitude': -49.4000},
            ],
          },
        '/api/admin/safety' || '/api/admin/pracas' => {'items': <dynamic>[]},
        _ => <String, dynamic>{},
      };
      return http.Response(
        jsonEncode({'success': true, 'data': dados}),
        200,
        headers: {'content-type': 'application/json; charset=utf-8'},
      );
    });

Future<void> _esperar(WidgetTester tester) async {
  for (var i = 0; i < 5; i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pumpAndSettle();
  }
}

Future<PainelState> _abrir(WidgetTester tester, List<Map<String, dynamic>> pracas) async {
  tester.view.physicalSize = const Size(1080, 2340);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  final painel = PainelState(PainelApi(ApiClient(client: _servidor(pracas))));
  await tester.runAsync(() async {
    await painel.carregarEu();
    await painel.atualizar();
  });
  await tester.pumpWidget(
    ChangeNotifierProvider<PainelState>.value(
      value: painel,
      child: MaterialApp(theme: CentralTheme.light, home: Scaffold(body: VisaoGeral(abrirDespacho: () {}))),
    ),
  );
  await _esperar(tester);
  return painel;
}

MapCamera _camera(WidgetTester tester) => tester.widget<FlutterMap>(find.byType(FlutterMap)).mapController!.camera;

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({'ride.accessToken': 'token-de-teste'});
    mostrarRuasNoMapa = false;
  });

  testWidgets('uma cidade so: abre na cidade, e nao colado nos motoristas', (tester) async {
    final painel = await _abrir(tester, [_praca('Goiatuba', -18.0125, -49.3547)]);
    expect(painel.cidadeDoMapa?.nome, 'Goiatuba');
    expect(painel.motoristas, hasLength(2));
    expect(_camera(tester).center.latitude, closeTo(-18.0125, 0.0001));
    expect(_camera(tester).center.longitude, closeTo(-49.3547, 0.0001));
    expect(_camera(tester).zoom, 13);

    // "Mostrar todos os carros" aproxima; "Ver a cidade toda" volta.
    await tester.tap(find.byTooltip('Mostrar todos os carros'));
    await tester.pumpAndSettle();
    expect(_camera(tester).center.latitude, closeTo(-18.05, 0.001));
    await tester.tap(find.byTooltip('Ver a cidade toda'));
    await tester.pumpAndSettle();
    expect(_camera(tester).center.latitude, closeTo(-18.0125, 0.0001));
    expect(_camera(tester).zoom, 13);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('duas cidades em "Todas": continua mostrando as cidades', (tester) async {
    final painel = await _abrir(tester, [_praca('Goiatuba', -18.0125, -49.3547), _praca('Itumbiara', -18.4192, -49.2158)]);
    expect(painel.cidadeDoMapa, isNull);
    expect(find.byTooltip('Ver a cidade toda'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('cidade sem posicao nao leva o mapa para o meio do oceano', (tester) async {
    final painel = await _abrir(tester, [_praca('Sem ponto', 0, 0)]);
    expect(painel.cidadeDoMapa, isNull);
    expect(_camera(tester).center.latitude, closeTo(-18.05, 0.001));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('legenda recolhe pela setinha e fica assim ao voltar', (tester) async {
    await _abrir(tester, const []);
    expect(find.text('Livre (online)'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('seta-da-legenda')));
    await _esperar(tester);
    expect(find.text('Livre (online)'), findsNothing);
    expect(find.text('Legenda'), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
    await _abrir(tester, const []);
    expect(find.text('Livre (online)'), findsNothing);

    // Toques repetidos voltam a abrir e fechar sem erro.
    for (var i = 0; i < 3; i++) {
      await tester.tap(find.byKey(const ValueKey('seta-da-legenda')));
      await tester.pump();
    }
    await _esperar(tester);
    expect(find.text('Livre (online)'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });
}
