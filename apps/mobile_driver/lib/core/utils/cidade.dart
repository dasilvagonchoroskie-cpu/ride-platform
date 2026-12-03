/// Compara a cidade da conta ("Goiatuba" ou "Goiatuba - GO", escolhida no app
/// do passageiro) com as cidades de trabalho da Central ("Goiatuba - GO").
String _normalizar(String s) {
  const de = 'áàâãäéèêëíìîïóòôõöúùûüç';
  const para = 'aaaaaeeeeiiiiooooouuuuc';
  final saida = StringBuffer();
  for (final c in s.toLowerCase().split('')) {
    final i = de.indexOf(c);
    saida.write(i >= 0 ? para[i] : c);
  }
  return saida.toString().replaceAll(RegExp(r'[^a-z0-9]+'), ' ').trim();
}

/// Codigo da cidade de trabalho que corresponde a [cidade]; null quando nao
/// ha nenhuma ou quando o nome se repete em mais de um estado.
String? pracaDaCidade(String? cidade, Iterable<({String id, String nome})> pracas) {
  final procurada = _normalizar(cidade ?? '');
  if (procurada.isEmpty) return null;
  for (final p in pracas) {
    if (_normalizar(p.nome) == procurada) return p.id;
  }
  final mesmoNome = [
    for (final p in pracas)
      if (_normalizar(p.nome.split(' - ').first) == procurada) p.id,
  ];
  return mesmoNome.length == 1 ? mesmoNome.single : null;
}
