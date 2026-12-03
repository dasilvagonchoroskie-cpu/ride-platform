// Abre cada tela nova da Central num celular de 360 x 780 com respostas no
// MESMO formato do servidor real (copiadas do teste de ponta a ponta) e
// confere que nada quebra: sem erro de leitura, sem texto estourando a tela,
// e que os botoes principais abrem o que devem.

import 'dart:convert';

import 'package:central_app/core/api/api_client.dart';
import 'package:central_app/core/theme/central_theme.dart';
import 'package:central_app/data/painel.dart';
import 'package:central_app/data/repositories/central_repository.dart';
import 'package:central_app/painel/alertas.dart';
import 'package:central_app/painel/ao_vivo.dart';
import 'package:central_app/painel/carteiras.dart';
import 'package:central_app/painel/categorias.dart';
import 'package:central_app/painel/clube.dart';
import 'package:central_app/painel/comercios.dart';
import 'package:central_app/painel/cidades_equipe.dart';
import 'package:central_app/painel/limpeza.dart';
import 'package:central_app/painel/comuns.dart';
import 'package:central_app/painel/cupons.dart';
import 'package:central_app/painel/dados_pessoais.dart';
import 'package:central_app/painel/despacho.dart';
import 'package:central_app/painel/entregas.dart';
import 'package:central_app/painel/financeiro.dart';
import 'package:central_app/painel/motoristas.dart';
import 'package:central_app/painel/painel_state.dart';
import 'package:central_app/painel/passageiros.dart';
import 'package:central_app/painel/pedidos_categoria.dart';
import 'package:central_app/painel/tarifas.dart';
import 'package:central_app/painel/visao_geral.dart';
import 'package:central_app/screens/shell_screen.dart';
import 'package:central_app/state/central_state.dart';
import 'package:central_app/screens/login_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _motoristaId = '11111111-1111-4111-8111-111111111111';
const _corridaId = '22222222-2222-4222-8222-222222222222';
const _passageiroId = '33333333-3333-4333-8333-333333333333';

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
      'updatedAt': '2026-10-03T10:00:00.000Z',
    };

Map<String, dynamic> _corrida(String status, {bool comMotorista = false}) => {
      'id': _corridaId,
      'code': 'AB12CD',
      'status': status,
      'passengerName': 'Maria Aparecida dos Santos Oliveira',
      'passengerPhone': '+5564999990000',
      'driverId': comMotorista ? _motoristaId : null,
      'driverPhone': comMotorista ? '+5564988887777' : null,
      'category': 'CARRO',
      'paymentMethodType': 'PIX',
      'multiplier': 1,
      'driverName': comMotorista ? 'Joao Batista da Silva' : 'Procurando motorista',
      'driverPlate': comMotorista ? 'ABC1D23' : '',
      'pickup': {'latitude': -18.0125, 'longitude': -49.3547, 'address': 'Rua Javari, 1234 - Setor Central, Goiatuba - GO'},
      'dropoff': {'latitude': -18.02, 'longitude': -49.36, 'address': 'Rodoviaria de Goiatuba - Avenida Brasil'},
      'estimatedFareCents': 1850,
      'requestedAt': '2026-10-03T13:00:00.000Z',
      'scheduledFor': status == 'SCHEDULED' ? '2026-10-04T10:30:00.000Z' : null,
      'discountCents': 0,
      'driverPosition': comMotorista ? {'latitude': -18.011, 'longitude': -49.35} : null,
    };

Map<String, dynamic> _motoristaLista(String status) => {
      'id': _motoristaId,
      'status': status,
      'isOnline': status == 'APPROVED',
      'createdAt': '2026-10-01T10:00:00.000Z',
      'rejectionReason': status == 'APPROVED' ? null : 'Documento ilegivel',
      'user': {'name': 'Joao Batista da Silva Pereira Junior', 'phone': '+5564988887777', 'email': 'joao@exemplo.com'},
      'vehicles': [
        {'brand': 'Chevrolet', 'model': 'Onix Plus', 'color': 'Prata', 'plate': 'ABC1D23', 'category': 'CARRO'},
      ],
      'documents': [
        {'id': 'd1', 'type': 'CNH_FRONT', 'status': 'PENDING', 'rejectionReason': null, 'fileUrl': '/arquivos/abc', 'uploadedAt': null},
      ],
      'documentProgress': {'total': 4, 'sent': 1},
    };

/// Ids que a Central mandou excluir (POST /admin/drivers/excluir).
final List<String> _pedidosDeExclusao = [];

/// Cenario do teste: SOS aberto e cadastro de motorista esperando a Central.
bool _comSos = true;
bool _sosAntigo = false;
bool _comPendente = false;

/// Motorista ativo trocou a foto de perfil e espera a Central (09/10/2026).
bool _comFotoNova = false;

/// Motorista pediu para mudar os dados (10/10/2026).
bool _comPedidoDeDados = false;

/// Pedidos que a Central mandou sobre dados pessoais (metodo, caminho, corpo).
final List<String> _pedidosDeDados = [];
final List<String> _pedidosDePracas = [];

/// Pedido de exclusao de conta pela pagina da internet (11/10/2026).
bool _comPedidoExclusaoConta = false;

/// Pedidos que a Central mandou para atender a exclusao (metodo e caminho).
final List<String> _atendimentosExclusao = [];

/// O que a Central mandou de tarifas e categorias (metodo, caminho, cidade, corpo).
final List<String> _pedidosDeTarifa = [];

/// Aviso de saldo gravado pela Central no teste (null = automatico).
int? _avisoSaldoCents;
final List<String> _pedidosDeAviso = [];

/// Entrega na cidade de teste (Etapa 5).
bool _entregaLigada = false;
String _entregaVeiculos = 'TODOS';
final List<String> _pedidosDeEntrega = [];

/// Conta de operador de uma cidade (Teutonia), e nao o dono.
bool _operador = false;

final _pracasTeste = [
  {'id': 'goiatuba', 'nome': 'Goiatuba', 'uf': 'GO', 'latitude': -18.0125, 'longitude': -49.3547, 'raioKm': 60, 'ativa': true, 'whatsapp': null},
  {'id': 'teutonia-rs', 'nome': 'Teutônia', 'uf': 'RS', 'latitude': -29.448, 'longitude': -51.806, 'raioKm': 30, 'ativa': true, 'whatsapp': '5551999990000'},
];

Object? _resposta(String metodo, String caminho, Map<String, String> q) {
  // Categorias por cidade (29/10/2026).
  if (caminho.startsWith('/api/admin/tariffs') && q['praca'] != null) {
    final daCidade = !(metodo == 'DELETE');
    return {
      'praca': q['praca'],
      'diurna': _bandeira('DIURNA', 6, 22),
      'noturna': _bandeira('NOTURNA', 22, 6),
      'categorias': [
        {'codigo': 'CARRO', 'nome': 'Popular', 'ativa': true, 'icone': 'carro', 'descricao': 'Econômico', 'capacidade': 4, 'multiplicador': 1, 'daCidade': false, 'diurna': _bandeira('DIURNA', 6, 22), 'noturna': _bandeira('NOTURNA', 22, 6)},
        {'codigo': 'CONFORTO', 'nome': 'Conforto', 'ativa': daCidade, 'icone': 'conforto', 'descricao': 'Carro mais novo', 'capacidade': 4, 'multiplicador': 1.1, 'daCidade': daCidade, 'diurna': _bandeira('DIURNA', 6, 22), 'noturna': _bandeira('NOTURNA', 22, 6)},
      ],
      'multiplicador': {'cidade': 1, 'zonas': <Object>[]},
      'versao': '2026-10-30T03:00:00.000Z',
    };
  }
  if (caminho == '/api/admin/vehicles/category-requests') {
    return [
      {'id': 'car9', 'plate': 'QWE1R23', 'carro': 'Toyota Corolla 2024', 'driverId': _motoristaId, 'name': 'Joao Batista', 'categoriaAtual': 'CARRO', 'categoriaPedida': 'CONFORTO', 'pedidaEm': '2026-10-29T20:00:00.000Z'},
    ];
  }
  if (caminho.endsWith('/category-review')) return <Object>[];
  if (caminho == '/api/admin/ao-vivo') {
    return {
      'counts': {'livres': 1, 'aCaminho': 1, 'noEmbarque': 0, 'emViagem': 1, 'offline': 1},
      'drivers': [
        {
          'driverId': 'd-1', 'name': 'Carlos Henrique Oliveira', 'phone': '+5564999990001', 'situacao': 'EM_VIAGEM',
          'vehicle': 'Chevrolet Onix', 'color': 'Prata', 'plate': 'ABC1D23', 'category': 'CARRO', 'moto': false, 'rating': 4.9,
          'latitude': -18.0125, 'longitude': -49.3547, 'lastSeenAt': '2026-10-11T07:00:00.000Z',
          'ride': {'id': 'r-1', 'code': 'AB12CD', 'status': 'IN_PROGRESS', 'passengerName': 'Maria'},
        },
        {
          'driverId': 'd-2', 'name': 'Danilo Rodrigues', 'phone': '+5564999990002', 'situacao': 'A_CAMINHO',
          'vehicle': 'Honda CG 160', 'color': 'Vermelha', 'plate': 'MOT0A12', 'category': 'MOTO', 'moto': true, 'rating': 5,
          'latitude': -18.0150, 'longitude': -49.3500, 'lastSeenAt': '2026-10-11T07:00:00.000Z',
          'ride': {'id': 'r-2', 'code': 'XY98ZT', 'status': 'DRIVER_ARRIVING', 'passengerName': 'Joana'},
        },
        {
          'driverId': 'd-3', 'name': 'Marlon Soares', 'phone': '+5564999990003', 'situacao': 'LIVRE',
          'vehicle': 'Fiat Argo', 'color': 'Branco', 'plate': 'FMV0T01', 'category': 'CARRO', 'moto': false, 'rating': 4.7,
          'latitude': -18.0100, 'longitude': -49.3600, 'lastSeenAt': '2026-10-11T07:00:00.000Z', 'ride': null,
        },
        {
          'driverId': 'd-4', 'name': 'Patrick Offline', 'phone': '+5564999990004', 'situacao': 'OFFLINE',
          'vehicle': 'VW Gol', 'color': 'Preto', 'plate': 'GOL1A11', 'category': 'CARRO', 'moto': false, 'rating': 4.5,
          'latitude': -18.0200, 'longitude': -49.3400, 'lastSeenAt': '2026-10-10T22:00:00.000Z', 'ride': null,
        },
      ],
      'ridesToday': [
        {
          'id': 'r-1', 'code': 'AB12CD', 'status': 'IN_PROGRESS', 'category': 'CARRO', 'moto': false,
          'requestedAt': '2026-10-11T07:10:00.000Z', 'fareCents': 1850, 'pickupAddress': 'Rua Javari, 1234',
          'dropoffAddress': 'Rodoviária', 'passengerName': 'Maria', 'passengerPhone': '+5564999991111',
          'driverId': 'd-1', 'driverName': 'Carlos Henrique Oliveira', 'driverPlate': 'ABC1D23',
        },
        {
          'id': 'r-9', 'code': 'QW12ER', 'status': 'CANCELLED_BY_PASSENGER', 'category': 'MOTO', 'moto': true,
          'requestedAt': '2026-10-11T06:00:00.000Z', 'fareCents': 1200, 'pickupAddress': 'Praça da Matriz',
          'dropoffAddress': 'Hospital', 'passengerName': 'Pedro', 'passengerPhone': null,
          'driverId': null, 'driverName': null, 'driverPlate': null,
        },
      ],
    };
  }
  if (caminho == '/api/admin/exclusoes') {
    return [
      if (_comPedidoExclusaoConta)
        {
          'id': '11111111-2222-3333-4444-555555555555', 'contato': 'maria@exemplo.com', 'motivo': 'Não uso mais',
          'createdAt': '2026-10-11T03:00:00.000Z', 'teste': false,
          'conta': {'userId': 'u-maria', 'nome': 'Maria Passageira', 'telefone': '+5564999991234', 'email': 'maria@exemplo.com', 'motorista': false},
        },
    ];
  }
  if (caminho.startsWith('/api/admin/exclusoes/')) {
    _comPedidoExclusaoConta = false;
    return {'ok': true, 'resultado': 'APAGADO'};
  }
  if (caminho == '/api/admin/dados/pessoas/$_motoristaId') {
    return {
      'userId': 'u-$_motoristaId',
      'motorista': true,
      'dados': {
        'name': 'Carlos Motorista', 'phone': '+5564999990001', 'email': 'carlos@teste.com', 'endereco': null,
        'pixKey': null, 'cnhNumber': '12345678901', 'cnhCategory': 'B', 'cnhExpiresAt': '2030-01-01',
        'cpf': '11122233344', 'birthDate': '1985-07-10',
      },
    };
  }
  if (caminho == '/api/admin/dados/alteracoes') {
    return [
      if (_comPedidoDeDados)
        {
          'userId': 'u-$_motoristaId', 'driverId': _motoristaId, 'nome': 'Carlos Motorista', 'telefone': '+5564999990001',
          'pedidaEm': '2026-10-10T07:00:00.000Z',
          'mudancas': [
            {'campo': 'endereco', 'rotulo': 'Endereço', 'de': null, 'para': 'Rua Nova, 10 - Centro'},
          ],
        },
    ];
  }
  if (caminho.startsWith('/api/admin/dados/alteracoes/')) {
    _comPedidoDeDados = false;
    return {'aprovado': true};
  }
  if (caminho == '/api/admin/eu') {
    return _operador
        ? {'dono': false, 'praca': 'teutonia-rs', 'pracaNome': 'Teutônia', 'pracas': [_pracasTeste[1]]}
        : {'dono': true, 'praca': null, 'pracaNome': null, 'pracas': _pracasTeste};
  }
  if (caminho == '/api/admin/pracas') return {'items': _pracasTeste};
  if (caminho == '/api/admin/equipe') {
    return {
      'items': [
        {'id': 'a1', 'name': 'Evandro da Silva', 'email': 'fortalezadigitalsecurity@gmail.com', 'phone': '+5564992686632', 'ativo': true, 'dono': true, 'praca': null, 'pracaNome': null},
        {'id': 'a2', 'name': 'Sobrinha do Evandro', 'email': 'sobrinha@exemplo.com', 'phone': '+5551999990000', 'ativo': true, 'dono': false, 'praca': 'teutonia-rs', 'pracaNome': 'Teutônia'},
      ],
    };
  }
  if (caminho == '/api/admin/limpeza') {
    return {'contasTeste': 120, 'contas': 126, 'corridas': 140, 'movimentos': 148, 'saques': 15, 'sos': 21, 'avaliacoes': 42, 'cuponsTeste': 22, 'ultimaCopia': null};
  }
  if (caminho == '/api/admin/limpeza/contas') {
    return {
      'items': [
        {'id': 'u1', 'name': 'Evandro Da Silva gonchoroski', 'phone': '+5564992686632', 'email': 'dasilvagonchoroskie@gmail.com', 'motorista': true, 'corridas': 3, 'teste': false},
        {'id': 'u2', 'name': 'Motorista Teste Automatico', 'phone': '+5564919551472', 'email': null, 'motorista': true, 'corridas': 9, 'teste': true},
      ],
    };
  }
  if (caminho == '/api/admin/overview') {
    return {
      'activeRides': 3,
      'completedToday': 27,
      'driversOnline': 12,
      'driversBusy': 4,
      'driversFree': 8,
      'revenueTodayCents': 123456,
      'commissionTodayCents': 24690,
      'monthlyFeesTodayCents': 15000,
      'centralRevenueTodayCents': 39690,
      'sosActive': 0,
      'driversPending': _comPendente ? 2 : 0,
      'latestPendingDriver': _comPendente
          ? {'id': _motoristaId, 'name': 'Evandro Da Silva gonchoroski', 'phone': '+5564992686632', 'createdAt': '2026-10-08T15:05:14.317Z'}
          : null,
      'dataChangesPending': _comPedidoDeDados ? 1 : 0,
      'latestDataChange': _comPedidoDeDados
          ? {'id': 'u-$_motoristaId|2026-10-10T07:00:00.000Z', 'userId': 'u-$_motoristaId', 'driverId': _motoristaId, 'name': 'Carlos Motorista', 'createdAt': '2026-10-10T07:00:00.000Z'}
          : null,
      'accountDeletionsPending': _comPedidoExclusaoConta ? 1 : 0,
      'latestAccountDeletion': _comPedidoExclusaoConta
          ? {'id': '11111111-2222-3333-4444-555555555555', 'name': 'Maria Passageira', 'createdAt': '2026-10-11T03:00:00.000Z'}
          : null,
      'documentsToReview': _comFotoNova ? 1 : 0,
      'latestDocumentToReview': _comFotoNova
          ? {'id': 'doc-foto-2', 'type': 'PROFILE_PHOTO', 'driverId': _motoristaId, 'name': 'Joao Batista da Silva', 'createdAt': '2026-10-09T05:00:00.000Z'}
          : null,
    };
  }
  if (caminho == '/api/admin/rides/active') {
    return {
      'items': [_corrida('SEARCHING'), _corrida('SCHEDULED'), _corrida('DRIVER_ARRIVING', comMotorista: true)],
    };
  }
  if (caminho == '/api/admin/dispatch/drivers') {
    return [
      {
        'driverId': _motoristaId,
        'name': 'Joao Batista da Silva',
        'phone': '+5564988887777',
        'busy': false,
        'vehicle': 'Chevrolet Onix Prata',
        'plate': 'ABC1D23',
        'category': 'CARRO',
        'distanceKm': 1.2,
        'latitude': -18.01,
        'longitude': -49.35,
        'rating': 4.9,
      },
      {
        'driverId': '44444444-4444-4444-8444-444444444444',
        'name': 'Pedro Ocupado',
        'phone': null,
        'busy': true,
        'vehicle': '',
        'plate': '',
        'category': 'CARRO',
        'distanceKm': null,
        'latitude': null,
        'longitude': null,
        'rating': 5,
      },
      // Mapa da Central (todos=1): offline aparece cinza na ultima posicao.
      if (q['todos'] == '1')
        {
          'driverId': '66666666-6666-4666-8666-666666666666',
          'name': 'Carla Offline',
          'phone': '+5564955554444',
          'busy': false,
          'vehicle': 'Fiat Mobi Branco',
          'plate': 'OFF1L23',
          'category': 'CARRO',
          'distanceKm': 2.5,
          'latitude': -18.02,
          'longitude': -49.36,
          'rating': 4.7,
          'online': false,
          'lastSeenAt': DateTime.now().toUtc().subtract(const Duration(minutes: 7)).toIso8601String(),
        },
    ];
  }
  if (caminho == '/api/admin/safety') {
    if (q['resolved'] == 'true') {
      return {
        'items': [
          {
            'id': 's0',
            'createdAt': '2026-10-02T10:00:00.000Z',
            'updatedAt': '2026-10-02T10:05:00.000Z',
            'latitude': -18.0,
            'longitude': -49.3,
            'resolved': true,
            'note': 'Falso alarme',
            'who': {'name': 'Ana', 'phone': '+5564911112222', 'role': 'PASSENGER'},
            'emergencyContacts': [],
            'ride': null,
          },
        ],
      };
    }
    if (!_comSos) return {'items': <dynamic>[]};
    return {
      'items': [
        {
          'id': 's1',
          'createdAt': '2026-10-03T13:00:00.000Z',
          'updatedAt': '2026-10-03T13:01:00.000Z',
          'latitude': _sosAntigo ? -18.0125 : null,
          'longitude': _sosAntigo ? -49.3547 : null,
          'staleLocation': _sosAntigo,
          'resolved': false,
          'note': null,
          'who': {'name': 'Maria Aparecida dos Santos Oliveira', 'phone': '+5564999990000', 'role': 'PASSENGER'},
          'emergencyContacts': [
            {'name': 'Irmã', 'phone': '+5564977776666'},
          ],
          'ride': {
            'code': 'AB12CD',
            'status': 'IN_PROGRESS',
            'pickupAddress': 'Rua Javari, 1234',
            'dropoffAddress': 'Rodoviaria',
            'passenger': {'name': 'Maria', 'phone': '+5564999990000'},
            'driver': {'name': 'Joao', 'phone': '+5564988887777'},
            'vehicle': 'Chevrolet Onix Prata - ABC1D23',
          },
        },
      ],
    };
  }
  if (caminho == '/api/admin/drivers') {
    return {
      'items': [_motoristaLista(q['status'] ?? 'PENDING')],
      'meta': {'total': 1},
    };
  }
  if (caminho == '/api/admin/drivers/$_motoristaId') {
    return {
      ..._motoristaLista('PENDING'),
      // Todos os envios (o mais novo primeiro): a foto nova e uma troca.
      'documents': [
        {'id': 'doc-foto-2', 'type': 'PROFILE_PHOTO', 'status': 'PENDING', 'rejectionReason': null, 'fileUrl': '/arquivos/f2', 'uploadedAt': '2026-10-09T05:00:00.000Z'},
        {'id': 'd1', 'type': 'CNH_FRONT', 'status': 'PENDING', 'rejectionReason': null, 'fileUrl': '/arquivos/abc', 'uploadedAt': null},
        {'id': 'doc-foto-1', 'type': 'PROFILE_PHOTO', 'status': 'APPROVED', 'rejectionReason': null, 'fileUrl': '/arquivos/f1', 'uploadedAt': '2026-10-01T05:00:00.000Z'},
      ],
      'cpf': '12345678909',
      'cnhNumber': '01234567890',
      'cnhCategory': 'B',
      'cnhExpiresAt': '2029-05-10T00:00:00.000Z',
      'financeModel': 'MENSALIDADE',
      'customCommissionPercent': null,
      'fixedFeeCents': null,
      'monthlyFeeCents': 15000,
      'monthlyPaidUntil': '2026-11-01T00:00:00.000Z',
      'ratingAvg': '4.85',
      'totalRides': 120,
      'wallet': {'balanceCents': -1250},
      'user': {
        'name': 'Joao Batista da Silva Pereira Junior',
        'phone': '+5564988887777',
        'email': 'joao@exemplo.com',
        'avatarUrl': null,
      },
    };
  }
  if (caminho == '/api/admin/passengers') {
    return {
      'items': [
        {
          'id': _passageiroId,
          'name': 'Maria Aparecida dos Santos Oliveira',
          'phone': '+5564999990000',
          'email': 'maria@exemplo.com',
          'status': 'BLOCKED',
          'blockedReason': 'Calote em duas corridas seguidas',
          'createdAt': '2026-09-01T10:00:00.000Z',
          'rides': 14,
        },
      ],
    };
  }
  if (caminho == '/api/admin/passengers/$_passageiroId/history') {
    return {
      'id': _passageiroId,
      'status': 'BLOCKED',
      'name': 'Maria',
      'history': [
        {'action': 'BLOQUEIO', 'reason': 'Calote em duas corridas seguidas', 'by': 'Evandro', 'at': '2026-10-01T10:00:00.000Z'},
        {'action': 'DESBLOQUEIO', 'reason': 'Pagou', 'by': 'Evandro', 'at': '2026-09-20T10:00:00.000Z'},
      ],
    };
  }
  // Salvar tambem devolve as tarifas (como o servidor de verdade).
  if (caminho == '/api/admin/tariffs' || (metodo != 'GET' && caminho.startsWith('/api/admin/tariffs/'))) {
    return {
      'diurna': _bandeira('DIURNA', 6, 22),
      'noturna': _bandeira('NOTURNA', 22, 6),
      'categorias': [
        {'codigo': 'CARRO', 'nome': 'Carro', 'ativa': true, 'diurna': _bandeira('DIURNA', 6, 22), 'noturna': _bandeira('NOTURNA', 22, 6), 'proprias': true},
        {'codigo': 'MOTO', 'nome': 'Moto', 'ativa': false, 'diurna': _bandeira('DIURNA', 6, 22), 'noturna': _bandeira('NOTURNA', 22, 6), 'proprias': true},
      ],
      'multiplicador': {
        'cidade': 1.2,
        'zonas': [
          {'nome': 'Rodoviaria', 'latitude': -18.02, 'longitude': -49.36, 'raioKm': 0.8, 'multiplicador': 1.5},
        ],
      },
    };
  }
  if (caminho == '/api/admin/payouts') {
    return {
      'items': [
        {
          'id': 'p1',
          'driverId': _motoristaId,
          'driverName': 'Joao Batista da Silva Pereira Junior',
          'driverPhone': '+5564988887777',
          'pixKey': 'joao.batista.silva.pereira@exemplo.com.br',
          'amountCents': 4500,
          'balanceCents': 6000,
          'status': 'REQUESTED',
          'failureReason': null,
          'requestedAt': '2026-10-03T12:00:00.000Z',
          'processedAt': null,
        },
        {
          'id': 'p2',
          'driverId': _motoristaId,
          'driverName': 'Joao',
          'driverPhone': null,
          'pixKey': '64988887777',
          'amountCents': 1000,
          'balanceCents': 0,
          'status': 'FAILED',
          'failureReason': 'Chave errada',
          'requestedAt': '2026-10-01T12:00:00.000Z',
          'processedAt': '2026-10-01T13:00:00.000Z',
        },
      ],
    };
  }
  if (caminho == '/api/admin/reports/finance') {
    return {
      'since': '2026-10-03T03:00:00.000Z',
      'byPaymentMethod': [
        {'paymentMethodType': 'CASH', 'rides': 10, 'totalCents': 25000, 'commissionCents': 5000, 'couponCents': 0},
        {'paymentMethodType': 'PIX', 'rides': 5, 'totalCents': 12000, 'commissionCents': 2400, 'couponCents': 300},
      ],
      'cashCents': 25000,
      'pixAndAppCents': 12000,
      'totalCents': 37000,
      'commissionCents': 7400,
      'monthlyFeesCents': 15000,
      'centralRevenueCents': 22400,
      'couponCents': 300,
      'rides': 15,
      'payoutsPaidCents': 4500,
      'payoutsPaid': 1,
      'creditsSoldCents': 20000,
    };
  }
  if (caminho == '/api/admin/coupons') {
    return {
      'items': [
        {
          'id': 'c1',
          'code': 'BEMVINDO',
          'description': 'Primeira corrida com desconto',
          'discountType': 'PERCENT',
          'discountValue': 20,
          'maxDiscountCents': 1000,
          'minFareCents': 1500,
          'maxUses': 100,
          'maxUsesPerUser': 1,
          'usedCount': 7,
          'expiresAt': '2026-12-31T23:59:00.000Z',
          'isActive': true,
        },
      ],
    };
  }
  if (caminho == '/api/geo/search') return [];
  if (caminho == '/api/admin/wallets') {
    return {
      'minimumCents': 0,
      'blockEnabled': true,
      'items': [
        {'driverId': _motoristaId, 'name': 'Joao Batista da Silva Pereira Junior', 'phone': '+5564988887777', 'status': 'APPROVED', 'isOnline': true, 'balanceCents': 4850, 'blocking': false},
        {'driverId': '55555555-5555-4555-8555-555555555555', 'name': 'Carlos Sem Saldo', 'phone': '+5564966665555', 'status': 'APPROVED', 'isOnline': false, 'balanceCents': -320, 'blocking': true},
      ],
    };
  }
  if (caminho == '/api/admin/comercios') {
    final filtro = q['situacao'];
    return {
      'itens': [
        for (final c in _comerciosDeTeste.values)
          if (filtro == null || c['situacao'] == filtro) c,
      ],
    };
  }
  if (caminho == '/api/admin/comercios/config') return {'ativo': _comercioLiberado};
  if (caminho == '/api/admin/comercios/entregas') {
    return {
      'itens': [
        {
          'id': '88888888-8888-4888-8888-888888888888',
          'codigo': 'FM900',
          'origem': 'COMERCIO',
          'comercio': 'Pizzaria Boa',
          'etapa': 'A_CAMINHO_DA_COLETA',
          'situacao': 'Motorista a caminho da coleta',
          'final': false,
          'criadaEm': '2026-11-12T15:00:00.000Z',
          'encomenda': '1 pizza grande',
          'destinatario': {'nome': 'Maria Silva', 'telefone': '5564999990000'},
          'enderecoDeColeta': 'Rua B, 20, Centro, Goiatuba/GO',
          'enderecoDeEntrega': 'Rua A, 10, Centro, Goiatuba/GO',
          'veiculo': 'MOTO',
          'valorEstimadoCents': 700,
          'valorCobradoCents': 0,
          'motoristaNome': 'Joao',
          'praca': 'goiatuba',
          'comissaoCents': 0,
        },
      ],
    };
  }
  if (caminho.startsWith('/api/admin/comercios/') && !caminho.endsWith('/decisao')) {
    final c = _comerciosDeTeste[caminho.split('/').last];
    if (c == null) return null;
    return {
      ...c,
      'gastos': {'periodo': {}, 'realizadas': 3, 'canceladas': 1, 'emAndamento': 1, 'totalCents': 2100, 'cobrancas': []},
    };
  }
  if (caminho == '/api/admin/entregas-config') {
    return {
      'cidades': [
        {'praca': 'goiatuba', 'nome': 'Goiatuba', 'uf': 'GO', 'ligada': _entregaLigada, 'veiculos': _entregaVeiculos},
        {'praca': 'teutonia', 'nome': 'Teutônia', 'uf': 'RS', 'ligada': false, 'veiculos': 'TODOS'},
      ],
    };
  }
  if (caminho == '/api/admin/entregas') {
    return {
      'itens': [
        {
          'id': '77777777-7777-4777-8777-777777777777',
          'code': 'ENT001',
          'status': 'IN_PROGRESS',
          'praca': 'goiatuba',
          'coleta': 'Rua Javari, 1234',
          'entrega': 'Rodoviária de Goiatuba',
          'valorCents': 1200,
          'comissaoCents': 0,
          'cliente': {'nome': 'Carlos Remetente', 'telefone': '+5564999990000'},
          'motorista': {'nome': 'Joao Batista', 'telefone': '+5564988887777'},
          'veiculo': 'Onix · ABC1D23',
          'pedidaEm': '2026-10-30T13:00:00.000Z',
          'detalhe': {'descricao': 'Envelope com documentos', 'destinatarioNome': 'Ana Souza', 'destinatarioTelefone': '5564999991234', 'codigo': '4821', 'tentativas': 5},
        },
      ],
    };
  }
  if (caminho == '/api/admin/settings/aviso-saldo') {
    return {
      'praca': null,
      'minimoCents': 1000,
      'padraoCents': null,
      'porCidade': <String, int>{},
      'valeCents': _avisoSaldoCents ?? 3000,
      'origem': _avisoSaldoCents == null ? 'automatico' : 'padrao',
    };
  }
  if (caminho == '/api/admin/settings/central') {
    return {
      'central': {'whatsapp': '5564999998888', 'pixKey': 'pix@fortalezamov.com.br', 'pixHolder': 'Evandro'},
      'minimumCents': 0,
      'blockWhenInsufficient': true,
    };
  }
  if (caminho == '/api/admin/drivers/$_motoristaId/wallet') {
    final recarga = metodo == 'POST';
    return {
      'balanceCents': recarga ? 9850 : 4850,
      'minimumCents': 0,
      'blocking': false,
      'blockEnabled': true,
      'status': 'ok',
      'transactions': [
        if (recarga)
          {'id': 't0', 'type': 'ADJUSTMENT', 'kind': 'CREDIT', 'amountCents': 5000, 'balanceAfterCents': 9850, 'description': 'Recarga PIX comprovante #1234', 'rideCode': null, 'createdAt': '2026-10-03T15:00:00.000Z'},
        {'id': 't1', 'type': 'COMMISSION', 'kind': 'DEBIT', 'amountCents': -150, 'balanceAfterCents': 4850, 'description': 'Comissão da corrida', 'rideCode': 'AB12CD', 'createdAt': '2026-10-03T14:00:00.000Z'},
        {'id': 't2', 'type': 'ADJUSTMENT', 'kind': 'CREDIT', 'amountCents': 5000, 'balanceAfterCents': 5000, 'description': 'Recarga via Pix', 'rideCode': null, 'createdAt': '2026-10-03T13:00:00.000Z'},
      ],
    };
  }
  if (caminho == '/api/admin/drivers/$_motoristaId/wallet/credit') {
    return _resposta('POST', '/api/admin/drivers/$_motoristaId/wallet', q);
  }
  // Carros do motorista (09/10/2026): o em uso e um carro novo para conferir.
  if (caminho == '/api/admin/drivers/$_motoristaId/vehicles' ||
      caminho == '/api/admin/vehicles/v2/review' ||
      caminho == '/api/admin/vehicles/v2/usar') {
    final aprovado = caminho.endsWith('/review');
    return [
      {'id': 'v1', 'plate': 'ABC1D23', 'brand': 'Chevrolet', 'model': 'Onix Plus', 'year': 2022, 'color': 'Prata', 'category': 'CARRO', 'isActive': true, 'situacao': 'EM_USO', 'motivo': null, 'fotoUrl': null, 'crlvUrl': null},
      {
        'id': 'v2', 'plate': 'XYZ9A88', 'brand': 'Fiat', 'model': 'Argo', 'year': 2024, 'color': 'Branco', 'category': 'CARRO', 'isActive': false,
        'situacao': aprovado ? 'GUARDADO' : 'PENDENTE', 'motivo': null, 'fotoUrl': '/arquivos/carro2', 'crlvUrl': '/arquivos/crlv2',
      },
    ];
  }
  if (caminho == '/api/admin/passengers/excluir') {
    _passageirosExcluidos.add(_passageiroId);
    return {
      'excluidos': 1,
      'itens': [
        {'id': _passageiroId, 'resultado': 'ANONIMIZADO', 'corridas': 14},
      ],
    };
  }
  return null;
}


/// Clube de Vantagens (05/11/2026): parceiros no servidor de mentira e os
/// pedidos que a Central mandou. [_clubeFora] = servidor fora do ar.
final List<Map<String, dynamic>> _clube = [];
final List<String> _pedidosDoClube = [];
bool _clubeFora = false;

Object? _clubeResposta(http.Request r) {
  final p = r.url.path.replaceFirst('/api/admin/clube', '');
  final corpo = r.body.isEmpty ? <String, dynamic>{} : jsonDecode(r.body) as Map<String, dynamic>;
  if (r.method != 'GET') _pedidosDoClube.add('${r.method} $p ${r.body}');
  if (p == '/categorias') return r.method == 'PUT' ? corpo['categorias'] : ['Alimentação', 'Oficina mecânica', 'Outros'];
  if (p == '/parceiros' && r.method == 'GET') return _clube;
  if (p == '/parceiros' && r.method == 'POST') {
    final novo = {...corpo, 'id': '9999999${_clube.length}-0000-4000-8000-000000000000', 'logoUrl': null, 'beneficios': <Object>[], 'cadastradoEm': '2026-11-05T15:00:00.000Z'};
    _clube.add(novo);
    return novo;
  }
  final m = RegExp(r'^/parceiros/([^/]+)(/.*)?$').firstMatch(p);
  if (m == null) return null;
  final i = _clube.indexWhere((c) => c['id'] == m.group(1));
  if (i < 0) return null;
  final resto = m.group(2) ?? '';
  if (resto == '' && r.method == 'PUT') _clube[i] = {..._clube[i], ...corpo};
  if (resto == '' && r.method == 'DELETE') {
    _clube.removeAt(i);
    return {'excluido': true};
  }
  if (resto == '/ativo') _clube[i] = {..._clube[i], 'ativo': corpo['ativo']};
  if (resto == '/beneficios' && r.method == 'POST') {
    _clube[i] = {
      ..._clube[i],
      'beneficios': [...(_clube[i]['beneficios'] as List), {...corpo, 'id': 'b${_pedidosDoClube.length}'}],
    };
  }
  return _clube[i];
}


const _idComercioA = 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa';
const _idComercioB = 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb';

Map<String, dynamic> _novoComercio(String id, String nome, String situacao, {String? motivo}) => {
      'id': id,
      'nomeFantasia': nome,
      'razaoSocial': null,
      'cnpj': '11222333000181',
      'responsavelNome': 'Ana Souza',
      'responsavelCpf': '***.982.***-**',
      'telefone': '+5564999998888',
      'email': 'loja@exemplo.com',
      'endereco': {
        'logradouro': 'Rua B',
        'numero': '20',
        'bairro': 'Centro',
        'cidade': 'Goiatuba',
        'uf': 'GO',
        'cep': '75600000',
        'porExtenso': 'Rua B, 20, Centro, Goiatuba/GO, CEP 75600-000',
        'temLocalizacao': true,
      },
      'situacao': situacao,
      'situacaoRotulo': situacao,
      'motivo': motivo,
      'decididoEm': null,
      'criadoEm': '2026-11-10T12:00:00.000Z',
      'praca': 'goiatuba',
    };

final Map<String, Map<String, dynamic>> _comerciosDeTeste = {};
final List<String> _pedidosDeComercio = [];

/// Chave geral do Comercio no servidor falso (nasce bloqueada).
bool _comercioLiberado = false;

void _zerarComercios() {
  _comerciosDeTeste
    ..clear()
    ..[_idComercioA] = _novoComercio(_idComercioA, 'Pizzaria Boa', 'AGUARDANDO')
    ..[_idComercioB] = _novoComercio(_idComercioB, 'Padaria Central', 'APROVADO');
  _pedidosDeComercio.clear();
  _comercioLiberado = false;
}

/// Passageiros que a Central mandou excluir.
final List<String> _passageirosExcluidos = [];

MockClient _servidor() => MockClient((http.Request r) async {
      if (r.url.path.startsWith('/api/admin/clube')) {
        if (_clubeFora) return http.Response('fora do ar', 503);
        final d = _clubeResposta(r);
        return http.Response(
          jsonEncode(d == null ? {'success': false, 'error': {'code': 'NOT_FOUND', 'message': 'Parceiro não encontrado.'}} : {'success': true, 'data': d}),
          d == null ? 404 : 200,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      }
      if (r.url.path == '/api/admin/drivers/excluir') {
        final ids = [for (final i in (jsonDecode(r.body)['ids'] as List<dynamic>)) '$i'];
        _pedidosDeExclusao.addAll(ids);
        return http.Response(
          jsonEncode({
            'success': true,
            'data': {
              'excluidos': ids.length,
              'itens': [for (final i in ids) {'id': i, 'resultado': 'APAGADO', 'corridas': 0}],
            },
          }),
          200,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      }
      if (r.url.path.startsWith('/api/admin/pracas/') && r.method == 'PATCH') {
        _pedidosDePracas.add(r.body);
      }
      if (r.url.path.startsWith('/api/admin/dados/') && r.method != 'GET') {
        _pedidosDeDados.add('${r.method} ${r.url.path} ${r.body}');
      }
      if (r.url.path == '/api/admin/comercios/config' && r.method == 'PUT') {
        final b = jsonDecode(r.body) as Map;
        _pedidosDeComercio.add('${r.method} ${r.url.path} ${r.body}');
        _comercioLiberado = b['ativo'] == true;
      }
      if (r.url.path.startsWith('/api/admin/comercios/') && r.url.path.endsWith('/decisao') && r.method == 'POST') {
        final id = r.url.path.split('/')[4];
        final b = jsonDecode(r.body) as Map;
        _pedidosDeComercio.add('${r.method} ${r.url.path} ${r.body}');
        final c = _comerciosDeTeste[id]!;
        final acao = '${b['acao']}';
        c['situacao'] = switch (acao) {
          'APROVAR' || 'REATIVAR' => 'APROVADO',
          'REJEITAR' => 'REJEITADO',
          _ => 'SUSPENSO',
        };
        c['motivo'] = b['motivo'];
        return http.Response(jsonEncode({'success': true, 'data': c}), 200, headers: {'content-type': 'application/json; charset=utf-8'});
      }
      if ((r.url.path == '/api/admin/entregas-config' && r.method == 'PUT') || r.url.path.endsWith('/liberar')) {
        _pedidosDeEntrega.add('${r.method} ${r.url.path} ${r.body}');
        if (r.method == 'PUT') {
          final b = jsonDecode(r.body) as Map;
          _entregaLigada = b['ligada'] == true;
          _entregaVeiculos = '${b['veiculos']}';
        }
      }
      if (r.url.path == '/api/admin/settings/aviso-saldo' && r.method == 'PUT') {
        _pedidosDeAviso.add(r.body);
        final c = (jsonDecode(r.body) as Map)['avisoCents'];
        _avisoSaldoCents = c is num ? c.toInt() : null;
      }
      if ((r.url.path.startsWith('/api/admin/tariffs') || r.url.path.endsWith('/category-review')) && r.method != 'GET') {
        _pedidosDeTarifa.add('${r.method} ${r.url.path} ${r.url.queryParameters['praca'] ?? '-'} ${r.body}');
      }
      if (r.url.path.startsWith('/api/admin/exclusoes/') && r.method != 'GET') {
        _atendimentosExclusao.add('${r.method} ${r.url.path}');
      }
      final dados = _resposta(r.method, r.url.path, r.url.queryParameters);
      if (dados == null) {
        return http.Response(
          jsonEncode({'success': false, 'error': {'code': 'NOT_FOUND', 'message': 'Rota de teste sem resposta: ${r.url.path}'}}),
          404,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      }
      return http.Response(
        jsonEncode({'success': true, 'data': dados}),
        200,
        headers: {'content-type': 'application/json; charset=utf-8'},
      );
    });

/// pequena: celular pequeno (360 x 640) com a letra do sistema 30% maior
/// (auditoria de 06/11/2026: nada pode estourar ou sumir).
Future<PainelState> _abrir(WidgetTester tester, Widget tela, {bool pequena = false}) async {
  tester.view.physicalSize = pequena ? const Size(1080, 1920) : const Size(1080, 2340);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);

  final painel = PainelState(PainelApi(ApiClient(client: _servidor())));
  await tester.pumpWidget(
    ChangeNotifierProvider<PainelState>.value(
      value: painel,
      child: MaterialApp(
        theme: CentralTheme.light,
        locale: const Locale('pt', 'BR'),
        supportedLocales: const [Locale('pt', 'BR')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        home: Scaffold(body: tela),
        builder: pequena
            ? (context, child) => MediaQuery(data: MediaQuery.of(context).copyWith(textScaler: const TextScaler.linear(1.3)), child: child!)
            : null,
      ),
    ),
  );
  await tester.runAsync(() => painel.atualizar());
  await tester.pumpAndSettle();
  return painel;
}

/// Item do menu lateral (13 abas: as de baixo so aparecem rolando o menu).
Finder _noMenu(String aba) => find.descendant(of: find.byType(Drawer), matching: find.text(aba));

Future<void> _mostrarNoMenu(WidgetTester tester, String aba) async {
  final lista = find.descendant(of: find.byType(Drawer), matching: find.byType(Scrollable)).first;
  for (final passo in const [Offset(0, -60), Offset(0, 60)]) {
    for (var i = 0; i < 40 && _noMenu(aba).evaluate().isEmpty; i++) {
      await tester.drag(lista, passo);
      await tester.pumpAndSettle();
    }
  }
  await tester.ensureVisible(_noMenu(aba));
  await tester.pumpAndSettle();
}

/// Espera as respostas do servidor de mentira chegarem e a tela redesenhar.
/// Rola a tela de cadastro do Clube (para baixo e para cima) ate o alvo aparecer.
Future<void> _rolarAte(WidgetTester tester, Finder alvo) async {
  final rolagem = find.descendant(of: find.byType(Scaffold).last, matching: find.byType(Scrollable)).first;
  for (final passo in const [Offset(0, -150), Offset(0, 150)]) {
    for (var i = 0; i < 30 && alvo.evaluate().isEmpty; i++) {
      await tester.drag(rolagem, passo);
      await tester.pumpAndSettle();
    }
  }
  await tester.ensureVisible(alvo);
  await tester.pumpAndSettle();
}

Future<void> _carregar(WidgetTester tester) async {
  for (var i = 0; i < 5; i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pumpAndSettle();
  }
}

/// Fotos das telas (Evandro, 09/10/2026: "dá uma polida no visual da
/// Central"). So rodam com --dart-define=FOTOS=true --update-goldens (esteira
/// "Fotos da Central"); no teste normal ficam de fora.
const bool _fotos = bool.fromEnvironment('FOTOS');

Future<void> _fontes() async {
  final inter = FontLoader('Inter');
  for (final peso in ['Regular', 'Medium', 'SemiBold', 'Bold']) {
    inter.addFont(rootBundle.load('assets/fonts/Inter-$peso.ttf'));
  }
  await inter.load();
  final icones = FontLoader('MaterialIcons')..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'));
  await icones.load();
}

Future<void> _foto(WidgetTester tester, String nome) async {
  await tester.pumpAndSettle();
  await expectLater(find.byType(MaterialApp).first, matchesGoldenFile('fotos/$nome.png'));
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({'ride.accessToken': 'token-de-teste'});
    mostrarRuasNoMapa = false;
    _comSos = true;
    _comPendente = false;
    _comFotoNova = false;
    _operador = false;
    _pedidosDeExclusao.clear();
  });

  // Evandro (08/10/2026): "se eu abrir em Goiatuba e a minha sobrinha cuidar
  // de Teutonia, como fica a Central?" — a mesma Central, so a cidade dela.
  testWidgets('Casca: operador de uma cidade ve so a cidade dele e sem as abas do dono', (tester) async {
    _comSos = false;
    _operador = true;
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final painel = PainelState(PainelApi(ApiClient(client: _servidor())));
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<CentralState>(
            create: (_) => CentralState(repository: CentralRepository(client: ApiClient(client: _servidor()))),
          ),
          ChangeNotifierProvider<PainelState>.value(value: painel),
        ],
        child: MaterialApp(
          theme: CentralTheme.light,
          locale: const Locale('pt', 'BR'),
          supportedLocales: const [Locale('pt', 'BR')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          home: const ShellScreen(),
        ),
      ),
    );
    await _carregar(tester);
    expect(painel.dono, isFalse);
    expect(find.text('TEUTÔNIA'), findsOneWidget);
    await tester.tap(find.byIcon(Icons.menu));
    await tester.pumpAndSettle();
    for (final aba in ['Visão Geral', 'Despacho', 'Motoristas', 'Financeiro', 'Carteiras / Recargas']) {
      expect(find.text(aba), findsWidgets, reason: 'aba $aba no menu do operador');
    }
    for (final aba in ['Tarifas', 'Cupons', 'Passageiros', 'Cidades e equipe', 'Limpeza de dados', 'Configurações']) {
      expect(find.text(aba), findsNothing, reason: 'aba $aba e so do dono');
    }
    await tester.pumpWidget(const SizedBox());
    await tester.pumpAndSettle();
  });

  testWidgets('Cidades e equipe: cidades, operador da cidade e nova cidade', (tester) async {
    await _abrir(tester, const CidadesEquipeTela());
    await _carregar(tester);
    expect(find.text('Goiatuba - GO'), findsOneWidget);
    expect(find.text('Teutônia - RS'), findsOneWidget);
    await tester.tap(find.text('Abrir cidade'));
    await tester.pumpAndSettle();
    expect(find.text('Abrir cidade nova'), findsOneWidget);
    await tester.tap(find.text('Abrir cidade').last);
    await tester.pumpAndSettle();
    expect(find.textContaining('Busque e toque na cidade'), findsOneWidget);
    await tester.tap(find.text('Voltar'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.text('Sobrinha do Evandro'), 200, scrollable: find.byType(Scrollable).first);
    expect(find.text('Sobrinha do Evandro'), findsOneWidget);
    expect(find.textContaining('Operador · Teutônia'), findsOneWidget);
  });

  testWidgets('Cidade: chave do código de embarque aparece ligada e pode ser desligada (celular pequeno)', (tester) async {
    await _abrir(tester, const CidadesEquipeTela(), pequena: true);
    await _carregar(tester);
    expect(find.textContaining('Código de embarque: ligado'), findsWidgets);
    await tester.tap(find.text('Goiatuba - GO'));
    await tester.pumpAndSettle();
    final chave = find.byKey(const ValueKey('chave-codigo-embarque'));
    expect(tester.widget<SwitchListTile>(chave).value, isTrue);
    // No celular pequeno a janela rola: leva o botao para a area visivel, como o dono faria.
    final botao = find.descendant(of: chave, matching: find.byType(Switch));
    await tester.ensureVisible(botao);
    await tester.pumpAndSettle();
    await tester.tap(botao);
    await tester.pumpAndSettle();
    expect(tester.widget<SwitchListTile>(chave).value, isFalse);
    expect(find.textContaining('Desligado: o motorista inicia sem código'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.tap(find.text('Voltar'));
    await tester.pumpAndSettle();
  });

  testWidgets('Cidade: distância para chamar motoristas é conferida e enviada (celular pequeno)', (tester) async {
    _pedidosDePracas.clear();
    await _abrir(tester, const CidadesEquipeTela(), pequena: true);
    await _carregar(tester);
    expect(find.textContaining('Chama motoristas até 10 km do embarque'), findsWidgets);
    await tester.tap(find.text('Goiatuba - GO'));
    await tester.pumpAndSettle();
    final campo = find.widgetWithText(TextField, 'Chamar motoristas até (km)');
    await tester.ensureVisible(campo);
    await tester.pumpAndSettle();
    for (final ruim in ['', '0', '0,1', '51', 'abc']) {
      await tester.enterText(campo, ruim);
      await tester.tap(find.text('Salvar'));
      await tester.pumpAndSettle();
      expect(find.text(erroDaDistancia), findsOneWidget, reason: ruim);
    }
    expect(_pedidosDePracas, isEmpty);
    await tester.enterText(campo, '1,5');
    await tester.tap(find.text('Salvar'));
    await _carregar(tester);
    expect(_pedidosDePracas.single, contains('"distanciaMaximaKm":1.5'));
    expect(tester.takeException(), isNull);
  });

  test('Distância para chamar: sem o campo vale 10 km; vírgula e ponto servem', () {
    expect(Praca.fromJson(const {'id': 'a'}).distanciaMaximaKm, 10);
    expect(Praca.fromJson(const {'id': 'a', 'distanciaMaximaKm': 1}).distanciaMaximaKm, 1);
    expect(kmDoTexto(' 1,5 '), 1.5);
    expect(kmDoTexto('0.3'), 0.3);
    expect(kmDoTexto('NaN'), isNull);
    expect(kmEmTexto(10), '10');
    expect(kmEmTexto(1.5), '1,5');
  });

  test('Cidade sem o campo (cadastro antigo) vale como ligada', () {
    expect(Praca.fromJson(const {'id': 'a', 'nome': 'A'}).exigirCodigoEmbarque, isTrue);
    expect(Praca.fromJson(const {'id': 'a', 'exigirCodigoEmbarque': false}).exigirCodigoEmbarque, isFalse);
  });

  // Etapa 7 (Evandro, 29/10/2026): "Itumbiara: conferir a rolagem" — com as
  // 6 cidades, a ultima (Itumbiara) aparece e da para escolher no celular.
  testWidgets('Novo operador: com 6 cidades, Itumbiara (a ultima) aparece e e escolhida', (tester) async {
    final extras = [
      {'id': 'bom-jesus-de-goias-go', 'nome': 'Bom Jesus de Goiás', 'uf': 'GO', 'latitude': -18.2, 'longitude': -49.74, 'raioKm': 30, 'ativa': true, 'whatsapp': null},
      {'id': 'buriti-alegre-go', 'nome': 'Buriti Alegre', 'uf': 'GO', 'latitude': -18.14, 'longitude': -49.04, 'raioKm': 30, 'ativa': true, 'whatsapp': null},
      {'id': 'joviania-go', 'nome': 'Joviânia', 'uf': 'GO', 'latitude': -17.8, 'longitude': -49.6, 'raioKm': 30, 'ativa': true, 'whatsapp': null},
      {'id': 'itumbiara-go', 'nome': 'Itumbiara', 'uf': 'GO', 'latitude': -18.42, 'longitude': -49.22, 'raioKm': 40, 'ativa': true, 'whatsapp': null},
    ];
    _pracasTeste.addAll(extras);
    addTearDown(() => _pracasTeste.removeRange(2, _pracasTeste.length));
    await _abrir(tester, const CidadesEquipeTela());
    await _carregar(tester);
    // Com 6 cidades, o botao "Operador" fica mais para baixo na lista.
    await tester.scrollUntilVisible(find.text('Operador'), 200, scrollable: find.byType(Scrollable).first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Operador'));
    await tester.pumpAndSettle();
    expect(find.text('Operador de uma cidade'), findsOneWidget);
    // A lista de cidades da tela (atras da janela) tambem tem "Itumbiara - GO":
    // procura so dentro da janela.
    final dialogo = find.byType(AlertDialog);
    final rolagem = find.descendant(of: dialogo, matching: find.byType(Scrollable));
    final itumbiara = find.descendant(of: dialogo, matching: find.widgetWithText(ChoiceChip, 'Itumbiara - GO'));
    await tester.scrollUntilVisible(itumbiara, 80, scrollable: rolagem.first);
    await tester.tap(itumbiara);
    await tester.pumpAndSettle();
    expect(tester.widget<ChoiceChip>(itumbiara).selected, isTrue);
  });

  testWidgets('Limpeza de dados: resumo, apagar teste com confirmacao e contas', (tester) async {
    await _abrir(tester, const LimpezaTela());
    await _carregar(tester);
    expect(find.text('Apagar dados de teste (120)'), findsOneWidget);
    expect(find.text('Zerar a operação (começar do zero)'), findsOneWidget);
    expect(find.text('TESTE'), findsOneWidget);
    await tester.tap(find.text('Apagar dados de teste (120)'));
    await tester.pumpAndSettle();
    expect(find.text('Apagar os dados de teste?'), findsOneWidget);
    await tester.tap(find.text('Voltar'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.text('Motorista Teste Automatico'), 200, scrollable: find.byType(Scrollable).first);
    await tester.ensureVisible(find.text('Motorista Teste Automatico'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Motorista Teste Automatico'));
    await tester.pumpAndSettle();
    expect(find.text('Apagar 1 conta(s) marcada(s)'), findsOneWidget);
  });

  testWidgets('Visao Geral: indicadores em cima do mapa e toque no carro', (tester) async {
    var abriuDespacho = false;
    await _abrir(tester, VisaoGeral(abrirDespacho: () => abriuDespacho = true));
    await _carregar(tester);
    expect(find.text('Corridas ativas'), findsOneWidget);
    expect(find.text('3'), findsOneWidget);
    expect(find.text('12 / 4'), findsOneWidget);
    // Evandro (09/10/2026): o cartao mostra o ganho da Central (comissao +
    // mensalidades), nao o total das corridas dos motoristas.
    expect(find.text('Ganho da Central hoje'), findsOneWidget);
    expect(find.textContaining('396,90'), findsOneWidget);
    expect(find.textContaining('1.234,56'), findsNothing);
    await tester.tap(find.text('Ganho da Central hoje'));
    await tester.pumpAndSettle();
    expect(find.textContaining('1.234,56'), findsOneWidget);
    expect(find.textContaining('mensalidades R\$'), findsOneWidget);
    expect(find.text('Parte dos motoristas'), findsOneWidget);
    Navigator.of(tester.element(find.byType(BottomSheet).last)).pop();
    await tester.pumpAndSettle();
    // Online (verde) e offline (cinza, na ultima posicao).
    expect(find.byIcon(Icons.local_taxi), findsNWidgets(2));
    expect(find.byIcon(Icons.sos), findsNothing);
    expect(find.text('Offline (última posição)'), findsOneWidget);

    await tester.tap(find.byIcon(Icons.local_taxi).first);
    await tester.pumpAndSettle();
    expect(find.text('Joao Batista da Silva'), findsOneWidget);
    expect(find.text('Livre'), findsWidgets);
    Navigator.of(tester.element(find.byType(BottomSheet).last)).pop();
    await tester.pumpAndSettle();

    await tester.tap(find.byIcon(Icons.local_taxi).last);
    await tester.pumpAndSettle();
    expect(find.text('Carla Offline'), findsOneWidget);
    expect(find.textContaining('Offline · visto há 7 min'), findsOneWidget);
    Navigator.of(tester.element(find.byType(BottomSheet).last)).pop();
    await tester.pumpAndSettle();

    await tester.tap(find.byIcon(Icons.person_pin_circle));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Abrir no Despacho'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Abrir no Despacho'));
    await tester.pumpAndSettle();
    expect(abriuDespacho, isTrue);
  });

  testWidgets('Despacho: fila, em andamento, escolher motorista e corrida manual', (tester) async {
    await _abrir(tester, const Despacho());
    expect(find.textContaining('Na fila (2)'), findsOneWidget);
    await tester.scrollUntilVisible(find.textContaining('Agendada para'), 300, scrollable: find.byType(Scrollable).at(1));
    expect(find.textContaining('Agendada para'), findsOneWidget);
    expect(find.text('Enviar para motorista'), findsWidgets);

    await tester.tap(find.text('Enviar para motorista').hitTestable().first);
    await _carregar(tester);
    expect(find.text('Enviar para qual motorista?'), findsOneWidget);
    expect(find.text('Joao Batista da Silva'), findsOneWidget);
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();

    await tester.tap(find.textContaining('Em andamento'));
    await tester.pumpAndSettle();
    expect(find.text('Trocar motorista'), findsOneWidget);

    await tester.tap(find.text('Criar corrida manual'));
    await _carregar(tester);
    expect(find.text('Nome do passageiro'), findsOneWidget);
    await tester.ensureVisible(find.text('Criar corrida'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Criar corrida'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Falta:'), findsOneWidget);
  });

  testWidgets('Motoristas: lista, detalhe com documento, financeiro e carteira', (tester) async {
    await _abrir(tester, const Motoristas());
    await _carregar(tester);
    expect(find.text('Joao Batista da Silva Pereira Junior'), findsOneWidget);
    expect(find.textContaining('para conferir'), findsOneWidget);

    await tester.ensureVisible(find.text('Bloqueados'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Bloqueados'));
    await _carregar(tester);
    expect(find.text('Joao Batista da Silva Pereira Junior'), findsOneWidget);

    await tester.tap(find.text('Joao Batista da Silva Pereira Junior'));
    await _carregar(tester);
    // Sem foto de perfil: aviso e o botao da camera para por a foto.
    expect(find.textContaining('Sem foto de perfil'), findsOneWidget);
    expect(find.bySemanticsLabel('Pôr foto'), findsOneWidget);
    await tester.scrollUntilVisible(find.text('CNH (frente)'), 300, scrollable: find.byType(Scrollable).first);
    expect(find.text('CNH (frente)'), findsOneWidget);
    // A foto nova do motorista aprovado aparece como troca para conferir.
    expect(find.text('Foto do motorista', skipOffstage: false), findsOneWidget);
    expect(find.textContaining('Troca para conferir', skipOffstage: false), findsOneWidget);
    expect(find.text('Rejeitar', skipOffstage: false), findsNWidgets(2));
    // Carros: o em uso e o carro novo para a Central conferir.
    await tester.scrollUntilVisible(find.text('Cadastrar outro carro'), 300, scrollable: find.byType(Scrollable).first);
    // (11/11/2026) Com o botao "Recuperar acesso" o cadastro ficou mais alto
    // e a lista de carros so carrega quando aparece: espera carregar.
    await _carregar(tester);
    expect(find.text('Em uso', skipOffstage: false), findsOneWidget);
    expect(find.text('Carro novo para conferir', skipOffstage: false), findsOneWidget);
    expect(find.text('Aprovar carro', skipOffstage: false), findsOneWidget);
    await tester.ensureVisible(find.text('Aprovar carro'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Aprovar carro'));
    await _carregar(tester);
    expect(find.text('Carro novo para conferir'), findsNothing);
    expect(find.text('Usar este carro', skipOffstage: false), findsOneWidget);
    await tester.scrollUntilVisible(find.text('Mensalidade (sem comissão)'), 300, scrollable: find.byType(Scrollable).first);
    expect(find.text('Modelo financeiro'), findsOneWidget);
    await tester.scrollUntilVisible(find.text('Carteira pré-paga'), 300, scrollable: find.byType(Scrollable).first);
    expect(find.textContaining('R\$'), findsWidgets);
    await tester.scrollUntilVisible(find.text('Bloquear'), 300, scrollable: find.byType(Scrollable).first);
    expect(find.text('Aprovar'), findsWidgets);
  });

  // Evandro (08/10/2026): "tem que ter a opcao de excluir os motoristas que
  // eu quiser" (a lista estava cheia de cadastros de teste).
  testWidgets('Motoristas: selecionar e excluir varios', (tester) async {
    await _abrir(tester, const Motoristas());
    await _carregar(tester);
    await tester.tap(find.text('Selecionar para excluir'));
    await tester.pumpAndSettle();
    expect(find.text('Toque nos motoristas que quer excluir.'), findsOneWidget);
    expect(find.byType(Checkbox), findsOneWidget);

    await tester.tap(find.text('Joao Batista da Silva Pereira Junior'));
    await tester.pumpAndSettle();
    expect(find.text('1 selecionado(s)'), findsOneWidget);
    await tester.tap(find.text('Excluir (1)'));
    await tester.pumpAndSettle();
    expect(find.text('Excluir 1 motorista?'), findsOneWidget);
    expect(find.textContaining('Não dá para desfazer'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'Excluir'));
    await _carregar(tester);

    expect(_pedidosDeExclusao, [_motoristaId]);
    expect(find.textContaining('1 motorista excluído'), findsOneWidget);
    expect(find.text('Selecionar para excluir'), findsOneWidget);
  });

  testWidgets('Motoristas: excluir pelo cadastro do motorista', (tester) async {
    await _abrir(tester, const Motoristas());
    await _carregar(tester);
    await tester.tap(find.text('Joao Batista da Silva Pereira Junior'));
    await _carregar(tester);
    await tester.scrollUntilVisible(find.text('Excluir motorista'), 300, scrollable: find.byType(Scrollable).first);
    await tester.ensureVisible(find.text('Excluir motorista'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Excluir motorista'));
    await tester.pumpAndSettle();
    expect(find.text('Excluir Joao Batista da Silva Pereira Junior?'), findsOneWidget);
    expect(find.textContaining('Saldo na carteira'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'Excluir'));
    await _carregar(tester);
    expect(_pedidosDeExclusao, [_motoristaId]);
    // Saiu do cadastro e voltou para a lista.
    expect(find.text('Excluir motorista'), findsNothing);
    expect(find.text('Selecionar para excluir'), findsOneWidget);
  });

  testWidgets('Passageiros: busca, bloqueado e historico', (tester) async {
    await _abrir(tester, const Passageiros());
    await _carregar(tester);
    expect(find.text('Maria Aparecida dos Santos Oliveira'), findsOneWidget);
    expect(find.textContaining('Calote'), findsOneWidget);

    await tester.tap(find.text('Maria Aparecida dos Santos Oliveira'));
    await _carregar(tester);
    expect(find.text('Histórico de bloqueios'), findsOneWidget);
    expect(find.textContaining('Bloqueado em'), findsOneWidget);
    expect(find.text('Desbloquear'), findsOneWidget);
    expect(find.text('Excluir passageiro', skipOffstage: false), findsOneWidget);
  });

  // Evandro (09/10/2026): excluir passageiros de teste ou que nao usam mais.
  testWidgets('Passageiros: selecionar e excluir com confirmacao', (tester) async {
    _passageirosExcluidos.clear();
    await _abrir(tester, const Passageiros());
    await _carregar(tester);
    await tester.tap(find.text('Selecionar para excluir'));
    await tester.pumpAndSettle();
    expect(find.text('Toque nos passageiros que quer excluir.'), findsOneWidget);
    await tester.tap(find.text('Maria Aparecida dos Santos Oliveira'));
    await tester.pumpAndSettle();
    expect(find.text('1 selecionado(s)'), findsOneWidget);
    await tester.tap(find.text('Excluir (1)'));
    await tester.pumpAndSettle();
    expect(find.text('Excluir 1 passageiro?'), findsOneWidget);
    expect(find.textContaining('as corridas continuam no financeiro'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'Excluir'));
    await _carregar(tester);
    expect(_passageirosExcluidos, [_passageiroId]);
    expect(find.textContaining('1 passageiro excluído'), findsOneWidget);
    expect(find.text('Selecionar para excluir'), findsOneWidget);
  });

  testWidgets('Tarifas: categorias, noturna, nova categoria e multiplicador', (tester) async {
    await _abrir(tester, const TarifasTela());
    await _carregar(tester);
    expect(find.text('Carro'), findsWidgets);
    expect(find.text('Moto (desligada)'), findsOneWidget);

    await tester.tap(find.text('Moto (desligada)'));
    await tester.pumpAndSettle();
    // A tela ficou mais longa (figura, descricao, lugares): rola ate a bandeira.
    await tester.ensureVisible(find.text('Noturna'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Noturna'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.text('Nova categoria'), -300, scrollable: find.byType(Scrollable).first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Nova categoria'));
    await tester.pumpAndSettle();
    expect(find.text('Criar categoria', skipOffstage: false), findsOneWidget);

    await tester.scrollUntilVisible(find.text('Rodoviaria · 1.5x'), 300, scrollable: find.byType(Scrollable).first);
    expect(find.text('Rodoviaria · 1.5x'), findsOneWidget);
    expect(find.text('Multiplicador dinâmico'), findsOneWidget);
  });

  // Clube de Vantagens (05/11/2026): lista vazia, cadastro, edicao,
  // desativacao, beneficio, exclusao, erro de conexao e operador so consulta.
  testWidgets('Clube de Vantagens: cadastra, edita, desativa e exclui parceiro', (tester) async {
    _clube.clear();
    _pedidosDoClube.clear();
    _clubeFora = false;
    await _abrir(tester, const ClubeTela());
    await _carregar(tester);
    expect(find.textContaining('Nenhum parceiro cadastrado ainda'), findsOneWidget);

    // Cadastro: sem os obrigatorios o servidor nem e chamado.
    await tester.tap(find.text('Novo parceiro'));
    await _carregar(tester);
    await tester.tap(find.byKey(const ValueKey('clube-salvar')));
    await _carregar(tester);
    expect(find.text('Informe o nome comercial.'), findsOneWidget);
    expect(_pedidosDoClube, isEmpty);

    await _rolarAte(tester, find.byKey(const ValueKey('clube-nome')));
    await tester.enterText(find.byKey(const ValueKey('clube-nome')), 'Parceiro de Teste');
    await tester.tap(find.byKey(const ValueKey('clube-categoria')));
    await _carregar(tester);
    await tester.tap(find.text('Oficina mecânica').last);
    await _carregar(tester);
    await _rolarAte(tester, find.byKey(const ValueKey('clube-endereco')));
    await tester.enterText(find.byKey(const ValueKey('clube-endereco')), 'Rua de Teste, 100 - Centro');
    await _rolarAte(tester, find.byKey(const ValueKey('clube-whatsapp')));
    await tester.enterText(find.byKey(const ValueKey('clube-whatsapp')), '(85) 99999-0000');
    await _rolarAte(tester, find.byKey(const ValueKey('clube-vantagens')));
    await tester.enterText(find.byKey(const ValueKey('clube-vantagens')), 'Condição especial combinada com o parceiro');
    await tester.tap(find.byKey(const ValueKey('clube-salvar')));
    await _carregar(tester);
    final criado = _pedidosDoClube.singleWhere((x) => x.startsWith('POST /parceiros '));
    expect(criado, contains('"categoria":"Oficina mecânica"'));
    expect(criado, contains('"whatsapp":"85999990000"'));
    expect(criado, contains('"ativo":true'));
    await _rolarAte(tester, find.text('Benefícios'));
    expect(find.text('Benefícios'), findsOneWidget);

    // Beneficio com condicao livre (sem percentual no codigo).
    await _rolarAte(tester, find.text('Novo benefício'));
    await tester.tap(find.text('Novo benefício'));
    await _carregar(tester);
    await tester.enterText(find.byKey(const ValueKey('beneficio-titulo')), 'Benefício de teste');
    await tester.tap(find.widgetWithText(FilledButton, 'Salvar'));
    await _carregar(tester);
    expect(_pedidosDoClube.where((x) => x.contains('/beneficios ')), hasLength(1));
    expect(find.text('Benefício de teste'), findsOneWidget);

    // Volta para a lista (botao voltar do celular): o parceiro aparece ativo.
    Navigator.of(tester.element(find.byType(AppBar).last)).pop();
    await tester.pumpAndSettle();
    await _carregar(tester);
    expect(find.text('Parceiro de Teste'), findsOneWidget);
    expect(find.text('Ativos (1)'), findsOneWidget);

    // Desativar pela chave da lista.
    await tester.tap(find.byType(Switch).first);
    await _carregar(tester);
    expect(_pedidosDoClube.last, contains('PATCH /parceiros/'));
    expect(_pedidosDoClube.last, contains('"ativo":false'));
    expect(find.text('Inativos (1)'), findsOneWidget);

    // Editar o nome.
    await tester.tap(find.text('Parceiro de Teste'));
    await _carregar(tester);
    await _rolarAte(tester, find.byKey(const ValueKey('clube-nome')));
    await tester.enterText(find.byKey(const ValueKey('clube-nome')), 'Parceiro Editado');
    await tester.tap(find.byKey(const ValueKey('clube-salvar')));
    await _carregar(tester);
    expect(_pedidosDoClube.last, startsWith('PUT /parceiros/'));
    expect(find.text('Parceiro Editado'), findsOneWidget);

    // Excluir pede confirmacao.
    await tester.tap(find.text('Parceiro Editado'));
    await _carregar(tester);
    await tester.tap(find.byTooltip('Excluir parceiro'));
    await _carregar(tester);
    expect(find.textContaining('desative em vez de excluir'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'Excluir'));
    await _carregar(tester);
    expect(_pedidosDoClube.last, startsWith('DELETE /parceiros/'));
    expect(find.textContaining('Nenhum parceiro cadastrado ainda'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Clube de Vantagens: sem conexao mostra o erro e tenta de novo; operador so consulta', (tester) async {
    _clube
      ..clear()
      ..add({
        'id': '88888888-0000-4000-8000-000000000000', 'nome': 'Parceiro de Teste', 'categoria': 'Outros', 'descricao': '', 'endereco': 'Rua de Teste, 1',
        'telefone': null, 'whatsapp': null, 'horario': '', 'vantagens': 'Condição de teste', 'condicoes': '', 'logoUrl': null, 'ativo': true,
        'cadastradoEm': '2026-11-05T15:00:00.000Z', 'beneficios': <Object>[],
      });
    _clubeFora = true;
    _operador = true;
    final painel = await _abrir(tester, const ClubeTela());
    await tester.runAsync(() => painel.carregarEu());
    await _carregar(tester);
    expect(painel.dono, isFalse);
    expect(find.textContaining('Não foi possível carregar o clube'), findsOneWidget);
    _clubeFora = false;
    await tester.tap(find.text('Tentar de novo'));
    await _carregar(tester);
    expect(find.text('Parceiro de Teste'), findsOneWidget);
    // Operador: sem "Novo parceiro" e a chave fica travada.
    expect(find.text('Novo parceiro'), findsNothing);
    expect(tester.widget<Switch>(find.byType(Switch)).onChanged, isNull);
    await tester.tap(find.text('Parceiro de Teste'));
    await _carregar(tester);
    await _rolarAte(tester, find.text('Só o dono cadastra ou altera parceiros.'));
    expect(find.text('Só o dono cadastra ou altera parceiros.'), findsOneWidget);
    expect(find.byKey(const ValueKey('clube-salvar'), skipOffstage: false), findsNothing);
    expect(tester.takeException(), isNull);
  });

  // Auditoria (06/11/2026): celular pequeno e letra grande nas telas da Central.
  for (final caso in <(String, Widget)>[
    ('despacho', const Despacho()),
    ('motoristas', const Motoristas()),
    ('passageiros', const Passageiros()),
    ('categorias', const CategoriasTela()),
    ('tarifas', const TarifasTela()),
    ('financeiro', const Financeiro()),
    ('alertas', const Alertas()),
    ('cupons', const CuponsTela()),
    ('clube', const ClubeTela()),
    ('carteiras', const CarteirasTela()),
    ('entregas', const EntregasTela()),
    ('comercios', const ComerciosTela()),
    ('cidades e equipe', const CidadesEquipeTela()),
  ]) {
    testWidgets('Tela pequena e letra grande: ${caso.$1} sem estourar', (tester) async {
      _clube.clear();
      _clubeFora = false;
      // Guarda o erro inteiro (com o widget e a linha do codigo) para o relatorio.
      final erros = <String>[];
      final antes = FlutterError.onError;
      FlutterError.onError = (d) => erros.add(d.toString());
      await _abrir(tester, caso.$2, pequena: true);
      FlutterError.onError = antes;
      expect(erros, isEmpty, reason: erros.join('\n----\n'));
      await tester.pumpWidget(const SizedBox());
    });
  }

  testWidgets('Categorias (05/11/2026): liga e desliga na cidade, sem abrir Tarifas', (tester) async {
    _pedidosDeTarifa.clear();
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final painel = PainelState(PainelApi(ApiClient(client: _servidor())))..api.praca = 'goiatuba';
    await tester.pumpWidget(
      ChangeNotifierProvider<PainelState>.value(
        value: painel,
        child: MaterialApp(
          theme: CentralTheme.light,
          locale: const Locale('pt', 'BR'),
          supportedLocales: const [Locale('pt', 'BR')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          home: const Scaffold(body: CategoriasTela()),
        ),
      ),
    );
    await _carregar(tester);
    expect(find.text('Popular'), findsOneWidget);
    expect(find.text('Conforto'), findsOneWidget);
    expect(find.textContaining('aparece para o passageiro'), findsWidgets);
    await tester.tap(find.byKey(const ValueKey('categoria-CONFORTO')));
    await _carregar(tester);
    final pedido = _pedidosDeTarifa.singleWhere((p) => p.startsWith('PUT /api/admin/tariffs/categoria/CONFORTO goiatuba '));
    expect(pedido, contains('"ativa":false'));
    expect(pedido, contains('"versao":"2026-10-30T03:00:00.000Z"'));
    expect(tester.takeException(), isNull);
  });

  testWidgets('Tarifas por cidade: Conforto ligado so em Goiatuba, voltar ao padrao', (tester) async {
    _pedidosDeTarifa.clear();
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final painel = PainelState(PainelApi(ApiClient(client: _servidor())))..api.praca = 'goiatuba';
    await tester.pumpWidget(
      ChangeNotifierProvider<PainelState>.value(
        value: painel,
        child: MaterialApp(
          theme: CentralTheme.light,
          locale: const Locale('pt', 'BR'),
          supportedLocales: const [Locale('pt', 'BR')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          home: const Scaffold(body: TarifasTela()),
        ),
      ),
    );
    await _carregar(tester);
    expect(find.textContaining('O que você salvar aqui vale só nesta cidade'), findsOneWidget);
    // 30/10/2026: categoria nova tambem com a cidade escolhida.
    expect(find.text('Nova categoria nesta cidade'), findsOneWidget);
    await tester.tap(find.text('Conforto'));
    await tester.pumpAndSettle();
    expect(find.text('Esta cidade tem valores próprios para Conforto.'), findsOneWidget);
    await tester.ensureVisible(find.text('Salvar Conforto nesta cidade'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Salvar Conforto nesta cidade'));
    await tester.pumpAndSettle();
    expect(find.text('Confira antes de salvar'), findsOneWidget);
    expect(find.text('Nenhum valor mudou.'), findsOneWidget);
    expect(_pedidosDeTarifa.where((p) => p.startsWith('PUT ')), isEmpty, reason: 'nada vai sem confirmar');
    await tester.tap(find.text('Confirmar'));
    await _carregar(tester);
    expect(_pedidosDeTarifa.where((p) => p.startsWith('PUT /api/admin/tariffs/categoria/CONFORTO goiatuba ')), hasLength(1));
    expect(_pedidosDeTarifa.last, contains('"multiplicador":1.1'));
    expect(_pedidosDeTarifa.last, contains('"versao":"2026-10-30T03:00:00.000Z"'), reason: 'manda quando leu (nao grava por cima)');
    expect(_pedidosDeTarifa.last, isNot(contains('"icone"')), reason: 'figura e texto mudam so no padrao');
    await tester.ensureVisible(find.text('Voltar ao padrão nesta cidade'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Voltar ao padrão nesta cidade'));
    await tester.pumpAndSettle();
    expect(find.text('Voltar ao padrão?'), findsOneWidget);
    await tester.tap(find.text('Cancelar'));
    await _carregar(tester);
    expect(_pedidosDeTarifa.where((p) => p.startsWith('DELETE ')), isEmpty);
    await tester.tap(find.text('Voltar ao padrão nesta cidade'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Confirmar'));
    await _carregar(tester);
    expect(_pedidosDeTarifa.last, startsWith('DELETE /api/admin/tariffs/categoria/CONFORTO goiatuba'));
    expect(find.text('Voltar ao padrão nesta cidade'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Tarifas: preco novo aparece antes -> depois; cancelar nao grava; toque repetido grava uma vez', (tester) async {
    _pedidosDeTarifa.clear();
    await _abrir(tester, const TarifasTela());
    await _carregar(tester);
    final porKm = find.widgetWithText(TextField, 'Valor por km (R\$)');
    await _rolarAte(tester, porKm);
    final antes = tester.widget<TextField>(porKm).controller!.text;
    await tester.enterText(porKm, '2575');
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(porKm).controller!.text, '25,75');
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pumpAndSettle();

    final salvar = find.textContaining(RegExp(r'^Salvar (Carro|Popular)'));
    await _rolarAte(tester, salvar);
    await tester.tap(salvar);
    await tester.tap(salvar, warnIfMissed: false);
    await tester.pumpAndSettle();
    expect(find.text('Confira antes de salvar'), findsOneWidget);
    final linha = 'Diurna · por km: ${reais((double.parse(antes.replaceAll('.', '').replaceAll(',', '.')) * 100).round())} → ${reais(2575)}';
    expect(find.text(linha), findsOneWidget);
    expect(find.textContaining('bandeirada:'), findsNothing, reason: 'so o que mudou');
    await tester.tap(find.text('Cancelar'));
    await _carregar(tester);
    expect(_pedidosDeTarifa.where((p) => p.startsWith('PUT ')), isEmpty);
    expect(find.text('Confira antes de salvar'), findsNothing);

    await tester.tap(salvar);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Confirmar'));
    await _carregar(tester);
    final gravados = _pedidosDeTarifa.where((p) => p.startsWith('PUT /api/admin/tariffs/categoria/CARRO ')).toList();
    expect(gravados, hasLength(1));
    expect(gravados.first, contains('"perKmCents":2575'));
    // Depois de salvar, o campo mostra o que o servidor devolveu.
    await _rolarAte(tester, porKm);
    expect(tester.widget<TextField>(porKm).controller!.text, antes);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Tarifas: forma de cobrar e multiplicador pedem confirmacao', (tester) async {
    _pedidosDeTarifa.clear();
    await _abrir(tester, const TarifasTela());
    await _carregar(tester);
    await tester.tap(find.text('Preço fechado'));
    await tester.pumpAndSettle();
    expect(find.text('Mudar a forma de cobrar?'), findsOneWidget);
    expect(find.text('Taxímetro → Preço fechado'), findsOneWidget);
    await tester.tap(find.text('Cancelar'));
    await _carregar(tester);
    expect(_pedidosDeTarifa.where((p) => p.contains('cobranca')), isEmpty);
    await tester.tap(find.text('Preço fechado'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Confirmar'));
    await _carregar(tester);
    expect(_pedidosDeTarifa.where((p) => p.startsWith('PUT /api/admin/tariffs/cobranca ')), hasLength(1));
    // O aviso de "salvo" fica por cima do rodape: espera ele sair.
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();

    final salvar = find.text('Salvar multiplicador');
    await tester.scrollUntilVisible(salvar, 300, scrollable: find.byType(Scrollable).first);
    await tester.ensureVisible(salvar);
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.delete_outline));
    await tester.pumpAndSettle();
    await tester.ensureVisible(salvar);
    await tester.pumpAndSettle();
    await tester.tap(salvar);
    await tester.pumpAndSettle();
    expect(find.text('Zona retirada: Rodoviaria (1,5x, raio 0,8 km)'), findsOneWidget);
    await tester.tap(find.text('Cancelar'));
    await _carregar(tester);
    expect(_pedidosDeTarifa.where((p) => p.contains('multiplicador ')), isEmpty);
    await tester.tap(salvar);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Confirmar'));
    await _carregar(tester);
    expect(_pedidosDeTarifa.where((p) => p.startsWith('PUT /api/admin/tariffs/multiplicador ')), hasLength(1));
    expect(tester.takeException(), isNull);
  });

  testWidgets('Tarifas por cidade: criar categoria nova so nesta cidade', (tester) async {
    _pedidosDeTarifa.clear();
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final painel = PainelState(PainelApi(ApiClient(client: _servidor())))..api.praca = 'goiatuba';
    await tester.pumpWidget(
      ChangeNotifierProvider<PainelState>.value(
        value: painel,
        child: MaterialApp(
          theme: CentralTheme.light,
          locale: const Locale('pt', 'BR'),
          supportedLocales: const [Locale('pt', 'BR')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          home: const Scaffold(body: TarifasTela()),
        ),
      ),
    );
    await _carregar(tester);
    await tester.ensureVisible(find.text('Nova categoria nesta cidade'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Nova categoria nesta cidade'));
    await tester.pumpAndSettle();
    expect(find.textContaining('ligada só nesta cidade'), findsOneWidget);
    await tester.enterText(find.byType(TextFormField).first, 'Executivo');
    // Fecha o teclado: com o campo em foco, a lista volta a mostrar o campo.
    await tester.pumpAndSettle();
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Criar categoria'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Criar categoria'));
    await tester.pumpAndSettle();
    expect(find.text('Nome: Executivo'), findsOneWidget);
    await tester.tap(find.text('Confirmar'));
    await _carregar(tester);
    final pedido = _pedidosDeTarifa.where((p) => p.startsWith('PUT /api/admin/tariffs/categoria/NOVA goiatuba ')).toList();
    expect(pedido, hasLength(1));
    expect(pedido.first, contains('"nome":"Executivo"'));
    expect(pedido.first, contains('"icone"'), reason: 'categoria nova leva figura, texto e lugares');
    expect(tester.takeException(), isNull);
  });

  testWidgets('Pedidos de categoria: aprovar e recusar com motivo', (tester) async {
    _pedidosDeTarifa.clear();
    await _abrir(tester, PedidosDeCategoriaScreen(api: PainelApi(ApiClient(client: _servidor()))));
    await _carregar(tester);
    expect(find.text('Joao Batista'), findsOneWidget);
    // Nomes pelas tarifas (CARRO = "Carro" no teste); sem a categoria na
    // lista, o codigo vira nome (CONFORTO -> Conforto).
    expect(find.text('Carro'), findsOneWidget);
    expect(find.text('Conforto'), findsOneWidget);
    await tester.tap(find.text('Aprovar categoria'));
    await _carregar(tester);
    expect(_pedidosDeTarifa.last, 'PATCH /api/admin/vehicles/car9/category-review - {"aprovar":true}');
    await tester.tap(find.text('Recusar'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, 'Carro sem ar-condicionado');
    await tester.tap(find.widgetWithText(FilledButton, 'Recusar'));
    await _carregar(tester);
    expect(_pedidosDeTarifa.last, contains('"motivo":"Carro sem ar-condicionado"'));
  });

  testWidgets('Financeiro: saques e receitas', (tester) async {
    await _abrir(tester, const Financeiro());
    await _carregar(tester);
    expect(find.text('Já fiz o PIX'), findsOneWidget);
    expect(find.text('Recusado'), findsOneWidget);

    await tester.tap(find.text('Já fiz o PIX'));
    await tester.pumpAndSettle();
    expect(find.text('Confirmar saque'), findsOneWidget);
    await tester.tap(find.text('Ainda não'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Receitas'));
    await _carregar(tester);
    expect(find.textContaining('Pago em dinheiro'), findsOneWidget);
    expect(find.text('Dinheiro'), findsOneWidget);
    await tester.tap(find.text('30 dias'));
    await _carregar(tester);
    expect(find.textContaining('Comissão da Central'), findsOneWidget);
    expect(find.textContaining('224,00'), findsOneWidget);
    expect(find.text('Mensalidades cobradas'), findsOneWidget);
  });

  testWidgets('Alertas: SOS aberto, janela fixa e encerrados', (tester) async {
    await _abrir(tester, const Alertas());
    await _carregar(tester);
    expect(find.textContaining('Abertos agora (1)'), findsOneWidget);
    expect(find.text('Falso alarme'), findsOneWidget);

    await tester.tap(find.textContaining('Passageiro: Maria'));
    await _carregar(tester);
    expect(find.text('190 Polícia'), findsOneWidget);
    expect(find.text('Silenciar'), findsOneWidget);
    expect(find.text('Contatos de emergência'), findsOneWidget);
  });

  testWidgets('SOS sem localizacao: a Central avisa e nao mostra mapa inventado', (tester) async {
    await _abrir(tester, const Alertas());
    await _carregar(tester);
    expect(find.textContaining('SEM localização'), findsOneWidget);
    await tester.tap(find.textContaining('Passageiro: Maria'));
    await _carregar(tester);
    expect(find.textContaining('Sem localização'), findsOneWidget);
    expect(find.textContaining('Posição atualizada às'), findsNothing);
    expect(find.text('Abrir no aplicativo de mapas'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('SOS com posicao antiga: a Central avisa que pode estar desatualizada', (tester) async {
    _sosAntigo = true;
    addTearDown(() => _sosAntigo = false);
    await _abrir(tester, const Alertas());
    await _carregar(tester);
    expect(find.textContaining('posição antiga'), findsOneWidget);
    await tester.tap(find.textContaining('Passageiro: Maria'));
    await _carregar(tester);
    expect(find.textContaining('pode estar desatualizada'), findsOneWidget);
    expect(find.textContaining('Recebida às'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Cupons: lista e novo cupom', (tester) async {
    await _abrir(tester, const CuponsTela());
    await _carregar(tester);
    expect(find.textContaining('BEMVINDO'), findsOneWidget);

    await tester.tap(find.text('Novo cupom'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Criar cupom'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Criar cupom'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Código com 3 a 30'), findsOneWidget);
  });

  testWidgets('Casca: SOS abre a janela sozinho, faixa vermelha e menu lateral', (tester) async {
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final painel = PainelState(PainelApi(ApiClient(client: _servidor())));
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<CentralState>(
            create: (_) => CentralState(repository: CentralRepository(client: ApiClient(client: _servidor()))),
          ),
          ChangeNotifierProvider<PainelState>.value(value: painel),
        ],
        child: MaterialApp(
          theme: CentralTheme.light,
          locale: const Locale('pt', 'BR'),
          supportedLocales: const [Locale('pt', 'BR')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          home: const ShellScreen(),
        ),
      ),
    );
    await _carregar(tester);
    // O SOS aberto abriu a janela fixa sozinho.
    expect(find.text('Silenciar'), findsOneWidget);
    expect(find.text('190 Polícia'), findsOneWidget);
    Navigator.of(tester.element(find.text('Silenciar'))).pop();
    await tester.pumpAndSettle();
    expect(find.textContaining('pediu socorro'), findsOneWidget);
    expect(find.text('Corridas ativas'), findsOneWidget);

    await tester.tap(find.byIcon(Icons.menu));
    await tester.pumpAndSettle();
    for (final aba in ['Visão Geral', 'Ao vivo', 'Despacho', 'Entregas', 'Comércios', 'Motoristas', 'Passageiros', 'Categorias', 'Tarifas', 'Financeiro', 'Alertas', 'Cupons', 'Clube de Vantagens', 'Carteiras / Recargas', 'Cidades e equipe', 'Limpeza de dados', 'Configurações']) {
      await _mostrarNoMenu(tester, aba);
      expect(_noMenu(aba), findsOneWidget, reason: 'aba $aba no menu');
    }
    await _mostrarNoMenu(tester, 'Financeiro');
    await tester.tap(_noMenu('Financeiro'));
    await _carregar(tester);
    expect(find.text('Saques PIX'), findsOneWidget);

    // Fecha a Central: o relogio de 5 s tem de parar.
    await tester.pumpWidget(const SizedBox());
    await tester.pumpAndSettle();
  });

  testWidgets('Carteiras / Recargas: lista, recarga com confirmacao e extrato', (tester) async {
    await _abrir(tester, const CarteirasTela());
    await _carregar(tester);
    expect(find.text('Regras da carteira pré-paga'), findsOneWidget);
    expect(find.text('Carlos Sem Saldo'), findsOneWidget);
    expect(find.textContaining('Sem saldo: não consegue ficar online'), findsOneWidget);
    expect(find.textContaining('48,50'), findsOneWidget);

    await tester.tap(find.text('Regras da carteira pré-paga'));
    await tester.pumpAndSettle();
    expect(find.text('Cortar chamados de quem ficar sem saldo no meio do turno'), findsOneWidget);

    // 30/10/2026: o card do aviso de saldo empurrou a lista para baixo.
    await tester.scrollUntilVisible(find.text('Joao Batista da Silva Pereira Junior'), 300, scrollable: find.byType(Scrollable).first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Joao Batista da Silva Pereira Junior'));
    await _carregar(tester);
    expect(find.text('Saldo atual'), findsOneWidget);
    expect(find.text('Adicionar saldo (+)'), findsOneWidget);
    expect(find.text('Remover saldo (-)'), findsOneWidget);
    expect(find.text('Confirmar Recarga'), findsOneWidget);
    await tester.scrollUntilVisible(find.textContaining('corrida AB12CD'), 300, scrollable: find.byType(Scrollable).first);
    expect(find.text('Débito'), findsOneWidget);
    expect(find.textContaining('Saldo restante'), findsWidgets);

    await tester.scrollUntilVisible(find.text('Confirmar Recarga'), -300, scrollable: find.byType(Scrollable).first);
    await tester.enterText(find.widgetWithText(TextField, 'Valor (R\$)'), '50,00');
    await tester.enterText(find.widgetWithText(TextField, 'Observação'), 'Recarga PIX comprovante #1234');
    await tester.tap(find.text('Confirmar Recarga'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Saldo depois: R\$'), findsOneWidget);
    await tester.tap(find.text('Confirmar'));
    await _carregar(tester);
    expect(find.textContaining('Recarga confirmada'), findsOneWidget);
    expect(find.textContaining('98,50'), findsWidgets);
  });

  // 4o aplicativo (Comercio): lista, filtro, decisao so do dono e entregas com origem.
  testWidgets('Comercios: lista, filtra, aprova e suspende com motivo; entregas do Comercio aparecem', (tester) async {
    _zerarComercios();
    await _abrir(tester, const ComerciosTela());
    // Janela alta: a lista e preguicosa e so monta o que cabe na tela.
    tester.view.physicalSize = const Size(1080, 6000);
    await _carregar(tester);
    expect(find.text('Pizzaria Boa'), findsWidgets);
    expect(find.text('Padaria Central'), findsOneWidget);
    expect(find.text('Aguardando aprovação'), findsOneWidget);

    // Chave geral: nasce bloqueada; so liga depois de confirmar, e grava.
    expect(find.textContaining('Desligado: o aplicativo Comércio para de funcionar'), findsOneWidget);
    await tester.tap(find.byType(Switch));
    await tester.pumpAndSettle();
    expect(find.textContaining('Tarifas, comissões e carteiras não mudam'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'Ligar'));
    await _carregar(tester);
    expect(_pedidosDeComercio.single, 'PUT /api/admin/comercios/config {"ativo":true}');
    expect(find.textContaining('Lojas aprovadas podem pedir entrega'), findsOneWidget);
    _pedidosDeComercio.clear();

    // Entrega pedida pelo aplicativo Comercio, com a origem identificada.
    await tester.ensureVisible(find.text('Comércio: Pizzaria Boa'));
    expect(find.text('Comércio: Pizzaria Boa'), findsOneWidget);
    expect(find.text('Motorista a caminho da coleta'), findsOneWidget);

    // Filtro por situacao.
    await tester.ensureVisible(find.text('Aprovados'));
    await tester.tap(find.text('Aprovados'));
    await _carregar(tester);
    expect(find.text('Padaria Central'), findsOneWidget);
    expect(find.text('Aguardando aprovação'), findsNothing);
    await tester.ensureVisible(find.text('Todos'));
    await tester.tap(find.text('Todos'));
    await _carregar(tester);

    // Aprovar: confirma, avisa que nao liga entrega, grava a decisao.
    await tester.tap(find.text('Pizzaria Boa').first);
    await _carregar(tester);
    expect(find.text('3'), findsOneWidget); // realizadas no mes
    await tester.tap(find.text('Aprovar'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Nenhuma tarifa ou comissão muda'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'Aprovar').last);
    await _carregar(tester);
    expect(_pedidosDeComercio.single, 'POST /api/admin/comercios/$_idComercioA/decisao {"acao":"APROVAR"}');
    expect(find.text('Aprovado'), findsWidgets);

    // Suspender exige motivo.
    await tester.tap(find.text('Suspender'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, 'Documento vencido');
    await tester.tap(find.widgetWithText(FilledButton, 'Suspender').last);
    await _carregar(tester);
    expect(_pedidosDeComercio.last, 'POST /api/admin/comercios/$_idComercioA/decisao {"acao":"SUSPENDER","motivo":"Documento vencido"}');
    expect(find.text('Suspenso'), findsWidgets);
    expect(find.text('Reativar'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  // Etapa 5 (30/10/2026): entregas por cidade e pedidos com o status.
  testWidgets('Entregas: liga na cidade so com moto, pedidos com status e liberar codigo', (tester) async {
    _entregaLigada = false;
    _entregaVeiculos = 'TODOS';
    _pedidosDeEntrega.clear();
    await _abrir(tester, const EntregasTela());
    await _carregar(tester);
    expect(find.text('Goiatuba - GO'), findsOneWidget);
    expect(find.text('Desligada'), findsWidgets);
    expect(find.text('Levando'), findsOneWidget);
    expect(find.text('Item: Envelope com documentos'), findsOneWidget);
    expect(find.textContaining('código 4821'), findsOneWidget);

    await tester.tap(find.text('Goiatuba - GO'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Entrega ligada nesta cidade'));
    await tester.tap(find.text('Moto'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Salvar'));
    await _carregar(tester);
    expect(_pedidosDeEntrega.first, 'PUT /api/admin/entregas-config {"praca":"goiatuba","ligada":true,"veiculos":"MOTO"}');
    expect(find.text('Ligada · só moto'), findsOneWidget);

    await tester.ensureVisible(find.text('Liberar código'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Liberar código'));
    await _carregar(tester);
    expect(_pedidosDeEntrega.last, startsWith('POST /api/admin/entregas/77777777-7777-4777-8777-777777777777/liberar'));
    expect(tester.takeException(), isNull);
  });

  // Evandro, 30/10/2026: "o limite do aviso de saldo configuravel pela
  // Central, por cidade, em reais".
  testWidgets('Carteiras: limite do aviso "Saldo se esgotando" (padrao e voltar ao automatico)', (tester) async {
    _avisoSaldoCents = null;
    _pedidosDeAviso.clear();
    await _abrir(tester, const CarteirasTela());
    await _carregar(tester);
    expect(find.text('Aviso "Saldo se esgotando"'), findsOneWidget);
    expect(find.textContaining('30,00 (automático: 3 vezes o mínimo)'), findsOneWidget);
    await tester.tap(find.text('Aviso "Saldo se esgotando"'));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextField, 'Avisar quando o saldo ficar abaixo de (R\$)'), '25,00');
    await tester.ensureVisible(find.text('Salvar aviso (todas as cidades)'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Salvar aviso (todas as cidades)'));
    await _carregar(tester);
    expect(_pedidosDeAviso.last, '{"praca":null,"avisoCents":2500}');
    expect(find.textContaining('25,00 (padrão)'), findsOneWidget);
    await tester.ensureVisible(find.text('Voltar ao automático (3 vezes o mínimo)'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Voltar ao automático (3 vezes o mínimo)'));
    await _carregar(tester);
    expect(_pedidosDeAviso.last, '{"praca":null,"avisoCents":null}');
    expect(find.textContaining('(automático: 3 vezes o mínimo)'), findsWidgets);
    expect(tester.takeException(), isNull);
  });

  // Evandro (08/10/2026): "la na Central eu nao recebi notificacao nenhuma
  // de que tinha motorista pendente de aprovacao".
  testWidgets('Casca: motorista novo aguardando aprovacao abre aviso e leva ao cadastro', (tester) async {
    _comSos = false;
    _comPendente = true;
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final painel = PainelState(PainelApi(ApiClient(client: _servidor())));
    Future<void> abrirCasca() => tester.pumpWidget(
          MultiProvider(
            providers: [
              ChangeNotifierProvider<CentralState>(
                create: (_) => CentralState(repository: CentralRepository(client: ApiClient(client: _servidor()))),
              ),
              ChangeNotifierProvider<PainelState>.value(value: painel),
            ],
            child: MaterialApp(
              theme: CentralTheme.light,
              locale: const Locale('pt', 'BR'),
              supportedLocales: const [Locale('pt', 'BR')],
              localizationsDelegates: GlobalMaterialLocalizations.delegates,
              home: const ShellScreen(),
            ),
          ),
        );
    await abrirCasca();
    await _carregar(tester);

    expect(find.text('Motorista aguardando aprovação'), findsOneWidget);
    expect(find.textContaining('Evandro Da Silva gonchoroski · (64) 99268-6632'), findsOneWidget);
    expect(find.textContaining('mais 1 cadastro(s) na fila'), findsOneWidget);
    expect(painel.indicadores.pendentes, 2);

    await tester.tap(find.text('Ver cadastro'));
    await _carregar(tester);
    // Abriu direto o cadastro do motorista para aprovar.
    expect(find.text('Motorista aguardando aprovação'), findsNothing);
    expect(find.text('Dados'), findsOneWidget);
    expect(painel.pendenteNovo, isNull);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('central.pendenteVisto'), _motoristaId);

    // Ja visto: na proxima consulta (5 s) o aviso nao abre de novo.
    await tester.runAsync(() => painel.atualizar());
    await tester.pumpAndSettle();
    expect(find.text('Motorista aguardando aprovação'), findsNothing);
  });

  // Evandro (09/10/2026): o motorista troca a foto de perfil pelo app e a
  // Central confere.
  testWidgets('Casca: foto nova de motorista ativo abre aviso e leva ao cadastro', (tester) async {
    _comSos = false;
    _comPendente = false;
    _comFotoNova = true;
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final painel = PainelState(PainelApi(ApiClient(client: _servidor())));
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<CentralState>(
            create: (_) => CentralState(repository: CentralRepository(client: ApiClient(client: _servidor()))),
          ),
          ChangeNotifierProvider<PainelState>.value(value: painel),
        ],
        child: MaterialApp(
          theme: CentralTheme.light,
          locale: const Locale('pt', 'BR'),
          supportedLocales: const [Locale('pt', 'BR')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          home: const ShellScreen(),
        ),
      ),
    );
    await _carregar(tester);

    expect(find.text('Foto nova para conferir'), findsOneWidget);
    expect(find.textContaining('Joao Batista da Silva trocou a foto de perfil'), findsOneWidget);
    expect(painel.indicadores.paraConferir, 1);

    await tester.tap(find.text('Conferir'));
    await _carregar(tester);
    expect(find.text('Foto nova para conferir'), findsNothing);
    expect(find.text('Dados'), findsOneWidget);
    expect(painel.fotoNova, isNull);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('central.documentoVisto'), 'doc-foto-2');

    // Ja visto: nao abre de novo.
    await tester.runAsync(() => painel.atualizar());
    await tester.pumpAndSettle();
    expect(find.text('Foto nova para conferir'), findsNothing);
    _comFotoNova = false;
  });

  test('Leitura dos dados no formato do servidor', () {
    final c = CorridaAtiva.fromJson(_corrida('DRIVER_WAITING', comMotorista: true));
    expect(c.fase, 'Motorista no embarque');
    expect(c.posicaoMotorista, isNotNull);
    final t = Tarifas.fromJson(_resposta('GET', '/api/admin/tariffs', const {})! as Map<String, dynamic>);
    expect(t.categorias.length, 2);
    expect(t.zonas.first.multiplicador, 1.5);
    expect(t.categorias.first.diurna.toJson()['perKmCents'], 285);
  });

  testWidgets('Fotos das telas da Central', skip: !_fotos, (tester) async {
    _comSos = false;
    await tester.runAsync(_fontes);
    // Sombras de verdade nas fotos (o teste troca por contorno preto).
    debugDisableShadows = false;
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    Widget app(Widget home, PainelState painel) => MultiProvider(
          providers: [
            ChangeNotifierProvider<CentralState>(
              create: (_) => CentralState(repository: CentralRepository(client: ApiClient(client: _servidor()))),
            ),
            ChangeNotifierProvider<PainelState>.value(value: painel),
          ],
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: CentralTheme.light,
            locale: const Locale('pt', 'BR'),
            supportedLocales: const [Locale('pt', 'BR')],
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            home: home,
          ),
        );

    Future<void> logo() async {
      final ctx = tester.element(find.byType(Scaffold).first);
      await tester.runAsync(() => precacheImage(const AssetImage('assets/brand/logo_redondo.png'), ctx));
      await tester.pumpAndSettle();
    }

    // Entrada.
    await tester.pumpWidget(app(const LoginScreen(), PainelState(PainelApi(ApiClient(client: _servidor())))));
    await _carregar(tester);
    await logo();
    await _foto(tester, '00-entrada');

    // Casca com cada aba.
    final painel = PainelState(PainelApi(ApiClient(client: _servidor())));
    await tester.pumpWidget(app(const ShellScreen(), painel));
    await _carregar(tester);
    await _foto(tester, '01-visao-geral');
    await tester.tap(find.byIcon(Icons.menu));
    await tester.pumpAndSettle();
    await logo();
    await _foto(tester, '02-menu');
    await tester.tapAt(const Offset(350, 400));
    await tester.pumpAndSettle();

    var n = 3;
    for (final aba in [
      'Ao vivo',
      'Despacho',
      'Motoristas',
      'Passageiros',
      'Tarifas',
      'Financeiro',
      'Alertas',
      'Cupons',
      'Carteiras / Recargas',
      'Cidades e equipe',
      'Limpeza de dados',
      'Configurações',
    ]) {
      await tester.tap(find.byIcon(Icons.menu));
      await tester.pumpAndSettle();
      await _mostrarNoMenu(tester, aba);
      await tester.tap(_noMenu(aba));
      await _carregar(tester);
      final nome = aba.toLowerCase().replaceAll(' / ', '-').replaceAll(' ', '-');
      await _foto(tester, '${(n++).toString().padLeft(2, '0')}-$nome');
      if (aba == 'Motoristas') {
        await tester.tap(find.text('Joao Batista da Silva Pereira Junior').first);
        await _carregar(tester);
        await _foto(tester, '${(n++).toString().padLeft(2, '0')}-motorista-cadastro');
        await tester.scrollUntilVisible(find.text('Cadastrar outro carro'), 300, scrollable: find.byType(Scrollable).first);
        await _foto(tester, '${(n++).toString().padLeft(2, '0')}-motorista-carros');
        Navigator.of(tester.element(find.text('Cadastrar outro carro'))).pop();
        await _carregar(tester);
      }
      if (aba == 'Ao vivo') {
        await tester.tap(find.textContaining('Corridas de hoje'));
        await tester.pumpAndSettle();
        // Arrasta pela barra Motoristas/Corridas (no meio da tela fica o mapa,
        // que mexe o mapa em vez de rolar a lista).
        await tester.drag(find.byType(SegmentedButton<int>), const Offset(0, -400));
        await tester.pumpAndSettle();
        await _foto(tester, '${(n++).toString().padLeft(2, '0')}-ao-vivo-corridas');
      }
      if (aba == 'Financeiro') {
        await tester.tap(find.text('Já fiz o PIX').first);
        await tester.pumpAndSettle();
        await _foto(tester, '${(n++).toString().padLeft(2, '0')}-janela-confirmar');
        await tester.tap(find.text('Ainda não'));
        await tester.pumpAndSettle();
      }
    }

    await tester.pumpWidget(const SizedBox());
    await tester.pumpAndSettle();
    debugDisableShadows = true;
  });

  // Evandro (10/10/2026): a Central muda os dados quando a pessoa pede e
  // aprova o que o motorista pediu pelo app.
  testWidgets('Dados pessoais: aprovar o pedido do motorista e editar os dados', (tester) async {
    _comPedidoDeDados = true;
    _pedidosDeDados.clear();
    addTearDown(() => _comPedidoDeDados = false);
    final painel = await _abrir(tester, const Motoristas());
    await _carregar(tester);
    expect(find.text('1 motorista pediu para mudar os dados'), findsOneWidget);
    await tester.tap(find.text('1 motorista pediu para mudar os dados'));
    await _carregar(tester);
    expect(find.textContaining('Rua Nova, 10 - Centro', findRichText: true), findsOneWidget);
    await tester.tap(find.text('Aprovar'));
    await _carregar(tester);
    expect(_pedidosDeDados.any((p) => p.startsWith('POST /api/admin/dados/alteracoes/u-$_motoristaId/aprovar')), isTrue);
    expect(find.text('Nenhum pedido esperando.'), findsOneWidget);

    // Editar direto: so o que mudou vai para o servidor. (Arvore nova: a
    // tela de pedidos aberta acima nao pode ficar por cima.)
    await tester.pumpWidget(const SizedBox());
    await tester.pumpAndSettle();
    await tester.pumpWidget(
      ChangeNotifierProvider<PainelState>.value(
        value: painel,
        child: MaterialApp(
          theme: CentralTheme.light,
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => editarDadosDaPessoa(context, painel.api, _motoristaId, nome: 'Carlos'),
                child: const Text('abrir'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('abrir'));
    await _carregar(tester);
    expect(find.text('Editar dados · Carlos'), findsOneWidget);
    expect(find.widgetWithText(TextField, 'Número da CNH'), findsOneWidget);
    await tester.enterText(find.widgetWithText(TextField, 'Endereço (rua, número e bairro)'), 'Rua Teste, 5 - Centro');
    await tester.drag(find.byType(ListView).first, const Offset(0, -2000));
    await tester.pumpAndSettle();
    expect(find.text('Salvar'), findsOneWidget);
    await tester.tap(find.text('Salvar'));
    await _carregar(tester);
    final patch = _pedidosDeDados.lastWhere((p) => p.startsWith('PATCH'));
    expect(patch, contains('"endereco":"Rua Teste, 5 - Centro"'));
    expect(patch, isNot(contains('"name"')));
    expect(find.text('abrir'), findsOneWidget, reason: 'salvou e voltou');
    await tester.pumpWidget(const SizedBox());
  });

  // Evandro (10/10/2026): "sempre quando tiver aprovacoes, a central tem que
  // alarmar" — o motorista pediu mudanca de dados e a Central nao soube.
  testWidgets('Casca: mudanca de dados do motorista abre aviso, faixa fixa e leva aos pedidos', (tester) async {
    _comSos = false;
    _comPendente = false;
    _comFotoNova = false;
    _comPedidoDeDados = true;
    addTearDown(() => _comPedidoDeDados = false);
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final painel = PainelState(PainelApi(ApiClient(client: _servidor())));
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<CentralState>(
            create: (_) => CentralState(repository: CentralRepository(client: ApiClient(client: _servidor()))),
          ),
          ChangeNotifierProvider<PainelState>.value(value: painel),
        ],
        child: MaterialApp(
          theme: CentralTheme.light,
          locale: const Locale('pt', 'BR'),
          supportedLocales: const [Locale('pt', 'BR')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          home: const ShellScreen(),
        ),
      ),
    );
    await _carregar(tester);

    expect(find.text('Mudança de dados para aprovar'), findsOneWidget);
    expect(find.textContaining('Carlos Motorista pediu para mudar os dados'), findsOneWidget);
    expect(find.textContaining('1 mudança(s) de dados'), findsOneWidget, reason: 'faixa fixa no topo');
    expect(painel.indicadores.alteracoes, 1);

    await tester.tap(find.text('Conferir'));
    await _carregar(tester);
    expect(find.text('Mudanças de dados para aprovar'), findsOneWidget);
    expect(painel.alteracaoNova, isNull);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('central.alteracaoVista'), 'u-$_motoristaId|2026-10-10T07:00:00.000Z');
    await tester.pumpWidget(const SizedBox());
    painel.parar();
  });

  // Evandro (11/10/2026): a Central matriz escolhe a cidade e o mapa vai
  // para ela; em "Todas as cidades" cada cidade aparece no mapa.
  testWidgets('Cidades: Todas mostra cada cidade no mapa e o toque abre a cidade', (tester) async {
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    _comSos = false;
    final painel = PainelState(PainelApi(ApiClient(client: _servidor())));
    await tester.runAsync(() async {
      await painel.carregarEu();
      await painel.atualizar();
    });
    await tester.pumpWidget(
      ChangeNotifierProvider<PainelState>.value(
        value: painel,
        child: MaterialApp(
          theme: CentralTheme.light,
          home: Scaffold(body: VisaoGeral(abrirDespacho: () {})),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(painel.pracasNoMapa.length, 2);
    expect(find.textContaining('Goiatuba ·'), findsOneWidget);
    expect(find.textContaining('Teutônia ·'), findsOneWidget);

    await tester.tap(find.textContaining('Teutônia ·'));
    await _carregar(tester);
    expect(painel.pracaEscolhida, 'teutonia-rs');
    expect(painel.pracaNaTela?.nome, 'Teutônia');
    expect(painel.centro.latitude, closeTo(-29.448, 0.001), reason: 'o mapa vai para a cidade escolhida');
    expect(find.textContaining('Teutônia ·'), findsNothing, reason: 'com uma cidade escolhida, sem os pontos das cidades');
    painel.parar();
    await tester.pumpWidget(const SizedBox());
  });

  // Evandro (11/10/2026), no modelo da Central do Motocas: contadores por
  // situacao, mapa com o nome, lista com carro/placa e corridas de hoje.
  testWidgets('Ao vivo: contadores, lista dos motoristas, filtro e corridas de hoje', (tester) async {
    await _abrir(tester, const AoVivo(intervalo: Duration(hours: 1)));
    await _carregar(tester);
    expect(find.text('Livres'), findsOneWidget);
    expect(find.text('Em viagem'), findsWidgets);
    expect(find.text('Mostrar offline (1)'), findsOneWidget);
    // Lista: offline fica escondido ate pedir.
    expect(find.text('Carlos Henrique Oliveira'), findsOneWidget);
    expect(find.text('Moto · Honda CG 160 · MOT0A12'), findsOneWidget);
    expect(find.text('AB12CD · Maria'), findsOneWidget);
    expect(find.text('Patrick Offline'), findsNothing);
    expect(find.text('Motoristas (3)'), findsOneWidget);
    // Etiquetas no mapa com o primeiro nome.
    expect(find.text('Danilo'), findsOneWidget);

    // Filtro por categoria: so moto.
    await tester.tap(find.text('Todas'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Moto').last);
    await tester.pumpAndSettle();
    expect(find.text('Motoristas (1)'), findsOneWidget);
    expect(find.text('Carlos Henrique Oliveira'), findsNothing);

    // Corridas de hoje (arrasta pela barra: no meio da tela fica o mapa).
    await tester.tap(find.text('Corridas de hoje (2)'));
    await tester.pumpAndSettle();
    await tester.drag(find.byType(SegmentedButton<int>), const Offset(0, -400));
    await tester.pumpAndSettle();
    expect(find.text('Cancelada'), findsOneWidget);
    expect(find.text('Motorista: Carlos Henrique Oliveira'), findsOneWidget);
    expect(find.text('Sem motorista'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  // Google Play (11/10/2026): pedido de exclusao feito na pagina da internet
  // tem que alarmar na Central e ser atendido por ela.
  testWidgets('Casca: pedido de exclusao de conta pela internet avisa e a Central exclui', (tester) async {
    _comSos = false;
    _comPendente = false;
    _comFotoNova = false;
    _comPedidoDeDados = false;
    _comPedidoExclusaoConta = true;
    _atendimentosExclusao.clear();
    addTearDown(() => _comPedidoExclusaoConta = false);
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final painel = PainelState(PainelApi(ApiClient(client: _servidor())));
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<CentralState>(
            create: (_) => CentralState(repository: CentralRepository(client: ApiClient(client: _servidor()))),
          ),
          ChangeNotifierProvider<PainelState>.value(value: painel),
        ],
        child: MaterialApp(
          theme: CentralTheme.light,
          locale: const Locale('pt', 'BR'),
          supportedLocales: const [Locale('pt', 'BR')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          home: const ShellScreen(),
        ),
      ),
    );
    await _carregar(tester);

    expect(find.text('Pedido de exclusão de conta'), findsOneWidget);
    expect(find.textContaining('Maria Passageira pediu pela página da internet'), findsOneWidget);
    expect(find.textContaining('1 pedido(s) de exclusão de conta'), findsOneWidget, reason: 'faixa fixa no topo');
    expect(painel.indicadores.exclusoes, 1);

    await tester.tap(find.text('Conferir'));
    await _carregar(tester);
    expect(find.text('Pedidos de exclusão de conta'), findsOneWidget);
    expect(find.text('maria@exemplo.com'), findsOneWidget);
    expect(find.text('Motivo: Não uso mais'), findsOneWidget);
    expect(find.text('Maria Passageira · passageiro'), findsOneWidget);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('central.exclusaoVista'), '11111111-2222-3333-4444-555555555555');

    await tester.tap(find.text('Excluir conta'));
    await tester.pumpAndSettle();
    expect(find.text('Excluir a conta de Maria Passageira?'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'Excluir'));
    await _carregar(tester);
    expect(_atendimentosExclusao, contains('POST /api/admin/exclusoes/11111111-2222-3333-4444-555555555555/excluir'));
    expect(find.text('Nenhum pedido esperando.'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    painel.parar();
  });
}
