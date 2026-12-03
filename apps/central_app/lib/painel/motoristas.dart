import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/theme/central_theme.dart';
import '../widgets/ui.dart';
import '../widgets/dinheiro.dart';
import '../data/painel.dart';
import 'cadastrar_motorista.dart';
import 'carros.dart';
import 'carteiras.dart';
import 'comuns.dart';
import 'dados_pessoais.dart';
import 'desconectar.dart';
import 'foto.dart';
import 'painel_state.dart';
import 'relatorio_pdf.dart';

/// Gestao de Motoristas: Pendente, Ativo, Suspenso, Bloqueado.
class Motoristas extends StatefulWidget {
  const Motoristas({super.key});

  @override
  State<Motoristas> createState() => _MotoristasState();
}

class _MotoristasState extends State<Motoristas> {
  static const _situacoes = [('PENDING', 'Pendentes'), ('APPROVED', 'Ativos'), ('SUSPENDED', 'Suspensos'), ('BLOCKED', 'Bloqueados')];
  String _situacao = 'PENDING';
  late Future<List<MotoristaCadastro>> _lista;

  PainelApi get _api => Provider.of<PainelState>(context, listen: false).api;

  late final PainelState _painel;

  /// Modo "Selecionar para excluir" e quem esta marcado.
  bool _selecionando = false;
  final Set<String> _marcados = {};
  List<MotoristaCadastro> _ultimaLista = const [];
  bool _jaCarregou = false;
  bool _excluindo = false;

  @override
  void initState() {
    super.initState();
    _painel = Provider.of<PainelState>(context, listen: false);
    _painel.addListener(_cadastroNovo);
    _lista = _api.motoristas(_situacao);
  }

  @override
  void dispose() {
    _painel.removeListener(_cadastroNovo);
    super.dispose();
  }

  /// Chegou cadastro novo enquanto a lista de pendentes esta aberta: a lista
  /// se atualiza sozinha (antes so ao trocar de aba).
  void _cadastroNovo() {
    // A cada atualizacao do painel (5s): recarrega a lista em silencio, mantendo a lista
    // anterior na tela enquanto busca (sem piscar). Assim motorista novo — inclusive ja
    // aprovado — aparece sozinho em poucos segundos, sem precisar reabrir ou puxar.
    if (!mounted || _selecionando) return;
    _recarregar();
  }

  void _recarregar() => setState(() { _lista = _api.motoristas(_situacao); });

  void _sairDaSelecao() => setState(() {
        _selecionando = false;
        _marcados.clear();
      });

  Future<void> _excluirMarcados() async {
    final ids = _marcados.toList();
    if (ids.isEmpty) return;
    final ok = await confirmarExclusaoDeMotoristas(context, quantos: ids.length);
    if (!ok || !mounted) return;
    setState(() => _excluindo = true);
    try {
      final r = await _api.excluirMotoristas(ids);
      if (mounted) avisar(context, r.resumo, erro: r.erros.isNotEmpty);
    } catch (e) {
      if (mounted) avisar(context, mensagemDe(e), erro: true);
    }
    if (!mounted) return;
    setState(() => _excluindo = false);
    _sairDaSelecao();
    _recarregar();
  }

  Widget _barraDeSelecao() {
    final todos = _ultimaLista.isNotEmpty && _ultimaLista.every((m) => _marcados.contains(m.id));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          _marcados.isEmpty ? 'Toque nos motoristas que quer excluir.' : '${_marcados.length} selecionado(s)',
          style: AppText.bodyStrong,
        ),
        const SizedBox(height: Spacing.xs),
        Wrap(
          spacing: Spacing.sm,
          runSpacing: Spacing.sm,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            OutlinedButton(
              onPressed: () => setState(() {
                if (todos) {
                  _marcados.clear();
                } else {
                  _marcados.addAll(_ultimaLista.map((m) => m.id));
                }
              }),
              child: Text(todos ? 'Desmarcar todos' : 'Marcar todos'),
            ),
            TextButton(onPressed: _excluindo ? null : _sairDaSelecao, child: const Text('Cancelar')),
            FilledButton.icon(
              style: FilledButton.styleFrom(backgroundColor: AppColors.danger),
              onPressed: _marcados.isEmpty || _excluindo ? null : _excluirMarcados,
              icon: _excluindo
                  ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: AppColors.onPrimary))
                  : const Icon(Icons.delete_forever),
              label: Text('Excluir (${_marcados.length})'),
            ),
          ],
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        FaixaPedidosDeAlteracao(key: ValueKey(_situacao), api: _api),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.all(Spacing.md),
          child: Row(
            children: [
              for (final s in _situacoes)
                Padding(
                  padding: const EdgeInsets.only(right: Spacing.sm),
                  child: ChoiceChip(
                    label: Text(s.$2),
                    selected: _situacao == s.$1,
                    onSelected: (_) {
                      _situacao = s.$1;
                      _marcados.clear();
                      _recarregar();
                    },
                  ),
                ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(Spacing.md, 0, Spacing.md, Spacing.sm),
          child: _selecionando
              ? _barraDeSelecao()
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    FilledButton.icon(
                      onPressed: () async {
                        final criou = await Navigator.of(context).push<bool>(
                          MaterialPageRoute(builder: (_) => const CadastrarMotoristaTela()),
                        );
                        if (criou == true) {
                          // Aprovado na hora: mostra na aba Ativos.
                          _situacao = 'APPROVED';
                          _recarregar();
                        }
                      },
                      icon: const Icon(Icons.person_add_alt_1),
                      label: const Text('Cadastrar motorista'),
                    ),
                    Align(
                      alignment: Alignment.centerRight,
                      child: TextButton.icon(
                        style: TextButton.styleFrom(foregroundColor: AppColors.danger),
                        onPressed: () => setState(() => _selecionando = true),
                        icon: const Icon(Icons.delete_outline, size: 20),
                        label: const Text('Selecionar para excluir'),
                      ),
                    ),
                  ],
                ),
        ),
        Expanded(
          child: FutureBuilder<List<MotoristaCadastro>>(
            future: _lista,
            builder: (context, s) {
              if (s.hasError && !_jaCarregou) return Aviso(texto: 'Não foi possível carregar: ${s.error}', tentarDeNovo: _recarregar);
              if (!s.hasData && !_jaCarregou) return const Center(child: CircularProgressIndicator());
              final lista = s.hasData ? s.data! : _ultimaLista;
              if (s.hasData) { _ultimaLista = lista; _jaCarregou = true; }
              if (lista.isEmpty) return const Aviso(texto: 'Nenhum motorista nesta situação.');
              return RefreshIndicator(
                onRefresh: () async => _recarregar(),
                child: ListView.separated(
                  padding: const EdgeInsets.fromLTRB(Spacing.md, 0, Spacing.md, Spacing.xl),
                  itemCount: lista.length,
                  separatorBuilder: (context, index) => const SizedBox(height: Spacing.sm),
                  itemBuilder: (context, i) {
                    final m = lista[i];
                    final pendentes = m.documentos.where((d) => d.status == 'PENDING').length;
                    return CartaoDeLista(
                      child: ListTile(
                        contentPadding: const EdgeInsets.fromLTRB(Spacing.md, Spacing.xs, Spacing.sm, Spacing.xs),
                        leading: _selecionando
                            ? Checkbox(
                                value: _marcados.contains(m.id),
                                onChanged: (_) => setState(() => _marcados.contains(m.id) ? _marcados.remove(m.id) : _marcados.add(m.id)),
                              )
                            : Stack(
                                clipBehavior: Clip.none,
                                children: [
                                  AppAvatar(initials: iniciaisDe(m.nome), size: 44),
                                  if (m.online)
                                    Positioned(
                                      right: -1,
                                      bottom: -1,
                                      child: Container(
                                        width: 14,
                                        height: 14,
                                        decoration: BoxDecoration(
                                          color: AppColors.success,
                                          shape: BoxShape.circle,
                                          border: Border.all(color: AppColors.surface, width: 2),
                                        ),
                                      ),
                                    ),
                                ],
                              ),
                        title: Text(m.nome, style: AppText.bodyStrong),
                        subtitle: Text(
                          '${telefoneBonito(m.telefone)}\n${m.veiculo.isEmpty ? 'Sem veículo' : '${m.veiculo} · ${m.placa}'} · ${m.categoria}'
                          '${m.documentos.isEmpty ? '\nSem fotos de documentos' : '\n${m.documentos.length} foto(s) de documento${pendentes > 0 ? ', $pendentes para conferir' : ''}'}',
                          style: AppText.caption.copyWith(color: AppColors.textMuted),
                        ),
                        isThreeLine: true,
                        trailing: _selecionando ? null : const Icon(Icons.chevron_right, color: AppColors.textFaint),
                        onTap: () async {
                          if (_selecionando) {
                            setState(() => _marcados.contains(m.id) ? _marcados.remove(m.id) : _marcados.add(m.id));
                            return;
                          }
                          await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => DetalheMotorista(id: m.id)));
                          _recarregar();
                        },
                      ),
                    );
                  },
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}

/// Confirmacao antes de excluir: explica o que some e o que fica.
Future<bool> confirmarExclusaoDeMotoristas(BuildContext context, {required int quantos, String? nome, int saldoCents = 0, int corridas = 0}) async {
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      icon: const Icon(Icons.delete_forever, color: AppColors.danger, size: 36),
      title: Text(nome != null ? 'Excluir $nome?' : (quantos == 1 ? 'Excluir 1 motorista?' : 'Excluir $quantos motoristas?')),
      content: Text(
        'Apaga de vez: cadastro, CPF e CNH, fotos dos documentos, carros, carteira e extrato.'
        '${saldoCents != 0 ? '\n\nSaldo na carteira: ${reais(saldoCents)} (também é apagado).' : ''}'
        '\n\nAs corridas já feitas${corridas > 0 ? ' ($corridas)' : ''} continuam no histórico, sem o motorista. '
        'Se a pessoa também usa o app do passageiro, a conta de passageiro continua.'
        '\n\nNão dá para desfazer.',
      ),
      actions: [
        TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('Cancelar')),
        FilledButton(
          style: FilledButton.styleFrom(backgroundColor: AppColors.danger),
          onPressed: () => Navigator.of(ctx).pop(true),
          child: const Text('Excluir'),
        ),
      ],
    ),
  );
  return ok ?? false;
}

class DetalheMotorista extends StatefulWidget {
  const DetalheMotorista({super.key, required this.id});

  final String id;

  @override
  State<DetalheMotorista> createState() => _DetalheMotoristaState();
}

class _DetalheMotoristaState extends State<DetalheMotorista> {
  late Future<MotoristaDetalhe> _dados;
  List<Categoria> _categorias = const [];
  bool _enviandoFoto = false;

  PainelApi get _api => Provider.of<PainelState>(context, listen: false).api;

  @override
  void initState() {
    super.initState();
    _dados = _api.motorista(widget.id);
    _api.tarifas().then((t) {
      if (mounted) setState(() => _categorias = t.categorias);
    }).catchError((_) {});
  }

  void _recarregar() => setState(() { _dados = _api.motorista(widget.id); });

  Future<void> _mudarStatus(MotoristaDetalhe d, String status, String titulo, String explicacao) async {
    String? motivo;
    int? prazoDias;
    if (status == 'APPROVED') {
      final r = await showDialog<(String, int)>(
        context: context,
        builder: (_) => _DialogoAprovar(titulo: titulo, explicacao: explicacao),
      );
      motivo = r?.$1;
      prazoDias = r?.$2;
    } else {
      motivo = await pedirTexto(context, titulo: titulo, rotulo: 'Justificativa', explicacao: explicacao, confirmar: titulo);
    }
    if (motivo == null || !mounted) return;
    final texto = motivo;
    final ok = await tentar(
      context,
      () => _api.mudarStatusMotorista(d.base.id, status, texto, prazoDiasFotos: prazoDias),
      sucesso: 'Pronto: ${nomeDoStatusMotorista(status)}.',
    );
    if (ok) _recarregar();
  }

  /// Motorista aprovado que ainda nao mandou as fotos: a Central escolhe um
  /// novo prazo, contado a partir de hoje.
  Future<void> _darPrazo(MotoristaDetalhe d) async {
    final dias = await showDialog<int>(context: context, builder: (_) => const _DialogoPrazo());
    if (dias == null || !mounted) return;
    final ok = await tentar(
      context,
      () => _api.mudarStatusMotorista(d.base.id, 'APPROVED', 'Prazo das fotos definido pela Central', prazoDiasFotos: dias),
      sucesso: 'Prazo salvo. O motorista foi avisado.',
    );
    if (ok) _recarregar();
  }

  /// A Central poe ou troca a foto do motorista (Evandro, 09/10/2026).
  /// Tirada ou escolhida pela Central: ja entra aprovada.
  Future<void> _trocarFoto(MotoristaDetalhe d) async {
    final foto = await escolherFoto(
      context,
      titulo: d.avatarUrl == null ? 'Pôr a foto de ${d.base.nome}' : 'Trocar a foto de ${d.base.nome}',
    );
    if (foto == null || !mounted) return;
    setState(() => _enviandoFoto = true);
    final ok = await tentar(
      context,
      () async {
        await _api.fotoDoMotorista(d.base.id, foto.mime, foto.base64);
      },
      sucesso: 'Foto salva. Os passageiros já veem a foto nova.',
    );
    if (!mounted) return;
    setState(() => _enviandoFoto = false);
    if (ok) _recarregar();
  }

  /// Dono com varias cidades: troca a cidade em que o motorista trabalha.
  Future<void> _mudarCidade(MotoristaDetalhe d) async {
    final cidades = context.read<PainelState>().eu?.pracas ?? const <Praca>[];
    final escolhida = await showDialog<String>(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: Text('Cidade de ${d.base.nome}'),
        children: [
          for (final c in cidades)
            SimpleDialogOption(
              onPressed: () => Navigator.of(ctx).pop(c.id),
              child: Text(c.id == d.praca ? '${c.rotulo} (atual)' : c.rotulo),
            ),
        ],
      ),
    );
    if (escolhida == null || escolhida == d.praca || !mounted) return;
    final ok = await tentar(context, () => _api.mudarPracaDoMotorista(d.base.id, escolhida), sucesso: 'Cidade alterada.');
    if (ok) _recarregar();
  }

  Future<void> _excluir(MotoristaDetalhe d) async {
    final ok = await confirmarExclusaoDeMotoristas(
      context,
      quantos: 1,
      nome: d.base.nome,
      saldoCents: d.saldoCents,
      corridas: d.corridas,
    );
    if (!ok || !mounted) return;
    try {
      final r = await _api.excluirMotoristas([d.base.id]);
      if (!mounted) return;
      avisar(context, r.resumo, erro: r.erros.isNotEmpty);
      if (r.excluidos > 0) Navigator.of(context).pop(true);
    } catch (e) {
      if (mounted) avisar(context, mensagemDe(e), erro: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(title: const Text('Motorista')),
      body: FutureBuilder<MotoristaDetalhe>(
        future: _dados,
        builder: (context, s) {
          if (s.hasError) return Aviso(texto: 'Não foi possível carregar: ${s.error}', tentarDeNovo: _recarregar);
          if (!s.hasData) return const Center(child: CircularProgressIndicator());
          final d = s.data!;
          final m = d.base;
          return ListView(
            padding: const EdgeInsets.all(Spacing.lg),
            children: [
              // Cabecalho em cartao branco, como o perfil no app do motorista.
              AppCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Padding(
                          padding: const EdgeInsets.only(right: Spacing.md),
                          child: FotoDoMotorista(
                            caminho: d.avatarUrl,
                            iniciais: iniciaisDe(m.nome),
                            enviando: _enviandoFoto,
                            aoTrocar: () => _trocarFoto(d),
                          ),
                        ),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                m.nome,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: AppText.title.copyWith(fontSize: 20, height: 1.2),
                              ),
                              const SizedBox(height: Spacing.xs),
                              Wrap(
                                spacing: Spacing.xs,
                                runSpacing: Spacing.xs,
                                crossAxisAlignment: WrapCrossAlignment.center,
                                children: [
                                  AppBadge(
                                    text: nomeDoStatusMotorista(m.status).toUpperCase(),
                                    tone: switch (m.status) {
                                      'APPROVED' => AppBadgeTone.success,
                                      'PENDING' => AppBadgeTone.warning,
                                      'REJECTED' || 'BLOCKED' || 'SUSPENDED' => AppBadgeTone.danger,
                                      _ => AppBadgeTone.neutral,
                                    },
                                  ),
                                  if (m.online) const AppBadge(text: 'ONLINE', tone: AppBadgeTone.success),
                                ],
                              ),
                              const SizedBox(height: Spacing.xs),
                              Text(
                                '★ ${d.nota.toStringAsFixed(1)} · ${d.corridas} corridas',
                                style: AppText.caption.copyWith(color: AppColors.textMuted),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: Spacing.sm),
                    Align(alignment: Alignment.centerLeft, child: BotoesContato(telefone: m.telefone)),
                    if (d.avatarUrl == null)
                      const _AvisoLaranja('Sem foto de perfil: toque na câmera para tirar ou escolher a foto do motorista.'),
                    if (m.motivo != null && m.status != 'APPROVED') _AvisoLaranja('Motivo: ${m.motivo}'),
                  ],
                ),
              ),
              const SizedBox(height: Spacing.md),
              _Bloco(
                titulo: 'Dados',
                filhos: [
                  Linha('Telefone', telefoneBonito(m.telefone)),
                  Linha('E-mail', m.email.isEmpty ? '-' : m.email),
                  Linha('CPF', d.cpf),
                  Linha('CNH', '${d.cnh} · categoria ${d.categoriaCnh}'),
                  Linha('Validade da CNH', d.validadeCnh == null ? '-' : '${d.validadeCnh!.day.toString().padLeft(2, '0')}/${d.validadeCnh!.month.toString().padLeft(2, '0')}/${d.validadeCnh!.year}'),
                  Linha('Veículo', m.veiculo.isEmpty ? '-' : '${m.veiculo} · ${m.placa}'),
                  Linha('Cidade', d.pracaNome ?? 'Ainda sem cidade (aparece quando ele ficar online)'),
                  Linha('Cadastro', dataHora(m.cadastradoEm)),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton.icon(
                      icon: const Icon(Icons.edit_outlined),
                      label: const Text('Editar dados'),
                      onPressed: () async {
                        if (await editarDadosDaPessoa(context, _api, m.id, nome: m.nome)) _recarregar();
                      },
                    ),
                  ),
                  if (context.watch<PainelState>().dono) BotaoDesconectar(api: _api, id: m.id, nome: m.nome, motorista: true),
                  if (context.watch<PainelState>().dono && (context.watch<PainelState>().eu?.pracas.length ?? 0) > 1)
                    Align(
                      alignment: Alignment.centerLeft,
                      child: TextButton.icon(
                        icon: const Icon(Icons.location_city_outlined),
                        label: const Text('Mudar a cidade'),
                        onPressed: () => _mudarCidade(d),
                      ),
                    ),
                ],
              ),
              _Bloco(
                titulo: 'Documentos',
                filhos: [
                  if (m.documentos.isEmpty)
                    Text(
                      'O motorista ainda não enviou fotos. Confira os originais pessoalmente (CNH com EAR, CRLV em dia, antecedentes criminais).',
                      style: AppText.caption.copyWith(color: AppColors.textMuted),
                    ),
                  for (final doc in m.documentos)
                    _Documento(doc: doc, api: _api, depois: _recarregar, temAprovado: d.tiposAprovados.contains(doc.tipo)),
                  if (m.status == 'APPROVED' && d.temRegraDePrazo && d.fotosQueFaltam.isNotEmpty)
                    _PrazoDasFotos(d: d, aoDarPrazo: () => _darPrazo(d)),
                ],
              ),
              _Bloco(
                titulo: 'Carros',
                filhos: [
                  CarrosDoMotorista(driverId: m.id, api: _api, depois: _recarregar),
                ],
              ),
              _Bloco(
                titulo: 'Categoria do veículo',
                filhos: [
                  DropdownButtonFormField<String>(
                    isExpanded: true,
                    initialValue: _categorias.any((c) => c.codigo == m.categoria) ? m.categoria : null,
                    hint: Text(m.categoria),
                    decoration: const InputDecoration(labelText: 'Recebe chamados de'),
                    items: [for (final c in _categorias) DropdownMenuItem(value: c.codigo, child: Text(c.nome))],
                    onChanged: (v) async {
                      if (v == null) return;
                      final ok = await tentar(context, () => _api.categoriaDoVeiculo(m.id, v), sucesso: 'Categoria alterada.');
                      if (ok) _recarregar();
                    },
                  ),
                ],
              ),
              _Financeiro(d: d, api: _api, depois: _recarregar),
              _Carteira(d: d, api: _api, depois: _recarregar),
              const SizedBox(height: Spacing.md),
              Wrap(
                spacing: Spacing.sm,
                runSpacing: Spacing.sm,
                children: [
                  if (m.status != 'APPROVED')
                    FilledButton.icon(
                      icon: const Icon(Icons.verified),
                      label: Text(m.status == 'PENDING' ? 'Aprovar' : 'Reativar'),
                      onPressed: () => _mudarStatus(
                        d,
                        'APPROVED',
                        m.status == 'PENDING' ? 'Aprovar' : 'Reativar',
                        'Confirme que conferiu os documentos originais e o veículo.',
                      ),
                    ),
                  if (m.status == 'PENDING')
                    OutlinedButton(
                      onPressed: () => _mudarStatus(d, 'REJECTED', 'Recusar cadastro', 'O motorista vê o motivo no aplicativo.'),
                      child: const Text('Recusar cadastro'),
                    ),
                  if (m.status == 'APPROVED')
                    OutlinedButton(
                      onPressed: () => _mudarStatus(d, 'SUSPENDED', 'Suspender', 'Ele fica sem receber corridas até ser reativado.'),
                      child: const Text('Suspender'),
                    ),
                  if (m.status != 'BLOCKED')
                    OutlinedButton(
                      style: OutlinedButton.styleFrom(foregroundColor: AppColors.danger),
                      onPressed: () => _mudarStatus(d, 'BLOCKED', 'Bloquear', 'Bloqueio por falta grave. Ele não recebe corridas.'),
                      child: const Text('Bloquear'),
                    ),
                  OutlinedButton.icon(
                    icon: const Icon(Icons.picture_as_pdf_outlined),
                    label: const Text('Relatório em PDF'),
                    onPressed: () => abrirRelatorioPdf(context, driverId: m.id, nomeMotorista: m.nome),
                  ),
                  FilledButton.icon(
                    style: FilledButton.styleFrom(backgroundColor: AppColors.danger),
                    icon: const Icon(Icons.delete_forever),
                    label: const Text('Excluir motorista'),
                    onPressed: () => _excluir(d),
                  ),
                ],
              ),
              const SizedBox(height: Spacing.xl),
            ],
          );
        },
      ),
    );
  }
}

/// Aviso em faixa laranja clara (falta foto, motivo da recusa).
class _AvisoLaranja extends StatelessWidget {
  const _AvisoLaranja(this.texto);

  final String texto;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.only(top: Spacing.sm),
      padding: const EdgeInsets.all(Spacing.sm),
      decoration: BoxDecoration(color: AppColors.warningSoft, borderRadius: BorderRadius.circular(Radii.sm)),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Icon(Icons.info_outline, color: AppColors.warning, size: 18),
          const SizedBox(width: Spacing.sm),
          Expanded(child: Text(texto, style: AppText.caption.copyWith(color: const Color(0xFF9A4A06)))),
        ],
      ),
    );
  }
}

class _Bloco extends StatelessWidget {
  const _Bloco({required this.titulo, required this.filhos});

  final String titulo;
  final List<Widget> filhos;

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(bottom: Spacing.md),
      padding: const EdgeInsets.all(Spacing.md),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(Radii.md),
        boxShadow: AppColors.sombra,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [Text(titulo, style: AppText.heading), const SizedBox(height: Spacing.sm), ...filhos],
      ),
    );
  }
}

class _Documento extends StatelessWidget {
  const _Documento({required this.doc, required this.api, required this.depois, this.temAprovado = false});

  final DocumentoFoto doc;
  final PainelApi api;
  final VoidCallback depois;

  /// Ja existe um aprovado deste tipo: o enviado agora e uma troca.
  final bool temAprovado;

  @override
  Widget build(BuildContext context) {
    final cor = switch (doc.status) {
      'APPROVED' => AppColors.success,
      'REJECTED' => AppColors.danger,
      _ => AppColors.warning,
    };
    final rotulo = switch (doc.status) {
      'APPROVED' => 'Aprovado',
      'REJECTED' when temAprovado => 'Troca recusada (o aprovado continua valendo)',
      'REJECTED' => 'Rejeitado',
      _ when temAprovado => 'Troca para conferir (o aprovado continua valendo até você aprovar)',
      _ => 'Para conferir',
    };
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: Spacing.sm),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (doc.url != null) FotoDoServidor(caminho: doc.url!, largura: 96, altura: 72) else const SizedBox(width: 96, height: 72),
          const SizedBox(width: Spacing.md),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(doc.nome, style: AppText.bodyStrong),
                Text(rotulo, style: AppText.caption.copyWith(color: cor)),
                if (doc.motivo != null) Text(doc.motivo!, style: AppText.caption.copyWith(color: AppColors.textMuted)),
                if (doc.status == 'PENDING')
                  Wrap(
                    children: [
                      TextButton(
                        onPressed: () async {
                          final ok = await tentar(context, () => api.avaliarDocumento(doc.id, true, null), sucesso: 'Documento aprovado.');
                          if (ok) depois();
                        },
                        child: const Text('Aprovar'),
                      ),
                      TextButton(
                        onPressed: () async {
                          final motivo = await pedirTexto(
                            context,
                            titulo: 'Rejeitar ${doc.nome}',
                            rotulo: 'Justificativa',
                            explicacao: 'O motorista vê o motivo e manda outra foto.',
                            confirmar: 'Rejeitar',
                          );
                          if (motivo == null || !context.mounted) return;
                          final ok = await tentar(context, () => api.avaliarDocumento(doc.id, false, motivo), sucesso: 'Documento rejeitado.');
                          if (ok) depois();
                        },
                        child: const Text('Rejeitar', style: TextStyle(color: AppColors.danger)),
                      ),
                    ],
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Modelo financeiro: comissao padrao, % proprio, taxa fixa ou mensalidade.
class _Financeiro extends StatefulWidget {
  const _Financeiro({required this.d, required this.api, required this.depois});

  final MotoristaDetalhe d;
  final PainelApi api;
  final VoidCallback depois;

  @override
  State<_Financeiro> createState() => _FinanceiroState();
}

class _FinanceiroState extends State<_Financeiro> {
  late String _modelo = widget.d.modelo;
  late final _percentual = TextEditingController(
    text: widget.d.modelo == 'PERCENTUAL' ? widget.d.comissaoPercent?.toStringAsFixed(1).replaceAll('.', ',') ?? '' : '',
  );
  late final _valor = ControleDeDinheiro(switch (widget.d.modelo) {
    'TAXA_FIXA' => widget.d.taxaFixaCents ?? 0,
    'MENSALIDADE' => widget.d.mensalidadeCents ?? 0,
    _ => 0,
  });
  bool _salvando = false;

  @override
  void dispose() {
    _percentual.dispose();
    _valor.dispose();
    super.dispose();
  }

  Future<void> _salvar() async {
    final dados = <String, dynamic>{'financeModel': _modelo};
    if (_modelo == 'PERCENTUAL') {
      final v = double.tryParse(_percentual.text.replaceAll(',', '.'));
      if (v == null || v < 0 || v > 100) {
        avisar(context, 'Comissão de 0 a 100%.', erro: true);
        return;
      }
      dados['commissionPercent'] = v;
    } else if (_modelo != 'PADRAO') {
      final c = _valor.cents;
      if (c <= 0) {
        avisar(context, 'Informe o valor em reais.', erro: true);
        return;
      }
      dados[_modelo == 'TAXA_FIXA' ? 'fixedFeeCents' : 'monthlyFeeCents'] = c;
    }
    setState(() => _salvando = true);
    final ok = await tentar(context, () => widget.api.modeloFinanceiro(widget.d.base.id, dados), sucesso: 'Modelo financeiro salvo.');
    if (!mounted) return;
    setState(() => _salvando = false);
    if (ok) widget.depois();
  }

  @override
  Widget build(BuildContext context) {
    final rotulo = switch (_modelo) {
      'PERCENTUAL' => 'Comissão deste motorista (%)',
      'TAXA_FIXA' => 'Taxa fixa por corrida (R\$)',
      'MENSALIDADE' => 'Mensalidade (R\$)',
      _ => '',
    };
    return _Bloco(
      titulo: 'Modelo financeiro',
      filhos: [
        DropdownButtonFormField<String>(
          isExpanded: true,
          initialValue: _modelo,
          decoration: const InputDecoration(labelText: 'Como ele paga a plataforma'),
          items: const [
            DropdownMenuItem(value: 'PADRAO', child: Text('Comissão da categoria (padrão)')),
            DropdownMenuItem(value: 'PERCENTUAL', child: Text('Comissão própria (%)')),
            DropdownMenuItem(value: 'TAXA_FIXA', child: Text('Taxa fixa por corrida')),
            DropdownMenuItem(value: 'MENSALIDADE', child: Text('Mensalidade (sem comissão)')),
          ],
          onChanged: (v) => setState(() {
            _modelo = v ?? 'PADRAO';
            _percentual.clear();
            _valor.clear();
          }),
        ),
        if (_modelo != 'PADRAO') ...[
          const SizedBox(height: Spacing.sm),
          if (_modelo == 'PERCENTUAL')
            TextField(
              controller: _percentual,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              style: AppText.body,
              decoration: InputDecoration(labelText: rotulo),
            )
          else
            CampoDinheiro(controller: _valor, rotulo: rotulo),
        ],
        if (_modelo == 'MENSALIDADE')
          Padding(
            padding: const EdgeInsets.only(top: Spacing.xs),
            child: Text(
              widget.d.mensalidadePagaAte == null
                  ? 'A primeira mensalidade é descontada da carteira logo depois de salvar.'
                  : 'Paga até ${dataHora(widget.d.mensalidadePagaAte)}. A próxima é descontada da carteira no vencimento.',
              style: AppText.caption.copyWith(color: AppColors.textMuted),
            ),
          ),
        const SizedBox(height: Spacing.sm),
        FilledButton(onPressed: _salvando ? null : _salvar, child: Text(_salvando ? 'Salvando...' : 'Salvar modelo')),
      ],
    );
  }
}

class _Carteira extends StatelessWidget {
  const _Carteira({required this.d, required this.api, required this.depois});

  final MotoristaDetalhe d;
  final PainelApi api;
  final VoidCallback depois;

  @override
  Widget build(BuildContext context) {
    return _Bloco(
      titulo: 'Carteira pré-paga',
      filhos: [
        Text(reais(d.saldoCents), style: AppText.metric.copyWith(color: d.saldoCents <= 0 ? AppColors.danger : AppColors.text)),
        const SizedBox(height: Spacing.sm),
        FilledButton.tonalIcon(
          icon: const Icon(Icons.account_balance_wallet_outlined),
          label: const Text('Recarga e extrato'),
          onPressed: () async {
            await Navigator.of(context).push(MaterialPageRoute<void>(
              builder: (_) => CarteiraMotoristaTela(driverId: d.base.id, nome: d.base.nome),
            ));
            depois();
          },
        ),
      ],
    );
  }
}

const _prazoPadraoDias = 7;

/// Dias de prazo digitados; null se nao for um numero de 1 a 60.
int? diasDePrazo(String texto) {
  final n = int.tryParse(texto.trim());
  return n != null && n >= 1 && n <= 60 ? n : null;
}

class _PrazoDasFotos extends StatelessWidget {
  const _PrazoDasFotos({required this.d, required this.aoDarPrazo});

  final MotoristaDetalhe d;
  final VoidCallback aoDarPrazo;

  @override
  Widget build(BuildContext context) {
    final prazo = d.prazoDasFotos?.toLocal();
    final data = prazo == null
        ? ''
        : '${prazo.day.toString().padLeft(2, '0')}/${prazo.month.toString().padLeft(2, '0')}/${prazo.year}';
    final faltam = d.fotosQueFaltam.map(nomeDoDocumento).join(', ');
    final (texto, cor) = prazo == null
        ? ('Sem prazo para enviar as fotos.', AppColors.textMuted)
        : d.fotosAtrasadas
            ? ('Prazo vencido em $data: não recebe chamados.', AppColors.danger)
            : ('Prazo para enviar as fotos: $data.', AppColors.text);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: Spacing.sm),
        Text(texto, style: AppText.bodyStrong.copyWith(color: cor)),
        Text('Faltam: $faltam', style: AppText.caption.copyWith(color: AppColors.textMuted)),
        TextButton.icon(
          icon: const Icon(Icons.event_outlined),
          label: Text(prazo == null ? 'Dar um prazo' : 'Dar mais prazo'),
          onPressed: aoDarPrazo,
        ),
      ],
    );
  }
}

/// Aprovacao: o que foi conferido e o prazo para as fotos que faltarem.
class _DialogoAprovar extends StatefulWidget {
  const _DialogoAprovar({required this.titulo, required this.explicacao});

  final String titulo;
  final String explicacao;

  @override
  State<_DialogoAprovar> createState() => _DialogoAprovarState();
}

class _DialogoAprovarState extends State<_DialogoAprovar> {
  final _anotacao = TextEditingController();
  final _dias = TextEditingController(text: '$_prazoPadraoDias');
  String? _erroAnotacao;
  String? _erroDias;

  @override
  void dispose() {
    _anotacao.dispose();
    _dias.dispose();
    super.dispose();
  }

  void _confirmar() {
    final texto = _anotacao.text.trim();
    final dias = diasDePrazo(_dias.text);
    setState(() {
      _erroAnotacao = texto.length < 10 ? 'Descreva o que conferiu (pelo menos 10 letras).' : null;
      _erroDias = dias == null ? 'Digite de 1 a 60 dias.' : null;
    });
    if (_erroAnotacao != null || dias == null) return;
    Navigator.of(context).pop((texto, dias));
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.titulo),
      scrollable: true,
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(widget.explicacao, style: AppText.caption.copyWith(color: AppColors.textMuted)),
          const SizedBox(height: Spacing.md),
          TextField(
            key: const ValueKey('anotacao-da-aprovacao'),
            controller: _anotacao,
            autofocus: true,
            maxLines: 3,
            minLines: 1,
            style: AppText.body,
            decoration: InputDecoration(labelText: 'Anotação da conferência', errorText: _erroAnotacao, errorMaxLines: 2),
          ),
          const SizedBox(height: Spacing.md),
          TextField(
            key: const ValueKey('prazo-das-fotos-dias'),
            controller: _dias,
            keyboardType: TextInputType.number,
            style: AppText.body,
            decoration: InputDecoration(
              labelText: 'Prazo para enviar as fotos (dias)',
              helperText: 'Vale se faltar foto no sistema. Vencido, ele não recebe chamados até enviar.',
              helperMaxLines: 3,
              errorText: _erroDias,
            ),
          ),
        ],
      ),
      actions: [
        TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Voltar')),
        FilledButton(onPressed: _confirmar, child: Text(widget.titulo)),
      ],
    );
  }
}

class _DialogoPrazo extends StatefulWidget {
  const _DialogoPrazo();

  @override
  State<_DialogoPrazo> createState() => _DialogoPrazoState();
}

class _DialogoPrazoState extends State<_DialogoPrazo> {
  final _dias = TextEditingController(text: '$_prazoPadraoDias');
  String? _erro;

  @override
  void dispose() {
    _dias.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Prazo para as fotos'),
      content: TextField(
        key: const ValueKey('novo-prazo-dias'),
        controller: _dias,
        autofocus: true,
        keyboardType: TextInputType.number,
        style: AppText.body,
        decoration: InputDecoration(labelText: 'Quantos dias a partir de hoje', errorText: _erro),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Voltar')),
        FilledButton(
          onPressed: () {
            final dias = diasDePrazo(_dias.text);
            if (dias == null) {
              setState(() => _erro = 'Digite de 1 a 60 dias.');
              return;
            }
            Navigator.of(context).pop(dias);
          },
          child: const Text('Salvar prazo'),
        ),
      ],
    );
  }
}
