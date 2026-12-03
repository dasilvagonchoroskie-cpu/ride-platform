import { Body, Controller, Delete, Get, Param, ParseUUIDPipe, Patch, Post, Query, UseGuards } from '@nestjs/common';
import { SoDonoGuard } from '../pracas/so-dono.guard';
import { ApiBearerAuth, ApiOperation, ApiTags } from '@nestjs/swagger';
import { UserRole } from '@ride/shared';
import { ZodValidationPipe } from '../../common/pipes/zod-validation.pipe';
import { CurrentUser } from '../../common/decorators/current-user.decorator';
import type { AuthenticatedUser } from '../../common/decorators/current-user.decorator';
import { Roles } from '../../common/decorators/roles.decorator';
import { DriverApprovedGuard } from '../../common/guards/driver-approved.guard';
import { PracasService } from '../pracas/pracas.service';
import { RidesService } from './rides.service';
import { PushService } from '../../integrations/notifications/push.service';
import { PrismaService } from '../../database/prisma.service';
import { BusinessException } from '../../common/errors/business.exception';
import {
  cancelRideSchema,
  estimateRideSchema,
  finishRideSchema,
  taximetroSchema,
  listRidesSchema,
  requestRideSchema,
} from './dto';
import { z } from 'zod';

const avaliacaoSchema = z.object({
  score: z.number().int().min(1, 'De 1 a 5 estrelas.').max(5, 'De 1 a 5 estrelas.'),
  comment: z.string().trim().max(500).optional(),
  tags: z.array(z.string().trim().min(1).max(40)).max(8).optional(),
});

const pertoSchema = z.object({
  lat: z.coerce.number().min(-90).max(90),
  lng: z.coerce.number().min(-180).max(180),
});

/**
 * Posicao do motorista nas etapas (a caminho, cheguei, iniciar): opcional.
 * Evandro, 09/10/2026: aceitou pela tela de chamado com o app fechado e o
 * "Cheguei ao local" deu erro — a tela nativa manda o "a caminho" sem a
 * posicao, o servidor recusava e a corrida ficava parada em "aceita".
 */
const posicaoOpcional = z
  .object({ latitude: z.number().min(-90).max(90), longitude: z.number().min(-180).max(180) })
  .partial()
  .transform((p) => (p.latitude != null && p.longitude != null ? { latitude: p.latitude, longitude: p.longitude } : undefined));

/** Iniciar: a posicao (opcional) e o codigo de embarque que o passageiro disse. */
export const inicioSchema = z
  .object({ latitude: z.number().min(-90).max(90), longitude: z.number().min(-180).max(180), codigoEmbarque: z.string().max(12) })
  .partial()
  .transform((p) => ({
    onde: p.latitude != null && p.longitude != null ? { latitude: p.latitude, longitude: p.longitude } : undefined,
    codigoEmbarque: p.codigoEmbarque,
  }));

const mensagemSchema = z.object({ texto: z.string().trim().min(1, 'Escreva a mensagem.').max(500, 'Mensagem muito longa.') });

@ApiTags('Corridas - Passageiro')
@ApiBearerAuth()
// Motorista tambem pode pedir corrida como passageiro (mesma conta).
@Roles(UserRole.PASSENGER, UserRole.DRIVER, UserRole.ADMIN)
@Controller('rides')
export class RidesController {
  constructor(
    private readonly rides: RidesService,
    private readonly pracas: PracasService,
  ) {}

  @Post('estimate')
  @ApiOperation({ summary: 'Quanto custa a corrida antes de chamar (com cupom e horario agendado, se houver)' })
  estimate(@CurrentUser('id') userId: string, @Body(new ZodValidationPipe(estimateRideSchema)) body: never) {
    return this.rides.estimar(body, userId);
  }

  @Get('scheduled')
  @ApiOperation({ summary: 'Corridas agendadas do passageiro' })
  scheduled(@CurrentUser('id') userId: string) {
    return this.rides.agendadas(userId);
  }

  @Get('coupons')
  @ApiOperation({ summary: 'Cupons que o passageiro ainda pode usar' })
  coupons(@CurrentUser('id') userId: string) {
    return this.rides.cupons(userId);
  }

  @Get('favoritos')
  @ApiOperation({ summary: 'Motoristas favoritos do passageiro' })
  favoritos(@CurrentUser('id') userId: string) {
    return this.rides.favoritos(userId);
  }

  @Post('favoritos/:driverId')
  @ApiOperation({ summary: 'Favorita um motorista que ja levou o passageiro' })
  favoritar(@CurrentUser('id') userId: string, @Param('driverId', new ParseUUIDPipe()) driverId: string) {
    return this.rides.favoritar(userId, driverId);
  }

  @Delete('favoritos/:driverId')
  @ApiOperation({ summary: 'Tira o motorista dos favoritos' })
  desfavoritar(@CurrentUser('id') userId: string, @Param('driverId', new ParseUUIDPipe()) driverId: string) {
    return this.rides.desfavoritar(userId, driverId);
  }

  @Get('bloqueados')
  @ApiOperation({ summary: 'Motoristas que o passageiro bloqueou' })
  bloqueados(@CurrentUser('id') userId: string) {
    return this.rides.bloqueados(userId);
  }

  @Post('bloqueados/:driverId')
  @ApiOperation({ summary: 'Bloqueia o motorista: ele nao recebe mais as corridas deste passageiro' })
  bloquear(@CurrentUser('id') userId: string, @Param('driverId', new ParseUUIDPipe()) driverId: string) {
    return this.rides.bloquear(userId, driverId);
  }

  @Delete('bloqueados/:driverId')
  @ApiOperation({ summary: 'Desbloqueia o motorista' })
  desbloquear(@CurrentUser('id') userId: string, @Param('driverId', new ParseUUIDPipe()) driverId: string) {
    return this.rides.desbloquear(userId, driverId);
  }

  @Post()
  @ApiOperation({ summary: 'Chama a corrida e comeca a procurar motorista' })
  request(@CurrentUser('id') userId: string, @Body(new ZodValidationPipe(requestRideSchema)) body: never) {
    return this.rides.pedir(userId, body, { umaChamada: true });
  }

  @Get('current')
  @ApiOperation({ summary: 'A corrida em andamento do passageiro' })
  current(@CurrentUser('id') userId: string) {
    return this.rides.atualDoPassageiro(userId);
  }

  @Get('history')
  @ApiOperation({ summary: 'Corridas anteriores do passageiro' })
  history(@CurrentUser('id') userId: string, @Query(new ZodValidationPipe(listRidesSchema)) query: never) {
    return this.rides.historico(userId, UserRole.PASSENGER, query);
  }

  @Get('destinos')
  @ApiOperation({ summary: 'Destinos recentes do passageiro (historico no servidor, so da conta)' })
  destinos(@CurrentUser('id') userId: string) {
    return this.rides.destinos.listar(userId);
  }

  @Delete('destinos')
  @ApiOperation({ summary: 'Apagar todos os destinos recentes' })
  apagarDestinos(@CurrentUser('id') userId: string) {
    return this.rides.destinos.apagarTudo(userId);
  }

  @Delete('destinos/:chave')
  @ApiOperation({ summary: 'Lixeira: tira um destino da lista (responde a lista nova)' })
  esconderDestino(@CurrentUser('id') userId: string, @Param('chave') chave: string) {
    if (!chave || chave.length > 140) throw BusinessException.validation('Destino invalido.');
    return this.rides.destinos.esconder(userId, chave);
  }

  @Get('nearby-drivers')
  @ApiOperation({ summary: 'Carros disponiveis perto do passageiro (posicao aproximada)' })
  nearby(@CurrentUser('id') userId: string, @Query(new ZodValidationPipe(pertoSchema)) q: { lat: number; lng: number }) {
    return this.rides.carrosPerto(q.lat, q.lng, userId);
  }

  @Get(':id')
  @ApiOperation({ summary: 'Detalhe de uma corrida (so de quem participa dela)' })
  async detail(@CurrentUser() user: AuthenticatedUser, @Param('id', new ParseUUIDPipe()) rideId: string) {
    return this.rides.acompanharDoPassageiro(user.id, await this.papelNaCorrida(user, rideId), rideId, user.driverId);
  }

  /** Papel de quem consulta o detalhe da corrida, conforme a cidade. */
  private async papelNaCorrida(user: AuthenticatedUser, rideId: string): Promise<AuthenticatedUser['role']> {
    if (user.role !== UserRole.ADMIN) return user.role;
    const minha = await this.pracas.escopoDe(user.id);
    if (!minha || minha === (await this.pracas.pracaDaCorrida(rideId))) return user.role;
    return UserRole.PASSENGER as AuthenticatedUser['role'];
  }

  @Post(':id/cancel')
  @ApiOperation({ summary: 'Cancela a corrida (pode gerar multa se o motorista ja saiu)' })
  cancel(
    @CurrentUser('id') userId: string,
    @Param('id', new ParseUUIDPipe()) rideId: string,
    @Body(new ZodValidationPipe(cancelRideSchema)) body: never,
  ) {
    return this.rides.cancelar(userId, UserRole.PASSENGER, rideId, body);
  }

  @Get(':id/messages')
  @ApiOperation({ summary: 'Conversa da corrida (chat com o motorista)' })
  mensagens(
    @CurrentUser() user: AuthenticatedUser,
    @Param('id', new ParseUUIDPipe()) rideId: string,
    @Query('depois') depois?: string,
  ) {
    return this.rides.mensagens(rideId, { userId: user.id, driverId: user.driverId }, depois);
  }

  @Post(':id/messages')
  @ApiOperation({ summary: 'Manda mensagem ao motorista' })
  enviar(
    @CurrentUser() user: AuthenticatedUser,
    @Param('id', new ParseUUIDPipe()) rideId: string,
    @Body(new ZodValidationPipe(mensagemSchema)) body: { texto: string },
  ) {
    return this.rides.enviarMensagem(rideId, { userId: user.id, driverId: user.driverId }, body.texto);
  }

  @Post(':id/rate')
  @ApiOperation({ summary: 'Avalia o motorista (1 a 5 estrelas), uma vez por corrida' })
  rate(
    @CurrentUser('id') userId: string,
    @Param('id', new ParseUUIDPipe()) rideId: string,
    @Body(new ZodValidationPipe(avaliacaoSchema)) body: { score: number; comment?: string; tags?: string[] },
  ) {
    return this.rides.avaliar(userId, rideId, body);
  }
}

@ApiTags('Corridas - Motorista')
@ApiBearerAuth()
@Roles(UserRole.DRIVER, UserRole.ADMIN)
@UseGuards(DriverApprovedGuard)
@Controller('driver/rides')
export class DriverRidesController {
  constructor(
    private readonly rides: RidesService,
    private readonly push: PushService,
  ) {}

  /** Avisa o passageiro por push (Firebase) depois que deu certo. */
  private avisar(rideId: string, evento: Parameters<PushService['etapaParaPassageiro']>[1]) {
    void this.push.etapaParaPassageiro(rideId, evento).catch(() => undefined);
  }

  @Get('offers')
  @ApiOperation({ summary: 'Chamados abertos para este motorista (aguardar=25: espera ate 25 s por um novo)' })
  offers(@CurrentUser('driverId') driverId: string, @Query('aguardar') aguardar?: string) {
    const s = Math.max(0, Math.min(Number(aguardar) || 0, 25));
    return this.rides.chamados(driverId, s);
  }

  @Post(':id/accept')
  @ApiOperation({ summary: 'Aceita o chamado (o primeiro a aceitar leva)' })
  async accept(@CurrentUser('driverId') driverId: string, @Param('id') rideId: string) {
    const r = await this.rides.aceitar(driverId, rideId);
    this.avisar(rideId, 'ACEITA');
    return r;
  }

  @Post(':id/decline')
  @ApiOperation({ summary: 'Recusa o chamado e libera para outro motorista' })
  decline(@CurrentUser('driverId') driverId: string, @Param('id') rideId: string) {
    return this.rides.recusar(driverId, rideId);
  }

  @Post(':id/arriving')
  @ApiOperation({ summary: 'Avisa que saiu em direcao ao passageiro' })
  arriving(
    @CurrentUser('driverId') driverId: string,
    @Param('id') rideId: string,
    @Body(new ZodValidationPipe(posicaoOpcional)) body: never,
  ) {
    return this.rides.aCaminho(driverId, rideId, body);
  }

  @Post(':id/arrived')
  @ApiOperation({ summary: 'Avisa que chegou no ponto de embarque' })
  async arrived(
    @CurrentUser('driverId') driverId: string,
    @Param('id') rideId: string,
    @Body(new ZodValidationPipe(posicaoOpcional)) body: never,
  ) {
    const r = await this.rides.cheguei(driverId, rideId, body);
    this.avisar(rideId, 'CHEGOU');
    return r;
  }

  @Post(':id/start')
  @ApiOperation({ summary: 'Inicia a viagem com o passageiro a bordo' })
  async start(
    @CurrentUser('driverId') driverId: string,
    @Param('id') rideId: string,
    @Body(new ZodValidationPipe(inicioSchema)) body: z.output<typeof inicioSchema>,
  ) {
    const r = await this.rides.iniciar(driverId, rideId, body.onde, body.codigoEmbarque);
    this.avisar(rideId, 'INICIOU');
    return r;
  }

  @Post(':id/finish')
  @ApiOperation({ summary: 'Encerra a corrida; o servidor recalcula o valor e lanca na carteira' })
  async finish(
    @CurrentUser('driverId') driverId: string,
    @Param('id') rideId: string,
    @Body(new ZodValidationPipe(finishRideSchema)) body: never,
  ) {
    const r = await this.rides.finalizar(driverId, rideId, body);
    this.avisar(rideId, 'TERMINOU');
    return r;
  }

  @Post(':id/paradas/:sequencia/entregar')
  @ApiOperation({ summary: 'Entrega com varias paradas: confirma uma entrega do caminho com o codigo de quem recebeu' })
  async entregarParada(
    @CurrentUser('driverId') driverId: string,
    @Param('id', new ParseUUIDPipe()) rideId: string,
    @Param('sequencia') sequencia: string,
    @Body(new ZodValidationPipe(z.object({ codigoEntrega: z.string().trim().max(10).optional() }))) body: { codigoEntrega?: string },
  ) {
    const n = Number(sequencia);
    if (!Number.isInteger(n) || n < 1 || n > 10) throw BusinessException.validation('Parada inválida.');
    return this.rides.entregarParada(driverId, rideId, n, body.codigoEntrega);
  }

  @Post(':id/taximetro')
  @ApiOperation({ summary: 'Taximetro ao vivo: o que o celular mediu ate agora (o passageiro acompanha)' })
  taximetro(
    @CurrentUser('driverId') driverId: string,
    @Param('id', new ParseUUIDPipe()) rideId: string,
    @Body(new ZodValidationPipe(taximetroSchema)) body: { distanceMeters: number; stoppedSeconds?: number },
  ) {
    return this.rides.registrarTaximetro(driverId, rideId, body.distanceMeters, body.stoppedSeconds);
  }

  @Post(':id/cancel')
  @ApiOperation({ summary: 'Cancela a corrida que havia aceitado' })
  async cancel(
    @CurrentUser() user: AuthenticatedUser,
    @Param('id', new ParseUUIDPipe()) rideId: string,
    @Body(new ZodValidationPipe(cancelRideSchema)) body: never,
  ) {
    const r = await this.rides.cancelar(user.id, UserRole.DRIVER, rideId, body, user.driverId);
    this.avisar(rideId, 'CANCELADA');
    return r;
  }

  @Get('current')
  @ApiOperation({ summary: 'A corrida em andamento do motorista' })
  current(@CurrentUser() user: AuthenticatedUser) {
    return this.rides.atualDoMotorista(user.driverId ?? '', user.id);
  }

  @Get(':id/messages')
  @ApiOperation({ summary: 'Conversa da corrida (chat com o passageiro)' })
  mensagens(
    @CurrentUser() user: AuthenticatedUser,
    @Param('id', new ParseUUIDPipe()) rideId: string,
    @Query('depois') depois?: string,
  ) {
    return this.rides.mensagens(rideId, { userId: user.id, driverId: user.driverId }, depois);
  }

  @Post(':id/messages')
  @ApiOperation({ summary: 'Manda mensagem ao passageiro' })
  enviar(
    @CurrentUser() user: AuthenticatedUser,
    @Param('id', new ParseUUIDPipe()) rideId: string,
    @Body(new ZodValidationPipe(mensagemSchema)) body: { texto: string },
  ) {
    return this.rides.enviarMensagem(rideId, { userId: user.id, driverId: user.driverId }, body.texto);
  }

  @Post(':id/rate')
  @ApiOperation({ summary: 'Motorista avalia o passageiro (1 a 5 estrelas)' })
  ratePassenger(
    @CurrentUser() user: AuthenticatedUser,
    @Param('id', new ParseUUIDPipe()) id: string,
    @Body(new ZodValidationPipe(z.object({ score: z.number().int().min(1).max(5), tags: z.array(z.string().max(40)).max(10).optional() })))
    body: { score: number; tags?: string[] },
  ) {
    return this.rides.avaliarPassageiro(user.driverId ?? '', user.id, id, body);
  }

  @Get('history')
  @ApiOperation({ summary: 'Corridas anteriores do motorista' })
  history(@CurrentUser('driverId') driverId: string, @Query(new ZodValidationPipe(listRidesSchema)) query: never) {
    return this.rides.historico(driverId, UserRole.DRIVER, query);
  }
}

const cupomSchema = z.object({
  code: z
    .string()
    .trim()
    .toUpperCase()
    .regex(/^[A-Z0-9]{3,30}$/, 'Codigo com 3 a 30 letras e numeros, sem espacos.'),
  description: z.string().trim().max(200).optional(),
  discountType: z.enum(['PERCENT', 'FIXED']),
  discountValue: z.number().int().min(1).max(100_000),
  maxDiscountCents: z.number().int().min(1).max(100_000).optional(),
  minFareCents: z.number().int().min(0).max(100_000).default(0),
  maxUses: z.number().int().min(1).max(100_000).default(100),
  maxUsesPerUser: z.number().int().min(1).max(100).default(1),
  expiresAt: z.coerce.date().optional(),
});

/** Central: cupons de desconto (o desconto e pago pela plataforma ao motorista). */
@ApiTags('Admin - Cupons')
@ApiBearerAuth()
@Roles(UserRole.ADMIN)
@UseGuards(SoDonoGuard)
@Controller('admin/coupons')
export class AdminCuponsController {
  constructor(private readonly prisma: PrismaService) {}

  @Get()
  @ApiOperation({ summary: 'Todos os cupons' })
  async listar() {
    return { items: await this.prisma.coupon.findMany({ orderBy: { createdAt: 'desc' }, take: 200 }) };
  }

  @Post()
  @ApiOperation({ summary: 'Cria um cupom' })
  async criar(@Body(new ZodValidationPipe(cupomSchema)) body: z.infer<typeof cupomSchema>) {
    if (body.discountType === 'PERCENT' && body.discountValue > 100) {
      throw BusinessException.validation('Percentual de 1 a 100.');
    }
    const existe = await this.prisma.coupon.findUnique({ where: { code: body.code } });
    if (existe) throw BusinessException.conflict('Ja existe um cupom com este codigo.');
    return this.prisma.coupon.create({ data: body });
  }

  @Patch(':id')
  @ApiOperation({ summary: 'Liga ou desliga o cupom' })
  async alterar(
    @Param('id', new ParseUUIDPipe()) id: string,
    @Body(new ZodValidationPipe(z.object({ isActive: z.boolean() }))) body: { isActive: boolean },
  ) {
    return this.prisma.coupon.update({ where: { id }, data: { isActive: body.isActive } });
  }
}
