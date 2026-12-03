/** Textos do historico das filiais, em portugues de quem usa a Central. */

const reais = (c: unknown) => `R$ ${(Number(c ?? 0) / 100).toFixed(2).replace('.', ',')}`;

const DO_PRECO: Array<[string, string, (v: unknown) => string]> = [
  ['baseFareCents', 'bandeirada', reais],
  ['perKmCents', 'km', reais],
  ['perMinuteCents', 'minuto de viagem', reais],
  ['waitingPerMinuteCents', 'minuto parado', reais],
  ['minFareCents', 'mínimo', reais],
  ['cancellationFeeCents', 'taxa de cancelamento', reais],
  ['freeDistanceMeters', 'metros inclusos', (v) => `${v} m`],
  ['freeWaitingSeconds', 'espera inclusa', (v) => `${Math.round(Number(v) / 60)} min`],
  ['startHour', 'começa às', (v) => `${v}h`],
  ['commissionPercent', 'comissão', (v) => `${v}%`],
];

type Vigente = { ativa?: boolean; multiplicador?: number; diurna?: Record<string, unknown>; noturna?: Record<string, unknown> };

export function mudancasDePreco(antes: Vigente | null | undefined, depois: Vigente | null | undefined): string[] {
  const linhas: string[] = [];
  for (const [bandeira, rotulo] of [['diurna', 'dia'], ['noturna', 'noite']] as const) {
    for (const [campo, nome, fmt] of DO_PRECO) {
      const a = antes?.[bandeira]?.[campo];
      const d = depois?.[bandeira]?.[campo];
      if (a !== undefined && d !== undefined && Number(a) !== Number(d)) linhas.push(`${nome} (${rotulo}): ${fmt(a)} → ${fmt(d)}`);
    }
  }
  if (antes?.multiplicador !== undefined && depois?.multiplicador !== undefined && antes.multiplicador !== depois.multiplicador) {
    linhas.push(`multiplicador: ${antes.multiplicador} → ${depois.multiplicador}`);
  }
  if (antes?.ativa !== undefined && depois?.ativa !== undefined && antes.ativa !== depois.ativa) {
    linhas.push(depois.ativa ? 'categoria ligada' : 'categoria desligada');
  }
  return linhas;
}

export const CAMPOS_DA_CIDADE: Record<string, [string, (v: unknown) => string]> = {
  nome: ['Nome', (v) => String(v)],
  uf: ['UF', (v) => String(v)],
  latitude: ['Centro (latitude)', (v) => String(v)],
  longitude: ['Centro (longitude)', (v) => String(v)],
  raioKm: ['Raio atendido', (v) => `${v} km`],
  ativa: ['Cidade', (v) => (v ? 'ligada' : 'desligada')],
  whatsapp: ['WhatsApp', (v) => (v ? String(v) : 'o geral')],
  fonteBusca: ['Busca de endereço', (v) => String(v)],
  exigirCodigoEmbarque: ['Código de embarque', (v) => (v === false ? 'desligado' : 'ligado')],
  distanciaMaximaKm: ['Distância de chamada', (v) => `${v ?? 10} km`],
};

export function mudancasDaCidade(antes: Record<string, unknown>, depois: Record<string, unknown>): string[] {
  return Object.keys(depois)
    .filter((c) => CAMPOS_DA_CIDADE[c])
    .map((c) => `${CAMPOS_DA_CIDADE[c][0]}: ${CAMPOS_DA_CIDADE[c][1](antes[c])} → ${CAMPOS_DA_CIDADE[c][1](depois[c])}`);
}

/** Igualdade que ignora a ordem das chaves (o jsonb do banco reordena). */
export function igual(a: unknown, b: unknown): boolean {
  const canonico = (v: unknown): string => {
    if (Array.isArray(v)) return `[${v.map(canonico).join(',')}]`;
    if (v && typeof v === 'object') {
      const o = v as Record<string, unknown>;
      return `{${Object.keys(o)
        .filter((k) => o[k] !== undefined && k !== 'em')
        .sort()
        .map((k) => `${k}:${canonico(o[k])}`)
        .join(',')}}`;
    }
    return JSON.stringify(v ?? null);
  };
  return canonico(a) === canonico(b);
}
