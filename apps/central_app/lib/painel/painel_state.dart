import 'dart:async';

import 'package:flutter/foundation.dart';

import '../core/alarme.dart';
import '../core/api/api_client.dart';
import '../core/posicao_aparelho.dart';
import '../core/storage/app_storage.dart';
import '../core/utils/geo.dart';
import '../data/painel.dart';
import '../core/medida.dart';
import '../core/mapa_config.dart';

/// Estado ao vivo do painel: mapa, fila de corridas e alertas de SOS.
/// Pergunta ao servidor a cada 5 segundos enquanto a Central esta aberta.
class PainelState extends ChangeNotifier {
  PainelState([PainelApi? api]) : api = api ?? PainelApi();

  final PainelApi api;

  Indicadores indicadores = const Indicadores();
  List<CorridaAtiva> corridas = const [];
  List<MotoristaOnline> motoristas = const [];
  List<AlertaSos> alertas = const [];

  /// Ultima falha ao falar com o servidor (mostrada no topo do mapa).
  String? erro;
  DateTime? atualizadoEm;

  /// Alertas que a pessoa ja viu e silenciou (o som para; o alerta fica).
  final Set<String> _silenciados = {};

  Timer? _vigia;
  bool _consultando = false;
  bool _deNovo = false;

  /// Cadastro de motorista novo que a Central ainda nao viu: a casca abre
  /// uma janela com som (Evandro, 08/10/2026: "nao recebi notificacao
  /// nenhuma de que tinha motorista pendente de aprovacao").
  MotoristaPendenteResumo? pendenteNovo;

  /// Ultimo cadastro pendente ja mostrado (guardado no aparelho para nao
  /// repetir o aviso a cada abertura). null = ainda nao lido do aparelho.
  String? _pendenteVisto;
  bool _pendenteVistoLido = false;
  static const String _chavePendenteVisto = 'central.pendenteVisto';

  /// Motorista ativo que trocou a foto de perfil (ou outro documento) e a
  /// Central ainda nao viu o aviso (Evandro, 09/10/2026).
  DocumentoParaConferir? fotoNova;
  String? _fotoVista;
  bool _fotoVistaLida = false;
  static const String _chaveFotoVista = 'central.documentoVisto';

  /// Pedido de mudanca de dados ou saque que a Central ainda nao viu
  /// (Evandro, 10/10/2026: "sempre quando tiver aprovacoes, a central tem
  /// que alarmar"). Chave = central.alteracaoVista / central.saqueVisto.
  AprovacaoResumo? alteracaoNova;
  AprovacaoResumo? saqueNovo;

  /// Pedido de exclusao de conta pela pagina da internet (11/10/2026).
  AprovacaoResumo? exclusaoNova;

  /// Uma filial mudou preco ou ajuste e a matriz ainda nao viu.
  AvisoDaFilial? filialNova;
  String? _filialVista;
  bool _filialVistaLida = false;
  static const String _chaveFilialVista = 'central.filialVista';

  /// O servidor passou a pedir algo da conta (senha nova ou as duas etapas).
  bool contaPrecisaDeAtencao = false;
  final Map<String, String?> _vistos = {};
  bool _vistosLidos = false;
  static const String chaveAlteracaoVista = 'central.alteracaoVista';
  static const String chaveSaqueVisto = 'central.saqueVisto';
  static const String chaveExclusaoVista = 'central.exclusaoVista';

  Coords get centro {
    // Cidade escolhida no topo (Evandro, 11/10/2026): o mapa vai para ela.
    final cidade = cidadeDoMapa;
    if (cidade != null) return cidade.posicao;
    if (PosicaoDoAparelho.atual != null) return PosicaoDoAparelho.atual!;
    if (motoristas.any((m) => m.posicao != null)) return motoristas.firstWhere((m) => m.posicao != null).posicao!;
    if (corridas.isNotEmpty) return corridas.first.embarque;
    return const Coords(-18.0125, -49.3547);
  }

  List<AlertaSos> get alertasNovos => alertas.where((a) => !_silenciados.contains(a.id)).toList();

  void iniciar() {
    _vigia?.cancel();
    // Primeiro quem e a conta e a cidade guardada; depois os dados dela (o
    // mapa ja abre na cidade certa).
    unawaited(() async {
      await carregarEu();
      await atualizar();
    }());
    // Endereco das imagens do mapa (TomTom, com a chave) so com login.
    unawaited(MapaConfig.atualizarComLogin((c) => api.cliente.request('GET', c)));
    _vigia = Timer.periodic(const Duration(seconds: 5), (_) => atualizar());
  }

  // ------------------------------------------------------------------
  // Cidades (Evandro, 08/10/2026): uma Central so; o dono ve todas e
  // escolhe a cidade no topo; o operador de uma cidade ve so a dele.
  // ------------------------------------------------------------------

  /// Quem esta na Central. null = ainda nao sabe (trata como dono; quem
  /// decide o que cada conta ve e o servidor).
  QuemSouEu? eu;

  bool get dono => eu?.dono ?? true;

  /// O que a matriz liberou para a cidade deste operador.
  PermissoesDaFilial get filialPode =>
      eu == null || eu!.dono ? const PermissoesDaFilial() : (eu!.pracas.firstOrNull?.permissoes ?? const PermissoesDaFilial());

  /// Quando [eu] foi lido (o operador reconfere: a matriz muda as chaves).
  DateTime? _euLidoEm;
  static const Duration releituraDoOperador = Duration(seconds: 20);

  /// Cidade escolhida pelo dono (null = todas as cidades).
  String? get pracaEscolhida => api.praca;

  /// Cidade a que pertencem os dados que estao na tela (null = todas). Logo
  /// depois de trocar a cidade, os dados ainda sao da anterior ate a
  /// resposta chegar: o mapa so se enquadra quando batem.
  String? pracaDosDados;

  bool get dadosDaCidadeNaTela => atualizadoEm != null && pracaDosDados == api.praca;

  /// A cidade que esta na tela, com o centro e o raio (null = todas).
  /// Operador de cidade: sempre a dele.
  Praca? get pracaNaTela {
    final e = eu;
    if (e == null) return null;
    final id = e.dono ? api.praca : e.praca;
    if (id == null) return e.dono ? null : e.pracas.firstOrNull;
    return e.pracas.where((p) => p.id == id).firstOrNull;
  }

  /// Cidade que o mapa mostra inteira (Evandro, 27/11/2026): a da tela, ou a
  /// unica que existe. null = "Todas as cidades" ou cidade sem posicao.
  Praca? get cidadeDoMapa {
    final cidade = pracaNaTela ?? (eu?.pracas.length == 1 ? eu!.pracas.first : null);
    return cidade != null && temPosicao(cidade) ? cidade : null;
  }

  /// "Todas as cidades" do dono: cada cidade vira um ponto no mapa (toque
  /// abre aquela cidade). Com uma cidade escolhida, lista vazia.
  List<Praca> get pracasNoMapa {
    final e = eu;
    if (e == null || !e.dono || api.praca != null || e.pracas.length < 2) return const [];
    return e.pracas.where((p) => p.ativa && temPosicao(p)).toList();
  }

  static bool temPosicao(Praca p) => p.posicao.latitude != 0 || p.posicao.longitude != 0;

  /// Cidade mais perto de um ponto (dentro do raio dela), para contar os
  /// motoristas de cada cidade no mapa de todas as cidades.
  Praca? cidadeDe(Coords ponto) {
    Praca? melhor;
    var menor = double.infinity;
    for (final c in pracasNoMapa) {
      final d = distanceKm(ponto, c.posicao);
      if (d <= c.raioKm && d < menor) {
        menor = d;
        melhor = c;
      }
    }
    return melhor;
  }

  /// Quantos motoristas online em cada cidade (pelo mapa de todas).
  Map<String, int> get onlinePorCidade {
    final r = <String, int>{};
    for (final m in motoristas) {
      if (!m.online || m.posicao == null) continue;
      final c = cidadeDe(m.posicao!);
      if (c != null) r[c.id] = (r[c.id] ?? 0) + 1;
    }
    return r;
  }

  static const String _chavePraca = 'central.praca';

  Future<void> carregarEu() async {
    try {
      eu = await api.eu();
      _euLidoEm = DateTime.now();
      if (eu!.dono) {
        final guardada = await AppStorage.read(_chavePraca);
        api.praca = guardada != null && eu!.pracas.any((p) => p.id == guardada) ? guardada : null;
      } else {
        api.praca = null; // o servidor ja filtra pela cidade do operador
      }
      notifyListeners();
    } catch (_) {
      // Servidor antigo ou sem rede: segue como dono, sem filtro.
    }
  }

  /// O dono troca a cidade do topo (null = todas). Tudo recarrega.
  Future<void> escolherPraca(String? id) async {
    api.praca = id;
    // Os carros e corridas da cidade anterior saem do mapa na hora.
    motoristas = const [];
    corridas = const [];
    try {
      if (id == null) {
        await AppStorage.remove(_chavePraca);
      } else {
        await AppStorage.write(_chavePraca, id);
      }
    } catch (_) {}
    notifyListeners();
    await atualizar();
  }

  /// Nome da cidade que esta na tela (para o topo e os relatorios).
  String get nomeDaCidadeNaTela {
    final e = eu;
    if (e == null) return 'Todas as cidades';
    if (!e.dono) return e.pracaNome ?? 'Minha cidade';
    final id = api.praca;
    if (id == null) return e.pracas.length > 1 ? 'Todas as cidades' : (e.pracas.isEmpty ? 'Todas as cidades' : e.pracas.first.rotulo);
    return e.pracas.where((p) => p.id == id).map((p) => p.rotulo).firstOrNull ?? 'Todas as cidades';
  }

  void parar() {
    _vigia?.cancel();
    _vigia = null;
    // A proxima conta que entrar nao herda as permissoes desta.
    eu = null;
    _euLidoEm = null;
    filialNova = null;
    contaPrecisaDeAtencao = false;
    Alarme.parar();
  }

  Future<void> atualizar() async {
    if (_consultando) {
      // Trocou a cidade no meio de uma consulta: consulta de novo no fim.
      _deNovo = true;
      return;
    }
    _consultando = true;
    // Sem saber quem e (falhou ao abrir) ou operador: reconfere de tempos em
    // tempos, para as abas acompanharem o que a matriz liga e desliga.
    if (_vigia != null &&
        (eu == null || (!eu!.dono && DateTime.now().difference(_euLidoEm ?? DateTime(2000)) >= releituraDoOperador))) {
      await carregarEu();
    }
    final praca = api.praca;
    try {
      final r = await Future.wait([
        api.indicadores(),
        api.corridas(),
        api.motoristasOnline(centro, todos: true),
        api.alertas(),
      ]);
      indicadores = r[0] as Indicadores;
      corridas = r[1] as List<CorridaAtiva>;
      motoristas = r[2] as List<MotoristaOnline>;
      if (motoristas.any((m) => m.posicao != null)) Medida.marcar('marcadores');
      alertas = r[3] as List<AlertaSos>;
      erro = null;
      atualizadoEm = DateTime.now();
      pracaDosDados = praca;
      _silenciados.removeWhere((id) => !alertas.any((a) => a.id == id));
      if (alertasNovos.isNotEmpty) {
        Alarme.tocar();
      } else {
        Alarme.parar();
      }
      await _conferirPendente();
      await _conferirDocumentoNovo();
      await _conferirAprovacoesNovas();
      await _conferirFilial();
      _falhasSeguidas = 0;
    } on ApiException catch (e) {
      if (e.code == 'REFAZER_DOIS_FATORES' || e.code == 'SENHA_PROVISORIA') contaPrecisaDeAtencao = true;
      _falhou(e.code == 'NETWORK_ERROR'
          ? 'Sem internet no celular agora. Tentando de novo…'
          : e.message);
    } catch (_) {
      _falhou('Sem internet no celular agora. Tentando de novo…');
    } finally {
      _consultando = false;
      notifyListeners();
      if (_deNovo) {
        _deNovo = false;
        unawaited(atualizar());
      }
    }
  }

  /// Chegou cadastro novo (ou havia um que a Central nunca viu)? Avisa uma
  /// vez: janela, som curto e notificacao do Android.
  Future<void> _conferirPendente() async {
    if (!_pendenteVistoLido) {
      try {
        _pendenteVisto = await AppStorage.read(_chavePendenteVisto);
      } catch (_) {}
      _pendenteVistoLido = true;
    }
    final ultimo = indicadores.ultimoPendente;
    if (ultimo == null || ultimo.id.isEmpty) {
      pendenteNovo = null;
      return;
    }
    if (ultimo.id == _pendenteVisto || ultimo.id == pendenteNovo?.id) return;
    pendenteNovo = ultimo;
    final outros = indicadores.pendentes - 1;
    await Alarme.aviso(
      'Motorista aguardando aprovação',
      '${ultimo.nome} terminou o cadastro${outros > 0 ? ' (e mais $outros na fila)' : ''}. Toque para conferir.',
      id: ultimo.id,
    );
  }

  /// Motorista ativo mandou foto nova (ou documento novo)? Avisa uma vez.
  Future<void> _conferirDocumentoNovo() async {
    if (!_fotoVistaLida) {
      try {
        _fotoVista = await AppStorage.read(_chaveFotoVista);
      } catch (_) {}
      _fotoVistaLida = true;
    }
    final ultimo = indicadores.ultimoParaConferir;
    if (ultimo == null || ultimo.id.isEmpty) {
      fotoNova = null;
      return;
    }
    if (ultimo.id == _fotoVista || ultimo.id == fotoNova?.id) return;
    fotoNova = ultimo;
    await Alarme.aviso(
      ultimo.ehCarro
          ? (ultimo.dadosMudados ? 'Dados de carro para conferir' : 'Carro novo para conferir')
          : (ultimo.ehFotoDePerfil ? 'Foto nova para conferir' : 'Documento para conferir'),
      ultimo.ehCarro
          ? '${ultimo.nome} ${ultimo.dadosMudados ? 'mudou os dados de um carro' : 'cadastrou outro carro'}${ultimo.placa == null ? '' : ' (${ultimo.placa})'}. Toque para conferir.'
          : ultimo.ehFotoDePerfil
              ? '${ultimo.nome} trocou a foto de perfil. Toque para aprovar ou recusar.'
              : '${ultimo.nome} tem ${nomeDoDocumento(ultimo.tipo)} esperando a Central. Toque para conferir.',
      id: ultimo.id,
    );
  }

  Future<void> _conferirAprovacoesNovas() async {
    if (!_vistosLidos) {
      for (final k in [chaveAlteracaoVista, chaveSaqueVisto, chaveExclusaoVista]) {
        try {
          _vistos[k] = await AppStorage.read(k);
        } catch (_) {}
      }
      _vistosLidos = true;
    }
    final a = indicadores.ultimaAlteracao;
    if (a == null || a.id.isEmpty) {
      alteracaoNova = null;
    } else if (a.id != _vistos[chaveAlteracaoVista] && a.id != alteracaoNova?.id) {
      alteracaoNova = a;
      final outros = indicadores.alteracoes - 1;
      await Alarme.aviso(
        'Mudança de dados para aprovar',
        '${a.nome} pediu para mudar os dados${outros > 0 ? ' (e mais $outros)' : ''}. Toque para conferir.',
        id: a.id,
      );
    }
    final q = indicadores.ultimoSaque;
    if (q == null || q.id.isEmpty) {
      saqueNovo = null;
    } else if (q.id != _vistos[chaveSaqueVisto] && q.id != saqueNovo?.id) {
      saqueNovo = q;
      await Alarme.aviso(
        'Saque pedido',
        '${q.nome} pediu um saque${q.valorCents == null ? '' : ' de R\$ ${(q.valorCents! / 100).toStringAsFixed(2).replaceAll('.', ',')}'}. Toque para conferir.',
        id: q.id,
      );
    }
    final x = indicadores.ultimaExclusao;
    if (x == null || x.id.isEmpty) {
      exclusaoNova = null;
    } else if (x.id != _vistos[chaveExclusaoVista] && x.id != exclusaoNova?.id) {
      exclusaoNova = x;
      await Alarme.aviso(
        'Pedido de exclusão de conta',
        '${x.nome} pediu pela internet para excluir a conta. Atenda em até 7 dias.',
        id: x.id,
      );
    }
  }

  /// Uma filial mudou algo? Avisa a matriz uma vez.
  Future<void> _conferirFilial() async {
    if (!_filialVistaLida) {
      try {
        _filialVista = await AppStorage.read(_chaveFilialVista);
      } catch (_) {}
      _filialVistaLida = true;
    }
    final ultima = indicadores.ultimaMudancaDeFilial;
    if (ultima == null || ultima.id.isEmpty) {
      filialNova = null;
      return;
    }
    if (ultima.id == _filialVista || ultima.id == filialNova?.id) return;
    filialNova = ultima;
    await Alarme.aviso(
      'A filial de ${ultima.cidade} mudou algo',
      '${ultima.titulo}${ultima.linhas.isEmpty ? '' : ': ${ultima.linhas.first}'}. Toque para conferir.',
      id: ultima.id,
    );
  }

  Future<void> marcarFilialVista() async {
    final item = filialNova;
    if (item == null) return;
    _filialVista = item.id;
    filialNova = null;
    try {
      await AppStorage.write(_chaveFilialVista, item.id);
    } catch (_) {}
    notifyListeners();
  }

  /// A pessoa viu o aviso (mudanca de dados ou saque).
  Future<void> marcarAprovacaoVista(String chave) async {
    final item = switch (chave) {
      chaveAlteracaoVista => alteracaoNova,
      chaveExclusaoVista => exclusaoNova,
      _ => saqueNovo,
    };
    if (item == null) return;
    _vistos[chave] = item.id;
    if (chave == chaveAlteracaoVista) {
      alteracaoNova = null;
    } else if (chave == chaveExclusaoVista) {
      exclusaoNova = null;
    } else {
      saqueNovo = null;
    }
    try {
      await AppStorage.write(chave, item.id);
    } catch (_) {}
    notifyListeners();
  }

  /// A pessoa viu o aviso da foto nova.
  Future<void> marcarDocumentoVisto() async {
    final d = fotoNova;
    if (d == null) return;
    _fotoVista = d.id;
    fotoNova = null;
    try {
      await AppStorage.write(_chaveFotoVista, d.id);
    } catch (_) {}
    notifyListeners();
  }

  /// A pessoa viu o aviso (abriu o cadastro ou deixou para depois).
  Future<void> marcarPendenteVisto() async {
    final p = pendenteNovo;
    if (p == null) return;
    _pendenteVisto = p.id;
    pendenteNovo = null;
    try {
      await AppStorage.write(_chavePendenteVisto, p.id);
    } catch (_) {}
    notifyListeners();
  }

  /// Uma falha so (rede piscou) nao vira faixa vermelha: o painel segue com
  /// o ultimo retrato e tenta de novo em 5 s. So avisa depois de 2 seguidas,
  /// e sem o texto tecnico do erro (Evandro, 08/10/2026).
  int _falhasSeguidas = 0;

  void _falhou(String mensagem) {
    _falhasSeguidas += 1;
    if (_falhasSeguidas >= 2) erro = mensagem;
  }

  void silenciar(String alertaId) {
    _silenciados.add(alertaId);
    if (alertasNovos.isEmpty) Alarme.parar();
    notifyListeners();
  }

  Future<void> encerrarAlerta(String id, String nota) async {
    await api.encerrarAlerta(id, nota);
    _silenciados.add(id);
    await atualizar();
  }

  @override
  void dispose() {
    parar();
    super.dispose();
  }
}
