import { SessoesService } from './sessoes.service';
import { Injectable, Logger } from '@nestjs/common';
import { ERROR_CODES, OtpPurpose, UserRole, UserStatus } from '@ride/shared';
import { PrismaService } from '../../database/prisma.service';
import { BusinessException } from '../../common/errors/business.exception';
import { comparePassword, hashPassword } from '../../common/utils/crypto.util';
import { AuthenticatedUser } from '../../common/decorators/current-user.decorator';
import { TokenService, DeviceContext, IssuedTokens } from './token.service';
import { prepararContaDeRevisao } from './conta-de-revisao';
import { OtpService } from './otp.service';
import { DoisFatoresService, doisFatoresLigado } from './dois-fatores';
import { PracasService } from '../pracas/pracas.service';
import { acharContaComOsMesmosDados, DadosDaPessoa, liberarTelefoneDeContaVazia } from './conta-existente';
import { cidadeAtendida, lerCidades } from '../operacao/operacao.store';
import { AvisosDeSeguranca } from './avisos-de-seguranca';
import { randomToken } from '../../common/utils/crypto.util';
import { encerrarComercios } from '../comercio/comercio.conta';
import { liberarConta, reservarTentativa, senhaCerta } from './limite-de-senha';
import { reconhecerPedinte } from './pedinte-conhecido';
import { origemDoPedido } from './origem-do-pedido';
import { ligacaoGoogle } from './google-token';
import { LEGAL_VERSION, VERSOES_PUBLICADAS } from '../legal/legal-content';

/** Genero informado no cadastro do passageiro. */
export type Genero = 'FEMININO' | 'MASCULINO' | 'OUTRO' | 'NAO_INFORMAR';

/** Campos extras do usuario guardados em `users.metadata` (sem mudar o banco). */
interface MetaUsuario {
  genero?: Genero;
  cidade?: string;
  /** Endereco da pessoa (rua, numero, bairro), mudado em Meus dados. */
  endereco?: string;
  cadastroCompleto?: boolean;
  cadastroConcluidoEm?: string;
  /** Conta do teste automatico (corridas so entre contas de teste). */
  teste?: boolean;
  [k: string]: unknown;
}

/** R2: depois de trocar o e-mail, o telefone so muda 48 h depois. */
export const ESPERA_TELEFONE_DEPOIS_DO_EMAIL_MS = 48 * 3600 * 1000;

/** Conta criada pelo e-mail ainda sem telefone (o campo e obrigatorio e unico). */
const PREFIXO_PROVISORIO = 'pend-';

function telefoneProvisorio(): string {
  return `${PREFIXO_PROVISORIO}${Date.now().toString(36)}${Math.random().toString(36).slice(2, 6)}`;
}

function telefonePendente(phone: string | null | undefined): boolean {
  return !phone || phone.startsWith(PREFIXO_PROVISORIO);
}

/** Nunca diz qual e o e-mail da outra conta. */
const CPF_JA_CADASTRADO =
  'Este CPF já tem cadastro. Se for você, entre com o mesmo e-mail. Não lembra? Fale com a Central.';

function metaDe(user: { metadata?: unknown }): MetaUsuario {
  const m = user.metadata;
  return m && typeof m === 'object' && !Array.isArray(m) ? { ...(m as MetaUsuario) } : {};
}

/** Erro de unicidade do Prisma (dois cadastros ao mesmo tempo com o mesmo CPF/e-mail). */
function campoDuplicado(e: unknown): string | null {
  const x = e as { code?: string; meta?: { target?: unknown } } | null;
  if (x?.code !== 'P2002') return null;
  const alvo = x.meta?.target;
  return Array.isArray(alvo) ? alvo.join(',') : String(alvo ?? '');
}

export interface AuthResult extends IssuedTokens {
  user: {
    id: string;
    role: UserRole;
    name: string;
    phone: string;
    email: string | null;
    avatarUrl: string | null;
    status: UserStatus;
    driverId: string | null;
    driverStatus: string | null;
    isOnline: boolean | null;
    /** Falso enquanto a pessoa nao tocou em "Aceito os Termos" no app. */
    termsAccepted: boolean;
    termsVersion: string | null;
    /** Aceitou uma versao anterior: o app pede o aceite de novo. */
    termosDesatualizados: boolean;
    /** Cadastro do passageiro (nome, e-mail, genero, CPF, senha e cidade) ja feito. */
    cadastroCompleto: boolean;
    cpf: string | null;
    genero: Genero | null;
    cidade: string | null;
    endereco: string | null;
    /** Se ja existe senha (para entrar pelo e-mail). Nunca devolve a senha. */
    temSenha: boolean;
    /** A conta entra com o Google (no cadastro a senha vira opcional). */
    entraComGoogle: boolean;
    /** Entrou pelo e-mail e ainda nao informou o telefone. */
    telefonePendente: boolean;
    trocarSenha: boolean;
    doisFatores: boolean;
    /** R5: conta da Central recuperada pelo procedimento excepcional (ligar as duas etapas de novo). */
    refazerDoisFatores: boolean;
    duasEtapasObrigatorias: boolean;
  };
  isNewUser: boolean;
}

/**
 * Central com verificacao em duas etapas ligada (etapa 7): a senha (ou o
 * codigo do e-mail) estava certa, mas os tokens so saem com o codigo do
 * Google Authenticator em POST /auth/2fa/entrar.
 */
export interface DesafioDoisFatores {
  precisa2fa: true;
  desafio: string;
  nome: string;
}

@Injectable()
export class AuthService {
  private readonly logger = new Logger(AuthService.name);

  constructor(
    private readonly prisma: PrismaService,
    private readonly tokens: TokenService,
    private readonly otp: OtpService,
    private readonly doisFatores: DoisFatoresService,
    private readonly pracas: PracasService,
    private readonly sessoes: SessoesService,
    private readonly avisos: AvisosDeSeguranca,
  ) {}

  /** Central com as duas etapas ligadas: devolve o desafio no lugar dos tokens. */
  private segundaEtapa(user: { id: string; role: UserRole; name: string; metadata?: unknown }): DesafioDoisFatores | null {
    if (user.role !== UserRole.ADMIN || !doisFatoresLigado(user.metadata)) return null;
    return { precisa2fa: true, desafio: this.doisFatores.criarDesafio(user.id), nome: user.name };
  }

  /** Segunda etapa: o codigo do Google Authenticator (ou um de recuperacao). */
  async entrarComDoisFatores(desafio: string, codigo: string, device?: DeviceContext): Promise<AuthResult> {
    const { userId, senhaNova, aparelho } = this.doisFatores.lerDadosDoDesafio(desafio);
    const user = await this.prisma.user.findUnique({
      where: { id: userId },
      include: { driver: { select: { id: true, status: true, isOnline: true } } },
    });
    if (!user) throw BusinessException.unauthorized('Credenciais invalidas.', ERROR_CODES.INVALID_CREDENTIALS);
    this.assertUserActive(user.status);
    const ok = await this.doisFatores.conferirEGastar(user.id, (user.metadata ?? {}) as Record<string, unknown>, codigo);
    if (!ok) throw BusinessException.unauthorized('Codigo errado. Digite o codigo que aparece agora no Google Authenticator.', ERROR_CODES.INVALID_CREDENTIALS);
    const meta = { ...metaDe(await this.prisma.user.findUniqueOrThrow({ where: { id: user.id }, select: { metadata: true } })) } as Record<string, unknown>;
    if (senhaNova) {
      // R5: "Esqueci a senha" da Central com duas etapas. So agora, com o
      // codigo do autenticador conferido, a senha nova passa a valer.
      delete meta.senhaProvisoria;
    }
    await this.prisma.user.update({
      where: { id: user.id },
      data: { lastLoginAt: new Date(), ...(senhaNova ? { passwordHash: senhaNova, metadata: meta as never } : {}) },
    });
    let aparelhoDaEntrada: DeviceContext | undefined = device;
    if (senhaNova) {
      this.pracas.esquecerEscopo(user.id);
      const manter = device ? await this.tokens.upsertDevice(user.id, device) : aparelho;
      await this.avisos.avisar(user.id, 'SENHA_RECUPERADA', { exceto: manter });
      await this.sessoes.cortar(user.id, manter);
      if (!device && !manter) aparelhoDaEntrada = { deviceId: `recuperacao-${randomToken(12)}`, platform: 'WEB' as never };
    }
    const issued = await this.tokens.issueTokens(
      { id: user.id, role: user.role, name: user.name, phone: user.phone, email: user.email, driverId: user.driver?.id ?? null },
      aparelhoDaEntrada,
      aparelhoDaEntrada ? null : aparelho,
    );
    return { ...issued, isNewUser: false, user: this.paraUsuario(user) };
  }

  async requestOtp(
    params: { phone?: string; email?: string; purpose: OtpPurpose },
    ip?: string,
    chaveTeste?: string,
    instalacao?: string,
  ) {
    return this.otp.request({ phone: params.phone, email: params.email, purpose: params.purpose }, ip, chaveTeste, instalacao);
  }

  // ------------------------------------------------------------------
  // Usar a conta que a pessoa ja tem (ex.: a de passageiro) no app do
  // motorista: o cadastro recusa com CONTA_EXISTENTE, o app pede um codigo
  // enviado a ESSA conta e, com ele, entra nela e continua o cadastro.
  // ------------------------------------------------------------------

  private async contaParaVincular(userId: string, dados: DadosDaPessoa) {
    const conta = await acharContaComOsMesmosDados(this.prisma, userId, dados);
    if (!conta) throw BusinessException.notFound('Nenhuma outra conta com estes dados.');
    // O codigo vai para o e-mail da conta (sem SMS); sem e-mail, pelo telefone.
    const alvo: { phone?: string; email?: string } = conta.email ? { email: conta.email } : conta.phone && !conta.phone.startsWith('pend-') ? { phone: conta.phone } : {};
    if (!alvo.phone && !alvo.email) throw BusinessException.validation('Essa conta nao tem telefone nem e-mail para receber o codigo.');
    return { conta, alvo };
  }

  async pedirCodigoVinculo(userId: string, dados: DadosDaPessoa, ip?: string, chaveTeste?: string) {
    const { conta, alvo } = await this.contaParaVincular(userId, dados);
    const r = await this.otp.request({ ...alvo, purpose: 'LOGIN' as OtpPurpose }, ip, chaveTeste);
    // Sem SMS, o codigo do telefone vai para o e-mail da conta: diz para onde foi.
    return { ...r, destino: r.destino ?? conta.destino };
  }

  async entrarNaContaVinculada(
    userId: string,
    dados: DadosDaPessoa,
    code: string,
    device?: DeviceContext,
    chaveTeste?: string,
  ): Promise<AuthResult> {
    const { alvo } = await this.contaParaVincular(userId, dados);
    const r = await this.verifyOtp({ ...alvo, code, purpose: 'LOGIN' as OtpPurpose, role: UserRole.DRIVER, device, chaveTeste });
    if ('precisa2fa' in r) throw BusinessException.forbidden('A conta da Central nao se vincula pelo aplicativo.');
    return r;
  }

  /** Canais de entrada que funcionam agora (telefone so com SMS ou em teste). */
  canaisDeLogin() {
    return this.otp.canais();
  }

  /** Login por OTP: cria a conta na primeira entrada (entra pelo telefone, sem senha). */
  async verifyOtp(params: {
    phone?: string;
    email?: string;
    code: string;
    purpose: OtpPurpose;
    role: UserRole;
    device?: DeviceContext;
    chaveTeste?: string;
    ip?: string;
  }): Promise<AuthResult | DesafioDoisFatores> {
    await this.otp.verify({
      ip: params.ip ?? params.device?.ip,
      phone: params.phone,
      email: params.email,
      purpose: params.purpose,
      code: params.code,
    });

    const role = params.role === UserRole.DRIVER ? UserRole.DRIVER : UserRole.PASSENGER;

    // Conferido antes de criar a conta (conta nova ainda nao tem a marca).
    const emTeste = await this.otp.modoDeTeste({ phone: params.phone, email: params.email }, params.chaveTeste);

    const existing = await this.prisma.user.findFirst({
      where: params.phone ? { phone: params.phone } : { email: params.email },
      include: { driver: { select: { id: true, status: true, isOnline: true } } },
    });

    // Enquanto o codigo de teste volta na resposta (sem SMS), o codigo
    // nao prova que a pessoa e dona do telefone. A conta da Central nunca
    // entra por codigo: so por e-mail e senha.
    // Por e-mail com envio de verdade, o codigo prova que a pessoa e dona do
    // endereco — ai a Central pode entrar por codigo tambem.
    if (existing?.role === UserRole.ADMIN) {
      const provado = !!params.email && this.otp.entregaReal({ email: params.email });
      if (!provado) {
        throw BusinessException.forbidden('A conta da Central entra com o codigo enviado ao e-mail ou com a senha.');
      }
    }

    // Passageiro que abre o aplicativo do motorista vira motorista (a mesma
    // conta continua pedindo corridas no aplicativo do passageiro).
    const viraMotorista = role === UserRole.DRIVER && existing?.role === UserRole.PASSENGER;

    const user = existing
      ? await this.prisma.user.update({
          where: { id: existing.id },
          data: {
            ...(viraMotorista ? { role: UserRole.DRIVER } : {}),
            lastLoginAt: new Date(),
            ...(params.phone ? { phoneVerifiedAt: new Date() } : {}),
            ...(params.email ? { emailVerifiedAt: new Date() } : {}),
          },
          include: { driver: { select: { id: true, status: true, isOnline: true } } },
        })
      : await this.prisma.user.create({
          data: {
            role,
            status: UserStatus.ACTIVE,
            name: `${role === UserRole.DRIVER ? 'Motorista' : 'Passageiro'}${params.phone ? ` ${params.phone.slice(-4)}` : ''}`,
            phone: params.phone ?? telefoneProvisorio(),
            email: params.email,
            phoneVerifiedAt: params.phone ? new Date() : null,
            emailVerifiedAt: params.email ? new Date() : null,
            lastLoginAt: new Date(),
          },
          include: { driver: { select: { id: true, status: true, isOnline: true } } },
        });

    this.assertUserActive(user.status);

    // Conta do teste automatico: suas corridas nunca vao para motorista de
    // verdade, e motorista de teste nunca recebe corrida de verdade.
    // Conta de revisao da loja: mesma separacao, e a marca "revisao" (chama o
    // motorista de teste em qualquer distancia e nao entra nos numeros). A marca
    // fica mesmo depois de desligar o modo, para a conta nunca virar "de verdade".
    const deRevisao = !params.phone && user.role !== UserRole.ADMIN && this.otp.ehContaDeRevisao(params.email);
    const marca = metaDe(user);
    if ((emTeste && marca.teste !== true) || (deRevisao && (marca.teste !== true || marca.revisao !== true))) {
      await this.prisma.user.update({
        where: { id: user.id },
        data: { metadata: { ...marca, teste: true, ...(deRevisao ? { revisao: true } : {}) } as never },
      });
    }

    // Revisor da loja: cadastro (e, no app do motorista, motorista e carro) prontos.
    let pronta = user;
    if (deRevisao) {
      await prepararContaDeRevisao(this.prisma, user.id, role);
      pronta =
        (await this.prisma.user.findUnique({
          where: { id: user.id },
          include: { driver: { select: { id: true, status: true, isOnline: true } } },
        })) ?? user;
    }

    // Central com as duas etapas ligadas: falta o codigo do autenticador.
    const desafio = this.segundaEtapa(user);
    if (desafio) return desafio;

    const issued = await this.tokens.issueTokens(
      {
        id: pronta.id,
        role: pronta.role,
        name: pronta.name,
        phone: pronta.phone,
        email: pronta.email,
        driverId: pronta.driver?.id ?? null,
      },
      params.device,
    );

    return {
      ...issued,
      isNewUser: !existing,
      user: this.paraUsuario(pronta),
    };
  }

  async loginWithPassword(params: {
    phone?: string;
    email?: string;
    password: string;
    device?: DeviceContext;
    ip?: string;
  }): Promise<AuthResult | DesafioDoisFatores> {
    const user = await this.prisma.user.findFirst({
      where: params.phone ? { phone: params.phone } : { email: params.email },
      include: { driver: { select: { id: true, status: true, isOnline: true } } },
    });

    // Conta que existe ou nao: a contagem e a resposta sao as mesmas.
    const chave = user?.id ?? (params.phone ?? params.email ?? '').toLowerCase();
    const pedinte = await reconhecerPedinte(this.prisma, user?.id, {
      instalacao: params.device?.deviceId,
      origem: origemDoPedido(params.ip),
    });
    if (!reservarTentativa(chave, pedinte)) {
      throw BusinessException.tooManyRequests(
        'Muitas senhas erradas. Espere um pouco ou entre com o codigo enviado por e-mail.',
      );
    }

    if (!user?.passwordHash) {
      throw BusinessException.unauthorized('Credenciais invalidas.', ERROR_CODES.INVALID_CREDENTIALS);
    }

    const valid = await comparePassword(params.password, user.passwordHash);
    if (!valid) {
      throw BusinessException.unauthorized('Credenciais invalidas.', ERROR_CODES.INVALID_CREDENTIALS);
    }
    senhaCerta(chave, pedinte);

    this.assertUserActive(user.status);

    const desafio = this.segundaEtapa(user);
    if (desafio) return desafio;

    await this.prisma.user.update({ where: { id: user.id }, data: { lastLoginAt: new Date() } });

    const issued = await this.tokens.issueTokens(
      {
        id: user.id,
        role: user.role,
        name: user.name,
        phone: user.phone,
        email: user.email,
        driverId: user.driver?.id ?? null,
      },
      params.device,
    );

    return {
      ...issued,
      isNewUser: false,
      user: this.paraUsuario(user),
    };
  }

  /**
   * Troca de senha com a pessoa ja dentro da conta. R1 (11/11/2026): todos
   * os outros aparelhos caem NA HORA (inclusive o acesso de 15 min que ja
   * estava aberto); so o aparelho que fez a troca continua. R4: aviso no
   * e-mail e nos outros aparelhos.
   */
  async changePassword(userId: string, currentPassword: string, newPassword: string, aparelho?: string | null): Promise<void> {
    const user = await this.prisma.user.findUnique({ where: { id: userId } });
    if (!user) throw BusinessException.notFound('Usuario nao encontrado.');

    if (user.passwordHash) {
      // Esta tela tem contagem propria.
      const sessao = { chave: 'sessao', conhecido: true };
      if (!reservarTentativa(`troca:${userId}`, sessao)) {
        throw BusinessException.tooManyRequests(
          'Muitas senhas erradas. Espere um pouco ou use "Esqueci a senha".',
        );
      }
      const valid = await comparePassword(currentPassword, user.passwordHash);
      if (!valid) {
        throw BusinessException.unauthorized('Senha atual incorreta.', ERROR_CODES.INVALID_CREDENTIALS);
      }
      senhaCerta(`troca:${userId}`, sessao);
    }

    // Trocar a senha tira a marca de "senha provisoria" do operador (etapa 7).
    const meta = { ...metaDe(user) } as Record<string, unknown>;
    const eraProvisoria = meta.senhaProvisoria === true;
    delete meta.senhaProvisoria;
    await this.prisma.user.update({
      where: { id: userId },
      data: { passwordHash: await hashPassword(newPassword), ...(eraProvisoria ? { metadata: meta as never } : {}) },
    });
    if (eraProvisoria) this.pracas.esquecerEscopo(userId);

    // Senha provisoria do operador (primeiro acesso) nao e "troca": sem aviso.
    if (!eraProvisoria) await this.avisos.avisar(userId, 'SENHA_TROCADA', { exceto: aparelho });
    await this.sessoes.cortar(userId, aparelho ?? null);
  }

  async refresh(refreshToken: string, device?: DeviceContext): Promise<AuthResult> {
    // Antes buscava o usuario pelo proprio token de acesso (nunca achava):
    // a renovacao do login falhava sempre e o app travava em 7 dias.
    const { userId, ...issued } = await this.tokens.rotateRefreshToken(refreshToken, device);
    const me = await this.me(userId);

    return { ...issued, isNewUser: false, user: me };
  }

  async logout(userId: string, refreshToken?: string, fcmToken?: string, allDevices = false): Promise<void> {
    if (allDevices) {
      await this.sessoes.cortar(userId);
    } else if (refreshToken) {
      await this.tokens.revokeRefreshToken(refreshToken);
    }
    if (fcmToken) {
      await this.tokens.unregisterDevice(userId, fcmToken);
    }
  }

  /** Ver o controlador: so conta nova, vazia, criada ha menos de 30 min. */
  async desfazerContaNova(userId: string): Promise<void> {
    const u = await this.prisma.user.findUnique({
      where: { id: userId },
      include: { driver: { select: { id: true } }, _count: { select: { ridesAsPassenger: true, payments: true, ratingsGiven: true } } },
    });
    if (!u) return;
    const minutos = (Date.now() - u.createdAt.getTime()) / 60_000;
    const usada = u._count.ridesAsPassenger + u._count.payments + u._count.ratingsGiven > 0;
    if (u.role === UserRole.ADMIN || u.driver || usada || minutos > 30) {
      throw BusinessException.validation('Esta conta ja tem uso e nao pode ser desfeita. Toque em Sair para trocar de numero.');
    }
    await encerrarComercios(this.prisma, [userId], { apagarTudo: true }, (m) => this.logger.warn(m));
    await this.prisma.user.delete({ where: { id: userId } });
    this.logger.log(`Conta nova desfeita (numero digitado errado): ${userId}`);
  }

  async me(userIdOrToken: string): Promise<AuthResult['user']> {
    const user = await this.prisma.user.findUnique({
      where: { id: userIdOrToken },
      include: { driver: { select: { id: true, status: true, isOnline: true } } },
    });

    if (!user) throw BusinessException.notFound('Usuario nao encontrado.');

    return this.paraUsuario(user);
  }

  /**
   * Monta o retrato publico do usuario a partir da linha do banco.
   *
   * Um lugar so: assim um campo novo (como o aceite dos termos) so
   * precisa ser lembrado aqui, nao nos quatro pontos que devolvem
   * usuario para o aplicativo.
   */
  private paraUsuario(user: any): AuthResult['user'] {
    return {
      id: user.id,
      role: user.role,
      name: user.name,
      phone: telefonePendente(user.phone) ? '' : user.phone,
      email: user.email,
      avatarUrl: user.avatarUrl,
      status: user.status,
      driverId: user.driver?.id ?? null,
      driverStatus: user.driver?.status ?? null,
      isOnline: user.driver?.isOnline ?? null,
      termsAccepted: user.termsAcceptedAt != null,
      termsVersion: user.termsVersion ?? null,
      termosDesatualizados: user.termsAcceptedAt != null && user.termsVersion !== LEGAL_VERSION,
      cadastroCompleto: metaDe(user).cadastroCompleto === true,
      cpf: user.cpf ?? null,
      genero: metaDe(user).genero ?? null,
      cidade: metaDe(user).cidade ?? null,
      endereco: metaDe(user).endereco ?? null,
      temSenha: !!user.passwordHash,
      entraComGoogle: !!ligacaoGoogle(user),
      telefonePendente: telefonePendente(user.phone),
      /** Operador da Central com senha provisoria: troca antes de usar (etapa 7). */
      trocarSenha: user.role === UserRole.ADMIN && metaDe(user).senhaProvisoria === true,
      /** Central: verificacao em duas etapas ligada. */
      doisFatores: user.role === UserRole.ADMIN && doisFatoresLigado(user.metadata),
      refazerDoisFatores:
        user.role === UserRole.ADMIN &&
        (metaDe(user).refazerDoisFatores === true || (!!metaDe(user).praca && !doisFatoresLigado(user.metadata))),
      /** Operador de cidade: a verificacao em duas etapas e obrigatoria. */
      duasEtapasObrigatorias: user.role === UserRole.ADMIN && !!metaDe(user).praca,
    };
  }

  /**
   * Registra que a pessoa tocou em "Aceito os Termos".
   *
   * A conta guarda o aceite mais recente; cada aceite tambem fica no
   * registro de auditoria, para o anterior nao se perder.
   */
  async acceptTerms(userId: string, version: string): Promise<AuthResult['user']> {
    if (!VERSOES_PUBLICADAS.includes(version)) {
      throw BusinessException.validation('Versão dos termos desconhecida. Atualize o aplicativo.');
    }
    const user = await this.prisma.user.update({
      where: { id: userId },
      data: { termsAcceptedAt: new Date(), termsVersion: version },
      include: { driver: { select: { id: true, status: true, isOnline: true } } },
    });
    await this.prisma.auditLog.create({
      data: { actorId: userId, actorRole: user.role, action: 'TERMOS_ACEITOS', entity: 'User', entityId: userId, after: { versao: version } },
    });
    return this.paraUsuario(user);
  }

  async registerDevice(current: AuthenticatedUser, device: DeviceContext): Promise<{ deviceId: string }> {
    const id = await this.tokens.upsertDevice(current.id, device);
    if (!id) throw BusinessException.validation('Dados do dispositivo invalidos.');
    return { deviceId: id };
  }

  /**
   * Cadastro do passageiro, depois de confirmar o telefone: nome, e-mail,
   * genero, CPF, senha e cidade. Feito uma vez so; depois disso cada dado
   * muda pela tela Meus dados (a senha, pela troca de senha).
   */
  async concluirCadastro(
    userId: string,
    input: {
      name: string;
      email: string;
      gender: Genero;
      cpf: string;
      password?: string;
      city?: string;
      phone?: string;
      codigoEmail?: string;
    },
    ip?: string,
  ): Promise<AuthResult['user']> {
    const user = await this.prisma.user.findUnique({ where: { id: userId } });
    if (!user) throw BusinessException.notFound('Usuario nao encontrado.');
    if (user.role !== UserRole.PASSENGER && user.role !== UserRole.DRIVER) {
      throw BusinessException.forbidden('Este cadastro e so para passageiros.');
    }
    const novoTelefone = await this.validarTelefoneNovo(userId, user.phone, input.phone);
    const meta = metaDe(user);
    if (meta.cadastroCompleto === true) {
      throw BusinessException.conflict('Seu cadastro ja foi concluido. Para mudar algum dado, use Meus dados.');
    }

    // Quem entra com o Google nao precisa criar senha.
    if (!input.password && !ligacaoGoogle(user)) throw BusinessException.validation('Crie uma senha.');

    const cidade = await this.validarCidade(input.city);
    await this.garantirUnicos(userId, input.email, input.cpf);

    // O e-mail do cadastro e o que a pessoa ja confirmou para entrar. Conta
    // ainda sem e-mail confirma o endereco com o codigo.
    const emailDaConta = (user.email ?? '').toLowerCase();
    const emailNovo = input.email.toLowerCase() !== emailDaConta;
    if (emailNovo) {
      if (emailDaConta) {
        throw BusinessException.validation(
          'Use o mesmo e-mail com que voce entrou. Para trocar, termine o cadastro e va em Meus dados.',
        );
      }
      if (!input.codigoEmail) {
        throw BusinessException.validation('Confirme o e-mail: peca o codigo e digite o que chegou nele.', {
          precisaCodigoEmail: true,
        });
      }
      await this.otp.verify({ email: input.email, purpose: OtpPurpose.EMAIL_VERIFICATION, code: input.codigoEmail, ip });
    }

    try {
      const salvo = await this.prisma.user.update({
        where: { id: userId },
        data: {
          name: input.name.replace(/\s+/g, ' ').trim(),
          email: input.email,
          ...(emailNovo ? { emailVerifiedAt: new Date() } : {}),
          cpf: input.cpf,
          ...(novoTelefone ? { phone: novoTelefone, phoneVerifiedAt: null } : {}),
          ...(input.password ? { passwordHash: await hashPassword(input.password) } : {}),
          metadata: {
            ...meta,
            genero: input.gender,
            ...(cidade ? { cidade } : {}),
            cadastroCompleto: true,
            cadastroConcluidoEm: new Date().toISOString(),
          } as never,
        },
        include: { driver: { select: { id: true, status: true, isOnline: true } } },
      });
      return this.paraUsuario(salvo);
    } catch (e) {
      throw this.traduzirDuplicado(e);
    }
  }

  /** Meus dados: nome, e-mail, genero e cidade. O CPF so entra se ainda estiver vazio. */
  async atualizarPerfil(
    userId: string,
    input: {
      name?: string;
      email?: string;
      gender?: Genero;
      city?: string;
      cpf?: string;
      phone?: string;
      codigo?: string;
      endereco?: string;
      codigoEmail?: string;
    },
    ip?: string,
  ): Promise<AuthResult['user']> {
    const user = await this.prisma.user.findUnique({ where: { id: userId }, include: { driver: { select: { id: true } } } });
    if (!user) throw BusinessException.notFound('Usuario nao encontrado.');
    // Evandro (10/10/2026): dado do MOTORISTA so muda com a Central aprovando
    // (app do motorista -> Meus dados). Quem tambem e motorista nao troca
    // nome, telefone, e-mail ou endereco por aqui.
    if (user.driver) {
      const mudaria =
        (input.name && input.name.replace(/\s+/g, ' ').trim() !== user.name) ||
        (input.email && input.email !== user.email) ||
        (input.phone && input.phone !== user.phone && !telefonePendente(user.phone)) ||
        (input.endereco !== undefined && input.endereco !== metaDe(user).endereco);
      if (mudaria) {
        throw BusinessException.validation(
          'Voce tambem e motorista: mude nome, telefone, e-mail e endereco pelo app do motorista (Meus dados). A Central aprova.',
        );
      }
    }
    const trocaEmail = !!input.email && input.email !== user.email;
    const emailAntigo = user.email;
    const trocaTelefone = !!input.phone && input.phone !== user.phone && !telefonePendente(user.phone);
    if (trocaEmail && trocaTelefone) {
      throw BusinessException.validation('Por seguranca, troque o e-mail e o telefone em momentos separados.');
    }
    const novoTelefone = input.phone
      ? await this.validarTelefoneNovo(userId, user.phone, input.phone, input.codigo, { email: user.email, meta: metaDe(user) }, ip)
      : null;
    // R2: e-mail novo so com o codigo que chegou NELE (prova que e da pessoa).
    if (trocaEmail) {
      await this.garantirUnicos(userId, input.email);
      if (!input.codigoEmail) {
        throw BusinessException.validation('Para trocar o e-mail, peca o codigo e digite o que chegou no e-mail novo.', {
          precisaCodigoEmail: true,
        });
      }
      await this.otp.verify({ email: input.email, purpose: OtpPurpose.EMAIL_VERIFICATION, code: input.codigoEmail, ip });
    }

    if (input.cpf && user.cpf && input.cpf !== user.cpf) {
      throw BusinessException.validation('O CPF nao pode ser trocado depois do cadastro. Fale com a Central.');
    }
    const cidade = input.city !== undefined ? await this.validarCidade(input.city) : null;
    await this.garantirUnicos(userId, input.email, input.cpf && !user.cpf ? input.cpf : undefined);

    const meta = metaDe(user);
    try {
      const salvo = await this.prisma.user.update({
        where: { id: userId },
        data: {
          ...(input.name ? { name: input.name.replace(/\s+/g, ' ').trim() } : {}),
          ...(trocaEmail ? { email: input.email, emailVerifiedAt: new Date() } : {}),
          ...(input.cpf && !user.cpf ? { cpf: input.cpf } : {}),
          // O codigo da troca de telefone chegou no e-mail: o e-mail esta confirmado.
          ...(novoTelefone ? { phone: novoTelefone, phoneVerifiedAt: null, ...(trocaTelefone ? { emailVerifiedAt: new Date() } : {}) } : {}),
          ...(input.gender || cidade || input.endereco || trocaEmail
            ? {
                metadata: {
                  ...meta,
                  ...(input.gender ? { genero: input.gender } : {}),
                  ...(cidade ? { cidade } : {}),
                  ...(input.endereco ? { endereco: input.endereco } : {}),
                  ...(trocaEmail ? { emailTrocadoEm: new Date().toISOString() } : {}),
                } as never,
              }
            : {}),
        },
        include: { driver: { select: { id: true, status: true, isOnline: true } } },
      });
      // R4: aviso no e-mail (o antigo tambem) e nos aparelhos da conta.
      if (trocaEmail) await this.avisos.avisar(userId, 'EMAIL_TROCADO', { emailAntigo });
      if (trocaTelefone && novoTelefone) await this.avisos.avisar(userId, 'TELEFONE_TROCADO');
      return this.paraUsuario(salvo);
    } catch (e) {
      throw this.traduzirDuplicado(e);
    }
  }

  /**
   * Esqueci a senha: o codigo que chega no telefone autoriza criar uma
   * senha nova. Ja deixa a pessoa conectada e derruba as outras sessoes.
   */
  async redefinirSenha(params: {
    phone?: string;
    email?: string;
    code: string;
    newPassword: string;
    device?: DeviceContext;
    ip?: string;
  }): Promise<AuthResult | DesafioDoisFatores> {
    const conta = await this.prisma.user.findFirst({
      where: params.phone ? { phone: params.phone } : { email: params.email },
    });
    if (conta?.role === UserRole.ADMIN) {
      const provado = !!params.email && this.otp.entregaReal({ email: params.email });
      if (!provado) throw BusinessException.forbidden('A senha da Central so e trocada pelo codigo enviado ao e-mail.');
    }

    await this.otp.verify({
      ip: params.ip ?? params.device?.ip,
      phone: params.phone,
      email: params.email,
      purpose: OtpPurpose.PASSWORD_RESET,
      code: params.code,
    });

    if (!conta) throw BusinessException.notFound(params.phone ? 'Nao ha conta com este telefone.' : 'Nao ha conta com este e-mail.');
    this.assertUserActive(conta.status);

    // R5: Central com as duas etapas ligadas: a senha nova so vale depois do
    // codigo do Google Authenticator (POST /auth/2fa/entrar). Nada muda
    // antes disso.
    if (conta.role === UserRole.ADMIN && doisFatoresLigado(conta.metadata)) {
      const aparelhoDaCentral = params.device ? await this.tokens.upsertDevice(conta.id, params.device) : null;
      return {
        precisa2fa: true,
        nome: conta.name,
        desafio: this.doisFatores.criarDesafio(conta.id, Date.now(), {
          senhaNova: await hashPassword(params.newPassword),
          aparelho: aparelhoDaCentral,
        }),
      };
    }

    // Senha nova feita pela propria pessoa deixa de ser provisoria (etapa 7).
    const meta = { ...metaDe(conta) } as Record<string, unknown>;
    const eraProvisoria = meta.senhaProvisoria === true;
    delete meta.senhaProvisoria;
    await this.prisma.user.update({
      where: { id: conta.id },
      data: {
        passwordHash: await hashPassword(params.newPassword),
        lastLoginAt: new Date(),
        ...(eraProvisoria ? { metadata: meta as never } : {}),
      },
    });
    if (eraProvisoria) this.pracas.esquecerEscopo(conta.id);

    liberarConta(conta.id);
    liberarConta(`troca:${conta.id}`);

    // R1: o aparelho que recuperou a senha e o UNICO que continua. Sem os
    // dados do aparelho, cria um so para esta entrada.
    const aparelho: DeviceContext = params.device ?? { deviceId: `recuperacao-${randomToken(12)}`, platform: 'WEB' as never };
    const manter = await this.tokens.upsertDevice(conta.id, aparelho);
    await this.avisos.avisar(conta.id, 'SENHA_RECUPERADA', { exceto: manter });
    await this.sessoes.cortar(conta.id, manter);

    const user = await this.prisma.user.findUniqueOrThrow({
      where: { id: conta.id },
      include: { driver: { select: { id: true, status: true, isOnline: true } } },
    });
    const issued = await this.tokens.issueTokens(
      {
        id: user.id,
        role: user.role,
        name: user.name,
        phone: user.phone,
        email: user.email,
        driverId: user.driver?.id ?? null,
      },
      aparelho,
    );
    return { ...issued, isNewUser: false, user: this.paraUsuario(user) };
  }

  /**
   * Telefone de quem entrou pelo e-mail. Obrigatorio enquanto a conta nao
   * tem telefone; depois disso so muda pela Central.
   */
  private async validarTelefoneNovo(
    userId: string,
    atual: string,
    novo?: string,
    codigo?: string,
    conta?: { email: string | null; meta: MetaUsuario },
    ip?: string,
  ): Promise<string | null> {
    if (!telefonePendente(atual)) {
      if (!novo || novo === atual) return null;
      // R2 (11/11/2026): sem e-mail na conta, nao troca o telefone.
      if (conta && !conta.email) {
        throw BusinessException.validation('Para trocar o telefone, cadastre e confirme um e-mail em Meus dados primeiro.');
      }
      // E-mail trocado ha pouco: espera 48 h (quem pegou a conta nao troca
      // o e-mail e o telefone em seguida).
      const trocadoEm = typeof conta?.meta.emailTrocadoEm === 'string' ? Date.parse(conta.meta.emailTrocadoEm) : NaN;
      if (Number.isFinite(trocadoEm) && Date.now() - trocadoEm < ESPERA_TELEFONE_DEPOIS_DO_EMAIL_MS) {
        throw BusinessException.validation('Por seguranca, o telefone so pode ser trocado 48 horas depois da troca do e-mail.');
      }
      // Evandro (10/10/2026): o passageiro troca o proprio telefone. Prova
      // que e ele: o codigo que chegou no e-mail da conta (pedido pelo
      // telefone atual, finalidade PHONE_VERIFICATION).
      if (!codigo) {
        throw BusinessException.validation('Para trocar o telefone, peca o codigo e digite o que chegou no seu e-mail.');
      }
      const dono = await this.prisma.user.findFirst({ where: { phone: novo, NOT: { id: userId } }, select: { id: true } });
      if (dono && !(await liberarTelefoneDeContaVazia(this.prisma, novo, userId))) {
        throw BusinessException.conflict('Este telefone ja esta em outra conta.', ERROR_CODES.PHONE_ALREADY_USED);
      }
      await this.otp.verify({ phone: atual, purpose: OtpPurpose.PHONE_VERIFICATION, code: codigo, ip });
      return novo;
    }
    if (!novo) throw BusinessException.validation('Informe o seu telefone com DDD.');
    const dono = await this.prisma.user.findFirst({ where: { phone: novo, NOT: { id: userId } }, select: { id: true } });
    if (dono && !(await liberarTelefoneDeContaVazia(this.prisma, novo, userId))) {
      throw BusinessException.conflict('Este telefone ja esta em outra conta.', ERROR_CODES.PHONE_ALREADY_USED);
    }
    return novo;
  }

  /** Cidade da lista da Central (nome oficial). Sem lista configurada, aceita o que veio. */
  private async validarCidade(nome?: string): Promise<string | null> {
    if (!nome || !nome.trim()) return null;
    const lista = await lerCidades(this.prisma);
    if (lista.length === 0) return nome.replace(/\s+/g, ' ').trim();
    const oficial = await cidadeAtendida(this.prisma, nome);
    if (!oficial) throw BusinessException.validation('Escolha uma das cidades da lista.');
    return oficial;
  }

  private async garantirUnicos(userId: string, email?: string, cpf?: string): Promise<void> {
    if (email) {
      const dono = await this.prisma.user.findFirst({ where: { email, NOT: { id: userId } }, select: { id: true } });
      if (dono) throw BusinessException.conflict('Este e-mail ja esta em outra conta.', ERROR_CODES.EMAIL_ALREADY_USED);
    }
    if (cpf) {
      const dono = await this.prisma.user.findFirst({ where: { cpf, NOT: { id: userId } }, select: { id: true } });
      if (dono) throw BusinessException.conflict(CPF_JA_CADASTRADO);
    }
  }

  private traduzirDuplicado(e: unknown): unknown {
    const campo = campoDuplicado(e);
    if (campo === null) return e;
    if (campo.includes('cpf')) return BusinessException.conflict(CPF_JA_CADASTRADO);
    if (campo.includes('phone')) {
      return BusinessException.conflict('Este telefone ja esta em outra conta.', ERROR_CODES.PHONE_ALREADY_USED);
    }
    if (campo.includes('email')) {
      return BusinessException.conflict('Este e-mail ja esta em outra conta.', ERROR_CODES.EMAIL_ALREADY_USED);
    }
    return BusinessException.conflict('Dado ja usado em outra conta.');
  }

  private assertUserActive(status: UserStatus): void {
    if (status === UserStatus.BLOCKED) {
      throw BusinessException.forbidden('Conta bloqueada. Fale com o suporte.');
    }
    if (status === UserStatus.DELETED) {
      throw BusinessException.forbidden('Conta removida.');
    }
  }
}
