import { Prisma } from '@prisma/client';
import type { FareConfig } from '@prisma/client';
import type { ModoCobranca } from './cobranca';

/**
 * Preco combinado no pedido (matriz e filiais, 27/11/2026): "o preco novo
 * vale so para pedidos novos". A corrida guarda a bandeira e o modo de
 * cobranca do instante do pedido; taximetro, fechamento e cancelamento usam
 * esses valores. Guardado no registro de auditoria: sem mudar o banco.
 * Corrida antiga (sem registro) segue a tabela de hoje, como antes.
 */
export const ACAO_TARIFA = 'TARIFA_DO_PEDIDO';

export interface TarifaDoPedido {
  cobranca: ModoCobranca;
  linha: FareConfig;
}

const NUMEROS = [
  'startHour',
  'endHour',
  'baseFareCents',
  'perKmCents',
  'perMinuteCents',
  'waitingPerMinuteCents',
  'freeDistanceMeters',
  'freeWaitingSeconds',
  'minFareCents',
  'cancellationFeeCents',
  'commissionPercent',
] as const;

export async function guardarTarifaDoPedido(
  db: Pick<Prisma.TransactionClient, 'auditLog'>,
  rideId: string,
  linha: FareConfig,
  cobranca: ModoCobranca,
): Promise<void> {
  const valores = Object.fromEntries(NUMEROS.map((c) => [c, Number(linha[c])]));
  await db.auditLog.create({
    data: {
      action: ACAO_TARIFA,
      entity: 'Ride',
      entityId: rideId,
      after: { cobranca, category: linha.category, flag: linha.flag, valores } as never,
    },
  });
}

export async function lerTarifaDoPedido(
  db: Pick<Prisma.TransactionClient, 'auditLog'>,
  rideId: string,
): Promise<TarifaDoPedido | null> {
  const l = await db.auditLog.findFirst({
    where: { entity: 'Ride', entityId: rideId, action: ACAO_TARIFA },
    orderBy: { createdAt: 'desc' },
    select: { after: true },
  });
  const a = (l?.after ?? null) as { cobranca?: unknown; category?: unknown; flag?: unknown; valores?: Record<string, unknown> } | null;
  if (!a?.valores || NUMEROS.some((c) => !Number.isFinite(a.valores![c]))) return null;
  const v = a.valores as Record<(typeof NUMEROS)[number], number>;
  return {
    cobranca: a.cobranca === 'FECHADO' ? 'FECHADO' : 'TAXIMETRO',
    linha: {
      ...v,
      category: String(a.category),
      flag: String(a.flag),
      commissionPercent: new Prisma.Decimal(v.commissionPercent),
    } as unknown as FareConfig,
  };
}
