// A Central aprova sem as fotos e escolhe o prazo para o motorista enviar
// (Evandro, 27/11/2026).

import 'dart:convert';

import 'package:central_app/core/api/api_client.dart';
import 'package:central_app/core/theme/central_theme.dart';
import 'package:central_app/data/painel.dart';
import 'package:central_app/painel/motoristas.dart';
import 'package:central_app/painel/painel_state.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

http.Response _ok(Object data) => http.Response(
      jsonEncode({'success': true, 'data': data}),
      200,
      headers: {'content-type': 'application/json; charset=utf-8'},
    );

Map<String, dynamic> _motorista({
  String status = 'PENDING',
  List<Map<String, dynamic>> fotos = const [],
  Map<String, dynamic> prazo = const {'prazoDasFotos': null, 'fotosQueFaltam': <String>[], 'fotosAtrasadas': false},
}) =>
    {
      'id': 'm1',
      'status': status,
      'documents': fotos,
      'cpf': '12345678909',
      'cnhNumber': '01234567890',
      'cnhCategory': 'B',
      'cnhExpiresAt': '2029-05-10T00:00:00.000Z',
      'wallet': {'balanceCents': 0},
      'user': {'name': 'Maria', 'phone': '+5564988887777', 'email': 'maria@exemplo.com'},
      ...prazo,
    };

class _Servidor {
  _Servidor(this.motorista);

  final Map<String, dynamic> motorista;
  final revisoes = <Map<String, dynamic>>[];

  late final cliente = MockClient((r) async {
    if (r.method == 'PATCH' && r.url.path == '/api/admin/drivers/m1/review') {
      revisoes.add(jsonDecode(r.body) as Map<String, dynamic>);
      return _ok(<String, dynamic>{});
    }
    if (r.url.path == '/api/admin/drivers/m1') return _ok(motorista);
    return _ok(<String, dynamic>{});
  });
}

Future<void> _esperar(WidgetTester tester) async {
  for (var i = 0; i < 5; i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pumpAndSettle();
  }
}

Future<void> _abrir(WidgetTester tester, _Servidor servidor) async {
  tester.view.physicalSize = const Size(1080, 9000);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ChangeNotifierProvider<PainelState>.value(
      value: PainelState(PainelApi(ApiClient(client: servidor.cliente))),
      child: MaterialApp(theme: CentralTheme.light, home: const DetalheMotorista(id: 'm1')),
    ),
  );
  await _esperar(tester);
}

Future<void> _tocar(WidgetTester tester, Finder alvo) async {
  await tester.ensureVisible(alvo);
  await tester.tap(alvo);
  await _esperar(tester);
}

Future<void> _digitar(WidgetTester tester, String chave, String texto) async {
  await tester.enterText(find.byKey(ValueKey(chave)), texto);
  await tester.pump();
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({'ride.accessToken': 'token-de-teste'}));

  test('o prazo aceito vai de 1 a 60 dias', () {
    expect(diasDePrazo('7'), 7);
    expect(diasDePrazo(' 60 '), 60);
    for (final ruim in ['', '0', '61', '-1', '2,5', 'sete']) {
      expect(diasDePrazo(ruim), isNull, reason: ruim);
    }
  });

  testWidgets('aprovar: pede anotacao e prazo, recusa vazio e manda os dias', (tester) async {
    final s = _Servidor(_motorista());
    await _abrir(tester, s);
    await _tocar(tester, find.widgetWithText(FilledButton, 'Aprovar'));

    // Vazio e prazo fora da faixa: nada e enviado.
    await _digitar(tester, 'prazo-das-fotos-dias', '90');
    await _tocar(tester, find.widgetWithText(FilledButton, 'Aprovar').last);
    expect(find.text('Descreva o que conferiu (pelo menos 10 letras).'), findsOneWidget);
    expect(find.text('Digite de 1 a 60 dias.'), findsOneWidget);
    expect(s.revisoes, isEmpty);

    await _digitar(tester, 'anotacao-da-aprovacao', 'Conferi CNH e carro na loja');
    await _digitar(tester, 'prazo-das-fotos-dias', '10');
    await _tocar(tester, find.widgetWithText(FilledButton, 'Aprovar').last);
    expect(s.revisoes, [
      {'status': 'APPROVED', 'reason': 'Conferi CNH e carro na loja', 'presentialCheck': true, 'prazoDiasFotos': 10},
    ]);
  });

  testWidgets('recusar continua pedindo so o motivo, sem prazo', (tester) async {
    final s = _Servidor(_motorista());
    await _abrir(tester, s);
    await _tocar(tester, find.text('Recusar cadastro'));
    expect(find.byKey(const ValueKey('prazo-das-fotos-dias')), findsNothing);
    await tester.enterText(find.byType(TextField).last, 'CNH vencida');
    await _tocar(tester, find.widgetWithText(FilledButton, 'Recusar cadastro').last);
    expect(s.revisoes, [
      {'status': 'REJECTED', 'reason': 'CNH vencida'},
    ]);
  });

  testWidgets('aprovado sem fotos: mostra o prazo e da mais prazo', (tester) async {
    final s = _Servidor(
      _motorista(
        status: 'APPROVED',
        fotos: [
          {'id': 'f1', 'type': 'PROFILE_PHOTO', 'status': 'APPROVED'},
          {'id': 'f2', 'type': 'CNH_FRONT', 'status': 'PENDING'},
          {'id': 'f3', 'type': 'CRLV', 'status': 'REJECTED'},
        ],
        prazo: {'prazoDasFotos': '2030-03-09T15:00:00.000Z', 'fotosQueFaltam': ['CRLV'], 'fotosAtrasadas': false},
      ),
    );
    await _abrir(tester, s);
    expect(find.text('Prazo para enviar as fotos: 09/03/2030.'), findsOneWidget);
    // Enviada e esperando conferencia nao conta como falta; recusada conta.
    final faltam = tester.widget<Text>(find.textContaining('Faltam:')).data!;
    expect(faltam, contains(nomeDoDocumento('CRLV')));
    expect(faltam, contains(nomeDoDocumento('VEHICLE_FRONT')));
    expect(faltam, isNot(contains(nomeDoDocumento('CNH_FRONT'))));

    await _tocar(tester, find.text('Dar mais prazo'));
    await _digitar(tester, 'novo-prazo-dias', '0');
    await _tocar(tester, find.text('Salvar prazo'));
    expect(find.text('Digite de 1 a 60 dias.'), findsOneWidget);
    expect(s.revisoes, isEmpty);
    await _digitar(tester, 'novo-prazo-dias', '15');
    await _tocar(tester, find.text('Salvar prazo'));
    expect(s.revisoes.single['status'], 'APPROVED');
    expect(s.revisoes.single['prazoDiasFotos'], 15);
  });

  testWidgets('prazo vencido e aprovado antigo sem prazo', (tester) async {
    await _abrir(
      tester,
      _Servidor(_motorista(
        status: 'APPROVED',
        prazo: {'prazoDasFotos': '2020-03-09T15:00:00.000Z', 'fotosQueFaltam': ['CRLV'], 'fotosAtrasadas': true},
      )),
    );
    expect(find.text('Prazo vencido em 09/03/2020: não recebe chamados.'), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
    await _abrir(tester, _Servidor(_motorista(status: 'APPROVED')));
    expect(find.text('Sem prazo para enviar as fotos.'), findsOneWidget);
    expect(find.text('Dar um prazo'), findsOneWidget);
  });

  testWidgets('servidor antigo (sem os campos) nao mostra o prazo', (tester) async {
    await _abrir(tester, _Servidor(_motorista(status: 'APPROVED', prazo: const {})));
    expect(find.textContaining('Faltam:'), findsNothing);
    expect(find.text('Dar um prazo'), findsNothing);
  });
}
