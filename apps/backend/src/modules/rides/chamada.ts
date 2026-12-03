/**
 * Regras da chamada (Evandro, 27/11/2026):
 * - um motorista por vez: o disponivel mais perto, tocando 30 segundos;
 * - distancia maxima para chamar, definida por cidade na Central;
 * - motorista com corrida aberta, ou com outro chamado tocando, nao recebe;
 * - quem deixa o tempo acabar nao e punido; quem toca em recusar fica 5
 *   minutos sem receber chamados;
 * - pedido novo do mesmo passageiro: primeiro quem nao deixou vencer ha pouco;
 *   se nao houver outro, chama o mesmo.
 */
import { OfferStatus } from '@prisma/client';

export const SEGUNDOS_PARA_RESPONDER = 30;
export const MINUTOS_DE_PAUSA_DA_RECUSA = 5;
export const MINUTOS_PARA_TENTAR_OUTRO = 5;
/** Sem o campo na cidade (ou fora de todas): o mesmo maximo de antes. */
export const DISTANCIA_PADRAO_KM = 10;
export const DISTANCIA_MINIMA_KM = 0.3;
export const DISTANCIA_MAXIMA_KM = 50;

/** Marca no historico: pedido feito pelo app, uma chamada por pedido. */
export const MARCA_UMA_CHAMADA = 'Pedido pelo aplicativo: uma chamada por pedido.';
/** Motivo gravado quando o motorista chamado nao aceita (os apps reconhecem "nao aceitou"). */
export const MOTIVO_NAO_ACEITOU = 'O motorista chamado nao aceitou.';

/** Distancia maxima para chamar nesta cidade, em metros. */
export function distanciaDaChamadaM(praca: { distanciaMaximaKm?: number } | null): number {
  const km = praca?.distanciaMaximaKm ?? DISTANCIA_PADRAO_KM;
  return Math.round(Math.min(Math.max(km, DISTANCIA_MINIMA_KM), DISTANCIA_MAXIMA_KM) * 1000);
}

export interface Candidato {
  driverId: string;
  distanceMeters: number;
  /** Online, mas calado ha mais de 2 minutos. */
  semSinal: boolean;
}

export interface OfertaRecente {
  driverId: string;
  status: OfferStatus;
  expiresAt: Date;
  respondedAt: Date | null;
  ride: { passengerId: string };
}

/** Quem fica de fora e quem vai para o fim da fila, pelas ofertas recentes. */
export function separarMotoristas(ofertas: OfertaRecente[], passengerId: string, agora = new Date()) {
  const tocando = new Set<string>();
  const emPausa = new Set<string>();
  const deixouVencer = new Set<string>();
  const inicioDaPausa = agora.getTime() - MINUTOS_DE_PAUSA_DA_RECUSA * 60_000;
  const inicioDaEspera = agora.getTime() - MINUTOS_PARA_TENTAR_OUTRO * 60_000;
  for (const o of ofertas) {
    if (o.status === OfferStatus.PENDING && o.expiresAt > agora) {
      tocando.add(o.driverId);
      continue;
    }
    if (o.status === OfferStatus.DECLINED) {
      if (o.respondedAt && o.respondedAt.getTime() > inicioDaPausa) emPausa.add(o.driverId);
      continue;
    }
    // Venceu sem resposta: continua PENDING, ou foi fechada pelo sistema depois do prazo.
    const venceu =
      o.status === OfferStatus.PENDING ||
      (o.status === OfferStatus.EXPIRED && !!o.respondedAt && o.respondedAt >= o.expiresAt);
    if (venceu && o.ride.passengerId === passengerId && o.expiresAt.getTime() > inicioDaEspera) {
      deixouVencer.add(o.driverId);
    }
  }
  return { tocando, emPausa, deixouVencer };
}

/**
 * A fila da chamada. A ordem: quem nao deixou vencer ha pouco; com sinal;
 * favorito do passageiro; o mais perto.
 */
export function filaDaChamada<T extends Candidato>(
  candidatos: T[],
  { favoritos, deixouVencer }: { favoritos: string[]; deixouVencer: Set<string> },
): T[] {
  const nota = (m: T): number[] => [
    deixouVencer.has(m.driverId) ? 1 : 0,
    m.semSinal ? 1 : 0,
    favoritos.includes(m.driverId) ? 0 : 1,
    m.distanceMeters,
  ];
  return [...candidatos].sort((a, b) => {
    const x = nota(a);
    const y = nota(b);
    for (let i = 0; i < x.length; i++) {
      if (x[i] !== y[i]) return x[i]! - y[i]!;
    }
    return 0;
  });
}
