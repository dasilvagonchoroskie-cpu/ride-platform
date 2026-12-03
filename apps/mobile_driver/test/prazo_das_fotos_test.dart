// Motorista aprovado sem as fotos no sistema tem prazo para enviar (Evandro,
// 27/11/2026): o aplicativo mostra a data e, vencida, sai do ar.

import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mobile_driver/core/api/api_client.dart';
import 'package:mobile_driver/core/avisos.dart';
import 'package:mobile_driver/core/utils/formatters.dart';
import 'package:mobile_driver/data/models/driver_models.dart';
import 'package:mobile_driver/screens/perfil_screen.dart';
import 'package:mobile_driver/state/driver_state.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

http.Response _ok(Object data) => http.Response(
      jsonEncode({'success': true, 'data': data}),
      200,
      headers: {'content-type': 'application/json; charset=utf-8'},
    );

final _prazo = DateTime.utc(2030, 3, 9, 15).toIso8601String();

class _Servidor {
  _Servidor({this.documentos = const {}, this.cadastro = const {'status': 'APPROVED'}});

  final Map<String, dynamic> documentos;
  final Map<String, dynamic> cadastro;
  final saidas = <bool>[];

  late final cliente = MockClient((r) async {
    if (r.method == 'PATCH' && r.url.path == '/api/drivers/me/online') {
      saidas.add((jsonDecode(r.body) as Map)['isOnline'] as bool);
      return _ok(<String, dynamic>{});
    }
    if (r.url.path == '/api/documents/me') return _ok(documentos);
    if (r.url.path == '/api/drivers/me') return _ok(cadastro);
    if (r.url.path == '/api/vehicles/me') return _ok(<dynamic>[]);
    return _ok(<String, dynamic>{});
  });
}

DriverState _estado(_Servidor s, {bool conectado = false}) => DriverState(client: ApiClient(client: s.cliente))
  ..profile = DriverProfile(
    id: 'u1',
    name: 'Maria',
    phone: '+5564999990000',
    approval: DriverApproval.approved,
    isOnline: conectado,
  );

Future<void> _abrirDocumentos(WidgetTester tester, _Servidor s) async {
  tester.view.physicalSize = const Size(1080, 4000);
  tester.view.devicePixelRatio = 2;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ChangeNotifierProvider<DriverState>.value(
      value: _estado(s),
      child: MaterialApp(
        scaffoldMessengerKey: avisos,
        home: const Scaffold(body: SingleChildScrollView(child: DocumentosDoMotorista())),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Map<String, dynamic> _documentos({bool atrasado = false, List<Map<String, dynamic>> enviados = const []}) => {
      'documents': enviados,
      'aprovadoPelaCentral': true,
      'prazoDasFotos': _prazo,
      'fotosQueFaltam': ['CNH_FRONT', 'CRLV'],
      'fotosAtrasadas': atrasado,
    };

void main() {
  setUp(() => SharedPreferences.setMockInitialValues(
        {'ride.accessToken': 'token-de-teste', 'ride.refreshToken': 'refresh-de-teste'},
      ));

  test('data do prazo em dia/mes com dois algarismos', () {
    expect(diaMesNumerico(DateTime(2030, 3, 9)), '09/03');
  });

  testWidgets('dentro do prazo: mostra ate quando enviar so nas que faltam', (tester) async {
    await _abrirDocumentos(tester, _Servidor(documentos: _documentos()));
    expect(find.textContaining('Envie as fotos que faltam até 09/03'), findsOneWidget);
    expect(find.text('Envie até 09/03'), findsNWidgets(2));
    // As outras tres seguem como conferidas na Central.
    expect(find.text('Conferido pela Central'), findsNWidgets(3));
  });

  testWidgets('prazo vencido: avisa que nao recebe chamados', (tester) async {
    await _abrirDocumentos(tester, _Servidor(documentos: _documentos(atrasado: true)));
    expect(find.textContaining('Você não recebe chamados'), findsOneWidget);
    expect(find.text('Prazo vencido: envie esta foto'), findsNWidgets(2));
  });

  testWidgets('foto recusada dentro do prazo pede outra ate a data', (tester) async {
    await _abrirDocumentos(
      tester,
      _Servidor(
        documentos: _documentos(enviados: [
          {'type': 'CRLV', 'status': 'REJECTED', 'rejectionReason': 'Ilegivel'},
        ]),
      ),
    );
    expect(find.text('Rejeitado. Envie outra até 09/03'), findsOneWidget);
    expect(find.text('Envie até 09/03'), findsOneWidget);
  });

  testWidgets('servidor antigo (sem prazo) continua como antes', (tester) async {
    await _abrirDocumentos(tester, _Servidor(documentos: {'documents': <dynamic>[], 'aprovadoPelaCentral': true}));
    expect(find.byKey(const ValueKey('aviso-prazo-das-fotos')), findsNothing);
    expect(find.text('Conferido pela Central'), findsNWidgets(5));
  });

  testWidgets('prazo com data invalida nao quebra a tela', (tester) async {
    await _abrirDocumentos(
      tester,
      _Servidor(documentos: {..._documentos(), 'prazoDasFotos': 'amanha', 'fotosQueFaltam': null}),
    );
    expect(find.byKey(const ValueKey('aviso-prazo-das-fotos')), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('conectado com o prazo vencido: sai do ar e diz o motivo', (tester) async {
    final s = _Servidor(cadastro: {'status': 'APPROVED', 'fotosAtrasadas': true});
    final d = _estado(s, conectado: true);
    await tester.runAsync(d.sincronizarCadastro);
    expect(d.isOnline, isFalse);
    expect(s.saidas, [false]);
    expect(d.error, contains('prazo para enviar as fotos'));
    // Repetir a conferencia nao manda sair de novo.
    await tester.runAsync(d.sincronizarCadastro);
    expect(s.saidas, [false]);
  });

  testWidgets('conectado dentro do prazo: continua no ar', (tester) async {
    final s = _Servidor(cadastro: {'status': 'APPROVED', 'fotosAtrasadas': false});
    final d = _estado(s, conectado: true);
    await tester.runAsync(d.sincronizarCadastro);
    expect(d.isOnline, isTrue);
    expect(s.saidas, isEmpty);
  });
}
