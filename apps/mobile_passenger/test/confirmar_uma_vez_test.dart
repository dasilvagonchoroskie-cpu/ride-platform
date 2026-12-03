// Evandro (03/12/2026): o motorista ja tinha tocado e o passageiro continuava
// em "Confirmar viagem". Depois de pedida, a corrida nao pode deixar nenhuma
// confirmacao na tela: nem repetida, nem com a resposta perdida ou atrasada.

import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mobile_passenger/core/api/api_client.dart';
import 'package:mobile_passenger/core/avisos.dart';
import 'package:mobile_passenger/core/utils/geo.dart';
import 'package:mobile_passenger/data/repositories/ride_repository.dart';
import 'package:mobile_passenger/screens/confirm_screen.dart';
import 'package:mobile_passenger/screens/home_screen.dart';
import 'package:mobile_passenger/state/app_state.dart';
import 'package:mobile_passenger/state/auth_state.dart';
import 'package:mobile_passenger/state/config_state.dart';
import 'package:mobile_passenger/state/ride_state.dart';
import 'package:mobile_passenger/widgets/ride_map.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _goiatuba = Coords(-18.0125, -49.3547);
const _uberlandia = Coords(-18.9141, -48.2749);

Map<String, dynamic> _orcamento() => {
      'flag': 'DIURNA',
      'estimatedFareCents': 57204,
      'discountCents': 0,
      'totalToPayCents': 57204,
      'category': 'CARRO',
      'moto': false,
      'baseFareCents': 1000,
      'distanceCents': 56204,
      'distanceMeters': 201300,
      'durationSeconds': 8040,
      'chargedDistanceMeters': 200000,
      'minFareApplied': false,
      'cobranca': 'TAXIMETRO',
      'semDestino': false,
      'paradas': 0,
      'opcoes': const [],
    };

Map<String, dynamic> _corrida() => {
      'id': '11111111-1111-1111-1111-111111111111',
      'code': 'AB12CD',
      'status': 'SEARCHING',
      'pickupAddress': 'Rua das Flores, 100',
      'pickupLat': -18.0125,
      'pickupLng': -49.3547,
      'dropoffAddress': 'Uberlândia - MG',
      'dropoffLat': -18.9141,
      'dropoffLng': -48.2749,
      'estimatedFareCents': 57204,
      'fareFlag': 'DIURNA',
      'paymentMethodType': 'CASH',
      'pin': '1234',
    };

http.Response _ok(Object? dados) => http.Response(jsonEncode({'success': true, 'data': dados}), 200,
    headers: {'content-type': 'application/json; charset=utf-8'});

http.Response _erro(int status, String mensagem, http.BaseRequest pedido) => http.Response(
    jsonEncode({
      'success': false,
      'error': {'code': 'BUSINESS', 'message': mensagem},
    }),
    status,
    headers: {'content-type': 'application/json; charset=utf-8'},
    request: pedido);

/// Servidor de mentira, com a internet que o teste quiser.
class _Servidor {
  /// A corrida existe no servidor.
  bool temCorrida = false;

  /// Sem internet nenhuma (toda chamada falha).
  bool semInternet = false;

  /// POST /rides cria a corrida, mas a resposta se perde no caminho.
  bool perderResposta = false;

  /// POST /rides cria a corrida, mas a resposta demora (fica pendurada).
  Completer<void>? segurarPedido;

  /// Recusa do servidor ao pedir (regra de negocio).
  String? recusa;
  int statusDaRecusa = 422;

  /// Preco fica pendurado ate o teste soltar.
  Completer<void>? segurarPreco;
  bool precoFalha = false;

  /// Endereco do embarque demora.
  Completer<void>? segurarEndereco;

  int pedidos = 0;
  int precos = 0;
  Map<String, dynamic>? ultimoPedido;

  late final http.Client cliente = MockClient((r) async {
    if (semInternet) throw http.ClientException('sem internet');
    final caminho = r.url.path;
    if (caminho.endsWith('/rides/estimate')) {
      precos++;
      if (segurarPreco != null) await segurarPreco!.future;
      if (precoFalha) throw http.ClientException('sem internet');
      return _ok(_orcamento());
    }
    if (r.method == 'POST' && caminho.endsWith('/rides')) {
      pedidos++;
      ultimoPedido = jsonDecode(r.body) as Map<String, dynamic>;
      if (recusa != null) return _erro(statusDaRecusa, recusa!, r);
      temCorrida = true;
      if (perderResposta) throw http.ClientException('conexao caiu');
      if (segurarPedido != null) await segurarPedido!.future;
      return _ok({'ride': _corrida()});
    }
    if (caminho.endsWith('/rides/current')) return _ok({'ride': temCorrida ? _corrida() : null});
    if (caminho.endsWith('/rides/11111111-1111-1111-1111-111111111111')) return _ok({'ride': _corrida()});
    if (caminho.endsWith('/geo/reverse')) {
      if (segurarEndereco != null) await segurarEndereco!.future;
      return _ok({'address': 'Rua das Flores, 100', 'fullAddress': 'Rua das Flores, 100 - Goiatuba - GO', 'latitude': -18.0125, 'longitude': -49.3547});
    }
    if (caminho.endsWith('/nearby-drivers') || caminho.endsWith('/destinos') || caminho.endsWith('/addresses')) {
      return _ok(const []);
    }
    return _ok(const {});
  });
}

Future<void> _passar(WidgetTester tester, [Duration quanto = const Duration(seconds: 1)]) async {
  const passo = Duration(milliseconds: 100);
  for (var t = Duration.zero; t < quanto; t += passo) {
    await tester.pump(passo);
  }
}

int _confirmacoes() => find.byType(ConfirmScreen, skipOffstage: false).evaluate().length;

class _Palco {
  _Palco(this.app, this.corridas);
  final AppState app;
  final RideState corridas;
}

Future<_Palco> _montar(WidgetTester tester, _Servidor servidor, Widget inicio) async {
  tester.view.physicalSize = const Size(1080, 2340);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  final api = ApiClient(client: servidor.cliente);
  final app = AppState(client: api)
    ..coords = _goiatuba
    ..localizacaoReal = true;
  final corridas = RideState(repository: RideRepository(client: api, demo: false));
  await tester.pumpWidget(
    MultiProvider(
      providers: [
        ChangeNotifierProvider<AppState>.value(value: app),
        ChangeNotifierProvider<AuthState>(create: (_) => AuthState(client: api)),
        ChangeNotifierProvider<RideState>.value(value: corridas),
        ChangeNotifierProvider<ConfigState>(create: (_) => ConfigState(client: api)),
      ],
      child: MaterialApp(
        scaffoldMessengerKey: avisos,
        locale: const Locale('pt', 'BR'),
        supportedLocales: const [Locale('pt', 'BR')],
        localizationsDelegates: const [
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        home: inicio,
      ),
    ),
  );
  await _passar(tester);
  return _Palco(app, corridas);
}

Future<void> _desmontar(WidgetTester tester, _Palco palco) async {
  await tester.pumpWidget(const SizedBox());
  palco.corridas.dispose();
  await tester.pump(const Duration(seconds: 70));
}

/// Tela inicial simples que abre [quantas] confirmacoes, uma sobre a outra.
Widget _inicioComConfirmacao({int quantas = 1}) => Builder(
      builder: (context) => Scaffold(
        body: Center(
          child: TextButton(
            onPressed: () {
              for (var i = 0; i < quantas; i++) {
                Navigator.of(context).push(MaterialPageRoute<void>(
                  builder: (_) => const ConfirmScreen(destination: _uberlandia, address: 'Uberlândia - MG'),
                ));
              }
            },
            child: const Text('inicio'),
          ),
        ),
      ),
    );

Future<_Palco> _naConfirmacao(WidgetTester tester, _Servidor servidor, {int quantas = 1}) async {
  final palco = await _montar(tester, servidor, _inicioComConfirmacao(quantas: quantas));
  await tester.runAsync(() => palco.corridas.estimate(_goiatuba, _uberlandia, dropoffAddress: 'Uberlândia - MG'));
  await tester.tap(find.text('inicio'));
  await _passar(tester);
  return palco;
}

Future<void> _confirmar(WidgetTester tester) async {
  await tester.tap(find.text('Confirmar corrida'));
  await tester.pump();
}

Future<void> _escolherSemDestino(WidgetTester tester) async {
  await tester.tap(find.text('Buscar destino'), warnIfMissed: false);
  await _passar(tester);
  final opcao = find.text('Ir sem destino');
  if (opcao.evaluate().isEmpty) return; // a busca nem abriu (tela ocupada)
  await tester.tap(opcao);
  await _passar(tester);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() {
    mostrarRuasNoMapa = false;
    SharedPreferences.setMockInitialValues({'ride.accessToken': 'token-de-teste'});
  });

  testWidgets('Escolher o destino duas vezes com a internet lenta abre UMA confirmacao so', (tester) async {
    final servidor = _Servidor()..segurarPreco = Completer<void>();
    final palco = await _montar(tester, servidor, const HomeScreen());

    await _escolherSemDestino(tester);
    // Enquanto calcula, a tela avisa e nao deixa pedir outra.
    expect(find.text('Calculando o preço…'), findsOneWidget);
    await _escolherSemDestino(tester);
    servidor.segurarPreco!.complete();
    await _passar(tester, const Duration(seconds: 2));

    expect(servidor.precos, 1);
    expect(_confirmacoes(), 1);
    expect(find.text('Calculando o preço…'), findsNothing);
    await _desmontar(tester, palco);
  });

  testWidgets('Cancelar enquanto calcula nao abre a confirmacao depois', (tester) async {
    final servidor = _Servidor()..segurarPreco = Completer<void>();
    final palco = await _montar(tester, servidor, const HomeScreen());

    await _escolherSemDestino(tester);
    await tester.tap(find.text('Cancelar'));
    await tester.pump();
    servidor.segurarPreco!.complete();
    await _passar(tester, const Duration(seconds: 2));

    expect(_confirmacoes(), 0);
    expect(find.text('Buscar destino'), findsOneWidget);
    await _desmontar(tester, palco);
  });

  testWidgets('Sem preco (internet caiu) nao abre a confirmacao', (tester) async {
    final servidor = _Servidor()..precoFalha = true;
    final palco = await _montar(tester, servidor, const HomeScreen());

    await _escolherSemDestino(tester);
    await _passar(tester, const Duration(seconds: 5));

    expect(_confirmacoes(), 0);
    expect(find.textContaining('Sem conexão'), findsWidgets);
    await _desmontar(tester, palco);
  });

  testWidgets('Duas confirmacoes abertas: confirmar uma fecha as duas', (tester) async {
    final servidor = _Servidor();
    final palco = await _naConfirmacao(tester, servidor, quantas: 2);
    expect(_confirmacoes(), 2);

    await _confirmar(tester);
    await _passar(tester, const Duration(seconds: 2));

    expect(servidor.pedidos, 1);
    expect(_confirmacoes(), 0);
    expect(find.text('inicio'), findsOneWidget);
    await _desmontar(tester, palco);
  });

  testWidgets('Resposta perdida no caminho: acha a corrida e sai da confirmacao, sem pedir de novo', (tester) async {
    final servidor = _Servidor()..perderResposta = true;
    final palco = await _naConfirmacao(tester, servidor);

    await _confirmar(tester);
    await _passar(tester, const Duration(seconds: 6));

    expect(servidor.pedidos, 1);
    expect(_confirmacoes(), 0);
    expect(palco.corridas.activeRide?.id, _corrida()['id']);
    expect(find.textContaining('não foi pedida'), findsNothing);
    await _desmontar(tester, palco);
  });

  testWidgets('Resposta atrasada: em poucos segundos sai da confirmacao', (tester) async {
    final servidor = _Servidor()..segurarPedido = Completer<void>();
    final palco = await _naConfirmacao(tester, servidor);

    await _confirmar(tester);
    await _passar(tester, const Duration(seconds: 7));

    expect(_confirmacoes(), 0);
    expect(palco.corridas.activeRide, isNotNull);
    servidor.segurarPedido!.complete(); // a resposta chega depois, sem estragar nada
    await _passar(tester, const Duration(seconds: 2));
    expect(find.text('inicio'), findsOneWidget);
    await _desmontar(tester, palco);
  });

  testWidgets('Sem internet: avisa que nao deu para saber e sai sozinha quando a conexao volta', (tester) async {
    final servidor = _Servidor();
    final palco = await _naConfirmacao(tester, servidor);
    servidor.semInternet = true;

    await _confirmar(tester);
    await _passar(tester, const Duration(seconds: 8));
    expect(_confirmacoes(), 1);
    expect(find.textContaining('não deu para saber'), findsWidgets);

    servidor
      ..semInternet = false
      ..temCorrida = true;
    await _passar(tester, const Duration(seconds: 8));
    expect(_confirmacoes(), 0);
    await _desmontar(tester, palco);
  });

  testWidgets('Sem internet e a corrida nao entrou: diz isso quando a conexao volta e deixa tentar', (tester) async {
    final servidor = _Servidor();
    final palco = await _naConfirmacao(tester, servidor);
    servidor.semInternet = true;

    await _confirmar(tester);
    await _passar(tester, const Duration(seconds: 8));
    servidor.semInternet = false;
    await _passar(tester, const Duration(seconds: 8));

    expect(_confirmacoes(), 1);
    expect(find.textContaining('A corrida não foi pedida'), findsWidgets);
    avisos.currentState!.removeCurrentSnackBar(); // o aviso cobre o botao
    await _passar(tester);
    await _confirmar(tester);
    await _passar(tester, const Duration(seconds: 2));
    expect(_confirmacoes(), 0);
    expect(servidor.pedidos, 1);
    await _desmontar(tester, palco);
  });

  testWidgets('Servidor recusa: continua na confirmacao e o botao volta', (tester) async {
    final servidor = _Servidor()..recusa = 'Não atendemos nesta cidade.';
    final palco = await _naConfirmacao(tester, servidor);

    await _confirmar(tester);
    await _passar(tester, const Duration(seconds: 2));

    expect(_confirmacoes(), 1);
    expect(find.text('Não atendemos nesta cidade.'), findsWidgets);
    expect(find.text('Confirmar corrida'), findsOneWidget);
    await _desmontar(tester, palco);
  });

  testWidgets('Servidor diz que ja existe corrida (409): leva para ela em vez de ficar parado', (tester) async {
    final servidor = _Servidor()
      ..recusa = 'Voce ja tem uma corrida em andamento.'
      ..statusDaRecusa = 409
      ..temCorrida = true;
    final palco = await _naConfirmacao(tester, servidor);

    await _confirmar(tester);
    await _passar(tester, const Duration(seconds: 2));

    expect(_confirmacoes(), 0);
    expect(palco.corridas.activeRide, isNotNull);
    await _desmontar(tester, palco);
  });

  testWidgets('Recusa 409 sem corrida aberta: o motivo aparece', (tester) async {
    final servidor = _Servidor()
      ..recusa = 'O preço mudou. Veja o novo valor.'
      ..statusDaRecusa = 409;
    final palco = await _naConfirmacao(tester, servidor);

    await _confirmar(tester);
    await _passar(tester, const Duration(seconds: 2));

    expect(_confirmacoes(), 1);
    expect(find.text('O preço mudou. Veja o novo valor.'), findsWidgets);
    expect(find.text('Confirmar corrida'), findsOneWidget);
    await _desmontar(tester, palco);
  });

  testWidgets('Agendar sem resposta: avisa para conferir e nao pede de novo sozinho', (tester) async {
    final servidor = _Servidor();
    final palco = await _naConfirmacao(tester, servidor);
    palco.corridas.escolherHorario(DateTime.now().add(const Duration(hours: 2)));
    servidor.perderResposta = true;
    await _passar(tester);

    await tester.tap(find.text('Agendar corrida'));
    await _passar(tester, const Duration(seconds: 8));

    expect(servidor.pedidos, 1);
    expect(_confirmacoes(), 1);
    expect(find.textContaining('agendadas antes de tentar de novo'), findsWidgets);
    await _desmontar(tester, palco);
  });

  test('Preco de um destino anterior que chega atrasado nao troca o valor', () async {
    final primeiro = Completer<void>();
    var chamadas = 0;
    final api = ApiClient(client: MockClient((r) async {
      if (!r.url.path.endsWith('/rides/estimate')) return _ok(const {});
      final vez = ++chamadas;
      if (vez == 1) await primeiro.future;
      return _ok({..._orcamento(), 'estimatedFareCents': vez * 1000, 'totalToPayCents': vez * 1000});
    }));
    final corridas = RideState(repository: RideRepository(client: api, demo: false));

    final antigo = corridas.estimate(_goiatuba, _uberlandia);
    await Future<void>.delayed(const Duration(milliseconds: 50));
    final novo = await corridas.estimate(_goiatuba, _goiatuba);
    primeiro.complete();

    expect(await antigo, isNull);
    expect(corridas.quote, same(novo));
    expect(corridas.estimating, isFalse);
    corridas.dispose();
  });

  testWidgets('Toques repetidos em Confirmar pedem uma vez so', (tester) async {
    final servidor = _Servidor()..segurarPedido = Completer<void>();
    final palco = await _naConfirmacao(tester, servidor);
    final botao = tester.getCenter(find.text('Confirmar corrida'));

    for (var i = 0; i < 4; i++) {
      await tester.tapAt(botao);
      await tester.pump(const Duration(milliseconds: 50));
    }
    servidor.segurarPedido!.complete();
    await _passar(tester, const Duration(seconds: 2));

    expect(servidor.pedidos, 1);
    expect(_confirmacoes(), 0);
    await _desmontar(tester, palco);
  });

  testWidgets('Confirmar antes de o endereco chegar: o motorista recebe a rua mesmo assim', (tester) async {
    final servidor = _Servidor()..segurarEndereco = Completer<void>();
    final palco = await _naConfirmacao(tester, servidor);

    await _confirmar(tester);
    await _passar(tester, const Duration(milliseconds: 800));
    servidor.segurarEndereco!.complete();
    await _passar(tester, const Duration(seconds: 2));

    expect((servidor.ultimoPedido?['pickup'] as Map?)?['address'], 'Rua das Flores, 100');
    await _desmontar(tester, palco);
  });
}
