// Matriz e filiais na Central (27/11/2026): chaves por cidade, historico com
// "Desfazer", o que o operador ve e os erros (sem permissao, sem rede, valor
// invalido, toque repetido). O servidor falso responde no formato do real.

import 'dart:async';
import 'dart:convert';

import 'package:central_app/core/api/api_client.dart';
import 'package:central_app/core/theme/central_theme.dart';
import 'package:central_app/data/models/central_models.dart';
import 'package:central_app/data/painel.dart';
import 'package:central_app/data/repositories/central_repository.dart';
import 'package:central_app/painel/cidades_equipe.dart';
import 'package:central_app/painel/filiais.dart';
import 'package:central_app/painel/painel_state.dart';
import 'package:central_app/painel/tarifas.dart';
import 'package:central_app/screens/refazer_dois_fatores_screen.dart';
import 'package:central_app/screens/shell_screen.dart';
import 'package:central_app/state/central_state.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

Map<String, dynamic> _bandeira(String flag, int inicio, int fim) => {
      'flag': flag,
      'startHour': inicio,
      'endHour': fim,
      'baseFareCents': 1000,
      'perKmCents': 285,
      'perMinuteCents': 0,
      'waitingPerMinuteCents': 60,
      'freeDistanceMeters': 1500,
      'freeWaitingSeconds': 180,
      'minFareCents': 2000,
      'cancellationFeeCents': 500,
      'commissionPercent': 20,
    };

/// Servidor de mentira com o estado das filiais.
class _Servidor {
  bool operador = false;
  Map<String, bool> chaves = {'precos': false, 'distancia': false, 'codigoEmbarque': false};
  double distancia = 10;
  bool codigo = true;
  bool duasEtapas = true;
  Map<String, dynamic>? mudancaDeFilial;

  /// Proximo pedido de escrita responde assim (403, 409, 500) ou cai a rede.
  int? recusar;
  bool semRede = false;

  /// Segura a resposta de um pedido que muda algo (internet lenta).
  Completer<void>? segurar;

  /// Pedidos que mudam algo: "METODO caminho corpo".
  final pedidos = <String>[];

  Map<String, dynamic> _cidade() => {
        'id': 'teutonia-rs',
        'nome': 'Teutônia',
        'uf': 'RS',
        'latitude': -29.448,
        'longitude': -51.806,
        'raioKm': 30,
        'ativa': true,
        'whatsapp': null,
        'distanciaMaximaKm': distancia,
        'exigirCodigoEmbarque': codigo,
        'permissoes': chaves,
      };

  Object? _responder(String m, String c, String corpo) {
    if (c == '/api/admin/eu') {
      return {'dono': !operador, 'praca': operador ? 'teutonia-rs' : null, 'pracaNome': operador ? 'Teutônia' : null, 'pracas': [_cidade()]};
    }
    if (c == '/api/admin/pracas') return {'items': [_cidade()]};
    if (c == '/api/admin/pracas/teutonia-rs/permissoes') {
      chaves = Map<String, bool>.from(jsonDecode(corpo) as Map);
      return {'praca': 'teutonia-rs', 'permissoes': chaves};
    }
    if (c == '/api/admin/pracas/teutonia-rs' && m == 'PATCH') {
      final b = jsonDecode(corpo) as Map;
      if (b['distanciaMaximaKm'] != null) distancia = (b['distanciaMaximaKm'] as num).toDouble();
      if (b['exigirCodigoEmbarque'] != null) codigo = b['exigirCodigoEmbarque'] as bool;
      return {'items': [_cidade()]};
    }
    if (c.startsWith('/api/admin/historico-das-filiais')) {
      final desfez = c.endsWith('/desfazer');
      return {
        'items': [
          {
            'id': 'h2', 'quando': '2026-12-01T12:00:00.000Z', 'quem': 'Maria Filial', 'praca': 'teutonia-rs', 'pracaNome': 'Teutônia',
            'porFilial': true, 'titulo': 'Preço: Popular', 'linhas': ['bandeirada (dia): R\$ 10,00 → R\$ 12,50'], 'podeDesfazer': !desfez,
          },
          {
            'id': 'h1', 'quando': '2026-11-30T12:00:00.000Z', 'quem': 'Evandro', 'praca': 'teutonia-rs', 'pracaNome': 'Teutônia',
            'porFilial': false, 'titulo': 'O que a filial pode mudar', 'linhas': ['Preços: liberado'], 'podeDesfazer': false,
          },
        ],
      };
    }
    if (c.startsWith('/api/admin/equipe')) {
      if (m == 'PATCH' && corpo.contains('zerarDuasEtapas')) duasEtapas = false;
      return {
        'items': [
          {'id': 'a1', 'name': 'Evandro da Silva', 'email': 'dono@exemplo.com', 'phone': '+5564999990000', 'ativo': true, 'dono': true, 'praca': null, 'duasEtapas': false},
          {'id': 'a2', 'name': 'Maria Filial', 'email': 'maria@exemplo.com', 'phone': '+5551999990000', 'ativo': true, 'dono': false, 'praca': 'teutonia-rs', 'pracaNome': 'Teutônia', 'duasEtapas': duasEtapas},
        ],
      };
    }
    if (c.startsWith('/api/admin/tariffs')) {
      return {
        'praca': 'teutonia-rs',
        'categorias': [
          {'codigo': 'CARRO', 'nome': 'Popular', 'ativa': true, 'icone': 'carro', 'capacidade': 4, 'multiplicador': 1, 'daCidade': true, 'diurna': _bandeira('DIURNA', 6, 22), 'noturna': _bandeira('NOTURNA', 22, 6)},
          {'codigo': 'CONFORTO', 'nome': 'Conforto', 'ativa': true, 'icone': 'conforto', 'capacidade': 4, 'multiplicador': 1.1, 'daCidade': true, 'diurna': _bandeira('DIURNA', 6, 22), 'noturna': _bandeira('NOTURNA', 22, 6)},
        ],
        'multiplicador': {'cidade': 1, 'zonas': <Object>[]},
        'versao': 'v1',
      };
    }
    if (c == '/api/admin/overview') return {'activeRides': 0, if (!operador && mudancaDeFilial != null) 'latestBranchChange': mudancaDeFilial};
    if (c == '/api/admin/rides/active' || c == '/api/admin/dispatch/drivers' || c == '/api/admin/safety') return {'items': <Object>[]};
    return null;
  }

  ApiClient cliente() => ApiClient(
        client: MockClient((http.Request r) async {
          final escrita = r.method != 'GET';
          if (semRede) throw http.ClientException('sem rede');
          if (escrita) pedidos.add('${r.method} ${r.url.path} ${r.body}');
          if (escrita && segurar != null) await segurar!.future;
          http.Response resposta(int status, Object corpo) =>
              http.Response(jsonEncode(corpo), status, headers: {'content-type': 'application/json; charset=utf-8'});
          if (escrita && recusar != null) {
            final status = recusar!;
            final texto = switch (status) {
              403 => 'Preços: a matriz não liberou para a sua cidade.',
              409 => 'Isto já foi mudado de novo depois.',
              _ => 'Erro no servidor.',
            };
            return resposta(status, {'success': false, 'error': {'code': 'X', 'message': texto}});
          }
          final dados = _responder(r.method, r.url.path, r.body);
          if (dados == null) return resposta(404, {'success': false, 'error': {'code': 'NOT_FOUND', 'message': 'sem rota ${r.url.path}'}});
          return resposta(200, {'success': true, 'data': dados});
        }),
      );
}

Future<void> _esperar(WidgetTester tester) async {
  for (var i = 0; i < 5; i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pumpAndSettle();
  }
}

/// Celular pequeno (360 x 640): nada pode estourar.
void _celular(WidgetTester tester, {double altura = 1920}) {
  tester.view.physicalSize = Size(1080, altura);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

Widget _app(Widget casa) => MaterialApp(
      theme: CentralTheme.light,
      locale: const Locale('pt', 'BR'),
      supportedLocales: const [Locale('pt', 'BR')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      home: casa,
    );

Future<PainelState> _abrir(WidgetTester tester, _Servidor s, Widget tela, {double altura = 2340}) async {
  _celular(tester, altura: altura);
  final painel = PainelState(PainelApi(s.cliente()));
  await tester.runAsync(painel.carregarEu);
  await tester.pumpWidget(ChangeNotifierProvider<PainelState>.value(value: painel, child: _app(Scaffold(body: tela))));
  await _esperar(tester);
  return painel;
}

Future<void> _tocar(WidgetTester tester, Finder alvo) async {
  await tester.ensureVisible(alvo);
  await tester.pumpAndSettle();
  await tester.tap(alvo);
  await _esperar(tester);
}

SwitchListTile _chave(WidgetTester tester, String id) => tester.widget<SwitchListTile>(find.byKey(ValueKey('chave-filial-$id')));

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({'ride.accessToken': 'token-de-teste'}));

  test('So "true" libera; servidor antigo (sem o campo) deixa tudo desligado', () {
    expect(Praca.fromJson(const {'id': 'a'}).permissoes.alguma, isFalse);
    final p = PermissoesDaFilial.fromJson(const {'precos': 'true', 'distancia': 1, 'codigoEmbarque': true});
    expect([p.precos, p.distancia, p.codigoEmbarque], [false, false, true]);
    expect(oQueEstaLiberado(const PermissoesDaFilial()), 'nada');
    expect(oQueEstaLiberado(const PermissoesDaFilial(precos: true, codigoEmbarque: true)), 'Preços e Código de embarque');
    expect(ContaDaEquipe.fromJson(const {'id': 'a'}).duasEtapas, isNull);
    final u = AdminUser.fromJson(const {'id': 'a', 'duasEtapasObrigatorias': true});
    expect(AdminUser.fromJson(u.toJson()).duasEtapasObrigatorias, isTrue);
  });

  testWidgets('Matriz: ligar pede confirmacao, desligar vale na hora (celular pequeno)', (tester) async {
    final s = _Servidor();
    await _abrir(tester, s, const CidadesEquipeTela(), altura: 1920);
    expect(find.textContaining('A filial pode mudar: nada'), findsOneWidget);
    await _tocar(tester, find.byKey(const ValueKey('chaves-teutonia-rs')));
    expect([_chave(tester, 'precos').value, _chave(tester, 'distancia').value, _chave(tester, 'codigo').value], [false, false, false]);

    await _tocar(tester, find.byKey(const ValueKey('chave-filial-precos')));
    expect(find.text('Liberar "Preços"?'), findsOneWidget);
    await _tocar(tester, find.text('Voltar'));
    expect(s.pedidos, isEmpty, reason: 'desistiu: nada vai para o servidor');
    expect(_chave(tester, 'precos').value, isFalse);

    await _tocar(tester, find.byKey(const ValueKey('chave-filial-precos')));
    await _tocar(tester, find.text('Liberar'));
    expect(s.pedidos.single, 'PUT /api/admin/pracas/teutonia-rs/permissoes {"precos":true,"distancia":false,"codigoEmbarque":false}');
    expect(_chave(tester, 'precos').value, isTrue);

    await _tocar(tester, find.byKey(const ValueKey('chave-filial-precos')));
    expect(find.textContaining('Liberar "'), findsNothing, reason: 'desligar nao pergunta');
    expect(s.pedidos.last, contains('"precos":false'));
    expect(_chave(tester, 'precos').value, isFalse);
    expect(tester.takeException(), isNull);
    await _tocar(tester, find.text('Fechar'));
  });

  testWidgets('Matriz: sem rede ou com erro, a chave nao muda e avisa', (tester) async {
    final s = _Servidor()..chaves = {'precos': true, 'distancia': false, 'codigoEmbarque': false};
    await _abrir(tester, s, const CidadesEquipeTela());
    await _tocar(tester, find.byKey(const ValueKey('chaves-teutonia-rs')));
    s.semRede = true;
    await _tocar(tester, find.byKey(const ValueKey('chave-filial-precos')));
    expect(find.textContaining('Não salvou'), findsOneWidget);
    expect(_chave(tester, 'precos').value, isTrue, reason: 'continua como o servidor tem');
    s.semRede = false;
    s.recusar = 500;
    await _tocar(tester, find.byKey(const ValueKey('chave-filial-precos')));
    expect(find.textContaining('Não salvou: Erro no servidor.'), findsOneWidget);
    expect(_chave(tester, 'precos').value, isTrue);
    await _tocar(tester, find.text('Fechar'));
  });

  testWidgets('Historico: desfazer so onde pode, com confirmacao, uma vez', (tester) async {
    final s = _Servidor();
    await _abrir(tester, s, HistoricoDasFiliaisTela(api: PainelApi(s.cliente())), altura: 1920);
    expect(find.text('Preço: Popular · Teutônia'), findsOneWidget);
    expect(find.textContaining('Maria Filial (filial)'), findsOneWidget);
    expect(find.text('Desfazer'), findsOneWidget);
    await _tocar(tester, find.text('Desfazer'));
    expect(find.text('Desfazer esta mudança?'), findsOneWidget);
    await _tocar(tester, find.text('Voltar'));
    expect(s.pedidos, isEmpty);
    await _tocar(tester, find.text('Desfazer'));
    await _tocar(tester, find.text('Desfazer').last);
    expect(s.pedidos.single, startsWith('POST /api/admin/historico-das-filiais/h2/desfazer'));
    expect(find.text('Desfazer'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Historico: recusa do servidor e falta de rede aparecem na tela', (tester) async {
    final s = _Servidor();
    final api = PainelApi(s.cliente());
    await _abrir(tester, s, HistoricoDasFiliaisTela(api: api));
    s.recusar = 409;
    await _tocar(tester, find.text('Desfazer'));
    await _tocar(tester, find.text('Desfazer').last);
    expect(find.text('Isto já foi mudado de novo depois.'), findsOneWidget);

    s.semRede = true;
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(_app(HistoricoDasFiliaisTela(api: api)));
    await _esperar(tester);
    expect(find.textContaining('Não foi possível carregar'), findsOneWidget);
    s.semRede = false;
    await _tocar(tester, find.textContaining('Tentar'));
    expect(find.text('Preço: Popular · Teutônia'), findsOneWidget);
  });

  testWidgets('Equipe: mostra as duas etapas e zera com confirmacao', (tester) async {
    final s = _Servidor();
    await _abrir(tester, s, const CidadesEquipeTela());
    await tester.scrollUntilVisible(find.text('Histórico de mudanças'), 200, scrollable: find.byType(Scrollable).first);
    await _tocar(tester, find.text('Histórico de mudanças'));
    expect(find.text('Preço: Popular · Teutônia'), findsOneWidget);
    await tester.tap(find.byType(BackButton));
    await _esperar(tester);
    await tester.scrollUntilVisible(find.byType(PopupMenuButton<String>), 200, scrollable: find.byType(Scrollable).first);
    expect(find.textContaining('Duas etapas: ligada'), findsOneWidget);
    expect(find.textContaining('desligada (recomendado ligar'), findsOneWidget);
    await _tocar(tester, find.byType(PopupMenuButton<String>));
    await _tocar(tester, find.text('Zerar as duas etapas'));
    await _tocar(tester, find.text('Zerar'));
    expect(s.pedidos.single, 'PATCH /api/admin/equipe/a2 {"zerarDuasEtapas":true}');
    expect(find.textContaining('Duas etapas: ainda não ligou'), findsOneWidget);
  });

  testWidgets('Operador com a distancia liberada: confere o valor e manda so ela', (tester) async {
    final s = _Servidor()
      ..operador = true
      ..chaves = {'precos': false, 'distancia': true, 'codigoEmbarque': false};
    await _abrir(tester, s, const MinhaCidadeTela(), altura: 1920);
    expect(find.byKey(const ValueKey('chave-codigo-embarque')), findsNothing);
    final campo = find.widgetWithText(TextField, 'Chamar motoristas até (km)');
    for (final ruim in ['', '0', '-3', '51', 'abc']) {
      await tester.enterText(campo, ruim);
      await _tocar(tester, find.text('Salvar'));
      expect(find.text(erroDaDistancia), findsOneWidget, reason: ruim);
    }
    await tester.enterText(campo, '10');
    await _tocar(tester, find.text('Salvar'));
    expect(find.text('Nada foi alterado.'), findsOneWidget);
    expect(s.pedidos, isEmpty);

    await tester.enterText(campo, '4,5');
    await _tocar(tester, find.text('Salvar'));
    expect(s.pedidos.single, 'PATCH /api/admin/pracas/teutonia-rs {"distanciaMaximaKm":4.5}');
    expect(tester.takeException(), isNull);
  });

  testWidgets('Operador: chave desligada com a tela aberta mostra a recusa e fecha o ajuste', (tester) async {
    final s = _Servidor()
      ..operador = true
      ..chaves = {'precos': false, 'distancia': false, 'codigoEmbarque': true};
    final painel = await _abrir(tester, s, const MinhaCidadeTela());
    await _tocar(tester, find.descendant(of: find.byKey(const ValueKey('chave-codigo-embarque')), matching: find.byType(Switch)));
    // A matriz desliga agora.
    s.chaves = {'precos': false, 'distancia': false, 'codigoEmbarque': false};
    s.recusar = 403;
    await _tocar(tester, find.text('Salvar'));
    expect(painel.filialPode.alguma, isFalse);
    expect(find.text('A matriz não liberou ajustes desta cidade para você.'), findsOneWidget);
    expect(s.codigo, isTrue, reason: 'nada mudou no servidor');
  });

  testWidgets('Operador nas Tarifas: so precos; sem cobranca, comissao, categoria nova ou zonas', (tester) async {
    final s = _Servidor()
      ..operador = true
      ..chaves = {'precos': true, 'distancia': false, 'codigoEmbarque': false};
    final painel = await _abrir(tester, s, const TarifasTela(), altura: 6000);
    expect(find.textContaining('A matriz liberou para você ajustar'), findsOneWidget);
    for (final proibido in [
      'Como cobrar a corrida',
      'Nova categoria nesta cidade',
      'Comissão retida pela Central (%)',
      'Voltar ao padrão nesta cidade',
      'Multiplicador dinâmico',
    ]) {
      expect(find.text(proibido), findsNothing, reason: proibido);
    }
    expect(find.text('Comissão da Central: 20% (só a matriz muda).'), findsOneWidget);
    await _tocar(tester, find.text('Conforto'));
    expect(find.byType(SwitchListTile), findsNothing, reason: 'ligar e desligar categoria e da matriz');
    await _tocar(tester, find.text('Salvar Conforto nesta cidade'));
    await _tocar(tester, find.text('Confirmar'));
    expect(s.pedidos.single, startsWith('PUT /api/admin/tariffs/categoria/CONFORTO '));

    s.chaves = {'precos': false, 'distancia': false, 'codigoEmbarque': false};
    s.recusar = 403;
    await _tocar(tester, find.text('Salvar Conforto nesta cidade'));
    await _tocar(tester, find.text('Confirmar'));
    expect(find.text('Preços: a matriz não liberou para a sua cidade.'), findsOneWidget);
    expect(painel.filialPode.precos, isFalse);
    expect(tester.takeException(), isNull);
  });

  for (final caso in [
    (false, false, false, false),
    (true, false, true, false),
    (false, true, false, true),
  ]) {
    testWidgets('Menu do operador: precos=${caso.$1}, distancia=${caso.$2}', (tester) async {
      final s = _Servidor()
        ..operador = true
        ..chaves = {'precos': caso.$1, 'distancia': caso.$2, 'codigoEmbarque': false};
      _celular(tester, altura: 3600);
      final painel = PainelState(PainelApi(s.cliente()));
      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider<CentralState>(create: (_) => CentralState(repository: CentralRepository(client: s.cliente()))),
            ChangeNotifierProvider<PainelState>.value(value: painel),
          ],
          child: _app(const ShellScreen()),
        ),
      );
      await _esperar(tester);
      await tester.tap(find.byIcon(Icons.menu));
      await tester.pumpAndSettle();
      final menu = find.byType(Drawer);
      Finder noMenu(String nome) => find.descendant(of: menu, matching: find.text(nome), skipOffstage: false);
      expect(noMenu('Tarifas'), caso.$3 ? findsOneWidget : findsNothing);
      expect(noMenu('Minha cidade'), caso.$4 ? findsOneWidget : findsNothing);
      expect(noMenu('Cidades e equipe'), findsNothing);
      await tester.pumpWidget(const SizedBox());
      await tester.pumpAndSettle();
    });
  }

  testWidgets('Toque repetido com internet lenta manda um pedido so', (tester) async {
    final s = _Servidor()
      ..operador = true
      ..chaves = {'precos': false, 'distancia': true, 'codigoEmbarque': false};
    await _abrir(tester, s, const MinhaCidadeTela());
    await tester.enterText(find.widgetWithText(TextField, 'Chamar motoristas até (km)'), '7');
    s.segurar = Completer<void>();
    await tester.tap(find.text('Salvar'));
    await tester.pump();
    expect(find.text('Salvando...'), findsOneWidget);
    await tester.tap(find.text('Salvando...'), warnIfMissed: false);
    await tester.pump();
    s.segurar!.complete();
    await _esperar(tester);
    expect(s.pedidos, hasLength(1));
  });

  testWidgets('Chaves: enquanto salva, outro toque nao manda nada', (tester) async {
    final s = _Servidor()..chaves = {'precos': true, 'distancia': true, 'codigoEmbarque': false};
    await _abrir(tester, s, const CidadesEquipeTela());
    await _tocar(tester, find.byKey(const ValueKey('chaves-teutonia-rs')));
    s.segurar = Completer<void>();
    await tester.tap(find.byKey(const ValueKey('chave-filial-precos')));
    await tester.pump();
    expect(_chave(tester, 'distancia').onChanged, isNull, reason: 'travado ate o servidor responder');
    await tester.tap(find.byKey(const ValueKey('chave-filial-distancia')), warnIfMissed: false);
    await tester.pump();
    s.segurar!.complete();
    await _esperar(tester);
    expect(s.pedidos, hasLength(1));
    await _tocar(tester, find.text('Fechar'));
  });

  testWidgets('Casca: a matriz ve a janela com o que a filial mudou', (tester) async {
    final s = _Servidor()
      ..mudancaDeFilial = {
        'id': 'h9', 'createdAt': '2026-12-01T12:00:00.000Z', 'name': 'Maria Filial', 'cityName': 'Teutônia',
        'title': 'Preço: Popular', 'lines': ['bandeirada (dia): R\$ 10,00 → R\$ 12,50'],
      };
    _celular(tester, altura: 1920);
    final painel = PainelState(PainelApi(s.cliente()));
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<CentralState>(create: (_) => CentralState(repository: CentralRepository(client: s.cliente()))),
          ChangeNotifierProvider<PainelState>.value(value: painel),
        ],
        child: _app(const ShellScreen()),
      ),
    );
    await _esperar(tester);
    await tester.runAsync(painel.atualizar);
    await _esperar(tester);
    expect(find.text('A filial de Teutônia mudou algo'), findsOneWidget);
    expect(find.textContaining('R\$ 12,50'), findsOneWidget);
    await _tocar(tester, find.text('Ver histórico'));
    expect(find.text('Histórico de mudanças'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    await tester.pumpAndSettle();
  });

  testWidgets('Duas etapas: o operador ve o texto dele', (tester) async {
    final s = _Servidor();
    final estado = CentralState(repository: CentralRepository(client: s.cliente()));
    _celular(tester, altura: 1920);
    await tester.pumpWidget(ChangeNotifierProvider<CentralState>.value(value: estado, child: _app(const RefazerDoisFatoresScreen())));
    expect(find.text('Ligue a verificação de novo'), findsOneWidget, reason: 'sem a marca de operador fica o texto antigo');
    estado.admin = const AdminUser(id: 'a2', name: 'Maria Filial', email: 'maria@exemplo.com', role: 'ADMIN', duasEtapasObrigatorias: true);
    // ignore: invalid_use_of_protected_member, invalid_use_of_visible_for_testing_member
    estado.notifyListeners();
    await _esperar(tester);
    expect(find.text('Ligue a verificação em duas etapas'), findsOneWidget);
    expect(find.textContaining('Quem cuida de uma cidade precisa'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Matriz e avisada uma vez quando a filial muda algo', (tester) async {
    final s = _Servidor()
      ..mudancaDeFilial = {
        'id': 'h9', 'createdAt': '2026-12-01T12:00:00.000Z', 'name': 'Maria Filial', 'cityName': 'Teutônia',
        'title': 'Preço: Popular', 'lines': ['bandeirada (dia): R\$ 10,00 → R\$ 12,50'],
      };
    final painel = PainelState(PainelApi(s.cliente()));
    await tester.runAsync(painel.atualizar);
    expect(painel.filialNova?.cidade, 'Teutônia');
    await tester.runAsync(painel.marcarFilialVista);
    await tester.runAsync(painel.atualizar);
    expect(painel.filialNova, isNull, reason: 'ja viu');
    final outra = PainelState(PainelApi(s.cliente()));
    await tester.runAsync(outra.atualizar);
    expect(outra.filialNova, isNull, reason: 'fica guardado no aparelho');
  });
}
