import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../core/avisos.dart';
import '../core/central.dart';
import '../core/theme/app_theme.dart';
import '../core/utils/formatters.dart';
import '../core/utils/geo.dart';
import '../data/models/driver_models.dart';
import '../state/driver_state.dart';
import '../widgets/deslizar.dart';
import '../widgets/ride_map.dart';
import 'chat_screen.dart';
import 'sos_screen.dart';
import 'wallet_screen.dart';

/// Execucao da corrida em 3 etapas:
/// 1. A caminho do passageiro (navegar, ligar, "Cheguei ao local");
/// 2. Viagem (deslizar INICIAR VIAGEM, rota ate o destino, SOS);
/// 3. Finalizacao (deslizar FINALIZAR VIAGEM, resumo financeiro, nota do
///    passageiro e Concluir).
/// Se o aplicativo fechar no meio, ao abrir de novo ele volta para a etapa
/// certa (a corrida e conferida no servidor).
class RideScreen extends StatelessWidget {
  const RideScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final d = context.watch<DriverState>();
    final ride = d.activeRide;
    if (ride == null) return const SizedBox.shrink();
    final offer = ride.offer;
    final fase = ride.phase;
    final indoBuscar = fase == RidePhase.toPickup || fase == RidePhase.waitingPassenger;
    // Rotas pelas ruas; o traco some atras do carro conforme ele anda.
    final ateEmbarque = fase == RidePhase.toPickup ? restanteDaRota(d.position, d.routeToPickup) : const <Coords>[];
    final viagem = switch (fase) {
      RidePhase.inProgress => restanteDaRota(d.position, d.tripRoute),
      RidePhase.toPickup || RidePhase.waitingPassenger => d.tripRoute,
      RidePhase.completed => const <Coords>[],
    };

    return Scaffold(
      backgroundColor: AppColors.background,
      body: Column(
        // Largura toda para o mapa (sem isto a pilha do mapa ficava da
        // largura do botao de voltar e o mapa virava uma fita no meio).
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: Stack(
              children: [
                Positioned.fill(
                  child: RideMap(
                    // O taximetro fica no alto, a esquerda: a atribuicao vai abaixo dele.
                    atribuicaoTopo: 150,
                    center: indoBuscar ? offer.pickupCoords : offer.dropoffCoords,
                    span: 0.04,
                    rounded: false,
                    // A cada etapa: o carro e para onde ele vai, inteiros na tela.
                    enquadrar: [d.position, indoBuscar ? offer.pickupCoords : offer.dropoffCoords],
                    enquadrarChave: fase,
                    enquadrarMargem: const EdgeInsets.fromLTRB(56, 150, 56, 56),
                    route: viagem,
                    driverRoute: ateEmbarque,
                    minhaPosicao: d.position,
                    markers: [
                      MapMarker(id: 'me', coords: d.position, kind: d.vehicle?.moto == true ? MarkerKind.moto : MarkerKind.car, rumo: d.rumo, situacao: d.situacaoDoCarro),
                      MapMarker(id: 'pickup', coords: offer.pickupCoords, kind: MarkerKind.pickup),
                      for (var i = 0; i < offer.paradas.length; i++)
                        MapMarker(id: 'parada$i', coords: offer.paradas[i].coords, kind: MarkerKind.dropoff),
                      if (!offer.semDestino) MapMarker(id: 'dropoff', coords: offer.dropoffCoords, kind: MarkerKind.dropoff),
                    ],
                  ),
                ),
                SafeArea(
                  child: Padding(
                    padding: const EdgeInsets.all(Spacing.lg),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              _Etapa(fase: fase, entrega: offer.entrega != null),
                              if (fase != RidePhase.completed) ...[
                                const SizedBox(height: Spacing.sm),
                                _ValorDaCorrida(d: d, fase: fase),
                              ],
                            ],
                          ),
                        ),
                        const SizedBox(width: Spacing.sm),
                        Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (fase != RidePhase.completed)
                              FloatingActionButton(
                                heroTag: 'sos-corrida',
                                backgroundColor: AppColors.danger,
                                tooltip: 'SOS',
                                onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const SosScreen())),
                                child: const Text('SOS', style: TextStyle(color: Colors.white, fontWeight: FontWeight.w800)),
                              ),
                            // Saldo baixo durante a corrida: so este icone
                            // pequeno (sem faixa cobrindo mapa ou botoes).
                            if (d.saldoEmAlerta) ...[
                              const SizedBox(height: Spacing.sm),
                              _IconeSaldo(critico: d.carteira?.isInsufficient == true),
                            ],
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
          Container(
            decoration: const BoxDecoration(
              color: AppColors.surface,
              borderRadius: BorderRadius.vertical(top: Radius.circular(Radii.lg)),
              boxShadow: [BoxShadow(color: Color(0x26000000), blurRadius: 18, offset: Offset(0, -4))],
            ),
            constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * 0.62),
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(Spacing.lg),
              child: switch (fase) {
                RidePhase.toPickup => _ACaminho(d: d, ride: ride),
                RidePhase.waitingPassenger => _Esperando(d: d, ride: ride),
                RidePhase.inProgress => _Viagem(d: d, ride: ride),
                RidePhase.completed => _Resumo(d: d, ride: ride),
              },
            ),
          ),
        ],
      ),
    );
  }
}

class _Etapa extends StatelessWidget {
  const _Etapa({required this.fase, this.entrega = false});

  final RidePhase fase;
  final bool entrega;

  @override
  Widget build(BuildContext context) {
    final (n, texto) = switch (fase) {
      RidePhase.toPickup => (1, entrega ? 'A caminho da coleta' : 'A caminho'),
      RidePhase.waitingPassenger => (1, entrega ? 'Na coleta' : 'No embarque'),
      RidePhase.inProgress => (2, entrega ? 'Levando a entrega' : 'Em viagem'),
      RidePhase.completed => (3, entrega ? 'Entregue' : 'Finalizada'),
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: Spacing.md, vertical: Spacing.sm),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(Radii.pill),
        boxShadow: const [BoxShadow(color: Color(0x33000000), blurRadius: 8)],
      ),
      child: Text('Etapa $n de 3 · $texto', maxLines: 1, overflow: TextOverflow.ellipsis, style: AppText.bodyStrong),
    );
  }
}

/// Valor no canto da tela (Evandro, 08/10/2026: "quando ele aceita a
/// corrida... aparecer o valor, a contagem do valor na corrida").
/// - A caminho e no embarque: o valor estimado.
/// - Em viagem: o TAXIMETRO correndo (bandeirada + km rodado + tempo +
///   espera), atualizado a cada segundo; ou o preco fechado, se a Central
///   escolheu cobrar assim.
class _ValorDaCorrida extends StatefulWidget {
  const _ValorDaCorrida({required this.d, required this.fase});

  final DriverState d;
  final RidePhase fase;

  @override
  State<_ValorDaCorrida> createState() => _ValorDaCorridaState();
}

class _ValorDaCorridaState extends State<_ValorDaCorrida> {
  Timer? _relogio;

  @override
  void initState() {
    super.initState();
    _relogio = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted && widget.fase == RidePhase.inProgress) setState(() {});
    });
  }

  @override
  void dispose() {
    _relogio?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final d = widget.d;
    final emViagem = widget.fase == RidePhase.inProgress;
    final correndo = emViagem && !d.precoFechado && d.tarifa != null;
    final rotulo = !emViagem ? 'Valor estimado' : (d.precoFechado ? 'Preço fechado' : 'Taxímetro');
    final seg = d.segundosDeViagem;
    final tempo = '${(seg ~/ 60).toString().padLeft(2, '0')}:${(seg % 60).toString().padLeft(2, '0')}';
    return Semantics(
      label: '$rotulo ${formatMoney(d.valorAgoraCents)}',
      child: Container(
        key: const ValueKey('valor-da-corrida'),
        padding: const EdgeInsets.symmetric(horizontal: Spacing.md, vertical: Spacing.sm),
        decoration: BoxDecoration(
          color: AppColors.surface,
          borderRadius: BorderRadius.circular(Radii.md),
          border: Border.all(color: correndo ? AppColors.primary : AppColors.border, width: correndo ? 2 : 1),
          boxShadow: const [BoxShadow(color: Color(0x33000000), blurRadius: 8)],
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(correndo ? Icons.speed : Icons.payments_outlined, size: 16, color: AppColors.textMuted),
                const SizedBox(width: 4),
                // Flexible: celular pequeno com letra grande (auditoria 06/11/2026).
                Flexible(child: Text(rotulo, style: AppText.caption.copyWith(color: AppColors.textMuted))),
              ],
            ),
            Text(
              formatMoney(d.valorAgoraCents),
              style: AppText.title.copyWith(color: AppColors.primaryDark, fontWeight: FontWeight.w800),
            ),
            if (correndo)
              Text(
                '${formatDistance(d.taximetro.metros)} · $tempo',
                style: AppText.caption.copyWith(color: AppColors.textMuted),
              ),
            // Paradas que o passageiro pediu (1 min ou mais parado) entram na conta.
            if (correndo && d.paradasValendo > 0)
              Text(
                'Parado ${(d.paradasValendo / 60).floor()} min',
                style: AppText.caption.copyWith(color: AppColors.warning, fontWeight: FontWeight.w600),
              ),
          ],
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Pecas comuns
// ---------------------------------------------------------------------------

Future<void> _navegar(Coords destino, {bool waze = false}) async {
  final uri = waze
      ? Uri.parse('https://waze.com/ul?ll=${destino.latitude},${destino.longitude}&navigate=yes')
      : Uri.parse('https://www.google.com/maps/dir/?api=1&destination=${destino.latitude},${destino.longitude}&travelmode=driving');
  final abriu = await launchUrl(uri, mode: LaunchMode.externalApplication);
  if (!abriu) avisar('Não foi possível abrir o aplicativo de mapas.');
}

class _Passageiro extends StatelessWidget {
  const _Passageiro({required this.d, required this.offer});

  final DriverState d;
  final RideOffer offer;

  @override
  Widget build(BuildContext context) {
    final tel = d.telefonePassageiro;
    return Row(
      children: [
        CircleAvatar(
          radius: 22,
          backgroundColor: AppColors.brandSoft,
          child: Text(offer.solicitanteIniciais, style: AppText.bodyStrong.copyWith(color: AppColors.brand)),
        ),
        const SizedBox(width: Spacing.md),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(offer.solicitanteNome, style: AppText.heading, maxLines: 1, overflow: TextOverflow.ellipsis),
              Text(
                offer.entrega != null ? 'Entrega · ${offer.paymentMethod}' : '★ ${offer.passengerRating.toStringAsFixed(1)} · ${offer.paymentMethod}',
                style: AppText.caption.copyWith(color: AppColors.textMuted),
              ),
            ],
          ),
        ),
        IconButton.filledTonal(
          tooltip: 'Mensagens',
          onPressed: () {
            d.mensagensLidas();
            Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => ChatScreen(
                  api: d.api,
                  caminho: '/driver/rides/${offer.id}/messages',
                  titulo: 'Conversa com ${offer.solicitanteNome.split(' ').first}',
                  atalhos: const [
                    'Estou a caminho',
                    'Cheguei, estou te aguardando',
                    'Pode descer, por favor?',
                    'Trânsito lento, chego em alguns minutos',
                    'Não estou te encontrando',
                  ],
                ),
              ),
            );
          },
          icon: Badge(
            isLabelVisible: d.mensagensNaoLidas > 0,
            label: Text('${d.mensagensNaoLidas}'),
            child: const Icon(Icons.forum_outlined),
          ),
        ),
        if (tel != null && tel.isNotEmpty) ...[
          IconButton.filledTonal(
            tooltip: 'Ligar',
            onPressed: () => launchUrl(Uri.parse('tel:$tel')),
            icon: const Icon(Icons.call),
          ),
          IconButton.filledTonal(
            tooltip: 'WhatsApp',
            onPressed: () => abrirWhatsApp(tel, 'Olá! Sou o motorista da Fortaleza Move.'),
            icon: const Icon(Icons.chat),
          ),
        ],
      ],
    );
  }
}

class _Endereco extends StatelessWidget {
  const _Endereco({required this.rotulo, required this.texto, required this.cor});

  final String rotulo;
  final String texto;
  final Color cor;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: Spacing.sm),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.place, color: cor, size: 22),
          const SizedBox(width: Spacing.sm),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(rotulo, style: AppText.caption.copyWith(color: AppColors.textMuted)),
                Text(texto, style: AppText.body),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _BotoesNavegar extends StatelessWidget {
  const _BotoesNavegar({required this.destino});

  final Coords destino;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Expanded(
          child: OutlinedButton.icon(
            onPressed: () => _navegar(destino),
            icon: const Icon(Icons.navigation_outlined),
            label: const Text('Google Maps', maxLines: 1, softWrap: false, overflow: TextOverflow.fade),
          ),
        ),
        const SizedBox(width: Spacing.sm),
        Expanded(
          child: OutlinedButton.icon(
            onPressed: () => _navegar(destino, waze: true),
            icon: const Icon(Icons.directions_car_outlined),
            label: const Text('Waze'),
          ),
        ),
      ],
    );
  }
}

Future<void> _cancelar(BuildContext context, DriverState d) async {
  const motivos = [
    'Passageiro não apareceu',
    'Passageiro pediu para cancelar',
    'Problema com o carro',
    'Endereço errado ou perigoso',
    'Outro motivo',
  ];
  final motivo = await showModalBottomSheet<String>(
    context: context,
    backgroundColor: AppColors.surface,
    isScrollControlled: true,
    builder: (ctx) => _SoDestaCorrida(
      d: d,
      child: SafeArea(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Padding(padding: EdgeInsets.all(Spacing.lg), child: Text('Por que vai cancelar?', style: AppText.heading)),
              for (final m in motivos) ListTile(title: Text(m), onTap: () => Navigator.of(ctx).pop(m)),
              TextButton(onPressed: () => Navigator.of(ctx).pop(), child: const Text('Voltar')),
            ],
          ),
        ),
      ),
    ),
  );
  if (motivo == null) return;
  await d.cancelarCorrida(motivo);
}

// ---------------------------------------------------------------------------
// Etapa 1: a caminho e esperando no embarque
// ---------------------------------------------------------------------------

class _ACaminho extends StatelessWidget {
  const _ACaminho({required this.d, required this.ride});

  final DriverState d;
  final DriverRide ride;

  @override
  Widget build(BuildContext context) {
    final offer = ride.offer;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(offer.entrega != null ? 'A caminho da coleta' : 'A caminho do passageiro', style: AppText.title),
        const SizedBox(height: Spacing.md),
        if (offer.entrega != null) ...[_FaixaEntrega(entrega: offer.entrega!), const SizedBox(height: Spacing.sm)],
        _Passageiro(d: d, offer: offer),
        _Endereco(rotulo: offer.entrega != null ? 'Coletar em' : 'Buscar em', texto: offer.pickupAddress, cor: AppColors.primary),
        _BotoesNavegar(destino: offer.pickupCoords),
        const SizedBox(height: Spacing.md),
        SizedBox(
          height: 56,
          child: FilledButton.icon(
            onPressed: d.enviandoEtapa ? null : d.markArrived,
            icon: const Icon(Icons.flag),
            label: Text(d.enviandoEtapa ? 'Enviando...' : 'Cheguei ao local', style: AppText.button.copyWith(color: AppColors.onBrand)),
          ),
        ),
        TextButton(
          onPressed: () => _cancelar(context, d),
          child: const Text('Cancelar corrida', style: TextStyle(color: AppColors.danger)),
        ),
      ],
    );
  }
}

class _Esperando extends StatefulWidget {
  const _Esperando({required this.d, required this.ride});

  final DriverState d;
  final DriverRide ride;

  @override
  State<_Esperando> createState() => _EsperandoState();
}

class _EsperandoState extends State<_Esperando> {
  Timer? _relogio;

  @override
  void initState() {
    super.initState();
    _relogio = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _relogio?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final d = widget.d;
    final offer = widget.ride.offer;
    final espera = DateTime.now().difference(d.chegouEm ?? DateTime.now());
    final mm = espera.inMinutes.toString().padLeft(2, '0');
    final ss = (espera.inSeconds % 60).toString().padLeft(2, '0');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(child: Text(offer.entrega != null ? 'No local de coleta' : 'Esperando o passageiro', style: AppText.title)),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: Spacing.md, vertical: Spacing.xs),
              decoration: BoxDecoration(color: AppColors.warningSoft, borderRadius: BorderRadius.circular(Radii.pill)),
              child: Text('$mm:$ss', style: AppText.heading.copyWith(color: AppColors.warning)),
            ),
          ],
        ),
        const SizedBox(height: Spacing.md),
        if (offer.entrega != null) ...[_FaixaEntrega(entrega: offer.entrega!), const SizedBox(height: Spacing.sm)],
        _Passageiro(d: d, offer: offer),
        _Endereco(rotulo: offer.entrega != null ? 'Coleta' : 'Embarque', texto: offer.pickupAddress, cor: AppColors.primary),
        const SizedBox(height: Spacing.lg),
        Deslizar(
          texto: offer.entrega != null ? 'CONFIRMAR COLETA' : 'INICIAR VIAGEM',
          ocupado: d.enviandoEtapa,
          // A cidade pede o codigo de embarque? Quem responde e o servidor.
          aoConfirmar: () async {
            final r = await d.startRide();
            if (r == InicioDaViagem.pedeCodigo && context.mounted) unawaited(pedirCodigoDeEmbarque(context, d));
          },
        ),
        TextButton(
          onPressed: () => _cancelar(context, d),
          child: const Text('Cancelar corrida', style: TextStyle(color: AppColors.danger)),
        ),
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// Etapa 2: viagem
// ---------------------------------------------------------------------------

class _Viagem extends StatelessWidget {
  const _Viagem({required this.d, required this.ride});

  final DriverState d;
  final DriverRide ride;

  @override
  Widget build(BuildContext context) {
    final offer = ride.offer;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(offer.entrega != null ? 'Levando a encomenda' : 'Viagem em andamento', style: AppText.title),
        Text(
          d.precoFechado
              ? 'Preço fechado: ${formatMoney(offer.fareCents)}, o valor combinado no pedido.'
              : 'O valor corre pelo taxímetro (no canto da tela): bandeirada, km rodado, tempo e espera.',
          style: AppText.caption.copyWith(color: AppColors.textMuted),
        ),
        const SizedBox(height: Spacing.md),
        if (offer.entrega != null) ...[_FaixaEntrega(entrega: offer.entrega!, comQuemRecebe: true), const SizedBox(height: Spacing.sm)],
        _Passageiro(d: d, offer: offer),
        // Etapa 3: paradas na ordem, cada uma com o seu caminho.
        for (var i = 0; i < offer.paradas.length; i++) ...[
          _Endereco(
            rotulo: offer.paradas[i].entrega != null ? 'Entrega ${i + 1} de ${offer.paradas.length + 1}' : 'Parada ${i + 1}',
            texto: offer.paradas[i].address,
            cor: offer.paradas[i].entrega?.entregue == true ? AppColors.success : AppColors.warning,
          ),
          if (offer.paradas[i].entrega != null) _EntregaDaParadaCard(d: d, parada: offer.paradas[i], proxima: _ehProximaParada(offer, i)),
          if (offer.paradas[i].entrega?.entregue != true) _BotoesNavegar(destino: offer.paradas[i].coords),
        ],
        if (offer.semDestino)
          _Endereco(rotulo: 'Destino', texto: 'Sem destino: pergunte ao passageiro. O valor sai pelo taxímetro.', cor: AppColors.danger)
        else ...[
          _Endereco(rotulo: offer.entrega != null ? 'Entregar em' : 'Destino', texto: offer.dropoffAddress, cor: AppColors.danger),
          _BotoesNavegar(destino: offer.dropoffCoords),
        ],
        const SizedBox(height: Spacing.lg),
        if (offer.faltaEntregarParada)
          Text(
            'Confirme as entregas anteriores, na ordem, antes de encerrar a última.',
            key: const ValueKey('falta-entregar-parada'),
            style: AppText.caption.copyWith(color: AppColors.textMuted),
            textAlign: TextAlign.center,
          )
        else if (offer.entrega != null)
          Deslizar(texto: offer.paradas.any((p) => p.entrega != null) ? 'CONFIRMAR ÚLTIMA ENTREGA' : 'CONFIRMAR ENTREGA', cor: AppColors.danger, ocupado: d.enviandoEtapa, aoConfirmar: () => pedirCodigoDaEntrega(context, d))
        else
          Deslizar(texto: 'FINALIZAR VIAGEM', cor: AppColors.danger, ocupado: d.enviandoEtapa, aoConfirmar: d.finishRide),
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// Etapa 3: resumo financeiro, nota do passageiro e Concluir
// ---------------------------------------------------------------------------

class _Resumo extends StatelessWidget {
  const _Resumo({required this.d, required this.ride});

  final DriverState d;
  final DriverRide ride;

  int _v(String chave, int padrao) => (d.resumoFinal?[chave] as num?)?.toInt() ?? padrao;

  @override
  Widget build(BuildContext context) {
    final offer = ride.offer;
    final total = _v('finalFareCents', d.valorFinalCents ?? offer.fareCents);
    final desconto = _v('discountCents', 0);
    final cobrar = _v('toCollectCents', total - desconto);
    final taxa = _v('commissionCents', offer.fareCents - offer.earningCents);
    final liquido = _v('driverEarningCents', total - taxa);
    final percentual = total > 0 ? (taxa * 100 / total) : 0;
    final pagoNoApp = offer.paymentMethod == 'Carteira';
    final saldo = d.carteira?.balanceCents;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Text('Viagem finalizada', style: AppText.title),
        const SizedBox(height: Spacing.md),
        Container(
          padding: const EdgeInsets.all(Spacing.lg),
          decoration: BoxDecoration(color: AppColors.primarySoft, borderRadius: BorderRadius.circular(Radii.md)),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                pagoNoApp ? 'Corrida paga via app' : 'Cobrar do passageiro (${offer.paymentMethod})',
                style: AppText.bodyStrong.copyWith(color: AppColors.primaryDark),
              ),
              Text(formatMoney(pagoNoApp ? 0 : cobrar), style: AppText.display.copyWith(color: AppColors.primaryDark)),
              if (desconto > 0)
                Text(
                  'Cupom de ${formatMoney(desconto)}: a Central paga essa diferença na sua carteira.',
                  style: AppText.caption.copyWith(color: AppColors.textMuted),
                ),
            ],
          ),
        ),
        const SizedBox(height: Spacing.md),
        _Linha('Valor total da corrida', formatMoney(total)),
        _Linha('Taxa da Central (${percentual.toStringAsFixed(0)}%)', '- ${formatMoney(taxa)}', cor: AppColors.danger),
        _Linha('Seu ganho líquido', formatMoney(liquido), forte: true),
        Text('A taxa foi descontada automaticamente do saldo da sua carteira.', style: AppText.caption.copyWith(color: AppColors.textMuted)),
        if (saldo != null) _Linha('Saldo da carteira agora', formatMoney(saldo), cor: saldo <= 0 ? AppColors.danger : AppColors.text),
        if (saldo != null && saldo <= 0)
          Text('Saldo insuficiente — solicite recarga à Central.', style: AppText.caption.copyWith(color: AppColors.danger)),
        const SizedBox(height: Spacing.lg),
        const Text('Como foi o passageiro?', style: AppText.heading),
        _Estrelas(nota: d.notaPassageiro, aoEscolher: d.notaPassageiro == null ? (n) => d.avaliarPassageiro(n) : null),
        const SizedBox(height: Spacing.lg),
        SizedBox(
          height: 56,
          child: FilledButton(
            onPressed: d.closeRide,
            child: Text('Concluir', style: AppText.button.copyWith(color: AppColors.onBrand)),
          ),
        ),
      ],
    );
  }
}

class _Linha extends StatelessWidget {
  const _Linha(this.rotulo, this.valor, {this.cor = AppColors.text, this.forte = false});

  final String rotulo;
  final String valor;
  final Color cor;
  final bool forte;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: [
          Expanded(child: Text(rotulo, style: AppText.body.copyWith(color: AppColors.textMuted))),
          Text(valor, style: (forte ? AppText.heading : AppText.bodyStrong).copyWith(color: cor)),
        ],
      ),
    );
  }
}

class _Estrelas extends StatelessWidget {
  const _Estrelas({required this.nota, required this.aoEscolher});

  final int? nota;
  final ValueChanged<int>? aoEscolher;

  @override
  Widget build(BuildContext context) {
    return Wrap(
      alignment: WrapAlignment.center,
      children: [
        for (var i = 1; i <= 5; i++)
          IconButton(
            iconSize: 36,
            tooltip: '$i estrela${i > 1 ? 's' : ''}',
            onPressed: aoEscolher == null ? null : () => aoEscolher!(i),
            icon: Icon((nota ?? 0) >= i ? Icons.star : Icons.star_border, color: AppColors.gold),
          ),
      ],
    );
  }
}

/// Icone pequeno de saldo baixo durante a corrida (Evandro, 30/10/2026).
class _IconeSaldo extends StatelessWidget {
  const _IconeSaldo({required this.critico});

  final bool critico;

  @override
  Widget build(BuildContext context) {
    final cor = critico ? AppColors.danger : AppColors.warning;
    return Tooltip(
      message: critico ? 'Saldo insuficiente' : 'Saldo se esgotando',
      child: Material(
        color: AppColors.surface,
        shape: const CircleBorder(),
        elevation: 2,
        child: InkWell(
          key: const ValueKey('icone-saldo-corrida'),
          customBorder: const CircleBorder(),
          onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const WalletScreen())),
          child: SizedBox(
            width: 36,
            height: 36,
            child: Icon(Icons.account_balance_wallet, size: 20, color: cor),
          ),
        ),
      ),
    );
  }
}

/// Entrega (Etapa 5): o que vai e, na viagem, quem recebe (com o telefone).
class _FaixaEntrega extends StatelessWidget {
  const _FaixaEntrega({required this.entrega, this.comQuemRecebe = false});

  final EntregaDoChamado entrega;
  final bool comQuemRecebe;

  @override
  Widget build(BuildContext context) {
    final tel = entrega.destinatarioTelefone.replaceAll(RegExp(r'\D'), '');
    return Container(
      key: const ValueKey('faixa-entrega'),
      padding: const EdgeInsets.all(Spacing.md),
      decoration: BoxDecoration(color: AppColors.brandSoft, borderRadius: BorderRadius.circular(Radii.sm)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.inventory_2_outlined, color: AppColors.brand),
              const SizedBox(width: Spacing.sm),
              Text('ENTREGA', style: AppText.bodyStrong.copyWith(color: AppColors.brand, letterSpacing: 1)),
            ],
          ),
          const SizedBox(height: Spacing.xs),
          Text(entrega.descricao, style: AppText.bodyStrong),
          if (comQuemRecebe) ...[
            const SizedBox(height: Spacing.xs),
            Row(
              children: [
                Expanded(child: Text('Quem recebe: ${entrega.destinatarioNome}', style: AppText.body)),
                if (tel.isNotEmpty)
                  TextButton.icon(
                    onPressed: () => launchUrl(Uri.parse('tel:+$tel')),
                    icon: const Icon(Icons.call, size: 18),
                    label: const Text('Ligar'),
                  ),
              ],
            ),
            Text(
              'Na entrega, peça a quem recebe o código de 4 números.',
              style: AppText.caption.copyWith(color: AppColors.textMuted),
            ),
          ],
        ],
      ),
    );
  }
}

/// A proxima parada a entregar (a primeira ainda nao entregue): so ela mostra o botao.
bool _ehProximaParada(RideOffer offer, int i) {
  final primeira = offer.paradas.indexWhere((p) => p.entrega != null && !p.entrega!.entregue);
  return primeira == i;
}

/// Varias entregas: quem recebe nesta parada e o botao para confirmar com o codigo dela.
class _EntregaDaParadaCard extends StatelessWidget {
  const _EntregaDaParadaCard({required this.d, required this.parada, required this.proxima});

  final DriverState d;
  final ParadaDaCorrida parada;
  final bool proxima;

  @override
  Widget build(BuildContext context) {
    final e = parada.entrega!;
    final tel = e.destinatarioTelefone.replaceAll(RegExp(r'\D'), '');
    return Container(
      key: ValueKey('parada-entrega-${parada.sequencia}'),
      margin: const EdgeInsets.only(bottom: Spacing.sm),
      padding: const EdgeInsets.all(Spacing.md),
      decoration: BoxDecoration(color: AppColors.brandSoft, borderRadius: BorderRadius.circular(Radii.sm)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(children: [
            Icon(e.entregue ? Icons.check_circle : Icons.inventory_2_outlined, color: e.entregue ? AppColors.success : AppColors.brand),
            const SizedBox(width: Spacing.sm),
            Expanded(child: Text(e.descricao, style: AppText.bodyStrong, maxLines: 2, overflow: TextOverflow.ellipsis)),
          ]),
          const SizedBox(height: Spacing.xs),
          Row(children: [
            Expanded(child: Text('Quem recebe: ${e.destinatarioNome}', style: AppText.body)),
            if (tel.isNotEmpty && !e.entregue)
              TextButton.icon(onPressed: () => launchUrl(Uri.parse('tel:+$tel')), icon: const Icon(Icons.call, size: 18), label: const Text('Ligar')),
          ]),
          if (e.entregue)
            Text('Entregue ✔', style: AppText.caption.copyWith(color: AppColors.success, fontWeight: FontWeight.w700))
          else if (proxima)
            SizedBox(
              width: double.infinity,
              child: FilledButton(
                key: ValueKey('entregar-parada-${parada.sequencia}'),
                onPressed: () => pedirCodigoDaParada(context, d, parada),
                child: Text('Entregar (peça o código de ${e.destinatarioNome.split(' ').first})'),
              ),
            )
          else
            Text('Entregue as anteriores primeiro.', style: AppText.caption.copyWith(color: AppColors.textMuted)),
        ],
      ),
    );
  }
}

/// Janela do codigo de uma entrega do caminho (varias entregas): igual a da ultima, mas confirma so a parada.
Future<void> pedirCodigoDaParada(BuildContext context, DriverState d, ParadaDaCorrida parada) async {
  final campo = TextEditingController();
  var enviando = false;
  await showDialog<void>(
    context: context,
    builder: (_) => _SoDestaCorrida(
      d: d,
      fase: RidePhase.inProgress,
      child: StatefulBuilder(
      builder: (ctx, setState) {
        Future<void> confirmar() async {
          if (enviando) return;
          setState(() => enviando = true);
          final ok = await d.entregarParada(parada.sequencia, campo.text.trim());
          if (!ctx.mounted) return;
          if (ok) {
            _fecharJanela(ctx);
          } else {
            setState(() => enviando = false);
          }
        }

        return AlertDialog(
          title: Text('Código de ${parada.entrega?.destinatarioNome ?? 'quem recebe'}'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('Peça a quem recebe o código de 4 números e digite aqui.'),
              const SizedBox(height: Spacing.md),
              TextField(
                key: const ValueKey('campo-codigo-parada'),
                controller: campo,
                autofocus: true,
                keyboardType: TextInputType.number,
                maxLength: 4,
                textAlign: TextAlign.center,
                style: AppText.title.copyWith(letterSpacing: 8),
                decoration: const InputDecoration(counterText: '', hintText: '0000'),
                onSubmitted: (_) => confirmar(),
              ),
              if (d.erroDaEntrega != null)
                Text(d.erroDaEntrega!, style: AppText.body.copyWith(color: AppColors.danger, fontWeight: FontWeight.w600)),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.of(ctx).pop(), child: const Text('Voltar')),
            FilledButton(onPressed: enviando ? null : confirmar, child: const Text('Confirmar')),
          ],
        );
      },
    )),
  );
}

/// Janela do codigo da entrega: o motorista digita os 4 numeros que quem
/// recebe disse. Errado: mostra o motivo (quantas tentativas restam).
Future<void> pedirCodigoDaEntrega(BuildContext context, DriverState d) async {
  final campo = TextEditingController();
  var enviando = false;
  await showDialog<void>(
    context: context,
    builder: (_) => _SoDestaCorrida(
      d: d,
      fase: RidePhase.inProgress,
      child: StatefulBuilder(
      builder: (ctx, setState) {
        Future<void> confirmar() async {
          if (enviando) return;
          setState(() => enviando = true);
          final ok = await d.finishRide(codigoEntrega: campo.text.trim());
          if (!ctx.mounted) return;
          if (ok) {
            _fecharJanela(ctx);
          } else {
            setState(() => enviando = false);
          }
        }

        return AlertDialog(
          title: const Text('Código da entrega'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('Peça a quem recebe o código de 4 números e digite aqui.'),
              const SizedBox(height: Spacing.md),
              TextField(
                key: const ValueKey('campo-codigo-entrega'),
                controller: campo,
                autofocus: true,
                keyboardType: TextInputType.number,
                maxLength: 4,
                textAlign: TextAlign.center,
                style: AppText.title.copyWith(letterSpacing: 8),
                decoration: const InputDecoration(counterText: '', hintText: '0000'),
                onSubmitted: (_) => confirmar(),
              ),
              if (d.erroDaEntrega != null)
                Text(d.erroDaEntrega!, style: AppText.body.copyWith(color: AppColors.danger, fontWeight: FontWeight.w600)),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.of(ctx).pop(), child: const Text('Voltar')),
            FilledButton(onPressed: enviando ? null : confirmar, child: const Text('Confirmar entrega')),
          ],
        );
      },
    )),
  );
}

// ---------------------------------------------------------------------------
// Janelas que so valem para a corrida em que abriram
// ---------------------------------------------------------------------------

/// Fecha a janela se ela ainda for a da frente (a guarda abaixo pode ter
/// fechado antes: um segundo pop levaria a tela de tras junto).
void _fecharJanela(BuildContext context) {
  if (ModalRoute.of(context)?.isCurrent ?? false) Navigator.of(context).pop();
}

/// Fecha a janela sozinha quando a corrida dela acaba, muda ou sai da etapa.
/// Sem isto, a janela do codigo de uma corrida cancelada ficava por cima da
/// corrida seguinte e travava o "Cheguei ao local" (Evandro, 05/12/2026).
class _SoDestaCorrida extends StatefulWidget {
  const _SoDestaCorrida({required this.d, this.fase, required this.child});

  final DriverState d;
  /// null: vale em qualquer etapa da mesma corrida.
  final RidePhase? fase;
  final Widget child;

  @override
  State<_SoDestaCorrida> createState() => _SoDestaCorridaState();
}

class _SoDestaCorridaState extends State<_SoDestaCorrida> {
  String? _corrida;
  ModalRoute<dynamic>? _janela;

  @override
  void initState() {
    super.initState();
    _corrida = widget.d.activeRide?.offer.id;
    widget.d.addListener(_conferir);
    // A corrida pode ter mudado entre o pedido da janela e ela aparecer.
    WidgetsBinding.instance.addPostFrameCallback((_) => _conferir());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _janela = ModalRoute.of(context);
  }

  @override
  void dispose() {
    widget.d.removeListener(_conferir);
    super.dispose();
  }

  bool get _valendo {
    final r = widget.d.activeRide;
    return r != null && r.offer.id == _corrida && (widget.fase == null || r.phase == widget.fase);
  }

  void _conferir() {
    if (!mounted || _valendo) return;
    widget.d.removeListener(_conferir);
    final janela = _janela;
    if (janela != null && janela.isActive) janela.navigator?.removeRoute(janela);
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

// ---------------------------------------------------------------------------
// Codigo de embarque
// ---------------------------------------------------------------------------

/// O motorista digita o codigo que o passageiro disse; a viagem so comeca se
/// o servidor confirmar.
Future<void> pedirCodigoDeEmbarque(BuildContext context, DriverState d) => showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _SoDestaCorrida(d: d, fase: RidePhase.waitingPassenger, child: _CodigoDeEmbarque(d: d)),
    );

class _CodigoDeEmbarque extends StatefulWidget {
  const _CodigoDeEmbarque({required this.d});

  final DriverState d;

  @override
  State<_CodigoDeEmbarque> createState() => _CodigoDeEmbarqueState();
}

class _CodigoDeEmbarqueState extends State<_CodigoDeEmbarque> {
  final _campo = TextEditingController();
  bool _enviando = false;
  String? _erro;

  @override
  void dispose() {
    _campo.dispose();
    super.dispose();
  }

  Future<void> _confirmar() async {
    if (_enviando) return;
    final codigo = _campo.text.trim();
    if (!RegExp(r'^\d{4}$').hasMatch(codigo)) {
      setState(() => _erro = 'Digite os 4 números.');
      return;
    }
    setState(() {
      _enviando = true;
      _erro = null;
    });
    final r = await widget.d.startRide(codigo: codigo);
    if (!mounted) return;
    // Comecou, ou a corrida mudou (cancelada, por exemplo): fecha a janela.
    if (r == InicioDaViagem.iniciou || widget.d.activeRide?.phase != RidePhase.waitingPassenger) {
      _fecharJanela(context);
      return;
    }
    setState(() {
      _enviando = false;
      _erro = widget.d.erroDoEmbarque ?? 'Não deu para iniciar. Tente de novo.';
      if (r == InicioDaViagem.codigoRecusado) _campo.clear();
    });
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Código de embarque'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('Peça ao passageiro os 4 números que aparecem no celular dele e digite aqui.'),
            const SizedBox(height: Spacing.md),
            TextField(
              key: const ValueKey('campo-codigo-embarque'),
              controller: _campo,
              autofocus: true,
              keyboardType: TextInputType.number,
              maxLength: 4,
              textAlign: TextAlign.center,
              style: AppText.title.copyWith(letterSpacing: 8),
              decoration: const InputDecoration(counterText: '', hintText: '0000'),
              onSubmitted: (_) => _confirmar(),
            ),
            if (_erro != null) Text(_erro!, style: AppText.body.copyWith(color: AppColors.danger, fontWeight: FontWeight.w600)),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: _enviando ? null : () => Navigator.of(context).pop(), child: const Text('Voltar')),
        FilledButton(onPressed: _enviando ? null : _confirmar, child: Text(_enviando ? 'Enviando...' : 'Iniciar viagem')),
      ],
    );
  }
}
