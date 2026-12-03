/**
 * Motorista aprovado pela Central sem as fotos no sistema (Evandro,
 * 27/11/2026): tem um prazo para enviar pelo aplicativo. Vencido o prazo,
 * nao fica online nem recebe corrida ate enviar.
 */

/** Registro de quem a Central aprovou sem todas as fotos no sistema. */
export const APROVACAO_PRESENCIAL = 'DRIVER_APPROVED_PRESENTIAL';
export const PRAZO_PADRAO_DAS_FOTOS_DIAS = 7;

/** As fotos que o aplicativo do motorista pede (a mesma lista da tela dele). */
export const FOTOS_DO_APLICATIVO = ['PROFILE_PHOTO', 'CNH_FRONT', 'CRLV', 'VEHICLE_FRONT', 'CRIMINAL_RECORD'] as const;

const NOME: Record<string, string> = {
  PROFILE_PHOTO: 'foto de perfil',
  CNH_FRONT: 'CNH',
  CRLV: 'CRLV',
  VEHICLE_FRONT: 'foto do carro',
  CRIMINAL_RECORD: 'antecedentes criminais',
};

type Foto = { type: string; status: string; uploadedAt: Date | null };

/** `fotos` da mais nova para a mais antiga. Falta: nunca enviada ou recusada. */
export function fotosQueFaltam(fotos: Foto[]): string[] {
  return FOTOS_DO_APLICATIVO.filter((tipo) => {
    const enviadas = fotos.filter((f) => f.type === tipo && f.uploadedAt);
    if (enviadas.some((f) => f.status === 'APPROVED')) return false;
    return !enviadas[0] || enviadas[0].status === 'REJECTED';
  });
}

export function prazoDoRegistro(after: unknown): Date | null {
  const valor = (after as { prazoDasFotos?: unknown } | null | undefined)?.prazoDasFotos;
  if (typeof valor !== 'string') return null;
  const data = new Date(valor);
  return Number.isNaN(data.getTime()) ? null : data;
}

export function novoPrazo(dias: number = PRAZO_PADRAO_DAS_FOTOS_DIAS, agora = new Date()): Date {
  return new Date(agora.getTime() + dias * 86_400_000);
}

export const dataCurta = (data: Date) => data.toLocaleDateString('pt-BR', { timeZone: 'America/Sao_Paulo' });

export type SituacaoDasFotos = { prazo: Date; faltam: string[]; atrasado: boolean };

export function avisoDeAtraso({ prazo, faltam }: SituacaoDasFotos): string {
  const lista = faltam.map((t) => NOME[t] ?? t).join(', ');
  return `O prazo para enviar as fotos terminou em ${dataCurta(prazo)}. Envie em Perfil e documentos: ${lista}.`;
}

/** So aparece no resultado quem tem prazo (aprovado antes da regra nao tem). */
export async function situacaoDasFotos(
  // eslint-disable-next-line @typescript-eslint/no-explicit-any
  prisma: { auditLog: any; driverDocument: any },
  driverIds: string[],
  agora = new Date(),
): Promise<Map<string, SituacaoDasFotos>> {
  const resultado = new Map<string, SituacaoDasFotos>();
  if (driverIds.length === 0) return resultado;
  const registros: Array<{ entityId: string; after: unknown }> = await prisma.auditLog.findMany({
    where: { entity: 'Driver', action: APROVACAO_PRESENCIAL, entityId: { in: driverIds } },
    orderBy: { createdAt: 'desc' },
    select: { entityId: true, after: true },
  });
  // Vale a aprovacao mais recente de cada um.
  const vistos = new Set<string>();
  const prazos = new Map<string, Date>();
  for (const r of registros) {
    if (vistos.has(r.entityId)) continue;
    vistos.add(r.entityId);
    const prazo = prazoDoRegistro(r.after);
    if (prazo) prazos.set(r.entityId, prazo);
  }
  if (prazos.size === 0) return resultado;
  const fotos: Array<Foto & { driverId: string }> = await prisma.driverDocument.findMany({
    where: { driverId: { in: [...prazos.keys()] } },
    orderBy: { createdAt: 'desc' },
    select: { driverId: true, type: true, status: true, uploadedAt: true },
  });
  for (const [driverId, prazo] of prazos) {
    const faltam = fotosQueFaltam(fotos.filter((f) => f.driverId === driverId));
    resultado.set(driverId, { prazo, faltam, atrasado: faltam.length > 0 && prazo < agora });
  }
  return resultado;
}

/** O que os aplicativos recebem. */
export function resumoDasFotos(s: SituacaoDasFotos | undefined) {
  return {
    prazoDasFotos: s && s.faltam.length > 0 ? s.prazo.toISOString() : null,
    fotosQueFaltam: s?.faltam ?? [],
    fotosAtrasadas: s?.atrasado ?? false,
  };
}
