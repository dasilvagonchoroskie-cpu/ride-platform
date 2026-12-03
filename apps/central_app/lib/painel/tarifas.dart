import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/api/api_client.dart';
import '../core/mapa/busca.dart';
import '../core/theme/central_theme.dart';
import '../widgets/ui.dart';
import '../widgets/dinheiro.dart';
import '../core/utils/geo.dart';
import '../data/painel.dart';
import 'comuns.dart';
import 'painel_state.dart';

/// Precificacao: cada categoria com as duas bandeiras (diurna e noturna) e
/// o multiplicador dinamico (cidade toda ou zonas).
///
/// Categorias por cidade (Evandro, 29/10/2026): com uma cidade escolhida no
/// topo da Central, ligar/desligar, multiplicador e valores valem so naquela
/// cidade ("Voltar ao padrão" tira o ajuste). Em "Todas as cidades" fica o
/// padrao, com nome, figura, texto e lugares (iguais em todas).
///
/// Operador de cidade (Evandro, 27/11/2026): com a chave "Preços" ligada
/// pela matriz, muda so os valores e o multiplicador da categoria na cidade
/// dele. Cobranca, comissao, categorias e zonas continuam com a matriz.
class TarifasTela extends StatefulWidget {
  const TarifasTela({super.key});

  @override
  State<TarifasTela> createState() => _TarifasTelaState();
}

class _TarifasTelaState extends State<TarifasTela> {
  Tarifas? _t;
  String? _erro;
  String _codigo = 'CARRO';
  bool _noturna = false;
  bool _salvando = false;
  bool _conferindo = false;
  Categoria? _nova;

  /// Valores como vieram do servidor (para o "antes -> depois" ao salvar).
  Map<String, Map<String, String>> _antes = const {};

  /// Muda a cada leitura do servidor: os campos sao refeitos com o valor certo.
  int _leitura = 0;

  void _receber(Tarifas t) {
    _t = t;
    _antes = {for (final c in t.categorias) c.codigo: _resumo(c)};
    _leitura++;
  }

  String _nomeDaCidade(String id) =>
      Provider.of<PainelState>(context, listen: false).eu?.pracas.where((p) => p.id == id).firstOrNull?.rotulo ?? id;

  /// Cidade pedida no ultimo carregamento (a do topo da Central).
  String? _cidadePedida;
  bool _carregando = false;

  PainelApi get _api => Provider.of<PainelState>(context, listen: false).api;

  /// Cidade cujos valores estao na tela (operador: sempre a dele).
  String? get _cidade => _t?.praca;

  @override
  void initState() {
    super.initState();
    _cidadePedida = Provider.of<PainelState>(context, listen: false).api.praca;
    _carregar();
  }

  Future<void> _carregar() async {
    setState(() {
      _erro = null;
      _carregando = true;
    });
    try {
      final t = await _api.tarifas(cidade: _cidadePedida);
      if (mounted) {
        setState(() {
          _receber(t);
          _nova = null;
          if (!t.categorias.any((c) => c.codigo == _codigo)) _codigo = 'CARRO';
        });
      }
    } catch (e) {
      if (mounted) setState(() => _erro = '$e');
    } finally {
      if (mounted) setState(() => _carregando = false);
    }
  }

  Categoria? get _atual => _nova ?? _t?.categorias.where((c) => c.codigo == _codigo).firstOrNull;

  void _novaCategoria() {
    final base = _t!.categorias.firstWhere((c) => c.codigo == 'CARRO');
    setState(() {
      _nova = Categoria(
        codigo: 'NOVA',
        nome: '',
        ativa: true,
        diurna: Bandeira(base.diurna.toJson()),
        noturna: Bandeira(base.noturna.toJson()),
      );
      _noturna = false;
    });
  }

  Future<void> _salvarCategoria() async {
    final c = _atual!;
    if (c.nome.trim().length < 2) {
      avisar(context, 'Dê um nome para a categoria (ex.: Moto, Premium).', erro: true);
      return;
    }
    if (_conferindo || _salvando) return;
    // O que for conferido e o que vai: cidade e versao lidas agora.
    final cidade = _cidade;
    final versao = _t?.versao;
    final antes = _nova == null ? _antes[c.codigo] : null;
    final depois = _resumo(c);
    _conferindo = true;
    final ok = await confirmarMudanca(
      context,
      titulo: 'Confira antes de salvar',
      texto: cidade == null
          ? '${c.nome.trim()}: padrão para todas as cidades que não têm valor próprio.'
          : '${c.nome.trim()}: vale só em ${_nomeDaCidade(cidade)}.',
      mudancas: [
        for (final e in depois.entries)
          if (antes == null) '${e.key}: ${e.value}' else if (antes[e.key] != e.value) '${e.key}: ${antes[e.key]} → ${e.value}',
      ],
    );
    _conferindo = false;
    if (!ok || !mounted) return;
    setState(() => _salvando = true);
    try {
      final t = await _api.salvarCategoria(c.codigo, c, cidade: cidade, versao: versao);
      if (!mounted) return;
      final nome = c.nome.trim().toLowerCase();
      setState(() {
        _receber(t);
        _codigo = t.categorias.firstWhere((x) => x.nome.toLowerCase() == nome, orElse: () => t.categorias.first).codigo;
        _nova = null;
      });
      avisar(context, cidade == null
          ? 'Tarifas de ${c.nome} salvas. Valem a partir da próxima corrida.'
          : 'Tarifas de ${c.nome} salvas só nesta cidade. Valem a partir da próxima corrida.');
    } on ApiException catch (e) {
      if (!mounted) return;
      avisar(context, e.message, erro: true);
      // Outra tela salvou depois que esta abriu: carrega os valores de agora.
      if (e.statusCode == 409) await _carregar();
      // A matriz desligou a chave com a tela aberta: a aba some.
      if (e.statusCode == 403 && mounted) await Provider.of<PainelState>(context, listen: false).carregarEu();
    } catch (e) {
      if (mounted) avisar(context, mensagemDe(e), erro: true);
    } finally {
      if (mounted) setState(() => _salvando = false);
    }
  }

  Future<void> _voltarAoPadrao() async {
    final c = _atual!;
    final cidade = _cidade;
    if (cidade == null || _conferindo || _salvando) return;
    _conferindo = true;
    final ok = await confirmarMudanca(
      context,
      titulo: 'Voltar ao padrão?',
      texto: 'Os valores próprios de ${c.nome} em ${_nomeDaCidade(cidade)} são apagados e passam a valer os do padrão.',
    );
    _conferindo = false;
    if (!ok || !mounted) return;
    setState(() => _salvando = true);
    try {
      final t = await _api.voltarCategoriaAoPadrao(c.codigo, cidade);
      if (!mounted) return;
      setState(() => _receber(t));
      avisar(context, '${c.nome} voltou aos valores padrão nesta cidade.');
    } catch (e) {
      if (mounted) avisar(context, mensagemDe(e), erro: true);
    } finally {
      if (mounted) setState(() => _salvando = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    // Trocou a cidade no topo da Central: carrega os valores dela.
    final cidadeDoTopo = context.select<PainelState, String?>((p) => p.api.praca);
    final dono = context.select<PainelState, bool>((p) => p.dono);
    if (cidadeDoTopo != _cidadePedida && !_carregando) {
      _cidadePedida = cidadeDoTopo;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _carregar();
      });
    }
    if (_erro != null) return Aviso(texto: 'Não foi possível carregar as tarifas: $_erro', tentarDeNovo: _carregar);
    final t = _t;
    if (t == null) return const Center(child: CircularProgressIndicator());
    final c = _atual!;
    final b = _noturna ? c.noturna : c.diurna;
    final k = '${c.codigo}-${_noturna ? 'n' : 'd'}-${_nova == null ? 'x' : 'novo'}-${t.praca ?? 'todas'}-$_leitura';
    final naCidade = t.praca != null;
    final nomeDaCidade = t.praca == null ? '' : _nomeDaCidade(t.praca!);

    return ListView(
      padding: const EdgeInsets.all(Spacing.md),
      children: [
        if (dono) ...[
          _Cobranca(t: t, api: _api, aoSalvar: (novo) => setState(() => _receber(novo))),
          const SizedBox(height: Spacing.md),
        ],
        Container(
          padding: const EdgeInsets.all(Spacing.sm),
          decoration: BoxDecoration(
            color: naCidade ? AppColors.brandSoft : AppColors.surfaceElevated,
            borderRadius: BorderRadius.circular(Radii.md),
          ),
          child: Row(
            children: [
              Icon(naCidade ? Icons.location_city : Icons.public, size: 20, color: naCidade ? AppColors.brand : AppColors.textMuted),
              const SizedBox(width: Spacing.sm),
              Expanded(
                child: Text(
                  !dono
                      ? 'Preços de $nomeDaCidade. A matriz liberou para você ajustar e é avisada de cada mudança.'
                      : naCidade
                          ? 'Categorias e valores de $nomeDaCidade. O que você salvar aqui vale só nesta cidade.'
                          : 'Valores padrão (todas as cidades). Para mudar só uma cidade, escolha a cidade no topo.',
                  style: AppText.caption,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: Spacing.sm),
        Wrap(
          spacing: Spacing.sm,
          runSpacing: Spacing.xs,
          children: [
            for (final cat in t.categorias)
              ChoiceChip(
                avatar: Icon(iconeDaCategoria(cat.icone), size: 18),
                label: Text(cat.ativa || cat.codigo.startsWith('ENTREGA') ? cat.nome : '${cat.nome} (desligada)'),
                selected: _nova == null && _codigo == cat.codigo,
                onSelected: (_) => setState(() {
                  _codigo = cat.codigo;
                  _nova = null;
                }),
              ),
            if (dono)
              ActionChip(
                avatar: const Icon(Icons.add, size: 18),
                label: Text(naCidade ? 'Nova categoria nesta cidade' : 'Nova categoria'),
                onPressed: _novaCategoria,
              ),
          ],
        ),
        const SizedBox(height: Spacing.md),
        CartaoDeLista(
          child: Padding(
          padding: const EdgeInsets.all(Spacing.md),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (naCidade && _nova != null)
                Padding(
                  padding: const EdgeInsets.only(bottom: Spacing.sm),
                  child: Text(
                    'A categoria nova fica ligada só nesta cidade; nas outras ela nasce desligada.',
                    style: AppText.caption.copyWith(color: AppColors.brand, fontWeight: FontWeight.w600),
                  ),
                )
              else if (naCidade)
                Padding(
                  padding: const EdgeInsets.only(bottom: Spacing.sm),
                  child: Text(
                    c.daCidade ? 'Esta cidade tem valores próprios para ${c.nome}.' : '${c.nome} usa os valores padrão nesta cidade.',
                    style: AppText.caption.copyWith(color: c.daCidade ? AppColors.brand : AppColors.textMuted, fontWeight: FontWeight.w600),
                  ),
                ),
              TextFormField(
                key: ValueKey('nome-$k'),
                initialValue: c.nome,
                enabled: !naCidade || _nova != null,
                style: AppText.body,
                decoration: InputDecoration(
                  labelText: 'Nome da categoria (ex.: Popular, Conforto, Premium, Moto)',
                  helperText: dono && naCidade && _nova == null ? 'Nome, figura, texto e lugares mudam em "Todas as cidades".' : null,
                ),
                onChanged: (v) => c.nome = v,
              ),
              if (!naCidade || _nova != null) ...[
                const SizedBox(height: Spacing.sm),
                Text('Figura no app do passageiro', style: AppText.caption.copyWith(color: AppColors.textMuted)),
                Wrap(
                  spacing: Spacing.xs,
                  children: [
                    for (final i in iconesDeCategoria)
                      ChoiceChip(
                        label: Icon(iconeDaCategoria(i), size: 20),
                        tooltip: i,
                        selected: c.icone == i,
                        onSelected: (_) => setState(() => c.icone = i),
                      ),
                  ],
                ),
                TextFormField(
                  key: ValueKey('desc-$k'),
                  initialValue: c.descricao,
                  maxLength: 120,
                  style: AppText.body,
                  decoration: const InputDecoration(labelText: 'Descrição curta (ex.: Carro mais novo e espaçoso)'),
                  onChanged: (v) => c.descricao = v.trim(),
                ),
                _Numero(
                  k: '$k-cap',
                  rotulo: 'Lugares para passageiros',
                  valor: '${c.capacidade}',
                  aoMudar: (v) => c.capacidade = v.round().clamp(1, 20),
                ),
              ],
              _Numero(
                k: '$k-mult',
                rotulo: 'Multiplicador da categoria (1 = normal)',
                valor: c.multiplicador.toString().replaceAll('.', ','),
                aoMudar: (v) => c.multiplicador = v.clamp(0.5, 5).toDouble(),
              ),
              // Etapa 5: a "Entrega" e tarifa (liga e desliga no menu Entregas).
              if (c.codigo.startsWith('ENTREGA'))
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: Spacing.sm),
                  child: Text(
                    'Tarifa das entregas de encomendas. Ela não aparece como opção de corrida. Liga e desliga por cidade no menu Entregas.',
                    style: AppText.caption.copyWith(color: AppColors.brand, fontWeight: FontWeight.w600),
                  ),
                )
              else if (c.codigo != 'CARRO' && dono)
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  value: c.ativa,
                  title: Text(naCidade ? 'Ligada nesta cidade (aparece para pedir)' : 'Categoria ligada (aparece para pedir)', style: AppText.body),
                  onChanged: (v) => setState(() => c.ativa = v),
                ),
              const SizedBox(height: Spacing.sm),
              SegmentedButton<bool>(
                segments: const [
                  ButtonSegment(value: false, icon: Icon(Icons.wb_sunny_outlined), label: Text('Diurna')),
                  ButtonSegment(value: true, icon: Icon(Icons.nightlight_outlined), label: Text('Noturna')),
                ],
                selected: {_noturna},
                onSelectionChanged: (s) => setState(() => _noturna = s.first),
              ),
              const SizedBox(height: Spacing.md),
              Row(
                children: [
                  Expanded(child: _Hora(key: ValueKey('$k-ini'), rotulo: 'Começa às', valor: b.inicio, aoMudar: (h) => setState(() => b.inicio = h))),
                  const SizedBox(width: Spacing.md),
                  Expanded(child: _Hora(key: ValueKey('$k-fim'), rotulo: 'Termina às', valor: b.fim, aoMudar: (h) => setState(() => b.fim = h))),
                ],
              ),
              _Dinheiro(k: '$k-band', rotulo: 'Tarifa base (bandeirada)', cents: b.bandeiradaCents, aoMudar: (v) => b.bandeiradaCents = v),
              Row(
                children: [
                  Expanded(
                    child: _Numero(
                      k: '$k-fkm',
                      rotulo: 'Km inclusos na base',
                      valor: (b.franquiaMetros / 1000).toString().replaceAll('.', ','),
                      aoMudar: (v) => b.franquiaMetros = (v * 1000).round(),
                    ),
                  ),
                  const SizedBox(width: Spacing.md),
                  Expanded(
                    child: _Numero(
                      k: '$k-fmin',
                      rotulo: 'Min. parado inclusos',
                      valor: (b.franquiaSegundos / 60).round().toString(),
                      aoMudar: (v) => b.franquiaSegundos = (v * 60).round(),
                    ),
                  ),
                ],
              ),
              _Dinheiro(k: '$k-km', rotulo: 'Valor por km', cents: b.porKmCents, aoMudar: (v) => b.porKmCents = v),
              _Dinheiro(k: '$k-min', rotulo: 'Valor por minuto de viagem', cents: b.porMinutoCents, aoMudar: (v) => b.porMinutoCents = v),
              _Dinheiro(k: '$k-par', rotulo: 'Valor por minuto parado (após o incluso)', cents: b.paradoCents, aoMudar: (v) => b.paradoCents = v),
              _Dinheiro(k: '$k-minimo', rotulo: 'Valor mínimo por corrida', cents: b.minimoCents, aoMudar: (v) => b.minimoCents = v),
              _Dinheiro(k: '$k-multa', rotulo: 'Multa de cancelamento', cents: b.multaCents, aoMudar: (v) => b.multaCents = v),
              if (dono)
                _Numero(
                  k: '$k-com',
                  rotulo: 'Comissão retida pela Central (%)',
                  valor: b.comissao.toString().replaceAll('.', ','),
                  aoMudar: (v) => b.comissao = v,
                )
              else
                Padding(
                  padding: const EdgeInsets.only(top: Spacing.sm),
                  child: Text(
                    'Comissão da Central: ${b.comissao.toString().replaceAll('.', ',').replaceAll(RegExp(r',0$'), '')}% (só a matriz muda).',
                    style: AppText.caption.copyWith(color: AppColors.textMuted),
                  ),
                ),
              const SizedBox(height: Spacing.md),
              Text(
                'As duas bandeiras são salvas juntas e precisam cobrir as 24 horas: a diurna termina quando a noturna começa.',
                style: AppText.caption.copyWith(color: AppColors.textMuted),
              ),
              const SizedBox(height: Spacing.sm),
              FilledButton(
                onPressed: _salvando ? null : _salvarCategoria,
                style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
                child: Text(_salvando
                    ? 'Salvando...'
                    : (_nova != null ? 'Criar categoria' : (naCidade ? 'Salvar ${c.nome} nesta cidade' : 'Salvar ${c.nome}'))),
              ),
              if (dono && naCidade && c.daCidade)
                TextButton(
                  onPressed: _salvando ? null : _voltarAoPadrao,
                  child: const Text('Voltar ao padrão nesta cidade'),
                ),
              if (_nova != null)
                TextButton(onPressed: () => setState(() => _nova = null), child: const Text('Desistir da nova categoria')),
            ],
          ),
          ),
        ),
        if (dono) ...[
          const SizedBox(height: Spacing.lg),
          _Multiplicador(t: t, api: _api, aoSalvar: (novo) => setState(() => _receber(novo))),
        ],
        const SizedBox(height: Spacing.xl),
      ],
    );
  }
}

/// Figura de cada categoria (a mesma dos apps do passageiro e do motorista).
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
    case 'entrega':
      return Icons.inventory_2_outlined;
    default:
      return Icons.directions_car;
  }
}

/// Como cobrar a corrida (Evandro, 08/10/2026: "a contagem do valor na
/// corrida"). Taximetro: o valor corre durante a viagem, pelo km rodado,
/// tempo e espera. Preco fechado: cobra o valor estimado no pedido.
class _Cobranca extends StatefulWidget {
  const _Cobranca({required this.t, required this.api, required this.aoSalvar});

  final Tarifas t;
  final PainelApi api;
  final ValueChanged<Tarifas> aoSalvar;

  @override
  State<_Cobranca> createState() => _CobrancaState();
}

class _CobrancaState extends State<_Cobranca> {
  bool _salvando = false;
  bool _conferindo = false;

  static String _nomeDoModo(String modo) => modo == 'TAXIMETRO' ? 'Taxímetro' : 'Preço fechado';

  Future<void> _trocar(String modo) async {
    if (modo == widget.t.cobranca || _salvando || _conferindo) return;
    _conferindo = true;
    final ok = await confirmarMudanca(
      context,
      titulo: 'Mudar a forma de cobrar?',
      texto: 'Vale para todas as cidades, a partir da próxima corrida.',
      mudancas: ['${_nomeDoModo(widget.t.cobranca)} → ${_nomeDoModo(modo)}'],
    );
    _conferindo = false;
    if (!ok || !mounted) return;
    setState(() => _salvando = true);
    try {
      final novo = await widget.api.salvarCobranca(modo);
      widget.aoSalvar(novo);
      if (mounted) {
        avisar(context, modo == 'TAXIMETRO'
            ? 'Taxímetro ligado: o valor corre durante a viagem. Vale a partir da próxima corrida.'
            : 'Preço fechado: cobra o valor estimado no pedido. Vale a partir da próxima corrida.');
      }
    } catch (e) {
      if (mounted) avisar(context, mensagemDe(e), erro: true);
    } finally {
      if (mounted) setState(() => _salvando = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final taximetro = widget.t.cobranca == 'TAXIMETRO';
    return CartaoDeLista(
      child: Padding(
        padding: const EdgeInsets.all(Spacing.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text('Como cobrar a corrida', style: AppText.heading),
            const SizedBox(height: Spacing.sm),
            SegmentedButton<String>(
              segments: const [
                ButtonSegment(value: 'TAXIMETRO', icon: Icon(Icons.speed), label: Text('Taxímetro')),
                ButtonSegment(value: 'FECHADO', icon: Icon(Icons.lock_outline), label: Text('Preço fechado')),
              ],
              selected: {widget.t.cobranca},
              onSelectionChanged: _salvando ? null : (s) => _trocar(s.first),
            ),
            const SizedBox(height: Spacing.sm),
            Text(
              taximetro
                  ? 'O valor corre na tela do motorista e do passageiro durante a viagem: bandeirada + km rodado + minutos + espera no embarque. No fim, cobra o que o taxímetro marcou.'
                  : 'Cobra o valor estimado no pedido, qualquer que seja o caminho. O motorista e o passageiro veem o preço fechado.',
              style: AppText.caption.copyWith(color: AppColors.textMuted),
            ),
          ],
        ),
      ),
    );
  }
}

/// Numero como se escreve, sem ",0" sobrando.
String _decimal(num v) => v.toString().replaceAll('.', ',').replaceAll(RegExp(r',0$'), '');

/// Tudo o que "Salvar" manda de uma categoria, escrito para a pessoa conferir.
Map<String, String> _resumo(Categoria c) => {
      'Nome': c.nome.trim(),
      'Figura': c.icone,
      'Descrição': c.descricao,
      'Lugares': '${c.capacidade}',
      'Multiplicador da categoria': '${_decimal(c.multiplicador)}x',
      'Ligada': c.ativa ? 'sim' : 'não',
      for (final (bandeira, b) in [('Diurna', c.diurna), ('Noturna', c.noturna)]) ...{
        '$bandeira · começa': '${b.inicio}h',
        '$bandeira · termina': '${b.fim}h',
        '$bandeira · bandeirada': reais(b.bandeiradaCents),
        '$bandeira · km inclusos': _decimal(b.franquiaMetros / 1000),
        '$bandeira · parado incluso': b.franquiaSegundos % 60 == 0 ? '${b.franquiaSegundos ~/ 60} min' : '${b.franquiaSegundos} s',
        '$bandeira · por km': reais(b.porKmCents),
        '$bandeira · por minuto': reais(b.porMinutoCents),
        '$bandeira · minuto parado': reais(b.paradoCents),
        '$bandeira · mínimo': reais(b.minimoCents),
        '$bandeira · multa de cancelamento': reais(b.multaCents),
        '$bandeira · comissão': '${_decimal(b.comissao)}%',
      },
    };

class _Hora extends StatelessWidget {
  const _Hora({super.key, required this.rotulo, required this.valor, required this.aoMudar});

  final String rotulo;
  final int valor;
  final ValueChanged<int> aoMudar;

  @override
  Widget build(BuildContext context) {
    return DropdownButtonFormField<int>(
      isExpanded: true,
      initialValue: valor,
      decoration: InputDecoration(labelText: rotulo),
      items: [for (var h = 0; h < 24; h++) DropdownMenuItem(value: h, child: Text('${h.toString().padLeft(2, '0')}h'))],
      onChanged: (v) => aoMudar(v ?? valor),
    );
  }
}

class _Dinheiro extends StatefulWidget {
  const _Dinheiro({required this.k, required this.rotulo, required this.cents, required this.aoMudar});

  final String k;
  final String rotulo;
  final int cents;
  final ValueChanged<int> aoMudar;

  @override
  State<_Dinheiro> createState() => _DinheiroState();
}

class _DinheiroState extends State<_Dinheiro> {
  late final _controle = ControleDeDinheiro(widget.cents);

  @override
  void didUpdateWidget(_Dinheiro antigo) {
    super.didUpdateWidget(antigo);
    // Trocou de categoria ou bandeira, ou os valores foram recarregados.
    if (antigo.k != widget.k || widget.cents != _controle.cents) _controle.cents = widget.cents;
  }

  @override
  void dispose() {
    _controle.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(top: Spacing.sm),
        child: CampoDinheiro(
          key: ValueKey(widget.k),
          controller: _controle,
          rotulo: '${widget.rotulo} (R\$)',
          aoMudar: widget.aoMudar,
        ),
      );
}

class _Numero extends StatelessWidget {
  const _Numero({required this.k, required this.rotulo, required this.valor, required this.aoMudar});

  final String k;
  final String rotulo;
  final String valor;
  final ValueChanged<double> aoMudar;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: Spacing.sm),
      child: TextFormField(
        key: ValueKey(k),
        initialValue: valor,
        keyboardType: const TextInputType.numberWithOptions(decimal: true),
        style: AppText.body,
        decoration: InputDecoration(labelText: rotulo),
        onChanged: (t) {
          final v = double.tryParse(t.trim().replaceAll(',', '.'));
          if (v != null && v >= 0) aoMudar(v);
        },
      ),
    );
  }
}

/// Multiplicador dinamico: cidade toda e zonas (circulos no mapa).
class _Multiplicador extends StatefulWidget {
  const _Multiplicador({required this.t, required this.api, required this.aoSalvar});

  final Tarifas t;
  final PainelApi api;
  final ValueChanged<Tarifas> aoSalvar;

  @override
  State<_Multiplicador> createState() => _MultiplicadorState();
}

class _MultiplicadorState extends State<_Multiplicador> {
  late double _cidade = widget.t.multiplicadorCidade;
  late List<Zona> _zonas = [...widget.t.zonas];
  bool _salvando = false;
  bool _conferindo = false;

  static String _chaveDaZona(Zona z) => jsonEncode(z.toJson());

  static String _chaveDoServidor(Tarifas t) => '${t.multiplicadorCidade}|${t.zonas.map(_chaveDaZona).join('|')}';

  static String _vezes(double v) => '${v.toStringAsFixed(1).replaceAll('.', ',')}x';

  static String _descreve(Zona z) => '${z.nome} (${_vezes(z.multiplicador)}, raio ${z.raioKm.toStringAsFixed(1).replaceAll('.', ',')} km)';

  @override
  void didUpdateWidget(_Multiplicador antigo) {
    super.didUpdateWidget(antigo);
    // Mudou no servidor (outra tela): mostra o de agora, nao grava o velho.
    if (_chaveDoServidor(antigo.t) != _chaveDoServidor(widget.t)) {
      _cidade = widget.t.multiplicadorCidade;
      _zonas = [...widget.t.zonas];
    }
  }

  List<String> _mudancas() {
    final antigas = widget.t.zonas.map(_chaveDaZona).toSet();
    final novas = _zonas.map(_chaveDaZona).toSet();
    return [
      if (_cidade != widget.t.multiplicadorCidade) 'Cidade toda: ${_vezes(widget.t.multiplicadorCidade)} → ${_vezes(_cidade)}',
      for (final z in _zonas)
        if (!antigas.contains(_chaveDaZona(z))) 'Zona nova: ${_descreve(z)}',
      for (final z in widget.t.zonas)
        if (!novas.contains(_chaveDaZona(z))) 'Zona retirada: ${_descreve(z)}',
    ];
  }

  Future<void> _salvar() async {
    if (_salvando || _conferindo) return;
    _conferindo = true;
    final ok = await confirmarMudanca(
      context,
      titulo: 'Confira antes de salvar',
      texto: 'Multiplicador dinâmico: vale a partir da próxima corrida.',
      mudancas: _mudancas(),
    );
    _conferindo = false;
    if (!ok || !mounted) return;
    setState(() => _salvando = true);
    try {
      final t = await widget.api.salvarMultiplicador(_cidade, _zonas);
      widget.aoSalvar(t);
      if (mounted) avisar(context, 'Multiplicador salvo. Vale a partir da próxima corrida.');
    } catch (e) {
      if (mounted) avisar(context, mensagemDe(e), erro: true);
    } finally {
      if (mounted) setState(() => _salvando = false);
    }
  }

  Future<void> _novaZona() async {
    final zona = await showModalBottomSheet<Zona>(
      context: context,
      isScrollControlled: true,
      backgroundColor: AppColors.surface,
      builder: (_) => _NovaZona(api: widget.api, perto: Provider.of<PainelState>(context, listen: false).centro),
    );
    if (zona != null) setState(() => _zonas.add(zona));
  }

  @override
  Widget build(BuildContext context) {
    // Material (e nao Container colorido): o toque nas linhas da lista
    // precisa aparecer.
    return CartaoDeLista(
      child: Padding(
      padding: const EdgeInsets.all(Spacing.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text('Multiplicador dinâmico', style: AppText.heading),
          Text(
            'Multiplica o preço da corrida. 1,0x é o normal. Use em chuva forte, eventos ou horários de pico. '
            'Se o embarque estiver dentro de uma zona, vale o multiplicador da zona.',
            style: AppText.caption.copyWith(color: AppColors.textMuted),
          ),
          const SizedBox(height: Spacing.md),
          Text('Cidade toda: ${_cidade.toStringAsFixed(1).replaceAll('.', ',')}x', style: AppText.bodyStrong),
          Slider(
            value: _cidade.clamp(0.5, 3.0).toDouble(),
            min: 0.5,
            max: 3.0,
            divisions: 25,
            label: '${_cidade.toStringAsFixed(1)}x',
            onChanged: (v) => setState(() => _cidade = double.parse(v.toStringAsFixed(1))),
          ),
          for (var i = 0; i < _zonas.length; i++)
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.radio_button_checked, color: AppColors.warning),
              title: Text('${_zonas[i].nome} · ${_zonas[i].multiplicador.toStringAsFixed(1)}x', style: AppText.body),
              subtitle: Text('Raio de ${_zonas[i].raioKm.toStringAsFixed(1)} km', style: AppText.caption.copyWith(color: AppColors.textMuted)),
              trailing: IconButton(
                icon: const Icon(Icons.delete_outline, color: AppColors.danger),
                onPressed: () => setState(() => _zonas.removeAt(i)),
              ),
            ),
          OutlinedButton.icon(onPressed: _novaZona, icon: const Icon(Icons.add_location_alt), label: const Text('Adicionar zona')),
          const SizedBox(height: Spacing.sm),
          FilledButton(onPressed: _salvando ? null : _salvar, child: Text(_salvando ? 'Salvando...' : 'Salvar multiplicador')),
        ],
      ),
      ),
    );
  }
}

class _NovaZona extends StatefulWidget {
  const _NovaZona({required this.api, required this.perto});

  final PainelApi api;
  final Coords perto;

  @override
  State<_NovaZona> createState() => _NovaZonaState();
}

class _NovaZonaState extends State<_NovaZona> {
  final _nome = TextEditingController();
  final _busca = TextEditingController();
  List<Lugar> _achados = const [];
  Lugar? _centro;
  double _raio = 1;
  double _mult = 1.5;

  @override
  void dispose() {
    _nome.dispose();
    _busca.dispose();
    super.dispose();
  }

  Future<void> _buscar() async {
    if (!RegrasDaBusca.podeBuscar(_busca.text)) {
      avisar(context, 'Escreva pelo menos 3 letras do endereço.', erro: true);
      return;
    }
    try {
      final r = await widget.api.buscarEndereco(_busca.text, widget.perto);
      if (mounted) setState(() => _achados = r);
    } catch (e) {
      if (mounted) avisar(context, 'Falha na busca: ${mensagemDe(e)}', erro: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.fromLTRB(Spacing.lg, Spacing.lg, Spacing.lg, MediaQuery.of(context).viewInsets.bottom + Spacing.lg),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text('Nova zona', style: AppText.heading),
              TextField(controller: _nome, style: AppText.body, decoration: const InputDecoration(labelText: 'Nome (ex.: Centro, Rodoviária)')),
              const SizedBox(height: Spacing.sm),
              if (_centro == null) ...[
                TextField(
                  controller: _busca,
                  style: AppText.body,
                  decoration: InputDecoration(
                    labelText: 'Centro da zona (endereço ou lugar)',
                    suffixIcon: IconButton(icon: const Icon(Icons.search), onPressed: _buscar),
                  ),
                  onSubmitted: (_) => _buscar(),
                ),
                for (final l in _achados)
                  ListTile(
                    dense: true,
                    title: Text(l.endereco, style: AppText.body),
                    subtitle: Text(l.detalhe, style: AppText.caption.copyWith(color: AppColors.textMuted)),
                    onTap: () => setState(() => _centro = l),
                  ),
              ] else
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.place, color: AppColors.success),
                  title: Text(_centro!.endereco, style: AppText.body),
                  trailing: IconButton(icon: const Icon(Icons.edit), onPressed: () => setState(() => _centro = null)),
                ),
              Text('Raio: ${_raio.toStringAsFixed(1)} km', style: AppText.body),
              Slider(value: _raio, min: 0.2, max: 10, divisions: 49, onChanged: (v) => setState(() => _raio = v)),
              Text('Multiplicador: ${_mult.toStringAsFixed(1)}x', style: AppText.body),
              Slider(value: _mult, min: 0.5, max: 3, divisions: 25, onChanged: (v) => setState(() => _mult = double.parse(v.toStringAsFixed(1)))),
              FilledButton(
                onPressed: () {
                  if (_nome.text.trim().isEmpty || _centro == null) {
                    avisar(context, 'Dê um nome e escolha o centro da zona.', erro: true);
                    return;
                  }
                  Navigator.of(context).pop(
                    Zona(nome: _nome.text.trim(), centro: _centro!.coords, raioKm: _raio, multiplicador: _mult),
                  );
                },
                child: const Text('Adicionar'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
