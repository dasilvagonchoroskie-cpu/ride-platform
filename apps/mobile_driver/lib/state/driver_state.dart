import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'package:geolocator/geolocator.dart';

import '../core/api/api_client.dart';
import '../core/config/app_config.dart';
import '../core/legal/legal_content.dart';
import '../core/native/corridas_nativo.dart';
import '../core/storage/app_storage.dart';
import '../core/storage/identidade_aparelho.dart';
import '../core/taximetro.dart';
import '../core/utils/formatters.dart';
import '../core/utils/geo.dart';
import '../core/utils/filtro_gps.dart';
import '../core/situacao_veiculo.dart';
import '../data/demo/driver_demo.dart';
import '../data/models/driver_models.dart';
import '../data/models/entrega_manual.dart';
import '../core/avisos.dart';
import '../core/medida.dart';
import '../core/mapa_config.dart';
import '../core/mapa/uso_local.dart';

/// Estado do motorista: cadastro, documentos, status online, ofertas,
/// corrida em andamento e carteira.
class DriverState extends ChangeNotifier with WidgetsBindingObserver {
  /// [client] so e passado nos testes automaticos (servidor de mentira).
  DriverState({ApiClient? client}) : _client = client ?? ApiClient() {
    // Login renovado: o vigia de chamados em segundo plano passa a usar o
    // acesso novo (com o velho ele parava de procurar chamados).
    ApiClient.aoRenovarToken = (token) {
      if (isOnline && AppConfig.hasApi) unawaited(CorridasNativo.iniciar(AppConfig.apiUrl, token));
    };
    // Login vencido de vez (refresh tambem venceu): volta para a tela de entrar.
    ApiClient.aoSessaoExpirar = () {
      if (profile == null && dadosCadastro == null) return;
      avisar('Sua sessão expirou. Entre de novo com seu telefone.');
      unawaited(logout());
    };
  }

  final ApiClient _client;

  /// Cliente do servidor (telas de perfil, documentos e historico).
  ApiClient get api => _client;

  DriverProfile? profile;
  VehicleInfo? vehicle;
  List<DriverDocumentItem> documents = DriverDemo.initialDocuments();

  bool ready = false;
  bool loading = false;
  String? error;

  // ---- Online/offline e posicao ----
  Coords position = fallbackCoords;
  double? positionAccuracy;
  bool locationDenied = false;
  Timer? _heartbeat;
  Timer? _statusTimer;

  /// Autorizacoes do Android (localizacao, notificacao, sobrepor, bateria,
  /// tela cheia). null = ainda nao conferidas.
  Map<String, bool> permissoes = const {};

  /// Celular onde o app esta (familia, marca, modelo, sistema, ajustes extras).
  Map<String, dynamic> aparelho = const {};
  bool? permissoesOk;

  /// true quando o GPS deu a posicao AGORA (nesta abertura do app).
  bool posicaoReal = false;

  /// Mapa primeiro (29/10/2026): a ultima posicao deste celular abre o mapa
  /// na hora; o GPS acerta depois. O envio ao servidor e o taximetro usam so
  /// a posicao do GPS ([posicaoReal]).
  bool posicaoGuardada = false;
  bool get temPosicao => posicaoReal || posicaoGuardada;

  /// A posicao da tela e so o centro da cidade do cadastro (veio do
  /// servidor): serve para abrir o mapa, nunca para um socorro.
  bool soCentroDaCidade = false;

  /// O GPS parou no meio do uso.
  bool gpsParou = false;

  /// Quando o GPS deu a ultima leitura.
  DateTime? posicaoLidaEm;

  /// Posicao que pode ir num SOS: nunca o ponto padrao nem o centro da
  /// cidade. Mandar o socorro para um lugar inventado e pior que dizer que
  /// nao ha localizacao.
  PosicaoSos? get posicaoSos {
    if (posicaoReal) {
      // Sem o GPS ligado direto (motorista indisponivel), a leitura envelhece.
      final lida = posicaoLidaEm;
      final parada = _gps == null && (lida == null || DateTime.now().difference(lida) > const Duration(minutes: 1));
      return (coords: position, antiga: locationDenied || gpsParou || parada);
    }
    if (posicaoGuardada && !soCentroDaCidade) return (coords: position, antiga: true);
    return null;
  }

  /// Sobe quando o GPS de verdade chega depois de o mapa abrir na posicao
  /// guardada: o mapa vai ate o lugar certo.
  int recentrarMapa = 0;
  StreamSubscription<Position>? _gps;

  /// Filtro do GPS (Evandro, 30/10/2026: "melhorar a precisao do GPS"):
  /// suaviza o zigue-zague, ignora a tremida parado e os saltos, e acha o
  /// rumo do carro.
  final FiltroGps _filtroGps = FiltroGps();

  /// Para onde o carro aponta (graus, 0 = norte): o mapa gira o carro para
  /// andar no sentido da rua. Null ate andar um pouco.
  double? rumo;

  /// Situacao do carro no mapa (cor): livre (verde), em corrida (laranja) ou
  /// offline (cinza) — as mesmas cores da Central.
  SituacaoVeiculo get situacaoDoCarro =>
      !isOnline ? SituacaoVeiculo.offline : (activeRide != null ? SituacaoVeiculo.ocupado : SituacaoVeiculo.livre);

  // ---- Oferta recebida ----
  RideOffer? offer;
  int offerSecondsLeft = 0;
  Timer? _offerTimer;

  /// Confere a corrida no servidor a cada 5 s: se o passageiro cancelar,
  /// o motorista fica sabendo na hora (antes so descobria ao tocar em
  /// "Cheguei" e receber um erro).
  Timer? _vigiaCorrida;
  bool _conferindo = false;

  /// Telefone do passageiro da corrida atual (para ligar/WhatsApp).
  String? telefonePassageiro;

  // ---- Corrida em andamento ----
  DriverRide? activeRide;

  /// Valor final calculado pelo servidor ao encerrar: e o que o motorista
  /// cobra do passageiro (pode diferir da estimativa).
  int? valorFinalCents;
  List<Coords> routeToPickup = [];
  List<Coords> tripRoute = [];

  /// Caminho pelas ruas da oferta na tela (ate o embarque e a viagem).
  List<Coords> rotaOfertaAteEmbarque = const [];
  List<Coords> rotaOfertaViagem = const [];
  DateTime _rotaPedidaEm = DateTime.fromMillisecondsSinceEpoch(0);
  bool _buscandoRota = false;

  // ---- Taximetro (Evandro, 08/10/2026: "a contagem do valor na corrida") ----
  /// TAXIMETRO (valor corre pelo trajeto) ou FECHADO (o estimado), pela Central.
  String cobranca = 'TAXIMETRO';
  TarifaDaCorrida? tarifa;
  Taximetro taximetro = Taximetro();
  DateTime? viagemIniciouEm;
  DateTime _taximetroEnviadoEm = DateTime.fromMillisecondsSinceEpoch(0);
  DateTime _taximetroGuardadoEm = DateTime.fromMillisecondsSinceEpoch(0);

  bool get precoFechado => cobranca == 'FECHADO';

  int get segundosDeViagem {
    final inicio = viagemIniciouEm;
    return inicio == null ? 0 : DateTime.now().difference(inicio).inSeconds.clamp(0, 1 << 30);
  }

  int get segundosDeEspera {
    final chegou = chegouEm;
    final inicio = viagemIniciouEm;
    if (chegou == null || inicio == null) return 0;
    return inicio.difference(chegou).inSeconds.clamp(0, 1 << 30);
  }

  /// O valor que o taximetro marca agora (ou o estimado, se for preco fechado
  /// ou se a tabela ainda nao chegou do servidor).
  int get valorAgoraCents {
    final ride = activeRide;
    if (ride == null) return 0;
    final t = tarifa;
    if (precoFechado || t == null || ride.phase != RidePhase.inProgress) return ride.offer.fareCents;
    return t.valorCents(
      metros: taximetro.metros,
      segundosViagem: segundosDeViagem,
      // Tempo parado: espera no embarque + paradas na viagem (a mesma conta do servidor).
      segundosEspera: segundosDeEspera + paradasValendo,
    );
  }

  /// Paradas da viagem que entram na conta (a mesma regra do servidor: nunca
  /// mais que o tempo de viagem menos o minimo para rodar a distancia).
  int get paradasValendo {
    final informadas = taximetro.paradasAte();
    if (informadas <= 0) return 0;
    final cabe = (segundosDeViagem - taximetro.metros / 22.2).floor();
    return informadas.clamp(0, cabe < 0 ? 0 : cabe).clamp(0, 4 * 3600);
  }

  // ---- Painel (dados reais do servidor) ----
  /// Resumo de hoje: alimenta o valor no topo da tela inicial.
  ActivitySummary? hoje;

  /// Carteira pre-paga (comissao descontada a cada corrida).
  WalletInfo? carteira;

  /// Cadastro como esta no servidor (dados pessoais, CNH, Pix).
  Map<String, dynamic>? dadosCadastro;

  /// Veiculos cadastrados no servidor.
  List<Map<String, dynamic>> veiculos = const [];

  /// Categorias que o motorista pode pedir (Popular, Conforto, Premium...).
  /// Evandro, 29/10/2026: escolhe no cadastro do carro e a Central aprova.
  List<Map<String, dynamic>> categorias = const [];

  /// Categoria escolhida no primeiro cadastro (vai junto com o carro).
  String? categoriaDoCadastro;

  /// Olho na tela Atividades: esconde os valores de quem estiver do lado.
  bool ocultarValores = false;

  bool get isOnline => profile?.isOnline ?? false;
  bool get isApproved => profile?.approval == DriverApproval.approved;
  bool get isOnboarded => profile?.isOnboarded ?? false;

  int get documentsApproved => documents.where((d) => d.isApproved).length;
  int get documentsTotal => documents.length;
  bool get documentsComplete => documentsApproved == documentsTotal;
  bool get hasPendingDocuments => documents.any((d) => d.isPending);
  bool get hasRejectedDocuments => documents.any((d) => d.isRejected);

  int get ganhosHojeCents => hoje?.earningCents ?? 0;

  // ------------------------------------------------------------------
  // Ciclo de vida
  // ------------------------------------------------------------------
  Future<void> restore() async {
    final raw = await AppStorage.read(AppStorage.driverProfile);
    if (raw != null && raw.isNotEmpty) {
      try {
        profile = DriverProfile.fromJson(jsonDecode(raw) as Map<String, dynamic>);
      } catch (_) {
        profile = null;
      }
    }

    final rawRide = await AppStorage.read(AppStorage.activeRide);
    if (rawRide != null && rawRide.isNotEmpty) {
      try {
        activeRide = DriverRide.fromJson(jsonDecode(rawRide) as Map<String, dynamic>);
      } catch (_) {
        activeRide = null;
      }
    }

    if (activeRide != null) await _lerTaximetro();
    await _lerAvisoSaldoFechado();
    // Mapa primeiro: a ultima posicao guardada ja abre o mapa.
    await _lerPosicaoGuardada();

    WidgetsBinding.instance.addObserver(this);
    // Recados do vigia nativo: chamado novo (busca agora) e corrida aceita
    // na tela de chamado em tela cheia (traz a corrida do servidor).
    CorridasNativo.ouvir(
      chamadoNovo: () {
        if (isOnline && offer == null && activeRide == null && AppConfig.hasApi) _buscarChamados();
      },
      corridaAceita: () => unawaited(retomarCorridaDoServidor()),
    );
    await checarPermissoes();
    ready = true;
    notifyListeners();
    if (profile != null) _vigiarAprovacao();
    if (profile != null) unawaited(conferirTermos());
    // Aberto de novo ainda "em analise": pergunta ja, sem esperar 20 s.
    if (profile != null && !isApproved) unawaited(refreshFromServer());
    if (profile != null && isApproved) unawaited(atualizarPainel());
    // Corrida aceita pela tela de chamado nativa (app fechado): abre nela.
    if (profile != null && isApproved && activeRide == null) unawaited(retomarCorridaDoServidor());
    if (profile != null) unawaited(registrarPush());
    // Reabriu o aplicativo ja disponivel: religa tudo, senao ele ficaria
    // "disponivel" sem estar ouvindo chamado nenhum.
    if (isOnline) {
      unawaited(_iniciarGps());
      _startHeartbeat();
      unawaited(_ligarServicoNativo());
    }
    if (activeRide != null) {
      _vigiarCorrida();
      // Corrida aberta: o GPS mede o taximetro e redesenha a rota mesmo se
      // o motorista nao estiver "disponivel".
      if (!isOnline) unawaited(_iniciarGps());
      unawaited(_buscarRotas(forcar: true));
    }
  }

  void _vigiarCorrida() {
    _vigiaCorrida?.cancel();
    if (!AppConfig.hasApi) return;
    _vigiaCorrida = Timer.periodic(const Duration(seconds: 5), (_) => conferirCorrida());
    unawaited(conferirCorrida());
  }

  void _pararVigia() {
    _vigiaCorrida?.cancel();
    _vigiaCorrida = null;
  }

  /// Uma consulta: a corrida continua aberta no servidor? Em que fase?
  Future<void> conferirCorrida() async {
    final ride = activeRide;
    if (ride == null || ride.phase == RidePhase.completed || _conferindo || !AppConfig.hasApi) return;
    _conferindo = true;
    try {
      final r = await _client.request('GET', '/driver/rides/current') as Map<String, dynamic>;
      if (activeRide?.offer.id != ride.offer.id) return;
      final corrida = r['ride'] as Map<String, dynamic>?;
      if (corrida == null || corrida['id'] != ride.offer.id) {
        // Saiu das corridas abertas sem o motorista encerrar: cancelada.
        _avisar('A corrida foi cancelada pelo passageiro. Você está livre para outro chamado.');
        await _soltarCorrida();
        return;
      }
      final passageiro = corrida['passenger'] as Map<String, dynamic>?;
      telefonePassageiro = passageiro?['phone'] as String?;
      // Chat: mensagem nova do passageiro avisa com vibracao e aviso na tela.
      final naoLidas = (corrida['mensagensNaoLidas'] as num?)?.toInt() ?? 0;
      if (naoLidas > mensagensNaoLidas) {
        unawaited(HapticFeedback.heavyImpact());
        avisar(naoLidas == 1 ? 'Nova mensagem do passageiro.' : '$naoLidas mensagens novas do passageiro.');
      }
      mensagensNaoLidas = naoLidas;
      final fase = switch (corrida['status'] as String?) {
        'DRIVER_WAITING' => RidePhase.waitingPassenger,
        'IN_PROGRESS' => RidePhase.inProgress,
        _ => RidePhase.toPickup,
      };
      // Tabela de preco e modo de cobranca (taximetro ou preco fechado).
      tarifa = TarifaDaCorrida.doServidor(corrida['tarifa']) ?? tarifa;
      final modo = corrida['cobranca'];
      if (modo == 'TAXIMETRO') cobranca = 'TAXIMETRO';
      if (modo == 'FECHADO') cobranca = 'FECHADO';
      chegouEm ??= DateTime.tryParse(corrida['arrivedAt'] as String? ?? '')?.toLocal();
      if (fase == RidePhase.inProgress) {
        viagemIniciouEm ??= DateTime.tryParse(corrida['startedAt'] as String? ?? '')?.toLocal();
        unawaited(_enviarTaximetro());
      }
      if (fase != ride.phase) {
        activeRide = ride.copyWith(phase: fase);
        if (fase == RidePhase.inProgress) _comecarTaximetro();
        await _persistRide();
        unawaited(_buscarRotas(forcar: true));
      }
      notifyListeners();
    } catch (_) {
      // Sem rede nesta volta: confere de novo na proxima.
    } finally {
      _conferindo = false;
    }
  }

  /// Mensagens do passageiro que o motorista ainda nao abriu.
  int mensagensNaoLidas = 0;

  /// Abriu o chat: as mensagens ficam lidas no servidor.
  void mensagensLidas() {
    mensagensNaoLidas = 0;
    notifyListeners();
  }

  Future<void> _soltarCorrida() async {
    _pararVigia();
    mensagensNaoLidas = 0;
    activeRide = null;
    valorFinalCents = null;
    telefonePassageiro = null;
    routeToPickup = [];
    tripRoute = [];
    _zerarTaximetro();
    await AppStorage.remove(AppStorage.activeRide);
    notifyListeners();
    unawaited(atualizarPainel());
  }

  /// Motorista desiste da corrida aceita (antes do embarque).
  Future<bool> cancelarCorrida(String motivo) async {
    final ride = activeRide;
    if (ride == null) return true;
    if (AppConfig.hasApi) {
      try {
        await _client.request('POST', '/driver/rides/${ride.offer.id}/cancel', body: {'reason': motivo});
      } on ApiException catch (e) {
        _avisar(e.message);
        await conferirCorrida();
        return false;
      } catch (_) {
        _avisar('Sem conexão com o servidor. A corrida NÃO foi cancelada.');
        return false;
      }
    }
    await _soltarCorrida();
    return true;
  }

  // ------------------------------------------------------------------
  // Autorizacoes do Android e servico nativo de alarme
  // ------------------------------------------------------------------

  Future<void> checarPermissoes() async {
    permissoes = await CorridasNativo.permissoes();
    if (aparelho.isEmpty) aparelho = await CorridasNativo.aparelho();
    permissoesOk = CorridasNativo.essenciaisOk(permissoes, aparelho);
    notifyListeners();
    if (permissoes['localizacao'] == true) unawaited(lerPosicaoInicial());
  }

  /// Motorista confirmou (ou desfez) um ajuste do fabricante. O nativo ja
  /// guardou; aqui a tela atualiza na hora.
  void marcarAjuste(String chave, bool feito) {
    permissoes = {...permissoes, 'x_$chave': feito};
    permissoesOk = CorridasNativo.essenciaisOk(permissoes, aparelho);
    notifyListeners();
  }

  /// Primeira posicao, antes mesmo de ficar disponivel: o mapa abre onde o
  /// motorista esta, nunca numa cidade fixa.
  Future<void> lerPosicaoInicial() async {
    if (posicaoReal) return;
    // 1) A ultima posicao do Android abre o mapa na hora (sem ligar o GPS).
    if (!posicaoGuardada) {
      try {
        final p = await Geolocator.getLastKnownPosition().timeout(const Duration(seconds: 2));
        if (p != null && !posicaoReal) {
          position = Coords(p.latitude, p.longitude);
          posicaoGuardada = true;
          notifyListeners();
        }
      } catch (_) {
        // Sem a do Android: fica a guardada pelo app (se houver).
      }
    }
    // 2) A posicao de agora, pelo GPS.
    try {
      final p = await Geolocator.getCurrentPosition().timeout(const Duration(seconds: 15));
      if (!posicaoReal) _usarLeituraDoGps(Coords(p.latitude, p.longitude), p.accuracy);
      notifyListeners();
    } catch (_) {
      // Sem sinal agora; com a posicao guardada o mapa ja esta aberto, e a
      // tela "Localizando" (sem posicao nenhuma) oferece tentar de novo.
    }
  }

  void _usarLeituraDoGps(Coords c, double? precisao) {
    final eraGuardada = !posicaoReal && posicaoGuardada;
    position = c;
    positionAccuracy = precisao;
    posicaoReal = true;
    posicaoLidaEm = DateTime.now();
    gpsParou = false;
    soCentroDaCidade = false;
    Medida.marcar('gps');
    if (eraGuardada) recentrarMapa++;
    _guardarPosicao(c);
  }

  DateTime? _posicaoGuardadaEm;

  /// Guarda a posicao para a proxima abertura (no maximo 1 vez por minuto).
  void _guardarPosicao(Coords c) {
    final agora = DateTime.now();
    final antes = _posicaoGuardadaEm;
    if (antes != null && agora.difference(antes) < const Duration(minutes: 1)) return;
    _posicaoGuardadaEm = agora;
    unawaited(AppStorage.write(
      AppStorage.ultimaPosicao,
      jsonEncode({'lat': c.latitude, 'lng': c.longitude, 'em': agora.toIso8601String()}),
    ));
  }

  /// Primeira abertura neste celular, sem GPS e sem posicao guardada: abre
  /// o mapa na ultima posicao que o servidor conhece (ou no centro da cidade
  /// do motorista) em vez de ficar em "Localizando voce" ate o GPS responder
  /// (medicao no 4G de 29/10/2026: 20 s ou mais sem mapa). Quando o GPS
  /// chega, o mapa vai para a posicao certa.
  void usarPosicaoDoServidor(Map<String, dynamic> d) {
    if (temPosicao) return;
    for (final k in const ['ultimaPosicao', 'praca']) {
      final m = d[k];
      if (m is Map && m['latitude'] is num && m['longitude'] is num) {
        position = Coords((m['latitude'] as num).toDouble(), (m['longitude'] as num).toDouble());
        posicaoGuardada = true;
        soCentroDaCidade = k == 'praca';
        Medida.marcar('posicao-do-servidor');
        notifyListeners();
        return;
      }
    }
  }

  Future<void> _lerPosicaoGuardada() async {
    try {
      final raw = await AppStorage.read(AppStorage.ultimaPosicao);
      if (raw == null || raw.isEmpty) return;
      final m = jsonDecode(raw) as Map<String, dynamic>;
      position = Coords((m['lat'] as num).toDouble(), (m['lng'] as num).toDouble());
      posicaoGuardada = true;
      soCentroDaCidade = false;
    } catch (_) {
      // Copia corrompida: espera o GPS.
    }
  }

  /// Liga o vigia nativo: consulta chamados e toca o alarme mesmo com o
  /// aplicativo fechado e a tela apagada.
  Future<void> _ligarServicoNativo() async {
    if (!AppConfig.hasApi) return;
    final token = await AppStorage.read(AppStorage.accessToken);
    if (token == null || token.isEmpty) return;
    await CorridasNativo.iniciar(AppConfig.apiUrl, token);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) return;
    checarPermissoes();
    if (profile != null) unawaited(conferirTermos());
    // Voltou para o aplicativo (ex.: depois de aprovar na Central no mesmo
    // celular): confere a aprovacao na hora. Com o app em segundo plano o
    // Android congela o relogio de 20 s e a tela ficava parada.
    if (profile != null && !isApproved && AppConfig.hasApi) unawaited(refreshFromServer());
    // Voltou por causa de um chamado (ou o motorista abriu o app): busca
    // na hora, sem esperar a proxima volta do relogio.
    if (isOnline && offer == null && activeRide == null && AppConfig.hasApi) {
      _buscarChamados();
    }
    // Garante o vigia de chamados de pe (o Android pode ter derrubado).
    if (isOnline) unawaited(_ligarServicoNativo());
    if (profile != null && isApproved) unawaited(conferirNaoLidas());
    // Aceitou na tela de chamado nativa e voltou para o app: abre na corrida.
    if (activeRide == null && profile != null && isApproved) unawaited(retomarCorridaDoServidor());
  }

  bool _retomando = false;

  /// Corrida aceita fora desta tela (tela de chamado nativa com o app
  /// fechado): o servidor diz qual e a corrida em andamento e o aplicativo
  /// abre direto nela.
  /// Corrida manual (Evandro, 09/10/2026): confere se o telefone ou e-mail
  /// tem conta. O servidor devolve so o primeiro nome.
  Future<({bool encontrado, String? primeiroNome})> buscarPassageiro(String contato) async {
    final r = await _client.request('POST', '/driver/manual-rides/buscar-passageiro', body: {'contato': contato.trim()})
        as Map<String, dynamic>;
    return (encontrado: r['encontrado'] == true, primeiroNome: r['primeiroNome'] as String?);
  }

  /// Abre a corrida manual ja com "cheguei" no lugar onde o motorista esta;
  /// a tela da corrida assume (falta so deslizar "Iniciar viagem").
  Future<void> lancarCorridaManual({required String contato, String? nome}) async {
    if (!posicaoReal) {
      // O embarque da corrida manual define o preco: so com o GPS de agora.
      throw ApiException('SEM_GPS', 'Aguarde o GPS achar onde você está para lançar a corrida.');
    }
    final p = position;
    await _client.request('POST', '/driver/manual-rides', body: {
      'contato': contato.trim(),
      if (nome != null && nome.trim().length >= 2) 'passengerName': nome.trim(),
      'pickup': {
        'address': 'Corrida manual - embarque no local do motorista',
        'latitude': p.latitude,
        'longitude': p.longitude,
      },
    });
    await retomarCorridaDoServidor();
    await conferirCorrida();
  }

  // ------------------------------------------------------------------
  // Entrega manual do Comercio (12/11/2026). O servidor confere TUDO (cidade
  // do motorista, loja aprovada, chave geral, Entrega ligada, veiculo aceito)
  // e calcula o preco; aqui so se pergunta e se mostra.
  // ------------------------------------------------------------------

  /// Procura o estabelecimento por telefone, e-mail ou nome (so os da cidade do motorista).
  Future<ResultadoDaBusca> buscarEstabelecimento(String busca) async => ResultadoDaBusca.fromJson(
      await _client.request('POST', '/driver/manual-deliveries/buscar', body: {'busca': busca.trim()}) as Map<String, dynamic>);

  Future<PerfilDoEstabelecimento> perfilDoEstabelecimento(String id) async => PerfilDoEstabelecimento.fromJson(
      await _client.request('GET', '/driver/manual-deliveries/estabelecimentos/$id') as Map<String, dynamic>);

  /// Endereco no mapa (o mesmo servico da corrida), perto do motorista.
  Future<List<LugarAchado>> buscarEnderecoDaEntrega(String texto) async {
    final r = await _client.request('GET', '/geo/search', query: {
      'q': texto.trim(),
      'lat': '${position.latitude}',
      'lng': '${position.longitude}',
    });
    return [for (final x in (r is List ? r : const [])) ?LugarAchado.tentar(x)];
  }

  /// Preco oficial do servidor pelo veiculo do motorista. Nao cria nada.
  /// null = sem preco para este veiculo agora.
  Future<CotacaoDaEntrega?> cotarEntregaManual(DadosDaEntregaManual d) async =>
      CotacaoDaEntrega.ler(await _client.request('POST', '/driver/manual-deliveries/cotar', body: d.toJson()) as Map<String, dynamic>);

  /// Lanca a entrega: o servidor abre o pedido oficial do Comercio e ja entrega
  /// a este motorista. Depois a tela da corrida assume. Em queda de rede, repita
  /// com a MESMA [chave]: o servidor nao duplica.
  Future<void> lancarEntregaManual(DadosDaEntregaManual d, {required String chave, required CotacaoDaEntrega cotacao}) async {
    await _client.request(
      'POST',
      '/driver/manual-deliveries',
      body: d.toJson(chave: chave, cotacao: cotacao.cotacao, valorEsperadoCents: cotacao.valorCents),
    );
    await retomarCorridaDoServidor();
    await conferirCorrida();
  }

  Future<void> retomarCorridaDoServidor() async {
    if (!AppConfig.hasApi || activeRide != null || _retomando) return;
    _retomando = true;
    try {
      final r = await _client.request('GET', '/driver/rides/current') as Map<String, dynamic>;
      final c = r['ride'] as Map<String, dynamic>?;
      if (c == null || activeRide != null) return;
      final passageiro = c['passenger'] as Map<String, dynamic>?;
      final tarifa = (c['estimatedFareCents'] as num?)?.toInt() ?? 0;
      final comissao = double.tryParse('${c['commissionPercent'] ?? ''}') ?? 8;
      double numero(Object? v) => v is num ? v.toDouble() : double.tryParse('$v') ?? 0;
      final o = RideOffer(
        id: c['id'] as String,
        code: c['code'] as String? ?? '',
        passengerName: passageiro?['name'] as String? ?? 'Passageiro',
        passengerRating: 5,
        pickupAddress: c['pickupAddress'] as String? ?? '',
        pickupCoords: Coords(numero(c['pickupLat']), numero(c['pickupLng'])),
        dropoffAddress: c['dropoffAddress'] as String? ?? '',
        dropoffCoords: Coords(numero(c['dropoffLat']), numero(c['dropoffLng'])),
        distanceToPickupMeters: 0,
        tripDistanceMeters: (c['distanceMeters'] as num?)?.toInt() ?? 0,
        durationSeconds: (c['durationSeconds'] as num?)?.toInt() ?? 0,
        fareCents: tarifa,
        earningCents: (tarifa * (100 - comissao) / 100).round(),
        paymentMethod: switch (c['paymentMethodType'] as String?) {
          'PIX' => 'Pix',
          'CREDIT_CARD' || 'DEBIT_CARD' => 'Cartão (maquininha)',
          _ => 'Dinheiro',
        },
        paradas: ParadaDaCorrida.lista(c['paradas']),
        semDestino: c['semDestino'] == true || c['dropoffPlaceId'] == 'SEM_DESTINO',
        entrega: EntregaDoChamado.ler(c['entrega']),
      );
      final fase = switch (c['status'] as String?) {
        'DRIVER_WAITING' => RidePhase.waitingPassenger,
        'IN_PROGRESS' => RidePhase.inProgress,
        _ => RidePhase.toPickup,
      };
      // Aceita pela tela de chamado (app fechado) e o "a caminho" nao foi:
      // avisa agora, para o passageiro ver o motorista vindo.
      if (c['status'] == 'DRIVER_ASSIGNED') {
        unawaited(_client
            .request('POST', '/driver/rides/${o.id}/arriving',
                body: {'latitude': position.latitude, 'longitude': position.longitude})
            .catchError((_) => null));
      }
      telefonePassageiro = passageiro?['phone'] as String?;
      chegouEm = DateTime.tryParse(c['arrivedAt'] as String? ?? '')?.toLocal();
      viagemIniciouEm = DateTime.tryParse(c['startedAt'] as String? ?? '')?.toLocal();
      activeRide = DriverRide(
        offer: o,
        phase: fase,
        startedAt: (c['acceptedAt'] as String?) ?? DateTime.now().toIso8601String(),
      );
      routeToPickup = [position, o.pickupCoords];
      tripRoute = [o.pickupCoords, o.dropoffCoords];
      _clearOffer();
      await _persistRide();
      notifyListeners();
      _vigiarCorrida();
      unawaited(_buscarRotas(forcar: true));
      if (!isOnline) unawaited(_iniciarGps());
    } catch (_) {
      // Sem corrida aberta ou sem rede: segue como esta.
    } finally {
      _retomando = false;
    }
  }

  // ------------------------------------------------------------------
  // Login real por codigo (servidor)
  // ------------------------------------------------------------------

  /// Pede o codigo. Em ambiente de teste o servidor devolve o proprio
  /// codigo na resposta (debugCode) — assim da para entrar sem SMS.
  Future<String?> requestOtp(String phone) async {
    final data = await _client.request('POST', '/auth/otp/request', body: {
      'phone': phone,
      'purpose': 'LOGIN',
      // O servidor reconhece o celular que ja entrou na conta.
      'device': await IdentidadeDoAparelho.dados(),
    }) as Map<String, dynamic>;
    // Sem SMS, o codigo do telefone vai para o e-mail da conta.
    codigoEnviadoPara = data['destino'] as String?;
    return data['debugCode'] as String?;
  }

  /// Para onde o ultimo codigo foi (ex.: "e-mail e•••@gmail.com").
  String? codigoEnviadoPara;

  /// Telefone digitado que ainda nao tinha conta: a conta nasce pelo e-mail
  /// e o cadastro ja vem com este telefone preenchido.
  String? telefoneParaCadastro;

  /// Codigo pelo e-mail (gratis; o SMS ainda nao esta contratado).
  Future<String?> requestOtpEmail(String email) async {
    final data = await _client.request('POST', '/auth/otp/request', body: {
      'email': email.trim().toLowerCase(),
      'purpose': 'LOGIN',
      'device': await IdentidadeDoAparelho.dados(),
    }) as Map<String, dynamic>;
    return data['debugCode'] as String?;
  }

  /// Formas de entrar que o servidor aceita agora (telefone so com SMS).
  Future<({bool telefone, bool email})> canaisDeEntrada() async {
    try {
      final data = await _client.request('GET', '/app/config') as Map<String, dynamic>;
      final l = data['login'] as Map<String, dynamic>? ?? const {};
      return (telefone: l['telefone'] as bool? ?? true, email: l['email'] as bool? ?? false);
    } catch (_) {
      return (telefone: true, email: false);
    }
  }

  /// "Entrar com Google": codigo publico que o servidor manda quando a opcao
  /// esta ligada. Sem ele, o botao nao aparece.
  Future<String?> idDoGoogle() async {
    try {
      final data = await _client.request('GET', '/app/config') as Map<String, dynamic>;
      final google = (data['login'] as Map<String, dynamic>?)?['google'];
      return google is String && google.isNotEmpty ? google : null;
    } catch (_) {
      return null;
    }
  }

  /// Entra com o comprovante do Google. Devolve null quando entrou; devolve o
  /// e-mail quando o servidor quer que ele seja confirmado pelo codigo.
  Future<String?> entrarComGoogle(String comprovante) async {
    final data = await _client.request('POST', '/auth/google', body: {
      'idToken': comprovante,
      'role': 'DRIVER',
      'device': await IdentidadeDoAparelho.dados(),
    }) as Map<String, dynamic>;
    if (data['precisaCodigoEmail'] == true) return data['email'] as String;
    await _abrirSessao(data, '');
    return null;
  }

  /// E-mail da conta (preenche o cadastro).
  String? email;

  /// Cidades da operacao (Goiatuba, Teutonia...). Com mais de uma, o
  /// cadastro pergunta onde o motorista vai trabalhar.
  List<({String id, String nome})> pracas = const [];

  Future<void> carregarPracas() async {
    if (!AppConfig.hasApi) return;
    try {
      final data = await _client.request('GET', '/app/config') as Map<String, dynamic>;
      pracas = [
        for (final p in (data['pracas'] as List? ?? const []).whereType<Map>())
          (id: p['id']?.toString() ?? '', nome: '${p['nome'] ?? ''} - ${p['uf'] ?? ''}'),
      ].where((p) => p.id.isNotEmpty).toList();
      notifyListeners();
    } catch (_) {
      // Sem rede: o servidor decide a cidade pela posicao do motorista.
    }
  }

  /// Link do relatorio de faturamento em PDF do periodo (Evandro, 08/10/2026:
  /// "o motorista gerar o relatorio dele, se precisar contabilizar").
  /// Devolve o endereco completo para abrir no navegador, ou null.
  Future<String?> linkDoRelatorio(DateTime de, DateTime ate) async {
    if (!AppConfig.hasApi) {
      _avisar('O relatório em PDF precisa de conexão com o servidor.');
      return null;
    }
    String dia(DateTime d) => '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
    try {
      final r = await _client.request('GET', '/driver/relatorio', query: {'de': dia(de), 'ate': dia(ate)}) as Map<String, dynamic>;
      final caminho = r['caminho'] as String?;
      return caminho == null ? null : '${AppConfig.apiUrl}$caminho';
    } on ApiException catch (e) {
      _avisar(e.message);
      return null;
    } catch (_) {
      _avisar('Sem conexão com o servidor. Tente de novo.');
      return null;
    }
  }

  /// Entra com o codigo. Devolve true quando o servidor acabou de CRIAR a
  /// conta (numero que nunca tinha entrado): a tela pergunta se o numero
  /// esta certo — um digito errado abria um cadastro vazio (08/10/2026).
  Future<bool> verifyOtp(String phone, String code, {String? emailLogin}) async {
    final data = await _client.request('POST', '/auth/otp/verify', body: {
      if (emailLogin != null) 'email': emailLogin.trim().toLowerCase() else 'phone': phone,
      'code': code,
      'purpose': 'LOGIN',
      'role': 'DRIVER',
      'device': await IdentidadeDoAparelho.dados(),
    }) as Map<String, dynamic>;

    final u = await _abrirSessao(data, phone);
    return data['isNewUser'] == true && u['driverId'] == null;
  }

  /// Guarda o acesso que o servidor acabou de entregar. A conta da Central
  /// nao entra neste aplicativo.
  Future<Map<String, dynamic>> _abrirSessao(Map<String, dynamic> data, String telefone) async {
    final u = data['user'] as Map<String, dynamic>;
    if (u['role'] == 'ADMIN') {
      throw ApiException('CONTA_ERRADA', 'Esta conta é da Central. Use o aplicativo da Central.');
    }
    await AppStorage.write(AppStorage.accessToken, data['accessToken'] as String? ?? '');
    final refresh = data['refreshToken'] as String?;
    if (refresh != null) await AppStorage.write(AppStorage.refreshToken, refresh);
    await _usarConta(u, telefone);
    return u;
  }

  /// "Numero errado" logo depois de entrar numa conta nova: o servidor apaga
  /// essa conta vazia e o aplicativo volta para a tela de entrar.
  Future<void> desfazerContaNova() async {
    if (AppConfig.hasApi) {
      try {
        await _client.request('POST', '/auth/desfazer-conta-nova');
      } catch (_) {
        // Conta ja usada ou sem rede: so sai dela.
      }
    }
    await logout();
  }

  /// CPF da conta (ex.: a de passageiro): ja vem preenchido no cadastro.
  String? cpfConta;

  /// Traz do servidor os dados que o cadastro ja pode preencher. O e-mail e o
  /// CPF so existiam na memoria: se o aplicativo fechasse no meio do cadastro
  /// (para olhar a CNH, por exemplo), voltavam vazios. Sem rede volta null.
  Future<({String? nome, String? email, String? cpf, String? telefone, String? cidade})?> buscarDadosDaConta() async {
    if (!AppConfig.hasApi || profile == null) return null;
    try {
      final u = await _client.request('GET', '/auth/me') as Map<String, dynamic>;
      email = u['email'] as String? ?? email;
      cpfConta = u['cpf'] as String? ?? cpfConta;
      return (
        nome: u['name'] as String?,
        email: u['email'] as String?,
        cpf: u['cpf'] as String?,
        telefone: u['phone'] as String?,
        cidade: u['cidade'] as String?,
      );
    } catch (_) {
      return null;
    }
  }

  /// Guarda a conta que acabou de entrar. Se ela ja e motorista (cadastrado
  /// antes, ou pela Central), traz o cadastro do servidor na hora: o app
  /// vai direto para a tela inicial, sem pedir os dados de novo.
  Future<void> _usarConta(Map<String, dynamic> u, String telefone) async {
    email = u['email'] as String?;
    cpfConta = u['cpf'] as String?;
    profile = DriverProfile(
      id: u['driverId'] as String? ?? u['id'] as String? ?? '',
      name: u['name'] as String? ?? 'Motorista',
      phone: u['phone'] as String? ?? telefone,
    ).copyWith(
      approval: _aprovacao(u['driverStatus'] as String?),
      termsAccepted: u['termsAccepted'] as bool? ?? false,
      termosDesatualizados: u['termosDesatualizados'] as bool? ?? false,
      avatarUrl: u['avatarUrl'] as String?,
    );
    if (u['driverId'] != null) await sincronizarCadastro();
    await _persistProfile();
    notifyListeners();
    _vigiarAprovacao();
    unawaited(registrarPush());
  }

  // ------------------------------------------------------------------
  // Mesma pessoa nos dois apps (Evandro, 08/10/2026): se o e-mail, o CPF
  // ou a CNH do cadastro sao de uma conta que ja existe (ex.: a de
  // passageiro), o servidor responde CONTA_EXISTENTE. O app manda um codigo
  // para ESSA conta e, com ele, entra nela e continua o cadastro.
  // ------------------------------------------------------------------

  /// Dados que identificam a pessoa no ultimo cadastro enviado.
  Map<String, String> _dadosDoCadastro = const {};

  Future<({String destino, String? codigoDeTeste})> pedirCodigoVinculo() async {
    final r = await _client.request('POST', '/auth/vincular-conta/codigo', body: _dadosDoCadastro) as Map<String, dynamic>;
    return (destino: r['destino'] as String? ?? 'a sua conta', codigoDeTeste: r['debugCode'] as String?);
  }

  /// Confere o codigo e passa a usar a conta que ja existe.
  Future<void> entrarNaContaVinculada(String codigo) async {
    final data = await _client.request('POST', '/auth/vincular-conta/entrar', body: {
      ..._dadosDoCadastro,
      'code': codigo.trim(),
      'device': await IdentidadeDoAparelho.dados(),
    }) as Map<String, dynamic>;
    await AppStorage.write(AppStorage.accessToken, data['accessToken'] as String? ?? '');
    final refresh = data['refreshToken'] as String?;
    if (refresh != null) await AppStorage.write(AppStorage.refreshToken, refresh);
    final u = data['user'] as Map<String, dynamic>;
    // A conta existente pode ainda nao ter aceitado os termos do motorista;
    // quem esta aqui ja aceitou nesta mesma tela de cadastro.
    if (u['termsAccepted'] != true || u['termosDesatualizados'] == true) {
      try {
        await _client.request('POST', '/auth/accept-terms', body: {'version': kTermsVersion});
      } catch (_) {}
      u['termsAccepted'] = true;
      u['termosDesatualizados'] = false;
    }
    await _usarConta(u, u['phone'] as String? ?? '');
  }

  static DriverApproval _aprovacao(String? s) {
    switch (s) {
      case 'APPROVED':
        return DriverApproval.approved;
      case 'REJECTED':
      case 'SUSPENDED':
      case 'BLOCKED':
        return DriverApproval.rejected;
      default:
        return DriverApproval.pending;
    }
  }

  /// Mostra o motivo na tela e guarda em [error].
  void _avisar(String mensagem) {
    error = mensagem;
    avisar(mensagem);
    notifyListeners();
  }

  /// Confere o cadastro ANTES de enviar, com a mensagem certa para cada
  /// campo. Dados errados eram recusados pelo servidor sem explicacao.
  static String? _validarCadastro({
    required String cpf,
    required String nascimento,
    required String cnh,
    required String validade,
  }) {
    if (!_cpfValido(cpf)) return 'CPF inválido. Confira os 11 números.';
    final hoje = DateTime.now();
    final nasc = _lerData(nascimento);
    if (nasc == null || !nasc.isBefore(hoje)) return 'Data de nascimento inválida. Use DD/MM/AAAA.';
    if (hoje.difference(nasc).inDays < 18 * 365) return 'É preciso ter 18 anos ou mais.';
    if (cnh.replaceAll(RegExp(r'\D'), '').length != 11) return 'O número da CNH tem 11 dígitos.';
    final venc = _lerData(validade);
    if (venc == null) return 'Validade da CNH inválida. Use DD/MM/AAAA.';
    if (!venc.isAfter(hoje)) return 'A CNH está vencida (validade ${dataCurta(venc)}). Confira a data no documento.';
    return null;
  }

  static DateTime? _lerData(String s) => lerDataBr(s);

  static bool _cpfValido(String entrada) {
    final c = entrada.replaceAll(RegExp(r'\D'), '');
    if (c.length != 11 || RegExp(r'^(\d)\1{10}$').hasMatch(c)) return false;
    int digito(int n) {
      var soma = 0;
      for (var i = 0; i < n; i++) {
        soma += int.parse(c[i]) * (n + 1 - i);
      }
      final r = (soma * 10) % 11;
      return r == 10 ? 0 : r;
    }

    return digito(9) == int.parse(c[9]) && digito(10) == int.parse(c[10]);
  }

  static String _paraIso(String data) => dataBrParaIso(data);

  /// Pergunta ao servidor se o aceite dos Termos continua valendo. O app do
  /// motorista fica dias aberto: sem isto ele nao saberia que o texto mudou.
  Future<void> conferirTermos() async {
    if (!AppConfig.hasApi || profile == null) return;
    try {
      final u = await _client.request('GET', '/auth/me') as Map<String, dynamic>;
      final atual = profile;
      final aceitos = u['termsAccepted'];
      if (atual == null || aceitos is! bool) return;
      final velhos = u['termosDesatualizados'] == true;
      if (atual.termsAccepted == aceitos && atual.termosDesatualizados == velhos) return;
      profile = atual.copyWith(termsAccepted: aceitos, termosDesatualizados: velhos);
      await _persistProfile();
      notifyListeners();
    } catch (_) {
      // Sem rede agora: confere na proxima abertura.
    }
  }

  /// Consulta o servidor para saber se o cadastro ja foi aprovado pela
  /// Central. Sem isto o motorista ficaria preso na tela "em analise"
  /// mesmo depois de aprovado.
  Future<void> refreshFromServer() async {
    if (!AppConfig.hasApi || profile == null) return;
    try {
      final u = await _client.request('GET', '/auth/me') as Map<String, dynamic>;
      await _mudarAprovacao(u['driverStatus'] as String?);
    } catch (_) {
      // Sem rede agora; tenta de novo na proxima volta do relogio.
    }
  }

  /// Aplica o status que veio do servidor. Quando a Central acabou de
  /// aprovar, avisa e o aplicativo vai sozinho para a tela inicial.
  Future<void> _mudarAprovacao(String? status) async {
    final atual = profile;
    if (atual == null || status == null) return;
    final nova = _aprovacao(status);
    if (atual.approval == nova) return;
    profile = atual.copyWith(approval: nova);
    await _persistProfile();
    notifyListeners();
    if (nova == DriverApproval.approved) {
      avisar('Cadastro aprovado pela Central! Você já pode ficar disponível.');
      unawaited(atualizarPainel());
    }
  }

  /// Botao "Atualizar status" da tela de analise: pergunta na hora ao
  /// servidor. Antes ele so recarregava os dados e nao olhava a aprovacao
  /// (o motorista aprovado continuava preso na tela "em analise").
  /// Devolve true se o cadastro ja esta aprovado.
  Future<bool> conferirAprovacao() async {
    if (!AppConfig.hasApi || profile == null) return isApproved;
    try {
      final u = await _client.request('GET', '/auth/me') as Map<String, dynamic>;
      await _mudarAprovacao(u['driverStatus'] as String?);
    } on ApiException catch (e) {
      avisar(e.message);
      return isApproved;
    } catch (_) {
      avisar('Sem conexão com o servidor. Confira a internet e tente de novo.');
      return isApproved;
    }
    await sincronizarCadastro();
    if (!isApproved) {
      avisar(profile?.approval == DriverApproval.rejected
          ? 'A Central não aprovou o cadastro. Fale com ela.'
          : 'Ainda aguardando a Central conferir o seu cadastro.');
    }
    return isApproved;
  }

  void _vigiarAprovacao() {
    _statusTimer?.cancel();
    if (!AppConfig.hasApi) return;
    _statusTimer = Timer.periodic(const Duration(seconds: 20), (_) {
      if (profile != null && profile!.approval != DriverApproval.approved) {
        refreshFromServer();
      } else if (profile != null) {
        conferirCarteira();
        // Ponto vermelho do sino: o servidor conta as nao lidas (1 vez por minuto).
        if (_voltasDoSino++ % 3 == 0) unawaited(conferirNaoLidas());
      }
    });
  }

  /// Ultimo lancamento visto e se ja estava bloqueado (para avisar so do novo).
  String? _ultimoLancamento;
  bool? _estavaBloqueado;

  /// Pergunta ao servidor o saldo (leve). Quando a Central lanca uma recarga,
  /// o motorista fica sabendo em ate 20 s: aviso na tela e saldo novo.
  Future<void> conferirCarteira() async {
    if (!AppConfig.hasApi) return;
    try {
      final r = await _client.request('GET', '/driver/wallet/resumo') as Map<String, dynamic>;
      final saldo = (r['balanceCents'] as num?)?.toInt() ?? 0;
      final bloqueado = r['blocking'] == true;
      final ultimo = r['last'] is Map ? r['last'] as Map : null;
      final idUltimo = ultimo?['id'] as String?;
      final mudou = idUltimo != null && _ultimoLancamento != null && idUltimo != _ultimoLancamento;
      final primeiraVez = _ultimoLancamento == null && _estavaBloqueado == null;

      // Durante a corrida nada de faixa embaixo cobrindo os botoes: a recarga
      // fica no sino e o saldo aparece como um icone pequeno no alto.
      final emCorrida = activeRide != null;
      if (!emCorrida && mudou && ultimo?['kind'] == 'CREDIT') {
        final valor = (ultimo?['amountCents'] as num?)?.toInt() ?? 0;
        avisar('Recarga confirmada: +${formatMoney(valor)}. Saldo: ${formatMoney(saldo)}.');
      } else if (!emCorrida && mudou && ultimo?['kind'] == 'DEBIT' && (ultimo?['description'] as String? ?? '').isNotEmpty) {
        final valor = (ultimo?['amountCents'] as num?)?.toInt() ?? 0;
        final desc = ultimo?['description'] as String? ?? '';
        if (!desc.toLowerCase().contains('comiss')) {
          avisar('Saldo removido pela Central: -${formatMoney(valor.abs())} ($desc). Saldo: ${formatMoney(saldo)}.');
        }
      }
      if (!primeiraVez && !emCorrida && bloqueado && _estavaBloqueado == false) {
        _avisar('Saldo insuficiente: você não recebe corridas até fazer uma recarga com a Central.');
      }
      final status = r['status'] as String?;
      final precisaRecarregar = mudou ||
          _estavaBloqueado != bloqueado ||
          carteira == null ||
          carteira!.balanceCents != saldo ||
          (status != null && status != carteira!.status);
      if (mudou) unawaited(conferirNaoLidas());
      _ultimoLancamento = idUltimo ?? _ultimoLancamento;
      _estavaBloqueado = bloqueado;
      if (precisaRecarregar) await carregarCarteira();
    } catch (_) {
      // Sem rede agora: tenta de novo na proxima volta.
    }
  }

  Future<void> demoLogin(String name, String phone) async {
    profile = DriverProfile(id: 'demo-$phone', name: name, phone: phone);
    await _persistProfile();
    notifyListeners();
  }

  /// Registra o aceite dos Termos/Privacidade.
  ///
  /// Mesma receita do aplicativo do passageiro: tenta avisar o servidor
  /// quando ha rede, mas aceita localmente mesmo se a chamada falhar —
  /// o motorista nao pode ficar presos na tela de aceite so porque a
  /// internet caiu naquele instante.
  Future<void> acceptTerms({String versao = kTermsVersion}) async {
    final current = profile;
    if (current == null) return;

    if (AppConfig.hasApi) {
      try {
        await _client.request('POST', '/auth/accept-terms', body: {'version': versao});
      } catch (_) {
        // Segue aceitando localmente; o servidor pede de novo na proxima abertura.
      }
    }

    // Relendo o perfil: ele pode ter mudado enquanto o aviso ia ao servidor.
    profile = (profile ?? current).copyWith(termsAccepted: true, termosDesatualizados: false);
    await _persistProfile();
    notifyListeners();
  }

  /// Resultado do envio: [ResultadoCadastro.contaExistente] = a tela oferece
  /// usar a conta que ja existe (com o codigo).
  Future<ResultadoCadastro> completeOnboarding({
    required String nome,
    required String emailConta,
    String? telefone,
    required String cpf,
    required String cnhNumber,
    required String cnhCategory,
    required String cnhExpiresAt,
    String? birthDate,
    String? praca,
    List<String>? formasDePagamento,
  }) async {
    final current = profile;
    if (current == null) return ResultadoCadastro.erro;

    if (AppConfig.hasApi) {
      final problema = _validarCadastro(
        cpf: cpf,
        nascimento: birthDate ?? '',
        cnh: cnhNumber,
        validade: cnhExpiresAt,
      );
      if (problema != null) {
        _avisar(problema);
        return ResultadoCadastro.erro;
      }
    }

    if (AppConfig.hasApi) {
      _dadosDoCadastro = {
        if (emailConta.trim().isNotEmpty) 'email': emailConta.trim().toLowerCase(),
        'cpf': cpf.replaceAll(RegExp(r'\D'), ''),
        'cnhNumber': cnhNumber.replaceAll(RegExp(r'\D'), ''),
        if (telefone != null) 'phone': telefone,
      };
      try {
        await _client.request('POST', '/drivers/onboarding', body: {
          'name': nome,
          'email': emailConta.trim().toLowerCase(),
          if (telefone != null) 'phone': telefone,
          'cpf': cpf.replaceAll(RegExp(r'\D'), ''),
          'birthDate': _paraIso(birthDate ?? ''),
          'cnhNumber': cnhNumber.replaceAll(RegExp(r'\D'), ''),
          'cnhCategory': cnhCategory,
          'cnhExpiresAt': _paraIso(cnhExpiresAt),
          if (praca != null && praca.isNotEmpty) 'praca': praca,
          if (formasDePagamento != null && formasDePagamento.isNotEmpty) 'formasDePagamento': formasDePagamento,
        });
      } on ApiException catch (e) {
        // So "motorista ja cadastrado" (reinstalou o app) nao e erro. Antes
        // QUALQUER recusa 409 era tratada assim — "e-mail ja esta em outra
        // conta", "CPF ja esta em outra conta" — e o motivo sumia: a tela
        // mostrava "Cadastro de motorista nao encontrado" (Evandro, 08/10).
        if (e.code == 'CONTA_EXISTENTE') {
          // A mesma pessoa ja tem conta (ex.: de passageiro): a tela oferece
          // usar essa conta com o codigo. Nao e erro.
          error = e.message;
          notifyListeners();
          return ResultadoCadastro.contaExistente;
        }
        if (e.code != 'DRIVER_ALREADY_EXISTS') {
          _avisar(e.message);
          return ResultadoCadastro.erro;
        }
      }
      // O veiculo so pode ir DEPOIS que o motorista existe no servidor.
      // Antes ele ia na etapa 2 e voltava "cadastro nao encontrado".
      final v = vehicle;
      if (v != null) {
        try {
          await _client.request('POST', '/vehicles', body: {
            'plate': v.plate.toUpperCase().replaceAll(RegExp(r'[^A-Z0-9]'), ''),
            'brand': v.brand,
            'model': v.model,
            'year': v.year,
            'color': v.color,
            // Categoria pedida: vale depois que a Central aprovar.
            if (categoriaDoCadastro != null) 'categoria': categoriaDoCadastro,
          });
        } on ApiException catch (e) {
          // O servidor ja aceita de novo o mesmo carro do mesmo motorista;
          // qualquer recusa aqui e de verdade (ex.: placa de outro motorista).
          _avisar(e.message);
          return ResultadoCadastro.erro;
        }
      }
    }

    email = emailConta.trim().toLowerCase();
    profile = current.copyWith(
      name: nome,
      phone: telefone,
      cpf: cpf,
      cnhNumber: cnhNumber,
      cnhCategory: cnhCategory,
      cnhExpiresAt: cnhExpiresAt,
    );
    await _persistProfile();
    notifyListeners();
    if (AppConfig.hasApi) unawaited(sincronizarCadastro());
    return ResultadoCadastro.enviado;
  }

  Future<void> registerVehicle(VehicleInfo info, {String? categoria}) async {
    categoriaDoCadastro = categoria;
    // No primeiro cadastro o veiculo fica guardado e segue junto com os
    // dados do motorista; depois disso, trocas de veiculo vao na hora.
    if (AppConfig.hasApi && isOnboarded) {
      try {
        await _client.request('POST', '/vehicles', body: {
          'plate': info.plate.toUpperCase().replaceAll(RegExp(r'[^A-Z0-9]'), ''),
          'brand': info.brand,
          'model': info.model,
          'year': info.year,
          'color': info.color,
          if (categoria != null) 'categoria': categoria,
        });
      } on ApiException catch (e) {
        // O mesmo carro de novo o servidor aceita; recusa aqui e de verdade.
        _avisar(e.message);
        return;
      }
    }
    vehicle = info;
    await AppStorage.write(AppStorage.vehicle, jsonEncode({
      'brand': info.brand,
      'model': info.model,
      'year': info.year,
      'color': info.color,
      'plate': info.plate,
    }));
    notifyListeners();
  }

  /// Envia (simula) um documento. O backend real usaria URL pre-assinada.
  Future<void> uploadDocument(DocumentType type) async {
    final index = documents.indexWhere((d) => d.type == type);
    if (index < 0) return;

    documents[index] = documents[index].copyWith(status: DocumentStatus.pending);
    notifyListeners();

    await Future<void>.delayed(const Duration(milliseconds: 600));
    documents[index] = documents[index].copyWith(status: DocumentStatus.approved);
    notifyListeners();

    // Com todos os documentos aprovados, o cadastro entra em analise.
    if (documentsComplete && profile != null && profile!.approval == DriverApproval.rejected) {
      profile = profile!.copyWith(approval: DriverApproval.pending);
      await _persistProfile();
      notifyListeners();
    }
  }

  Future<void> loadVehicle() async {
    final raw = await AppStorage.read(AppStorage.vehicle);
    if (raw == null || raw.isEmpty) return;
    try {
      final json = jsonDecode(raw) as Map<String, dynamic>;
      vehicle = VehicleInfo(
        brand: json['brand'] as String? ?? '',
        model: json['model'] as String? ?? '',
        year: (json['year'] as num?)?.toInt() ?? DateTime.now().year,
        color: json['color'] as String? ?? '',
        plate: json['plate'] as String? ?? '',
        category: json['category'] as String? ?? 'CARRO',
      );
    } catch (_) {
      vehicle = null;
    }
    notifyListeners();
  }

  // ------------------------------------------------------------------
  // Online / Offline
  // ------------------------------------------------------------------
  Future<void> goOnline() async {
    final current = profile;
    if (current == null) return;

    await refreshFromServer();
    if ((profile ?? current).approval != DriverApproval.approved) {
      _avisar('Sua conta ainda não foi aprovada para ficar online.');
      return;
    }

    // Sem estas autorizacoes o alarme falha com o celular no bolso — e o
    // motorista perderia corrida achando que estava disponivel.
    await checarPermissoes();
    if (permissoesOk != true) {
      _avisar('Libere as autorizações do aplicativo antes de ficar disponível.');
      return;
    }

    // Documentos: a aprovacao e presencial, na Central. Quem decide se o
    // motorista pode rodar e o servidor (status APROVADO) — nao uma lista
    // de fotos guardada no aparelho, que some ao reinstalar.

    if (vehicle == null) await sincronizarCadastro();
    if (vehicle == null) {
      _avisar(avisoSemCarro);
      return;
    }

    error = null;
    if (AppConfig.hasApi) {
      try {
        await _client.request('PATCH', '/drivers/me/online', body: {'isOnline': true});
      } on ApiException catch (e) {
        // O servidor recusou (ex.: saldo insuficiente na carteira): fica
        // desconectado e mostra o motivo. Antes o erro era engolido e o
        // motorista achava que estava disponivel sem receber nada.
        if (!e.isNetworkError) {
          _avisar(e.message);
          unawaited(carregarCarteira());
          return;
        }
      } catch (_) {}
    }
    profile = current.copyWith(isOnline: true);
    await _persistProfile();
    notifyListeners();

    await _iniciarGps();
    _startHeartbeat();
    await _ligarServicoNativo();
  }

  Future<void> goOffline() async {
    final current = profile;
    if (current == null) return;

    profile = current.copyWith(isOnline: false);
    await CorridasNativo.parar();
    _stopHeartbeat();
    _pararGps();
    if (AppConfig.hasApi) {
      try {
        await _client.request('PATCH', '/drivers/me/online', body: {'isOnline': false});
      } catch (_) {}
    }
    await _persistProfile();
    notifyListeners();
  }

  /// Pede a permissao e comeca a ouvir o GPS de verdade.
  ///
  /// Diferente do passageiro (que fica parado esperando a MELHOR leitura),
  /// o motorista esta se movendo — por isso aqui aceita-se toda leitura
  /// razoavel (ate 60 m de erro) em vez de so a melhor de todas, senao a
  /// posicao no mapa ficaria presa no ponto onde ele ligou o aplicativo.
  Future<void> _iniciarGps() async {
    try {
      if (!await Geolocator.isLocationServiceEnabled()) {
        locationDenied = true;
        notifyListeners();
        return;
      }
      var permissao = await Geolocator.checkPermission();
      if (permissao == LocationPermission.denied) {
        permissao = await Geolocator.requestPermission();
      }
      if (permissao == LocationPermission.denied || permissao == LocationPermission.deniedForever) {
        locationDenied = true;
        notifyListeners();
        return;
      }
      locationDenied = false;

      _gps?.cancel();
      _gps = Geolocator.getPositionStream(locationSettings: _configuracaoDoGps()).listen((p) {
        gpsParou = false;
        posicaoLidaEm = DateTime.now();
        final bruto = Coords(p.latitude, p.longitude);
        final mudou = _filtroGps.adicionar(bruto,
            precisao: p.accuracy, rumoDoGps: p.heading, velocidade: p.speed, em: p.timestamp);
        final filtrada = _filtroGps.posicao;
        if (filtrada == null) return; // ainda nenhuma leitura boa
        final rumoNovo = _filtroGps.rumo;
        final girou = rumoNovo != null && rumoNovo != rumo;
        if (mudou || !posicaoReal) _usarLeituraDoGps(filtrada, _filtroGps.precisao ?? p.accuracy);
        if (girou) rumo = rumoNovo;
        // Taximetro: a leitura como o GPS mandou (ele tem o proprio filtro de
        // tremida e salto); a conferencia da rota usa a posicao filtrada.
        if (p.accuracy <= 60) _naCorrida(bruto, position, p.accuracy);
        if (mudou || girou) notifyListeners();
        _talvezMandarPosicao(p);
      }, onError: (_) {
        gpsParou = true;
        // Um erro isolado do stream nao para o motorista: o servico nativo
        // (CorridasService) segue mandando a posicao, inclusive a cada 45 s
        // com o motorista parado, e o app volta a escutar na proxima
        // abertura da tela online.
      });
    } catch (_) {
      locationDenied = true;
      notifyListeners();
    }
  }

  /// GPS do motorista: o mais preciso (navegacao), leitura a cada 1 s e a
  /// cada 5 m (antes 15 m: o carro andava aos pulos e cortava as esquinas).
  /// No Android, pelo FusedLocationProvider (GPS + Wi-Fi + antenas).
  static LocationSettings _configuracaoDoGps() {
    if (defaultTargetPlatform == TargetPlatform.android) {
      return AndroidSettings(
        accuracy: LocationAccuracy.bestForNavigation,
        distanceFilter: 5,
        intervalDuration: const Duration(seconds: 1),
        forceLocationManager: false,
      );
    }
    return const LocationSettings(accuracy: LocationAccuracy.bestForNavigation, distanceFilter: 5);
  }

  void _pararGps() {
    _gps?.cancel();
    _gps = null;
    _envioPendente?.cancel();
    _envioPendente = null;
    _posicaoPendente = null;
  }

  // Economia (auditoria de 23/10/2026): andando, o GPS da uma leitura a
  // cada 15 m (quase 1 por segundo) e cada uma virava um envio ao servidor.
  // O passageiro e a Central so atualizam a cada 4 s: agora vai no maximo
  // uma posicao a cada 4 s (a mais nova). O taximetro continua medindo cada
  // leitura aqui no celular — so o envio ficou mais espacado.
  DateTime? _posicaoEnviadaEm;
  Position? _posicaoPendente;
  Timer? _envioPendente;

  void _talvezMandarPosicao(Position p) {
    final agora = DateTime.now();
    final ultima = _posicaoEnviadaEm;
    if (ultima != null && agora.difference(ultima) < AppConfig.locationInterval) {
      _posicaoPendente = p;
      _envioPendente ??= Timer(AppConfig.locationInterval - agora.difference(ultima), () {
        _envioPendente = null;
        final pendente = _posicaoPendente;
        if (pendente != null) _talvezMandarPosicao(pendente);
      });
      return;
    }
    _posicaoPendente = null;
    _posicaoEnviadaEm = agora;
    unawaited(_mandarPosicao(p));
  }

  /// Avisa o servidor da posicao atual.
  ///
  /// So em modo API real, e nunca deixa uma falha de rede derrubar o
  /// motorista da tela — o ApiClient ja tenta de novo sozinho uma vez;
  /// se ainda assim falhar, so registra e segue, porque a proxima leitura
  /// do GPS chega em poucos segundos de qualquer jeito.
  Future<void> _mandarPosicao(Position p) async {
    if (!AppConfig.hasApi) return;
    try {
      // A posicao filtrada (sem tremida nem salto) e o rumo do carro; parado,
      // vai o ultimo rumo (o passageiro ve o carro no sentido da rua).
      final r = rumo;
      await _client.request('POST', '/drivers/me/location', body: {
        'latitude': posicaoReal ? position.latitude : p.latitude,
        'longitude': posicaoReal ? position.longitude : p.longitude,
        if (r != null) 'heading': r.clamp(0, 359.9),
        if (!p.speed.isNaN && p.speed >= 0) 'speed': p.speed,
        'accuracy': (_filtroGps.precisao ?? p.accuracy).clamp(0, 999),
      });
    } catch (_) {
      // Sem sorte desta vez; a proxima leitura do GPS tenta de novo.
    }
  }

  /// Heartbeat: envia a posicao a cada poucos segundos e, estando online e
  /// livre, sorteia uma nova oferta (simulando o push do backend).
  void _startHeartbeat() {
    _heartbeat?.cancel();
    _heartbeat = Timer.periodic(AppConfig.locationInterval, (_) {
      if (!isOnline) return;

      // A posicao agora vem do GPS de verdade (_iniciarGps); em modo
      // demonstracao (sem GPS disponivel ou sem API), mantem o pequeno
      // passeio aleatorio para o mapa nao ficar parado na tela.
      // So na demonstracao. Com o servidor ligado, inventar movimento com a
      // localizacao desligada mandava lugar falso no taximetro e no SOS.
      if (!AppConfig.hasApi) {
        position = Coords(
          position.latitude + (DateTime.now().millisecond % 7 - 3) * 0.00008,
          position.longitude + (DateTime.now().microsecond % 7 - 3) * 0.00008,
        );
        notifyListeners();
      }

      if (activeRide == null && offer == null) {
        if (AppConfig.hasApi) {
          unawaited(_buscarChamadosSePreciso());
        } else if (DateTime.now().second % 12 == 0) {
          receiveOffer();
        }
      }
    });
  }

  // Economia (auditoria de 23/10/2026): com o app aberto, ele perguntava
  // por chamados a cada 4 s mesmo com o vigia nativo ja esperando no
  // servidor (~900 perguntas por hora por motorista). Com o vigia vivo, o
  // chamado chega do mesmo jeito na hora (o vigia avisa o app); o app so
  // confere a cada 20 s, por seguranca. Sem o vigia, segue a cada 4 s.
  DateTime? _vigiaConferidoEm;
  bool _vigiaVivo = false;
  DateTime? _chamadosConferidosEm;

  Future<void> _buscarChamadosSePreciso() async {
    final agora = DateTime.now();
    final conferido = _vigiaConferidoEm;
    if (conferido == null || agora.difference(conferido) > const Duration(seconds: 20)) {
      _vigiaConferidoEm = agora;
      _vigiaVivo = await CorridasNativo.vigiaVivo();
    }
    final ultima = _chamadosConferidosEm;
    if (_vigiaVivo && ultima != null && agora.difference(ultima) < const Duration(seconds: 20)) return;
    _chamadosConferidosEm = agora;
    await _buscarChamados();
  }

  void _stopHeartbeat() {
    _heartbeat?.cancel();
    _heartbeat = null;
    _clearOffer();
  }

  void setPosition(Coords coords) {
    position = coords;
    notifyListeners();
  }

  // ------------------------------------------------------------------
  // Ofertas
  // ------------------------------------------------------------------
  /// Recebe uma oferta com contador de expiracao (15s por padrao).
  void receiveOffer() {
    if (activeRide != null || offer != null) return;

    offer = DriverDemo.offer(position);
    offerSecondsLeft = offer!.expiresInSeconds;
    notifyListeners();

    _offerTimer?.cancel();
    _offerTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (offer == null) return;

      offerSecondsLeft -= 1;
      if (offerSecondsLeft <= 0) {
        declineOffer();
      } else {
        notifyListeners();
      }
    });
  }

  /// Busca os chamados abertos para este motorista no servidor.
  Future<void> _buscarChamados() async {
    try {
      final lista = await _client.request('GET', '/driver/rides/offers') as List<dynamic>;
      if (lista.isEmpty || offer != null || activeRide != null) return;
      final o = lista.first as Map<String, dynamic>;
      final expira = DateTime.tryParse(o['expiresAt'] as String? ?? '');
      final restam = expira == null ? 20 : expira.difference(DateTime.now()).inSeconds;
      if (restam <= 1) return;

      final tarifa = (o['estimatedFareCents'] as num?)?.toInt() ?? 0;
      final comissao = (o['commissionPercent'] as num?)?.toDouble() ?? 8;
      final liquido = (o['driverNetCents'] as num?)?.toInt();
      offer = RideOffer(
        id: o['rideId'] as String,
        code: o['code'] as String? ?? '',
        passengerName: o['passengerName'] as String? ?? 'Passageiro',
        passengerRating: (o['passengerRating'] as num?)?.toDouble() ?? 5,
        pickupAddress: o['pickupAddress'] as String? ?? '',
        pickupCoords: Coords((o['pickupLat'] as num).toDouble(), (o['pickupLng'] as num).toDouble()),
        dropoffAddress: o['dropoffAddress'] as String? ?? '',
        dropoffCoords: Coords((o['dropoffLat'] as num).toDouble(), (o['dropoffLng'] as num).toDouble()),
        distanceToPickupMeters: (((o['distanceKm'] as num?)?.toDouble() ?? 0) * 1000).round(),
        tripDistanceMeters: (o['tripDistanceMeters'] as num?)?.toInt() ?? 0,
        durationSeconds: (o['tripDurationSeconds'] as num?)?.toInt() ?? 0,
        fareCents: tarifa,
        earningCents: liquido ?? (tarifa * (100 - comissao) / 100).round(),
        paymentMethod: switch (o['paymentMethodType'] as String?) {
          'PIX' => 'Pix',
          'CREDIT_CARD' || 'DEBIT_CARD' => 'Cartão (maquininha)',
          _ => 'Dinheiro',
        },
        expiresInSeconds: restam,
        entrega: EntregaDoChamado.ler(o['entrega']),
        paradas: ParadaDaCorrida.lista(o['paradas']),
        semDestino: o['semDestino'] == true,
      );
      offerSecondsLeft = restam;
      notifyListeners();
      // Chamado com o app aberto: toca o alarme aqui tambem (o vigia nativo
      // nao repete o mesmo chamado).
      unawaited(CorridasNativo.tocarChamado(offer!.id, o['expiresAt'] as String? ?? '', offer!.pickupAddress, offer!.dropoffAddress));
      unawaited(_rotasDaOferta(offer!));

      _offerTimer?.cancel();
      _offerTimer = Timer.periodic(const Duration(seconds: 1), (_) {
        if (offer == null) return;
        offerSecondsLeft -= 1;
        if (offerSecondsLeft <= 0) {
          _clearOffer();
        }
        notifyListeners();
      });
    } catch (_) {
      // Rede instavel: a proxima volta do relogio tenta de novo.
    }
  }

  void _clearOffer() {
    CorridasNativo.pararAlarme();
    _offerTimer?.cancel();
    _offerTimer = null;
    offer = null;
    offerSecondsLeft = 0;
  }

  // ------------------------------------------------------------------
  // Rota pelas ruas (Evandro, 08/10/2026: "tem que mostrar a rota pela
  // estrada certa, nao aquele risco verde que parece rota de aviao")
  // ------------------------------------------------------------------

  /// Caminho pelas ruas entre dois pontos (servidor -> TomTom).
  /// null = sem rota agora (sem rede ou o servico de rotas nao respondeu).
  Future<List<Coords>?> _rotaPelaRua(Coords de, Coords para) async => (await _rotaComMedida(de, para))?.$1;

  /// Caminho pelas ruas e a distancia dele em metros (quando o servidor manda).
  Future<(List<Coords>, int?)?> _rotaComMedida(Coords de, Coords para) async {
    if (!AppConfig.hasApi) return (buildRoute(de, para, steps: 30), null);
    UsoLocal.contar('rotas');
    try {
      final r = await _client.request('GET', '/geo/rota', query: {
        'deLat': de.latitude.toStringAsFixed(6),
        'deLng': de.longitude.toStringAsFixed(6),
        'paraLat': para.latitude.toStringAsFixed(6),
        'paraLng': para.longitude.toStringAsFixed(6),
      });
      if (r is Map && r['porRua'] != true) return null;
      final pontos = pontosDaRota(r);
      final metros = r is Map ? (r['distanceMeters'] as num?)?.round() : null;
      return pontos.length >= 2 ? (pontos, metros) : null;
    } catch (_) {
      return null;
    }
  }

  /// O carro esta em cima da linha (a menos de 80 m): a rota que ja temos
  /// serve, sem pedir outra a TomTom (Etapa 4, 30/10/2026).
  static bool _naLinha(Coords p, List<Coords> rota) => rota.length > 2 && trechoMaisPerto(p, rota).$2 <= 80;

  /// Caminho da viagem: [de] -> paradas -> destino (sem destino: so ate a
  /// ultima parada). Cada trecho vem do guardado do servidor.
  Future<List<Coords>> _rotaDaViagem(RideOffer o, Coords de) async {
    final pontos = [de, for (final p in o.paradas) p.coords, if (!o.semDestino) o.dropoffCoords];
    if (pontos.length < 2) return const [];
    final caminho = <Coords>[];
    for (var i = 1; i < pontos.length; i++) {
      final r = await _rotaPelaRua(pontos[i - 1], pontos[i]);
      caminho.addAll(r ?? [pontos[i - 1], pontos[i]]);
    }
    return caminho;
  }

  Future<void> _rotasDaOferta(RideOffer o) async {
    rotaOfertaAteEmbarque = const [];
    rotaOfertaViagem = const [];
    // A rota embarque -> destino ja foi calculada no orcamento e vem do
    // guardado do servidor. No modo economia, ate o embarque fica a linha reta.
    final resultados = await Future.wait<Object?>([
      MapaConfig.economia ? Future<(List<Coords>, int?)?>.value(null) : _rotaComMedida(position, o.pickupCoords),
      _rotaDaViagem(o, o.pickupCoords),
    ]);
    if (offer?.id != o.id) return;
    final ate = resultados[0] as (List<Coords>, int?)?;
    rotaOfertaAteEmbarque = ate?.$1 ?? const [];
    rotaOfertaViagem = resultados[1] as List<Coords>? ?? const [];
    // Distancia ate o embarque pelas ruas, da rota que o app acabou de pedir
    // (o servidor nao pede mais a mesma rota para o chamado).
    final metros = ate?.$2;
    if (metros != null && metros > 0) offer = offer!.comAteEmbarque(metros);
    notifyListeners();
  }

  /// Quantas vezes a rota desta etapa ja foi refeita (zera em cada etapa).
  int _rotasRefeitas = 0;
  static const int _maximoDeRotasRefeitas = 4;

  /// Busca (ou refaz) as rotas da corrida em andamento.
  ///
  /// Economia da cota de rotas (29/10/2026: "rota pedida uma vez por
  /// corrida, nao a cada atualizacao do GPS"): cada etapa (ate o embarque, a
  /// viagem) pede a rota UMA vez ([forcar]); se o motorista sair do caminho,
  /// refaz no maximo 4 vezes por etapa, com [intervalo] segundos entre uma e
  /// outra, e nunca no modo economia.
  Future<void> _buscarRotas({bool forcar = false, int intervalo = 60}) async {
    final ride = activeRide;
    if (ride == null || _buscandoRota) return;
    final agora = DateTime.now();
    if (forcar) {
      _rotasRefeitas = 0;
    } else {
      if (agora.difference(_rotaPedidaEm).inSeconds < intervalo) return;
      if (MapaConfig.economia || _rotasRefeitas >= _maximoDeRotasRefeitas) return;
      _rotasRefeitas++;
    }
    _buscandoRota = true;
    _rotaPedidaEm = agora;
    try {
      final o = ride.offer;
      switch (ride.phase) {
        case RidePhase.toPickup:
          // Aceitou: a rota ate o embarque veio com o chamado, segundos
          // antes. Com o carro em cima dela, nao pede de novo.
          if (!(forcar && _naLinha(position, routeToPickup))) {
            routeToPickup = await _rotaPelaRua(position, o.pickupCoords) ?? (routeToPickup.length > 2 ? routeToPickup : [position, o.pickupCoords]);
          }
          if (tripRoute.length <= 2) tripRoute = await _rotaDaViagem(o, o.pickupCoords);
        case RidePhase.waitingPassenger:
          if (tripRoute.length <= 2) tripRoute = await _rotaDaViagem(o, o.pickupCoords);
        case RidePhase.inProgress:
          // Iniciou a viagem no embarque: a rota embarque -> destino ja veio
          // com o chamado. Com o carro em cima dela, nao pede de novo
          // (Etapa 4, 30/10/2026). Fora dela (comecou longe), pede como antes.
          if (forcar && !o.semDestino && _naLinha(position, tripRoute)) break;
          // Com paradas, o caminho e sempre embarque -> paradas -> destino;
          // sem paradas, de onde o carro esta.
          final r = o.paradas.isEmpty && !o.semDestino
              ? await _rotaPelaRua(position, o.dropoffCoords)
              : await _rotaDaViagem(o, o.pickupCoords);
          tripRoute = (r != null && r.length >= 2) ? r : (tripRoute.length > 2 ? tripRoute : (o.semDestino ? const [] : [position, o.dropoffCoords]));
        case RidePhase.completed:
          break;
      }
      notifyListeners();
    } finally {
      _buscandoRota = false;
    }
  }

  /// Nova posicao do GPS com corrida aberta: soma no taximetro e confere se
  /// o carro saiu da rota desenhada.
  void _naCorrida(Coords bruto, Coords p, double precisao) {
    final ride = activeRide;
    if (ride == null) return;
    if (ride.phase == RidePhase.inProgress) {
      if (taximetro.adicionar(bruto, precisao: precisao)) {
        final agora = DateTime.now();
        if (agora.difference(_taximetroGuardadoEm).inSeconds >= 10) {
          _taximetroGuardadoEm = agora;
          unawaited(_guardarTaximetro());
        }
      }
    }
    final rota = switch (ride.phase) {
      RidePhase.toPickup => routeToPickup,
      RidePhase.inProgress => tripRoute,
      _ => const <Coords>[],
    };
    if (ride.phase != RidePhase.toPickup && ride.phase != RidePhase.inProgress) return;
    if (rota.length <= 2) {
      unawaited(_buscarRotas());
      return;
    }
    // Evandro (10/10/2026): o motorista foi por outra rua (conhece um caminho
    // melhor) e a rota continuava presa no caminho antigo. Antes so refazia
    // a mais de 120 m da linha; em cidade pequena a rua do lado fica a ~100 m.
    // Agora: fora da linha por mais de 40 m (+ a margem do GPS), em duas
    // leituras seguidas, refaz a rota a partir de onde o carro esta.
    final limite = 40 + precisao.clamp(0, 40).toDouble();
    if (trechoMaisPerto(p, rota).$2 > limite) {
      _leiturasForaDaRota++;
      if (_leiturasForaDaRota >= 2) unawaited(_buscarRotas());
    } else {
      _leiturasForaDaRota = 0;
    }
  }

  /// Leituras seguidas do GPS longe da rota desenhada (uma so pode ser o
  /// GPS pulando).
  int _leiturasForaDaRota = 0;

  // ------------------------------------------------------------------
  // Taximetro
  // ------------------------------------------------------------------

  void _comecarTaximetro() {
    viagemIniciouEm ??= DateTime.now();
    taximetro = Taximetro(ultimo: posicaoReal ? position : null, ultimoEm: DateTime.now());
    unawaited(_guardarTaximetro());
  }

  void _zerarTaximetro() {
    taximetro = Taximetro();
    viagemIniciouEm = null;
    tarifa = null;
    chegouEm = null;
    rotaOfertaAteEmbarque = const [];
    rotaOfertaViagem = const [];
    unawaited(AppStorage.remove(AppStorage.taximetro));
  }

  Future<void> _guardarTaximetro() async {
    final ride = activeRide;
    if (ride == null) return;
    await AppStorage.write(
      AppStorage.taximetro,
      jsonEncode({
        'rideId': ride.offer.id,
        'medida': taximetro.toJson(),
        if (viagemIniciouEm != null) 'iniciou': viagemIniciouEm!.toIso8601String(),
        if (chegouEm != null) 'chegou': chegouEm!.toIso8601String(),
        if (tarifa != null) 'tarifa': tarifa!.toJson(),
        'cobranca': cobranca,
      }),
    );
  }

  Future<void> _lerTaximetro() async {
    final raw = await AppStorage.read(AppStorage.taximetro);
    if (raw == null || raw.isEmpty) return;
    try {
      final j = jsonDecode(raw) as Map<String, dynamic>;
      if (j['rideId'] != activeRide?.offer.id) return;
      taximetro = Taximetro.deJson((j['medida'] as Map?)?.cast<String, dynamic>() ?? const {});
      viagemIniciouEm = DateTime.tryParse(j['iniciou'] as String? ?? '');
      chegouEm = DateTime.tryParse(j['chegou'] as String? ?? '');
      tarifa = TarifaDaCorrida.doServidor(j['tarifa']);
      cobranca = j['cobranca'] == 'FECHADO' ? 'FECHADO' : 'TAXIMETRO';
    } catch (_) {
      // Guardado com defeito: comeca do zero.
    }
  }

  /// O passageiro acompanha o valor: manda a medicao a cada 15 s.
  Future<void> _enviarTaximetro() async {
    final ride = activeRide;
    if (ride == null || ride.phase != RidePhase.inProgress || precoFechado || !AppConfig.hasApi) return;
    final agora = DateTime.now();
    if (agora.difference(_taximetroEnviadoEm).inSeconds < 15) return;
    _taximetroEnviadoEm = agora;
    try {
      await _client.request('POST', '/driver/rides/${ride.offer.id}/taximetro',
          body: {'distanceMeters': taximetro.metros.round(), 'stoppedSeconds': taximetro.paradasAte()});
    } catch (_) {
      // Sem rede agora: manda na proxima volta.
    }
  }

  Future<void> acceptOffer() async {
    final current = offer;
    if (current == null) return;
    // Cala o alarme no toque, antes mesmo da resposta do servidor.
    CorridasNativo.pararAlarme();

    if (AppConfig.hasApi) {
      try {
        await _client.request('POST', '/driver/rides/${current.id}/accept');
        // O servidor so aceita "cheguei" depois de "a caminho". Como o app
        // nao tem um botao separado para isso, o aceite ja emenda os dois.
        await _client.request('POST', '/driver/rides/${current.id}/arriving',
            body: {'latitude': position.latitude, 'longitude': position.longitude});
      } on ApiException catch (e) {
        // Outro motorista levou, ou o prazo acabou.
        error = e.message;
        _clearOffer();
        notifyListeners();
        return;
      }
    }

    activeRide = DriverRide(
      offer: current,
      phase: RidePhase.toPickup,
      startedAt: DateTime.now().toIso8601String(),
    );

    // Rotas pelas ruas que ja vieram com a oferta; sem elas, busca agora.
    routeToPickup = rotaOfertaAteEmbarque.length > 2 ? rotaOfertaAteEmbarque : [position, current.pickupCoords];
    tripRoute = rotaOfertaViagem.length > 2 ? rotaOfertaViagem : [current.pickupCoords, current.dropoffCoords];
    if (!AppConfig.hasApi) {
      routeToPickup = buildRoute(position, current.pickupCoords, steps: 30);
      tripRoute = buildRoute(current.pickupCoords, current.dropoffCoords, steps: 40);
    }
    taximetro = Taximetro();
    viagemIniciouEm = null;
    chegouEm = null;

    _clearOffer();
    await _persistRide();
    notifyListeners();
    _vigiarCorrida();
    if (AppConfig.hasApi) unawaited(_buscarRotas(forcar: true));
  }

  void declineOffer() {
    final atual = offer;
    if (AppConfig.hasApi && atual != null) {
      _client.request('POST', '/driver/rides/${atual.id}/decline').catchError((_) => null);
    }
    _clearOffer();
    notifyListeners();
  }

  // ------------------------------------------------------------------
  // Corrida
  // ------------------------------------------------------------------
  /// Antes o aplicativo mudava de fase mesmo quando o servidor recusava
  /// (passageiro tinha cancelado, sem rede...) e as duas pontas ficavam
  /// em situacoes diferentes. Agora so muda se o servidor confirmar.
  Future<void> markArrived() async {
    final ride = activeRide;
    if (ride == null) return;
    if (AppConfig.hasApi && !await _avisarServidor(ride, 'arrived')) return;
    chegouEm = DateTime.now();
    activeRide = ride.copyWith(phase: RidePhase.waitingPassenger);
    await _persistRide();
    unawaited(_guardarTaximetro());
    notifyListeners();
    unawaited(_buscarRotas(forcar: true));
  }

  /// Motivo da recusa do codigo de embarque (aparece na janela do codigo).
  String? erroDoEmbarque;

  /// Inicia a viagem. Se a cidade pede o codigo, volta [InicioDaViagem.pedeCodigo]
  /// e a tela chama de novo com o que o passageiro disse.
  Future<InicioDaViagem> startRide({String? codigo}) async {
    final ride = activeRide;
    if (ride == null || ride.phase != RidePhase.waitingPassenger) return InicioDaViagem.falhou;
    erroDoEmbarque = null;
    if (AppConfig.hasApi) {
      var recusa = InicioDaViagem.falhou;
      final aceitou = await _avisarServidor(
        ride,
        'start',
        extras: {if (codigo != null) 'codigoEmbarque': codigo},
        semRede: () => erroDoEmbarque = 'Sem conexão com o servidor. Tente de novo.',
        tratar: (e) {
          if (!e.code.startsWith('BOARDING_CODE_')) return false;
          if (e.code == 'BOARDING_CODE_REQUIRED' && codigo == null) {
            recusa = InicioDaViagem.pedeCodigo;
          } else {
            recusa = InicioDaViagem.codigoRecusado;
            erroDoEmbarque = e.message;
          }
          return true;
        },
      );
      if (!aceitou) return recusa;
    }
    activeRide = ride.copyWith(phase: RidePhase.inProgress);
    viagemIniciouEm = DateTime.now();
    _comecarTaximetro();
    await _persistRide();
    notifyListeners();
    unawaited(_buscarRotas(forcar: true));
    return InicioDaViagem.iniciou;
  }

  /// Esperando o servidor confirmar uma etapa (evita toque duplo).
  bool enviandoEtapa = false;

  /// Hora em que chegou ao embarque (cronometro de espera).
  DateTime? chegouEm;

  /// Resumo do fim da corrida que o servidor calculou: valor total, desconto
  /// de cupom, quanto cobrar do passageiro, taxa da Central e liquido.
  Map<String, dynamic>? resumoFinal;

  /// Nota que o motorista deu ao passageiro nesta corrida.
  int? notaPassageiro;

  Future<bool> avaliarPassageiro(int nota) async {
    final ride = activeRide;
    if (ride == null) return false;
    if (!AppConfig.hasApi) {
      notaPassageiro = nota;
      notifyListeners();
      return true;
    }
    try {
      await _client.request('POST', '/driver/rides/${ride.offer.id}/rate', body: {'score': nota});
      notaPassageiro = nota;
      notifyListeners();
      return true;
    } on ApiException catch (e) {
      _avisar(e.message);
      return false;
    } catch (_) {
      _avisar('Sem conexão com o servidor. Tente de novo.');
      return false;
    }
  }

  // ---------------- SOS ----------------

  /// Alerta de SOS aberto (id no servidor) e o relogio que manda a posicao.
  String? sosId;
  Timer? _sosTimer;

  bool _lendoParaSos = false;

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

  /// Sem posicao de agora: tenta ler, sem segurar o alerta.
  Future<void> _lerParaSos() async {
    if (_lendoParaSos || posicaoSos?.antiga == false) return;
    _lendoParaSos = true;
    try {
      final p = await Geolocator.getCurrentPosition().timeout(const Duration(seconds: 15));
      locationDenied = false;
      _usarLeituraDoGps(Coords(p.latitude, p.longitude), p.accuracy);
      notifyListeners();
    } catch (_) {
      // Sem sinal: a proxima remessa tenta de novo.
    } finally {
      _lendoParaSos = false;
    }
  }

  /// Envia o SOS (com a posicao, se houver) e a cada 10 s manda a posicao de
  /// agora e pergunta se a Central ja encerrou o alerta.
  Future<bool> acionarSos() async {
    if (!AppConfig.hasApi) return false;
    await conferirGps();
    final p = posicaoSos;
    unawaited(_lerParaSos());
    try {
      final r = await _client.request('POST', '/safety/sos', body: {
        if (p != null) ...{
          'latitude': p.coords.latitude,
          'longitude': p.coords.longitude,
          if (p.antiga) 'posicaoAntiga': true,
        },
        if (activeRide != null) 'rideId': activeRide!.offer.id,
      }) as Map<String, dynamic>;
      sosId = r['id'] as String?;
      _sosTimer?.cancel();
      _sosTimer = Timer.periodic(const Duration(seconds: 10), (_) => _remessaSos());
      notifyListeners();
      return sosId != null;
    } on ApiException catch (e) {
      _avisar('${e.isNetworkError ? 'Sem conexão.' : e.message} O SOS não foi enviado: ligue 190.');
      return false;
    } catch (_) {
      _avisar('Sem conexão. O SOS não foi enviado: ligue 190.');
      return false;
    }
  }

  Future<void> _remessaSos() async {
    final id = sosId;
    if (id == null) return;
    unawaited(_lerParaSos());
    final p = posicaoSos;
    try {
      // So a posicao de agora muda o mapa da Central. Sem ela, o pedido
      // vazio serve para saber se o alerta ja foi encerrado.
      final r = await _client.request('POST', '/safety/sos/$id/location', body: {
        if (p != null && !p.antiga) ...{'latitude': p.coords.latitude, 'longitude': p.coords.longitude},
      }) as Map<String, dynamic>;
      if (r['resolved'] == true) {
        pararSos();
        avisar('A Central encerrou o alerta de SOS.');
      }
    } catch (_) {
      // Sem rede agora: manda na proxima volta.
    }
  }

  void pararSos() {
    _sosTimer?.cancel();
    _sosTimer = null;
    sosId = null;
    notifyListeners();
  }

  /// [tratar] devolve true quando a recusa ja foi tratada por quem chamou
  /// (ex.: falta o codigo de embarque).
  Future<bool> _avisarServidor(
    DriverRide ride,
    String passo, {
    Map<String, dynamic> extras = const {},
    bool Function(ApiException)? tratar,
    VoidCallback? semRede,
  }) async {
    if (enviandoEtapa) return false;
    enviandoEtapa = true;
    notifyListeners();
    try {
      await _client.request('POST', '/driver/rides/${ride.offer.id}/$passo',
          body: {'latitude': position.latitude, 'longitude': position.longitude, ...extras});
      return true;
    } on ApiException catch (e) {
      if (tratar?.call(e) ?? false) return false;
      if (e.isNetworkError) semRede?.call();
      _avisar(e.message);
      await conferirCorrida();
      return false;
    } catch (_) {
      semRede?.call();
      _avisar('Sem conexão com o servidor. Tente de novo.');
      return false;
    } finally {
      enviandoEtapa = false;
      notifyListeners();
    }
  }

  /// Motivo da recusa do codigo da entrega (aparece na janela do codigo).
  String? erroDaEntrega;

  /// Varias entregas: confirma a entrega da parada [sequencia] com o codigo que quem recebeu disse.
  /// Errado: false com o motivo em [erroDaEntrega]. Certo: a parada fica marcada como entregue.
  Future<bool> entregarParada(int sequencia, String codigo) async {
    final ride = activeRide;
    if (ride == null) return false;
    erroDaEntrega = null;
    if (AppConfig.hasApi) {
      try {
        await _client.request('POST', '/driver/rides/${ride.offer.id}/paradas/$sequencia/entregar', body: {'codigoEntrega': codigo});
      } on ApiException catch (e) {
        erroDaEntrega = e.message;
        notifyListeners();
        return false;
      }
    }
    final atual = activeRide;
    if (atual == null) return true;
    final novas = [for (final p in atual.offer.paradas) p.sequencia == sequencia ? p.comoEntregue() : p];
    activeRide = atual.copyWith(offer: atual.offer.comParadas(novas));
    await _persistRide();
    notifyListeners();
    return true;
  }

  /// Encerra a corrida. Entrega (Etapa 5): manda o codigo de 4 numeros que
  /// quem recebe disse; codigo errado volta false com o motivo em
  /// [erroDaEntrega]. true = encerrada.
  Future<bool> finishRide({String? codigoEntrega}) async {
    final ride = activeRide;
    if (ride == null) return false;
    erroDaEntrega = null;

    if (AppConfig.hasApi) {
      try {
        // Taximetro: o servidor confere a distancia medida (e o ponto onde
        // terminou) e conta o tempo e a espera pelo relogio dele.
        final r = await _client.request('POST', '/driver/rides/${ride.offer.id}/finish', body: {
          if (ride.phase == RidePhase.inProgress && viagemIniciouEm != null) 'distanceMeters': taximetro.metros.round(),
          if (ride.phase == RidePhase.inProgress && viagemIniciouEm != null) 'stoppedSeconds': taximetro.paradasAte(),
          if (posicaoReal) 'latitude': position.latitude,
          if (posicaoReal) 'longitude': position.longitude,
          if (codigoEntrega != null) 'codigoEntrega': codigoEntrega,
        });
        if (r is Map<String, dynamic>) {
          valorFinalCents = (r['finalFareCents'] as num?)?.toInt();
          resumoFinal = r;
        }
        // A taxa da Central acabou de sair da carteira: busca o saldo novo.
        unawaited(carregarCarteira());
      } on ApiException catch (e) {
        if (ride.offer.entrega != null) {
          erroDaEntrega = e.message;
          notifyListeners();
        } else {
          _avisar(e.message);
        }
        return false;
      }
    }
    _pararVigia();
    activeRide = ride.copyWith(
      phase: RidePhase.completed,
      finishedAt: DateTime.now().toIso8601String(),
    );
    await _persistRide();
    notifyListeners();
    return true;
  }

  /// Confirma o recebimento e libera o motorista para a proxima oferta.
  Future<void> closeRide() async {
    final ride = activeRide;
    if (ride == null) return;


    _pararVigia();
    telefonePassageiro = null;
    activeRide = null;
    valorFinalCents = null;
    resumoFinal = null;
    notaPassageiro = null;
    chegouEm = null;
    routeToPickup = [];
    tripRoute = [];
    _zerarTaximetro();
    await AppStorage.remove(AppStorage.activeRide);
    notifyListeners();
    // Ganho do dia e comissao descontada: busca do servidor, que e quem
    // fez a conta de verdade.
    unawaited(atualizarPainel());
  }

  // ------------------------------------------------------------------
  // Painel: atividades, carteira, historico, cadastro
  // ------------------------------------------------------------------

  /// Hoje + carteira + cadastro. Chamado ao abrir, ao voltar para a tela
  /// inicial e depois de cada corrida.
  Future<void> atualizarPainel() async {
    if (!AppConfig.hasApi || profile == null) return;
    await Future.wait([
      carregarHoje(),
      carregarCarteira(),
      sincronizarCadastro(),
      conferirNaoLidas(),
    ]);
  }

  Future<ActivitySummary?> carregarAtividade(String periodo, int deslocamento) async {
    if (!AppConfig.hasApi) return null;
    try {
      final r = await _client.request('GET', '/driver/activity', query: {
        'period': periodo,
        'offset': '$deslocamento',
      }) as Map<String, dynamic>;
      final resumo = ActivitySummary.fromJson(r);
      if (periodo == 'day' && deslocamento == 0) {
        hoje = resumo;
        notifyListeners();
      }
      return resumo;
    } catch (_) {
      return null;
    }
  }

  Future<void> carregarHoje() async {
    await carregarAtividade('day', 0);
  }

  // ===================== Sino (notificacoes) =====================
  // Evandro, 30/10/2026: ao abrir a lista marca como lidas e o ponto some;
  // as nao lidas sao contadas pelo servidor, para o ponto nao voltar sozinho.

  /// Nao lidas, contadas pelo servidor (ponto vermelho do sino).
  int naoLidas = 0;

  /// Lista do sino (null = ainda nao carregou).
  List<Notificacao>? notificacoes;
  bool falhouNotificacoes = false;
  int _voltasDoSino = 0;

  int _numero(Object? r) => r is Map ? ((r['naoLidas'] as num?)?.toInt() ?? 0) : 0;

  Future<void> conferirNaoLidas() async {
    if (!AppConfig.hasApi || profile == null) return;
    try {
      final n = _numero(await _client.request('GET', '/notificacoes/nao-lidas'));
      if (n != naoLidas) {
        naoLidas = n;
        notifyListeners();
      }
    } catch (_) {
      // Sem rede (ou servidor antigo): fica como estava.
    }
  }

  Future<void> carregarNotificacoes() async {
    if (!AppConfig.hasApi) return;
    try {
      final r = await _client.request('GET', '/notificacoes') as Map<String, dynamic>;
      notificacoes = [
        for (final n in (r['itens'] as List<dynamic>? ?? const [])) Notificacao.fromJson(n as Map<String, dynamic>),
      ];
      naoLidas = _numero(r);
      falhouNotificacoes = false;
    } catch (_) {
      falhouNotificacoes = true;
    }
    notifyListeners();
  }

  /// Marca todas como lidas (o ponto some na hora; o servidor confirma).
  Future<void> marcarNotificacoesLidas() async {
    naoLidas = 0;
    notificacoes = notificacoes?.map((n) => n.comoLida()).toList();
    notifyListeners();
    if (!AppConfig.hasApi) return;
    try {
      naoLidas = _numero(await _client.request('POST', '/notificacoes/lidas', body: const {}));
      notifyListeners();
    } catch (_) {
      // Sem rede: na proxima abertura marca de novo.
    }
  }

  /// Apaga no servidor (so da conta deste motorista). Falhou: traz a lista de volta.
  Future<bool> apagarNotificacoes(List<String> ids) async {
    if (ids.isEmpty) return true;
    notificacoes = notificacoes?.where((n) => !ids.contains(n.id)).toList();
    notifyListeners();
    if (!AppConfig.hasApi) return true;
    try {
      naoLidas = _numero(await _client.request('POST', '/notificacoes/apagar', body: {'ids': ids}));
      notifyListeners();
      return true;
    } catch (_) {
      await carregarNotificacoes();
      avisar('Não foi possível apagar agora. Tente de novo.');
      return false;
    }
  }

  // ============ Aviso "Saldo se esgotando" (pode fechar) ============
  // Fechado (X), so volta se o saldo piorar (de "se esgotando" para "sem
  // saldo") ou depois de 24 horas.

  /// Relogio do aviso (o teste troca para "passar" um dia).
  DateTime Function() relogio = DateTime.now;
  DateTime? _avisoSaldoFechadoEm;
  int _avisoSaldoFechadoNivel = 0;

  /// 0 tranquilo, 1 se esgotando, 2 sem saldo.
  int get _nivelDoSaldo {
    final c = carteira;
    if (c == null) return 0;
    return c.isInsufficient ? 2 : (c.isLow ? 1 : 0);
  }

  /// Saldo baixo agora (icone pequeno durante a corrida).
  bool get saldoEmAlerta => _nivelDoSaldo > 0;

  /// A faixa de aviso aparece na tela inicial?
  bool get mostrarAvisoSaldo {
    final nivel = _nivelDoSaldo;
    if (nivel == 0) return false;
    final em = _avisoSaldoFechadoEm;
    if (em == null) return true;
    if (nivel > _avisoSaldoFechadoNivel) return true;
    return relogio().difference(em) >= const Duration(hours: 24);
  }

  Future<void> fecharAvisoSaldo() async {
    _avisoSaldoFechadoEm = relogio();
    _avisoSaldoFechadoNivel = _nivelDoSaldo;
    notifyListeners();
    await AppStorage.write(
      AppStorage.avisoSaldoFechado,
      jsonEncode({'em': _avisoSaldoFechadoEm!.toIso8601String(), 'nivel': _avisoSaldoFechadoNivel}),
    );
  }

  Future<void> _lerAvisoSaldoFechado() async {
    try {
      final raw = await AppStorage.read(AppStorage.avisoSaldoFechado);
      if (raw == null || raw.isEmpty) return;
      final j = jsonDecode(raw) as Map<String, dynamic>;
      _avisoSaldoFechadoEm = DateTime.tryParse(j['em'] as String? ?? '');
      _avisoSaldoFechadoNivel = (j['nivel'] as num?)?.toInt() ?? 0;
    } catch (_) {
      _avisoSaldoFechadoEm = null;
    }
  }

  Future<void> _esquecerAvisoSaldoFechado() async {
    _avisoSaldoFechadoEm = null;
    _avisoSaldoFechadoNivel = 0;
    await AppStorage.remove(AppStorage.avisoSaldoFechado);
  }

  Future<void> carregarCarteira() async {
    if (!AppConfig.hasApi) return;
    try {
      final r = await _client.request('GET', '/driver/wallet') as Map<String, dynamic>;
      carteira = WalletInfo.fromJson(r);
      // Recarregou (saldo ok): a proxima queda mostra o aviso de novo.
      if (_nivelDoSaldo == 0 && _avisoSaldoFechadoEm != null) await _esquecerAvisoSaldoFechado();
      notifyListeners();
    } catch (_) {
      // Sem rede: fica o ultimo valor conhecido.
    }
  }

  /// Corridas do motorista, da mais nova para a mais antiga.
  Future<List<RideHistoryItem>?> carregarHistorico({int pagina = 1}) async {
    if (!AppConfig.hasApi) return const [];
    try {
      final r = await _client.request('GET', '/driver/rides/history', query: {
        'page': '$pagina',
        'pageSize': '30',
      }) as Map<String, dynamic>;
      return [
        for (final c in (r['items'] as List<dynamic>? ?? const []))
          RideHistoryItem.fromJson(c as Map<String, dynamic>),
      ];
    } catch (_) {
      return null;
    }
  }

  /// Traz do servidor o cadastro e o veiculo. Sem isto, quem reinstalava o
  /// aplicativo ficava sem veiculo no aparelho e nao conseguia se conectar.
  /// Troca a foto de perfil (Evandro, 09/10/2026). A primeira foto ja
  /// aparece; quem ja tem foto aprovada continua com ela para os passageiros
  /// ate a Central conferir a nova. Devolve true quando a nova espera a Central.
  Future<bool> trocarFotoDePerfil({required String mime, required String base64}) async {
    final r = await _client.request('POST', '/documents/foto', body: {
      'type': 'PROFILE_PHOTO',
      'mime': mime,
      'dados': base64,
    }) as Map<String, dynamic>;
    await sincronizarCadastro();
    return r['aguardaCentral'] == true;
  }

  Future<void> sincronizarCadastro() async {
    if (!AppConfig.hasApi || profile == null) return;
    try {
      final d = await _client.request('GET', '/drivers/me') as Map<String, dynamic>;
      dadosCadastro = d;
      usarPosicaoDoServidor(d);
      final nota = double.tryParse('${d['ratingAvg'] ?? ''}');
      final aceite = double.tryParse('${d['acceptanceRate'] ?? ''}');
      final u = d['user'] as Map<String, dynamic>?;
      profile = profile!.copyWith(
        name: (u?['name'] as String?)?.trim().isNotEmpty == true ? u!['name'] as String : null,
        cpf: d['cpf'] as String?,
        cnhNumber: d['cnhNumber'] as String?,
        cnhCategory: d['cnhCategory'] as String?,
        cnhExpiresAt: (d['cnhExpiresAt'] as String?)?.substring(0, 10),
        rating: nota,
        totalRides: (d['totalRides'] as num?)?.toInt(),
        acceptanceRate: aceite?.round(),
        avatarUrl: u?['avatarUrl'] as String?,
      );
      await _persistProfile();
      // O cadastro do servidor tambem diz se a Central ja aprovou.
      await _mudarAprovacao(d['status'] as String?);
      await _sairSeAsFotosAtrasaram(d);
    } catch (_) {
      // Ainda sem cadastro no servidor, ou sem rede.
    }
    await carregarCarros();
    notifyListeners();
  }

  /// Venceu o prazo das fotos: o servidor ja nao manda chamado. O aplicativo
  /// sai do ar e diz o motivo, em vez de mostrar "disponivel" sem receber
  /// nada. Corrida em andamento ou chamado tocando nao sao interrompidos.
  Future<void> _sairSeAsFotosAtrasaram(Map<String, dynamic> cadastro) async {
    if (cadastro['fotosAtrasadas'] != true) return;
    if (!(profile?.isOnline ?? false) || activeRide != null || offer != null) return;
    await goOffline();
    _avisar('O prazo para enviar as fotos terminou. Envie em Perfil e documentos para voltar a receber chamados.');
  }

  // ------------------------------------------------------------------
  // Carros (Evandro, 09/10/2026: "comprou mais um carro ou trocou de
  // carro, para atualizar os dados"). Carro novo de quem ja e aprovado vai
  // para a Central conferir (foto e CRLV); um carro em uso por vez.
  // ------------------------------------------------------------------

  /// Busca os carros no servidor e deixa o carro em uso como o atual.
  Future<void> carregarCarros() async {
    if (!AppConfig.hasApi) return;
    try {
      final lista = await _client.request('GET', '/vehicles/me') as List<dynamic>;
      veiculos = [for (final v in lista) v as Map<String, dynamic>];
      final ativo = veiculos.where((v) => v['isActive'] == true).toList();
      if (ativo.isNotEmpty) {
        final v = ativo.first;
        vehicle = VehicleInfo(
          brand: v['brand'] as String? ?? '',
          model: v['model'] as String? ?? '',
          year: (v['year'] as num?)?.toInt() ?? DateTime.now().year,
          color: v['color'] as String? ?? '',
          plate: v['plate'] as String? ?? '',
          category: v['category'] as String? ?? 'CARRO',
        );
        await AppStorage.write(AppStorage.vehicle, jsonEncode({
          'brand': vehicle!.brand,
          'model': vehicle!.model,
          'year': vehicle!.year,
          'color': vehicle!.color,
          'plate': vehicle!.plate,
          'category': vehicle!.category,
        }));
      } else if (veiculos.isNotEmpty) {
        // Tem carro, mas nenhum liberado para uso (ex.: dados em analise):
        // nao deixa o carro antigo aparecendo como o de agora.
        vehicle = null;
        await AppStorage.remove(AppStorage.vehicle);
      }
      notifyListeners();
    } catch (_) {
      // Sem cadastro ainda ou sem rede.
    }
  }

  /// Por que nao ha carro para trabalhar agora.
  String get avisoSemCarro {
    bool tem(String situacao) => veiculos.any((v) => v['situacao'] == situacao);
    if (tem('GUARDADO')) return 'Escolha em Meus veículos o carro que você vai usar.';
    if (tem('PENDENTE')) return 'Seu carro está em análise na Central. Assim que ela liberar, você pode ficar disponível.';
    if (veiculos.isNotEmpty) return 'Seu carro não está liberado. Veja o motivo em Meus veículos.';
    return 'Cadastre um veículo antes de ficar online.';
  }

  /// Cadastra outro carro. Devolve o carro como o servidor guardou
  /// (situacao PENDENTE = a Central confere antes de usar).
  Future<Map<String, dynamic>> cadastrarCarro(Map<String, dynamic> dados) async {
    final r = await _client.request('POST', '/vehicles', body: dados) as Map<String, dynamic>;
    await carregarCarros();
    return r;
  }

  /// Foto do carro (tipo FOTO) ou do CRLV (tipo CRLV) do carro novo.
  Future<void> fotoDoCarro(String id, String tipo, {required String mime, required String base64}) async {
    await _client.request('POST', '/vehicles/$id/foto', body: {'tipo': tipo, 'mime': mime, 'dados': base64});
    await carregarCarros();
  }

  /// Lista de categorias para escolher (o servidor manda nome, figura e texto).
  Future<void> carregarCategorias() async {
    if (!AppConfig.hasApi) return;
    try {
      final r = await _client.request('GET', '/vehicles/categorias') as List<dynamic>;
      categorias = [for (final c in r) if (c is Map<String, dynamic>) c];
      notifyListeners();
    } catch (_) {
      // Sem rede: fica so o Popular.
    }
  }

  /// Pede outra categoria para o carro (a Central aprova ou recusa).
  Future<void> pedirCategoria(String id, String codigo) async {
    await _client.request('PATCH', '/vehicles/$id/categoria', body: {'categoria': codigo});
    await carregarCarros();
  }

  /// Corrige os dados. Devolve o carro como o servidor guardou (situacao
  /// PENDENTE = voltou para a Central conferir).
  Future<Map<String, dynamic>> editarCarro(String id, Map<String, dynamic> dados) async {
    final r = await _client.request('PATCH', '/vehicles/$id', body: dados) as Map<String, dynamic>;
    await carregarCarros();
    // Era o carro em uso e voltou para a analise: fica indisponivel.
    if (isOnline && veiculos.isNotEmpty && !veiculos.any((v) => v['isActive'] == true)) await goOffline();
    return r;
  }

  /// Passa a trabalhar com este carro.
  Future<void> usarCarro(String id) async {
    await _client.request('POST', '/vehicles/$id/usar');
    await carregarCarros();
  }

  Future<void> tirarCarro(String id) async {
    await _client.request('DELETE', '/vehicles/$id');
    await carregarCarros();
  }

  /// WhatsApp e chave Pix da Central (vem junto da carteira; se ainda nao
  /// carregou, pergunta direto ao servidor).
  Future<CentralContact?> contatoCentral() async {
    final c = carteira?.central;
    if (c != null) return c;
    if (!AppConfig.hasApi) return null;
    try {
      final r = await _client.request('GET', '/driver/central') as Map<String, dynamic>;
      return CentralContact.fromJson(r);
    } catch (_) {
      return null;
    }
  }

  void alternarValores() {
    ocultarValores = !ocultarValores;
    notifyListeners();
  }

  /// Exclui a propria conta (Google Play exige). Deu certo: desliga tudo e
  /// sai. false = nao deu (o motivo ja apareceu na tela).
  Future<bool> excluirConta() async {
    if (!AppConfig.hasApi) {
      await logout();
      return true;
    }
    try {
      await _client.request('POST', '/conta/excluir', body: {'confirmacao': 'EXCLUIR'});
    } on ApiException {
      return false;
    } catch (_) {
      avisar('Sem conexão. A conta não foi excluída.');
      return false;
    }
    // A conta ja nao existe: nada de avisar o servidor na saida.
    _tokenPush = null;
    await logout();
    return true;
  }

  /// Push (Firebase): guarda no servidor o endereco deste celular, para o
  /// chamado chegar mesmo se o Android fechar o aplicativo.
  String? _tokenPush;

  Future<void> registrarPush() async {
    if (!AppConfig.hasApi) return;
    final t = await CorridasNativo.tokenPush();
    if (t == null || t.isEmpty) return;
    _tokenPush = t;
    try {
      await _client.request('POST', '/conta/push', body: {'token': t});
    } catch (_) {
      // Sem rede: tenta de novo na proxima abertura.
    }
  }

  Future<void> logout() async {
    // Este celular para de receber os avisos desta conta.
    final t = _tokenPush;
    if (t != null && AppConfig.hasApi) {
      try {
        await _client.request('POST', '/conta/push/sair', body: {'token': t});
      } catch (_) {}
      _tokenPush = null;
    }
    _stopHeartbeat();
    _pararGps();
    _statusTimer?.cancel();
    _pararVigia();
    telefonePassageiro = null;
    naoLidas = 0;
    notificacoes = null;
    _avisoSaldoFechadoEm = null;
    await CorridasNativo.parar();
    await AppStorage.clearDriverSession();
    await MapaConfig.esquecer();
    profile = null;
    vehicle = null;
    documents = DriverDemo.initialDocuments();
    activeRide = null;
    hoje = null;
    carteira = null;
    dadosCadastro = null;
    veiculos = const [];
    notifyListeners();
  }

  // ------------------------------------------------------------------
  Future<void> _persistProfile() async {
    final current = profile;
    if (current == null) return;
    await AppStorage.write(AppStorage.driverProfile, jsonEncode(current.toJson()));
  }

  Future<void> _persistRide() async {
    final ride = activeRide;
    if (ride == null) return;
    await AppStorage.write(AppStorage.activeRide, jsonEncode(ride.toJson()));
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _heartbeat?.cancel();
    _offerTimer?.cancel();
    _vigiaCorrida?.cancel();
    _statusTimer?.cancel();
    _sosTimer?.cancel();
    super.dispose();
  }
}

/// Resultado do envio do cadastro do motorista.
enum ResultadoCadastro { enviado, contaExistente, erro }
