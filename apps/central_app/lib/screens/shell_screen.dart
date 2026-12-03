import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/alarme.dart';
import '../core/config/app_config.dart';
import '../core/theme/central_theme.dart';
import '../data/painel.dart';
import '../painel/clube.dart';
import '../painel/alertas.dart';
import '../painel/ao_vivo.dart';
import '../painel/carteiras.dart';
import '../painel/categorias.dart';
import '../painel/cidades_equipe.dart';
import '../painel/limpeza.dart';
import '../painel/comuns.dart';
import '../painel/cupons.dart';
import '../painel/dados_pessoais.dart';
import '../painel/pedidos_categoria.dart';
import '../painel/pedidos_exclusao.dart';
import '../painel/despacho.dart';
import '../painel/comercios.dart';
import '../painel/entregas.dart';
import '../painel/filiais.dart';
import '../painel/financeiro.dart';
import '../painel/frota.dart';
import '../painel/motoristas.dart';
import '../painel/painel_state.dart';
import '../painel/passageiros.dart';
import '../painel/tarifas.dart';
import '../painel/visao_geral.dart';
import '../state/central_state.dart';
import '../widgets/responsive.dart';
import '../widgets/ui.dart';
import 'settings_screen.dart';

/// Casca da Central: menu lateral com uma aba para cada assunto. A tela
/// inicial e o mapa em tela cheia (Visao Geral).
class ShellScreen extends StatefulWidget {
  const ShellScreen({super.key});

  @override
  State<ShellScreen> createState() => _ShellScreenState();
}

class _ShellScreenState extends State<ShellScreen> with WidgetsBindingObserver {
  int _index = 0;

  /// Abas ja abertas: so carregam quando a pessoa entra nelas.
  final Set<String> _abertas = {'mapa'};

  /// Alertas que ja abriram a janela de SOS sozinhos.
  final Set<String> _abertosAutomatico = {};

  /// Cadastro novo cuja janela de aviso esta aberta agora.
  String? _avisoPendenteAberto;

  late final PainelState _painel;
  bool _atualizando = false;

  /// Abas da Central. As marcadas [soDono] somem para o operador de uma
  /// cidade (Evandro, 08/10/2026: a sobrinha em Teutonia cuida da operacao
  /// e das recargas; cupons, comissao, cidades e limpeza so ele). Tarifas e
  /// "Minha cidade" aparecem para o operador so com a chave da matriz.
  static const _todas = <_Aba>[
    _Aba('mapa', 'Visão Geral', Icons.map_outlined),
    // Evandro (11/10/2026), no modelo da Central do Motocas: motoristas por
    // situacao, no mapa com o nome e em lista, e as corridas de hoje.
    _Aba('aovivo', 'Motoristas ao vivo', Icons.sensors, menu: 'Ao vivo'),
    _Aba('despacho', 'Despacho', Icons.support_agent),
    // Etapa 5 (30/10/2026): entregas de encomendas (desligadas ate o dono ligar).
    _Aba('entregas', 'Entregas', Icons.inventory_2_outlined),
    // 4o aplicativo (Comercio): lojas que pedem entregas; so o dono decide.
    _Aba('comercios', 'Comércios', Icons.storefront_outlined),
    _Aba('motoristas', 'Motoristas', Icons.badge_outlined),
    // Frota (12/11/2026): os mesmos veiculos em duas visoes administrativas.
    _Aba('carros', 'Carros', Icons.directions_car_outlined),
    _Aba('motos', 'Motos', Icons.two_wheeler),
    _Aba('passageiros', 'Passageiros', Icons.people_outline, soDono: true),
    _Aba('categorias', 'Categorias', Icons.category_outlined),
    _Aba('tarifas', 'Tarifas', Icons.price_change_outlined, soDono: true),
    _Aba('financeiro', 'Financeiro', Icons.payments_outlined),
    _Aba('alertas', 'Alertas e Segurança', Icons.sos_outlined, menu: 'Alertas'),
    _Aba('cupons', 'Cupons', Icons.local_offer_outlined, soDono: true),
    _Aba('clube', 'Clube de Vantagens', Icons.card_membership_outlined),
    _Aba('carteiras', 'Carteiras / Recargas', Icons.account_balance_wallet_outlined),
    _Aba('cidades', 'Cidades e equipe', Icons.location_city_outlined, soDono: true),
    _Aba('minhacidade', 'Minha cidade', Icons.tune),
    _Aba('limpeza', 'Limpeza de dados', Icons.cleaning_services_outlined, soDono: true),
    _Aba('config', 'Configurações', Icons.settings_outlined, soDono: true),
  ];

  List<_Aba> _abas(PainelState p) {
    final pode = p.filialPode;
    return [
      for (final a in _todas)
        if (switch (a.id) {
          'tarifas' => p.dono || pode.precos,
          'minhacidade' => !p.dono && (pode.distancia || pode.codigoEmbarque),
          _ => !a.soDono || p.dono,
        })
          a,
    ];
  }

  @override
  void initState() {
    super.initState();
    _painel = context.read<PainelState>();
    _painel.addListener(_sosNovo);
    _painel.addListener(_motoristaNovo);
    _painel.addListener(_fotoNova);
    _painel.addListener(_aprovacaoNova);
    _painel.addListener(_filialMudou);
    _painel.addListener(_contaMudou);
    _painel.iniciar();
    // Alarme do SOS e cadastro novo tambem com a Central minimizada.
    WidgetsBinding.instance.addObserver(this);
    if (AppConfig.hasApi) VigiaCentral.iniciar(AppConfig.apiUrl);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Voltou para a Central: garante o vigia de pe (o Android pode ter derrubado).
    if (state == AppLifecycleState.resumed && AppConfig.hasApi) VigiaCentral.iniciar(AppConfig.apiUrl);
  }

  @override
  void dispose() {
    _painel.removeListener(_sosNovo);
    _painel.removeListener(_motoristaNovo);
    _painel.removeListener(_fotoNova);
    _painel.removeListener(_aprovacaoNova);
    _painel.removeListener(_filialMudou);
    _painel.removeListener(_contaMudou);
    _painel.parar();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  /// SOS novo: abre a janela fixa na hora, por cima de qualquer aba.
  void _sosNovo() {
    for (final a in _painel.alertasNovos) {
      if (_abertosAutomatico.add(a.id) && mounted) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) abrirSos(context, a);
        });
        break;
      }
    }
  }

  /// Motorista novo esperando aprovacao: janela por cima de qualquer aba
  /// (o SOS tem prioridade e abre antes).
  void _motoristaNovo() {
    final novo = _painel.pendenteNovo;
    if (novo == null || novo.id == _avisoPendenteAberto || _painel.alertasNovos.isNotEmpty) return;
    _avisoPendenteAberto = novo.id;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _abrirAvisoPendente(novo);
    });
  }

  Future<void> _abrirAvisoPendente(MotoristaPendenteResumo novo) async {
    final outros = _painel.indicadores.pendentes - 1;
    final ver = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        icon: const Icon(Icons.person_add_alt_1, color: AppColors.primary, size: 36),
        title: const Text('Motorista aguardando aprovação'),
        content: Text(
          '${novo.nome}${novo.telefone.isEmpty ? '' : ' · ${telefoneBonito(novo.telefone)}'} terminou o cadastro no aplicativo do motorista.'
          '${outros > 0 ? '\n\nHá mais $outros cadastro(s) na fila.' : ''}'
          '\n\nConfira os dados (e as fotos, se enviou) e aprove ou recuse.',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('Depois')),
          FilledButton(onPressed: () => Navigator.of(ctx).pop(true), child: const Text('Ver cadastro')),
        ],
      ),
    );
    _avisoPendenteAberto = null;
    await _painel.marcarPendenteVisto();
    if (ver != true || !mounted) return;
    _irPara('motoristas');
    await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => DetalheMotorista(id: novo.id)));
    if (mounted) await context.read<CentralState>().loadAll();
  }

  /// Motorista ativo trocou a foto de perfil (ou mandou documento novo):
  /// janela para conferir. SOS e cadastro novo vem antes.
  String? _avisoFotoAberto;

  void _fotoNova() {
    final doc = _painel.fotoNova;
    if (doc == null || doc.id == _avisoFotoAberto || _avisoPendenteAberto != null || _painel.alertasNovos.isNotEmpty) return;
    if (_painel.pendenteNovo != null) return;
    _avisoFotoAberto = doc.id;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _abrirAvisoFoto(doc);
    });
  }

  Future<void> _abrirAvisoFoto(DocumentoParaConferir doc) async {
    final outros = _painel.indicadores.paraConferir - 1;
    final ver = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        icon: Icon(
          doc.ehCarro
              ? Icons.directions_car_outlined
              : (doc.ehFotoDePerfil ? Icons.face_retouching_natural : Icons.description_outlined),
          color: AppColors.primary,
          size: 36,
        ),
        title: Text(doc.ehCarro
            ? (doc.dadosMudados ? 'Dados de carro para conferir' : 'Carro novo para conferir')
            : (doc.ehFotoDePerfil ? 'Foto nova para conferir' : 'Documento para conferir')),
        content: Text(
          doc.ehCarro
              ? '${doc.nome} ${doc.dadosMudados ? 'mudou os dados de um carro' : 'cadastrou outro carro'} no aplicativo${doc.placa == null ? '' : ' (placa ${doc.placa})'}. '
                  'Confira a foto do carro e o CRLV e aprove ou recuse. Até aprovar, ele não roda com esse carro.'
              : doc.ehFotoDePerfil
                  ? '${doc.nome} trocou a foto de perfil no aplicativo. Os passageiros continuam vendo a foto antiga até você aprovar a nova.'
                  : '${doc.nome} tem ${nomeDoDocumento(doc.tipo)} esperando a Central. Confira e aprove ou recuse.',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('Depois')),
          FilledButton(onPressed: () => Navigator.of(ctx).pop(true), child: const Text('Conferir')),
        ],
      ),
    );
    _avisoFotoAberto = null;
    await _painel.marcarDocumentoVisto();
    if (ver != true || !mounted) return;
    _irPara('motoristas');
    await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => DetalheMotorista(id: doc.motoristaId)));
    if (outros > 0 && mounted) avisar(context, 'Há mais $outros documento(s) para conferir em Motoristas → Ativos.');
  }

  /// Mudanca de dados de motorista ou saque pedido (Evandro, 10/10/2026:
  /// "sempre quando tiver aprovacoes, a central tem que alarmar"). Janela
  /// por cima de qualquer aba; SOS, cadastro novo e foto nova vem antes.
  String? _avisoAprovacaoAberto;

  void _aprovacaoNova() {
    if (_avisoAprovacaoAberto != null || _avisoPendenteAberto != null || _avisoFotoAberto != null) return;
    if (_painel.alertasNovos.isNotEmpty || _painel.pendenteNovo != null || _painel.fotoNova != null) return;
    final alteracao = _painel.alteracaoNova;
    final saque = _painel.saqueNovo;
    final exclusao = _painel.exclusaoNova;
    // Ordem: mudanca de dados, saque, pedido de exclusao de conta.
    final (String chave, AprovacaoResumo? item) = alteracao != null
        ? (PainelState.chaveAlteracaoVista, alteracao)
        : saque != null
            ? (PainelState.chaveSaqueVisto, saque)
            : (PainelState.chaveExclusaoVista, exclusao);
    if (item == null) return;
    _avisoAprovacaoAberto = item.id;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _abrirAvisoAprovacao(item, chave);
    });
  }

  Future<void> _abrirAvisoAprovacao(AprovacaoResumo item, String chave) async {
    final (IconData icone, String titulo, String texto) = switch (chave) {
      PainelState.chaveAlteracaoVista => (
          Icons.edit_note,
          'Mudança de dados para aprovar',
          '${item.nome} pediu para mudar os dados no aplicativo do motorista. Nada muda até você aprovar.',
        ),
      PainelState.chaveExclusaoVista => (
          Icons.person_remove_outlined,
          'Pedido de exclusão de conta',
          '${item.nome} pediu pela página da internet para excluir a conta. Confira quem é e atenda em até 7 dias.',
        ),
      _ => (
          Icons.payments_outlined,
          'Saque para conferir',
          '${item.nome} pediu um saque${item.valorCents == null ? '' : ' de ${reais(item.valorCents!)}'}. Confira em Financeiro.',
        ),
    };
    final ver = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        icon: Icon(icone, color: AppColors.warning, size: 36),
        title: Text(titulo),
        content: Text(texto),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('Depois')),
          FilledButton(onPressed: () => Navigator.of(ctx).pop(true), child: const Text('Conferir')),
        ],
      ),
    );
    _avisoAprovacaoAberto = null;
    await _painel.marcarAprovacaoVista(chave);
    if (ver != true || !mounted) return;
    if (chave == PainelState.chaveAlteracaoVista) {
      await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => PedidosDeAlteracaoScreen(api: _painel.api)));
      await _painel.atualizar();
    } else if (chave == PainelState.chaveExclusaoVista) {
      await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => PedidosDeExclusaoScreen(api: _painel.api)));
      await _painel.atualizar();
    } else {
      _irPara('financeiro');
    }
    // Tinha outro aviso esperando (ex.: saque depois da mudanca de dados).
    _aprovacaoNova();
  }

  /// Uma filial mudou preco ou ajuste: avisa a matriz (depois do SOS e das
  /// aprovacoes, uma janela de cada vez).
  String? _avisoFilialAberto;

  void _filialMudou() {
    final novo = _painel.filialNova;
    if (novo == null || _avisoFilialAberto != null) return;
    if (_avisoPendenteAberto != null || _avisoFotoAberto != null || _avisoAprovacaoAberto != null) return;
    if (_painel.alertasNovos.isNotEmpty || _painel.pendenteNovo != null || _painel.fotoNova != null) return;
    if (_painel.alteracaoNova != null || _painel.saqueNovo != null || _painel.exclusaoNova != null) return;
    _avisoFilialAberto = novo.id;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _abrirAvisoFilial(novo);
    });
  }

  Future<void> _abrirAvisoFilial(AvisoDaFilial novo) async {
    final ver = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        icon: const Icon(Icons.location_city, color: AppColors.warning, size: 36),
        title: Text('A filial de ${novo.cidade} mudou algo'),
        content: Text('${novo.quem}\n${novo.titulo}\n${novo.linhas.join('\n')}'),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('Depois')),
          FilledButton(onPressed: () => Navigator.of(ctx).pop(true), child: const Text('Ver histórico')),
        ],
      ),
    );
    _avisoFilialAberto = null;
    await _painel.marcarFilialVista();
    if (ver != true || !mounted) return;
    await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => HistoricoDasFiliaisTela(api: _painel.api)));
  }

  /// O servidor passou a pedir senha nova ou as duas etapas com a Central
  /// aberta: confere a conta, e a tela certa aparece sozinha.
  void _contaMudou() {
    if (!_painel.contaPrecisaDeAtencao) return;
    _painel.contaPrecisaDeAtencao = false;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) context.read<CentralState>().conferirConta();
    });
  }

  /// O que esta esperando a Central, para a faixa e o menu de aprovacoes.
  List<(String, int, IconData, VoidCallback)> _aprovacoes(PainelState p) {
    final i = p.indicadores;
    return [
      if (i.pendentes > 0) ('${i.pendentes} cadastro(s) de motorista', i.pendentes, Icons.person_add_alt_1, () => _irPara('motoristas')),
      if (i.paraConferir > 0) ('${i.paraConferir} foto(s), documento(s) ou carro(s)', i.paraConferir, Icons.photo_camera_outlined, () => _irPara('motoristas')),
      if (i.alteracoes > 0)
        (
          '${i.alteracoes} mudança(s) de dados',
          i.alteracoes,
          Icons.edit_note,
          () async {
            await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => PedidosDeAlteracaoScreen(api: p.api)));
            await p.atualizar();
          },
        ),
      if (i.categoriasPedidas > 0)
        (
          '${i.categoriasPedidas} pedido(s) de categoria',
          i.categoriasPedidas,
          Icons.directions_car_filled,
          () async {
            await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => PedidosDeCategoriaScreen(api: p.api)));
            await p.atualizar();
          },
        ),
      if (i.saques > 0) ('${i.saques} saque(s) pedido(s)', i.saques, Icons.payments_outlined, () => _irPara('financeiro')),
      if (i.exclusoes > 0)
        (
          '${i.exclusoes} pedido(s) de exclusão de conta',
          i.exclusoes,
          Icons.person_remove_outlined,
          () async {
            await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => PedidosDeExclusaoScreen(api: p.api)));
            await p.atualizar();
          },
        ),
    ];
  }

  Future<void> _verAprovacoes(PainelState p) async {
    final itens = _aprovacoes(p);
    if (itens.length == 1) {
      itens.first.$4();
      return;
    }
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: AppColors.surface,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Padding(
              padding: EdgeInsets.all(Spacing.lg),
              child: Text('Esperando a Central', style: AppText.heading),
            ),
            for (final it in itens)
              ListTile(
                leading: Icon(it.$3, color: AppColors.warning),
                title: Text(it.$1),
                trailing: const Icon(Icons.chevron_right),
                onTap: () {
                  Navigator.of(ctx).pop();
                  it.$4();
                },
              ),
            const SizedBox(height: Spacing.md),
          ],
        ),
      ),
    );
  }

  /// Aba aberta, pelo codigo (a lista muda conforme quem esta na Central).
  String _atual = 'mapa';

  void _ir(int i) {
    final abas = _abas(_painel);
    if (i < 0 || i >= abas.length) return;
    _irPara(abas[i].id);
  }

  void _irPara(String id) => setState(() {
        _atual = id;
        _abertas.add(id);
      });

  Widget _aba(String id) {
    if (!_abertas.contains(id)) return const SizedBox.shrink();
    switch (id) {
      case 'mapa':
        return VisaoGeral(abrirDespacho: () => _irPara('despacho'));
      case 'aovivo':
        return AoVivo(ativa: _atual == 'aovivo');
      case 'despacho':
        return const Despacho();
      case 'motoristas':
        return const Motoristas();
      case 'carros':
        return const FrotaTela(moto: false);
      case 'motos':
        return const FrotaTela(moto: true);
      case 'passageiros':
        return const Passageiros();
      case 'categorias':
        return const CategoriasTela();
      case 'tarifas':
        return const TarifasTela();
      case 'financeiro':
        return const Financeiro();
      case 'alertas':
        return const Alertas();
      case 'cupons':
        return const CuponsTela();
      case 'clube':
        return const ClubeTela();
      case 'carteiras':
        return const CarteirasTela();
      case 'entregas':
        return const EntregasTela();
      case 'comercios':
        return const ComerciosTela();
      case 'cidades':
        return const CidadesEquipeTela();
      case 'minhacidade':
        return const MinhaCidadeTela();
      case 'limpeza':
        return const LimpezaTela();
      default:
        return const SettingsScreen();
    }
  }

  /// Dono: escolhe a cidade no topo (todas, Goiatuba, Teutonia...).
  /// Operador: ve o nome da cidade dele, sem escolher.
  Widget _cidade(PainelState p) {
    final e = p.eu;
    if (e == null || (e.dono && e.pracas.length < 2)) return const SizedBox.shrink();
    if (!e.dono) {
      return Padding(
        padding: const EdgeInsets.only(right: Spacing.sm),
        child: Center(child: AppBadge(text: (e.pracaNome ?? 'Minha cidade').toUpperCase(), tone: AppBadgeTone.info)),
      );
    }
    return PopupMenuButton<String>(
      tooltip: 'Escolher a cidade',
      onSelected: (id) => p.escolherPraca(id == 'todas' ? null : id),
      itemBuilder: (_) => [
        CheckedPopupMenuItem(value: 'todas', checked: p.pracaEscolhida == null, child: const Text('Todas as cidades')),
        for (final c in e.pracas) CheckedPopupMenuItem(value: c.id, checked: p.pracaEscolhida == c.id, child: Text(c.rotulo)),
      ],
      child: Container(
        margin: const EdgeInsets.symmetric(horizontal: Spacing.xs),
        padding: const EdgeInsets.fromLTRB(Spacing.sm, 4, 2, 4),
        decoration: BoxDecoration(
          color: AppColors.brandSoft,
          borderRadius: BorderRadius.circular(Radii.pill),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.location_city, size: 18, color: AppColors.brand),
            const SizedBox(width: 4),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 64),
              child: Text(
                p.pracaEscolhida == null ? 'Todas' : p.nomeDaCidadeNaTela,
                overflow: TextOverflow.ellipsis,
                maxLines: 1,
                style: AppText.caption.copyWith(color: AppColors.brand, fontWeight: FontWeight.w600),
              ),
            ),
            const Icon(Icons.arrow_drop_down, color: AppColors.brand, size: 20),
          ],
        ),
      ),
    );
  }

  int _pendentes(PainelState p, CentralState c) => p.atualizadoEm == null ? c.pendingCount : p.indicadores.pendentes;

  @override
  Widget build(BuildContext context) {
    final p = context.watch<PainelState>();
    final central = context.watch<CentralState>();
    final fila = p.corridas.where((c) => c.naFila).length;

    final abas = _abas(p);
    // A aba aberta sumiu (ex.: a conta e de operador): volta para o mapa.
    if (!abas.any((a) => a.id == _atual)) _atual = 'mapa';
    _index = abas.indexWhere((a) => a.id == _atual);
    int? badge(String id) => switch (id) {
          'despacho' => fila == 0 ? null : fila,
          // Ao vivo (a cada 5 s), nao so quando a Central abre.
          'motoristas' => switch (_pendentes(p, central) + p.indicadores.paraConferir + p.indicadores.alteracoes) {
              0 => null,
              final n => n,
            },
          'financeiro' => p.indicadores.saques == 0 ? null : p.indicadores.saques,
          'passageiros' => p.indicadores.exclusoes == 0 ? null : p.indicadores.exclusoes,
          'alertas' => p.alertas.isEmpty ? null : p.alertas.length,
          _ => null,
        };
    final destinos = <ShellDestination>[
      for (final a in abas) ShellDestination(icon: a.icone, label: a.menu ?? a.titulo, badge: badge(a.id)),
    ];

    return ResponsiveShell(
      title: abas[_index].titulo,
      destinationIndex: _index,
      onDestinationSelected: _ir,
      destinations: destinos,
      actions: [
        _cidade(p),
        IconButton(
          tooltip: 'Atualizar',
          onPressed: _atualizando
              ? null
              : () async {
                  final messenger = ScaffoldMessenger.of(context);
                  setState(() => _atualizando = true);
                  try {
                    await Future.wait([p.atualizar(), central.loadAll()]);
                  } finally {
                    if (mounted) setState(() => _atualizando = false);
                  }
                  if (mounted) {
                    messenger.hideCurrentSnackBar();
                    messenger.showSnackBar(const SnackBar(
                      content: Text('Atualizado'),
                      duration: Duration(seconds: 1),
                    ));
                  }
                },
          icon: _atualizando
              ? const SizedBox(
                  width: 20,
                  height: 20,
                  child: CircularProgressIndicator(strokeWidth: 2.2, color: Colors.white),
                )
              : const Icon(Icons.refresh),
        ),
        // Ao vivo: bolinha verde (vermelha sem sinal) — ocupa pouco espaco
        // e deixa o nome da aba aparecer inteiro no celular.
        Padding(
          padding: const EdgeInsets.only(right: Spacing.md, left: Spacing.xs),
          child: Tooltip(
            message: p.erro == null ? 'Ao vivo: atualiza a cada 5 segundos' : 'Sem sinal do servidor',
            child: Center(
              child: Container(
                width: 12,
                height: 12,
                decoration: BoxDecoration(
                  color: p.erro == null ? AppColors.success : AppColors.danger,
                  shape: BoxShape.circle,
                  boxShadow: [
                    BoxShadow(
                      color: (p.erro == null ? AppColors.success : AppColors.danger).withValues(alpha: 0.35),
                      blurRadius: 0,
                      spreadRadius: 3,
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
      child: Column(
        children: [
          // Faixa fixa enquanto houver algo esperando a Central (nada fica
          // esquecido: Evandro, 10/10/2026).
          if (p.indicadores.aprovacoes > 0)
            Material(
              color: AppColors.warning,
              child: InkWell(
                onTap: () => _verAprovacoes(p),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: Spacing.lg, vertical: Spacing.sm),
                  child: Row(
                    children: [
                      const Icon(Icons.notifications_active_outlined, color: Colors.white),
                      const SizedBox(width: Spacing.md),
                      Expanded(
                        child: Text(
                          p.indicadores.aprovacoes == 1
                              ? 'Esperando a Central: ${_aprovacoes(p).map((a) => a.$1).join(' · ')}'
                              : '${p.indicadores.aprovacoes} aprovações esperando: ${_aprovacoes(p).map((a) => a.$1).join(' · ')}',
                          style: AppText.bodyStrong.copyWith(color: Colors.white),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      const Text('VER', style: TextStyle(color: Colors.white, fontWeight: FontWeight.w800)),
                    ],
                  ),
                ),
              ),
            ),
          Expanded(
            child: Stack(
        children: [
          Positioned.fill(
            child: IndexedStack(
              index: _index,
              // Trocou a cidade no topo: cada aba recarrega do zero, ja filtrada.
              children: [for (final a in abas) KeyedSubtree(key: ValueKey('${a.id}|${p.pracaEscolhida}'), child: _aba(a.id))],
            ),
          ),
          if (p.alertas.isNotEmpty)
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              child: Material(
                color: AppColors.danger,
                child: InkWell(
                  onTap: () => abrirSos(context, p.alertas.first),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: Spacing.lg, vertical: Spacing.md),
                    child: Row(
                      children: [
                        const Icon(Icons.sos, color: Colors.white, size: 28),
                        const SizedBox(width: Spacing.md),
                        Expanded(
                          child: Text(
                            p.alertas.length == 1
                                ? 'SOS: ${p.alertas.first.papelNome} ${p.alertas.first.quem} pediu socorro'
                                : '${p.alertas.length} pedidos de SOS abertos',
                            style: AppText.bodyStrong.copyWith(color: Colors.white),
                          ),
                        ),
                        const Text('ABRIR', style: TextStyle(color: Colors.white, fontWeight: FontWeight.w800)),
                      ],
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
          ),
        ],
      ),
    );
  }
}

class _Aba {
  const _Aba(this.id, this.titulo, this.icone, {this.soDono = false, this.menu});

  final String id;
  final String titulo;
  final IconData icone;

  /// So o dono da Central ve esta aba.
  final bool soDono;

  /// Nome mais curto no menu (ex.: "Alertas").
  final String? menu;
}
