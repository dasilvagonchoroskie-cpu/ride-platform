import { Injectable, Logger } from '@nestjs/common';
import { Interval } from '@nestjs/schedule';
import { DocumentStatus, DriverStatus, OfferStatus, PayoutStatus, RideStatus, UserRole, UserStatus } from '@prisma/client';
import { haversineKm } from '@ride/shared';
import { BusinessException } from '../../common/errors/business.exception';
import { PrismaService } from '../../database/prisma.service';
import { RidesService } from '../rides/rides.service';
import { regrasDaCarteira, semSaldo } from '../painel-motorista/regras-carteira';
import { nomeDaForma, recebeEstaForma } from '../drivers/formas-de-pagamento';
import { situacaoDasFotos } from '../drivers/prazo-das-fotos';
import { PracasService } from '../pracas/pracas.service';
import { VehiclesService } from '../vehicles/vehicles.service';
import { avisarOfertaNova } from '../rides/ofertas-ao-vivo';
import { PushService } from '../../integrations/notifications/push.service';
import { CaixaDeEntradaService } from '../../integrations/notifications/caixa-de-entrada.service';
import { DadosPessoaisService } from './dados-pessoais.service';
import { PedidosExclusaoService } from './pedidos-exclusao.service';
import { encerrarComercios } from '../comercio/comercio.conta';
import { SessoesService } from '../auth/sessoes.service';
import { corridasAbertasDoPassageiro } from '../conta/corridas-abertas';
import { motoristasEmSos, servicoDa, servicosDasCorridas } from '../comercio/comercio.servico';
import { ehEntrega } from '../entregas/entregas.regras';

/** Conta criada pelo teste automatico (marcada no login com a chave de teste). */
export const eraTeste = (metadata: unknown): boolean =>
  !!metadata && typeof metadata === 'object' && (metadata as Record<string, unknown>).teste === true;

const HORA = 3_600_000;
const DIA = 24 * HORA;

/** Inicio do dia de hoje em Brasilia (UTC-3). */
function inicioDeHoje(): Date {
  const b = new Date(Date.now() - 3 * HORA);
  return new Date(Date.UTC(b.getUTCFullYear(), b.getUTCMonth(), b.getUTCDate(), 3));
}

const EM_ANDAMENTO: RideStatus[] = ['DRIVER_ASSIGNED', 'DRIVER_ARRIVING', 'DRIVER_WAITING', 'IN_PROGRESS'];
const ABERTAS: RideStatus[] = ['SCHEDULED', 'REQUESTED', 'SEARCHING', ...EM_ANDAMENTO];

export interface CorridaDoMotorista {
  contato: string;
  passengerName?: string;
  pickup: { address: string; latitude: number; longitude: number };
  dropoff?: { address: string; latitude: number; longitude: number };
}

export interface CorridaManual {
  passengerName: string;
  passengerPhone: string;
  pickup: { address: string; latitude: number; longitude: number };
  dropoff: { address: string; latitude: number; longitude: number };
  category: string;
  paymentMethodType: 'CASH' | 'PIX' | 'CREDIT_CARD' | 'DEBIT_CARD';
  driverId?: string;
  scheduledFor?: Date;
}

@Injectable()
export class CentralService {
  private readonly logger = new Logger(CentralService.name);

  constructor(
    private readonly prisma: PrismaService,
    private readonly rides: RidesService,
    private readonly dadosPessoais: DadosPessoaisService,
    private readonly pracas: PracasService,
    private readonly vehicles: VehiclesService,
    private readonly push: PushService,
    private readonly exclusoes: PedidosExclusaoService,
    private readonly caixa: CaixaDeEntradaService,
    private readonly sessoes: SessoesService,
  ) {}

  // ================= Visao geral =================

  /** [praca]: so a cidade (operador, ou o dono filtrando); null = todas. */
  async visaoGeral(praca: string | null = null) {
    const hoje = inicioDeHoje();
    const daPraca = await this.pracas.ondeCorridas(praca);
    const ids = await this.pracas.idsDeMotoristas(praca);
    const dosMotoristas = ids ? { id: { in: ids } } : {};
    // Contas de revisao da loja nunca entram nos numeros.
    const { usuarios: deRevisao } = await this.prisma.idsDeRevisao();
    const semRevisao = { passengerId: { notIn: deRevisao } };
    const sosDaPraca = await this.pracas.ondeSos(praca);
    const [ativas, concluidasHoje, online, ocupados, soma, sos, pendentes, ultimoPendente] = await Promise.all([
      this.prisma.ride.count({ where: { status: { in: ABERTAS.filter((s) => s !== 'SCHEDULED') }, ...daPraca, ...semRevisao } }),
      this.prisma.ride.count({ where: { status: RideStatus.COMPLETED, finishedAt: { gte: hoje }, ...daPraca, ...semRevisao } }),
      this.prisma.driver.count({ where: { isOnline: true, status: DriverStatus.APPROVED, userId: { notIn: deRevisao }, ...dosMotoristas } }),
      this.prisma.ride.count({ where: { status: { in: EM_ANDAMENTO }, ...daPraca, ...semRevisao } }),
      this.prisma.ride.aggregate({
        where: { status: RideStatus.COMPLETED, finishedAt: { gte: hoje }, ...daPraca, ...semRevisao },
        _sum: { finalFareCents: true, commissionCents: true },
      }),
      this.prisma.safetyEvent.count({ where: { type: 'PANIC_BUTTON', resolved: false, ...sosDaPraca } }),
      // Cadastros esperando a Central (o painel avisa quando chega um novo).
      // Cadastro sem cidade ainda (sem posicao) aparece para todos.
      this.prisma.driver.count({ where: { status: DriverStatus.PENDING, user: { deletedAt: null }, ...(await this.pendentesDa(praca)) } }),
      this.prisma.driver.findFirst({
        where: { status: DriverStatus.PENDING, user: { deletedAt: null }, ...(await this.pendentesDa(praca)) },
        orderBy: { createdAt: 'desc' },
        select: { id: true, createdAt: true, user: { select: { name: true, phone: true } } },
      }),
    ]);
    // Motorista ja aprovado que trocou a foto de perfil (ou outro documento):
    // a Central confere (o cadastro novo ja tem o aviso proprio acima).
    const ondeConferir = {
      status: DocumentStatus.PENDING,
      uploadedAt: { not: null },
      driver: { status: DriverStatus.APPROVED, user: { deletedAt: null }, ...dosMotoristas },
    };
    const [docsParaConferir, ultimoDoc, carrosParaConferir] = await Promise.all([
      this.prisma.driverDocument.count({ where: ondeConferir }),
      this.prisma.driverDocument.findFirst({
        where: ondeConferir,
        orderBy: { createdAt: 'desc' },
        select: { id: true, type: true, driverId: true, createdAt: true, driver: { select: { user: { select: { name: true } } } } },
      }),
      // Carro novo de motorista aprovado (09/10/2026): a Central confere.
      this.vehicles.paraConferir(ids),
    ]);
    // Categoria pedida pelo motorista (29/10/2026): a Central aprova ou recusa.
    const categoriasPedidas = await this.vehicles.categoriasParaConferir(ids);
    const paraConferir = docsParaConferir + carrosParaConferir.length;
    // Evandro (10/10/2026): toda aprovacao tem que avisar a Central. Pedidos
    // de mudanca de dados dos motoristas e saques pedidos.
    const doMotorista = ids ? { driverId: { in: ids } } : {};
    const [alteracoesTodas, saquesPedidos, ultimoSaque, exclusoes] = await Promise.all([
      this.dadosPessoais.pendentes(),
      this.prisma.payout.count({ where: { status: PayoutStatus.REQUESTED, ...doMotorista } }),
      this.prisma.payout.findFirst({
        where: { status: PayoutStatus.REQUESTED, ...doMotorista },
        orderBy: { requestedAt: 'desc' },
        select: { id: true, amountCents: true, requestedAt: true, driver: { select: { user: { select: { name: true } } } } },
      }),
      // Pedidos de exclusao de conta pela pagina da internet (11/10/2026).
      this.exclusoes.resumo(),
    ]);
    const alteracoes = ids ? alteracoesTodas.filter((a) => a.driverId && ids.includes(a.driverId)) : alteracoesTodas;
    const ultimaAlteracao = alteracoes[alteracoes.length - 1];
    // Ganho da Central hoje (Evandro, 09/10/2026: "ali tinha que aparecer o
    // faturamento da central, a comissao"): comissao das corridas + as
    // mensalidades cobradas hoje. O total das corridas (dos motoristas)
    // continua em revenueTodayCents.
    const mensalidadesHoje = await this.mensalidadesCobradas(hoje, ids);
    const comissaoHoje = soma._sum.commissionCents ?? 0;
    const carro = carrosParaConferir[0];
    const ultimoParaConferir =
      carro && (!ultimoDoc || (carro.createdAt ?? '') > ultimoDoc.createdAt.toISOString())
        ? { id: carro.id, type: 'VEHICLE', driverId: carro.driverId, createdAt: carro.createdAt, driver: { user: { name: carro.name } }, plate: carro.plate }
        : ultimoDoc
          ? { ...ultimoDoc, plate: null as string | null }
          : null;
    return {
      activeRides: ativas,
      completedToday: concluidasHoje,
      driversOnline: online,
      driversBusy: Math.min(ocupados, online),
      driversFree: Math.max(online - ocupados, 0),
      revenueTodayCents: soma._sum.finalFareCents ?? 0,
      commissionTodayCents: comissaoHoje,
      monthlyFeesTodayCents: mensalidadesHoje,
      centralRevenueTodayCents: comissaoHoje + mensalidadesHoje,
      sosActive: sos,
      driversPending: pendentes,
      latestPendingDriver: ultimoPendente
        ? {
            id: ultimoPendente.id,
            name: ultimoPendente.user?.name ?? null,
            phone: ultimoPendente.user?.phone ?? null,
            createdAt: ultimoPendente.createdAt,
          }
        : null,
      dataChangesPending: alteracoes.length,
      latestDataChange: ultimaAlteracao
        ? {
            id: `${ultimaAlteracao.userId}|${String(ultimaAlteracao.pedidaEm ?? '')}`,
            userId: ultimaAlteracao.userId,
            driverId: ultimaAlteracao.driverId,
            name: ultimaAlteracao.nome,
            createdAt: ultimaAlteracao.pedidaEm,
          }
        : null,
      payoutsPending: saquesPedidos,
      latestPayout: ultimoSaque
        ? {
            id: ultimoSaque.id,
            name: ultimoSaque.driver.user?.name ?? null,
            amountCents: ultimoSaque.amountCents,
            createdAt: ultimoSaque.requestedAt,
          }
        : null,
      accountDeletionsPending: exclusoes.total,
      latestAccountDeletion: exclusoes.ultimo,
      categoryRequestsPending: categoriasPedidas.length,
      latestCategoryRequest: categoriasPedidas[0]
        ? {
            id: categoriasPedidas[0].id,
            driverId: categoriasPedidas[0].driverId,
            name: categoriasPedidas[0].name,
            plate: categoriasPedidas[0].plate,
            categoria: categoriasPedidas[0].categoriaPedida,
            createdAt: categoriasPedidas[0].pedidaEm,
          }
        : null,
      documentsToReview: paraConferir,
      latestDocumentToReview: ultimoParaConferir
        ? {
            id: ultimoParaConferir.id,
            type: ultimoParaConferir.type,
            driverId: ultimoParaConferir.driverId,
            name: ultimoParaConferir.driver.user?.name ?? null,
            plate: ultimoParaConferir.plate,
            changed: !!carro && ultimoParaConferir.id === carro.id && carro.alterado,
            createdAt: ultimoParaConferir.createdAt,
          }
        : null,
    };
  }

  /** Pendentes da praca: os da cidade e os que ainda nao tem cidade. */
  private async pendentesDa(praca: string | null): Promise<{ id?: { in: string[] } }> {
    if (!praca) return {};
    const mapa = await this.pracas.mapaDeMotoristas();
    return { id: { in: [...mapa.entries()].filter(([, p]) => p === praca || p === null).map(([id]) => id) } };
  }

  // ================= Despacho =================

  private async ehContaDeTeste(userId: string): Promise<boolean> {
    const u = await this.prisma.user.findUnique({ where: { id: userId }, select: { metadata: true } });
    return (u?.metadata as { teste?: boolean } | null)?.teste === true;
  }

  /** Telefone (com DDD) ou e-mail -> filtro de busca da conta. */
  private contatoDoPassageiro(contato: string): { phone: string } | { email: string } {
    const c = contato.trim();
    if (c.includes('@')) return { email: c.toLowerCase() };
    const telefone = '+55' + c.replace(/\D/g, '').replace(/^55(?=\d{10,11}$)/, '');
    if (!/^\+55\d{10,11}$/.test(telefone)) {
      throw BusinessException.validation('Telefone invalido: use DDD + numero (ou o e-mail do passageiro).');
    }
    return { phone: telefone };
  }

  /** Motorista conferindo o passageiro: so o primeiro nome (nunca telefone ou e-mail). */
  async buscarPassageiroParaMotorista(contato: string) {
    const conta = await this.prisma.user.findFirst({ where: { ...this.contatoDoPassageiro(contato), deletedAt: null } });
    if (!conta) return { encontrado: false };
    if (conta.status === UserStatus.BLOCKED) {
      throw BusinessException.validation('Este passageiro esta bloqueado. Fale com a Central.');
    }
    return { encontrado: true, primeiroNome: (conta.name ?? '').trim().split(/\s+/)[0] || 'Passageiro' };
  }

  /**
   * Corrida lancada pelo motorista: acha (ou cria pelo telefone) o
   * passageiro, abre a corrida, entrega so para este motorista e ja marca
   * "cheguei" - falta so deslizar "Iniciar viagem". Comissao igual.
   */
  async criarCorridaDoMotorista(userId: string, input: CorridaDoMotorista) {
    const cadastro = await this.prisma.driver.findFirst({ where: { userId }, select: { id: true } });
    if (!cadastro) throw BusinessException.forbidden('Esta conta nao tem cadastro de motorista.');
    const driverId = cadastro.id;
    const filtro = this.contatoDoPassageiro(input.contato);
    let passageiro = await this.prisma.user.findFirst({ where: { ...filtro, deletedAt: null } });
    if (passageiro?.status === UserStatus.BLOCKED) {
      throw BusinessException.validation('Este passageiro esta bloqueado. Fale com a Central.');
    }
    if (passageiro?.id === userId) {
      throw BusinessException.validation('Use o telefone ou o e-mail do passageiro, nao o seu.');
    }
    const tinhaConta = !!passageiro;
    if (!passageiro) {
      if (!('phone' in filtro)) {
        throw BusinessException.validation('Nao achamos conta com este e-mail. Use o telefone do passageiro.');
      }
      const nome = input.passengerName?.trim() ?? '';
      if (nome.length < 2) throw BusinessException.validation('Informe o nome do passageiro.');
      passageiro = await this.prisma.user.create({
        data: {
          name: nome,
          phone: filtro.phone,
          role: UserRole.PASSENGER,
          status: UserStatus.ACTIVE,
          phoneVerifiedAt: null,
          // Motorista do teste automatico: o passageiro criado tambem e de teste.
          metadata: { criadoPeloMotorista: driverId, ...(await this.ehContaDeTeste(userId) ? { teste: true } : {}) } as never,
        },
      });
    }

    const criada = await this.rides.pedir(passageiro.id, {
      pickup: input.pickup,
      dropoff: input.dropoff,
      // Sem destino informado pelo motorista: vai pelo taximetro (etapa 3).
      semDestino: !input.dropoff,
      paymentMethodType: 'CASH',
    } as never, { semCodigoDeEmbarque: true });
    const rideId = (criada as { ride: { id: string } }).ride.id;
    await this.prisma.rideStatusHistory.create({
      data: { rideId, status: RideStatus.REQUESTED, actorId: userId, actorRole: UserRole.DRIVER, note: 'Corrida manual lancada pelo motorista.' },
    });
    try {
      await this.atribuir(userId, rideId, driverId);
      await this.rides.aceitar(driverId, rideId);
      await this.rides.cheguei(driverId, rideId, { latitude: input.pickup.latitude, longitude: input.pickup.longitude });
    } catch (erro) {
      // Nao deixa a corrida solta procurando outro motorista.
      await this.prisma.ride.update({
        where: { id: rideId },
        data: { status: RideStatus.CANCELLED_BY_SYSTEM, cancelledAt: new Date(), driverId: null, vehicleId: null },
      });
      throw erro;
    }
    return { rideId, passageiroTinhaConta: tinhaConta };
  }

  /** Corrida pedida por telefone: a Central preenche e a procura comeca. */
  async criarCorridaManual(adminId: string, input: CorridaManual) {
    const telefone = '+55' + input.passengerPhone.replace(/\D/g, '').replace(/^55(?=\d{10,11}$)/, '');
    if (!/^\+55\d{10,11}$/.test(telefone)) throw BusinessException.validation('Telefone do passageiro invalido (DDD + numero).');

    let passageiro = await this.prisma.user.findFirst({ where: { phone: telefone, deletedAt: null } });
    if (passageiro?.status === UserStatus.BLOCKED) {
      throw BusinessException.validation('Este passageiro esta bloqueado.');
    }
    if (!passageiro) {
      passageiro = await this.prisma.user.create({
        data: {
          name: input.passengerName.trim(),
          phone: telefone,
          role: UserRole.PASSENGER,
          status: UserStatus.ACTIVE,
          phoneVerifiedAt: null,
          metadata: { criadoPelaCentral: true } as never,
        },
      });
    }

    const criada = await this.rides.pedir(passageiro.id, {
      pickup: input.pickup,
      dropoff: input.dropoff,
      paymentMethodType: input.paymentMethodType,
      category: input.category,
      scheduledFor: input.scheduledFor,
    } as never, { semCodigoDeEmbarque: true });
    const rideId = (criada as { ride: { id: string } }).ride.id;
    await this.prisma.rideStatusHistory.create({
      data: { rideId, status: RideStatus.REQUESTED, actorId: adminId, actorRole: UserRole.ADMIN, note: 'Corrida criada pela Central.' },
    });
    if (input.driverId && !input.scheduledFor) await this.atribuir(adminId, rideId, input.driverId);
    return { rideId };
  }

  /**
   * Atribuir (ou reatribuir): o chamado vai SO para este motorista, com o
   * alarme dele tocando. Se ele nao aceitar em 60 s, a procura volta a
   * chamar os motoristas mais perto.
   */
  async atribuir(adminId: string, rideId: string, driverId: string) {
    const corrida = await this.prisma.ride.findUnique({ where: { id: rideId } });
    if (!corrida) throw BusinessException.notFound('Corrida nao encontrada.');
    if (corrida.status === RideStatus.IN_PROGRESS) {
      throw BusinessException.validation('A viagem ja comecou; nao da para trocar o motorista.');
    }
    if (!ABERTAS.includes(corrida.status)) throw BusinessException.validation('Esta corrida ja terminou.');
    if (corrida.driverId === driverId) throw BusinessException.validation('Este motorista ja esta com a corrida.');

    const motorista = await this.prisma.driver.findUnique({
      where: { id: driverId },
      include: { location: true, vehicles: { where: { isActive: true }, take: 1 }, user: { select: { name: true, metadata: true } } },
    });
    if (!motorista || motorista.status !== DriverStatus.APPROVED) throw BusinessException.validation('Motorista nao aprovado.');
    // Mesma conta no app do passageiro e no do motorista: ninguem leva a
    // propria corrida (evita fraude com cupom e confusao na avaliacao).
    if (motorista.userId === corrida.passengerId) {
      throw BusinessException.validation(
        `${motorista.user.name} e a mesma conta do passageiro desta corrida. Para testar, peça a corrida com outro numero ou e-mail no app do passageiro.`,
      );
    }
    if (!motorista.isOnline) throw BusinessException.validation(`${motorista.user.name} esta desconectado.`);
    if (!motorista.vehicles[0]) throw BusinessException.validation(`${motorista.user.name} esta sem veiculo liberado.`);
    // Requisicao de continuidade (11/11/2026): como no despacho automatico,
    // corrida de teste nunca vai para motorista de verdade (nem o contrario).
    const [corridaDeTeste, motoristaDeTeste] = await Promise.all([
      this.prisma.contaDeTeste(corrida.passengerId),
      this.prisma.contaDeTeste(motorista.userId),
    ]);
    if (corridaDeTeste !== motoristaDeTeste) {
      throw BusinessException.validation(
        corridaDeTeste ? 'Corrida de teste so vai para motorista de teste.' : 'Motorista de teste nao recebe corrida de verdade.',
      );
    }

    if (!recebeEstaForma(motorista.user.metadata, corrida.paymentMethodType)) {
      throw BusinessException.validation(
        `${motorista.user.name} nao recebe ${nomeDaForma(corrida.paymentMethodType)}. Escolha outro motorista.`,
      );
    }

    if ((await situacaoDasFotos(this.prisma, [driverId])).get(driverId)?.atrasado) {
      throw BusinessException.validation(
        `${motorista.user.name} passou do prazo para enviar as fotos dos documentos. Veja no cadastro dele.`,
      );
    }

    const regras = await regrasDaCarteira(this.prisma);
    if (regras.bloquear) {
      const w = await this.prisma.wallet.findUnique({ where: { driverId } });
      if (semSaldo(w?.balanceCents ?? 0, regras.minimoCents)) {
        throw BusinessException.validation(`${motorista.user.name} está sem saldo na carteira. Faça a recarga antes de enviar corridas.`);
      }
    }

    const ocupado = await this.prisma.ride.count({ where: { driverId, status: { in: EM_ANDAMENTO } } });
    if (ocupado > 0) throw BusinessException.validation(`${motorista.user.name} esta em outra corrida.`);

    const anterior = corrida.driverId;
    await this.prisma.withTransaction(async (tx) => {
      // So troca se a corrida nao terminou, nao comecou e segue com quem foi lido.
      const mudou = await tx.ride.updateMany({
        where: { id: rideId, status: { in: ABERTAS.filter((s) => s !== RideStatus.IN_PROGRESS) }, driverId: corrida.driverId },
        data: {
          status: RideStatus.SEARCHING,
          driverId: null,
          vehicleId: null,
          acceptedAt: null,
          requestedAt: new Date(),
          // Entrega mantem a categoria de ENTREGA: e ela que liga a conferencia do
          // codigo de entrega e a confirmacao da coleta. Trocar pela do carro
          // desligaria essas conferencias (12/11/2026).
          category: ehEntrega(corrida.category) ? corrida.category : (motorista.vehicles[0]?.category ?? corrida.category),
        },
      });
      if (mudou.count !== 1) throw BusinessException.validation('Esta corrida acabou de mudar. Atualize a tela.');
      if (anterior) {
        await tx.driverLocation.updateMany({ where: { driverId: anterior }, data: { isAvailable: true } });
      }
      await tx.rideOffer.updateMany({
        where: { rideId, status: OfferStatus.PENDING },
        data: { status: OfferStatus.EXPIRED, respondedAt: new Date() },
      });
      await tx.rideOffer.upsert({
        where: { rideId_driverId: { rideId, driverId } },
        create: { rideId, driverId, distanceKm: 0, etaSeconds: 300, expiresAt: new Date(Date.now() + 60_000) },
        update: { status: OfferStatus.PENDING, expiresAt: new Date(Date.now() + 60_000), respondedAt: null },
      });
      await tx.rideStatusHistory.create({
        data: {
          rideId,
          status: RideStatus.SEARCHING,
          actorId: adminId,
          actorRole: UserRole.ADMIN,
          note: anterior ? `Central reatribuiu para ${motorista.user.name}.` : `Central enviou para ${motorista.user.name}.`,
        },
      });
    });
    // O celular do motorista que esta esperando recebe na hora.
    avisarOfertaNova(driverId);
    void this.push.chamadoParaMotorista(driverId).catch(() => undefined);
    return { ok: true, driverName: motorista.user.name };
  }

  async cancelar(adminId: string, rideId: string, motivo: string) {
    return this.rides.cancelar(adminId, UserRole.ADMIN, rideId, { reason: motivo || 'Cancelada pela Central.' });
  }

  /** Motoristas online e livres, do mais perto ao mais longe do embarque. */
  /**
   * Motoristas para o despacho (so os online) ou para o mapa da Central
   * ([todos]: tambem os offline, cinza, na ultima posicao conhecida —
   * Evandro, 08/10/2026: "o carro some do mapa quando fica offline").
   */
  async livresPerto(lat: number, lng: number, todos = false, praca: string | null = null) {
    const ids = await this.pracas.idsDeMotoristas(praca);
    const lista = await this.prisma.driver.findMany({
      where: {
        status: DriverStatus.APPROVED,
        ...(todos ? { location: { isNot: null } } : { isOnline: true }),
        ...(ids ? { id: { in: ids } } : {}),
      },
      include: {
        user: { select: { name: true, phone: true } },
        location: true,
        vehicles: { where: { isActive: true }, take: 1 },
      },
      take: 200,
    });
    const emCorrida = await this.prisma.ride.findMany({
      where: { status: { in: EM_ANDAMENTO } },
      select: { id: true, code: true, status: true, driverId: true },
    });
    const ocupados = new Set(emCorrida.map((r) => r.driverId));
    const corridaDo = new Map(emCorrida.filter((r) => r.driverId).map((r) => [r.driverId as string, r]));
    // Tipo de servico vem do banco (pedido do Comercio ligado a corrida), nunca da descricao.
    const servicos = await servicosDasCorridas(this.prisma, emCorrida.map((r) => r.id));
    const emSos = await motoristasEmSos(this.prisma);
    const posicoes = await this.prisma.$queryRaw<
      Array<{ driverId: string; latitude: number; longitude: number; lastSeenAt: Date | null }>
    >`
      SELECT driver_id AS "driverId", ST_Y(location::geometry) AS latitude, ST_X(location::geometry) AS longitude,
             last_seen_at AS "lastSeenAt"
      FROM driver_locations WHERE is_online = TRUE OR ${todos}
    `;
    const pos = new Map(posicoes.map((p) => [p.driverId, p]));
    return lista
      .map((m) => {
        const p = pos.get(m.id);
        return {
          driverId: m.id,
          name: m.user.name,
          phone: m.user.phone,
          busy: ocupados.has(m.id),
          vehicle: m.vehicles[0] ? `${m.vehicles[0].brand} ${m.vehicles[0].model} ${m.vehicles[0].color}` : '',
          plate: m.vehicles[0]?.plate ?? '',
          category: m.vehicles[0]?.category ?? 'CARRO',
          distanceKm: p ? Math.round(haversineKm({ latitude: lat, longitude: lng }, p) * 10) / 10 : null,
          latitude: p ? Number(p.latitude) : null,
          longitude: p ? Number(p.longitude) : null,
          rating: Number(m.ratingAvg),
          online: m.isOnline,
          lastSeenAt: p?.lastSeenAt ?? null,
          ...this.servicoDoMotorista(corridaDo.get(m.id), servicos),
          sos: emSos.has(m.id),
        };
      })
      .sort((a, b) => Number(b.online) - Number(a.online) || (a.distanceKm ?? 9999) - (b.distanceKm ?? 9999));
  }

  /** O que o motorista esta fazendo agora: passageiro ou entrega (Comercio), com a corrida e a loja. */
  private servicoDoMotorista(
    corrida: { id: string; code: string; status: string } | undefined,
    servicos: Awaited<ReturnType<typeof servicosDasCorridas>>,
  ) {
    if (!corrida) return { servico: null, origemDoServico: null, comercio: null, corrida: null };
    const s = servicoDa(servicos, corrida.id);
    return {
      servico: s.servico,
      origemDoServico: s.origem,
      comercio: s.comercio,
      corrida: { id: corrida.id, code: corrida.code, status: corrida.status },
    };
  }

  // ================= Motoristas =================

  async modeloFinanceiro(
    driverId: string,
    input: { financeModel: string; commissionPercent?: number; fixedFeeCents?: number; monthlyFeeCents?: number },
  ) {
    const dados: Record<string, unknown> = { financeModel: input.financeModel };
    if (input.financeModel === 'PERCENTUAL') {
      if (input.commissionPercent == null) throw BusinessException.validation('Informe a comissao (%).');
      dados.customCommissionPercent = input.commissionPercent;
    }
    if (input.financeModel === 'TAXA_FIXA') {
      if (!input.fixedFeeCents) throw BusinessException.validation('Informe a taxa fixa por corrida.');
      dados.fixedFeeCents = input.fixedFeeCents;
    }
    if (input.financeModel === 'MENSALIDADE') {
      if (!input.monthlyFeeCents) throw BusinessException.validation('Informe o valor da mensalidade.');
      const atual = await this.prisma.driver.findUnique({ where: { id: driverId } });
      dados.monthlyFeeCents = input.monthlyFeeCents;
      // Mudou para mensalidade agora: a primeira e cobrada na rotina.
      if (atual?.financeModel !== 'MENSALIDADE') dados.monthlyPaidUntil = null;
    }
    return this.prisma.driver.update({
      where: { id: driverId },
      data: dados as never,
      select: {
        id: true,
        financeModel: true,
        customCommissionPercent: true,
        fixedFeeCents: true,
        monthlyFeeCents: true,
        monthlyPaidUntil: true,
      },
    });
  }

  async categoriaDoVeiculo(driverId: string, categoria: string, quem = 'central') {
    const ativos = await this.prisma.vehicle.findMany({ where: { driverId, isActive: true }, select: { id: true } });
    if (ativos.length === 0) throw BusinessException.validation('Este motorista nao tem veiculo ativo.');
    // Vale na hora e tira o pedido de categoria que estivesse esperando.
    const c = await this.vehicles.definirCategoria(ativos.map((v) => v.id), categoria, quem);
    return { ok: true, category: c };
  }

  /**
   * Mensalidades descontadas das carteiras desde [desde] (motoristas da
   * cidade, quando [ids] vem). A cobranca grava um ajuste negativo com a
   * descricao "Mensalidade ate ...".
   */
  private async mensalidadesCobradas(desde: Date, ids: string[] | null): Promise<number> {
    const r = await this.prisma.walletTransaction.aggregate({
      where: {
        createdAt: { gte: desde },
        type: 'ADJUSTMENT',
        amountCents: { lt: 0 },
        description: { startsWith: 'Mensalidade' },
        ...(ids ? { wallet: { driverId: { in: ids } } } : {}),
      },
      _sum: { amountCents: true },
    });
    return Math.abs(r._sum.amountCents ?? 0);
  }

  /** Mensalidade: a cada hora confere quem venceu e desconta da carteira. */
  private ultimaMensalidade = 0;
  @Interval(60_000)
  async cobrarMensalidades(): Promise<void> {
    if (Date.now() - this.ultimaMensalidade < HORA / 4) return;
    this.ultimaMensalidade = Date.now();
    try {
      const vencidos = await this.prisma.driver.findMany({
        where: {
          financeModel: 'MENSALIDADE',
          monthlyFeeCents: { gt: 0 },
          OR: [{ monthlyPaidUntil: null }, { monthlyPaidUntil: { lt: new Date() } }],
        },
        take: 100,
      });
      for (const d of vencidos) {
        const valor = d.monthlyFeeCents ?? 0;
        const base = d.monthlyPaidUntil && d.monthlyPaidUntil.getTime() > Date.now() - 31 * DIA ? d.monthlyPaidUntil : new Date();
        const ate = new Date(base);
        ate.setMonth(ate.getMonth() + 1);
        await this.prisma.withTransaction(async (tx) => {
          const w = await tx.wallet.upsert({ where: { driverId: d.id }, update: {}, create: { driverId: d.id } });
          const { balanceCents: saldo } = await tx.wallet.update({ where: { id: w.id }, data: { balanceCents: { decrement: valor } } });
          await tx.walletTransaction.create({
            data: {
              walletId: w.id,
              type: 'ADJUSTMENT',
              amountCents: -valor,
              balanceAfterCents: saldo,
              description: `Mensalidade ate ${ate.toLocaleDateString('pt-BR', { timeZone: 'America/Sao_Paulo' })}`,
            },
          });
          await tx.driver.update({ where: { id: d.id }, data: { monthlyPaidUntil: ate } });
        });
      }
    } catch (e) {
      this.logger.error(`Mensalidades: ${(e as Error).message}`);
    }
  }

  // ================= Passageiros =================

  async passageiros(busca?: string, status?: UserStatus) {
    const termo = busca?.trim();
    const digitos = termo?.replace(/\D/g, '');
    const itens = await this.prisma.user.findMany({
      where: {
        role: UserRole.PASSENGER,
        deletedAt: null,
        ...(status ? { status } : {}),
        ...(termo
          ? {
              OR: [
                { name: { contains: termo, mode: 'insensitive' } },
                ...(digitos && digitos.length >= 3 ? [{ phone: { contains: digitos } }] : []),
                { email: { contains: termo, mode: 'insensitive' } },
              ],
            }
          : {}),
      },
      orderBy: { createdAt: 'desc' },
      take: 100,
      select: {
        id: true,
        name: true,
        phone: true,
        email: true,
        status: true,
        blockedReason: true,
        createdAt: true,
        _count: { select: { ridesAsPassenger: true } },
      },
    });
    return { items: itens.map(({ _count, ...u }) => ({ ...u, rides: _count.ridesAsPassenger })) };
  }

  async bloquearPassageiro(adminId: string, userId: string, bloquear: boolean, motivo: string) {
    const u = await this.prisma.user.findUnique({ where: { id: userId } });
    if (!u) throw BusinessException.notFound('Passageiro nao encontrado.');
    if (u.role === UserRole.ADMIN) throw BusinessException.forbidden('Nao e possivel bloquear um administrador.');
    if (!motivo.trim()) throw BusinessException.validation('Escreva o motivo.');
    await this.prisma.withTransaction(async (tx) => {
      await tx.user.update({
        where: { id: userId },
        data: { status: bloquear ? UserStatus.BLOCKED : UserStatus.ACTIVE, blockedReason: bloquear ? motivo : null },
      });
      if (bloquear) {
        await tx.refreshToken.updateMany({ where: { userId, revokedAt: null }, data: { revokedAt: new Date() } });
      }
      await tx.auditLog.create({
        data: {
          actorId: adminId,
          actorRole: UserRole.ADMIN,
          action: bloquear ? 'BLOQUEIO' : 'DESBLOQUEIO',
          entity: 'user',
          entityId: userId,
          after: { motivo } as never,
        },
      });
    });
    return this.historicoDoUsuario(userId);
  }

  /**
   * Excluir passageiro (Evandro, 09/10/2026: "nao ficar guardando lista de
   * passageiros que nao usam mais a plataforma", e os de teste).
   *  - sem corridas nem avaliacoes/pagamentos/SOS: a conta sai de vez;
   *  - com historico: os dados pessoais sao apagados (nome, telefone, e-mail,
   *    CPF, foto, enderecos) e as corridas continuam no financeiro, sem a pessoa.
   * Conta que tambem e de motorista sai pela aba Motoristas.
   */
  async excluirPassageiros(ids: string[], adminId: string) {
    const itens: Array<{ id: string; resultado?: 'APAGADO' | 'ANONIMIZADO'; corridas?: number; erro?: string }> = [];
    for (const id of ids) {
      try {
        itens.push(await this.excluirPassageiro(id, adminId));
      } catch (e) {
        itens.push({ id, erro: (e as Error).message });
      }
    }
    return { excluidos: itens.filter((i) => !i.erro).length, itens };
  }

  async excluirPassageiro(userId: string, adminId: string, papel: UserRole = UserRole.ADMIN) {
    const u = await this.prisma.user.findUnique({
      where: { id: userId },
      select: { id: true, name: true, role: true, deletedAt: true, metadata: true, driver: { select: { id: true } } },
    });
    if (!u || u.deletedAt) throw BusinessException.notFound('Passageiro nao encontrado (ja excluido?).');
    if (u.role === UserRole.ADMIN) throw BusinessException.validation(`${u.name}: conta da Central nao sai aqui.`);
    if (u.driver) throw BusinessException.validation(`${u.name} tambem e motorista: exclua pela aba Motoristas.`);
    const emCorrida = await corridasAbertasDoPassageiro(this.prisma, userId);
    if (emCorrida > 0) throw BusinessException.conflict(`${u.name} tem corrida em andamento ou agendada.`);
    // Quarto aplicativo: o cadastro da loja nao trava a exclusao nem guarda dados da pessoa.
    await encerrarComercios(this.prisma, [userId], {}, (m) => this.logger.warn(m));
    const [corridas, pagamentos, avaliacoes, alertas] = await Promise.all([
      this.prisma.ride.count({ where: { passengerId: userId } }),
      this.prisma.payment.count({ where: { payerId: userId } }),
      this.prisma.rating.count({ where: { OR: [{ authorId: userId }, { targetId: userId }] } }),
      this.prisma.safetyEvent.count({ where: { userId } }),
    ]);
    let resultado: 'APAGADO' | 'ANONIMIZADO' = 'ANONIMIZADO';
    if (corridas + pagamentos + avaliacoes + alertas === 0) {
      try {
        await this.prisma.withTransaction(async (tx) => {
          await tx.arquivo.deleteMany({ where: { ownerId: userId } });
          await tx.user.delete({ where: { id: userId } });
        });
        resultado = 'APAGADO';
      } catch (e) {
        this.logger.warn(`Passageiro ${userId}: nao saiu de vez (${(e as Error).message}); apagando os dados pessoais.`);
      }
    }
    if (resultado === 'ANONIMIZADO') {
      await this.prisma.withTransaction(async (tx) => {
        await tx.arquivo.deleteMany({ where: { ownerId: userId } });
        await tx.refreshToken.deleteMany({ where: { userId } });
        await tx.device.deleteMany({ where: { userId } });
        await tx.userAddress.deleteMany({ where: { userId } });
        await tx.paymentMethod.deleteMany({ where: { userId } });
        await tx.notification.deleteMany({ where: { userId } });
        await tx.user.update({
          where: { id: userId },
          data: {
            status: UserStatus.DELETED,
            name: 'Passageiro excluido',
            email: null,
            phone: `excl-${userId.replace(/-/g, '').slice(0, 15)}`,
            cpf: null,
            birthDate: null,
            passwordHash: null,
            avatarUrl: null,
            // Conta do teste automatico continua marcada (a limpeza do teste
            // apaga o resto); conta de verdade fica sem nada.
            metadata: eraTeste(u.metadata) ? { teste: true } : {},
            blockedReason: 'Conta excluida pela Central.',
            deletedAt: new Date(),
          },
        });
      });
    }
    this.sessoes.esquecer(userId);
    await this.prisma.auditLog.create({
      data: {
        actorId: papel === UserRole.ADMIN ? adminId : null,
        actorRole: papel,
        action: 'PASSENGER_DELETED',
        entity: 'user',
        entityId: resultado === 'APAGADO' ? null : userId,
        after: { resultado, corridas } as never,
      },
    });
    this.logger.log(`Passageiro ${userId} excluido pela Central (${resultado}, ${corridas} corrida(s)) por ${adminId}`);
    return { id: userId, resultado, corridas };
  }

  async historicoDoUsuario(userId: string) {
    const u = await this.prisma.user.findUnique({ where: { id: userId }, select: { id: true, status: true, name: true } });
    if (!u) throw BusinessException.notFound('Usuario nao encontrado.');
    const logs = await this.prisma.auditLog.findMany({
      where: { entity: 'user', entityId: userId, action: { in: ['BLOQUEIO', 'DESBLOQUEIO'] } },
      orderBy: { createdAt: 'desc' },
      take: 50,
      include: { actor: { select: { name: true } } },
    });
    return {
      ...u,
      history: logs.map((l) => ({
        action: l.action,
        reason: (l.after as { motivo?: string } | null)?.motivo ?? '',
        by: l.actor?.name ?? 'Central',
        at: l.createdAt,
      })),
    };
  }

  // ================= Saques (PIX) =================

  async pedirSaque(userId: string, valorCents: number, chavePix?: string) {
    const d = await this.prisma.driver.findUnique({ where: { userId }, include: { wallet: true } });
    if (!d) throw BusinessException.forbidden('So motorista pede saque.');
    const chave = (chavePix ?? d.pixKey ?? '').trim();
    if (!chave) throw BusinessException.validation('Informe a chave PIX.');
    const saldo = d.wallet?.balanceCents ?? 0;
    if (valorCents <= 0 || valorCents > saldo) throw BusinessException.validation('Valor maior que o saldo da carteira.');
    const aberto = await this.prisma.payout.count({ where: { driverId: d.id, status: { in: ['REQUESTED', 'PROCESSING'] } } });
    if (aberto > 0) throw BusinessException.validation('Ja existe um saque esperando a Central.');
    if (chavePix && chavePix !== d.pixKey) await this.prisma.driver.update({ where: { id: d.id }, data: { pixKey: chave } });
    return this.prisma.payout.create({ data: { driverId: d.id, amountCents: valorCents, pixKey: chave, provider: 'manual' } });
  }

  async meusSaques(userId: string) {
    const d = await this.prisma.driver.findUnique({ where: { userId }, select: { id: true } });
    if (!d) return { items: [] };
    return { items: await this.prisma.payout.findMany({ where: { driverId: d.id }, orderBy: { requestedAt: 'desc' }, take: 30 }) };
  }

  async saques(status?: PayoutStatus, praca: string | null = null) {
    const ids = await this.pracas.idsDeMotoristas(praca);
    const itens = await this.prisma.payout.findMany({
      where: { ...(status ? { status } : {}), ...(ids ? { driverId: { in: ids } } : {}) },
      orderBy: { requestedAt: 'desc' },
      take: 100,
      include: { driver: { include: { user: { select: { name: true, phone: true } }, wallet: true } } },
    });
    return {
      items: itens.map((p) => ({
        id: p.id,
        driverId: p.driverId,
        driverName: p.driver.user.name,
        driverPhone: p.driver.user.phone,
        pixKey: p.pixKey,
        amountCents: p.amountCents,
        balanceCents: p.driver.wallet?.balanceCents ?? 0,
        status: p.status,
        failureReason: p.failureReason,
        requestedAt: p.requestedAt,
        processedAt: p.processedAt,
      })),
    };
  }

  /** Central confirma que fez o PIX (desconta da carteira) ou recusa. */
  async decidirSaque(adminId: string, payoutId: string, pago: boolean, motivo?: string) {
    const p = await this.prisma.payout.findUnique({ where: { id: payoutId } });
    if (!p) throw BusinessException.notFound('Saque nao encontrado.');
    if (p.status !== 'REQUESTED' && p.status !== 'PROCESSING') throw BusinessException.validation('Este saque ja foi decidido.');
    const valor = (p.amountCents / 100).toLocaleString('pt-BR', { style: 'currency', currency: 'BRL' }).replace(/\u00a0/g, ' ');
    if (!pago) {
      const recusado = await this.prisma.payout.updateMany({
        where: { id: payoutId, status: p.status },
        data: { status: 'FAILED', failureReason: motivo?.trim() || 'Recusado pela Central.', processedAt: new Date() },
      });
      if (recusado.count !== 1) throw BusinessException.validation('Este saque ja foi decidido.');
      const r = await this.prisma.payout.findUniqueOrThrow({ where: { id: payoutId } });
      await this.caixa.avisarMotorista(p.driverId, 'Saque recusado', `${valor}: ${r.failureReason}`, { tipo: 'saque', abrir: 'saques' });
      return r;
    }
    const feito = await this.prisma.withTransaction(async (tx) => {
      // Marca o saque e depois debita.
      const pego = await tx.payout.updateMany({
        where: { id: payoutId, status: p.status },
        data: { status: 'PAID', processedAt: new Date() },
      });
      if (pego.count !== 1) throw BusinessException.validation('Este saque ja foi decidido.');
      const w = await tx.wallet.upsert({ where: { driverId: p.driverId }, update: {}, create: { driverId: p.driverId } });
      const debitado = await tx.wallet.updateMany({
        where: { id: w.id, balanceCents: { gte: p.amountCents } },
        data: { balanceCents: { decrement: p.amountCents } },
      });
      if (debitado.count !== 1) throw BusinessException.validation('Saldo da carteira ficou menor que o saque.');
      const { balanceCents: saldo } = await tx.wallet.findUniqueOrThrow({ where: { id: w.id } });
      await tx.walletTransaction.create({
        data: {
          walletId: w.id,
          type: 'PAYOUT',
          amountCents: -p.amountCents,
          balanceAfterCents: saldo,
          payoutId: p.id,
          description: `Saque PIX para ${p.pixKey ?? ''}`.slice(0, 200),
        },
      });
      await tx.auditLog.create({
        data: { actorId: adminId, actorRole: UserRole.ADMIN, action: 'SAQUE_PAGO', entity: 'payout', entityId: p.id },
      });
      return tx.payout.findUniqueOrThrow({ where: { id: payoutId } });
    });
    await this.caixa.avisarMotorista(p.driverId, 'Saque pago', `A Central fez o PIX de ${valor}.`, { tipo: 'saque', abrir: 'saques' });
    return feito;
  }

  // ================= Relatorio financeiro =================

  async financeiro(dias: number, praca: string | null = null) {
    const desde = new Date(inicioDeHoje().getTime() - (Math.max(dias, 1) - 1) * DIA);
    const daPraca = await this.pracas.ondeCorridas(praca);
    const ids = await this.pracas.idsDeMotoristas(praca);
    const { usuarios: deRevisao } = await this.prisma.idsDeRevisao();
    const concluidas = await this.prisma.ride.groupBy({
      by: ['paymentMethodType'],
      where: { status: RideStatus.COMPLETED, finishedAt: { gte: desde }, ...daPraca, passengerId: { notIn: deRevisao } },
      _sum: { finalFareCents: true, commissionCents: true, discountCents: true },
      _count: { _all: true },
    });
    const pagos = await this.prisma.payout.aggregate({
      where: { status: 'PAID', processedAt: { gte: desde }, ...(ids ? { driverId: { in: ids } } : {}) },
      _sum: { amountCents: true },
      _count: { _all: true },
    });
    const creditos = await this.prisma.walletTransaction.aggregate({
      where: {
        createdAt: { gte: desde },
        type: 'ADJUSTMENT',
        amountCents: { gt: 0 },
        ...(ids ? { wallet: { driverId: { in: ids } } } : {}),
      },
      _sum: { amountCents: true },
    });
    const mensalidades = await this.mensalidadesCobradas(desde, ids);
    const porForma = concluidas.map((c) => ({
      paymentMethodType: c.paymentMethodType,
      rides: c._count._all,
      totalCents: (c._sum.finalFareCents ?? 0) - (c._sum.discountCents ?? 0),
      commissionCents: c._sum.commissionCents ?? 0,
      couponCents: c._sum.discountCents ?? 0,
    }));
    const soma = (f: (x: (typeof porForma)[number]) => number) => porForma.reduce((t, x) => t + f(x), 0);
    return {
      since: desde,
      byPaymentMethod: porForma,
      cashCents: soma((x) => (x.paymentMethodType === 'CASH' ? x.totalCents : 0)),
      pixAndAppCents: soma((x) => (x.paymentMethodType !== 'CASH' ? x.totalCents : 0)),
      totalCents: soma((x) => x.totalCents),
      commissionCents: soma((x) => x.commissionCents),
      monthlyFeesCents: mensalidades,
      // Ganho da Central no periodo: comissoes + mensalidades.
      centralRevenueCents: soma((x) => x.commissionCents) + mensalidades,
      couponCents: soma((x) => x.couponCents),
      rides: soma((x) => x.rides),
      payoutsPaidCents: pagos._sum.amountCents ?? 0,
      payoutsPaid: pagos._count._all,
      creditsSoldCents: creditos._sum.amountCents ?? 0,
    };
  }

  // ================= SOS =================

  async acionarSos(userId: string, input: { latitude?: number; longitude?: number; rideId?: string; posicaoAntiga?: boolean }) {
    const tem = input.latitude !== undefined && input.longitude !== undefined;
    const antiga = tem && input.posicaoAntiga === true;
    const posicao = tem ? { latitude: input.latitude, longitude: input.longitude } : {};
    const metadata = { atualizadoEm: new Date().toISOString(), ...(antiga ? { posicaoAntiga: true } : {}) } as never;
    const aberto = await this.prisma.safetyEvent.findFirst({
      where: { userId, type: 'PANIC_BUTTON', resolved: false, createdAt: { gt: new Date(Date.now() - 2 * HORA) } },
    });
    const d = await this.prisma.driver.findUnique({ where: { userId }, select: { id: true } });
    const minhas = [{ passengerId: userId }, ...(d ? [{ driverId: d.id }] : [])];
    // A corrida que o app mandou, se for de quem apertou; senao, a que esta em andamento.
    let rideId: string | null = null;
    if (input.rideId) {
      const dele = await this.prisma.ride.findFirst({ where: { id: input.rideId, OR: minhas }, select: { id: true } });
      rideId = dele?.id ?? null;
    }
    if (!rideId) {
      const r = await this.prisma.ride.findFirst({ where: { status: { in: EM_ANDAMENTO }, OR: minhas }, select: { id: true } });
      rideId = r?.id ?? null;
    }
    if (aberto) {
      // Apertou de novo: uma posicao antiga (ou nenhuma) nao apaga a que ja ha.
      const trocar = tem && (!antiga || aberto.latitude == null);
      return this.prisma.safetyEvent.update({
        where: { id: aberto.id },
        data: { ...(trocar ? { ...posicao, metadata } : {}), rideId: aberto.rideId ?? rideId },
      });
    }
    return this.prisma.safetyEvent.create({
      data: { userId, type: 'PANIC_BUTTON', ...posicao, rideId, metadata },
    });
  }

  async posicaoSos(userId: string, id: string, input: { latitude?: number; longitude?: number }) {
    const e = await this.prisma.safetyEvent.findUnique({ where: { id } });
    if (!e || e.userId !== userId) throw BusinessException.notFound('Alerta nao encontrado.');
    if (e.resolved) return { resolved: true };
    if (input.latitude === undefined || input.longitude === undefined) return { resolved: false };
    await this.prisma.safetyEvent.update({
      where: { id },
      data: { latitude: input.latitude, longitude: input.longitude, metadata: { atualizadoEm: new Date().toISOString() } as never },
    });
    return { resolved: false };
  }

  async alertas(resolvidos: boolean, praca: string | null = null) {
    const eventos = await this.prisma.safetyEvent.findMany({
      where: { type: 'PANIC_BUTTON', resolved: resolvidos, ...(await this.pracas.ondeSos(praca)) },
      orderBy: { createdAt: 'desc' },
      take: resolvidos ? 50 : 20,
      include: {
        user: { select: { id: true, name: true, phone: true, role: true, metadata: true } },
        ride: {
          include: {
            passenger: { select: { name: true, phone: true } },
            driver: { include: { user: { select: { name: true, phone: true } } } },
            vehicle: { select: { plate: true, brand: true, model: true, color: true } },
          },
        },
      },
    });
    return {
      items: eventos.map((e) => {
        const meta = (e.user.metadata ?? {}) as { contatosEmergencia?: Array<{ nome?: string; telefone?: string }> };
        const contatos = Array.isArray(meta.contatosEmergencia) ? meta.contatosEmergencia : [];
        return {
          id: e.id,
          createdAt: e.createdAt,
          updatedAt: (e.metadata as { atualizadoEm?: string } | null)?.atualizadoEm ?? e.createdAt,
          latitude: e.latitude,
          longitude: e.longitude,
          staleLocation: (e.metadata as { posicaoAntiga?: boolean } | null)?.posicaoAntiga === true,
          resolved: e.resolved,
          note: (e.metadata as { resolucao?: string } | null)?.resolucao ?? null,
          who: { name: e.user.name, phone: e.user.phone, role: e.user.role },
          emergencyContacts: contatos
            .filter((c) => c && c.telefone)
            .map((c) => ({ name: c.nome ?? 'Contato', phone: c.telefone! })),
          ride: e.ride
            ? {
                code: e.ride.code,
                status: e.ride.status,
                pickupAddress: e.ride.pickupAddress,
                dropoffAddress: e.ride.dropoffAddress,
                passenger: { name: e.ride.passenger.name, phone: e.ride.passenger.phone },
                driver: e.ride.driver ? { name: e.ride.driver.user.name, phone: e.ride.driver.user.phone } : null,
                vehicle: e.ride.vehicle
                  ? `${e.ride.vehicle.brand} ${e.ride.vehicle.model} ${e.ride.vehicle.color} - ${e.ride.vehicle.plate}`
                  : null,
              }
            : null,
        };
      }),
    };
  }

  async resolverSos(adminId: string, id: string, nota: string) {
    const e = await this.prisma.safetyEvent.findUnique({ where: { id } });
    if (!e) throw BusinessException.notFound('Alerta nao encontrado.');
    const meta = (e.metadata ?? {}) as Record<string, unknown>;
    await this.prisma.safetyEvent.update({
      where: { id },
      data: { resolved: true, metadata: { ...meta, resolucao: nota || 'Atendido pela Central.', resolvidoPor: adminId, resolvidoEm: new Date().toISOString() } as never },
    });
    return { ok: true };
  }
}
