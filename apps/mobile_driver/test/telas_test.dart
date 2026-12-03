// Abre as telas do motorista num celular de 360 x 780 com respostas no MESMO
// formato do servidor real e confere que nada quebra nem estoura a tela.

import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mobile_driver/core/api/api_client.dart';
import 'package:mobile_driver/core/pix.dart';
import 'package:mobile_driver/core/utils/geo.dart';
import 'package:mobile_driver/data/models/driver_models.dart';
import 'package:mobile_driver/screens/menu_screen.dart';
import 'package:mobile_driver/screens/perfil_screen.dart';
import 'package:mobile_driver/screens/ride_screen.dart';
import 'package:mobile_driver/screens/rides_history_screen.dart';
import 'package:mobile_driver/screens/sos_screen.dart';
import 'package:mobile_driver/screens/vehicles_screen.dart';
import 'package:mobile_driver/state/driver_state.dart';
import 'package:mobile_driver/widgets/ride_map.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// O que o app mandou ao servidor (metodo, caminho e corpo).
final _pedidos = <(String, String, String)>[];

Object? _resposta(String metodo, String caminho) {
  if (caminho == '/api/vehicles/categorias') {
    return [
      {'codigo': 'CARRO', 'nome': 'Popular', 'icone': 'carro', 'descricao': 'Econômico', 'capacidade': 4},
      {'codigo': 'CONFORTO', 'nome': 'Conforto', 'icone': 'conforto', 'descricao': 'Carro mais novo e espaçoso', 'capacidade': 4},
      {'codigo': 'PREMIUM', 'nome': 'Premium', 'icone': 'premium', 'descricao': 'Carro de luxo, ar-condicionado', 'capacidade': 4},
    ];
  }
  if (metodo == 'PATCH' && caminho.endsWith('/categoria')) {
    return {'id': 'v1', 'category': 'CARRO', 'categoriaPedida': 'PREMIUM'};
  }
  if (caminho == '/api/driver/rides/history') {
    return {
      'total': 1,
      'page': 1,
      'pageSize': 100,
      'items': [
        {
          'id': 'r1',
          'code': 'AB12CD',
          'status': 'COMPLETED',
          'pickupAddress': 'Rua Javari, 1234 - Setor Central, Goiatuba - GO',
          'dropoffAddress': 'Rodoviária de Goiatuba - Avenida Brasil',
          'finalFareCents': 1850,
          'estimatedFareCents': 1850,
          'commissionCents': 148,
          'finishedAt': '2026-10-03T13:20:00.000Z',
          'requestedAt': '2026-10-03T13:00:00.000Z',
        },
      ],
      'summary': {'rides': 1, 'totalCents': 1850, 'commissionCents': 148, 'netCents': 1702},
      'performance': {'offers': 4, 'accepted': 3, 'acceptanceRate': 75, 'cancellations': 1, 'ratingAvg': 4.9},
    };
  }
  if (caminho == '/api/safety/sos') return {'id': 'sos1', 'resolved': false};
  if (caminho == '/api/vehicles/me') {
    // Carro em uso, um guardado (liberado) e um novo esperando a Central.
    return [
      {'id': 'v1', 'plate': 'ABC1D23', 'brand': 'Chevrolet', 'model': 'Onix Plus', 'year': 2022, 'color': 'Prata', 'isActive': true, 'situacao': 'EM_USO', 'fotoUrl': null, 'crlvUrl': null, 'motivo': null, 'category': 'CARRO', 'categoriaPedida': 'CONFORTO'},
      {'id': 'v2', 'plate': 'DEF2G34', 'brand': 'Fiat', 'model': 'Mobi', 'year': 2020, 'color': 'Vermelho', 'isActive': false, 'situacao': 'GUARDADO', 'fotoUrl': null, 'crlvUrl': null, 'motivo': null, 'category': 'CARRO', 'categoriaMotivo': 'Carro sem ar-condicionado'},
      {'id': 'v3', 'plate': 'XYZ9A88', 'brand': 'Fiat', 'model': 'Argo', 'year': 2024, 'color': 'Branco', 'isActive': false, 'situacao': 'PENDENTE', 'fotoUrl': '/arquivos/carro3', 'crlvUrl': null, 'motivo': null},
    ];
  }
  if (caminho == '/api/drivers/me') {
    return {'id': 'd1', 'status': 'REJECTED', 'rejectionReason': 'Foto da CNH ilegível'};
  }
  if (caminho == '/api/documents/me') {
    return {
      'documents': [
        {'id': 'x1', 'type': 'CNH_FRONT', 'status': 'REJECTED', 'rejectionReason': 'Foto tremida', 'fileUrl': '/arquivos/abc', 'uploadedAt': '2026-10-03T10:00:00.000Z'},
        {'id': 'x2', 'type': 'CRLV', 'status': 'APPROVED', 'rejectionReason': null, 'fileUrl': '/arquivos/def', 'uploadedAt': '2026-10-02T10:00:00.000Z'},
        // Troca da foto de perfil esperando a Central (a aprovada continua).
        {'id': 'x3', 'type': 'PROFILE_PHOTO', 'status': 'PENDING', 'rejectionReason': null, 'fileUrl': '/arquivos/f2', 'uploadedAt': '2026-10-09T10:00:00.000Z'},
        {'id': 'x4', 'type': 'PROFILE_PHOTO', 'status': 'APPROVED', 'rejectionReason': null, 'fileUrl': '/arquivos/f1', 'uploadedAt': '2026-10-01T10:00:00.000Z'},
      ],
      'progress': {},
    };
  }
  return null;
}

/// O aparelho de teste responde ao GPS: ligado, sem permissao e sem leitura.
void _gpsDeTeste(WidgetTester tester) {
  tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
    const MethodChannel('flutter.baseflow.com/geolocator'),
    (chamada) async => switch (chamada.method) {
      'isLocationServiceEnabled' => true,
      'checkPermission' => 0,
      _ => null,
    },
  );
  addTearDown(() => tester.binding.defaultBinaryMessenger
      .setMockMethodCallHandler(const MethodChannel('flutter.baseflow.com/geolocator'), null));
}

MockClient _servidor() => MockClient((http.Request r) async {
      _pedidos.add((r.method, r.url.path, r.body));
      final dados = _resposta(r.method, r.url.path);
      return http.Response(
        jsonEncode(dados == null
            ? {'success': false, 'error': {'code': 'NOT_FOUND', 'message': 'sem resposta de teste'}}
            : {'success': true, 'data': dados}),
        dados == null ? 404 : 200,
        headers: {'content-type': 'application/json; charset=utf-8'},
      );
    });

const _oferta = RideOffer(
  id: 'r1',
  code: 'AB12CD',
  passengerName: 'Maria Aparecida dos Santos Oliveira',
  passengerRating: 4.8,
  pickupAddress: 'Rua Javari, 1234 - Setor Central, Goiatuba - GO',
  pickupCoords: Coords(-18.0125, -49.3547),
  dropoffAddress: 'Rodoviária de Goiatuba - Avenida Brasil, 500',
  dropoffCoords: Coords(-18.02, -49.36),
  distanceToPickupMeters: 1200,
  tripDistanceMeters: 4300,
  durationSeconds: 600,
  fareCents: 1850,
  earningCents: 1702,
  paymentMethod: 'Dinheiro',
);

/// pequena: celular pequeno (320 x 640) com a letra do sistema 30% maior
/// (auditoria de 06/11/2026: nada pode estourar ou sumir).
Future<DriverState> _abrir(WidgetTester tester, Widget tela, {RidePhase? fase, Map<String, dynamic>? resumo, bool pequena = false}) async {
  tester.view.physicalSize = pequena ? const Size(960, 1920) : const Size(1080, 2340);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  final d = DriverState(client: ApiClient(client: _servidor()));
  if (fase != null) {
    d.activeRide = DriverRide(offer: _oferta, phase: fase, startedAt: '2026-10-03T13:00:00.000Z');
    d.telefonePassageiro = '+5564999990000';
    d.resumoFinal = resumo;
  }
  await tester.pumpWidget(
    ChangeNotifierProvider<DriverState>.value(
      value: d,
      child: MaterialApp(
        locale: const Locale('pt', 'BR'),
        supportedLocales: const [Locale('pt', 'BR')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        home: tela,
        builder: pequena
            ? (context, child) => MediaQuery(data: MediaQuery.of(context).copyWith(textScaler: const TextScaler.linear(1.3)), child: child!)
            : null,
      ),
    ),
  );
  for (var i = 0; i < 4; i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pump(const Duration(milliseconds: 100));
  }
  return d;
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({'ride.accessToken': 'token-de-teste'});
    mostrarRuasNoMapa = false;
  });

  testWidgets('Corrida etapa 1: a caminho, navegar, ligar e Cheguei ao local', (tester) async {
    await _abrir(tester, const RideScreen(), fase: RidePhase.toPickup);
    expect(find.text('Etapa 1 de 3 · A caminho'), findsOneWidget);
    expect(find.text('A caminho do passageiro'), findsOneWidget);
    expect(find.text('Google Maps'), findsOneWidget);
    expect(find.text('Waze'), findsOneWidget);
    expect(find.byTooltip('Ligar'), findsOneWidget);
    expect(find.text('Cheguei ao local'), findsOneWidget);
    expect(find.text('SOS'), findsOneWidget);
  });

  testWidgets('Corrida etapa 1b: esperando com cronometro e deslizar INICIAR VIAGEM', (tester) async {
    final d = await _abrir(tester, const RideScreen(), fase: RidePhase.waitingPassenger);
    d.chegouEm = DateTime.now().subtract(const Duration(minutes: 2, seconds: 5));
    await tester.pump(const Duration(seconds: 1));
    expect(find.textContaining('02:0'), findsOneWidget);
    expect(find.text('INICIAR VIAGEM'), findsOneWidget);
    // O motorista nunca ve o codigo de embarque do passageiro.
    expect(find.textContaining('4821'), findsNothing);
  });

  testWidgets('Corrida etapa 2: viagem com FINALIZAR VIAGEM', (tester) async {
    await _abrir(tester, const RideScreen(), fase: RidePhase.inProgress);
    expect(find.text('Etapa 2 de 3 · Em viagem'), findsOneWidget);
    expect(find.text('FINALIZAR VIAGEM'), findsOneWidget);
  });

  testWidgets('Corrida etapa 3: resumo financeiro, nota e Concluir', (tester) async {
    await _abrir(tester, const RideScreen(), fase: RidePhase.completed, resumo: {
      'finalFareCents': 1850,
      'discountCents': 300,
      'toCollectCents': 1550,
      'commissionCents': 148,
      'driverEarningCents': 1702,
    });
    expect(find.textContaining('Cobrar do passageiro'), findsOneWidget);
    expect(find.textContaining('15,50'), findsOneWidget);
    expect(find.textContaining('Taxa da Central (8%)'), findsOneWidget);
    expect(find.text('Seu ganho líquido'), findsOneWidget);
    await tester.scrollUntilVisible(find.text('Concluir'), 200, scrollable: find.byType(Scrollable).last);
    expect(find.byTooltip('5 estrelas'), findsOneWidget);
  });

  testWidgets('Historico: filtros, totais, desempenho e taxa por corrida', (tester) async {
    await _abrir(tester, const RidesHistoryScreen());
    expect(find.text('Hoje'), findsOneWidget);
    expect(find.text('Mês'), findsOneWidget);
    expect(find.text('75%'), findsOneWidget);
    expect(find.textContaining('17,02'), findsWidgets);
    expect(find.textContaining('Taxa descontada: R\$'), findsOneWidget);
  });

  testWidgets('Perfil e documentos: situacao, motivo, documentos e senha', (tester) async {
    await _abrir(tester, const PerfilScreen());
    // Foto de perfil no topo, com o aviso da troca esperando a Central.
    expect(find.byIcon(Icons.photo_camera), findsOneWidget);
    expect(find.text('Pôr foto de perfil'), findsOneWidget);
    expect(find.textContaining('Foto nova aguardando a Central conferir'), findsOneWidget);
    expect(find.text('Rejeitado'), findsWidgets);
    expect(find.textContaining('Foto da CNH ilegível'), findsOneWidget);
    await tester.scrollUntilVisible(find.text('Antecedentes criminais'), 200, scrollable: find.byType(Scrollable).first);
    expect(find.text('CRLV do veículo'), findsOneWidget);
    // Aprovado tambem pode ser atualizado; a troca aparece como "novo enviado".
    expect(find.text('Atualizar', skipOffstage: false), findsWidgets);
    expect(find.text('Novo enviado: aguardando a Central (o aprovado continua valendo)', skipOffstage: false), findsOneWidget);
    expect(find.textContaining('Foto tremida'), findsOneWidget);
    expect(find.text('Foto do carro (de frente, com a placa)', skipOffstage: false), findsOneWidget);
    await tester.fling(find.byType(ListView).first, const Offset(0, -2500), 3000);
    await tester.pumpAndSettle();
    expect(find.text('Alterar senha'), findsOneWidget);
    expect(find.text('Sair'), findsOneWidget);
  });

  // Evandro (09/10/2026): cadastrar outro carro, trocar o carro em uso.
  testWidgets('Meus veiculos: em uso, guardado, carro novo esperando a Central', (tester) async {
    final d = await _abrir(tester, const VehiclesScreen());
    expect(find.text('Em uso'), findsOneWidget);
    expect(find.text('Guardado (liberado)'), findsOneWidget);
    expect(find.text('Usar este carro'), findsOneWidget);
    // Nome do carro em ate 2 linhas: o terceiro cartao fica mais para baixo.
    await tester.scrollUntilVisible(find.text('Aguardando a Central conferir'), 200, scrollable: find.byType(Scrollable).first);
    expect(find.text('Aguardando a Central conferir'), findsOneWidget);
    expect(find.textContaining('Falta mandar'), findsOneWidget);
    expect(d.vehicle?.plate, 'ABC1D23');
    await tester.scrollUntilVisible(find.text('Cadastrar outro carro'), 200, scrollable: find.byType(Scrollable).first);
    await tester.tap(find.text('Cadastrar outro carro'));
    await tester.pumpAndSettle();
    // A escolha da categoria (29/10/2026) fica antes das fotos.
    expect(find.text('Categoria do carro'), findsOneWidget);
    final lista = find.descendant(of: find.byType(NovoCarroScreen), matching: find.byType(Scrollable)).first;
    await tester.scrollUntilVisible(find.text('Foto do CRLV'), 200, scrollable: lista);
    expect(find.text('Foto do CRLV'), findsOneWidget);
    await tester.scrollUntilVisible(find.text('Enviar para a Central'), 200, scrollable: lista);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Enviar para a Central'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Placa inválida'), findsOneWidget);
  });

  // Evandro (29/10/2026): o motorista escolhe a categoria e a Central aprova.
  testWidgets('Meus veiculos: categoria do carro, pedido esperando a Central e pedir outra', (tester) async {
    _pedidos.clear();
    await _abrir(tester, const VehiclesScreen());
    expect(find.text('Categoria: Popular'), findsAtLeastNWidgets(1));
    expect(find.textContaining('Pediu Conforto: aguardando a Central aprovar'), findsOneWidget);
    await tester.tap(find.text('Mudar categoria').first);
    await tester.pumpAndSettle();
    expect(find.text('Categoria do carro'), findsAtLeastNWidgets(1));
    await tester.tap(find.widgetWithText(ChoiceChip, 'Premium'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Carro de luxo'), findsOneWidget);
    await tester.tap(find.text('Pedir à Central'));
    for (var i = 0; i < 4; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump(const Duration(milliseconds: 100));
    }
    final pedido = _pedidos.where((p) => p.$1 == 'PATCH' && p.$2 == '/api/vehicles/v1/categoria').toList();
    expect(pedido, hasLength(1));
    expect(jsonDecode(pedido.first.$3), {'categoria': 'PREMIUM'});
    // O segundo carro mostra a recusa de categoria com o motivo.
    await tester.scrollUntilVisible(find.textContaining('Carro sem ar-condicionado'), 200, scrollable: find.byType(Scrollable).first);
    expect(find.textContaining('recusou a categoria'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('SOS: botao de panico e 190/192', (tester) async {
    await _abrir(tester, const SosScreen());
    expect(find.text('PÂNICO'), findsOneWidget);
    expect(find.text('190 Polícia'), findsOneWidget);
  });

  testWidgets('SOS sem localizacao: avisa na tela e manda sem inventar lugar', (tester) async {
    _gpsDeTeste(tester);
    final d = await _abrir(tester, const SosScreen());
    expect(find.textContaining('o alerta vai sem o seu lugar'), findsOneWidget);
    _pedidos.clear();
    await tester.tap(find.text('PÂNICO'));
    await tester.tap(find.text('PÂNICO'), warnIfMissed: false); // toque repetido
    for (var i = 0; i < 4; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump(const Duration(milliseconds: 400));
    }
    final envios = _pedidos.where((p) => p.$2 == '/api/safety/sos').toList();
    expect(envios, hasLength(1));
    expect(jsonDecode(envios.single.$3), isNot(contains('latitude')));
    d.pararSos();
    await tester.pump();
  });

  test('PIX Copia e Cola no padrao do Banco Central', () {
    final p = pixCopiaECola(chave: 'pix@fortalezamov.com.br', nome: 'Évandro Gonçalves', cidade: 'Goiatuba');
    expect(p.startsWith('000201'), isTrue);
    expect(p.contains('br.gov.bcb.pix'), isTrue);
    expect(p.contains('5917EVANDRO GONCALVES'), isTrue);
    expect(p.contains('6008GOIATUBA'), isTrue);
    expect(RegExp(r'6304[0-9A-F]{4}$').hasMatch(p), isTrue);
  });

  // Auditoria (06/11/2026): celular pequeno e letra grande nas telas principais.
  for (final caso in <(String, Widget, RidePhase?)>[
    ('a caminho do passageiro', const RideScreen(), RidePhase.toPickup),
    ('esperando o passageiro', const RideScreen(), RidePhase.waitingPassenger),
    ('em viagem', const RideScreen(), RidePhase.inProgress),
    ('historico', const RidesHistoryScreen(), null),
    ('perfil', const PerfilScreen(), null),
    ('meus carros', const VehiclesScreen(), null),
    ('SOS', const SosScreen(), null),
    ('menu', const MenuScreen(), null),
  ]) {
    testWidgets('Tela pequena e letra grande: ${caso.$1} sem estourar', (tester) async {
      // Guarda o erro inteiro (com o widget e a linha do codigo) para o relatorio.
      final erros = <String>[];
      final antes = FlutterError.onError;
      FlutterError.onError = (d) => erros.add(d.toString());
      await _abrir(tester, caso.$2, fase: caso.$3, pequena: true);
      FlutterError.onError = antes;
      expect(erros, isEmpty, reason: erros.join('\n----\n'));
      await tester.pumpWidget(const SizedBox());
    });
  }
}
