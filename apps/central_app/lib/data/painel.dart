import '../core/api/api_client.dart';
import '../core/utils/geo.dart';
import '../core/mapa/uso_local.dart';

// ---------------------------------------------------------------------------
// Modelos simples do painel. Cada um le exatamente o que o servidor manda
// (as mesmas chaves conferidas no teste automatico de ponta a ponta).
// ---------------------------------------------------------------------------

int _int(Object? v) => v is num ? v.toInt() : int.tryParse('$v') ?? 0;
double? _num(Object? v) => v is num ? v.toDouble() : double.tryParse('$v');
String _txt(Object? v, [String padrao = '']) => v == null ? padrao : '$v';
DateTime? _data(Object? v) => v == null ? null : DateTime.tryParse('$v')?.toLocal();

/// Indicadores da tela inicial.
class Indicadores {
  const Indicadores({
    this.ativas = 0,
    this.concluidasHoje = 0,
    this.online = 0,
    this.ocupados = 0,
    this.livres = 0,
    this.faturamentoHojeCents = 0,
    this.comissaoHojeCents = 0,
    this.mensalidadesHojeCents = 0,
    this.ganhoCentralHojeCents = 0,
    this.sosAbertos = 0,
    this.pendentes = 0,
    this.ultimoPendente,
    this.paraConferir = 0,
    this.ultimoParaConferir,
    this.alteracoes = 0,
    this.ultimaAlteracao,
    this.saques = 0,
    this.ultimoSaque,
    this.exclusoes = 0,
    this.ultimaExclusao,
    this.categoriasPedidas = 0,
    this.ultimaMudancaDeFilial,
  });

  final int ativas;
  final int concluidasHoje;
  final int online;
  final int ocupados;
  final int livres;
  /// Total das corridas concluidas hoje (o que os passageiros pagaram).
  final int faturamentoHojeCents;
  final int comissaoHojeCents;

  /// Mensalidades descontadas das carteiras hoje.
  final int mensalidadesHojeCents;

  /// Ganho da Central hoje: comissao + mensalidades (Evandro, 09/10/2026).
  final int ganhoCentralHojeCents;
  final int sosAbertos;

  /// Cadastros de motorista esperando a Central aprovar.
  final int pendentes;

  /// O cadastro pendente mais novo (para avisar quando chega um).
  final MotoristaPendenteResumo? ultimoPendente;

  /// Motoristas ja ativos que trocaram a foto de perfil (ou outro documento)
  /// e esperam a Central conferir.
  final int paraConferir;
  final DocumentoParaConferir? ultimoParaConferir;

  /// Motoristas que pediram para mudar os dados (Evandro, 10/10/2026).
  final int alteracoes;
  final AprovacaoResumo? ultimaAlteracao;

  /// Saques pedidos esperando a Central.
  final int saques;
  final AprovacaoResumo? ultimoSaque;

  /// Pedidos de exclusao de conta feitos pela pagina da internet (11/10/2026).
  final int exclusoes;
  final AprovacaoResumo? ultimaExclusao;

  /// Categorias de carro pedidas pelos motoristas (29/10/2026).
  final int categoriasPedidas;

  /// Ultima mudanca feita por uma filial (so a matriz recebe).
  final AvisoDaFilial? ultimaMudancaDeFilial;

  /// Tudo o que espera a Central aprovar.
  int get aprovacoes => pendentes + paraConferir + alteracoes + saques + exclusoes + categoriasPedidas;

  factory Indicadores.fromJson(Map<String, dynamic> j) => Indicadores(
        ativas: _int(j['activeRides']),
        concluidasHoje: _int(j['completedToday']),
        online: _int(j['driversOnline']),
        ocupados: _int(j['driversBusy']),
        livres: _int(j['driversFree']),
        faturamentoHojeCents: _int(j['revenueTodayCents']),
        comissaoHojeCents: _int(j['commissionTodayCents']),
        mensalidadesHojeCents: _int(j['monthlyFeesTodayCents']),
        // Servidor antigo (sem o campo): pelo menos a comissao.
        ganhoCentralHojeCents: j['centralRevenueTodayCents'] == null ? _int(j['commissionTodayCents']) : _int(j['centralRevenueTodayCents']),
        sosAbertos: _int(j['sosActive']),
        pendentes: _int(j['driversPending']),
        ultimoPendente: j['latestPendingDriver'] is Map<String, dynamic>
            ? MotoristaPendenteResumo.fromJson(j['latestPendingDriver'] as Map<String, dynamic>)
            : null,
        paraConferir: _int(j['documentsToReview']),
        ultimoParaConferir: j['latestDocumentToReview'] is Map<String, dynamic>
            ? DocumentoParaConferir.fromJson(j['latestDocumentToReview'] as Map<String, dynamic>)
            : null,
        alteracoes: _int(j['dataChangesPending']),
        ultimaAlteracao: j['latestDataChange'] is Map<String, dynamic>
            ? AprovacaoResumo.fromJson(j['latestDataChange'] as Map<String, dynamic>)
            : null,
        saques: _int(j['payoutsPending']),
        ultimoSaque: j['latestPayout'] is Map<String, dynamic> ? AprovacaoResumo.fromJson(j['latestPayout'] as Map<String, dynamic>) : null,
        exclusoes: _int(j['accountDeletionsPending']),
        categoriasPedidas: _int(j['categoryRequestsPending']),
        ultimaMudancaDeFilial: j['latestBranchChange'] is Map<String, dynamic>
            ? AvisoDaFilial.fromJson(j['latestBranchChange'] as Map<String, dynamic>)
            : null,
        ultimaExclusao: j['latestAccountDeletion'] is Map<String, dynamic>
            ? AprovacaoResumo.fromJson(j['latestAccountDeletion'] as Map<String, dynamic>)
            : null,
      );
}

/// O que a matriz deixa a filial mudar na cidade dela (Evandro, 27/11/2026).
/// Filial nova: tudo desligado. O servidor confere cada pedido.
class PermissoesDaFilial {
  const PermissoesDaFilial({this.precos = false, this.distancia = false, this.codigoEmbarque = false});

  final bool precos;
  final bool distancia;
  final bool codigoEmbarque;

  bool get alguma => precos || distancia || codigoEmbarque;

  PermissoesDaFilial com({bool? precos, bool? distancia, bool? codigoEmbarque}) => PermissoesDaFilial(
        precos: precos ?? this.precos,
        distancia: distancia ?? this.distancia,
        codigoEmbarque: codigoEmbarque ?? this.codigoEmbarque,
      );

  Map<String, dynamic> toJson() => {'precos': precos, 'distancia': distancia, 'codigoEmbarque': codigoEmbarque};

  /// So `true` liga (servidor antigo, sem o campo: tudo desligado).
  factory PermissoesDaFilial.fromJson(Object? j) => j is Map
      ? PermissoesDaFilial(
          precos: j['precos'] == true,
          distancia: j['distancia'] == true,
          codigoEmbarque: j['codigoEmbarque'] == true,
        )
      : const PermissoesDaFilial();
}

/// Aviso para a matriz: a ultima mudanca feita por uma filial.
class AvisoDaFilial {
  const AvisoDaFilial({required this.id, required this.quem, required this.cidade, required this.titulo, required this.linhas});

  final String id;
  final String quem;
  final String cidade;
  final String titulo;
  final List<String> linhas;

  factory AvisoDaFilial.fromJson(Map<String, dynamic> j) => AvisoDaFilial(
        id: _txt(j['id']),
        quem: _txt(j['name']),
        cidade: _txt(j['cityName']),
        titulo: _txt(j['title']),
        linhas: [for (final l in (j['lines'] as List? ?? const [])) '$l'],
      );
}

/// Uma linha do historico: quem mudou o que, e se da para voltar.
class MudancaDeFilial {
  const MudancaDeFilial({
    required this.id,
    required this.quando,
    required this.quem,
    required this.cidade,
    required this.porFilial,
    required this.titulo,
    required this.linhas,
    required this.podeDesfazer,
  });

  final String id;
  final DateTime? quando;
  final String quem;
  final String cidade;
  final bool porFilial;
  final String titulo;
  final List<String> linhas;
  final bool podeDesfazer;

  factory MudancaDeFilial.fromJson(Map<String, dynamic> j) => MudancaDeFilial(
        id: _txt(j['id']),
        quando: _data(j['quando']),
        quem: _txt(j['quem']),
        cidade: _txt(j['pracaNome']),
        porFilial: j['porFilial'] == true,
        titulo: _txt(j['titulo']),
        linhas: [for (final l in (j['linhas'] as List? ?? const [])) '$l'],
        podeDesfazer: j['podeDesfazer'] == true,
      );
}

/// O pedido mais novo de um tipo (mudanca de dados, saque) para avisar.
class AprovacaoResumo {
  const AprovacaoResumo({required this.id, required this.nome, this.valorCents});

  final String id;
  final String nome;
  final int? valorCents;

  factory AprovacaoResumo.fromJson(Map<String, dynamic> j) => AprovacaoResumo(
        id: '${j['id'] ?? ''}',
        nome: (j['name'] as String?)?.trim().isNotEmpty == true ? j['name'] as String : 'Motorista',
        valorCents: (j['amountCents'] as num?)?.toInt(),
      );
}

/// Documento novo de motorista ativo esperando a Central (ex.: foto de
/// perfil trocada no aplicativo do motorista).
class DocumentoParaConferir {
  const DocumentoParaConferir({
    required this.id,
    required this.tipo,
    required this.motoristaId,
    required this.nome,
    this.placa,
    this.dadosMudados = false,
  });

  /// Carro que ja era liberado e teve os dados mudados pelo motorista.
  final bool dadosMudados;

  final String id;
  final String tipo;
  final String motoristaId;
  final String nome;

  /// Carro novo para conferir (tipo VEHICLE): a placa.
  final String? placa;

  bool get ehFotoDePerfil => tipo == 'PROFILE_PHOTO';
  bool get ehCarro => tipo == 'VEHICLE';

  factory DocumentoParaConferir.fromJson(Map<String, dynamic> j) => DocumentoParaConferir(
        id: j['id'] as String? ?? '',
        tipo: j['type'] as String? ?? '',
        motoristaId: j['driverId'] as String? ?? '',
        nome: (j['name'] as String?)?.trim().isNotEmpty == true ? j['name'] as String : 'Motorista',
        placa: j['plate'] as String?,
        dadosMudados: j['changed'] == true,
      );
}

/// O que o motorista mudou num carro que ja estava liberado, no formato
/// "Cor: Branco → Preto". Vazio = nao ha mudanca esperando a Central.
List<String> mudancasDoMotorista(Map<String, dynamic> carro) {
  final antes = (carro['alteracao'] as Map?)?['antes'] as Map?;
  if (antes == null) return const [];
  String normal(Object? v) => '${v ?? ''}'.trim().replaceAll(RegExp(r'\s+'), ' ').toLowerCase();
  return [
    for (final (campo, rotulo) in const [('brand', 'Marca'), ('model', 'Modelo'), ('year', 'Ano'), ('color', 'Cor')])
      if (normal(antes[campo]) != normal(carro[campo])) '$rotulo: ${antes[campo] ?? '-'} → ${carro[campo] ?? '-'}',
  ];
}

/// Carro do motorista com a situacao (09/10/2026): em uso, guardado, para
/// conferir (carro novo), recusado.
class CarroDoMotorista {
  const CarroDoMotorista({
    required this.id,
    required this.placa,
    required this.marca,
    required this.modelo,
    required this.ano,
    required this.cor,
    required this.categoria,
    required this.situacao,
    this.motivo,
    this.fotoUrl,
    this.crlvUrl,
    this.categoriaPedida,
    this.categoriaMotivo,
    this.dadosMudados = false,
    this.mudancas = const [],
  });

  /// O motorista mudou os dados e a Central ainda nao conferiu.
  final bool dadosMudados;
  final List<String> mudancas;

  /// Categoria que o motorista pediu e espera a Central (null = nenhuma).
  final String? categoriaPedida;

  /// Motivo da ultima recusa de categoria.
  final String? categoriaMotivo;

  final String id;
  final String placa;
  final String marca;
  final String modelo;
  final int ano;
  final String cor;
  final String categoria;

  /// EM_USO, GUARDADO, PENDENTE, RECUSADO ou SUSPENSO.
  final String situacao;
  final String? motivo;
  final String? fotoUrl;
  final String? crlvUrl;

  bool get emUso => situacao == 'EM_USO';
  bool get paraConferir => situacao == 'PENDENTE';
  bool get suspenso => situacao == 'SUSPENSO';

  String get nome => [marca, modelo].where((x) => x.isNotEmpty).join(' ');

  String get placaBonita => placa.length == 7 ? '${placa.substring(0, 3)}-${placa.substring(3)}' : placa;

  String get rotuloSituacao => switch (situacao) {
        'EM_USO' => 'Em uso',
        'PENDENTE' => dadosMudados ? 'Dados mudados pelo motorista: conferir' : 'Carro novo para conferir',
        'RECUSADO' => 'Recusado',
        'SUSPENSO' => 'Suspenso',
        _ => 'Guardado',
      };

  factory CarroDoMotorista.fromJson(Map<String, dynamic> j) => CarroDoMotorista(
        id: _txt(j['id']),
        placa: _txt(j['plate']).toUpperCase(),
        marca: _txt(j['brand']),
        modelo: _txt(j['model']),
        ano: _int(j['year']),
        cor: _txt(j['color']),
        categoria: _txt(j['category'], 'CARRO'),
        situacao: _txt(j['situacao'], j['isActive'] == true ? 'EM_USO' : 'GUARDADO'),
        motivo: j['motivo'] as String?,
        fotoUrl: j['fotoUrl'] as String?,
        crlvUrl: j['crlvUrl'] as String?,
        categoriaPedida: j['categoriaPedida'] as String?,
        categoriaMotivo: j['categoriaMotivo'] as String?,
        dadosMudados: j['alteracao'] != null,
        mudancas: mudancasDoMotorista(j),
      );
}

/// Um veiculo na frota da Central (telas Motos e Carros): dados do veiculo,
/// situacao, documentos enviados e o motorista dono.
class VeiculoDaFrota {
  const VeiculoDaFrota({
    required this.id,
    required this.placa,
    required this.marca,
    required this.modelo,
    required this.ano,
    required this.cor,
    required this.categoria,
    required this.moto,
    required this.situacao,
    required this.emUso,
    required this.motoristaId,
    required this.motoristaNome,
    this.motoristaTelefone,
    this.motoristaStatus,
    this.motivo,
    this.fotoUrl,
    this.crlvUrl,
    this.enviadoEm,
    this.categoriaPedida,
    this.criadoEm,
    this.cnhValidade,
    this.cnhVencida,
    this.crlvValidade,
    this.crlvVencido,
    this.dadosMudados = false,
    this.mudancas = const [],
  });

  /// O motorista mudou os dados e a Central ainda nao conferiu.
  final bool dadosMudados;
  final List<String> mudancas;

  final String id;
  final String placa;
  final String marca;
  final String modelo;
  final int ano;
  final String cor;
  final String categoria;
  final bool moto;

  /// EM_USO, GUARDADO, PENDENTE, RECUSADO ou SUSPENSO.
  final String situacao;
  final bool emUso;
  final String? motivo;
  final String? fotoUrl;
  final String? crlvUrl;
  final DateTime? enviadoEm;
  final String? categoriaPedida;
  final DateTime? criadoEm;
  final String motoristaId;
  final String motoristaNome;
  final String? motoristaTelefone;
  final String? motoristaStatus;

  /// Validade da CNH do motorista (AAAA-MM-DD, do cadastro) e se ja venceu (null = sem data).
  final String? cnhValidade;
  final bool? cnhVencida;

  /// Validade do CRLV anotada pela Central e se ja venceu (null = nao anotada).
  final String? crlvValidade;
  final bool? crlvVencido;

  String get nome => [marca, modelo].where((x) => x.isNotEmpty).join(' ');
  String get placaBonita => placa.length == 7 ? '${placa.substring(0, 3)}-${placa.substring(3)}' : placa;
  String get tipo => moto ? 'Moto' : 'Carro';

  String get rotuloSituacao => switch (situacao) {
        'EM_USO' => 'Em uso',
        'PENDENTE' => 'Para conferir',
        'RECUSADO' => 'Recusado',
        'SUSPENSO' => 'Suspenso',
        _ => 'Guardado',
      };

  factory VeiculoDaFrota.fromJson(Map<String, dynamic> j) {
    final m = (j['driver'] as Map?)?.cast<String, dynamic>() ?? const <String, dynamic>{};
    return VeiculoDaFrota(
      id: _txt(j['id']),
      placa: _txt(j['plate']).toUpperCase(),
      marca: _txt(j['brand']),
      modelo: _txt(j['model']),
      ano: _int(j['year']),
      cor: _txt(j['color']),
      categoria: _txt(j['category'], 'CARRO'),
      moto: j['tipo'] == 'MOTO',
      situacao: _txt(j['situacao'], 'GUARDADO'),
      emUso: j['emUso'] == true,
      motivo: j['motivo'] as String?,
      fotoUrl: j['fotoUrl'] as String?,
      crlvUrl: j['crlvUrl'] as String?,
      enviadoEm: _data(j['enviadoEm']),
      categoriaPedida: j['categoriaPedida'] as String?,
      criadoEm: _data(j['createdAt']),
      motoristaId: _txt(m['id']),
      motoristaNome: _txt(m['name'], 'Motorista'),
      motoristaTelefone: m['phone'] as String?,
      motoristaStatus: m['status'] as String?,
      cnhValidade: j['cnhValidade'] as String?,
      cnhVencida: j['cnhVencida'] as bool?,
      crlvValidade: j['crlvValidade'] as String?,
      dadosMudados: j['alteracao'] != null,
      mudancas: mudancasDoMotorista(j),
      crlvVencido: j['crlvVencido'] as bool?,
    );
  }
}

/// Resposta da frota: a lista (cortada em 300) e o total.
class FrotaLista {
  const FrotaLista({required this.itens, required this.total, required this.cortada});

  final List<VeiculoDaFrota> itens;
  final int total;
  final bool cortada;

  factory FrotaLista.fromJson(Map<String, dynamic> j) => FrotaLista(
        itens: [for (final v in (j['itens'] as List? ?? const []).whereType<Map<String, dynamic>>()) VeiculoDaFrota.fromJson(v)],
        total: _int(j['total']),
        cortada: j['cortada'] == true,
      );
}

/// Pedido de categoria de um motorista (Popular -> Conforto...), para a
/// Central aprovar ou recusar.
class PedidoDeCategoria {
  const PedidoDeCategoria({
    required this.carroId,
    required this.motoristaId,
    required this.nome,
    required this.placa,
    required this.carro,
    required this.atual,
    required this.pedida,
    this.quando,
  });

  final String carroId;
  final String motoristaId;
  final String nome;
  final String placa;
  final String carro;
  final String atual;
  final String pedida;
  final DateTime? quando;

  String get placaBonita => placa.length == 7 ? '${placa.substring(0, 3)}-${placa.substring(3)}' : placa;

  factory PedidoDeCategoria.fromJson(Map<String, dynamic> j) => PedidoDeCategoria(
        carroId: _txt(j['id']),
        motoristaId: _txt(j['driverId']),
        nome: _txt(j['name'], 'Motorista'),
        placa: _txt(j['plate']).toUpperCase(),
        carro: _txt(j['carro']),
        atual: _txt(j['categoriaAtual'], 'CARRO'),
        pedida: _txt(j['categoriaPedida']),
        quando: _data(j['pedidaEm']),
      );
}

/// Nome da categoria pelo codigo (CARRO = Popular).
String nomeDaCategoria(List<Categoria> categorias, String codigo) {
  for (final c in categorias) {
    if (c.codigo == codigo) return c.nome;
  }
  if (codigo == 'CARRO') return 'Popular';
  return codigo.isEmpty ? 'Popular' : '${codigo[0]}${codigo.substring(1).toLowerCase()}';
}

/// O que aconteceu ao excluir passageiros.
class ExclusaoDePassageiros {
  const ExclusaoDePassageiros({required this.excluidos, required this.comHistorico, required this.erros});

  final int excluidos;

  /// Tinham corridas: so os dados pessoais foram apagados.
  final int comHistorico;
  final List<String> erros;

  factory ExclusaoDePassageiros.fromJson(Map<String, dynamic> j) {
    final itens = [for (final i in (j['itens'] as List<dynamic>? ?? const [])) i as Map<String, dynamic>];
    return ExclusaoDePassageiros(
      excluidos: _int(j['excluidos']),
      comHistorico: itens.where((i) => i['resultado'] == 'ANONIMIZADO').length,
      erros: [for (final i in itens) if (i['erro'] != null) '${i['erro']}'],
    );
  }

  String get resumo => [
        excluidos == 1 ? '1 passageiro excluído.' : '$excluidos passageiros excluídos.',
        if (comHistorico > 0) '$comHistorico tinha(m) corridas: os dados pessoais foram apagados e as corridas ficam no financeiro.',
        if (erros.isNotEmpty) 'Não excluído(s): ${erros.toSet().join(' ')}',
      ].join(' ');
}

/// Motorista que acabou de se cadastrar e espera aprovacao.
class MotoristaPendenteResumo {
  const MotoristaPendenteResumo({required this.id, required this.nome, required this.telefone});

  final String id;
  final String nome;
  final String telefone;

  factory MotoristaPendenteResumo.fromJson(Map<String, dynamic> j) => MotoristaPendenteResumo(
        id: j['id'] as String? ?? '',
        nome: (j['name'] as String?)?.trim().isNotEmpty == true ? j['name'] as String : 'Motorista novo',
        telefone: j['phone'] as String? ?? '',
      );
}

/// Corrida na fila ou em andamento (despacho e mapa).
class CorridaAtiva {
  const CorridaAtiva({
    required this.id,
    required this.codigo,
    required this.status,
    required this.passageiro,
    required this.telefonePassageiro,
    required this.motoristaId,
    required this.motorista,
    required this.telefoneMotorista,
    required this.placa,
    required this.embarque,
    required this.enderecoEmbarque,
    required this.destino,
    required this.enderecoDestino,
    required this.valorCents,
    required this.pedidaEm,
    required this.agendadaPara,
    required this.categoria,
    required this.pagamento,
    required this.posicaoMotorista,
    this.servico = 'PASSAGEIRO',
    this.origemDoServico,
    this.comercio,
  });

  final String id;
  final String codigo;
  final String status;

  /// PASSAGEIRO, ENTREGA (pedida no app do passageiro) ou COMERCIO (loja do app
  /// Comercio). Vem estruturado do servidor, nunca da descricao.
  final String servico;

  /// Comercio: APP (a loja pediu) ou MOTORISTA (lancada manualmente).
  final String? origemDoServico;

  /// Comercio: nome do estabelecimento.
  final String? comercio;
  final String passageiro;
  final String? telefonePassageiro;
  final String? motoristaId;
  final String motorista;
  final String? telefoneMotorista;
  final String placa;
  final Coords embarque;
  final String enderecoEmbarque;
  final Coords destino;
  final String enderecoDestino;
  final int valorCents;
  final DateTime? pedidaEm;
  final DateTime? agendadaPara;
  final String categoria;
  final String pagamento;
  final Coords? posicaoMotorista;

  bool get naFila => const ['SCHEDULED', 'REQUESTED', 'SEARCHING'].contains(status);
  bool get viagemComecou => status == 'IN_PROGRESS';

  String get fase {
    switch (status) {
      case 'SCHEDULED':
        return 'Agendada';
      case 'REQUESTED':
      case 'SEARCHING':
        return 'Procurando motorista';
      case 'DRIVER_ASSIGNED':
      case 'DRIVER_ARRIVING':
        return 'Motorista a caminho';
      case 'DRIVER_WAITING':
        return 'Motorista no embarque';
      case 'IN_PROGRESS':
        return 'Em viagem';
      default:
        return status;
    }
  }

  factory CorridaAtiva.fromJson(Map<String, dynamic> j) {
    Coords ponto(Object? v) {
      final m = v is Map ? v : const {};
      return Coords(_num(m['latitude']) ?? 0, _num(m['longitude']) ?? 0);
    }

    final pos = j['driverPosition'];
    return CorridaAtiva(
      id: _txt(j['id']),
      codigo: _txt(j['code']),
      status: _txt(j['status']),
      passageiro: _txt(j['passengerName'], 'Passageiro'),
      telefonePassageiro: j['passengerPhone'] as String?,
      motoristaId: j['driverId'] as String?,
      motorista: _txt(j['driverName'], 'Procurando motorista'),
      telefoneMotorista: j['driverPhone'] as String?,
      placa: _txt(j['driverPlate']),
      embarque: ponto(j['pickup']),
      enderecoEmbarque: _txt((j['pickup'] as Map?)?['address']),
      destino: ponto(j['dropoff']),
      enderecoDestino: _txt((j['dropoff'] as Map?)?['address']),
      valorCents: _int(j['estimatedFareCents']),
      pedidaEm: _data(j['requestedAt']),
      agendadaPara: _data(j['scheduledFor']),
      categoria: _txt(j['category'], 'CARRO'),
      pagamento: _txt(j['paymentMethodType'], 'CASH'),
      posicaoMotorista: pos is Map ? ponto(pos) : null,
      servico: _txt(j['servico'], 'PASSAGEIRO'),
      origemDoServico: j['origemDoServico'] as String?,
      comercio: j['comercio'] as String?,
    );
  }
}

/// Motorista online (mapa e escolha no despacho).
class MotoristaOnline {
  const MotoristaOnline({
    required this.id,
    required this.nome,
    required this.telefone,
    required this.ocupado,
    required this.veiculo,
    required this.placa,
    required this.categoria,
    required this.distanciaKm,
    required this.posicao,
    required this.nota,
    this.online = true,
    this.vistoEm,
    this.servico,
    this.origemDoServico,
    this.comercio,
    this.corridaId,
    this.corridaCodigo,
    this.corridaStatus,
    this.sos = false,
  });

  final String id;
  final String nome;
  final String? telefone;
  final bool ocupado;

  /// O que faz agora (null = nada): PASSAGEIRO, ENTREGA ou COMERCIO.
  final String? servico;

  /// Comercio: APP ou MOTORISTA (lancada manualmente pelo motorista).
  final String? origemDoServico;

  /// Comercio: nome do estabelecimento.
  final String? comercio;
  final String? corridaId;
  final String? corridaCodigo;
  final String? corridaStatus;

  /// SOS aberto deste motorista (ou na corrida dele).
  final bool sos;

  /// Moto (categoria do veiculo em uso); o resto e carro.
  bool get moto => categoria.toUpperCase().contains('MOTO');

  /// Offline aparece cinza no mapa, na ultima posicao conhecida.
  final bool online;

  /// Ultima vez que o aparelho mandou a posicao.
  final DateTime? vistoEm;
  final String veiculo;
  final String placa;
  final String categoria;
  final double? distanciaKm;
  final Coords? posicao;
  final double nota;

  factory MotoristaOnline.fromJson(Map<String, dynamic> j) {
    final lat = _num(j['latitude']);
    final lng = _num(j['longitude']);
    return MotoristaOnline(
      id: _txt(j['driverId']),
      nome: _txt(j['name'], 'Motorista'),
      telefone: j['phone'] as String?,
      ocupado: j['busy'] == true,
      veiculo: _txt(j['vehicle']),
      placa: _txt(j['plate']),
      categoria: _txt(j['category'], 'CARRO'),
      distanciaKm: _num(j['distanceKm']),
      posicao: lat != null && lng != null ? Coords(lat, lng) : null,
      nota: _num(j['rating']) ?? 5,
      online: j['online'] != false,
      vistoEm: DateTime.tryParse('${j['lastSeenAt'] ?? ''}')?.toLocal(),
      servico: j['servico'] as String?,
      origemDoServico: j['origemDoServico'] as String?,
      comercio: j['comercio'] as String?,
      corridaId: (j['corrida'] as Map?)?['id'] as String?,
      corridaCodigo: (j['corrida'] as Map?)?['code'] as String?,
      corridaStatus: (j['corrida'] as Map?)?['status'] as String?,
      sos: j['sos'] == true,
    );
  }
}

/// Foto de documento (ultima de cada tipo).
class DocumentoFoto {
  const DocumentoFoto({
    required this.id,
    required this.tipo,
    required this.status,
    required this.url,
    required this.motivo,
  });

  final String id;
  final String tipo;
  final String status;
  final String? url;
  final String? motivo;

  String get nome => nomeDoDocumento(tipo);

  factory DocumentoFoto.fromJson(Map<String, dynamic> j) => DocumentoFoto(
        id: _txt(j['id']),
        tipo: _txt(j['type']),
        status: _txt(j['status'], 'PENDING'),
        url: j['fileUrl'] as String?,
        motivo: j['rejectionReason'] as String?,
      );
}

String nomeDoDocumento(String tipo) {
  switch (tipo) {
    case 'PROFILE_PHOTO':
      return 'Foto do motorista';
    case 'CNH_FRONT':
      return 'CNH (frente)';
    case 'CNH_BACK':
      return 'CNH (verso)';
    case 'CRLV':
      return 'CRLV do veículo';
    case 'VEHICLE_FRONT':
      return 'Veículo (frente)';
    case 'VEHICLE_BACK':
      return 'Veículo (traseira)';
    case 'VEHICLE_PLATE':
      return 'Placa do veículo';
    case 'RESIDENCE_PROOF':
      return 'Comprovante de residência';
    case 'CRIMINAL_RECORD':
      return 'Antecedentes criminais';
    case 'VEHICLE':
      return 'carro novo';
    default:
      return tipo;
  }
}

/// Motorista na lista (Gestao de Motoristas).
/// O que aconteceu ao excluir motoristas.
class ResultadoExclusao {
  const ResultadoExclusao({required this.excluidos, required this.continuamPassageiros, required this.erros});

  final int excluidos;

  /// Usavam tambem o app do passageiro: a conta continua, so como passageiro.
  final int continuamPassageiros;

  /// Motivo de cada um que nao saiu (ex.: em corrida agora).
  final List<String> erros;

  factory ResultadoExclusao.fromJson(Map<String, dynamic> j) {
    final itens = [for (final i in (j['itens'] as List<dynamic>? ?? const [])) i as Map<String, dynamic>];
    return ResultadoExclusao(
      excluidos: _int(j['excluidos']),
      continuamPassageiros: itens.where((i) => i['resultado'] == 'VIROU_PASSAGEIRO').length,
      erros: [for (final i in itens) if (i['erro'] != null) '${i['erro']}'],
    );
  }

  String get resumo {
    final partes = <String>[
      excluidos == 1 ? '1 motorista excluído.' : '$excluidos motoristas excluídos.',
      if (continuamPassageiros > 0) '$continuamPassageiros continua(m) como passageiro(s).',
      if (erros.isNotEmpty) 'Não excluído(s): ${erros.toSet().join(' ')}',
    ];
    return partes.join(' ');
  }
}

class MotoristaCadastro {
  const MotoristaCadastro({
    required this.id,
    required this.nome,
    required this.telefone,
    required this.email,
    required this.status,
    required this.online,
    required this.veiculo,
    required this.placa,
    required this.categoria,
    required this.documentos,
    required this.cadastradoEm,
    required this.motivo,
  });

  final String id;
  final String nome;
  final String telefone;
  final String email;
  final String status;
  final bool online;
  final String veiculo;
  final String placa;
  final String categoria;
  final List<DocumentoFoto> documentos;
  final DateTime? cadastradoEm;
  final String? motivo;

  factory MotoristaCadastro.fromJson(Map<String, dynamic> j) {
    final u = j['user'] is Map ? j['user'] as Map : const {};
    final vs = j['vehicles'] is List ? j['vehicles'] as List : const [];
    final v = vs.isEmpty ? const {} : vs.first as Map;
    final docs = j['documents'] is List ? j['documents'] as List : const [];
    return MotoristaCadastro(
      id: _txt(j['id']),
      nome: _txt(u['name'], 'Motorista'),
      telefone: _txt(u['phone']),
      email: _txt(u['email']),
      status: _txt(j['status'], 'PENDING'),
      online: j['isOnline'] == true,
      veiculo: [v['brand'], v['model'], v['color']].where((x) => x != null && '$x'.isNotEmpty).join(' '),
      placa: _txt(v['plate']),
      categoria: _txt(v['category'], 'CARRO'),
      documentos: [for (final d in docs.whereType<Map<String, dynamic>>()) DocumentoFoto.fromJson(d)],
      cadastradoEm: _data(j['createdAt']),
      motivo: j['rejectionReason'] as String?,
    );
  }
}

String nomeDoStatusMotorista(String s) {
  switch (s) {
    case 'PENDING':
      return 'Pendente';
    case 'APPROVED':
      return 'Ativo';
    case 'SUSPENDED':
      return 'Suspenso';
    case 'BLOCKED':
      return 'Bloqueado';
    case 'REJECTED':
      return 'Recusado';
    default:
      return s;
  }
}

/// Detalhe do motorista (documentos, financeiro, carteira).
class MotoristaDetalhe {
  const MotoristaDetalhe({
    required this.base,
    required this.cpf,
    required this.cnh,
    required this.categoriaCnh,
    required this.validadeCnh,
    required this.modelo,
    required this.comissaoPercent,
    required this.taxaFixaCents,
    required this.mensalidadeCents,
    required this.mensalidadePagaAte,
    required this.saldoCents,
    required this.avatarUrl,
    required this.nota,
    required this.corridas,
    this.praca,
    this.pracaNome,
    this.tiposAprovados = const {},
    this.temRegraDePrazo = false,
    this.prazoDasFotos,
    this.fotosAtrasadas = false,
  });

  final MotoristaCadastro base;
  final String cpf;
  final String cnh;
  final String categoriaCnh;
  final DateTime? validadeCnh;
  final String modelo;
  final double? comissaoPercent;
  final int? taxaFixaCents;
  final int? mensalidadeCents;
  final DateTime? mensalidadePagaAte;
  final int saldoCents;
  final String? avatarUrl;
  final double nota;
  final int corridas;

  /// Cidade onde trabalha (varias cidades na mesma Central).
  final String? praca;
  final String? pracaNome;

  /// Tipos de documento que ja tem um aprovado (a foto nova de quem ja tem
  /// foto aprovada e uma troca: a aprovada vale ate a Central conferir).
  final Set<String> tiposAprovados;

  /// O servidor ja conhece o prazo das fotos (servidor antigo nao manda).
  final bool temRegraDePrazo;

  /// Ate quando enviar as fotos que faltam; null = sem prazo.
  final DateTime? prazoDasFotos;
  final bool fotosAtrasadas;

  /// Fotos que o aplicativo do motorista pede (a mesma lista da tela dele).
  static const fotosDoAplicativo = ['PROFILE_PHOTO', 'CNH_FRONT', 'CRLV', 'VEHICLE_FRONT', 'CRIMINAL_RECORD'];

  /// Falta: nunca enviada, ou a ultima foi recusada sem nenhuma aprovada.
  List<String> get fotosQueFaltam => [
        for (final tipo in fotosDoAplicativo)
          if (!tiposAprovados.contains(tipo) &&
              !base.documentos.any((d) => d.tipo == tipo && d.status != 'REJECTED'))
            tipo,
      ];

  factory MotoristaDetalhe.fromJson(Map<String, dynamic> j) {
    final u = j['user'] is Map ? j['user'] as Map : const {};
    final w = j['wallet'] is Map ? j['wallet'] as Map : const {};
    final docs = (j['documents'] is List ? j['documents'] as List : const []).whereType<Map<String, dynamic>>();
    // So a ultima foto de cada documento.
    final vistos = <String>{};
    final ultimos = <Map<String, dynamic>>[];
    for (final d in docs) {
      if (vistos.add(_txt(d['type']))) ultimos.add(d);
    }
    return MotoristaDetalhe(
      base: MotoristaCadastro.fromJson({...j, 'documents': ultimos}),
      cpf: _txt(j['cpf']),
      cnh: _txt(j['cnhNumber']),
      categoriaCnh: _txt(j['cnhCategory']),
      validadeCnh: _data(j['cnhExpiresAt']),
      modelo: _txt(j['financeModel'], 'PADRAO'),
      comissaoPercent: _num(j['customCommissionPercent']),
      taxaFixaCents: j['fixedFeeCents'] == null ? null : _int(j['fixedFeeCents']),
      mensalidadeCents: j['monthlyFeeCents'] == null ? null : _int(j['monthlyFeeCents']),
      mensalidadePagaAte: _data(j['monthlyPaidUntil']),
      saldoCents: _int(w['balanceCents']),
      avatarUrl: u['avatarUrl'] as String?,
      nota: _num(j['ratingAvg']) ?? 5,
      corridas: _int(j['totalRides']),
      praca: j['praca'] as String?,
      pracaNome: j['pracaNome'] as String?,
      tiposAprovados: {for (final d in docs) if (d['status'] == 'APPROVED') _txt(d['type'])},
      temRegraDePrazo: j.containsKey('fotosQueFaltam'),
      prazoDasFotos: _data(j['prazoDasFotos']),
      fotosAtrasadas: j['fotosAtrasadas'] == true,
    );
  }
}

class Passageiro {
  const Passageiro({
    required this.id,
    required this.nome,
    required this.telefone,
    required this.email,
    required this.bloqueado,
    required this.motivo,
    required this.corridas,
    required this.desde,
  });

  final String id;
  final String nome;
  final String telefone;
  final String email;
  final bool bloqueado;
  final String? motivo;
  final int corridas;
  final DateTime? desde;

  factory Passageiro.fromJson(Map<String, dynamic> j) => Passageiro(
        id: _txt(j['id']),
        nome: _txt(j['name'], 'Passageiro'),
        telefone: _txt(j['phone']),
        email: _txt(j['email']),
        bloqueado: j['status'] == 'BLOCKED',
        motivo: j['blockedReason'] as String?,
        corridas: _int(j['rides']),
        desde: _data(j['createdAt']),
      );
}

class RegistroBloqueio {
  const RegistroBloqueio({required this.acao, required this.motivo, required this.por, required this.quando});

  final String acao;
  final String motivo;
  final String por;
  final DateTime? quando;

  factory RegistroBloqueio.fromJson(Map<String, dynamic> j) => RegistroBloqueio(
        acao: _txt(j['action']) == 'BLOQUEIO' ? 'Bloqueado' : 'Desbloqueado',
        motivo: _txt(j['reason']),
        por: _txt(j['by'], 'Central'),
        quando: _data(j['at']),
      );
}

/// Valores de uma bandeira (em centavos e metros/segundos, como o servidor guarda).
class Bandeira {
  Bandeira(Map<String, dynamic> j)
      : inicio = _int(j['startHour']),
        fim = _int(j['endHour']),
        bandeiradaCents = _int(j['baseFareCents']),
        porKmCents = _int(j['perKmCents']),
        porMinutoCents = _int(j['perMinuteCents']),
        paradoCents = _int(j['waitingPerMinuteCents']),
        franquiaMetros = _int(j['freeDistanceMeters']),
        franquiaSegundos = _int(j['freeWaitingSeconds']),
        minimoCents = _int(j['minFareCents']),
        multaCents = _int(j['cancellationFeeCents']),
        comissao = _num(j['commissionPercent']) ?? 0;

  int inicio;
  int fim;
  int bandeiradaCents;
  int porKmCents;
  int porMinutoCents;
  int paradoCents;
  int franquiaMetros;
  int franquiaSegundos;
  int minimoCents;
  int multaCents;
  double comissao;

  Map<String, dynamic> toJson() => {
        'startHour': inicio,
        'endHour': fim,
        'baseFareCents': bandeiradaCents,
        'perKmCents': porKmCents,
        'perMinuteCents': porMinutoCents,
        'waitingPerMinuteCents': paradoCents,
        'freeDistanceMeters': franquiaMetros,
        'freeWaitingSeconds': franquiaSegundos,
        'minFareCents': minimoCents,
        'cancellationFeeCents': multaCents,
        'commissionPercent': comissao,
      };
}

/// Figuras que a categoria pode ter (o passageiro escolhe pelo desenho).
const iconesDeCategoria = ['carro', 'conforto', 'premium', 'moto', 'van'];

class Categoria {
  Categoria({
    required this.codigo,
    required this.nome,
    required this.ativa,
    required this.diurna,
    required this.noturna,
    this.icone = 'carro',
    this.descricao = '',
    this.capacidade = 4,
    this.multiplicador = 1,
    this.daCidade = false,
  });

  final String codigo;
  String nome;
  bool ativa;
  final Bandeira diurna;
  final Bandeira noturna;

  /// Etapa de categorias (29/10/2026): figura, texto curto, lugares e
  /// multiplicador da categoria (1 = normal).
  String icone;
  String descricao;
  int capacidade;
  double multiplicador;

  /// Com uma cidade escolhida: true = esta cidade tem valores proprios.
  final bool daCidade;

  factory Categoria.fromJson(Map<String, dynamic> j) {
    final codigo = _txt(j['codigo']);
    final moto = codigo.contains('MOTO');
    final icone = _txt(j['icone']);
    return Categoria(
      codigo: codigo,
      nome: _txt(j['nome']),
      ativa: j['ativa'] != false,
      diurna: Bandeira((j['diurna'] as Map).cast<String, dynamic>()),
      noturna: Bandeira((j['noturna'] as Map).cast<String, dynamic>()),
      icone: iconesDeCategoria.contains(icone) || icone == 'entrega' ? icone : (moto ? 'moto' : 'carro'),
      descricao: _txt(j['descricao']),
      capacidade: j['capacidade'] == null ? (moto ? 1 : 4) : _int(j['capacidade']),
      multiplicador: _num(j['multiplicador']) ?? 1,
      daCidade: j['daCidade'] == true,
    );
  }
}

class Zona {
  Zona({required this.nome, required this.centro, required this.raioKm, required this.multiplicador});

  String nome;
  Coords centro;
  double raioKm;
  double multiplicador;

  factory Zona.fromJson(Map<String, dynamic> j) => Zona(
        nome: _txt(j['nome']),
        centro: Coords(_num(j['latitude']) ?? 0, _num(j['longitude']) ?? 0),
        raioKm: _num(j['raioKm']) ?? 1,
        multiplicador: _num(j['multiplicador']) ?? 1,
      );

  Map<String, dynamic> toJson() => {
        'nome': nome,
        'latitude': centro.latitude,
        'longitude': centro.longitude,
        'raioKm': raioKm,
        'multiplicador': multiplicador,
      };
}

class Tarifas {
  Tarifas({required this.categorias, required this.multiplicadorCidade, required this.zonas, this.cobranca = 'TAXIMETRO', this.praca, this.versao});

  /// Quando as tarifas mudaram pela ultima vez: vai de volta ao salvar (se
  /// outra tela salvou depois, o servidor recusa em vez de gravar por cima).
  final String? versao;

  final List<Categoria> categorias;

  /// Cidade destes valores (null = padrao de todas as cidades).
  final String? praca;
  double multiplicadorCidade;
  final List<Zona> zonas;

  /// Como a corrida e cobrada: TAXIMETRO (valor corre pelo trajeto feito)
  /// ou FECHADO (o valor estimado no pedido).
  String cobranca;

  factory Tarifas.fromJson(Map<String, dynamic> j) {
    final m = j['multiplicador'] is Map ? j['multiplicador'] as Map : const {};
    return Tarifas(
      categorias: [
        for (final c in (j['categorias'] as List? ?? const []).whereType<Map<String, dynamic>>()) Categoria.fromJson(c),
      ],
      multiplicadorCidade: _num(m['cidade']) ?? 1,
      zonas: [for (final z in (m['zonas'] as List? ?? const []).whereType<Map<String, dynamic>>()) Zona.fromJson(z)],
      cobranca: j['cobranca'] == 'FECHADO' ? 'FECHADO' : 'TAXIMETRO',
      praca: j['praca'] as String?,
      versao: j['versao'] as String?,
    );
  }
}

class Saque {
  const Saque({
    required this.id,
    required this.motorista,
    required this.telefone,
    required this.chavePix,
    required this.valorCents,
    required this.saldoCents,
    required this.status,
    required this.motivo,
    required this.pedidoEm,
    required this.feitoEm,
  });

  final String id;
  final String motorista;
  final String? telefone;
  final String chavePix;
  final int valorCents;
  final int saldoCents;
  final String status;
  final String? motivo;
  final DateTime? pedidoEm;
  final DateTime? feitoEm;

  bool get aberto => status == 'REQUESTED' || status == 'PROCESSING';

  String get situacao => switch (status) {
        'PAID' => 'Pago',
        'FAILED' => 'Recusado',
        _ => 'Aguardando',
      };

  factory Saque.fromJson(Map<String, dynamic> j) => Saque(
        id: _txt(j['id']),
        motorista: _txt(j['driverName'], 'Motorista'),
        telefone: j['driverPhone'] as String?,
        chavePix: _txt(j['pixKey']),
        valorCents: _int(j['amountCents']),
        saldoCents: _int(j['balanceCents']),
        status: _txt(j['status']),
        motivo: j['failureReason'] as String?,
        pedidoEm: _data(j['requestedAt']),
        feitoEm: _data(j['processedAt']),
      );
}

class Receitas {
  const Receitas({
    required this.dinheiroCents,
    required this.pixAppCents,
    required this.totalCents,
    required this.comissaoCents,
    this.mensalidadesCents = 0,
    this.ganhoCentralCents = 0,
    required this.cuponsCents,
    required this.corridas,
    required this.saquesPagosCents,
    required this.creditosVendidosCents,
    required this.porForma,
  });

  final int dinheiroCents;
  final int pixAppCents;
  final int totalCents;
  final int comissaoCents;

  /// Mensalidades descontadas das carteiras no periodo.
  final int mensalidadesCents;

  /// Ganho da Central no periodo: comissoes + mensalidades.
  final int ganhoCentralCents;
  final int cuponsCents;
  final int corridas;
  final int saquesPagosCents;
  final int creditosVendidosCents;
  final List<(String, int, int)> porForma;

  factory Receitas.fromJson(Map<String, dynamic> j) => Receitas(
        dinheiroCents: _int(j['cashCents']),
        pixAppCents: _int(j['pixAndAppCents']),
        totalCents: _int(j['totalCents']),
        comissaoCents: _int(j['commissionCents']),
        mensalidadesCents: _int(j['monthlyFeesCents']),
        ganhoCentralCents: j['centralRevenueCents'] == null ? _int(j['commissionCents']) : _int(j['centralRevenueCents']),
        cuponsCents: _int(j['couponCents']),
        corridas: _int(j['rides']),
        saquesPagosCents: _int(j['payoutsPaidCents']),
        creditosVendidosCents: _int(j['creditsSoldCents']),
        porForma: [
          for (final f in (j['byPaymentMethod'] as List? ?? const []).whereType<Map>())
            (_txt(f['paymentMethodType']), _int(f['rides']), _int(f['totalCents'])),
        ],
      );
}

String nomeDoPagamento(String tipo) => switch (tipo) {
      'CASH' => 'Dinheiro',
      'PIX' => 'PIX',
      'CREDIT_CARD' => 'Cartão de crédito',
      'DEBIT_CARD' => 'Cartão de débito',
      'WALLET' => 'Carteira',
      _ => tipo,
    };

class ContatoSos {
  const ContatoSos(this.nome, this.telefone);
  final String nome;
  final String telefone;
}

class AlertaSos {
  const AlertaSos({
    required this.id,
    required this.quem,
    required this.telefone,
    required this.papel,
    required this.posicao,
    required this.criadoEm,
    required this.atualizadoEm,
    required this.contatos,
    required this.corridaCodigo,
    required this.corridaStatus,
    required this.embarque,
    required this.destino,
    required this.passageiro,
    required this.telefonePassageiro,
    required this.motorista,
    required this.telefoneMotorista,
    required this.veiculo,
    required this.resolvido,
    required this.nota,
    this.posicaoAntiga = false,
  });

  final String id;
  final String quem;
  final String? telefone;
  final String papel;
  final Coords? posicao;

  /// [posicao] e a ultima conhecida do aparelho, nao a do momento do SOS.
  final bool posicaoAntiga;
  final DateTime? criadoEm;
  final DateTime? atualizadoEm;
  final List<ContatoSos> contatos;
  final String? corridaCodigo;
  final String? corridaStatus;
  final String? embarque;
  final String? destino;
  final String? passageiro;
  final String? telefonePassageiro;
  final String? motorista;
  final String? telefoneMotorista;
  final String? veiculo;
  final bool resolvido;
  final String? nota;

  String get papelNome => papel == 'DRIVER' ? 'Motorista' : 'Passageiro';

  factory AlertaSos.fromJson(Map<String, dynamic> j) {
    final w = j['who'] is Map ? j['who'] as Map : const {};
    final r = j['ride'] is Map ? j['ride'] as Map : null;
    final lat = _num(j['latitude']);
    final lng = _num(j['longitude']);
    return AlertaSos(
      id: _txt(j['id']),
      quem: _txt(w['name'], 'Usuário'),
      telefone: w['phone'] as String?,
      papel: _txt(w['role'], 'PASSENGER'),
      posicao: lat != null && lng != null ? Coords(lat, lng) : null,
      posicaoAntiga: j['staleLocation'] == true,
      criadoEm: _data(j['createdAt']),
      atualizadoEm: _data(j['updatedAt']),
      contatos: [
        for (final c in (j['emergencyContacts'] as List? ?? const []).whereType<Map>())
          ContatoSos(_txt(c['name'], 'Contato'), _txt(c['phone'])),
      ],
      corridaCodigo: r?['code'] as String?,
      corridaStatus: r?['status'] as String?,
      embarque: r?['pickupAddress'] as String?,
      destino: r?['dropoffAddress'] as String?,
      passageiro: (r?['passenger'] as Map?)?['name'] as String?,
      telefonePassageiro: (r?['passenger'] as Map?)?['phone'] as String?,
      motorista: (r?['driver'] as Map?)?['name'] as String?,
      telefoneMotorista: (r?['driver'] as Map?)?['phone'] as String?,
      veiculo: r?['vehicle'] as String?,
      resolvido: j['resolved'] == true,
      nota: j['note'] as String?,
    );
  }
}

class Lugar {
  const Lugar(this.endereco, this.detalhe, this.coords);
  final String endereco;
  final String detalhe;
  final Coords coords;

  factory Lugar.fromJson(Map<String, dynamic> j) => Lugar(
        _txt(j['address']),
        _txt(j['detail']),
        Coords(_num(j['latitude']) ?? 0, _num(j['longitude']) ?? 0),
      );
}

class Cupom {
  const Cupom({
    required this.id,
    required this.codigo,
    required this.descricao,
    required this.percentual,
    required this.valor,
    required this.usados,
    required this.limite,
    required this.porPessoa,
    required this.minimoCents,
    required this.validoAte,
    required this.ativo,
  });

  final String id;
  final String codigo;
  final String descricao;
  final bool percentual;
  final int valor;
  final int usados;
  final int limite;
  final int porPessoa;
  final int minimoCents;
  final DateTime? validoAte;
  final bool ativo;

  factory Cupom.fromJson(Map<String, dynamic> j) => Cupom(
        id: _txt(j['id']),
        codigo: _txt(j['code']),
        descricao: _txt(j['description']),
        percentual: j['discountType'] == 'PERCENT',
        valor: _int(j['discountValue']),
        usados: _int(j['usedCount']),
        limite: _int(j['maxUses']),
        porPessoa: _int(j['maxUsesPerUser']),
        minimoCents: _int(j['minFareCents']),
        validoAte: _data(j['expiresAt']),
        ativo: j['isActive'] != false,
      );
}

// ---------------------------------------------------------------------------
// Chamadas ao servidor
// ---------------------------------------------------------------------------

/// Dados pessoais de um passageiro ou motorista (Central muda direto).
class DadosPessoais {
  DadosPessoais({required this.userId, required this.motorista, required this.dados});

  final String userId;
  final bool motorista;

  /// name, phone, email, endereco, cpf, birthDate e, do motorista, pixKey,
  /// cnhNumber, cnhCategory, cnhExpiresAt (datas em AAAA-MM-DD).
  final Map<String, String?> dados;

  factory DadosPessoais.fromJson(Map<String, dynamic> j) => DadosPessoais(
        userId: j['userId'] as String? ?? '',
        motorista: j['motorista'] == true,
        dados: {for (final e in ((j['dados'] as Map?) ?? const {}).entries) '${e.key}': e.value?.toString()},
      );
}

class MudancaDeDado {
  MudancaDeDado({required this.rotulo, this.de, this.para});

  final String rotulo;
  final String? de;
  final String? para;

  factory MudancaDeDado.fromJson(Map<String, dynamic> j) =>
      MudancaDeDado(rotulo: j['rotulo'] as String? ?? '', de: j['de']?.toString(), para: j['para']?.toString());
}

/// Pedido do motorista para mudar os dados: so vale depois de aprovado.
class PedidoDeAlteracao {
  PedidoDeAlteracao({required this.userId, required this.nome, required this.telefone, this.pedidaEm, required this.mudancas});

  final String userId;
  final String nome;
  final String telefone;
  final DateTime? pedidaEm;
  final List<MudancaDeDado> mudancas;

  factory PedidoDeAlteracao.fromJson(Map<String, dynamic> j) => PedidoDeAlteracao(
        userId: j['userId'] as String? ?? '',
        nome: j['nome'] as String? ?? '',
        telefone: j['telefone'] as String? ?? '',
        pedidaEm: DateTime.tryParse('${j['pedidaEm'] ?? ''}')?.toLocal(),
        mudancas: [
          for (final m in (j['mudancas'] as List? ?? const []).whereType<Map<String, dynamic>>()) MudancaDeDado.fromJson(m),
        ],
      );
}

/// Painel ao vivo (Evandro, 11/10/2026, no modelo da Central do Motocas):
/// motoristas por situacao, no mapa e em lista, e as corridas de hoje.
class PainelAoVivo {
  const PainelAoVivo({
    this.livres = 0,
    this.aCaminho = 0,
    this.noEmbarque = 0,
    this.emViagem = 0,
    this.offline = 0,
    this.motoristas = const [],
    this.corridasHoje = const [],
  });

  final int livres;
  final int aCaminho;
  final int noEmbarque;
  final int emViagem;
  final int offline;
  final List<MotoristaAoVivo> motoristas;
  final List<CorridaDoDia> corridasHoje;

  factory PainelAoVivo.fromJson(Map<String, dynamic> j) {
    final c = (j['counts'] as Map?)?.cast<String, dynamic>() ?? const {};
    return PainelAoVivo(
      livres: _int(c['livres']),
      aCaminho: _int(c['aCaminho']),
      noEmbarque: _int(c['noEmbarque']),
      emViagem: _int(c['emViagem']),
      offline: _int(c['offline']),
      motoristas: [
        for (final m in (j['drivers'] as List? ?? const []).whereType<Map<String, dynamic>>()) MotoristaAoVivo.fromJson(m),
      ],
      corridasHoje: [
        for (final r in (j['ridesToday'] as List? ?? const []).whereType<Map<String, dynamic>>()) CorridaDoDia.fromJson(r),
      ],
    );
  }
}

/// LIVRE, A_CAMINHO, NO_EMBARQUE, EM_VIAGEM ou OFFLINE.
class MotoristaAoVivo {
  const MotoristaAoVivo({
    required this.id,
    required this.nome,
    this.telefone,
    required this.situacao,
    this.veiculo = '',
    this.cor = '',
    this.placa = '',
    this.categoria = 'CARRO',
    this.moto = false,
    this.nota = 5,
    this.posicao,
    this.vistoEm,
    this.corridaCodigo,
    this.corridaPassageiro,
    this.servico,
    this.origemDoServico,
    this.comercio,
    this.sos = false,
  });

  final String id;
  final String nome;
  final String? telefone;
  final String situacao;

  /// PASSAGEIRO, ENTREGA ou COMERCIO (null = livre/offline).
  final String? servico;
  final String? origemDoServico;
  final String? comercio;
  final bool sos;
  final String veiculo;
  final String cor;
  final String placa;
  final String categoria;
  final bool moto;
  final double nota;
  final Coords? posicao;
  final DateTime? vistoEm;
  final String? corridaCodigo;
  final String? corridaPassageiro;

  String get primeiroNome => nome.trim().split(RegExp(r'\s+')).first;

  factory MotoristaAoVivo.fromJson(Map<String, dynamic> j) {
    final lat = (j['latitude'] as num?)?.toDouble();
    final lng = (j['longitude'] as num?)?.toDouble();
    final r = (j['ride'] as Map?)?.cast<String, dynamic>();
    return MotoristaAoVivo(
      id: '${j['driverId'] ?? ''}',
      nome: (j['name'] as String?)?.trim().isNotEmpty == true ? j['name'] as String : 'Motorista',
      telefone: j['phone'] as String?,
      situacao: '${j['situacao'] ?? 'OFFLINE'}',
      veiculo: '${j['vehicle'] ?? ''}',
      cor: '${j['color'] ?? ''}',
      placa: '${j['plate'] ?? ''}',
      categoria: '${j['category'] ?? 'CARRO'}',
      moto: j['moto'] == true,
      nota: (j['rating'] as num?)?.toDouble() ?? 5,
      posicao: lat != null && lng != null ? Coords(lat, lng) : null,
      vistoEm: DateTime.tryParse('${j['lastSeenAt'] ?? ''}')?.toLocal(),
      corridaCodigo: r?['code'] as String?,
      corridaPassageiro: r?['passengerName'] as String?,
      servico: j['servico'] as String?,
      origemDoServico: j['origemDoServico'] as String?,
      comercio: j['comercio'] as String?,
      sos: j['sos'] == true,
    );
  }
}

/// Corrida de hoje (qualquer situacao) para a lista do painel ao vivo.
class CorridaDoDia {
  const CorridaDoDia({
    required this.id,
    required this.codigo,
    required this.status,
    this.moto = false,
    this.pedidaEm,
    this.valorCents = 0,
    this.embarque = '',
    this.destino = '',
    this.passageiro = '',
    this.passageiroTelefone,
    this.motorista,
    this.placa,
    this.servico = 'PASSAGEIRO',
    this.origemDoServico,
    this.comercio,
  });

  final String id;
  final String codigo;
  final String status;
  final String servico;
  final String? origemDoServico;
  final String? comercio;
  final bool moto;
  final DateTime? pedidaEm;
  final int valorCents;
  final String embarque;
  final String destino;
  final String passageiro;
  final String? passageiroTelefone;
  final String? motorista;
  final String? placa;

  factory CorridaDoDia.fromJson(Map<String, dynamic> j) => CorridaDoDia(
        id: '${j['id'] ?? ''}',
        codigo: '${j['code'] ?? ''}',
        status: '${j['status'] ?? ''}',
        moto: j['moto'] == true,
        pedidaEm: DateTime.tryParse('${j['requestedAt'] ?? ''}')?.toLocal(),
        valorCents: _int(j['fareCents']),
        embarque: '${j['pickupAddress'] ?? ''}',
        destino: '${j['dropoffAddress'] ?? ''}',
        passageiro: (j['passengerName'] as String?)?.trim().isNotEmpty == true ? j['passengerName'] as String : 'Passageiro',
        passageiroTelefone: j['passengerPhone'] as String?,
        motorista: j['driverName'] as String?,
        placa: j['driverPlate'] as String?,
        servico: '${j['servico'] ?? 'PASSAGEIRO'}',
        origemDoServico: j['origemDoServico'] as String?,
        comercio: j['comercio'] as String?,
      );
}

/// Pedido de exclusao de conta feito pela pagina da internet.
class PedidoDeExclusao {
  PedidoDeExclusao({required this.id, required this.contato, this.motivo, this.criadoEm, this.conta});

  final String id;
  final String contato;
  final String? motivo;
  final DateTime? criadoEm;

  /// Conta achada com aquele telefone ou e-mail (null = nenhuma).
  final ContaDoPedido? conta;

  factory PedidoDeExclusao.fromJson(Map<String, dynamic> j) => PedidoDeExclusao(
        id: '${j['id'] ?? ''}',
        contato: '${j['contato'] ?? ''}',
        motivo: (j['motivo'] as String?)?.trim().isNotEmpty == true ? j['motivo'] as String : null,
        criadoEm: DateTime.tryParse('${j['createdAt'] ?? ''}')?.toLocal(),
        conta: j['conta'] is Map<String, dynamic> ? ContaDoPedido.fromJson(j['conta'] as Map<String, dynamic>) : null,
      );
}

class ContaDoPedido {
  ContaDoPedido({required this.userId, required this.nome, this.telefone, this.email, this.motorista = false});

  final String userId;
  final String nome;
  final String? telefone;
  final String? email;
  final bool motorista;

  factory ContaDoPedido.fromJson(Map<String, dynamic> j) => ContaDoPedido(
        userId: '${j['userId'] ?? ''}',
        nome: (j['nome'] as String?)?.trim().isNotEmpty == true ? j['nome'] as String : 'Sem nome',
        telefone: j['telefone'] as String?,
        email: j['email'] as String?,
        motorista: j['motorista'] == true,
      );
}

class PainelApi {
  PainelApi([ApiClient? client]) : _c = client ?? ApiClient();

  final ApiClient _c;

  /// Cidade escolhida pelo dono no topo da Central (null = todas). O
  /// operador de uma cidade nao escolhe: o servidor mostra so a dele.
  String? praca;

  Map<String, String> get _naPraca => praca == null ? const {} : {'praca': praca!};

  /// Cliente do servidor (usado tambem pela tela de carteiras).
  ApiClient get cliente => _c;

  List<Map<String, dynamic>> _lista(Object? data) {
    if (data is List) return data.whereType<Map<String, dynamic>>().toList();
    if (data is Map && data['items'] is List) return (data['items'] as List).whereType<Map<String, dynamic>>().toList();
    return const [];
  }

  // Visao geral e despacho
  Future<Indicadores> indicadores() async =>
      Indicadores.fromJson(await _c.request('GET', '/admin/overview', query: _naPraca) as Map<String, dynamic>);

  Future<List<CorridaAtiva>> corridas() async =>
      [for (final j in _lista(await _c.request('GET', '/admin/rides/active', query: _naPraca))) CorridaAtiva.fromJson(j)];

  /// Motoristas online do mais perto ao mais longe. [todos]: tambem os
  /// offline (mapa da Central, cinza na ultima posicao).
  Future<List<MotoristaOnline>> motoristasOnline(Coords perto, {bool todos = false}) async => [
        for (final j in _lista(await _c.request('GET', '/admin/dispatch/drivers', query: {
          'lat': '${perto.latitude}',
          'lng': '${perto.longitude}',
          if (todos) 'todos': '1',
          ..._naPraca,
        })))
          MotoristaOnline.fromJson(j),
      ];

  Future<String> criarCorrida(Map<String, dynamic> dados) async {
    final r = await _c.request('POST', '/admin/rides', body: dados) as Map<String, dynamic>;
    return _txt(r['rideId']);
  }

  // Entrega manual lancada pela Central (13/11/2026): o servidor confere tudo e calcula o preco.
  Future<Map<String, dynamic>> buscarLojaParaEntrega(String busca) async =>
      await _c.request('POST', '/admin/manual-deliveries/buscar', body: {'busca': busca.trim()}) as Map<String, dynamic>;

  Future<Map<String, dynamic>> perfilDaLojaParaEntrega(String id) async =>
      await _c.request('GET', '/admin/manual-deliveries/estabelecimentos/$id') as Map<String, dynamic>;

  Future<Map<String, dynamic>> cotarEntregaDaCentral(Map<String, dynamic> corpo) async =>
      await _c.request('POST', '/admin/manual-deliveries/cotar', body: corpo) as Map<String, dynamic>;

  Future<Map<String, dynamic>> lancarEntregaDaCentral(Map<String, dynamic> corpo) async =>
      await _c.request('POST', '/admin/manual-deliveries', body: corpo) as Map<String, dynamic>;

  // Estabelecimento NAO cadastrado (entrega avulsa): mesmo preco oficial e mesmo despacho, sem loja por tras.
  Future<Map<String, dynamic>> cotarEntregaAvulsaDaCentral(Map<String, dynamic> corpo) async =>
      await _c.request('POST', '/admin/manual-deliveries/avulsa/cotar', body: corpo) as Map<String, dynamic>;

  Future<Map<String, dynamic>> lancarEntregaAvulsaDaCentral(Map<String, dynamic> corpo) async =>
      await _c.request('POST', '/admin/manual-deliveries/avulsa', body: corpo) as Map<String, dynamic>;

  Future<void> enviarParaMotorista(String rideId, String driverId) =>
      _c.request('POST', '/admin/rides/$rideId/assign', body: {'driverId': driverId});

  Future<void> cancelarCorrida(String rideId, String motivo) =>
      _c.request('POST', '/admin/rides/$rideId/cancel', body: {'reason': motivo});

  /// Busca de endereco. [brasilTodo]: so para "Abrir cidade nova" (a busca
  /// normal fica na regiao de operacao).
  Future<List<Lugar>> buscarEndereco(String texto, Coords perto, {bool brasilTodo = false}) async {
    UsoLocal.contar('buscas');
    return [
        for (final j in _lista(await _c.request('GET', '/geo/search', query: {
          'q': texto,
          'lat': '${perto.latitude}',
          'lng': '${perto.longitude}',
          if (brasilTodo) 'ampla': '1',
        })))
          Lugar.fromJson(j),
      ];
  }

  // Motoristas
  Future<List<MotoristaCadastro>> motoristas(String status) async => [
        for (final j in _lista(await _c.request('GET', '/admin/drivers', query: {'status': status, 'limit': '100', ..._naPraca})))
          MotoristaCadastro.fromJson(j),
      ];

  Future<MotoristaDetalhe> motorista(String id) async =>
      MotoristaDetalhe.fromJson(await _c.request('GET', '/admin/drivers/$id') as Map<String, dynamic>);

  /// Exclui motoristas (um ou varios). Corridas ja feitas ficam no historico.
  Future<ResultadoExclusao> excluirMotoristas(List<String> ids) async =>
      ResultadoExclusao.fromJson(await _c.request('POST', '/admin/drivers/excluir', body: {'ids': ids}) as Map<String, dynamic>);

  Future<void> mudarStatusMotorista(String id, String status, String motivo, {int? prazoDiasFotos}) =>
      _c.request('PATCH', '/admin/drivers/$id/review', body: {
        'status': status,
        'reason': motivo,
        if (status == 'APPROVED') 'presentialCheck': true,
        if (prazoDiasFotos != null) 'prazoDiasFotos': prazoDiasFotos,
      });

  /// A Central poe ou troca a foto do motorista (ja entra aprovada).
  /// Devolve o endereco da foto nova.
  Future<String?> fotoDoMotorista(String id, String mime, String base64) async {
    final r = await _c.request('POST', '/admin/drivers/$id/foto', body: {'mime': mime, 'dados': base64});
    return r is Map ? r['avatarUrl'] as String? : null;
  }

  // Carros do motorista (09/10/2026)
  List<CarroDoMotorista> _carros(dynamic r) =>
      [for (final j in (r is List ? r : const <dynamic>[]).whereType<Map<String, dynamic>>()) CarroDoMotorista.fromJson(j)];

  Future<List<CarroDoMotorista>> carrosDoMotorista(String driverId) async =>
      _carros(await _c.request('GET', '/admin/drivers/$driverId/vehicles'));

  Future<List<CarroDoMotorista>> cadastrarCarro(String driverId, Map<String, dynamic> dados) async =>
      _carros(await _c.request('POST', '/admin/drivers/$driverId/vehicles', body: dados));

  Future<List<CarroDoMotorista>> revisarCarro(String id, bool aprovar, [String? motivo]) async => _carros(
      await _c.request('PATCH', '/admin/vehicles/$id/review', body: {'aprovar': aprovar, if (motivo != null) 'motivo': motivo}));

  /// Frota da cidade (telas Motos e Carros). [tipo]: MOTO ou CARRO.
  Future<FrotaLista> frota({String? tipo, String? busca, String? situacao}) async => FrotaLista.fromJson(
      await _c.request('GET', '/admin/frota', query: {
        if (tipo != null) 'tipo': tipo,
        if (busca != null && busca.trim().isNotEmpty) 'busca': busca.trim(),
        if (situacao != null) 'situacao': situacao,
        ..._naPraca,
      }) as Map<String, dynamic>);

  /// Suspende (motivo obrigatorio) ou reativa o veiculo; nao mexe nas permissoes da cidade.
  Future<List<CarroDoMotorista>> suspenderCarro(String id, bool suspender, [String? motivo]) async => _carros(
      await _c.request('PATCH', '/admin/vehicles/$id/suspensao', body: {'suspender': suspender, if (motivo != null) 'motivo': motivo}));

  /// Anota (ou, com null, limpa) a validade do CRLV; so registro, nao bloqueia o carro.
  Future<void> validadeDoCrlv(String id, String? validade) =>
      _c.request('PATCH', '/admin/vehicles/$id/validade-crlv', body: {'validade': validade});

  Future<List<CarroDoMotorista>> usarCarro(String id) async => _carros(await _c.request('POST', '/admin/vehicles/$id/usar'));

  Future<List<CarroDoMotorista>> editarCarro(String id, Map<String, dynamic> dados) async =>
      _carros(await _c.request('PATCH', '/admin/vehicles/$id', body: dados));

  Future<List<CarroDoMotorista>> removerCarro(String id) async => _carros(await _c.request('DELETE', '/admin/vehicles/$id'));

  Future<List<CarroDoMotorista>> fotoDoCarro(String id, String tipo, String mime, String base64) async => _carros(
      await _c.request('POST', '/admin/vehicles/$id/foto', body: {'tipo': tipo, 'mime': mime, 'dados': base64}));

  Future<void> avaliarDocumento(String documentoId, bool aprovado, String? motivo) =>
      _c.request('PATCH', '/admin/documents/$documentoId/review', body: {
        'status': aprovado ? 'APPROVED' : 'REJECTED',
        if (!aprovado) 'rejectionReason': motivo,
      });

  Future<void> modeloFinanceiro(String id, Map<String, dynamic> dados) =>
      _c.request('PATCH', '/admin/drivers/$id/finance', body: dados);

  Future<void> categoriaDoVeiculo(String id, String categoria) =>
      _c.request('PATCH', '/admin/drivers/$id/category', body: {'category': categoria});

  /// Cadastro de motorista pela Central (ja com carro; aprovado se pedido).
  Future<({String id, bool contaExistente})> cadastrarMotorista(Map<String, dynamic> dados) async {
    final r = await _c.request('POST', '/admin/drivers', body: dados) as Map<String, dynamic>;
    return (id: r['id'] as String? ?? '', contaExistente: r['contaExistente'] == true);
  }

  Future<void> creditarCarteira(String id, int cents, String descricao) =>
      _c.request('POST', '/admin/drivers/$id/wallet/credit', body: {'amountCents': cents, 'description': descricao});

  // Passageiros
  /// Exclui passageiros (sem historico: sai de vez; com corridas: so os
  /// dados pessoais). So o dono.
  Future<ExclusaoDePassageiros> excluirPassageiros(List<String> ids) async => ExclusaoDePassageiros.fromJson(
      await _c.request('POST', '/admin/passengers/excluir', body: {'ids': ids}) as Map<String, dynamic>);

  Future<List<Passageiro>> passageiros(String busca, {bool soBloqueados = false}) async => [
        for (final j in _lista(await _c.request('GET', '/admin/passengers', query: {
          if (busca.trim().isNotEmpty) 'search': busca.trim(),
          if (soBloqueados) 'status': 'BLOCKED',
        })))
          Passageiro.fromJson(j),
      ];

  Future<List<RegistroBloqueio>> historicoPassageiro(String id) async {
    final r = await _c.request('GET', '/admin/passengers/$id/history') as Map<String, dynamic>;
    return [for (final h in (r['history'] as List? ?? const []).whereType<Map<String, dynamic>>()) RegistroBloqueio.fromJson(h)];
  }

  /// Celular perdido ou vendido: derruba a conta de todos os aparelhos na
  /// hora. [id] = conta ou motorista. Devolve quantas sessoes foram fechadas.
  Future<int> desconectarAparelhos(String id) async {
    final r = await _c.request('POST', '/admin/usuarios/$id/desconectar') as Map<String, dynamic>;
    return (r['sessoesEncerradas'] as num?)?.toInt() ?? 0;
  }

  /// Aparelhos que ja entraram na conta (Requisicao 1, 11/11/2026). So o dono.
  Future<List<AparelhoDaConta>> aparelhos(String id) async {
    final r = await _c.request('GET', '/admin/usuarios/$id/aparelhos');
    return [for (final a in (r as List? ?? const []).whereType<Map<String, dynamic>>()) AparelhoDaConta.fromJson(a)];
  }

  /// Desconecta UM aparelho; os outros da conta continuam. Devolve as sessoes fechadas.
  Future<int> desconectarAparelho(String id, String aparelhoId) async {
    final r = await _c.request('POST', '/admin/usuarios/$id/aparelhos/$aparelhoId/desconectar') as Map<String, dynamic>;
    return (r['sessoesEncerradas'] as num?)?.toInt() ?? 0;
  }

  /// R3 (11/11/2026): quem perdeu o telefone E o e-mail. So o dono, depois
  /// de conferir o documento com foto. Nada do documento e enviado: so o tipo
  /// e as conferencias. Devolve (liberada, o que faltou conferir).
  Future<(bool, List<String>)> recuperarAcesso(
    String id, {
    required String motivo,
    required String documento,
    required bool foto,
    required bool nome,
    required bool cpf,
    bool? cnh,
    required String novoEmail,
    String? novoTelefone,
  }) async {
    final r = await _c.request('POST', '/admin/usuarios/$id/recuperar-acesso', body: {
      'motivo': motivo,
      'documento': documento,
      'conferencias': {'fotoConfere': foto, 'nomeConfere': nome, 'cpfConfere': cpf, if (cnh != null) 'cnhConfere': cnh},
      'novoEmail': novoEmail,
      if (novoTelefone != null && novoTelefone.isNotEmpty) 'novoTelefone': novoTelefone,
    }) as Map<String, dynamic>;
    return (r['liberada'] == true, [for (final f in (r['faltaram'] as List? ?? const [])) f.toString()]);
  }

  Future<void> bloquearPassageiro(String id, bool bloquear, String motivo) =>
      _c.request('PATCH', '/admin/passengers/$id/block', body: {'blocked': bloquear, 'reason': motivo});

  // Dados pessoais (Evandro, 10/10/2026): a Central muda os dados de
  // qualquer um e aprova os pedidos dos motoristas. [id] = conta ou motorista.
  Future<DadosPessoais> dadosDaPessoa(String id) async =>
      DadosPessoais.fromJson(await _c.request('GET', '/admin/dados/pessoas/$id') as Map<String, dynamic>);

  Future<DadosPessoais> editarDados(String id, Map<String, String> mudou) async =>
      DadosPessoais.fromJson(await _c.request('PATCH', '/admin/dados/pessoas/$id', body: mudou) as Map<String, dynamic>);

  Future<List<PedidoDeAlteracao>> alteracoesPendentes() async =>
      [for (final j in _lista(await _c.request('GET', '/admin/dados/alteracoes'))) PedidoDeAlteracao.fromJson(j)];

  Future<void> aprovarAlteracao(String userId) => _c.request('POST', '/admin/dados/alteracoes/$userId/aprovar', body: {});

  Future<void> recusarAlteracao(String userId, String motivo) =>
      _c.request('POST', '/admin/dados/alteracoes/$userId/recusar', body: {'motivo': motivo});

  /// Painel ao vivo: motoristas por situacao e as corridas de hoje (por cidade).
  Future<PainelAoVivo> aoVivo() async =>
      PainelAoVivo.fromJson(await _c.request('GET', '/admin/ao-vivo', query: _naPraca) as Map<String, dynamic>);

  // Pedidos de exclusao de conta pela pagina da internet (11/10/2026).
  Future<List<PedidoDeExclusao>> pedidosDeExclusao() async =>
      [for (final j in _lista(await _c.request('GET', '/admin/exclusoes'))) PedidoDeExclusao.fromJson(j)];

  Future<void> excluirContaDoPedido(String id) => _c.request('POST', '/admin/exclusoes/$id/excluir', body: {});

  /// [como]: SEM_CONTA (nao achou a conta) ou RESOLVIDO.
  Future<void> resolverPedidoDeExclusao(String id, String como, {String? observacao}) => _c.request(
        'POST',
        '/admin/exclusoes/$id/resolver',
        body: {'como': como, if (observacao != null && observacao.trim().isNotEmpty) 'observacao': observacao.trim()},
      );

  // Tarifas
  /// Tarifas e categorias. Com [cidade]: os valores daquela cidade (o que nao
  /// foi ajustado nela vem do padrao).
  Future<Tarifas> tarifas({String? cidade}) async => Tarifas.fromJson(
      await _c.request('GET', '/admin/tariffs', query: cidade == null ? const {} : {'praca': cidade}) as Map<String, dynamic>);

  /// Salva a categoria. Com [cidade]: so naquela cidade (ligada,
  /// multiplicador e valores); sem: o padrao, com nome, figura e texto.
  Future<Tarifas> salvarCategoria(String codigo, Categoria c, {String? cidade, String? versao}) async => Tarifas.fromJson(await _c.request(
        'PUT',
        '/admin/tariffs/categoria/$codigo',
        query: cidade == null ? const {} : {'praca': cidade},
        body: {
          'nome': c.nome,
          'ativa': c.ativa,
          'diurna': c.diurna.toJson(),
          'noturna': c.noturna.toJson(),
          'multiplicador': c.multiplicador,
          // Nome, figura, texto e lugares: no padrao, ou ao criar a categoria.
          if (cidade == null || codigo == 'NOVA') ...{'icone': c.icone, 'descricao': c.descricao, 'capacidade': c.capacidade},
          if (versao != null) 'versao': versao,
        },
      ) as Map<String, dynamic>);

  /// A categoria volta aos valores padrao nesta cidade.
  Future<Tarifas> voltarCategoriaAoPadrao(String codigo, String cidade) async => Tarifas.fromJson(
      await _c.request('DELETE', '/admin/tariffs/categoria/$codigo', query: {'praca': cidade}) as Map<String, dynamic>);

  /// Pedidos de categoria dos motoristas (da cidade do operador).
  Future<List<PedidoDeCategoria>> pedidosDeCategoria() async =>
      [for (final j in _lista(await _c.request('GET', '/admin/vehicles/category-requests'))) PedidoDeCategoria.fromJson(j)];

  /// Aprova (passa a valer) ou recusa (motivo obrigatorio) a categoria pedida.
  Future<List<CarroDoMotorista>> revisarCategoria(String carroId, bool aprovar, [String? motivo]) async => _carros(await _c.request(
      'PATCH', '/admin/vehicles/$carroId/category-review', body: {'aprovar': aprovar, if (motivo != null) 'motivo': motivo}));

  Future<Tarifas> salvarCobranca(String modo) async => Tarifas.fromJson(
      await _c.request('PUT', '/admin/tariffs/cobranca', body: {'modo': modo}) as Map<String, dynamic>);

  Future<Tarifas> salvarMultiplicador(double cidade, List<Zona> zonas) async => Tarifas.fromJson(await _c.request(
        'PUT',
        '/admin/tariffs/multiplicador',
        body: {'cidade': cidade, 'zonas': [for (final z in zonas) z.toJson()]},
      ) as Map<String, dynamic>);

  // Financeiro
  Future<List<Saque>> saques() async =>
      [for (final j in _lista(await _c.request('GET', '/admin/payouts', query: _naPraca))) Saque.fromJson(j)];

  Future<void> decidirSaque(String id, bool pago, [String? motivo]) =>
      _c.request('PATCH', '/admin/payouts/$id', body: {'paid': pago, if (motivo != null) 'reason': motivo});

  Future<Receitas> receitas(int dias) async =>
      Receitas.fromJson(await _c.request('GET', '/admin/reports/finance', query: {'days': '$dias', ..._naPraca}) as Map<String, dynamic>);

  // SOS
  Future<List<AlertaSos>> alertas({bool resolvidos = false}) async => [
        for (final j in _lista(await _c.request('GET', '/admin/safety', query: {'resolved': '$resolvidos', ..._naPraca})))
          AlertaSos.fromJson(j),
      ];

  Future<void> encerrarAlerta(String id, String nota) =>
      _c.request('PATCH', '/admin/safety/$id/resolve', body: {'note': nota});

  // Cupons
  Future<List<Cupom>> cupons() async => [for (final j in _lista(await _c.request('GET', '/admin/coupons'))) Cupom.fromJson(j)];

  Future<void> criarCupom(Map<String, dynamic> dados) => _c.request('POST', '/admin/coupons', body: dados);

  Future<void> ligarCupom(String id, bool ativo) => _c.request('PATCH', '/admin/coupons/$id', body: {'isActive': ativo});

  // ------------------------------------------------------------------
  // Cidades e equipe (Evandro, 08/10/2026: "se eu abrir em Goiatuba e a
  // minha sobrinha cuidar de Teutonia, como fica a Central?")
  // ------------------------------------------------------------------

  /// Quem esta na Central: dono (todas as cidades) ou operador de uma.
  Future<QuemSouEu> eu() async => QuemSouEu.fromJson(await _c.request('GET', '/admin/eu') as Map<String, dynamic>);

  Future<List<Praca>> pracas() async => [for (final j in _lista(await _c.request('GET', '/admin/pracas'))) Praca.fromJson(j)];

  Future<List<Praca>> criarPraca(Map<String, dynamic> dados) async =>
      [for (final j in _lista(await _c.request('POST', '/admin/pracas', body: dados))) Praca.fromJson(j)];

  Future<List<Praca>> alterarPraca(String id, Map<String, dynamic> dados) async =>
      [for (final j in _lista(await _c.request('PATCH', '/admin/pracas/$id', body: dados))) Praca.fromJson(j)];

  Future<void> mudarPracaDoMotorista(String driverId, String praca) =>
      _c.request('PATCH', '/admin/drivers/$driverId/praca', body: {'praca': praca});

  /// Matriz liga ou desliga o que a filial daquela cidade pode mudar.
  Future<PermissoesDaFilial> definirPermissoes(String praca, PermissoesDaFilial p) async {
    final r = await _c.request('PUT', '/admin/pracas/$praca/permissoes', body: p.toJson()) as Map<String, dynamic>;
    return PermissoesDaFilial.fromJson(r['permissoes']);
  }

  Future<List<MudancaDeFilial>> historicoDasFiliais() async =>
      [for (final j in _lista(await _c.request('GET', '/admin/historico-das-filiais'))) MudancaDeFilial.fromJson(j)];

  Future<List<MudancaDeFilial>> desfazerMudanca(String id) async => [
        for (final j in _lista(await _c.request('POST', '/admin/historico-das-filiais/$id/desfazer', body: const <String, dynamic>{})))
          MudancaDeFilial.fromJson(j),
      ];

  Future<List<ContaDaEquipe>> equipe() async =>
      [for (final j in _lista(await _c.request('GET', '/admin/equipe'))) ContaDaEquipe.fromJson(j)];

  Future<void> criarOperador(Map<String, dynamic> dados) => _c.request('POST', '/admin/equipe', body: dados);

  Future<List<ContaDaEquipe>> mudarOperador(String id, Map<String, dynamic> dados) async =>
      [for (final j in _lista(await _c.request('PATCH', '/admin/equipe/$id', body: dados))) ContaDaEquipe.fromJson(j)];

  Future<List<ContaDaEquipe>> apagarOperador(String id) async =>
      [for (final j in _lista(await _c.request('DELETE', '/admin/equipe/$id'))) ContaDaEquipe.fromJson(j)];

  // ------------------------------------------------------------------
  // Limpeza de dados (so o dono)
  // ------------------------------------------------------------------

  Future<ResumoLimpeza> resumoLimpeza() async =>
      ResumoLimpeza.fromJson(await _c.request('GET', '/admin/limpeza') as Map<String, dynamic>);

  Future<Map<String, dynamic>> apagarDadosDeTeste() async =>
      await _c.request('POST', '/admin/limpeza/teste', body: const <String, dynamic>{}) as Map<String, dynamic>;

  Future<Map<String, dynamic>> zerarOperacao() async =>
      await _c.request('POST', '/admin/limpeza/zerar', body: {'confirmacao': 'ZERAR'}) as Map<String, dynamic>;

  Future<List<ContaParaLimpar>> contasParaLimpar(String busca) async => [
        for (final j in _lista(await _c.request('GET', '/admin/limpeza/contas', query: {if (busca.trim().isNotEmpty) 'busca': busca.trim()})))
          ContaParaLimpar.fromJson(j),
      ];

  Future<Map<String, dynamic>> apagarContas(List<String> ids) async =>
      await _c.request('POST', '/admin/limpeza/contas/apagar', body: {'ids': ids}) as Map<String, dynamic>;

  // ------------------------------------------------------------------
  // Relatorio de faturamento em PDF
  // ------------------------------------------------------------------

  /// Link do PDF (vale 15 minutos). [tipo]: frota, praca ou motorista.
  Future<String> linkDoRelatorio({required String tipo, String? driverId, String? pracaId, required DateTime de, required DateTime ate}) async {
    String dia(DateTime d) => '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
    final r = await _c.request('GET', '/admin/relatorio', query: {
      'tipo': tipo,
      if (driverId != null) 'driverId': driverId,
      if (pracaId != null) 'praca': pracaId,
      'de': dia(de),
      'ate': dia(ate),
    }) as Map<String, dynamic>;
    return _txt(r['caminho']);
  }
}

/// Cidade atendida (praca).
class Praca {
  const Praca({
    required this.id,
    required this.nome,
    required this.uf,
    required this.posicao,
    required this.raioKm,
    required this.ativa,
    this.whatsapp,
    this.fonteBusca = 'tomtom',
    this.exigirCodigoEmbarque = true,
    this.distanciaMaximaKm = 10,
    this.permissoes = const PermissoesDaFilial(),
  });

  /// O que a filial desta cidade pode mudar (so a matriz altera).
  final PermissoesDaFilial permissoes;

  /// Ate que distancia (km, em linha reta) o motorista e chamado.
  final double distanciaMaximaKm;

  /// Corrida pedida pelo app so inicia com o codigo de embarque do passageiro.
  final bool exigirCodigoEmbarque;

  /// De onde vem a busca de endereco nesta cidade (etapa 3): 'tomtom' ou 'google'.
  final String fonteBusca;

  final String id;
  final String nome;
  final String uf;
  final Coords posicao;
  final double raioKm;
  final bool ativa;
  final String? whatsapp;

  String get rotulo => uf.isEmpty ? nome : '$nome - $uf';

  factory Praca.fromJson(Map<String, dynamic> j) => Praca(
        id: _txt(j['id']),
        nome: _txt(j['nome'], 'Cidade'),
        uf: _txt(j['uf']),
        posicao: Coords(_num(j['latitude']) ?? 0, _num(j['longitude']) ?? 0),
        raioKm: _num(j['raioKm']) ?? 60,
        ativa: j['ativa'] != false,
        whatsapp: j['whatsapp'] as String?,
        fonteBusca: j['fonteBusca'] == 'google' ? 'google' : 'tomtom',
        exigirCodigoEmbarque: j['exigirCodigoEmbarque'] != false,
        distanciaMaximaKm: _num(j['distanciaMaximaKm']) ?? 10,
        permissoes: PermissoesDaFilial.fromJson(j['permissoes']),
      );
}

/// Quem esta na Central.
class QuemSouEu {
  const QuemSouEu({required this.dono, required this.praca, required this.pracaNome, required this.pracas});

  /// Dono: ve todas as cidades. Operador: so [praca].
  final bool dono;
  final String? praca;
  final String? pracaNome;
  final List<Praca> pracas;

  factory QuemSouEu.fromJson(Map<String, dynamic> j) => QuemSouEu(
        dono: j['dono'] != false,
        praca: j['praca'] as String?,
        pracaNome: j['pracaNome'] as String?,
        pracas: [for (final p in (j['pracas'] as List? ?? const []).whereType<Map<String, dynamic>>()) Praca.fromJson(p)],
      );
}

/// Conta da Central (dono ou operador de uma cidade).
class ContaDaEquipe {
  const ContaDaEquipe({
    required this.id,
    required this.nome,
    required this.email,
    required this.telefone,
    required this.ativo,
    required this.dono,
    required this.praca,
    required this.pracaNome,
    required this.ultimoAcesso,
    this.duasEtapas,
  });

  /// Verificacao em duas etapas ligada (null = servidor antigo, nao informa).
  final bool? duasEtapas;

  final String id;
  final String nome;
  final String email;
  final String telefone;
  final bool ativo;
  final bool dono;
  final String? praca;
  final String? pracaNome;
  final DateTime? ultimoAcesso;

  factory ContaDaEquipe.fromJson(Map<String, dynamic> j) => ContaDaEquipe(
        id: _txt(j['id']),
        nome: _txt(j['name'], 'Conta da Central'),
        email: _txt(j['email']),
        telefone: _txt(j['phone']),
        ativo: j['ativo'] != false,
        dono: j['dono'] == true,
        praca: j['praca'] as String?,
        pracaNome: j['pracaNome'] as String?,
        ultimoAcesso: _data(j['lastLoginAt']),
        duasEtapas: j['duasEtapas'] is bool ? j['duasEtapas'] as bool : null,
      );
}

/// Quanto ha de cada coisa no banco (tela Limpeza de dados).
class ResumoLimpeza {
  const ResumoLimpeza({
    required this.contasTeste,
    required this.contas,
    required this.corridas,
    required this.movimentos,
    required this.saques,
    required this.sos,
    required this.avaliacoes,
    required this.cuponsTeste,
    required this.ultimaCopia,
  });

  final int contasTeste;
  final int contas;
  final int corridas;
  final int movimentos;
  final int saques;
  final int sos;
  final int avaliacoes;
  final int cuponsTeste;
  final String? ultimaCopia;

  factory ResumoLimpeza.fromJson(Map<String, dynamic> j) => ResumoLimpeza(
        contasTeste: _int(j['contasTeste']),
        contas: _int(j['contas']),
        corridas: _int(j['corridas']),
        movimentos: _int(j['movimentos']),
        saques: _int(j['saques']),
        sos: _int(j['sos']),
        avaliacoes: _int(j['avaliacoes']),
        cuponsTeste: _int(j['cuponsTeste']),
        ultimaCopia: j['ultimaCopia'] as String?,
      );
}

/// Conta de passageiro ou motorista na tela Limpeza de dados.
class ContaParaLimpar {
  const ContaParaLimpar({
    required this.id,
    required this.nome,
    required this.telefone,
    required this.email,
    required this.motorista,
    required this.corridas,
    required this.teste,
  });

  final String id;
  final String nome;
  final String telefone;
  final String email;
  final bool motorista;
  final int corridas;
  final bool teste;

  factory ContaParaLimpar.fromJson(Map<String, dynamic> j) => ContaParaLimpar(
        id: _txt(j['id']),
        nome: _txt(j['name'], 'Sem nome'),
        telefone: _txt(j['phone']),
        email: _txt(j['email']),
        motorista: j['motorista'] == true,
        corridas: _int(j['corridas']),
        teste: j['teste'] == true,
      );
}


/// Um aparelho da conta, como a Central mostra (Requisicao 1, 11/11/2026).
class AparelhoDaConta {
  const AparelhoDaConta({
    required this.id,
    required this.plataforma,
    this.modelo,
    this.sistema,
    this.instalacao,
    this.usadoEm,
    this.sessoesAbertas = 0,
  });

  factory AparelhoDaConta.fromJson(Map<String, dynamic> j) => AparelhoDaConta(
        id: j['id'] as String? ?? '',
        plataforma: j['platform'] as String? ?? '',
        modelo: j['model'] as String?,
        sistema: j['osVersion'] as String?,
        instalacao: j['instalacao'] as String?,
        usadoEm: DateTime.tryParse(j['lastSeenAt'] as String? ?? '')?.toLocal(),
        sessoesAbertas: (j['sessoesAbertas'] as num?)?.toInt() ?? 0,
      );

  final String id;
  final String plataforma;
  final String? modelo;
  final String? sistema;
  final String? instalacao;
  final DateTime? usadoEm;
  final int sessoesAbertas;

  /// Nome para a lista: modelo do celular, ou o tipo quando o app antigo nao mandou.
  String get nome {
    final m = modelo?.trim() ?? '';
    if (m.isNotEmpty) return m;
    return plataforma == 'WEB' ? 'Navegador' : 'Celular (app antigo, sem nome)';
  }
}
