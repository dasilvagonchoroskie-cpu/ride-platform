import { FORMAS_DO_MOTORISTA, type FormaDoMotorista } from '@ride/shared';

/**
 * O que cada motorista recebe (Evandro, 27/11/2026): ele marca no cadastro e
 * nao e chamado para corrida com uma forma que nao aceita. Quem nunca marcou
 * recebe todas, para os cadastros antigos continuarem sendo chamados.
 */
export function formasDoMotorista(metadata: unknown): FormaDoMotorista[] {
  const lista = (metadata as { formasDePagamento?: unknown } | null | undefined)?.formasDePagamento;
  if (!Array.isArray(lista)) return [...FORMAS_DO_MOTORISTA];
  const validas = FORMAS_DO_MOTORISTA.filter((f) => lista.includes(f));
  return validas.length > 0 ? validas : [...FORMAS_DO_MOTORISTA];
}

/** Forma da corrida no vocabulario do motorista (credito e debito sao "cartao"). */
function formaDaCorrida(tipo: string): FormaDoMotorista | null {
  if (tipo === 'CASH' || tipo === 'PIX') return tipo;
  if (tipo === 'CREDIT_CARD' || tipo === 'DEBIT_CARD') return 'CARD';
  return null;
}

export function recebeEstaForma(metadata: unknown, tipo: string): boolean {
  const forma = formaDaCorrida(tipo);
  return forma === null || formasDoMotorista(metadata).includes(forma);
}

export function nomeDaForma(tipo: string): string {
  const forma = formaDaCorrida(tipo);
  return forma === 'CASH' ? 'dinheiro' : forma === 'PIX' ? 'Pix' : forma === 'CARD' ? 'cartao' : 'esta forma de pagamento';
}
