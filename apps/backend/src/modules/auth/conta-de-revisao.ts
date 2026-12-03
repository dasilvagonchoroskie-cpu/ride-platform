import { DriverStatus, UserRole } from '@prisma/client';
import type { PrismaService } from '../../database/prisma.service';

/** Saldo de mentira: a carteira pre-paga nao pode travar o revisor. */
const SALDO_DE_TESTE_CENTS = 100_000;
/** Marca dos documentos de mentira (tem letras: nao existe CPF nem CNH assim). */
const MARCA = 'REV';

/**
 * Deixa a conta de revisao da loja pronta para uso, sem ninguem digitar
 * documento de pessoa nenhuma: o passageiro pula o cadastro (que pede CPF) e
 * quem abre o app do motorista ja entra aprovado, com um carro de teste.
 *
 * So age em conta marcada como revisao (OTP_CONTAS_REVISAO + entrada por
 * codigo). Essas contas sao de teste: nunca se misturam com gente de verdade.
 * Se o revisor excluir a conta, a proxima entrada monta tudo de novo.
 */
export async function prepararContaDeRevisao(prisma: PrismaService, userId: string, app: UserRole): Promise<void> {
  const user = await prisma.user.findUnique({
    where: { id: userId },
    select: { name: true, metadata: true, driver: { select: { id: true, cpf: true } } },
  });
  const meta = (user?.metadata ?? {}) as Record<string, unknown>;
  if (!user || meta.revisao !== true) return;

  if (app === UserRole.PASSENGER) {
    if (meta.cadastroCompleto === true) return;
    const semNome = /^(Passageiro|Motorista)( \d{4})?$/.test(user.name);
    await prisma.user.update({
      where: { id: userId },
      data: {
        ...(semNome ? { name: 'Revisor Google' } : {}),
        metadata: { ...meta, cadastroCompleto: true } as never,
      },
    });
    return;
  }

  if (user.driver) {
    // So repoe o saldo do motorista que esta funcao criou; nunca mexe na
    // carteira de um cadastro feito por outro caminho.
    if (user.driver.cpf.startsWith(MARCA)) {
      await prisma.wallet.upsert({
        where: { driverId: user.driver.id },
        update: { balanceCents: SALDO_DE_TESTE_CENTS },
        create: { driverId: user.driver.id, balanceCents: SALDO_DE_TESTE_CENTS },
      });
    }
    return;
  }

  const letras = userId.replace(/-/g, '').toUpperCase();
  await prisma.$transaction(async (tx) => {
    await tx.user.update({ where: { id: userId }, data: { name: 'Motorista Google' } });
    const motorista = await tx.driver.create({
      data: {
        userId,
        status: DriverStatus.APPROVED,
        approvedAt: new Date(),
        cpf: `${MARCA}${letras.slice(0, 8)}`,
        birthDate: new Date('1990-01-01'),
        cnhNumber: `${MARCA}${letras.slice(0, 12)}`,
        cnhCategory: 'AB',
        cnhExpiresAt: new Date('2099-12-31'),
      },
    });
    await tx.wallet.create({ data: { driverId: motorista.id, balanceCents: SALDO_DE_TESTE_CENTS } });
    await tx.vehicle.create({
      data: {
        driverId: motorista.id,
        plate: `${MARCA}-${letras.slice(0, 4)}`,
        brand: 'Teste',
        model: 'Revisao',
        year: 2024,
        color: 'Branco',
        category: 'CARRO',
      },
    });
  });
}
