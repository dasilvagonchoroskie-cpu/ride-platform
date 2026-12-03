import 'package:flutter/material.dart' show IconData, Icons;

import '../../core/utils/geo.dart';

/// Situacao da corrida (espelha o enum RideStatus do servidor).
enum RideStatus {
  scheduled,
  searching,
  driverAssigned,
  driverArriving,
  driverWaiting,
  inProgress,
  completed,
  cancelledByPassenger,
  cancelledByDriver,
  cancelledBySystem,
  expired;

  String get label {
    switch (this) {
      case RideStatus.scheduled:
        return 'Agendada';
      case RideStatus.searching:
        return 'Procurando motorista';
      case RideStatus.driverAssigned:
        return 'Motorista encontrado';
      case RideStatus.driverArriving:
        return 'Motorista a caminho';
      case RideStatus.driverWaiting:
        return 'Motorista chegou';
      case RideStatus.inProgress:
        return 'Em andamento';
      case RideStatus.completed:
        return 'Concluída';
      case RideStatus.cancelledByPassenger:
        return 'Cancelada por você';
      case RideStatus.cancelledByDriver:
        return 'Cancelada pelo motorista';
      case RideStatus.cancelledBySystem:
        return 'Cancelada pela Central';
      case RideStatus.expired:
        return 'Sem motorista disponível';
    }
  }

  bool get isActive =>
      this == RideStatus.searching ||
      this == RideStatus.driverAssigned ||
      this == RideStatus.driverArriving ||
      this == RideStatus.driverWaiting ||
      this == RideStatus.inProgress;

  /// Cancelada ou sem motorista: a corrida acabou sem viagem.
  bool get encerradaSemViagem =>
      this == RideStatus.cancelledByPassenger ||
      this == RideStatus.cancelledByDriver ||
      this == RideStatus.cancelledBySystem ||
      this == RideStatus.expired;

  /// Nome que o servidor usa (SEARCHING, DRIVER_ASSIGNED...).
  static RideStatus doServidor(String? nome) {
    switch (nome) {
      case 'SCHEDULED':
        return RideStatus.scheduled;
      case 'DRIVER_ASSIGNED':
        return RideStatus.driverAssigned;
      case 'DRIVER_ARRIVING':
        return RideStatus.driverArriving;
      case 'DRIVER_WAITING':
        return RideStatus.driverWaiting;
      case 'IN_PROGRESS':
        return RideStatus.inProgress;
      case 'COMPLETED':
        return RideStatus.completed;
      case 'CANCELLED_BY_PASSENGER':
        return RideStatus.cancelledByPassenger;
      case 'CANCELLED_BY_DRIVER':
        return RideStatus.cancelledByDriver;
      case 'CANCELLED_BY_SYSTEM':
        return RideStatus.cancelledBySystem;
      case 'EXPIRED':
        return RideStatus.expired;
      default:
        return RideStatus.searching;
    }
  }
}

/// Forma de pagamento como o servidor grava -> texto da tela.
String rotuloPagamento(String? tipo) {
  switch (tipo) {
    case 'CASH':
      return 'Dinheiro';
    case 'PIX':
      return 'Pix';
    case 'CREDIT_CARD':
      return 'Cartão de crédito';
    case 'DEBIT_CARD':
      return 'Cartão de débito';
    default:
      return tipo ?? 'Dinheiro';
  }
}

class UserProfile {
  const UserProfile({
    required this.id,
    required this.name,
    required this.phone,
    this.email,
    this.role = 'PASSENGER',
    this.termsAccepted = false,
    this.termosDesatualizados = false,
    this.cadastroCompleto = false,
    this.cpf,
    this.genero,
    this.cidade,
    this.temSenha = false,
    this.entraComGoogle = false,
    this.telefonePendente = false,
    this.avatarUrl,
    this.endereco,
    this.driverId,
  });

  final String id;
  final String name;
  final String phone;
  final String? email;
  final String role;

  /// Se a pessoa ja tocou em "Aceito os Termos". Enquanto for falso, o
  /// aplicativo mostra a tela de aceite antes de qualquer outra coisa.
  final bool termsAccepted;

  /// Aceitou uma versao anterior dos textos (quem diz e o servidor).
  final bool termosDesatualizados;

  /// Cadastro feito (nome, e-mail, genero, CPF, senha e cidade). Enquanto
  /// for falso, o aplicativo mostra Cidade e Cadastro logo apos o login.
  final bool cadastroCompleto;
  final String? cpf;

  /// FEMININO, MASCULINO, OUTRO ou NAO_INFORMAR.
  final String? genero;
  final String? cidade;

  /// Ja tem senha para entrar pelo e-mail (a senha nunca vem do servidor).
  final bool temSenha;

  /// A conta entra com o Google: no cadastro, a senha nao e pedida.
  final bool entraComGoogle;

  /// Entrou pelo e-mail e ainda nao informou o telefone (pedido no cadastro).
  final bool telefonePendente;

  /// Foto de perfil no servidor (ex.: /arquivos/123).
  final String? avatarUrl;

  /// Endereco (rua, numero, bairro), mudado em Meus dados.
  final String? endereco;

  /// A mesma conta tambem e motorista: nome, telefone, e-mail e endereco
  /// mudam pelo app do motorista (a Central aprova).
  final String? driverId;

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'phone': phone,
        'email': email,
        'role': role,
        'termsAccepted': termsAccepted,
        'termosDesatualizados': termosDesatualizados,
        'cadastroCompleto': cadastroCompleto,
        'cpf': cpf,
        'genero': genero,
        'cidade': cidade,
        'temSenha': temSenha,
        'entraComGoogle': entraComGoogle,
        'telefonePendente': telefonePendente,
        'avatarUrl': avatarUrl,
        'endereco': endereco,
        'driverId': driverId,
      };

  factory UserProfile.fromJson(Map<String, dynamic> json) => UserProfile(
        id: json['id'] as String? ?? '',
        name: json['name'] as String? ?? 'Passageiro',
        phone: json['phone'] as String? ?? '',
        email: json['email'] as String?,
        role: json['role'] as String? ?? 'PASSENGER',
        termsAccepted: json['termsAccepted'] as bool? ?? false,
        termosDesatualizados: json['termosDesatualizados'] as bool? ?? false,
        cadastroCompleto: json['cadastroCompleto'] as bool? ?? false,
        cpf: json['cpf'] as String?,
        genero: json['genero'] as String?,
        cidade: json['cidade'] as String?,
        temSenha: json['temSenha'] as bool? ?? false,
        entraComGoogle: json['entraComGoogle'] as bool? ?? false,
        telefonePendente: json['telefonePendente'] as bool? ?? false,
        avatarUrl: json['avatarUrl'] as String?,
        endereco: json['endereco'] as String?,
        driverId: json['driverId'] as String?,
      );

  UserProfile copyWith({String? name, String? email, bool? termsAccepted, bool? termosDesatualizados, String? avatarUrl}) => UserProfile(
        id: id,
        name: name ?? this.name,
        phone: phone,
        email: email ?? this.email,
        role: role,
        termsAccepted: termsAccepted ?? this.termsAccepted,
        termosDesatualizados: termosDesatualizados ?? this.termosDesatualizados,
        cadastroCompleto: cadastroCompleto,
        cpf: cpf,
        genero: genero,
        cidade: cidade,
        temSenha: temSenha,
        entraComGoogle: entraComGoogle,
        telefonePendente: telefonePendente,
        avatarUrl: avatarUrl ?? this.avatarUrl,
        endereco: endereco,
        driverId: driverId,
      );

  String get firstName => name.split(' ').first;

  /// Iniciais para o circulo da foto: "Evandro da Silva" -> "ES".
  String get iniciais {
    final partes = name.trim().split(RegExp(r'\s+')).where((p) => p.length > 2 || p == name.trim()).toList();
    if (partes.isEmpty) return 'P';
    final primeira = partes.first.substring(0, 1);
    final ultima = partes.length > 1 ? partes.last.substring(0, 1) : '';
    return (primeira + ultima).toUpperCase();
  }
}

/// Opcoes de genero do cadastro (valor que vai ao servidor, texto na tela).
const List<(String, String)> kGeneros = [
  ('FEMININO', 'Feminino'),
  ('MASCULINO', 'Masculino'),
  ('OUTRO', 'Outro'),
  ('NAO_INFORMAR', 'Prefiro não informar'),
];

String rotuloGenero(String? valor) {
  for (final g in kGeneros) {
    if (g.$1 == valor) return g.$2;
  }
  return 'Selecione';
}

/// Aviso publicado pela Central (sino da tela inicial).
class AvisoCentral {
  const AvisoCentral({required this.id, required this.titulo, required this.texto, required this.criadoEm});

  final String id;
  final String titulo;
  final String texto;
  final String criadoEm;

  factory AvisoCentral.fromJson(Map<String, dynamic> j) => AvisoCentral(
        id: j['id'] as String? ?? '',
        titulo: j['titulo'] as String? ?? '',
        texto: j['texto'] as String? ?? '',
        criadoEm: j['criadoEm'] as String? ?? '',
      );

  Map<String, dynamic> toJson() => {'id': id, 'titulo': titulo, 'texto': texto, 'criadoEm': criadoEm};
}

/// Bandeira do horario. Quem decide e o servidor, pelo relogio dele.
enum FareFlag { diurna, noturna }

extension FareFlagLabel on FareFlag {
  String get label => this == FareFlag.noturna ? 'Noturna' : 'Diurna';
  String get faixa => this == FareFlag.noturna ? '22h às 6h' : '6h às 22h';
}

/// O preco da viagem.
///
/// Modalidade unica: nao ha categoria a escolher. O que o passageiro ve e
/// um valor so, o da bandeira vigente no momento do pedido.
class RideQuote {
  const RideQuote({
    required this.flag,
    required this.priceCents,
    required this.baseFareCents,
    required this.distanceCents,
    required this.distanceMeters,
    required this.durationSeconds,
    required this.chargedDistanceMeters,
    this.etaMinutes = 3,
    this.minFareApplied = false,
    this.discountCents = 0,
    this.couponCode,
    this.taximetro = false,
    this.category = 'CARRO',
    this.moto = false,
    this.opcoes = const [],
    this.opcoesEntrega = const [],
    this.semDestino = false,
    this.paradas = 0,
    this.cotacao,
    this.caminho = const [],
    this.medidaReaproveitada = false,
  });

  /// O servidor usou a medida da consulta anterior (trocou so a categoria ou
  /// o cupom): o caminho desenhado continua o mesmo, sem pedir rota de novo.
  final bool medidaReaproveitada;

  /// Caminho pelas ruas desta consulta (desenho da confirmacao sem pedir a
  /// rota de novo a TomTom).
  final List<Coords> caminho;

  /// Medida assinada pelo servidor (vai de volta no pedido: a rota nao e
  /// pedida de novo a TomTom). So vale por 20 minutos e para os mesmos pontos.
  final String? cotacao;

  /// Sem destino: o preco e so a partida (bandeirada); o final sai do taximetro.
  final bool semDestino;

  /// Quantas paradas entraram no caminho.
  final int paradas;

  /// Categoria deste preco (CARRO, MOTO...) e se e mototaxi.
  final String category;
  final bool moto;

  /// Preco em cada categoria ativa: o passageiro escolhe (Carro ou Moto).
  final List<OpcaoCategoria> opcoes;

  /// Entrega (10/11/2026): moto e/ou carro que a cidade aceita, com o preco.
  final List<OpcaoEntrega> opcoesEntrega;

  final FareFlag flag;
  final int priceCents;

  /// O valor final sai do taximetro (trajeto feito); o preco e estimado.
  final bool taximetro;

  /// Desconto do cupom aplicado (0 sem cupom).
  final int discountCents;
  final String? couponCode;

  int get aPagarCents => (priceCents - discountCents).clamp(0, 1 << 30);

  /// Bandeirada: a parte fixa, que ja inclui a franquia.
  final int baseFareCents;

  /// O que passou da franquia e por isso foi somado.
  final int distanceCents;
  final int chargedDistanceMeters;

  final int distanceMeters;
  final int durationSeconds;
  final int etaMinutes;
  final bool minFareApplied;

  /// Se nada passou da franquia, o passageiro paga so a bandeirada.
  bool get somenteBandeirada => chargedDistanceMeters <= 0;

  factory RideQuote.fromJson(Map<String, dynamic> json) => RideQuote(
        flag: (json['flag'] as String?)?.toUpperCase() == 'NOTURNA'
            ? FareFlag.noturna
            : FareFlag.diurna,
        priceCents: (json['estimatedFareCents'] as num?)?.toInt() ??
            (json['priceCents'] as num?)?.toInt() ??
            0,
        baseFareCents: (json['baseFareCents'] as num?)?.toInt() ?? 0,
        distanceCents: (json['distanceCents'] as num?)?.toInt() ?? 0,
        distanceMeters: (json['distanceMeters'] as num?)?.toInt() ?? 0,
        durationSeconds: (json['durationSeconds'] as num?)?.toInt() ?? 0,
        chargedDistanceMeters: (json['chargedDistanceMeters'] as num?)?.toInt() ?? 0,
        minFareApplied: json['minFareApplied'] as bool? ?? false,
        discountCents: (json['discountCents'] as num?)?.toInt() ?? 0,
        couponCode: json['couponCode'] as String?,
        taximetro: json['cobranca'] == 'TAXIMETRO',
        category: json['category'] as String? ?? 'CARRO',
        moto: json['moto'] == true,
        opcoes: [
          for (final o in (json['opcoes'] as List? ?? const []).whereType<Map<String, dynamic>>()) OpcaoCategoria.fromJson(o),
        ],
        opcoesEntrega: [
          for (final o in (json['opcoesEntrega'] as List? ?? const []).whereType<Map<String, dynamic>>()) OpcaoEntrega.fromJson(o),
        ],
        semDestino: json['semDestino'] == true,
        paradas: (json['paradas'] as num?)?.toInt() ?? 0,
        cotacao: json['cotacao'] is String ? json['cotacao'] as String : null,
        caminho: pontosDaRota(json),
        medidaReaproveitada: json['medidaReaproveitada'] == true,
      );

  Map<String, dynamic> toJson() => {
        'flag': flag == FareFlag.noturna ? 'NOTURNA' : 'DIURNA',
        'estimatedFareCents': priceCents,
        'baseFareCents': baseFareCents,
        'distanceCents': distanceCents,
        'distanceMeters': distanceMeters,
        'durationSeconds': durationSeconds,
        'chargedDistanceMeters': chargedDistanceMeters,
        'minFareApplied': minFareApplied,
      };
}

/// Entrega de moto ou de carro, com o preco de cada (o cliente escolhe).
class OpcaoEntrega {
  const OpcaoEntrega({required this.veiculo, required this.nome, required this.precoCents});

  /// MOTO ou CARRO.
  final String veiculo;
  final String nome;
  final int precoCents;

  bool get moto => veiculo == 'MOTO';

  factory OpcaoEntrega.fromJson(Map<String, dynamic> j) {
    final veiculo = (j['veiculo'] as String? ?? 'CARRO').toUpperCase();
    return OpcaoEntrega(
      veiculo: veiculo,
      nome: j['nome'] as String? ?? (veiculo == 'MOTO' ? 'Moto' : 'Carro'),
      precoCents: (j['estimatedFareCents'] as num?)?.toInt() ?? 0,
    );
  }
}

/// Uma categoria para escolher na confirmacao (ex.: Popular R\$ 18,00 /
/// Conforto R\$ 22,50), com a figura, os lugares e quando o carro chega.
class OpcaoCategoria {
  const OpcaoCategoria({
    required this.category,
    required this.nome,
    required this.moto,
    required this.precoCents,
    required this.aPagarCents,
    this.icone = 'carro',
    this.descricao = '',
    this.capacidade = 4,
    this.chegadaMinutos,
  });

  final String category;
  final String nome;
  final bool moto;
  final int precoCents;
  final int aPagarCents;

  /// carro, conforto, premium, moto ou van (a Central escolhe).
  final String icone;
  final String descricao;
  final int capacidade;

  /// Minutos ate o carro livre mais perto desta categoria chegar; null =
  /// nenhum perto agora (o pedido ainda pode ser feito).
  final int? chegadaMinutos;

  factory OpcaoCategoria.fromJson(Map<String, dynamic> j) {
    final moto = j['moto'] == true;
    return OpcaoCategoria(
      category: j['category'] as String? ?? 'CARRO',
      nome: j['nome'] as String? ?? 'Popular',
      moto: moto,
      precoCents: (j['estimatedFareCents'] as num?)?.toInt() ?? 0,
      aPagarCents: (j['totalToPayCents'] as num?)?.toInt() ?? (j['estimatedFareCents'] as num?)?.toInt() ?? 0,
      icone: j['icone'] as String? ?? (moto ? 'moto' : 'carro'),
      descricao: j['descricao'] as String? ?? '',
      capacidade: (j['capacidade'] as num?)?.toInt() ?? (moto ? 1 : 4),
      chegadaMinutos: (j['chegadaMinutos'] as num?)?.toInt(),
    );
  }
}

/// Figura de cada categoria (o passageiro reconhece pelo desenho).
IconData iconeDaCategoria(String icone) {
  switch (icone) {
    case 'moto':
      return Icons.two_wheeler;
    case 'conforto':
      return Icons.directions_car_filled;
    case 'premium':
      return Icons.workspace_premium;
    case 'van':
      return Icons.airport_shuttle;
    default:
      return Icons.directions_car;
  }
}

class DriverInfo {
  const DriverInfo({
    required this.id,
    required this.name,
    required this.rating,
    required this.totalRides,
    required this.vehicle,
    required this.plate,
    required this.color,
    required this.position,
    this.telefone,
    this.posicaoReal = false,
    this.fotoUrl,
    this.fotoCarroUrl,
    this.moto = false,
    this.rumo,
  });

  /// Para onde o carro aponta (graus, 0 = norte), vindo do GPS do motorista:
  /// o mapa gira o carro no sentido da rua (Evandro, 30/10/2026).
  final double? rumo;

  /// Foto do rosto do motorista (/arquivos/...), se ele mandou.
  final String? fotoUrl;

  /// Foto do carro de frente (/arquivos/...), se ele mandou.
  final String? fotoCarroUrl;

  /// Mototaxi: o mapa mostra uma moto no lugar do carro.
  final bool moto;

  final String id;
  final String name;
  final double rating;
  final int totalRides;
  final String vehicle;
  final String plate;
  final String color;
  final Coords position;

  /// Telefone do motorista (para ligar ou chamar no WhatsApp).
  final String? telefone;

  /// A posicao veio do GPS do carro (e nao e um palpite).
  final bool posicaoReal;

  String get initials {
    final parts = name.split(' ').where((p) => p.isNotEmpty).take(2);
    return parts.map((p) => p[0].toUpperCase()).join();
  }
}

class RidePlace {
  const RidePlace({required this.address, required this.coords});

  final String address;
  final Coords coords;
}

class Ride {
  const Ride({
    required this.id,
    required this.code,
    required this.status,
    required this.pickup,
    required this.dropoff,
    required this.fareFlag,
    required this.distanceMeters,
    required this.durationSeconds,
    required this.fareCents,
    required this.paymentMethod,
    required this.pin,
    required this.createdAt,
    this.driver,
    this.finishedAt,
    this.rating,
    this.discountCents = 0,
    this.agendadaPara,
    this.favorito = false,
    this.bloqueado = false,
    this.mensagensNaoLidas = 0,
    this.taximetroCents,
    this.taximetroMetros,
    this.cobranca,
    this.category,
    this.semDestino = false,
    this.paradas = const [],
    this.entrega,
    this.motivoDoFim,
  });

  /// Por que a corrida acabou sem viagem (texto do servidor).
  final String? motivoDoFim;

  /// O motorista chamado nao aceitou: da para pedir de novo na hora.
  bool get motoristaNaoAceitou => status == RideStatus.expired && (motivoDoFim ?? '').contains('nao aceitou');

  /// Etapa 5 (30/10/2026): entrega de encomenda (null = corrida de passageiro).
  final EntregaDaCorrida? entrega;
  bool get ehEntrega => entrega != null || (category?.startsWith('ENTREGA') ?? false);

  /// Etapa 3 (29/10/2026): corrida sem destino — vai pelo taximetro e o valor
  /// mostrado e so estimado.
  final bool semDestino;

  /// Paradas no caminho (ate 2), na ordem.
  final List<RidePlace> paradas;

  /// Categoria da corrida (CARRO, MOTO...).
  final String? category;

  /// Mototaxi: o mapa mostra uma moto.
  bool get moto => (category ?? '').toUpperCase().contains('MOTO');

  /// Taximetro ao vivo durante a viagem (Evandro, 08/10/2026: "a contagem do
  /// valor na corrida"): o valor e o trajeto ate agora, vindos do servidor.
  final int? taximetroCents;
  final int? taximetroMetros;

  /// TAXIMETRO (valor pelo trajeto) ou FECHADO (o estimado no pedido).
  final String? cobranca;

  /// O motorista desta corrida esta nos favoritos / bloqueados do passageiro.
  final bool favorito;
  final bool bloqueado;

  /// Mensagens do motorista que o passageiro ainda nao abriu (chat).
  final int mensagensNaoLidas;

  final String id;
  final String code;
  final RideStatus status;
  final RidePlace pickup;
  final RidePlace dropoff;
  final FareFlag fareFlag;
  final DriverInfo? driver;
  final int distanceMeters;
  final int durationSeconds;
  final int fareCents;
  final String paymentMethod;
  final String pin;
  final String createdAt;
  final String? finishedAt;
  final int? rating;

  /// Desconto do cupom (o passageiro paga [fareCents] menos isto).
  final int discountCents;

  /// Horario combinado da corrida agendada (ISO).
  final String? agendadaPara;

  int get aPagarCents => (fareCents - discountCents).clamp(0, 1 << 30);

  Ride copyWith({
    RideStatus? status,
    DriverInfo? driver,
    String? finishedAt,
    int? rating,
    bool? favorito,
    bool? bloqueado,
    int? mensagensNaoLidas,
  }) =>
      Ride(
        id: id,
        code: code,
        status: status ?? this.status,
        pickup: pickup,
        dropoff: dropoff,
        fareFlag: fareFlag,
        driver: driver ?? this.driver,
        distanceMeters: distanceMeters,
        durationSeconds: durationSeconds,
        fareCents: fareCents,
        paymentMethod: paymentMethod,
        pin: pin,
        createdAt: createdAt,
        finishedAt: finishedAt ?? this.finishedAt,
        rating: rating ?? this.rating,
        discountCents: discountCents,
        agendadaPara: agendadaPara,
        favorito: favorito ?? this.favorito,
        bloqueado: bloqueado ?? this.bloqueado,
        mensagensNaoLidas: mensagensNaoLidas ?? this.mensagensNaoLidas,
        taximetroCents: taximetroCents,
        taximetroMetros: taximetroMetros,
        cobranca: cobranca,
        category: category,
        semDestino: semDestino,
        paradas: paradas,
        entrega: entrega,
        motivoDoFim: motivoDoFim,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'code': code,
        'status': status.name,
        'pickup': {'address': pickup.address, ...pickup.coords.toJson()},
        'dropoff': {'address': dropoff.address, ...dropoff.coords.toJson()},
        'fareFlag': fareFlag == FareFlag.noturna ? 'NOTURNA' : 'DIURNA',
        'driver': driver == null
            ? null
            : {
                'id': driver!.id,
                'name': driver!.name,
                'rating': driver!.rating,
                'totalRides': driver!.totalRides,
                'vehicle': driver!.vehicle,
                'plate': driver!.plate,
                'color': driver!.color,
                'position': driver!.position.toJson(),
                if (driver!.rumo != null) 'rumo': driver!.rumo,
                'telefone': driver!.telefone,
                'posicaoReal': driver!.posicaoReal,
                'fotoUrl': driver!.fotoUrl,
                'fotoCarroUrl': driver!.fotoCarroUrl,
              },
        'distanceMeters': distanceMeters,
        'durationSeconds': durationSeconds,
        'fareCents': fareCents,
        'paymentMethod': paymentMethod,
        'pin': pin,
        'createdAt': createdAt,
        'finishedAt': finishedAt,
        'rating': rating,
        'discountCents': discountCents,
        'agendadaPara': agendadaPara,
        'category': category,
        'semDestino': semDestino,
        'paradas': [
          for (final p in paradas) {'address': p.address, ...p.coords.toJson()},
        ],
        if (entrega != null) 'entrega': entrega!.toJson(),
      };

  factory Ride.fromJson(Map<String, dynamic> json) {
    final pickupJson = json['pickup'] as Map<String, dynamic>? ?? const <String, dynamic>{};
    final dropoffJson = json['dropoff'] as Map<String, dynamic>? ?? const <String, dynamic>{};
    final driverJson = json['driver'] as Map<String, dynamic>?;
    final positionJson = driverJson?['position'] as Map<String, dynamic>?;

    return Ride(
      id: json['id'] as String? ?? '',
      code: json['code'] as String? ?? '',
      status: _statusFromName(json['status'] as String?),
      pickup: RidePlace(
        address: pickupJson['address'] as String? ?? '',
        coords: Coords(
          (pickupJson['latitude'] as num?)?.toDouble() ?? fallbackCoords.latitude,
          (pickupJson['longitude'] as num?)?.toDouble() ?? fallbackCoords.longitude,
        ),
      ),
      dropoff: RidePlace(
        address: dropoffJson['address'] as String? ?? '',
        coords: Coords(
          (dropoffJson['latitude'] as num?)?.toDouble() ?? fallbackCoords.latitude,
          (dropoffJson['longitude'] as num?)?.toDouble() ?? fallbackCoords.longitude,
        ),
      ),
      fareFlag: (json['fareFlag'] as String?)?.toUpperCase() == 'NOTURNA'
          ? FareFlag.noturna
          : FareFlag.diurna,
      driver: driverJson == null
          ? null
          : DriverInfo(
              id: driverJson['id'] as String? ?? '',
              name: driverJson['name'] as String? ?? '',
              rating: (driverJson['rating'] as num?)?.toDouble() ?? 5,
              totalRides: (driverJson['totalRides'] as num?)?.toInt() ?? 0,
              vehicle: driverJson['vehicle'] as String? ?? '',
              plate: driverJson['plate'] as String? ?? '',
              color: driverJson['color'] as String? ?? '',
              position: Coords(
                (positionJson?['latitude'] as num?)?.toDouble() ?? fallbackCoords.latitude,
                (positionJson?['longitude'] as num?)?.toDouble() ?? fallbackCoords.longitude,
              ),
              telefone: driverJson['telefone'] as String?,
              posicaoReal: driverJson['posicaoReal'] as bool? ?? false,
              rumo: (driverJson['rumo'] as num?)?.toDouble(),
              fotoUrl: driverJson['fotoUrl'] as String?,
              fotoCarroUrl: driverJson['fotoCarroUrl'] as String?,
            ),
      distanceMeters: (json['distanceMeters'] as num?)?.toInt() ?? 0,
      durationSeconds: (json['durationSeconds'] as num?)?.toInt() ?? 0,
      fareCents: (json['fareCents'] as num?)?.toInt() ?? 0,
      paymentMethod: json['paymentMethod'] as String? ?? 'Pix',
      pin: json['pin'] as String? ?? '',
      createdAt: json['createdAt'] as String? ?? DateTime.now().toIso8601String(),
      finishedAt: json['finishedAt'] as String?,
      rating: (json['rating'] as num?)?.toInt(),
      discountCents: (json['discountCents'] as num?)?.toInt() ?? 0,
      agendadaPara: json['agendadaPara'] as String?,
      category: json['category'] as String?,
      semDestino: json['semDestino'] == true,
      paradas: _lerParadas(json['paradas']),
      entrega: EntregaDaCorrida.ler(json['entrega']),
    );
  }

  /// Paradas como vem do servidor ou do guardado: [{address, latitude, longitude}].
  static List<RidePlace> _lerParadas(Object? v) => [
        for (final p in (v is List ? v : const []).whereType<Map>())
          if (p['latitude'] is num && p['longitude'] is num)
            RidePlace(
              address: p['address']?.toString() ?? 'Parada',
              coords: Coords((p['latitude'] as num).toDouble(), (p['longitude'] as num).toDouble()),
            ),
      ];

  /// Corrida como o servidor manda (GET /rides/:id, POST /rides, historico).
  /// Antes o aplicativo lia isto com o formato local e tudo vinha vazio:
  /// endereco em branco, valor R$ 0,00 e codigo inventado.
  factory Ride.fromServer(Map<String, dynamic> j) {
    double? numero(Object? v) => v == null ? null : double.tryParse(v.toString());
    final driverJson = j['driver'] as Map<String, dynamic>?;
    final userJson = driverJson?['user'] as Map<String, dynamic>?;
    final veiculo = j['vehicle'] as Map<String, dynamic>?;
    final pos = j['driverPosition'] as Map<String, dynamic>?;
    final embarque = Coords(numero(j['pickupLat']) ?? 0, numero(j['pickupLng']) ?? 0);
    final finalCents = (j['finalFareCents'] as num?)?.toInt();

    return Ride(
      id: j['id'] as String? ?? '',
      code: j['code'] as String? ?? '',
      status: RideStatus.doServidor(j['status'] as String?),
      pickup: RidePlace(address: j['pickupAddress'] as String? ?? '', coords: embarque),
      dropoff: RidePlace(
        address: j['dropoffAddress'] as String? ?? '',
        coords: Coords(numero(j['dropoffLat']) ?? 0, numero(j['dropoffLng']) ?? 0),
      ),
      fareFlag: (j['fareFlag'] as String?)?.toUpperCase() == 'NOTURNA' ? FareFlag.noturna : FareFlag.diurna,
      driver: driverJson == null
          ? null
          : DriverInfo(
              id: driverJson['id'] as String? ?? '',
              name: userJson?['name'] as String? ?? 'Motorista',
              rating: numero(driverJson['ratingAvg']) ?? 5,
              totalRides: (driverJson['totalRides'] as num?)?.toInt() ?? 0,
              vehicle: [veiculo?['brand'], veiculo?['model']].whereType<String>().join(' '),
              plate: veiculo?['plate'] as String? ?? '',
              color: veiculo?['color'] as String? ?? '',
              position: pos == null ? embarque : Coords(numero(pos['latitude']) ?? 0, numero(pos['longitude']) ?? 0),
              telefone: userJson?['phone'] as String?,
              posicaoReal: pos != null,
              rumo: numero(pos?['heading']),
              fotoUrl: userJson?['avatarUrl'] as String?,
              fotoCarroUrl: driverJson['fotoCarroUrl'] as String?,
            ),
      distanceMeters: (j['distanceMeters'] as num?)?.toInt() ?? 0,
      durationSeconds: (j['durationSeconds'] as num?)?.toInt() ?? 0,
      fareCents: finalCents ?? (j['estimatedFareCents'] as num?)?.toInt() ?? 0,
      paymentMethod: rotuloPagamento(j['paymentMethodType'] as String?),
      pin: j['pin'] as String? ?? '',
      createdAt: j['requestedAt'] as String? ?? j['createdAt'] as String? ?? DateTime.now().toIso8601String(),
      finishedAt: j['finishedAt'] as String? ?? j['cancelledAt'] as String?,
      rating: (j['minhaNota'] as num?)?.toInt(),
      discountCents: (j['discountCents'] as num?)?.toInt() ?? 0,
      agendadaPara: j['scheduledFor'] as String?,
      favorito: j['favorito'] == true,
      bloqueado: j['bloqueado'] == true,
      mensagensNaoLidas: (j['mensagensNaoLidas'] as num?)?.toInt() ?? 0,
      taximetroCents: ((j['taximetro'] as Map?)?['valorCents'] as num?)?.toInt(),
      taximetroMetros: ((j['taximetro'] as Map?)?['distanceMeters'] as num?)?.toInt(),
      cobranca: j['cobranca'] as String?,
      category: j['category'] as String?,
      semDestino: j['semDestino'] == true || j['dropoffPlaceId'] == 'SEM_DESTINO',
      paradas: _lerParadas(j['paradas']),
      entrega: EntregaDaCorrida.ler(j['entrega']),
      motivoDoFim: j['cancellationReason'] as String?,
    );
  }

  static RideStatus _statusFromName(String? name) {
    return RideStatus.values.firstWhere(
      (s) => s.name == name,
      orElse: () => RideStatus.searching,
    );
  }
}

class PaymentOption {
  const PaymentOption({
    required this.id,
    required this.label,
    required this.detail,
    required this.type,
  });

  final String id;
  final String label;
  final String detail;
  final String type;
}

class PlaceSuggestion {
  const PlaceSuggestion({
    required this.address,
    required this.coords,
    required this.distanceKm,
    this.detail = '',
  });

  final String address;
  final Coords coords;
  final double distanceKm;

  /// Bairro e cidade (segunda linha da lista).
  final String detail;

  /// Endereco completo numa linha so (vai para o motorista).
  String get fullAddress => detail.isEmpty ? address : '$address - $detail';

  /// Resposta de /geo/search e /geo/reverse.
  factory PlaceSuggestion.fromGeo(Map<String, dynamic> j) => PlaceSuggestion(
        address: j['address'] as String? ?? 'Endereço',
        detail: j['detail'] as String? ?? '',
        coords: Coords((j['latitude'] as num).toDouble(), (j['longitude'] as num).toDouble()),
        distanceKm: (j['distanceKm'] as num?)?.toDouble() ?? 0,
      );

  Map<String, dynamic> toJson() => {
        'address': address,
        'detail': detail,
        'latitude': coords.latitude,
        'longitude': coords.longitude,
      };

  factory PlaceSuggestion.fromJson(Map<String, dynamic> j) => PlaceSuggestion(
        address: j['address'] as String? ?? '',
        detail: j['detail'] as String? ?? '',
        coords: Coords((j['latitude'] as num).toDouble(), (j['longitude'] as num).toDouble()),
        distanceKm: 0,
      );
}

/// Formas de pagamento aceitas: o passageiro paga DIRETO ao motorista —
/// o dinheiro nao passa pela plataforma. Nada de cartao salvo nem saldo.
const List<PaymentOption> kFormasDePagamento = [
  PaymentOption(id: 'dinheiro', label: 'Dinheiro', detail: 'Pague direto ao motorista', type: 'CASH'),
  PaymentOption(id: 'pix', label: 'Pix', detail: 'Pix direto para o motorista, no fim da corrida', type: 'PIX'),
  PaymentOption(
    id: 'cartao',
    label: 'Cartão',
    detail: 'Débito ou crédito, na maquininha do motorista',
    type: 'CREDIT_CARD',
  ),
];

class EstimateResult {
  const EstimateResult({required this.quote});

  /// Um orcamento so: a plataforma tem modalidade unica.
  final RideQuote quote;

  int get distanceMeters => quote.distanceMeters;
  int get durationSeconds => quote.durationSeconds;
}

/// Cupom disponivel para o passageiro (tela Cupons).
class CupomDisponivel {
  const CupomDisponivel({
    required this.code,
    required this.description,
    required this.percentual,
    required this.valor,
    this.maxDescontoCents,
    this.minimoCents = 0,
    this.validoAte,
  });

  final String code;
  final String description;
  final bool percentual;
  final int valor;
  final int? maxDescontoCents;
  final int minimoCents;
  final String? validoAte;

  factory CupomDisponivel.fromJson(Map<String, dynamic> j) => CupomDisponivel(
        code: j['code'] as String? ?? '',
        description: j['description'] as String? ?? '',
        percentual: j['discountType'] == 'PERCENT',
        valor: (j['discountValue'] as num?)?.toInt() ?? 0,
        maxDescontoCents: (j['maxDiscountCents'] as num?)?.toInt(),
        minimoCents: (j['minFareCents'] as num?)?.toInt() ?? 0,
        validoAte: j['expiresAt'] as String?,
      );
}

/// Motorista favorito (recebe primeiro os chamados do passageiro).
class MotoristaFavorito {
  const MotoristaFavorito({
    required this.driverId,
    required this.name,
    required this.rating,
    required this.vehicle,
    required this.color,
    required this.plate,
    required this.online,
  });

  final String driverId;
  final String name;
  final double rating;
  final String vehicle;
  final String color;
  final String plate;
  final bool online;

  factory MotoristaFavorito.fromJson(Map<String, dynamic> j) => MotoristaFavorito(
        driverId: j['driverId'] as String? ?? '',
        name: j['name'] as String? ?? 'Motorista',
        rating: double.tryParse('${j['rating']}') ?? 5,
        vehicle: j['vehicle'] as String? ?? '',
        color: j['color'] as String? ?? '',
        plate: j['plate'] as String? ?? '',
        online: j['online'] as bool? ?? false,
      );
}



/// Motorista que o passageiro bloqueou (nao recebe mais as corridas dele).
class MotoristaBloqueado {
  const MotoristaBloqueado({required this.driverId, required this.name, required this.vehicle, required this.plate});

  final String driverId;
  final String name;
  final String vehicle;
  final String plate;

  factory MotoristaBloqueado.fromJson(Map<String, dynamic> j) => MotoristaBloqueado(
        driverId: j['driverId'] as String? ?? '',
        name: j['name'] as String? ?? 'Motorista',
        vehicle: j['vehicle'] as String? ?? '',
        plate: j['plate'] as String? ?? '',
      );
}


/// Pessoa avisada em caso de SOS (ate 3 por passageiro).
class ContatoEmergencia {
  const ContatoEmergencia({required this.nome, required this.telefone});

  final String nome;

  /// No formato do servidor: +5564999991234.
  final String telefone;

  Map<String, dynamic> toJson() => {'nome': nome, 'telefone': telefone};

  factory ContatoEmergencia.fromJson(Map<String, dynamic> j) => ContatoEmergencia(
        nome: j['nome'] as String? ?? 'Contato',
        telefone: j['telefone'] as String? ?? '',
      );

  /// "+5564999991234" -> "(64) 99999-1234".
  String get telefoneBonito {
    var d = telefone.replaceAll(RegExp(r'\D'), '');
    if (d.startsWith('55') && d.length > 11) d = d.substring(2);
    if (d.length == 11) return '(${d.substring(0, 2)}) ${d.substring(2, 7)}-${d.substring(7)}';
    if (d.length == 10) return '(${d.substring(0, 2)}) ${d.substring(2, 6)}-${d.substring(6)}';
    return telefone;
  }
}

/// Endereco salvo pelo passageiro (Casa, Trabalho...). Fica no servidor
/// (/users/me/addresses), so da conta.
class EnderecoSalvo {
  const EnderecoSalvo({required this.id, required this.rotulo, required this.endereco, required this.coords});

  final String id;
  final String rotulo;
  final String endereco;
  final Coords coords;

  PlaceSuggestion get comoLugar => PlaceSuggestion(address: endereco, coords: coords, distanceKm: 0);

  IconData get icone => switch (rotulo.toLowerCase()) {
        'casa' => Icons.home_outlined,
        'trabalho' => Icons.work_outline,
        _ => Icons.star_outline,
      };

  factory EnderecoSalvo.fromJson(Map<String, dynamic> j) => EnderecoSalvo(
        id: j['id']?.toString() ?? '',
        rotulo: j['label']?.toString() ?? 'Salvo',
        endereco: j['formattedAddress']?.toString() ?? '',
        coords: Coords((j['latitude'] as num?)?.toDouble() ?? 0, (j['longitude'] as num?)?.toDouble() ?? 0),
      );
}

/// Destino recente (historico no servidor, so da conta). [chave] e o que a
/// lixeira manda para apagar.
class DestinoRecente {
  const DestinoRecente({required this.chave, required this.lugar});

  final String chave;
  final PlaceSuggestion lugar;

  factory DestinoRecente.fromJson(Map<String, dynamic> j) => DestinoRecente(
        chave: j['chave']?.toString() ?? '',
        lugar: PlaceSuggestion(
          address: j['address']?.toString() ?? 'Destino',
          coords: Coords((j['latitude'] as num?)?.toDouble() ?? 0, (j['longitude'] as num?)?.toDouble() ?? 0),
          distanceKm: 0,
        ),
      );
}

/// Notificacao do sino: fica no servidor, so da conta do passageiro
/// (avisos da Central e avisos da conta). Evandro, 30/10/2026.
class Notificacao {
  const Notificacao({
    required this.id,
    required this.titulo,
    required this.texto,
    required this.tipo,
    required this.criadaEm,
    required this.lida,
  });

  final String id;
  final String titulo;
  final String texto;

  /// aviso-central | dados | conta ...
  final String tipo;
  final DateTime criadaEm;
  final bool lida;

  Notificacao comoLida() => Notificacao(id: id, titulo: titulo, texto: texto, tipo: tipo, criadaEm: criadaEm, lida: true);

  factory Notificacao.fromJson(Map<String, dynamic> j) => Notificacao(
        id: j['id'] as String? ?? '',
        titulo: j['titulo'] as String? ?? '',
        texto: j['texto'] as String? ?? '',
        tipo: j['tipo'] as String? ?? 'aviso',
        criadaEm: DateTime.tryParse(j['criadaEm'] as String? ?? '')?.toLocal() ?? DateTime.now(),
        lida: j['lida'] == true,
      );
}

/// Entrega de encomenda (Etapa 5, 30/10/2026): o que vai, quem recebe e o
/// codigo de 4 numeros que quem recebe diz ao motorista.
class EntregaDaCorrida {
  const EntregaDaCorrida({
    required this.descricao,
    required this.destinatarioNome,
    required this.destinatarioTelefone,
    this.codigo,
    this.coletadaEm,
    this.entregueEm,
  });

  final String descricao;
  final String destinatarioNome;

  /// So numeros, com 55 e DDD.
  final String destinatarioTelefone;
  final String? codigo;
  final String? coletadaEm;
  final String? entregueEm;

  static EntregaDaCorrida? ler(Object? v) {
    if (v is! Map) return null;
    return EntregaDaCorrida(
      descricao: v['descricao']?.toString() ?? '',
      destinatarioNome: v['destinatarioNome']?.toString() ?? '',
      destinatarioTelefone: v['destinatarioTelefone']?.toString() ?? '',
      codigo: v['codigo']?.toString(),
      coletadaEm: v['coletadaEm']?.toString(),
      entregueEm: v['entregueEm']?.toString(),
    );
  }

  Map<String, dynamic> toJson() => {
        'descricao': descricao,
        'destinatarioNome': destinatarioNome,
        'destinatarioTelefone': destinatarioTelefone,
        if (codigo != null) 'codigo': codigo,
        if (coletadaEm != null) 'coletadaEm': coletadaEm,
        if (entregueEm != null) 'entregueEm': entregueEm,
      };

  /// Mensagem pronta para quem recebe (WhatsApp).
  String mensagemParaQuemRecebe(String nomeDoApp) =>
      'Olá, $destinatarioNome! Uma entrega da $nomeDoApp está indo até você ($descricao). '
      'Quando o motorista chegar, diga a ele este código: $codigo';
}
