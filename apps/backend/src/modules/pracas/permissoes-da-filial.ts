import { Prisma } from '@prisma/client';

/**
 * O que a matriz deixa cada filial mudar na cidade dela (Evandro,
 * 27/11/2026). Filial nova: tudo desligado. So a matriz liga e desliga.
 * Guardado em settings: sem mudar o banco.
 */
export const CHAVE_PERMISSOES = 'filiais.permissoes';

export const CHAVES_DA_FILIAL = ['precos', 'distancia', 'codigoEmbarque'] as const;
export type ChaveDaFilial = (typeof CHAVES_DA_FILIAL)[number];
export type PermissoesDaFilial = Record<ChaveDaFilial, boolean>;

export const NOME_DA_CHAVE: Record<ChaveDaFilial, string> = {
  precos: 'Preços',
  distancia: 'Distância de chamada',
  codigoEmbarque: 'Código de embarque',
};

type Db = Pick<Prisma.TransactionClient, 'setting'>;

export const semPermissoes = (): PermissoesDaFilial => ({ precos: false, distancia: false, codigoEmbarque: false });

/** So o valor `true` liga: qualquer coisa estranha no banco fica desligada. */
export function lerPermissoesDe(valor: unknown): Record<string, PermissoesDaFilial> {
  const saida: Record<string, PermissoesDaFilial> = {};
  if (!valor || typeof valor !== 'object' || Array.isArray(valor)) return saida;
  for (const [praca, v] of Object.entries(valor as Record<string, unknown>)) {
    const o = (v && typeof v === 'object' ? v : {}) as Record<string, unknown>;
    saida[praca] = { precos: o.precos === true, distancia: o.distancia === true, codigoEmbarque: o.codigoEmbarque === true };
  }
  return saida;
}

export async function lerPermissoes(db: Db): Promise<Record<string, PermissoesDaFilial>> {
  const s = await db.setting.findUnique({ where: { key: CHAVE_PERMISSOES } });
  return lerPermissoesDe(s?.value);
}

export async function gravarPermissoes(db: Db, praca: string, p: PermissoesDaFilial, quem?: string): Promise<void> {
  const todas = await lerPermissoes(db);
  todas[praca] = p;
  await db.setting.upsert({
    where: { key: CHAVE_PERMISSOES },
    update: { value: todas as never, updatedBy: quem },
    create: { key: CHAVE_PERMISSOES, value: todas as never, updatedBy: quem, description: 'O que cada filial pode mudar' },
  });
}
