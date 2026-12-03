import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/api/api_client.dart';
import '../core/theme/central_theme.dart';
import '../data/painel.dart';
import '../widgets/ui.dart';
import 'cidades_equipe.dart';
import 'comuns.dart';
import 'painel_state.dart';

/// Matriz e filiais (Evandro, 27/11/2026): a mesma Central para todas as
/// cidades. A matriz escolhe, cidade por cidade, o que o operador pode
/// mudar, ve o historico de quem mudou o que e volta atras. O servidor
/// confere cada pedido; aqui e so a tela.

const nomeDosPrecos = 'Preços';
const nomeDaDistancia = 'Distância de chamada';
const nomeDoCodigo = 'Código de embarque';

/// "Preços e Código de embarque" (ou "nada").
String oQueEstaLiberado(PermissoesDaFilial p) {
  final nomes = [if (p.precos) nomeDosPrecos, if (p.distancia) nomeDaDistancia, if (p.codigoEmbarque) nomeDoCodigo];
  if (nomes.isEmpty) return 'nada';
  if (nomes.length == 1) return nomes.first;
  return '${nomes.sublist(0, nomes.length - 1).join(', ')} e ${nomes.last}';
}

/// Chaves de uma cidade. Cada toque vale na hora; ligar pede confirmacao.
class ChavesDaFilialDialog extends StatefulWidget {
  const ChavesDaFilialDialog({super.key, required this.api, required this.cidade});

  final PainelApi api;
  final Praca cidade;

  @override
  State<ChavesDaFilialDialog> createState() => _ChavesDaFilialDialogState();
}

class _ChavesDaFilialDialogState extends State<ChavesDaFilialDialog> {
  late PermissoesDaFilial _p = widget.cidade.permissoes;
  bool _salvando = false;
  String? _erro;

  Future<void> _mudar(String nome, bool ligar, PermissoesDaFilial nova) async {
    if (_salvando) return;
    if (ligar) {
      final sim = await confirmar(
        context,
        'Liberar "$nome"?',
        'O operador de ${widget.cidade.rotulo} vai poder mudar isto, só na cidade dele. Você pode desligar quando quiser.',
        sim: 'Liberar',
      );
      if (!sim || !mounted) return;
    }
    setState(() {
      _salvando = true;
      _erro = null;
    });
    try {
      final salva = await widget.api.definirPermissoes(widget.cidade.id, nova);
      if (mounted) setState(() => _p = salva);
    } catch (e) {
      if (mounted) setState(() => _erro = 'Não salvou: ${mensagemDe(e)}');
    } finally {
      if (mounted) setState(() => _salvando = false);
    }
  }

  Widget _chave(String id, String nome, String explicacao, bool ligada, PermissoesDaFilial Function(bool) com) => SwitchListTile(
        key: ValueKey('chave-filial-$id'),
        contentPadding: EdgeInsets.zero,
        value: ligada,
        title: Text(nome),
        subtitle: Text(explicacao, style: AppText.caption.copyWith(color: AppColors.textMuted)),
        onChanged: _salvando ? null : (v) => _mudar(nome, v, com(v)),
      );

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text('O que ${widget.cidade.nome} pode mudar'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _chave('precos', nomeDosPrecos, 'Valores das categorias e o multiplicador delas. A comissão continua só com você.', _p.precos,
                (v) => _p.com(precos: v)),
            _chave('distancia', nomeDaDistancia, 'Até que distância do embarque o motorista é chamado.', _p.distancia,
                (v) => _p.com(distancia: v)),
            _chave('codigo', nomeDoCodigo, 'Ligar ou desligar o código para começar a viagem.', _p.codigoEmbarque,
                (v) => _p.com(codigoEmbarque: v)),
            const SizedBox(height: Spacing.sm),
            Text(
              'Vale na hora. Se você trocar, bloquear ou apagar o operador, tudo desliga.',
              style: AppText.caption.copyWith(color: AppColors.textMuted),
            ),
            if (_salvando) const Padding(padding: EdgeInsets.only(top: Spacing.sm), child: LinearProgressIndicator()),
            if (_erro != null) ...[
              const SizedBox(height: Spacing.sm),
              Text(_erro!, style: AppText.caption.copyWith(color: AppColors.danger)),
            ],
          ],
        ),
      ),
      actions: [TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Fechar'))],
    );
  }
}

/// Quem mudou o que (precos, ajustes das cidades, chaves e equipe).
class HistoricoDasFiliaisTela extends StatefulWidget {
  const HistoricoDasFiliaisTela({super.key, required this.api});

  final PainelApi api;

  @override
  State<HistoricoDasFiliaisTela> createState() => _HistoricoDasFiliaisTelaState();
}

class _HistoricoDasFiliaisTelaState extends State<HistoricoDasFiliaisTela> {
  List<MudancaDeFilial>? _itens;
  String? _erro;
  bool _ocupado = false;

  @override
  void initState() {
    super.initState();
    _carregar();
  }

  Future<void> _carregar() async {
    setState(() => _erro = null);
    try {
      final itens = await widget.api.historicoDasFiliais();
      if (mounted) setState(() => _itens = itens);
    } catch (e) {
      if (mounted) setState(() => _erro = mensagemDe(e));
    }
  }

  Future<void> _desfazer(MudancaDeFilial m) async {
    if (_ocupado) return;
    final sim = await confirmar(
      context,
      'Desfazer esta mudança?',
      '${m.titulo} em ${m.cidade}:\n${m.linhas.join('\n')}\n\nVolta ao valor de antes.',
      sim: 'Desfazer',
    );
    if (!sim || !mounted) return;
    setState(() => _ocupado = true);
    try {
      final itens = await widget.api.desfazerMudanca(m.id);
      if (!mounted) return;
      setState(() => _itens = itens);
      avisar(context, 'Voltou ao valor de antes.');
    } catch (e) {
      if (!mounted) return;
      avisar(context, mensagemDe(e), erro: true);
      await _carregar();
    } finally {
      if (mounted) setState(() => _ocupado = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final itens = _itens;
    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(title: const Text('Histórico de mudanças')),
      body: _erro != null
          ? Aviso(texto: 'Não foi possível carregar: $_erro', tentarDeNovo: _carregar)
          : itens == null
              ? const Center(child: CircularProgressIndicator())
              : itens.isEmpty
                  ? const Aviso(texto: 'Nenhuma mudança registrada ainda.')
                  : RefreshIndicator(
                      onRefresh: _carregar,
                      child: ListView(
                        padding: const EdgeInsets.all(Spacing.md),
                        children: [
                          for (final m in itens)
                            Padding(
                              padding: const EdgeInsets.only(bottom: Spacing.sm),
                              child: CartaoDeLista(
                                destaque: m.porFilial ? AppColors.warning : null,
                                child: Padding(
                                  padding: const EdgeInsets.all(Spacing.md),
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.stretch,
                                    children: [
                                      Text('${m.titulo} · ${m.cidade}', style: AppText.bodyStrong),
                                      for (final l in m.linhas) Text(l, style: AppText.body),
                                      const SizedBox(height: Spacing.xs),
                                      Text(
                                        '${m.quem} (${m.porFilial ? 'filial' : 'matriz'}) · ${dataHora(m.quando)}',
                                        style: AppText.caption.copyWith(color: AppColors.textMuted),
                                      ),
                                      if (m.podeDesfazer)
                                        Align(
                                          alignment: Alignment.centerRight,
                                          child: TextButton.icon(
                                            onPressed: _ocupado ? null : () => _desfazer(m),
                                            icon: const Icon(Icons.undo),
                                            label: const Text('Desfazer'),
                                          ),
                                        ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          Text(
                            'Mostra as 100 mais recentes. "Desfazer" aparece só se nada mudou depois.',
                            style: AppText.caption.copyWith(color: AppColors.textMuted),
                          ),
                        ],
                      ),
                    ),
    );
  }
}

/// Aba do operador: o que a matriz liberou para a cidade dele (distancia de
/// chamada e codigo de embarque; os precos ficam na aba Tarifas).
class MinhaCidadeTela extends StatefulWidget {
  const MinhaCidadeTela({super.key});

  @override
  State<MinhaCidadeTela> createState() => _MinhaCidadeTelaState();
}

class _MinhaCidadeTelaState extends State<MinhaCidadeTela> {
  final _distancia = TextEditingController();
  Praca? _cidade;
  bool _codigo = true;
  bool _salvando = false;
  String? _erro;
  String? _aviso;

  PainelState get _painel => context.read<PainelState>();

  @override
  void initState() {
    super.initState();
    _carregar();
  }

  @override
  void dispose() {
    _distancia.dispose();
    super.dispose();
  }

  void _mostrar(Praca c) {
    _cidade = c;
    _distancia.text = kmEmTexto(c.distanciaMaximaKm);
    _codigo = c.exigirCodigoEmbarque;
  }

  Future<void> _carregar() async {
    setState(() => _erro = null);
    try {
      final lista = await _painel.api.pracas();
      if (!mounted) return;
      if (lista.isEmpty) {
        setState(() => _erro = 'Sua cidade não foi encontrada. Fale com a matriz.');
        return;
      }
      setState(() => _mostrar(lista.first));
    } catch (e) {
      if (mounted) setState(() => _erro = mensagemDe(e));
    }
  }

  Future<void> _salvar(PermissoesDaFilial pode) async {
    final c = _cidade;
    if (c == null || _salvando) return;
    final mudar = <String, dynamic>{};
    if (pode.distancia) {
      final km = kmDoTexto(_distancia.text);
      if (km == null) {
        setState(() => _aviso = erroDaDistancia);
        return;
      }
      if (km != c.distanciaMaximaKm) mudar['distanciaMaximaKm'] = km;
    }
    if (pode.codigoEmbarque && _codigo != c.exigirCodigoEmbarque) mudar['exigirCodigoEmbarque'] = _codigo;
    if (mudar.isEmpty) {
      setState(() => _aviso = 'Nada foi alterado.');
      return;
    }
    setState(() {
      _salvando = true;
      _aviso = null;
    });
    try {
      final lista = await _painel.api.alterarPraca(c.id, mudar);
      if (!mounted) return;
      if (lista.isNotEmpty) setState(() => _mostrar(lista.first));
      avisar(context, 'Salvo. A matriz vê a mudança no histórico.');
    } on ApiException catch (e) {
      if (!mounted) return;
      avisar(context, e.message, erro: true);
      // A matriz desligou a chave com a tela aberta: atualiza o que aparece.
      if (e.statusCode == 403) {
        await _painel.carregarEu();
        if (mounted) await _carregar();
      }
    } catch (e) {
      if (mounted) avisar(context, mensagemDe(e), erro: true);
    } finally {
      if (mounted) setState(() => _salvando = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final pode = context.watch<PainelState>().filialPode;
    if (_erro != null) return Aviso(texto: 'Não foi possível carregar: $_erro', tentarDeNovo: _carregar);
    final c = _cidade;
    if (c == null) return const Center(child: CircularProgressIndicator());
    if (!pode.distancia && !pode.codigoEmbarque) {
      return const Aviso(texto: 'A matriz não liberou ajustes desta cidade para você.', icone: Icons.lock_outline);
    }
    return ListView(
      padding: const EdgeInsets.all(Spacing.md),
      children: [
        Text(
          '${c.rotulo}: a matriz liberou estes ajustes. Cada mudança fica registrada e a matriz é avisada.',
          style: AppText.caption.copyWith(color: AppColors.textMuted),
        ),
        const SizedBox(height: Spacing.sm),
        CartaoDeLista(
          child: Padding(
            padding: const EdgeInsets.all(Spacing.md),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (pode.distancia) CampoDistanciaDaChamada(controller: _distancia),
                if (pode.codigoEmbarque) ChaveDoCodigoDeEmbarque(ligado: _codigo, aoMudar: (v) => setState(() => _codigo = v)),
                if (_aviso != null) ...[
                  const SizedBox(height: Spacing.sm),
                  Text(_aviso!, style: AppText.caption.copyWith(color: AppColors.danger)),
                ],
                const SizedBox(height: Spacing.md),
                FilledButton(
                  onPressed: _salvando ? null : () => _salvar(pode),
                  style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
                  child: Text(_salvando ? 'Salvando...' : 'Salvar'),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}
