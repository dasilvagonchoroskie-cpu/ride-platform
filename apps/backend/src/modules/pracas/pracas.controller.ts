import { Body, Controller, Delete, Get, HttpCode, HttpStatus, Param, ParseUUIDPipe, Patch, Post, Put, Query, UseGuards } from '@nestjs/common';
import { ApiBearerAuth, ApiOperation, ApiTags } from '@nestjs/swagger';
import { UserRole as PrismaUserRole, UserStatus } from '@prisma/client';
import { emailSchema, nameSchema, normalizePhone, passwordSchema, UserRole } from '@ride/shared';
import { z } from 'zod';
import { CurrentUser } from '../../common/decorators/current-user.decorator';
import type { AuthenticatedUser } from '../../common/decorators/current-user.decorator';
import { Roles } from '../../common/decorators/roles.decorator';
import { BusinessException } from '../../common/errors/business.exception';
import { ZodValidationPipe } from '../../common/pipes/zod-validation.pipe';
import { hashPassword } from '../../common/utils/crypto.util';
import { doisFatoresLigado } from '../auth/dois-fatores';
import { PrismaService } from '../../database/prisma.service';
import { SessoesService } from '../auth/sessoes.service';
import { gravarCidades, lerCidades } from '../operacao/operacao.store';
import { ACAO, FiliaisService } from './filiais.service';
import { igual } from './historico-texto';
import { semPermissoes } from './permissoes-da-filial';
import type { ChaveDaFilial } from './permissoes-da-filial';
import { PracasService } from './pracas.service';
import { codigoDaPraca } from './pracas.store';
import type { Praca } from './pracas.store';
import { SoDonoGuard } from './so-dono.guard';
import { DISTANCIA_MAXIMA_KM, DISTANCIA_MINIMA_KM } from '../rides/chamada';

const camposDaPraca = {
  nome: z.string().trim().min(2).max(80),
  uf: z.string().trim().toUpperCase().length(2, 'UF com 2 letras (ex.: GO, RS).'),
  latitude: z.number().min(-90).max(90),
  longitude: z.number().min(-180).max(180),
  raioKm: z.number().min(5).max(300),
  ativa: z.boolean(),
  whatsapp: z
    .string()
    .regex(/^\d{10,13}$/, 'WhatsApp so com numeros, com DDI e DDD.')
    .nullable()
    .optional(),
  /** Fonte da busca de endereco nesta cidade (etapa 3). */
  fonteBusca: z.enum(['tomtom', 'google']),
  /** A viagem so inicia com o codigo de embarque do passageiro. */
  exigirCodigoEmbarque: z.boolean(),
  /** Ate que distancia (km, em linha reta) o motorista e chamado. */
  distanciaMaximaKm: z
    .number()
    .min(DISTANCIA_MINIMA_KM, 'Distância mínima para chamar: 0,3 km.')
    .max(DISTANCIA_MAXIMA_KM, 'Distância máxima para chamar: 50 km.')
    .optional(),
};

/** Cidade nova: o que nao vier ganha o valor padrao. */
export const pracaSchema = z.object({
  ...camposDaPraca,
  raioKm: camposDaPraca.raioKm.default(60),
  ativa: camposDaPraca.ativa.default(true),
  fonteBusca: camposDaPraca.fonteBusca.default('tomtom'),
  exigirCodigoEmbarque: camposDaPraca.exigirCodigoEmbarque.default(true),
});

/**
 * Alteracao: so muda o que veio (sem valores padrao).
 */
export const alterarPracaSchema = z.object(camposDaPraca).partial();

const operadorSchema = z.object({
  name: nameSchema,
  email: emailSchema,
  phone: z
    .string()
    .transform((t) => normalizePhone(t))
    .refine((t) => /^\+55\d{10,11}$/.test(t), 'Telefone invalido: use DDD + numero.'),
  password: passwordSchema,
  praca: z.string().trim().min(2).max(40),
});

const mudarOperadorSchema = z.object({
  praca: z.string().trim().min(2).max(40).optional(),
  ativo: z.boolean().optional(),
  password: passwordSchema.optional(),
  /** Operador perdeu o celular do autenticador: liga de novo no proximo acesso. */
  zerarDuasEtapas: z.boolean().optional(),
});

const permissoesSchema = z.object({ precos: z.boolean(), distancia: z.boolean(), codigoEmbarque: z.boolean() }).strict();

/** Campo da cidade que a filial pode mudar -> chave que precisa estar ligada. */
const CHAVE_DO_CAMPO: Record<string, ChaveDaFilial> = {
  distanciaMaximaKm: 'distancia',
  exigirCodigoEmbarque: 'codigoEmbarque',
};

/**
 * Cidades (pracas) e equipe da Central — Evandro, 08/10/2026: uma Central
 * so; o dono ve tudo e escolhe a cidade; a operadora de Teutonia entra com o
 * login dela e ve so Teutonia (operacao + recargas).
 */
@ApiTags('Admin - Cidades e equipe')
@ApiBearerAuth()
@Roles(UserRole.ADMIN)
@Controller('admin')
export class PracasController {
  constructor(
    private readonly pracas: PracasService,
    private readonly prisma: PrismaService,
    private readonly filiais: FiliaisService,
    private readonly sessoes: SessoesService,
  ) {}

  /** Cidades que esta conta ve, cada uma com o que a filial pode mudar. */
  private async comPermissoes(lista: Praca[], minha: string | null) {
    const chaves = await this.filiais.todasAsPermissoes();
    return lista.filter((p) => !minha || p.id === minha).map((p) => ({ ...p, permissoes: chaves[p.id] ?? semPermissoes() }));
  }

  @Get('eu')
  @ApiOperation({ summary: 'Quem esta na Central: dono (todas as cidades) ou operador de uma cidade' })
  async eu(@CurrentUser() user: AuthenticatedUser) {
    const minha = await this.pracas.escopoDe(user.id);
    const todas = await this.pracas.listar();
    const visiveis = await this.comPermissoes(todas, minha);
    return {
      dono: !minha,
      praca: minha,
      pracaNome: minha ? (todas.find((p) => p.id === minha)?.nome ?? minha) : null,
      pracas: visiveis,
    };
  }

  @Get('pracas')
  @ApiOperation({ summary: 'Cidades atendidas (o operador ve so a dele)' })
  async listar(@CurrentUser() user: AuthenticatedUser) {
    const minha = await this.pracas.escopoDe(user.id);
    return { items: await this.comPermissoes(await this.pracas.listar(), minha) };
  }

  @Post('pracas')
  @UseGuards(SoDonoGuard)
  @ApiOperation({ summary: 'Abre uma cidade nova (centro no mapa e raio atendido)' })
  async criar(@CurrentUser('id') adminId: string, @Body(new ZodValidationPipe(pracaSchema)) body: Omit<Praca, 'id'>) {
    const lista = await this.pracas.listar();
    let id = codigoDaPraca(body.nome, body.uf);
    // A praca padrao (sem cadastro) se chama "goiatuba": Goiatuba-GO reaproveita.
    if (id === 'goiatuba-go' && lista.some((p) => p.id === 'goiatuba')) id = 'goiatuba';
    if (lista.some((p) => p.id === id)) throw BusinessException.conflict(`${body.nome} - ${body.uf} ja esta cadastrada.`);
    const nova: Praca = { ...body, id, whatsapp: body.whatsapp ?? null };
    const salvas = await this.pracas.gravar([...lista, nova], adminId);
    // A cidade nova aparece tambem na lista de cidades do cadastro do passageiro.
    const cidades = await lerCidades(this.prisma as never);
    await gravarCidades(this.prisma as never, [...cidades, `${body.nome} - ${body.uf}`], adminId);
    return { items: salvas };
  }

  @Patch('pracas/:id')
  @ApiOperation({ summary: 'Altera a cidade. Filial: so a propria cidade e so o que a matriz liberou' })
  async alterar(
    @CurrentUser() user: AuthenticatedUser,
    @Param('id') id: string,
    @Body(new ZodValidationPipe(alterarPracaSchema)) body: Partial<Omit<Praca, 'id'>>,
  ) {
    const minha = await this.pracas.escopoDe(user.id);
    const mudar = Object.fromEntries(Object.entries(body).filter(([, v]) => v !== undefined)) as Partial<Omit<Praca, 'id'>>;
    const campos = Object.keys(mudar);
    if (minha) {
      if (id !== minha) throw BusinessException.forbidden('Isto e de outra cidade. Voce so ve e mexe na sua cidade.');
      if (!campos.length) throw BusinessException.validation('Nada para mudar.');
      for (const c of campos) {
        const chave = CHAVE_DO_CAMPO[c];
        if (!chave) throw BusinessException.forbidden('So o dono da Central pode mexer nisto.');
        await this.filiais.exigirChave(user, id, chave);
      }
    }
    const lista = await this.pracas.listar();
    const atual = lista.find((p) => p.id === id);
    if (!atual) throw BusinessException.notFound('Cidade nao encontrada.');
    const nova: Praca = { ...atual, ...mudar, id };
    const salvas = await this.pracas.gravar(lista.map((p) => (p.id === id ? nova : p)), user.id);

    const antes: Record<string, unknown> = {};
    const depois: Record<string, unknown> = {};
    const salva = (salvas.find((p) => p.id === id) ?? nova) as unknown as Record<string, unknown>;
    for (const c of campos) {
      const a = (atual as unknown as Record<string, unknown>)[c] ?? null;
      const d = salva[c] ?? null;
      if (igual(a, d)) continue;
      antes[c] = a;
      depois[c] = d;
    }
    if (Object.keys(depois).length) {
      await this.filiais.registrar(user.id, ACAO.cidade, id, { campos: antes }, { campos: depois, porFilial: !!minha });
    }
    return { items: await this.comPermissoes(salvas, minha) };
  }

  @Put('pracas/:id/permissoes')
  @UseGuards(SoDonoGuard)
  @ApiOperation({ summary: 'Matriz liga/desliga o que a filial desta cidade pode mudar' })
  async permissoes(
    @CurrentUser('id') adminId: string,
    @Param('id') id: string,
    @Body(new ZodValidationPipe(permissoesSchema)) body: z.infer<typeof permissoesSchema>,
  ) {
    return { praca: id, permissoes: await this.filiais.definirPermissoes(id, body, adminId) };
  }

  @Get('historico-das-filiais')
  @UseGuards(SoDonoGuard)
  @ApiOperation({ summary: 'Quem mudou o que (precos, ajustes das cidades, chaves e equipe)' })
  historico(@Query('praca') praca?: string) {
    return this.filiais.historico(praca && praca !== 'todas' ? praca : null);
  }

  @Post('historico-das-filiais/:id/desfazer')
  @HttpCode(HttpStatus.OK)
  @UseGuards(SoDonoGuard)
  @ApiOperation({ summary: 'Volta ao valor de antes daquela mudanca' })
  async desfazer(@CurrentUser('id') adminId: string, @Param('id', new ParseUUIDPipe()) id: string) {
    await this.filiais.desfazer(id, adminId);
    return this.filiais.historico();
  }

  @Patch('drivers/:id/praca')
  @UseGuards(SoDonoGuard)
  @ApiOperation({ summary: 'Muda a cidade em que o motorista trabalha' })
  async pracaDoMotorista(
    @Param('id', new ParseUUIDPipe()) driverId: string,
    @Body(new ZodValidationPipe(z.object({ praca: z.string().trim().min(2).max(40) }))) body: { praca: string },
  ) {
    const p = await this.pracas.buscar(body.praca);
    if (!p) throw BusinessException.validation('Cidade nao encontrada.');
    const d = await this.prisma.driver.findUnique({ where: { id: driverId }, select: { userId: true } });
    if (!d) throw BusinessException.notFound('Motorista nao encontrado.');
    await this.pracas.definirPracaDoMotorista(d.userId, p.id);
    return { driverId, praca: p.id, pracaNome: p.nome };
  }

  // ------------------------------------------------------------------
  // Equipe: contas da Central por cidade
  // ------------------------------------------------------------------

  @Get('equipe')
  @UseGuards(SoDonoGuard)
  @ApiOperation({ summary: 'Contas da Central (dono e operadores de cada cidade)' })
  async equipe() {
    const contas = await this.prisma.user.findMany({
      where: { role: PrismaUserRole.ADMIN, deletedAt: null },
      orderBy: { createdAt: 'asc' },
      select: { id: true, name: true, email: true, phone: true, status: true, metadata: true, lastLoginAt: true, createdAt: true },
    });
    const pracas = await this.pracas.listar();
    return {
      items: contas.map((c) => {
        const praca = ((c.metadata ?? {}) as Record<string, unknown>).praca;
        const id = typeof praca === 'string' && praca ? praca : null;
        return {
          id: c.id,
          name: c.name,
          email: c.email,
          phone: c.phone,
          ativo: c.status === UserStatus.ACTIVE,
          duasEtapas: doisFatoresLigado(c.metadata),
          dono: !id,
          praca: id,
          pracaNome: id ? (pracas.find((p) => p.id === id)?.nome ?? id) : null,
          lastLoginAt: c.lastLoginAt,
          createdAt: c.createdAt,
        };
      }),
    };
  }

  @Post('equipe')
  @UseGuards(SoDonoGuard)
  @ApiOperation({ summary: 'Cria a conta do operador de uma cidade (entra na mesma Central)' })
  async criarOperador(
    @CurrentUser('id') adminId: string,
    @Body(new ZodValidationPipe(operadorSchema)) body: z.infer<typeof operadorSchema>,
  ) {
    const praca = await this.pracas.buscar(body.praca);
    if (!praca) throw BusinessException.validation('Escolha a cidade do operador.');
    const existe = await this.prisma.user.findFirst({ where: { OR: [{ email: body.email }, { phone: body.phone }] } });
    if (existe) {
      throw BusinessException.conflict(
        existe.email === body.email ? 'Ja existe uma conta com este e-mail.' : 'Ja existe uma conta com este telefone.',
      );
    }
    const u = await this.prisma.user.create({
      data: {
        role: PrismaUserRole.ADMIN,
        status: UserStatus.ACTIVE,
        name: body.name,
        email: body.email,
        phone: body.phone,
        passwordHash: await hashPassword(body.password),
        // Senha provisoria: no primeiro acesso o operador troca por uma dele.
        metadata: { praca: praca.id, operador: true, senhaProvisoria: true } as never,
        termsAcceptedAt: new Date(),
      },
      select: { id: true, name: true, email: true },
    });
    await this.anotarEquipe(adminId, praca.id, `Criou o operador ${body.name}`, 'entrou um operador novo');
    return { ...u, praca: praca.id, pracaNome: praca.nome };
  }

  @Patch('equipe/:id')
  @UseGuards(SoDonoGuard)
  @ApiOperation({ summary: 'Muda a cidade, bloqueia/libera ou troca a senha do operador' })
  async mudarOperador(
    @CurrentUser('id') adminId: string,
    @Param('id', new ParseUUIDPipe()) id: string,
    @Body(new ZodValidationPipe(mudarOperadorSchema)) body: z.infer<typeof mudarOperadorSchema>,
  ) {
    const u = await this.operador(id, adminId);
    const meta = { ...((u.metadata ?? {}) as Record<string, unknown>) };
    const cidadeDeAntes = String(meta.praca);
    if (body.praca) {
      const p = await this.pracas.buscar(body.praca);
      if (!p) throw BusinessException.validation('Cidade nao encontrada.');
      meta.praca = p.id;
    }
    // Senha nova dada pelo dono tambem e provisoria.
    if (body.password) meta.senhaProvisoria = true;
    if (body.zerarDuasEtapas) delete meta.doisFatores;
    await this.prisma.user.update({
      where: { id },
      data: {
        metadata: meta as never,
        ...(body.ativo === undefined ? {} : { status: body.ativo ? UserStatus.ACTIVE : UserStatus.BLOCKED }),
        ...(body.password ? { passwordHash: await hashPassword(body.password) } : {}),
      },
    });
    // Bloqueado, senha nova ou duas etapas zeradas: cai na hora em todos os aparelhos.
    if (body.ativo === false || body.password || body.zerarDuasEtapas) await this.sessoes.cortar(id);
    else this.sessoes.esquecer(id);
    this.pracas.esquecerEscopo(id);

    const cidade = String(meta.praca);
    if (cidade !== cidadeDeAntes) {
      await this.anotarEquipe(adminId, cidadeDeAntes, `${u.name} saiu desta cidade`, 'o operador mudou de cidade');
      await this.anotarEquipe(adminId, cidade, `${u.name} passou a cuidar desta cidade`, 'entrou um operador novo');
    }
    if (body.ativo === false) await this.anotarEquipe(adminId, cidade, `Bloqueou ${u.name}`, 'o operador foi bloqueado');
    if (body.ativo === true) await this.anotarEquipe(adminId, cidade, `Liberou ${u.name}`);
    if (body.password) await this.anotarEquipe(adminId, cidade, `Deu senha nova a ${u.name}`);
    if (body.zerarDuasEtapas) await this.anotarEquipe(adminId, cidade, `Zerou a verificação em duas etapas de ${u.name}`);
    return this.equipe();
  }

  /** Historico da equipe; quando troca o operador, as chaves da cidade desligam. */
  private async anotarEquipe(adminId: string, praca: string, texto: string, desligarPorque?: string) {
    if (desligarPorque) await this.filiais.desligarTudo(praca, adminId, desligarPorque);
    await this.filiais.registrar(adminId, ACAO.equipe, praca, null, { texto });
  }

  @Delete('equipe/:id')
  @UseGuards(SoDonoGuard)
  @ApiOperation({ summary: 'Apaga a conta do operador' })
  async apagarOperador(@CurrentUser('id') adminId: string, @Param('id', new ParseUUIDPipe()) id: string) {
    const u = await this.operador(id, adminId);
    const cidade = String(((u.metadata ?? {}) as Record<string, unknown>).praca);
    await this.prisma.refreshToken.deleteMany({ where: { userId: id } });
    try {
      await this.prisma.user.delete({ where: { id } });
    } catch {
      // Tem registros ligados (ex.: avaliacoes): fica bloqueada e anonimizada.
      await this.prisma.user.update({
        where: { id },
        data: { status: UserStatus.BLOCKED, deletedAt: new Date(), email: null, phone: `excl-${id.slice(0, 15)}` },
      });
    }
    this.sessoes.esquecer(id);
    this.pracas.esquecerEscopo(id);
    await this.anotarEquipe(adminId, cidade, `Apagou o operador ${u.name}`, 'o operador foi apagado');
    return this.equipe();
  }

  /** So contas de operador (com cidade) — o dono nao se apaga nem se rebaixa por aqui. */
  private async operador(id: string, adminId: string) {
    if (id === adminId) throw BusinessException.validation('Voce nao pode mudar a sua propria conta por aqui.');
    const u = await this.prisma.user.findUnique({ where: { id } });
    const praca = ((u?.metadata ?? {}) as Record<string, unknown>).praca;
    if (!u || u.role !== PrismaUserRole.ADMIN || typeof praca !== 'string' || !praca) {
      throw BusinessException.notFound('Operador nao encontrado.');
    }
    return u;
  }
}
