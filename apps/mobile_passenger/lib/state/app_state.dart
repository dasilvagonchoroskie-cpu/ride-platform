import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:geolocator/geolocator.dart';

import '../core/config/app_config.dart';
import '../core/api/api_client.dart';
import '../core/storage/app_storage.dart';
import '../core/utils/geo.dart';
import '../core/utils/filtro_gps.dart';
import 'auth_state.dart';
import '../data/models/models.dart';
import '../core/medida.dart';

enum DataSource { api, demo, unknown }

class LocationResult {
  const LocationResult({
    required this.coords,
    required this.granted,
    required this.mocked,
    this.accuracyMeters,
  });

  final Coords coords;
  final bool granted;
  final bool mocked;

  /// Margem de erro da leitura, em metros. Nulo quando nao houve GPS.
  final double? accuracyMeters;
}

/// Estado global: modo de dados (API ou demonstracao), posicao e recentes.
class AppState extends ChangeNotifier {
  AppState({ApiClient? client}) : _client = client ?? ApiClient() {
    AuthState.aoTrocarDeConta.add(limparDaConta);
  }

  final ApiClient _client;

  bool bootstrapped = false;
  DataSource dataSource = DataSource.unknown;
  Coords coords = fallbackCoords;
  bool locationGranted = false;

  /// true quando o GPS deu a posicao AGORA (nesta abertura do app).
  bool localizacaoReal = false;

  /// Mapa primeiro (pedido do Evandro, 29/10/2026: "o mapa deve aparecer
  /// primeiro, com a ultima localizacao conhecida"). Enquanto o GPS acerta:
  /// [posicaoGuardada] = a ultima posicao deste aparelho (guardada aqui ou
  /// a do Android); [centroDaCidade] = so o centro da cidade do cadastro
  /// (primeira vez, GPS sem sinal): o mapa abre, mas o embarque espera o GPS.
  bool posicaoGuardada = false;
  bool centroDaCidade = false;

  /// Ja da para abrir o mapa.
  bool get temPosicao => localizacaoReal || posicaoGuardada || centroDaCidade;

  /// O GPS parou no meio do uso: a ultima leitura ja nao e a de agora.
  bool gpsParou = false;

  /// Posicao que pode ir num SOS. Nunca o centro da cidade nem o ponto
  /// padrao: mandar o socorro para um lugar inventado e pior que dizer
  /// que nao ha localizacao.
  PosicaoSos? get posicaoSos {
    if (localizacaoReal) return (coords: coords, antiga: gpsParou);
    if (posicaoGuardada) return (coords: coords, antiga: true);
    return null;
  }

  /// Na hora do SOS: o GPS esta ligado? Rapido, para nao segurar o alerta.
  Future<void> conferirGps() async {
    try {
      final ligado = await Geolocator.isLocationServiceEnabled().timeout(const Duration(seconds: 1));
      if (!ligado && !gpsParou) {
        gpsParou = true;
        notifyListeners();
      }
    } catch (_) {
      // Sem resposta do aparelho: segue com o que ja se sabe.
    }
  }

  bool _lendoParaSos = false;

  /// Tenta uma leitura nova (sem segurar o SOS; a proxima remessa leva).
  Future<void> lerPosicaoParaSos() async {
    if (_lendoParaSos) return;
    _lendoParaSos = true;
    try {
      if (!localizacaoReal) {
        await atualizarLocalizacao();
      } else if (gpsParou) {
        await _lerGps();
      }
    } finally {
      _lendoParaSos = false;
    }
  }

  /// Margem de erro da melhor leitura ate agora.
  double? accuracyMeters;

  StreamSubscription<Position>? _vigia;
  List<String> recentPlaces = [];

  /// Destinos usados antes, com as coordenadas (para ir direto, sem buscar).
  List<PlaceSuggestion> destinosRecentes = [];

  bool get isDemo => dataSource != DataSource.api;

  Future<void> bootstrap() async {
    // 1) Abre na hora com a ultima posicao conhecida. Antes o app esperava
    //    o GPS (ate 15 s dentro de casa) com a tela "Localizando voce".
    //    A guardada pelo app e instantanea; a do Android vem logo depois.
    final guardada = await _posicaoGuardadaPeloApp();
    if (guardada != null) {
      coords = guardada.coords;
      posicaoGuardada = true;
    }

    if (!AppConfig.hasApi) {
      dataSource = DataSource.demo;
    } else {
      // Com servidor configurado o aplicativo NUNCA vira demonstracao
      // sozinho. Antes, este teste tinha 4 s de limite: com o servidor
      // acordando (ate 1 minuto) ele falhava e o app virava demonstracao
      // calado — login de mentira, sem termos, mapa parado. Agora o teste
      // serve so para acordar o servidor enquanto a pessoa digita.
      dataSource = DataSource.api;
      unawaited(_client.healthCheck());
    }

    final stored = await AppStorage.read(AppStorage.recentPlaces);
    if (stored != null && stored.isNotEmpty) {
      recentPlaces = stored.split('|').where((p) => p.isNotEmpty).toList();
    }
    final destinos = await AppStorage.read(AppStorage.recentDestinations);
    if (destinos != null && destinos.isNotEmpty) {
      try {
        destinosRecentes = [
          for (final d in jsonDecode(destinos) as List<dynamic>)
            PlaceSuggestion.fromJson(d as Map<String, dynamic>),
        ];
      } catch (_) {
        destinosRecentes = [];
      }
    }

    bootstrapped = true;
    Medida.marcar('pronto');
    notifyListeners();

    // A ultima posicao do Android, se for mais nova que a guardada.
    unawaited(() async {
      final doAndroid = await _ultimaDoAndroid();
      if (doAndroid == null || localizacaoReal) return;
      final emDoAndroid = doAndroid.em;
      final emGuardada = guardada?.em;
      if (guardada != null && emGuardada != null && emDoAndroid != null && !emDoAndroid.isAfter(emGuardada)) return;
      coords = doAndroid.coords;
      posicaoGuardada = true;
      notifyListeners();
    }());

    // 2) O GPS acerta em segundo plano. A primeira leitura costuma vir torta
    //    (centenas de metros): o aparelho segue ouvindo e so troca quando
    //    chega leitura MELHOR — o embarque vai se acertando sozinho.
    unawaited(_lerGps());
  }

  /// Sem posicao nenhuma ainda (primeira vez no aparelho e GPS sem sinal):
  /// abre o mapa no centro da cidade do cadastro (vem do servidor).
  void usarCentroDaCidade(Coords centro) {
    if (temPosicao) return;
    coords = centro;
    centroDaCidade = true;
    notifyListeners();
  }

  /// Espera a posicao do GPS (antes de calcular a corrida) ate [limite].
  Future<bool> esperarGps(Duration limite) async {
    final fim = DateTime.now().add(limite);
    while (!localizacaoReal && DateTime.now().isBefore(fim)) {
      await Future<void>.delayed(const Duration(milliseconds: 300));
    }
    return localizacaoReal;
  }

  /// Ultima posicao guardada pelo app (instantaneo, sem ligar o GPS).
  Future<({Coords coords, DateTime? em})?> _posicaoGuardadaPeloApp() async {
    try {
      final raw = await AppStorage.read(AppStorage.ultimaPosicao);
      if (raw == null || raw.isEmpty) return null;
      final m = jsonDecode(raw) as Map<String, dynamic>;
      return (
        coords: Coords((m['lat'] as num).toDouble(), (m['lng'] as num).toDouble()),
        em: DateTime.tryParse(m['em'] as String? ?? ''),
      );
    } catch (_) {
      return null;
    }
  }

  /// Ultima posicao que o Android guardou (de qualquer app), sem ligar o GPS.
  Future<({Coords coords, DateTime? em})?> _ultimaDoAndroid() async {
    try {
      final permission = await Geolocator.checkPermission();
      if (permission != LocationPermission.whileInUse && permission != LocationPermission.always) return null;
      final p = await Geolocator.getLastKnownPosition().timeout(const Duration(seconds: 2));
      if (p == null) return null;
      return (coords: Coords(p.latitude, p.longitude), em: p.timestamp);
    } catch (_) {
      return null;
    }
  }

  Future<void> _lerGps() async {
    final r = await _resolveLocation();
    locationGranted = r.granted;
    if (!r.mocked) {
      _filtroGps.adicionar(r.coords, precisao: r.accuracyMeters ?? 30);
      _usarLeitura(r.coords, r.accuracyMeters);
    }
    if (r.granted && _vigia == null) _vigiarPosicao();
    notifyListeners();
  }

  /// Filtro do GPS (Evandro, 30/10/2026: "melhorar a precisao do GPS"):
  /// junta as leituras pesando pela precisao, ignora a tremida parado, a
  /// leitura ruim e o salto; andando, o ponto acompanha (antes so trocava se
  /// a leitura nova fosse mais precisa, e o ponto ficava para tras).
  final FiltroGps _filtroGps = FiltroGps(velocidadeBase: 1.5);

  void _usarLeitura(Coords c, double? precisao) {
    coords = c;
    accuracyMeters = precisao;
    localizacaoReal = true;
    gpsParou = false;
    centroDaCidade = false;
    Medida.marcar('gps');
    _guardarPosicao(c);
  }

  DateTime? _guardadaEm;

  /// Guarda a posicao para a proxima abertura (no maximo 1 vez por minuto).
  void _guardarPosicao(Coords c) {
    final agora = DateTime.now();
    final antes = _guardadaEm;
    if (antes != null && agora.difference(antes) < const Duration(minutes: 1)) return;
    _guardadaEm = agora;
    unawaited(AppStorage.write(
      AppStorage.ultimaPosicao,
      jsonEncode({'lat': c.latitude, 'lng': c.longitude, 'em': agora.toIso8601String()}),
    ));
  }

  void forceDemo() {
    if (dataSource == DataSource.demo) return;
    dataSource = DataSource.demo;
    notifyListeners();
  }

  /// "Apagar histórico de destinos": tira tambem os guardados neste celular.
  Future<void> apagarDestinosDoCelular() async {
    recentPlaces = [];
    destinosRecentes = [];
    await AppStorage.remove(AppStorage.recentPlaces);
    await AppStorage.remove(AppStorage.recentDestinations);
    notifyListeners();
  }

  /// Saiu da conta (ou entrou com outra): destinos recentes sao da pessoa.
  Future<void> limparDaConta() async {
    recentPlaces = [];
    destinosRecentes = [];
    await AppStorage.remove(AppStorage.recentPlaces);
    await AppStorage.remove(AppStorage.recentDestinations);
    // A posicao guardada e da pessoa que estava usando o celular.
    await AppStorage.remove(AppStorage.ultimaPosicao);
    _guardadaEm = null;
    notifyListeners();
  }

  Future<void> addDestinoRecente(PlaceSuggestion lugar) async {
    destinosRecentes = [
      lugar,
      ...destinosRecentes.where((d) => d.address != lugar.address || d.detail != lugar.detail),
    ].take(8).toList();
    await AppStorage.write(
      AppStorage.recentDestinations,
      jsonEncode([for (final d in destinosRecentes) d.toJson()]),
    );
    notifyListeners();
  }

  Future<void> addRecentPlace(String address) async {
    recentPlaces = [address, ...recentPlaces.where((p) => p != address)].take(6).toList();
    await AppStorage.write(AppStorage.recentPlaces, recentPlaces.join('|'));
    notifyListeners();
  }

  /// Chamado pela tela de Autorizacoes assim que a localizacao e o GPS
  /// ficam liberados — e pelo botao "Tentar de novo".
  Future<void> atualizarLocalizacao() async {
    if (localizacaoReal) return;
    // Acabou de liberar a localizacao: a ultima posicao do Android ja abre o mapa.
    if (!posicaoGuardada) {
      final ultima = await _ultimaDoAndroid();
      if (ultima != null && !localizacaoReal) {
        coords = ultima.coords;
        posicaoGuardada = true;
        notifyListeners();
      }
    }
    await _lerGps();
  }

  Future<LocationResult> _resolveLocation() async {
    try {
      // So CONFERE. Quem pede e a tela de Autorizacoes, na primeira
      // abertura, explicando o porque — nao um pedido solto na abertura.
      final permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied ||
          permission == LocationPermission.deniedForever) {
        return const LocationResult(coords: fallbackCoords, granted: false, mocked: true);
      }
      if (!await Geolocator.isLocationServiceEnabled()) {
        return const LocationResult(coords: fallbackCoords, granted: false, mocked: true);
      }
      // Com teto de tempo: dentro de casa o GPS pode demorar muito. A ultima
      // posicao conhecida ja abriu o mapa; aqui so vale leitura nova. Sem
      // sinal em 15 s, o vigia continua ouvindo e acerta depois.
      Position? position;
      try {
        position = await Geolocator.getCurrentPosition(locationSettings: _fused(LocationAccuracy.high))
            .timeout(const Duration(seconds: 15));
      } catch (_) {
        position = null;
      }
      if (position == null) {
        return const LocationResult(coords: fallbackCoords, granted: true, mocked: true);
      }
      return LocationResult(
        coords: Coords(position.latitude, position.longitude),
        granted: true,
        mocked: false,
        accuracyMeters: position.accuracy,
      );
    } catch (_) {
      return const LocationResult(coords: fallbackCoords, granted: false, mocked: true);
    }
  }

  /// Posicao pelo FusedLocationProvider do Google Play (pedido do Evandro,
  /// 29/10/2026): junta GPS, Wi-Fi e antenas, acha o passageiro mais rapido e
  /// gasta menos bateria. Celular sem Google Play cai sozinho no GPS puro.
  static LocationSettings _fused(LocationAccuracy precisao, {int distanceFilter = 0, int segundos = 5}) {
    if (defaultTargetPlatform == TargetPlatform.android) {
      return AndroidSettings(
        accuracy: precisao,
        distanceFilter: distanceFilter,
        forceLocationManager: false,
        intervalDuration: Duration(seconds: segundos),
      );
    }
    return LocationSettings(accuracy: precisao, distanceFilter: distanceFilter);
  }

  void _vigiarPosicao() {
    _vigia?.cancel();
    try {
      _vigia = Geolocator.getPositionStream(
        locationSettings: _fused(LocationAccuracy.best, distanceFilter: 3, segundos: 2),
      ).listen((position) {
        gpsParou = false;
        final mudou = _filtroGps.adicionar(Coords(position.latitude, position.longitude),
            precisao: position.accuracy, velocidade: position.speed, em: position.timestamp);
        final filtrada = _filtroGps.posicao;
        if (filtrada == null || (!mudou && localizacaoReal)) return;
        _usarLeitura(filtrada, _filtroGps.precisao ?? position.accuracy);
        notifyListeners();
      }, onError: (_) {
        gpsParou = true;
        notifyListeners();
      });
    } catch (_) {
      // Sem GPS continuo o aplicativo segue com a leitura unica.
    }
  }

  @override
  void dispose() {
    AuthState.aoTrocarDeConta.remove(limparDaConta);
    _vigia?.cancel();
    super.dispose();
  }
}
