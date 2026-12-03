import { UserRole } from '@prisma/client';
import { prepararContaDeRevisao } from './conta-de-revisao';

const ID = 'abcdef12-3456-7890-abcd-ef1234567890';

function montar(conta: { name?: string; metadata?: unknown; driver?: { id: string; cpf: string } | null } = {}) {
  const user = {
    name: conta.name ?? 'Passageiro',
    metadata: conta.metadata === undefined ? { teste: true, revisao: true } : conta.metadata,
    driver: conta.driver ?? null,
  };
  const prisma = {
    user: { findUnique: jest.fn(async () => user), update: jest.fn(async (_: unknown) => user) },
    driver: { create: jest.fn(async (_: { data: Record<string, unknown> }) => ({ id: 'd1' })) },
    wallet: { create: jest.fn(async (_: unknown) => ({})), upsert: jest.fn(async (_: unknown) => ({})) },
    vehicle: { create: jest.fn(async (_: { data: Record<string, unknown> }) => ({})) },
    $transaction: jest.fn(async (fn: (tx: unknown) => Promise<unknown>): Promise<unknown> => fn(prisma)),
  };
  const preparar = (app: UserRole) => prepararContaDeRevisao(prisma as never, ID, app);
  return { prisma, preparar };
}

describe('Conta de revisao da loja: pronta para usar', () => {
  it('conta que nao e de revisao: nao mexe em nada', async () => {
    for (const metadata of [null, {}, { teste: true }]) {
      const { prisma, preparar } = montar({ metadata });
      await preparar(UserRole.PASSENGER);
      await preparar(UserRole.DRIVER);
      expect(prisma.user.update).not.toHaveBeenCalled();
      expect(prisma.driver.create).not.toHaveBeenCalled();
    }
  });

  it('passageiro: pula o cadastro (sem CPF) e ganha um nome', async () => {
    const { prisma, preparar } = montar();
    await preparar(UserRole.PASSENGER);
    expect(prisma.user.update).toHaveBeenCalledWith({
      where: { id: ID },
      data: { name: 'Revisor Google', metadata: { teste: true, revisao: true, cadastroCompleto: true } },
    });
    expect(prisma.driver.create).not.toHaveBeenCalled();
  });

  it('passageiro ja pronto: nao grava de novo', async () => {
    const { prisma, preparar } = montar({ metadata: { teste: true, revisao: true, cadastroCompleto: true } });
    await preparar(UserRole.PASSENGER);
    expect(prisma.user.update).not.toHaveBeenCalled();
  });

  it('motorista: entra aprovado, com carro e saldo, sem documento de ninguem', async () => {
    const { prisma, preparar } = montar({ name: 'Motorista' });
    await preparar(UserRole.DRIVER);
    const d = prisma.driver.create.mock.calls[0]![0].data;
    expect(d).toMatchObject({ userId: ID, status: 'APPROVED', cpf: 'REVABCDEF12', cnhNumber: 'REVABCDEF123456' });
    expect(String(d.cpf)).toHaveLength(11);
    expect(String(d.cpf)).not.toMatch(/^\d+$/);
    expect(prisma.wallet.create).toHaveBeenCalledWith({ data: { driverId: 'd1', balanceCents: 100_000 } });
    const carro = prisma.vehicle.create.mock.calls[0]![0].data;
    expect(carro).toMatchObject({ driverId: 'd1', category: 'CARRO', plate: 'REV-ABCD' });
    expect(String(carro.plate).length).toBeLessThanOrEqual(8);
    expect(prisma.$transaction).toHaveBeenCalled();
  });

  it('motorista de revisao ja criado: so repoe o saldo', async () => {
    const { prisma, preparar } = montar({ driver: { id: 'd9', cpf: 'REVABCDEF12' } });
    await preparar(UserRole.DRIVER);
    expect(prisma.driver.create).not.toHaveBeenCalled();
    expect(prisma.wallet.upsert).toHaveBeenCalled();
  });

  it('cadastro de motorista feito por outro caminho: carteira intocada', async () => {
    const { prisma, preparar } = montar({ driver: { id: 'd9', cpf: '00000000000' } });
    await preparar(UserRole.DRIVER);
    expect(prisma.wallet.upsert).not.toHaveBeenCalled();
    expect(prisma.driver.create).not.toHaveBeenCalled();
  });
});
