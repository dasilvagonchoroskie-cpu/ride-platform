import { OtpPurpose, UserRole } from '@ride/shared';
import { AuthService } from './auth.service';
import { OtpService } from './otp.service';

/**
 * Conta de revisao da loja: quem entra por ela fica separado de tudo que e de
 * verdade. Valores ficticios, so deste teste.
 */
const LISTA = { 'revisor@exemplo.com': '424242' };

function montar(opcoes: { lista?: Record<string, string>; metadata?: unknown; role?: string } = {}) {
  const conta = {
    id: 'u1',
    role: opcoes.role ?? UserRole.PASSENGER,
    name: 'Revisor',
    phone: '+5564999990000',
    email: 'revisor@exemplo.com',
    status: 'ACTIVE',
    metadata: opcoes.metadata ?? null,
    driver: null,
  };
  const update = jest.fn(async (a: { data: { metadata?: unknown; name?: string } }) => {
    if (a.data.metadata) conta.metadata = a.data.metadata;
    return conta;
  });
  const prisma = { user: { findFirst: jest.fn(async () => conta), findUnique: jest.fn(async () => conta), update } };
  const config = { otp: { contasRevisao: opcoes.lista ?? LISTA } };
  const otpReal = new OtpService(prisma as never, config as never, {} as never);
  const otp = {
    verify: jest.fn(async () => undefined),
    modoDeTeste: jest.fn(async () => false),
    entregaReal: jest.fn(() => true),
    ehContaDeRevisao: (e?: string) => otpReal.ehContaDeRevisao(e),
  };
  const tokens = { issueTokens: jest.fn(async () => ({ accessToken: 'a', refreshToken: 'r' })) };
  const auth = new AuthService(prisma as never, tokens as never, otp as never, {} as never, {} as never, {} as never, {} as never);
  (auth as unknown as { paraUsuario: () => unknown }).paraUsuario = () => ({ id: 'u1' });
  const entrar = (email = 'revisor@exemplo.com') =>
    auth.verifyOtp({ email, code: '424242', purpose: OtpPurpose.LOGIN, role: UserRole.PASSENGER });
  const marcas = () => update.mock.calls.map((c) => c[0].data.metadata).filter(Boolean);
  return { entrar, marcas, otpReal };
}

describe('Conta de revisao da loja: separacao', () => {
  it('e-mail da lista: a conta fica marcada como teste e revisao', async () => {
    const { entrar, marcas } = montar();
    await entrar();
    expect(marcas()).toEqual([
      { teste: true, revisao: true },
      { teste: true, revisao: true, cadastroCompleto: true },
    ]);
  });

  it('modo desligado (lista vazia): conta normal, nenhuma marca', async () => {
    const { entrar, marcas } = montar({ lista: {} });
    await entrar();
    expect(marcas()).toEqual([]);
  });

  it('e-mail fora da lista: nenhuma marca', async () => {
    const { entrar, marcas } = montar({ lista: { 'outro@exemplo.com': '111111' } });
    await entrar();
    expect(marcas()).toEqual([]);
  });

  it('conta da Central nunca e marcada', async () => {
    const { entrar, marcas } = montar({ role: 'ADMIN' });
    await entrar();
    expect(marcas()).toEqual([]);
  });

  it('ja marcada: nao grava de novo; preserva o que ja havia', async () => {
    const ja = montar({ metadata: { teste: true, revisao: true, cadastroCompleto: true } });
    await ja.entrar();
    expect(ja.marcas()).toEqual([]);

    const antiga = montar({ metadata: { praca: 'p1' } });
    await antiga.entrar();
    expect(antiga.marcas()[0]).toEqual({ praca: 'p1', teste: true, revisao: true });
  });

  it('a lista ignora maiusculas e espacos', () => {
    const { otpReal } = montar();
    expect(otpReal.ehContaDeRevisao('  Revisor@Exemplo.com ')).toBe(true);
    expect(otpReal.ehContaDeRevisao(undefined)).toBe(false);
  });
});
