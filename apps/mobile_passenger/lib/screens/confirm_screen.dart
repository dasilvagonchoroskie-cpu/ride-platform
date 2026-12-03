import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/api/api_client.dart';
import '../core/avisos.dart';

import '../core/theme/app_theme.dart';
import '../core/utils/formatters.dart';
import '../core/utils/geo.dart';
import '../data/models/models.dart';
import '../state/app_state.dart';
import '../state/ride_state.dart';
import 'agendadas_screen.dart';
import 'cupons_screen.dart';
import 'destino_sheet.dart';
import '../widgets/ride_map.dart';
import '../widgets/ui.dart';

/// Confirmacao da viagem.
///
/// O mapa mostra a rota em cima e embaixo aparece o preco da bandeira
/// vigente e o botao de confirmar. Com mais de uma categoria ativa (Carro e
/// Moto), o passageiro escolhe antes, vendo o preco de cada uma.
class ConfirmScreen extends StatefulWidget {
  const ConfirmScreen({super.key, required this.destination, required this.address, this.semDestino = false});

  final Coords destination;
  final String address;

  /// Etapa 3: corrida sem destino (taximetro; o valor mostrado e estimado).
  final bool semDestino;

  @override
  State<ConfirmScreen> createState() => _ConfirmScreenState();
}

class _ConfirmScreenState extends State<ConfirmScreen> {
  PaymentOption _payment = kFormasDePagamento.first;
  bool _submitting = false;

  /// Endereco escrito do embarque (pelo GPS). O motorista precisa ler a rua,
  /// e nao "Local de embarque (GPS)".
  String? _embarque;

  /// Termina quando a busca do endereco acabou (achando ou nao).
  final Completer<void> _buscaDoEmbarque = Completer<void>();

  /// Pergunta ao servidor se a corrida entrou, enquanto o pedido nao responde.
  Timer? _conferencia;
  bool _conferindo = false;

  /// O pedido falhou e o servidor ainda nao disse se a corrida entrou.
  bool _incerto = false;

  /// A corrida entrou: a tela esta saindo.
  bool _fechando = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      try {
        if (!mounted) return;
        final ponto = context.read<AppState>().coords;
        final lugar = await context.read<RideState>().addressOf(ponto);
        if (mounted && lugar != null) setState(() => _embarque = lugar.fullAddress);
      } finally {
        _buscaDoEmbarque.complete();
      }
    });
  }

  @override
  void dispose() {
    _conferencia?.cancel();
    super.dispose();
  }

  /// Com a corrida aberta, nenhuma confirmacao pode continuar na tela (nem
  /// as que ficaram por baixo desta).
  void _voltarAoInicio() {
    if (_fechando) return;
    _fechando = true;
    _conferencia?.cancel();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) Navigator.of(context).popUntil((r) => r.isFirst);
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  /// Devolve o botao: a corrida nao entrou e da para tentar de novo.
  void _liberar() {
    _conferencia?.cancel();
    _incerto = false;
    if (mounted) setState(() => _submitting = false);
  }

  Future<void> _conferir() async {
    if (_conferindo || _fechando || !mounted) return;
    _conferindo = true;
    final achou = await context.read<RideState>().procurarCorridaAberta();
    _conferindo = false;
    if (!mounted || _fechando) return;
    if (achou == true) {
      _voltarAoInicio();
    } else if (achou == false && _incerto) {
      avisar('A corrida não foi pedida. Tente de novo.');
      _liberar();
    }
  }

  Future<void> _confirm() async {
    if (_submitting || _fechando) return;
    setState(() => _submitting = true);
    final corridas = context.read<RideState>();
    final origem = context.read<AppState>().coords;
    final agendada = corridas.agendarPara != null;

    // O motorista precisa ler a rua: espera um pouco o endereco do GPS.
    if (_embarque == null) {
      await _buscaDoEmbarque.future.timeout(const Duration(seconds: 3), onTimeout: () {});
      if (!mounted || _fechando) return;
    }

    // Resposta demorada: a corrida pode ja estar tocando no motorista.
    if (!agendada) _conferencia = Timer.periodic(const Duration(seconds: 5), (_) => _conferir());

    final Ride pedida;
    try {
      pedida = await corridas.requestRide(
        origin: origem,
        destination: widget.destination,
        pickupAddress: _embarque ?? 'Local de embarque (GPS)',
        dropoffAddress: widget.address,
        paymentMethod: _payment.label,
        paymentType: _payment.type,
      );
    } catch (e) {
      await _depoisDaFalha(corridas, e, agendada: agendada);
      return;
    }

    _conferencia?.cancel();
    if (!mounted) return;
    if (pedida.status == RideStatus.scheduled) {
      setState(() => _submitting = false);
      // Agendada: mostra a lista com a corrida nova em destaque.
      final q = DateTime.tryParse(pedida.agendadaPara ?? '')?.toLocal();
      if (q != null) avisar('Corrida agendada para ${horarioAgendado(q)}.');
      await Navigator.of(context).pushReplacement(
        MaterialPageRoute<void>(builder: (_) => AgendadasScreen(recemAgendada: pedida.id)),
      );
      return;
    }
    _voltarAoInicio();
  }

  Future<void> _depoisDaFalha(RideState corridas, Object erro, {required bool agendada}) async {
    final falha = erro is ApiException ? erro : null;
    // Sem resposta: nao da para saber se o servidor recebeu o pedido.
    final semResposta = falha == null ||
        falha.isNetworkError ||
        falha.code == 'INVALID_RESPONSE' ||
        (falha.statusCode ?? 0) >= 500;
    // Recusa 409 nao aparece sozinha na tela (as outras o ApiClient mostra).
    final recusa = falha != null && falha.statusCode == 409 ? falha.message : null;

    if (agendada) {
      if (semResposta) {
        avisar('Sem resposta do servidor. Confira as corridas agendadas antes de tentar de novo.');
        unawaited(corridas.carregarAgendadas());
      } else if (recusa != null) {
        avisar(recusa);
      }
      _liberar();
      return;
    }

    // A resposta pode ter se perdido com a corrida ja criada (ou ja havia
    // uma aberta): pergunta ao servidor antes de dizer que nao deu.
    final achou = await corridas.procurarCorridaAberta();
    if (!mounted || _fechando) return;
    if (achou == true) {
      _voltarAoInicio();
    } else if (!semResposta) {
      if (recusa != null) avisar(recusa);
      _liberar();
    } else if (achou == false) {
      avisar('A corrida não foi pedida. Tente de novo.');
      _liberar();
    } else {
      setState(() => _incerto = true);
      avisar('Sem conexão: não deu para saber se a corrida foi pedida. Estamos conferindo.');
    }
  }

  /// Parada no caminho (ate 2): escolhe como o destino e refaz o preco.
  Future<void> _adicionarParada() async {
    final p = await DestinoSheet.abrir(context, parada: true);
    if (p == null || DestinoSheet.ehSemDestino(p) || !mounted) return;
    await context.read<RideState>().adicionarParada(p);
  }

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final ride = context.watch<RideState>();
    final quote = ride.quote;
    final paradas = ride.paradas;
    // A corrida ja existe (por qualquer caminho): sai da confirmacao.
    if (ride.activeRide?.status.isActive ?? false) _voltarAoInicio();

    final center = widget.semDestino
        ? app.coords
        : Coords(
            (app.coords.latitude + widget.destination.latitude) / 2,
            (app.coords.longitude + widget.destination.longitude) / 2,
          );
    final enquadrar = <Coords>[
      app.coords,
      for (final p in paradas) p.coords,
      if (!widget.semDestino) widget.destination,
      ...ride.rotaPrevia,
    ];

    return Scaffold(
      backgroundColor: AppColors.background,
      body: Column(
        // Largura toda para o mapa (sem isto a pilha do mapa ficava da
        // largura do botao de voltar e o mapa virava uma fita no meio).
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // ---------- 1/3 de cima: mapa com a rota tracada ----------
          // (era 40%: no celular de 780 de altura, com Carro/Moto, o preco
          // ficava cortado embaixo do cupom — a foto da tela pegou.)
          Expanded(
            flex: 33,
            child: Stack(
              children: [
                Positioned.fill(
                  child: RideMap(
                    center: center,
                    span: 0.075,
                    rounded: false,
                    // A viagem inteira na tela, perto ou longe (antes o zoom era
                    // fixo e Goiatuba → Rio Verde mostrava um pedaco vazio).
                    enquadrar: enquadrar.length > 1 ? enquadrar : const [],
                    enquadrarChave: ride.rotaPrevia.length + paradas.length * 1000,
                    enquadrarMargem: const EdgeInsets.fromLTRB(40, 72, 40, 36),
                    // Pelas ruas (aparece assim que o servidor responde).
                    route: ride.rotaPrevia,
                    markers: [
                      MapMarker(id: 'pickup', coords: app.coords, kind: MarkerKind.pickup),
                      for (var i = 0; i < paradas.length; i++)
                        MapMarker(id: 'parada$i', coords: paradas[i].coords, kind: MarkerKind.dropoff),
                      if (!widget.semDestino)
                        MapMarker(
                          id: 'dropoff',
                          coords: widget.destination,
                          kind: MarkerKind.dropoff,
                        ),
                    ],
                  ),
                ),
                SafeArea(
                  child: Padding(
                    padding: const EdgeInsets.all(Spacing.sm),
                    child: GestureDetector(
                      onTap: () => Navigator.of(context).pop(),
                      child: Container(
                        height: 40,
                        width: 40,
                        decoration: BoxDecoration(
                          color: AppColors.background.withValues(alpha: 0.86),
                          shape: BoxShape.circle,
                          border: Border.all(color: AppColors.border),
                        ),
                        child: const Icon(Icons.arrow_back, color: AppColors.text, size: 20),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),

          // ---------- 2/3 de baixo: lista de opcoes de viagem ----------
          Expanded(
            flex: 67,
            child: SheetSurface(
              padding: const EdgeInsets.fromLTRB(Spacing.lg, Spacing.lg, Spacing.lg, Spacing.lg),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(ride.agendarPara == null ? 'Confirmar viagem' : 'Agendar viagem', style: SheetText.title),
                            if (ride.agendarPara != null) ...[
                              const SizedBox(height: 2),
                              Row(
                                children: [
                                  const Icon(Icons.event, size: 16, color: AppColors.brand),
                                  const SizedBox(width: Spacing.xs),
                                  Expanded(
                                    child: Text(
                                      'Para ${horarioAgendado(ride.agendarPara!)}',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: SheetText.body.copyWith(fontWeight: FontWeight.w600, color: AppColors.brand),
                                    ),
                                  ),
                                ],
                              ),
                            ],
                            const SizedBox(height: Spacing.xs),
                            Row(
                              children: [
                                const Icon(Icons.circle, size: 10, color: AppColors.primary),
                                const SizedBox(width: Spacing.sm),
                                Expanded(
                                  child: Text(
                                    _embarque ?? 'Embarque: sua localização atual',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: SheetText.muted,
                                  ),
                                ),
                              ],
                            ),
                            // Paradas no caminho (etapa 3), cada uma com o X para tirar.
                            for (var i = 0; i < paradas.length; i++)
                              Row(
                                children: [
                                  const Icon(Icons.flag_outlined, size: 14, color: AppColors.sheetMuted),
                                  const SizedBox(width: Spacing.sm),
                                  Expanded(
                                    child: Text(
                                      'Parada ${i + 1}: ${paradas[i].fullAddress}',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: SheetText.muted,
                                    ),
                                  ),
                                  InkWell(
                                    onTap: ride.estimating ? null : () => ride.tirarParada(i),
                                    child: const Padding(
                                      padding: EdgeInsets.all(4),
                                      child: Icon(Icons.close, size: 16, color: AppColors.sheetMuted),
                                    ),
                                  ),
                                ],
                              ),
                            const SizedBox(height: 2),
                            Row(
                              children: [
                                Icon(widget.semDestino ? Icons.local_taxi_outlined : Icons.stop, size: 12, color: AppColors.danger),
                                const SizedBox(width: Spacing.sm),
                                Expanded(
                                  child: Text(
                                    widget.semDestino ? 'Sem destino: você diz ao motorista no caminho' : widget.address,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: SheetText.muted,
                                  ),
                                ),
                              ],
                            ),
                            if (paradas.length < RideState.maximoDeParadas)
                              Align(
                                alignment: Alignment.centerLeft,
                                child: TextButton.icon(
                                  onPressed: ride.estimating ? null : _adicionarParada,
                                  style: TextButton.styleFrom(
                                    foregroundColor: AppColors.brand,
                                    padding: EdgeInsets.zero,
                                    minimumSize: const Size(0, 32),
                                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                  ),
                                  icon: const Icon(Icons.add, size: 18),
                                  label: Text(paradas.isEmpty ? 'Adicionar parada' : 'Adicionar outra parada'),
                                ),
                              ),
                          ],
                        ),
                      ),
                      TextButton(
                        onPressed: () => Navigator.of(context).pop(),
                        style: TextButton.styleFrom(foregroundColor: AppColors.sheetText),
                        child: const Text('Trocar'),
                      ),
                    ],
                  ),
                  const SizedBox(height: Spacing.sm),

                  // Categorias (Evandro, 29/10/2026): depois do destino, o
                  // passageiro ve cada categoria ligada na cidade com o preco
                  // e quando o carro chega, e escolhe uma.
                  if (quote != null && quote.opcoes.isNotEmpty) ...[
                    _EscolhaCategoria(
                      opcoes: quote.opcoes,
                      escolhida: ride.categoria ?? quote.category,
                      aoEscolher: ride.escolherCategoria,
                    ),
                    const SizedBox(height: Spacing.sm),
                  ],
                  // Card unico com o preco da bandeira vigente.
                  Expanded(
                    child: SingleChildScrollView(
                      padding: EdgeInsets.zero,
                      child: ride.estimating || quote == null
                          ? const Padding(
                              padding: EdgeInsets.symmetric(vertical: Spacing.xl),
                              child: Center(child: CircularProgressIndicator()),
                            )
                          : _PriceCard(quote: quote),
                    ),
                  ),
                  const SizedBox(height: Spacing.sm),

                  // Cupom: escolhido na tela Cupons ou aqui mesmo.
                  _LinhaCupom(
                    codigo: ride.cupomCodigo,
                    descontoCents: quote?.discountCents ?? 0,
                    aPagarCents: quote?.aPagarCents,
                    aoTocar: () => Navigator.of(context).push(
                      MaterialPageRoute<void>(builder: (_) => const CuponsScreen(naConfirmacao: true)),
                    ),
                    aoTirar: () => context.read<RideState>().aplicarCupom(null, refazerPreco: true),
                  ),
                  const SizedBox(height: Spacing.sm),

                  // Forma de pagamento
                  GestureDetector(
                    onTap: _choosePayment,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: Spacing.md,
                        vertical: Spacing.md,
                      ),
                      decoration: BoxDecoration(
                        color: AppColors.sheetField,
                        borderRadius: BorderRadius.circular(Radii.sm),
                      ),
                      child: Row(
                        children: [
                          Icon(_iconePagamento(_payment.type), size: 20, color: AppColors.sheetText),
                          const SizedBox(width: Spacing.md),
                          Expanded(
                            child: Text(
                              _payment.label,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: SheetText.body.copyWith(fontWeight: FontWeight.w600),
                            ),
                          ),
                          const Icon(Icons.keyboard_arrow_right, color: AppColors.sheetMuted),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: Spacing.md),

                  // Botao de acao principal: preto, texto branco em negrito,
                  // largura total, na extremidade inferior com padding confortavel.
                  AppButton(
                    label: _incerto
                        ? 'Conferindo…'
                        : (ride.agendarPara == null ? 'Confirmar corrida' : 'Agendar corrida'),
                    variant: AppButtonVariant.primary,
                    loading: _submitting && !_incerto,
                    enabled: quote != null && !_incerto,
                    onPressed: _confirm,
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _choosePayment() async {
    final chosen = await showModalBottomSheet<PaymentOption>(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (_) => SheetSurface(
        padding: const EdgeInsets.fromLTRB(Spacing.lg, Spacing.md, Spacing.lg, Spacing.xl),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Center(
              child: Container(
                width: 36,
                height: 4,
                decoration: BoxDecoration(
                  color: AppColors.sheetBorder,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            const SizedBox(height: Spacing.lg),
            Text('Forma de pagamento', style: SheetText.title),
            const SizedBox(height: Spacing.md),
            Text('Você paga direto ao motorista, no fim da corrida.', style: SheetText.muted),
            const SizedBox(height: Spacing.sm),
            for (final method in kFormasDePagamento)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: Icon(_iconePagamento(method.type), color: AppColors.sheetText),
                title: Text(method.label, style: SheetText.body.copyWith(fontWeight: FontWeight.w600)),
                subtitle: Text(method.detail, style: SheetText.muted),
                trailing: method.id == _payment.id
                    ? const Icon(Icons.check, color: AppColors.primary)
                    : null,
                onTap: () => Navigator.of(context).pop(method),
              ),
          ],
        ),
      ),
    );

    if (chosen != null) setState(() => _payment = chosen);
  }
}

IconData _iconePagamento(String tipo) => switch (tipo) {
      'PIX' => Icons.qr_code_2,
      'CREDIT_CARD' || 'DEBIT_CARD' => Icons.credit_card,
      _ => Icons.payments_outlined,
    };

/// Card unico com o preco da viagem.
///
/// Mostra a bandeira vigente e abre a conta: a bandeirada e, quando a
/// viagem passa da franquia, quanto foi somado por distancia. O passageiro
/// consegue conferir o valor em vez de so aceitar um numero.
/// Quando o carro chega, em texto curto ("chega em ~5 min").
String textoDaChegada(int? minutos) => minutos == null ? 'Sem carro perto' : 'Chega em ~$minutos min';

/// Popular, Conforto, Premium, Moto... com o preco, a chegada e os lugares.
class _EscolhaCategoria extends StatelessWidget {
  const _EscolhaCategoria({required this.opcoes, required this.escolhida, required this.aoEscolher});

  final List<OpcaoCategoria> opcoes;
  final String escolhida;
  final ValueChanged<String> aoEscolher;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 92,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        itemCount: opcoes.length,
        separatorBuilder: (context, index) => const SizedBox(width: Spacing.sm),
        itemBuilder: (context, i) {
          final o = opcoes[i];
          final sel = o.category == escolhida;
          return Material(
            color: sel ? AppColors.brandSoft : AppColors.surface,
            borderRadius: BorderRadius.circular(Radii.md),
            child: InkWell(
              borderRadius: BorderRadius.circular(Radii.md),
              onTap: () => aoEscolher(o.category),
              child: Container(
                width: 150,
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(Radii.md),
                  border: Border.all(color: sel ? AppColors.brand : AppColors.border, width: sel ? 2 : 1),
                ),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Icon(iconeDaCategoria(o.icone), size: 20, color: sel ? AppColors.brand : AppColors.text),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(o.nome, style: SheetText.body.copyWith(fontWeight: FontWeight.w700), maxLines: 1, overflow: TextOverflow.ellipsis),
                        ),
                      ],
                    ),
                    Text(formatMoney(o.aPagarCents), style: SheetText.body.copyWith(fontWeight: FontWeight.w600), maxLines: 1),
                    Text(textoDaChegada(o.chegadaMinutos), style: SheetText.muted.copyWith(fontSize: 11), maxLines: 1, overflow: TextOverflow.ellipsis),
                    Text(
                      [
                        '${o.capacidade} ${o.capacidade == 1 ? 'lugar' : 'lugares'}',
                        if (o.descricao.isNotEmpty) o.descricao,
                      ].join(' · '),
                      style: SheetText.muted.copyWith(fontSize: 11),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

class _PriceCard extends StatelessWidget {
  const _PriceCard({required this.quote});

  final RideQuote quote;

  @override
  Widget build(BuildContext context) {
    final noturna = quote.flag == FareFlag.noturna;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: Spacing.lg, vertical: Spacing.md),
      decoration: BoxDecoration(
        // Cartao do preco em destaque: marinho elevado com fio dourado.
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFF1A3061), Color(0xFF12234B)],
        ),
        borderRadius: BorderRadius.circular(Radii.lg),
        border: Border.all(color: const Color(0x66E9B53D)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // O preco vem primeiro: e o que o passageiro procura.
          // Evandro (09/10/2026): o valor do pedido e so aproximado; quem
          // fecha a conta e o taximetro do motorista (distancia + tempo parado).
          Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: Spacing.sm,
            runSpacing: Spacing.xs,
            children: [
              Text(formatMoney(quote.priceCents), style: SheetText.price.copyWith(fontSize: 22)),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: quote.taximetro ? AppColors.brandSoft : AppColors.primarySoft,
                  borderRadius: BorderRadius.circular(Radii.pill),
                ),
                child: Text(
                  quote.semDestino ? 'ESTIMADO · A PARTIR DE' : quote.taximetro ? 'APROXIMADO' : 'PREÇO FECHADO',
                  style: AppText.label.copyWith(
                    fontSize: 10,
                    color: quote.taximetro ? AppColors.brand : AppColors.primaryDark,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: Spacing.xs),
          Text(
            quote.semDestino && quote.distanceMeters <= 0
                ? 'Sem destino: este é o valor da partida (bandeirada).'
                : '${formatDistance(quote.distanceMeters.toDouble())} - cerca de '
                    '${(quote.durationSeconds / 60).round()} min',
            style: SheetText.muted,
          ),
          const SizedBox(height: Spacing.xs),
          Row(
            children: [
              Icon(
                noturna ? Icons.nightlight_round : Icons.wb_sunny_outlined,
                size: 16,
                color: AppColors.sheetMuted,
              ),
              const SizedBox(width: Spacing.sm),
              Expanded(
                child: Text(
                  'Bandeira ${quote.flag.label} - ${quote.flag.faixa}',
                  style: SheetText.muted,
                ),
              ),
            ],
          ),

          const SizedBox(height: Spacing.md),
          const Divider(height: 1, color: AppColors.sheetBorder),
          const SizedBox(height: Spacing.md),

          _LinhaConta(
            rotulo: 'Bandeirada (até 1,5 km inclusos)',
            valor: formatMoney(quote.baseFareCents),
          ),
          if (!quote.somenteBandeirada) ...[
            const SizedBox(height: Spacing.xs),
            _LinhaConta(
              rotulo: 'Distância além da franquia '
                  '(${formatDistance(quote.chargedDistanceMeters.toDouble())})',
              valor: formatMoney(quote.distanceCents),
            ),
          ],

          const SizedBox(height: Spacing.md),
          Text(
            quote.somenteBandeirada
                ? 'A viagem cabe na franquia: paga só a bandeirada.'
                : 'Tempo parado (espera no embarque e paradas que você pedir) só entra na conta depois de 3 minutos.',
            style: SheetText.muted,
          ),
          if (quote.semDestino) ...[
            const SizedBox(height: Spacing.xs),
            Text(
              'Valor ESTIMADO: sem destino, o valor final é o do taxímetro do motorista, pelo trajeto feito (km rodado e tempo parado).',
              style: SheetText.body.copyWith(fontWeight: FontWeight.w600),
            ),
          ] else if (quote.taximetro) ...[
            const SizedBox(height: Spacing.xs),
            Text(
              'O valor final é o do taxímetro do motorista, pelo trajeto feito: km rodado e tempo parado.',
              style: SheetText.muted,
            ),
          ],
        ],
      ),
    );
  }
}

class _LinhaConta extends StatelessWidget {
  const _LinhaConta({required this.rotulo, required this.valor});

  final String rotulo;
  final String valor;

  @override
  Widget build(BuildContext context) => Row(
        children: [
          Expanded(child: Text(rotulo, style: SheetText.muted)),
          const SizedBox(width: Spacing.sm),
          Text(valor, style: SheetText.body.copyWith(fontWeight: FontWeight.w600)),
        ],
      );
}


/// "Adicionar cupom" ou "Cupom X  -R$ 3,00  (voce paga R$ 12,00)".
class _LinhaCupom extends StatelessWidget {
  const _LinhaCupom({
    required this.codigo,
    required this.descontoCents,
    required this.aPagarCents,
    required this.aoTocar,
    required this.aoTirar,
  });

  final String? codigo;
  final int descontoCents;
  final int? aPagarCents;
  final VoidCallback aoTocar;
  final VoidCallback aoTirar;

  @override
  Widget build(BuildContext context) {
    final temCupom = codigo != null;
    return Material(
      color: AppColors.sheetField,
      borderRadius: BorderRadius.circular(Radii.sm),
      child: InkWell(
        borderRadius: BorderRadius.circular(Radii.sm),
        onTap: aoTocar,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: Spacing.md, vertical: Spacing.sm),
          child: Row(
            children: [
              const Icon(Icons.confirmation_number, size: 20, color: AppColors.sheetText),
              const SizedBox(width: Spacing.md),
              Expanded(
                child: temCupom
                    ? Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            descontoCents > 0 ? 'Cupom $codigo: -${formatMoney(descontoCents)}' : 'Cupom $codigo',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: SheetText.body.copyWith(fontWeight: FontWeight.w600),
                          ),
                          if (aPagarCents != null && descontoCents > 0)
                            Text('Você paga ${formatMoney(aPagarCents!)}', style: SheetText.muted),
                        ],
                      )
                    : Text('Adicionar cupom', style: SheetText.body.copyWith(fontWeight: FontWeight.w600)),
              ),
              if (temCupom)
                TextButton(onPressed: aoTirar, child: const Text('Tirar'))
              else
                const Icon(Icons.keyboard_arrow_right, color: AppColors.sheetMuted),
            ],
          ),
        ),
      ),
    );
  }
}
