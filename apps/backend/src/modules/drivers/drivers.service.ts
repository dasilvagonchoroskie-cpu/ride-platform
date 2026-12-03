import { abrirJornada, fecharJornada } from '../painel-motorista/jornada';
import { regrasDaCarteira, semSaldo } from '../painel-motorista/regras-carteira';
import { Injectable, Logger } from '@nestjs/common';
import { ACTIVE_RIDE_STATUSES, ERROR_CODES, DriverStatus, DocumentStatus, REQUIRED_DRIVER_DOCUMENTS, UserRole, UserStatus, normalizePlate } from '@ride/shared';
import { PrismaService } from '../../database/prisma.service';
import { SessoesService } from '../auth/sessoes.service';
import { Prisma } from '@prisma/client';
import { VehiclesService } from '../vehicles/vehicles.service';
import { CaixaDeEntradaService } from '../../integrations/notifications/caixa-de-entrada.service';
import { PracasService } from '../pracas/pracas.service';
import { CATEGORIA_UTILITARIO, lerCategorias } from '../rides/categorias';
import { BusinessException } from '../../common/errors/business.exception';
import { buildPaginated, toSkip } from '../../common/dto/pagination.dto';
import { acharContaComOsMesmosDados, erroContaExistente } from '../auth/conta-existente';
import { DriversRepository } from './drivers.repository';
import type { CriarMotoristaInput } from './admin-drivers.controller';
import { StorageService } from '../../integrations/storage/storage.service';
import { NotificationService } from '../../integrations/notifications/notification.service';
import { NotificationChannel } from '@ride/shared';
import {
  DriverOnboardingInput,
  UpdateDriverInput,
  UpdateDriverLocationInput,
  ReviewDriverInput,
  type FormaDoMotorista,
} from '@ride/shared';
import { formasDoMotorista } from './formas-de-pagamento';
import {
  APROVACAO_PRESENCIAL,
  avisoDeAtraso,
  dataCurta,
  fotosQueFaltam,
  novoPrazo,
  prazoDoRegistro,
  resumoDasFotos,
  situacaoDasFotos,
} from './prazo-das-fotos';



@Injectable()
export class DriversService {
  private readonly logger = new Logger(DriversService.name);

  constructor(
    private readonly repo: DriversRepository,
    private readonly prisma: PrismaService,
    private readonly storage: StorageService,
    private readonly notifications: NotificationService,
    private readonly pracas: PracasService,
    private readonly caixa: CaixaDeEntradaService,
    private readonly vehicles: VehiclesService,
    private readonly sessoes: SessoesService,
  ) {}

  /** Onboarding do motorista: cria o registro e a carteira virtual. */
  async onboard(userId: string, input: DriverOnboardingInput) {
    const existing = await this.repo.findByUserId(userId);
    if (existing) {
      throw BusinessException.conflict('Motorista ja cadastrado.', ERROR_CODES.DRIVER_ALREADY_EXISTS);
    }

    // Nome, e-mail e telefone vem no mesmo envio: a conta nasce so com o
    // telefone (ou so com o e-mail) e "Motorista 1234" no lugar do nome.
    const usuario = await this.prisma.user.findUnique({ where: { id: userId } });
    if (!usuario) throw BusinessException.notFound('Usuario nao encontrado.');
    const semTelefone = !usuario.phone || usuario.phone.startsWith('pend-');
    if (semTelefone && !input.phone) throw BusinessException.validation('Informe o seu telefone com DDD.');

    // E-mail, CPF, CNH ou telefone de OUTRA conta (ex.: a de passageiro da
    // mesma pessoa): nao recusa mais. O app confirma com o codigo enviado a
    // essa conta e continua o cadastro nela (Evandro, 08/10/2026).
    const outra = await acharContaComOsMesmosDados(this.prisma, userId, {
      email: input.email && input.email !== usuario.email ? input.email : null,
      cpf: input.cpf,
      cnhNumber: input.cnhNumber,
      phone: semTelefone ? input.phone : null,
    });
    if (outra) throw erroContaExistente(outra);
    // O e-mail da conta e o que a pessoa confirmou para entrar: o cadastro
    // de motorista nao grava outro.
    if (input.email && input.email.toLowerCase() !== (usuario.email ?? '').toLowerCase()) {
      throw BusinessException.validation('Use o mesmo e-mail com que voce entrou no aplicativo.');
    }

    const driver = await this.prisma.$transaction(async (tx) => {
      const created = await tx.driver.create({
        data: {
          userId,
          status: DriverStatus.PENDING,
          cpf: input.cpf,
          birthDate: input.birthDate,
          cnhNumber: input.cnhNumber,
          cnhCategory: input.cnhCategory,
          cnhExpiresAt: input.cnhExpiresAt,
          pixKey: input.pixKey,
        },
      });

      await tx.wallet.create({ data: { driverId: created.id } });

      await tx.user.update({
        where: { id: userId },
        data: {
          role: UserRole.DRIVER,
          status: UserStatus.ACTIVE,
          cpf: input.cpf,
          birthDate: input.birthDate,
          ...(input.name ? { name: input.name.replace(/\s+/g, ' ').trim() } : {}),
          ...(semTelefone && input.phone ? { phone: input.phone, phoneVerifiedAt: null } : {}),
          ...(input.formasDePagamento
            ? { metadata: { ...((usuario.metadata ?? {}) as object), formasDePagamento: input.formasDePagamento } }
            : {}),
        },
      });

      return created;
    });

    // Cidade onde vai trabalhar: a escolhida no cadastro (varias cidades) ou,
    // com uma so, ela mesma. Sem escolha, a primeira posicao do GPS decide.
    const pracas = await this.pracas.listar();
    const escolhida = input.praca ? pracas.find((p) => p.id === input.praca) : pracas.length === 1 ? pracas[0] : undefined;
    if (escolhida) await this.pracas.definirPracaDoMotorista(userId, escolhida.id);

    // Avisa a Central por e-mail (quando o e-mail estiver ligado): com o
    // aplicativo da Central fechado ninguem ficava sabendo do cadastro novo.
    void this.avisarCentralCadastroNovo(driver.id).catch(() => undefined);

    return this.withProgress(driver.id);
  }

  /** E-mail para cada conta da Central: motorista novo esperando aprovacao. */
  private async avisarCentralCadastroNovo(driverId: string) {
    if (!this.notifications.emailConfigurado) return;
    const d = await this.prisma.driver.findUnique({
      where: { id: driverId },
      include: { user: { select: { name: true, phone: true, email: true } } },
    });
    if (!d) return;
    const contas = await this.prisma.user.findMany({
      where: { role: UserRole.ADMIN, deletedAt: null, email: { not: null } },
      select: { id: true, email: true, metadata: true },
    });
    // Filial recebe so motorista da cidade dela; a matriz recebe todos.
    const cidadeDele = await this.pracas.pracaDoMotorista(driverId);
    const admins = contas.filter((c) => {
      const praca = (c.metadata as { praca?: unknown } | null)?.praca;
      return !praca || praca === cidadeDele;
    });
    const tel = (d.user?.phone ?? '').replace(/^\+55(\d{2})(\d{4,5})(\d{4})$/, '($1) $2-$3');
    const texto = [
      'Um motorista novo terminou o cadastro e esta aguardando aprovacao.',
      '',
      `Nome: ${d.user?.name ?? '-'}`,
      `Telefone: ${tel || '-'}`,
      `E-mail: ${d.user?.email ?? '-'}`,
      '',
      'Abra o aplicativo da Central > Motoristas > Pendentes para conferir e aprovar.',
    ].join('\n');
    for (const a of admins) {
      await this.notifications.send({
        userId: a.id,
        channel: NotificationChannel.EMAIL,
        to: a.email,
        title: `Motorista aguardando aprovacao: ${d.user?.name ?? 'cadastro novo'}`,
        body: texto,
      });
    }
  }

  async getMe(userId: string) {
    const driver = await this.repo.findByUserId(userId);
    if (!driver) throw BusinessException.notFound('Cadastro de motorista nao encontrado.');
    return this.withProgress(driver.id);
  }

  async updateMe(userId: string, input: UpdateDriverInput) {
    const driver = await this.repo.findByUserId(userId);
    if (!driver) throw BusinessException.notFound('Cadastro de motorista nao encontrado.');
    // Evandro (10/10/2026): depois de aprovado, mudanca nos dados so com a
    // Central aprovando (app do motorista -> Meus dados).
    if (driver.status === DriverStatus.APPROVED) {
      throw BusinessException.validation('Para mudar seus dados, use Meus dados no app: a Central aprova.');
    }

    await this.repo.update(driver.id, {
      ...(input.birthDate ? { birthDate: input.birthDate } : {}),
      ...(input.cnhNumber ? { cnhNumber: input.cnhNumber } : {}),
      ...(input.cnhCategory ? { cnhCategory: input.cnhCategory } : {}),
      ...(input.cnhExpiresAt ? { cnhExpiresAt: input.cnhExpiresAt } : {}),
      ...(input.pixKey !== undefined ? { pixKey: input.pixKey } : {}),
    });

    return this.withProgress(driver.id);
  }

  /** Formas de pagamento que o motorista recebe: ele mesmo muda, sem passar pela Central. */
  async mudarFormasDePagamento(userId: string, formas: FormaDoMotorista[]) {
    const driver = await this.repo.findByUserId(userId);
    if (!driver) throw BusinessException.notFound('Cadastro de motorista nao encontrado.');
    const u = await this.prisma.user.findUnique({ where: { id: userId }, select: { metadata: true } });
    const meta = { ...((u?.metadata ?? {}) as Record<string, unknown>), formasDePagamento: formas };
    await this.prisma.user.update({ where: { id: userId }, data: { metadata: meta as never } });
    return this.withProgress(driver.id);
  }

  /** Alterna Online/Offline. Exige aprovacao, documentos completos e veiculo ativo. */
  async setOnline(userId: string, isOnline: boolean) {
    const driver = await this.repo.findByUserId(userId);
    if (!driver) throw BusinessException.notFound('Cadastro de motorista nao encontrado.');

    if (isOnline) {
      if (driver.status !== DriverStatus.APPROVED) {
        throw new BusinessException(
          ERROR_CODES.DRIVER_NOT_APPROVED,
          'Sua conta ainda nao foi aprovada para ficar online.',
          403,
        );
      }

      const progress = await this.getDocumentProgress(driver.id);
      // Aprovado com conferencia presencial: as fotos ainda nao existem no
      // sistema, mas os documentos foram vistos pela Central.
      // Conta de revisao da loja (teste): nao tem foto de documento nenhuma.
      if (!progress.isComplete && !(await this.prisma.contaDeRevisao(userId))) {
        if (!(await this.aprovadoPresencialmente(driver.id))) {
          throw new BusinessException(
            ERROR_CODES.DOCUMENTS_INCOMPLETE,
            `Documentos pendentes: ${progress.missing.join(', ')}.`,
            422,
            progress,
          );
        }
        // Passou o prazo das fotos sem enviar.
        const fotos = (await situacaoDasFotos(this.prisma, [driver.id])).get(driver.id);
        if (fotos?.atrasado) {
          throw new BusinessException(ERROR_CODES.DOCUMENTS_INCOMPLETE, avisoDeAtraso(fotos), 422, progress);
        }
      }

      const activeVehicles = await this.prisma.vehicle.count({ where: { driverId: driver.id, isActive: true } });
      if (activeVehicles === 0) {
        const carros = await this.vehicles.carrosDoMotorista(driver.id);
        throw BusinessException.validation(
          carros.some((c) => c.situacao === 'GUARDADO')
            ? 'Escolha em Meus veiculos o carro que voce vai usar.'
            : carros.some((c) => c.situacao === 'PENDENTE')
              ? 'Seu carro esta em analise na Central. Assim que ela liberar, voce pode ficar disponivel.'
              : 'Cadastre um veiculo ativo antes de ficar online.',
        );
      }

      if (driver.cnhExpiresAt < new Date()) {
        throw BusinessException.validation('Sua CNH esta vencida. Atualize o documento.');
      }

      // Carteira pre-paga: para FICAR ONLINE o saldo precisa estar acima do
      // minimo (padrao R$ 0,00) — vale sempre. Ja online, uma corrida que
      // deixe o saldo negativo nao derruba o motorista: o debito fica
      // registrado e ele e avisado (so a Central, ligando o bloqueio, corta
      // os chamados no meio do turno).
      const regras = await regrasDaCarteira(this.prisma);
      {
        const w = await this.prisma.wallet.findUnique({ where: { driverId: driver.id } });
        const saldo = w?.balanceCents ?? 0;
        if (semSaldo(saldo, regras.minimoCents)) {
          const r = (c: number) => `R$ ${(c / 100).toFixed(2).replace('.', ',')}`;
          throw BusinessException.validation(
            `Saldo insuficiente na carteira (${r(saldo)}). O mínimo para receber corridas é acima de ${r(regras.minimoCents)}. Faça uma recarga com a Central.`,
          );
        }
      }
    }

    const updated = await this.repo.update(driver.id, { isOnline });

    // Tempo online da tela Atividades.
    if (isOnline) await abrirJornada(this.prisma, driver.id);
    else await fecharJornada(this.prisma, driver.id);

    await this.prisma.$executeRaw`
      UPDATE driver_locations SET is_online = ${isOnline}, is_available = ${isOnline}, updated_at = NOW()
      WHERE driver_id = ${driver.id}::uuid
    `;

    this.logger.log(`Motorista ${driver.id} -> ${isOnline ? 'ONLINE' : 'OFFLINE'}`);
    return { id: updated.id, isOnline: updated.isOnline, status: updated.status };
  }

  /** Atualiza a posicao do motorista (chamado pelo app a cada poucos segundos). */
  async updateLocation(userId: string, input: UpdateDriverLocationInput) {
    const driver = await this.repo.findByUserId(userId);
    if (!driver) throw BusinessException.notFound('Cadastro de motorista nao encontrado.');

    const activeRide = await this.prisma.ride.count({
      where: { driverId: driver.id, status: { in: [...ACTIVE_RIDE_STATUSES] } },
    });

    await this.prisma.upsertDriverLocation({
      driverId: driver.id,
      latitude: input.latitude,
      longitude: input.longitude,
      heading: input.heading ?? null,
      speed: input.speed ?? null,
      accuracy: input.accuracy ?? null,
      isOnline: driver.isOnline,
      isAvailable: driver.isOnline && activeRide === 0,
    });

    // Motorista ainda sem cidade: fica com a cidade onde esta (uma vez so).
    const meta = ((await this.prisma.user.findUnique({ where: { id: userId }, select: { metadata: true } }))?.metadata ??
      {}) as Record<string, unknown>;
    if (!meta.praca) {
      const p = await this.pracas.doPonto({ latitude: input.latitude, longitude: input.longitude });
      if (p) await this.pracas.definirPracaDoMotorista(userId, p.id);
    }

    return { updatedAt: new Date().toISOString(), isAvailable: driver.isOnline && activeRide === 0 };
  }

  // ------------------------------ ADMIN ------------------------------

  async adminList(
    params: { page: number; limit: number; status?: DriverStatus; isOnline?: boolean; search?: string },
    ids: string[] | null = null,
    pracaDe?: (driverId: string) => { id: string | null; nome: string | null },
  ) {
    const { items, total } = await this.repo.list({
      skip: toSkip(params.page, params.limit),
      take: params.limit,
      status: params.status,
      isOnline: params.isOnline,
      search: params.search,
      ids,
    });

    // documents: a ultima foto de cada documento (lista, como a Central le);
    // documentProgress: o resumo. Antes "documents" vinha como resumo e a
    // Central nao conseguia ler a lista de pendentes.
    const drivers = await Promise.all(
      items.map(async (driver) => ({
        ...driver,
        documents: await this.ultimosDocumentos(driver.id),
        documentProgress: await this.getDocumentProgress(driver.id),
        praca: pracaDe?.(driver.id).id ?? null,
        pracaNome: pracaDe?.(driver.id).nome ?? null,
      })),
    );

    return buildPaginated(drivers, total, params.page, params.limit);
  }

  async adminDetail(driverId: string) {
    const driver = await this.prisma.driver.findUnique({
      where: { id: driverId },
      include: {
        user: {
          select: { id: true, name: true, phone: true, email: true, avatarUrl: true, status: true, createdAt: true },
        },
        vehicles: true,
        documents: { orderBy: { createdAt: 'desc' } },
        wallet: true,
      },
    });

    if (!driver) throw BusinessException.notFound('Motorista nao encontrado.');

    const documents = await Promise.all(
      driver.documents.map(async (doc) => ({
        ...doc,
        // Foto guardada no proprio banco (/arquivos/...) ja e o endereco certo.
        fileUrl: doc.fileUrl?.startsWith('/arquivos/')
          ? doc.fileUrl
          : await this.storage.createPresignedDownload(doc.fileKey).catch(() => null),
      })),
    );

    const fotos =
      driver.status === DriverStatus.APPROVED ? (await situacaoDasFotos(this.prisma, [driverId])).get(driverId) : undefined;

    return {
      ...driver,
      documents,
      ...resumoDasFotos(fotos),
      progress: await this.getDocumentProgress(driverId),
    };
  }

  /** A Central aprovou este motorista conferindo os documentos pessoalmente? */
  /** Exposto para o app: a Central aprovou conferindo os documentos fora do app? */
  async aprovadoPelaCentral(driverId: string): Promise<boolean> {
    return this.aprovadoPresencialmente(driverId);
  }

  private async aprovadoPresencialmente(driverId: string): Promise<boolean> {
    const registro = await this.prisma.auditLog.findFirst({
      where: { entity: 'Driver', entityId: driverId, action: APROVACAO_PRESENCIAL },
      select: { id: true },
    });
    return registro !== null;
  }

  /**
   * Cadastro feito pela Central: conta (ou a conta que ja existe com este
   * telefone, ex.: a de passageiro), motorista, carteira e veiculo, ja
   * aprovado se a Central conferiu pessoalmente. O motorista so entra no
   * app do motorista com o telefone e o codigo.
   */
  async adminCreate(adminId: string, input: CriarMotoristaInput, quem: { donoDaCentral?: boolean } = {}) {
    const existente = await this.prisma.user.findUnique({
      where: { phone: input.phone },
      include: { driver: { select: { id: true } } },
    });
    if (existente?.role === UserRole.ADMIN) {
      throw BusinessException.conflict('Este telefone e da conta da Central.', ERROR_CODES.CONFLICT);
    }
    // O cadastro preserva a situacao da conta.
    if (existente && (existente.status === UserStatus.BLOCKED || existente.status === UserStatus.DELETED)) {
      throw BusinessException.forbidden(
        existente.status === UserStatus.BLOCKED
          ? 'A conta deste telefone esta bloqueada. So o dono da Central pode desbloquear, antes do cadastro.'
          : 'A conta deste telefone foi excluida e nao pode ser cadastrada.',
      );
    }
    if (existente?.driver) {
      throw BusinessException.conflict('Este telefone ja e de um motorista cadastrado.', ERROR_CODES.DRIVER_ALREADY_EXISTS);
    }
    // Em conta ja existente, so o dono inclui o e-mail.
    if (existente && input.email && !existente.email && quem.donoDaCentral !== true) {
      throw BusinessException.forbidden(
        'Este telefone ja tem conta sem e-mail. So o dono da Central pode colocar um e-mail nela: peca ao dono para fazer este cadastro.',
      );
    }
    if (existente?.cpf && existente.cpf !== input.cpf) {
      throw BusinessException.validation('O CPF informado e diferente do CPF da conta deste telefone.');
    }
    const outra = await acharContaComOsMesmosDados(this.prisma, existente?.id ?? '00000000-0000-0000-0000-000000000000', {
      email: input.email && input.email !== existente?.email ? input.email : null,
      cpf: input.cpf,
      cnhNumber: input.cnhNumber,
    });
    if (outra) {
      throw BusinessException.conflict(
        `O e-mail, o CPF ou a CNH ja estao na conta do ${outra.destino}. Cadastre o motorista com esse telefone.`,
        ERROR_CODES.CONTA_EXISTENTE,
      );
    }
    const placa = input.vehicle.plate;
    // Tipo do veiculo escolhido pela Central (Carro, Moto, Utilitario): a categoria vale na hora.
    let categoriaDoVeiculo: string | undefined;
    const pedida = input.vehicle.categoria?.trim().toUpperCase();
    if (pedida) {
      if (pedida === CATEGORIA_UTILITARIO) categoriaDoVeiculo = pedida;
      else if ((await lerCategorias(this.prisma)).some((c) => c.codigo === pedida)) categoriaDoVeiculo = pedida;
      else throw BusinessException.validation('Categoria nao encontrada. Escolha uma da lista.');
    }
    if (await this.prisma.vehicle.findUnique({ where: { plate: placa } })) {
      throw BusinessException.conflict('Esta placa ja esta cadastrada para outro motorista.', ERROR_CODES.VEHICLE_PLATE_ALREADY_USED);
    }

    const agora = new Date();
    const nome = input.name.replace(/\s+/g, ' ').trim();
    const driver = await this.prisma.$transaction(async (tx) => {
      const user = existente
        ? await tx.user.update({
            where: { id: existente.id },
            data: {
              role: UserRole.DRIVER,
              ...(existente.status === UserStatus.PENDING ? { status: UserStatus.ACTIVE } : {}),
              name: nome,
              cpf: input.cpf,
              birthDate: input.birthDate,
              ...(input.email && !existente.email ? { email: input.email } : {}),
            },
          })
        : await tx.user.create({
            data: {
              role: UserRole.DRIVER,
              status: UserStatus.ACTIVE,
              name: nome,
              phone: input.phone,
              email: input.email ?? null,
              cpf: input.cpf,
              birthDate: input.birthDate,
            },
          });
      const criado = await tx.driver.create({
        data: {
          userId: user.id,
          status: input.aprovar ? DriverStatus.APPROVED : DriverStatus.PENDING,
          cpf: input.cpf,
          birthDate: input.birthDate,
          cnhNumber: input.cnhNumber,
          cnhCategory: input.cnhCategory,
          cnhExpiresAt: input.cnhExpiresAt,
          ...(input.aprovar ? { approvedAt: agora, approvedBy: adminId } : {}),
        },
      });
      await tx.wallet.create({ data: { driverId: criado.id } });
      await tx.vehicle.create({
        data: {
          driverId: criado.id,
          plate: placa,
          brand: input.vehicle.brand,
          model: input.vehicle.model,
          year: input.vehicle.year,
          color: input.vehicle.color,
          ...(categoriaDoVeiculo ? { category: categoriaDoVeiculo } : {}),
        },
      });
      return criado;
    });
    // Cadastro aprovado pela Central (documentos conferidos fora do app, ex.: WhatsApp/CRM):
    // registra a conferencia presencial para que o motorista possa ficar online sem reenviar
    // as fotos pelo aplicativo. A opcao de enviar pelo app continua existindo normalmente.
    if (input.aprovar) {
      await this.prisma.auditLog.create({
        data: {
          actorId: adminId,
          actorRole: 'ADMIN',
          action: APROVACAO_PRESENCIAL,
          entity: 'Driver',
          entityId: driver.id,
          after: {
            conferencia: 'Documentos conferidos pela Central (cadastro direto/ponte)',
            origem: 'adminCreate',
            prazoDasFotos: novoPrazo().toISOString(),
          },
        },
      });
    }
    this.logger.log(`Central ${adminId} cadastrou o motorista ${driver.id} (${existente ? 'conta existente' : 'conta nova'})`);
    return { ...(await this.withProgress(driver.id)), contaExistente: !!existente };
  }

  /**
   * Atualiza um motorista que JA existe na Central, a partir do CRM (depois
   * da aprovacao do dono). Acha pela CNH, CPF, e-mail ou telefone. Atualiza
   * dados pessoais, CNH e validade, re-registra a conferencia presencial e
   * cuida do veiculo: corrige o carro da mesma placa ou, se a placa mudou
   * (trocou de carro), cadastra o novo e passa a usa-lo.
   */
  async adminAtualizarDoCrm(adminId: string, input: CriarMotoristaInput) {
    const alvo = await this.acharMotoristaParaAtualizar({
      phone: input.phone,
      email: input.email,
      cpf: input.cpf,
      cnhNumber: input.cnhNumber,
    });
    if (!alvo) {
      throw BusinessException.notFound(
        'Nao achei esse motorista na Central para atualizar. Use "Enviar para a Central" para cadastrar.',
      );
    }
    await this.conferirSemConflito(alvo.userId, alvo.id, input);

    const agora = new Date();
    const nome = input.name.replace(/\s+/g, ' ').trim();
    await this.prisma.$transaction(async (tx) => {
      await tx.user.update({
        where: { id: alvo.userId },
        data: {
          name: nome,
          cpf: input.cpf,
          birthDate: input.birthDate,
          ...(input.email ? { email: input.email.trim().toLowerCase() } : {}),
        },
      });
      await tx.driver.update({
        where: { id: alvo.id },
        data: {
          cpf: input.cpf,
          birthDate: input.birthDate,
          cnhNumber: input.cnhNumber,
          cnhCategory: input.cnhCategory,
          cnhExpiresAt: input.cnhExpiresAt,
          ...(input.aprovar
            ? { status: DriverStatus.APPROVED, approvedAt: agora, approvedBy: adminId, rejectionReason: null }
            : {}),
        },
      });
    });

    await this.cuidarDoVeiculoNaAtualizacao(alvo.id, adminId, input.vehicle);

    if (input.aprovar) {
      // Atualizar o cadastro nao muda o prazo das fotos que ja existe.
      const anterior = await this.prisma.auditLog.findFirst({
        where: { entity: 'Driver', entityId: alvo.id, action: APROVACAO_PRESENCIAL },
        orderBy: { createdAt: 'desc' },
        select: { after: true },
      });
      const prazo = anterior ? prazoDoRegistro(anterior.after) : novoPrazo();
      await this.prisma.auditLog.create({
        data: {
          actorId: adminId,
          actorRole: 'ADMIN',
          action: APROVACAO_PRESENCIAL,
          entity: 'Driver',
          entityId: alvo.id,
          after: {
            conferencia: 'Atualizacao conferida pela Central (ponte CRM)',
            origem: 'adminAtualizarDoCrm',
            prazoDasFotos: prazo?.toISOString(),
          },
        },
      });
    }
    this.logger.log(`Central ${adminId} atualizou o motorista ${alvo.id} (ponte CRM)`);
    return { ...(await this.withProgress(alvo.id)), atualizado: true };
  }

  /** Acha o motorista ja cadastrado na Central pela CNH, CPF, e-mail ou telefone. */
  private async acharMotoristaParaAtualizar(d: {
    phone?: string | null;
    email?: string | null;
    cpf?: string | null;
    cnhNumber?: string | null;
  }): Promise<{ id: string; userId: string } | null> {
    const ou: Prisma.UserWhereInput[] = [];
    if (d.cnhNumber) ou.push({ driver: { cnhNumber: d.cnhNumber } });
    if (d.cpf) ou.push({ cpf: d.cpf }, { driver: { cpf: d.cpf } });
    if (d.email) ou.push({ email: d.email.trim().toLowerCase() });
    if (d.phone) ou.push({ phone: d.phone });
    if (ou.length === 0) return null;
    const u = await this.prisma.user.findFirst({
      where: {
        status: { not: UserStatus.DELETED },
        role: { not: UserRole.ADMIN },
        driver: { isNot: null },
        OR: ou,
      },
      select: { id: true, driver: { select: { id: true } } },
    });
    if (!u?.driver) return null;
    return { id: u.driver.id, userId: u.id };
  }

  /** E-mail, CPF ou CNH que ja sejam de OUTRA conta barram a atualizacao. */
  private async conferirSemConflito(userId: string, driverId: string, input: CriarMotoristaInput) {
    if (input.email) {
      const email = input.email.trim().toLowerCase();
      const dono = await this.prisma.user.findFirst({
        where: { email, status: { not: UserStatus.DELETED }, NOT: { id: userId } },
        select: { id: true },
      });
      if (dono) throw BusinessException.conflict('Este e-mail ja e de outra conta na Central.', ERROR_CODES.CONTA_EXISTENTE);
    }
    const outroCpf = input.cpf
      ? await this.prisma.user.findFirst({
          where: {
            status: { not: UserStatus.DELETED },
            NOT: { id: userId },
            OR: [{ cpf: input.cpf }, { driver: { cpf: input.cpf } }],
          },
          select: { id: true },
        })
      : null;
    if (outroCpf) throw BusinessException.conflict('Este CPF ja e de outro cadastro na Central.', ERROR_CODES.CONTA_EXISTENTE);
    const outraCnh = input.cnhNumber
      ? await this.prisma.driver.findFirst({ where: { cnhNumber: input.cnhNumber, NOT: { id: driverId } }, select: { id: true } })
      : null;
    if (outraCnh) throw BusinessException.conflict('Esta CNH ja e de outro motorista na Central.', ERROR_CODES.CONTA_EXISTENTE);
  }

  /** Corrige o carro da mesma placa ou cadastra o novo e passa a usa-lo (trocou de carro). */
  private async cuidarDoVeiculoNaAtualizacao(driverId: string, adminId: string, vehicle: CriarMotoristaInput['vehicle']) {
    const placa = normalizePlate(vehicle.plate);
    const existente = await this.prisma.vehicle.findUnique({ where: { plate: placa } });
    if (existente && existente.driverId === driverId) {
      await this.vehicles.adminEditar(existente.id, {
        brand: vehicle.brand,
        model: vehicle.model,
        year: vehicle.year,
        color: vehicle.color,
        ...(vehicle.categoria ? { categoria: vehicle.categoria } : {}),
      });
      return;
    }
    if (existente && existente.driverId !== driverId) {
      throw BusinessException.conflict('Esta placa ja esta cadastrada para outro motorista.', ERROR_CODES.VEHICLE_PLATE_ALREADY_USED);
    }
    const novo = await this.vehicles.adminCriar(driverId, adminId, { ...vehicle, isActive: true });
    try {
      if (novo?.id) await this.vehicles.adminUsar(novo.id);
    } catch (e) {
      this.logger.warn(`Carro novo ${placa} cadastrado, mas nao virou o em uso agora: ${(e as Error).message}`);
    }
  }

  /** Aprova, reprova ou suspende o motorista. */
  async adminReview(driverId: string, reviewerId: string, input: ReviewDriverInput) {
    const driver = await this.repo.findById(driverId);
    if (!driver) throw BusinessException.notFound('Motorista nao encontrado.');

    // Documentos sem foto no sistema, aprovados por conferencia presencial.
    let semFoto: string[] | null = null;
    if (input.status === DriverStatus.APPROVED) {
      const progress = await this.getDocumentProgress(driverId);
      if (!progress.isComplete) {
        if (!input.presentialCheck) {
          throw new BusinessException(
            ERROR_CODES.DOCUMENTS_INCOMPLETE,
            `Nao e possivel aprovar: documentos pendentes (${progress.missing.join(', ')}). ` +
              'Para aprovar conferindo pessoalmente, use a conferencia presencial na Central.',
            422,
            progress,
          );
        }
        semFoto = progress.missing;
      }
      if (driver.cnhExpiresAt < new Date()) {
        throw BusinessException.validation('CNH vencida: reprove e solicite atualizacao.');
      }
    }

    const prazo = semFoto ? novoPrazo(input.prazoDiasFotos) : null;

    const updated = await this.repo.update(driverId, {
      status: input.status,
      approvedAt: input.status === DriverStatus.APPROVED ? new Date() : null,
      approvedBy: input.status === DriverStatus.APPROVED ? reviewerId : null,
      rejectionReason: input.status === DriverStatus.APPROVED ? null : (input.reason ?? 'Sem justificativa informada.'),
      isOnline: input.status === DriverStatus.APPROVED ? driver.isOnline : false,
    });

    if (semFoto) {
      // Registro permanente: quem aprovou sem as fotos, quando e o que conferiu.
      await this.prisma.auditLog.create({
        data: {
          actorId: reviewerId,
          actorRole: 'ADMIN',
          action: APROVACAO_PRESENCIAL,
          entity: 'Driver',
          entityId: driverId,
          after: { conferencia: input.reason ?? '', documentosSemFoto: semFoto, prazoDasFotos: prazo?.toISOString() },
        },
      });
    }

    // Faltando foto do aplicativo, o motorista fica sabendo ate quando enviar.
    const ate =
      prazo &&
      fotosQueFaltam(
        await this.prisma.driverDocument.findMany({
          where: { driverId },
          orderBy: { createdAt: 'desc' },
          select: { type: true, status: true, uploadedAt: true },
        }),
      ).length > 0
        ? `Envie as fotos dos documentos pelo aplicativo ate ${dataCurta(prazo)} para continuar recebendo corridas.`
        : null;
    if (input.status === driver.status && ate) {
      await this.caixa.avisar(driver.userId, 'Prazo para as fotos', ate, { tipo: 'conta' });
    }

    if (input.status !== driver.status) {
      const motivo = input.reason?.trim();
      const texto: Partial<Record<string, [string, string]>> = {
        APPROVED: ['Cadastro aprovado', `A Central aprovou seu cadastro. ${ate ?? 'Conecte-se para receber corridas.'}`],
        REJECTED: ['Cadastro recusado', motivo || 'A Central recusou o cadastro. Fale com a Central.'],
        SUSPENDED: ['Cadastro suspenso', motivo || 'A Central suspendeu seu cadastro. Fale com a Central.'],
        BLOCKED: ['Cadastro bloqueado', motivo || 'A Central bloqueou seu cadastro. Fale com a Central.'],
      };
      const t = texto[input.status];
      if (t) await this.caixa.avisar(driver.userId, t[0], t[1], { tipo: 'conta' });
    }
    this.logger.log(`Motorista ${driverId} revisado -> ${input.status} por ${reviewerId}`);
    return this.withProgress(updated.id);
  }

  // ------------------------------------------------------------------
  // Excluir motorista (Evandro, 08/10/2026: "nao ficar guardando dados de
  // motorista que nem faz mais parte da plataforma").
  // Apaga o cadastro, CNH, fotos dos documentos, carros, carteira e extrato,
  // saques, jornadas e chamados. As corridas ja feitas ficam no historico do
  // passageiro e no financeiro, sem o motorista. A conta (telefone/e-mail):
  //  - tambem usada no app do passageiro (cadastro de passageiro feito ou
  //    corridas como passageiro): continua, so como passageiro;
  //  - sem nenhum uso: apagada de vez;
  //  - com avaliacoes ou pagamentos: dados pessoais apagados (anonimizada).
  // ------------------------------------------------------------------
  async adminDelete(
    driverId: string,
    adminId: string,
    /** Quem pediu: a Central (ADMIN) ou o proprio motorista (DRIVER). */
    papel: UserRole = UserRole.ADMIN,
  ): Promise<{ id: string; resultado: 'APAGADO' | 'ANONIMIZADO' | 'VIROU_PASSAGEIRO'; corridas: number }> {
    const d = await this.prisma.driver.findUnique({
      where: { id: driverId },
      select: { id: true, userId: true, user: { select: { role: true, metadata: true } } },
    });
    if (!d) throw BusinessException.notFound('Motorista nao encontrado (ja excluido?).');
    // Fez o cadastro no app do passageiro (nome, e-mail, cidade): e passageiro tambem.
    const cadastroDePassageiro = (d.user.metadata as { cadastroCompleto?: boolean } | null)?.cadastroCompleto === true;
    const contaDeTeste = (d.user.metadata as { teste?: boolean } | null)?.teste === true;
    if (d.user.role === UserRole.ADMIN) throw BusinessException.validation('A conta da Central nao pode ser excluida aqui.');
    const emCorrida = await this.prisma.ride.count({
      where: { driverId, status: { in: [...ACTIVE_RIDE_STATUSES] } },
    });
    if (emCorrida > 0) {
      throw BusinessException.conflict('Este motorista esta numa corrida agora. Espere a corrida terminar para excluir.');
    }
    const userId = d.userId;
    const [corridas, comoPassageiro, pagamentos, avaliacoes, alertas, lojas] = await Promise.all([
      this.prisma.ride.count({ where: { driverId } }),
      this.prisma.ride.count({ where: { passengerId: userId } }),
      this.prisma.payment.count({ where: { payerId: userId } }),
      this.prisma.rating.count({ where: { OR: [{ authorId: userId }, { targetId: userId }] } }),
      // O historico de SOS e preservado.
      this.prisma.safetyEvent.count({ where: { userId } }),
      // A conta pode ser tambem de uma loja.
      this.prisma.comercio.count({ where: { userId } }).catch(() => 0),
    ]);

    let resultado: 'APAGADO' | 'ANONIMIZADO' | 'VIROU_PASSAGEIRO' = 'APAGADO';
    await this.prisma.$transaction(
      async (tx) => {
        // Fotos dos documentos (CNH, CRLV, antecedentes) guardadas no banco.
        await tx.arquivo.deleteMany({ where: { ownerId: userId, tipo: { not: 'AVATAR' } } });
        // Em cascata: documentos, carros, carteira e extrato, saques,
        // jornadas, chamados e posicao. Corridas ficam, sem o motorista.
        await tx.driver.delete({ where: { id: driverId } });

        if (comoPassageiro > 0 || cadastroDePassageiro || lojas > 0) {
          await tx.user.update({ where: { id: userId }, data: { role: UserRole.PASSENGER } });
          resultado = 'VIROU_PASSAGEIRO';
        } else if (pagamentos + avaliacoes + alertas === 0) {
          await tx.arquivo.deleteMany({ where: { ownerId: userId } });
          await tx.user.delete({ where: { id: userId } });
          resultado = 'APAGADO';
        } else {
          // Avaliacoes das corridas continuam apontando para a conta, entao
          // ela fica, mas sem nada que identifique a pessoa.
          await tx.arquivo.deleteMany({ where: { ownerId: userId } });
          await tx.refreshToken.deleteMany({ where: { userId } });
          await tx.device.deleteMany({ where: { userId } });
          await tx.userAddress.deleteMany({ where: { userId } });
          await tx.paymentMethod.deleteMany({ where: { userId } });
          await tx.notification.deleteMany({ where: { userId } });
          await tx.user.update({
            where: { id: userId },
            data: {
              role: UserRole.PASSENGER,
              status: UserStatus.DELETED,
              name: 'Motorista excluido',
              email: null,
              phone: `excl-${userId.replace(/-/g, '').slice(0, 15)}`,
              cpf: null,
              birthDate: null,
              passwordHash: null,
              avatarUrl: null,
              // Conta do teste automatico continua marcada (a limpeza do
              // teste apaga o resto); conta de verdade fica sem nada.
              metadata: contaDeTeste ? { teste: true } : {},
              blockedReason: 'Conta excluida pela Central.',
              deletedAt: new Date(),
            },
          });
          resultado = 'ANONIMIZADO';
        }

        await tx.auditLog.create({
          data: {
            // Conta apagada pela propria pessoa: o registro fica sem autor (a conta some).
            actorId: papel === UserRole.ADMIN ? adminId : null,
            actorRole: papel,
            action: 'DRIVER_DELETED',
            entity: 'Driver',
            entityId: driverId,
            after: { resultado, corridas },
          },
        });
      },
      { timeout: 30_000 },
    );
    this.sessoes.esquecer(userId);

    this.logger.log(`Motorista ${driverId} excluido pela Central (${resultado}, ${corridas} corrida(s)) por ${adminId}`);
    return { id: driverId, resultado, corridas };
  }

  /** Varios de uma vez (ex.: limpar os cadastros de teste). Um erro nao para os outros. */
  async adminDeleteMany(ids: string[], adminId: string) {
    const itens: Array<{ id: string; resultado?: string; corridas?: number; erro?: string }> = [];
    for (const id of ids) {
      try {
        itens.push(await this.adminDelete(id, adminId));
      } catch (e) {
        itens.push({ id, erro: (e as Error).message });
      }
    }
    return { excluidos: itens.filter((i) => !i.erro).length, itens };
  }

  /** Mapa do admin: motoristas online com posicao atual. */
  async adminActiveDrivers(ids: string[] | null = null) {
    const todos = await this.ativosNoMapa();
    return ids ? todos.filter((d) => ids.includes(d.driverId)) : todos;
  }

  private async ativosNoMapa() {
    return this.prisma.$queryRaw<
      Array<{
        driverId: string;
        name: string;
        phone: string;
        ratingAvg: number;
        totalRides: number;
        latitude: number;
        longitude: number;
        isAvailable: boolean;
        lastSeenAt: Date;
      }>
    >`
      SELECT
        d.id            AS "driverId",
        u.name          AS "name",
        u.phone         AS "phone",
        d.rating_avg::float AS "ratingAvg",
        d.total_rides   AS "totalRides",
        ST_Y(dl.location::geometry) AS "latitude",
        ST_X(dl.location::geometry) AS "longitude",
        dl.is_available AS "isAvailable",
        dl.last_seen_at AS "lastSeenAt"
      FROM drivers d
      JOIN users u ON u.id = d.user_id
      JOIN driver_locations dl ON dl.driver_id = d.id
      WHERE d.status = 'APPROVED' AND d.is_online = TRUE
        AND dl.last_seen_at > NOW() - INTERVAL '5 minutes'
      ORDER BY d.is_online DESC, dl.last_seen_at DESC
      LIMIT 500
    `;
  }

  // ------------------------------ HELPERS ------------------------------

  /** Situacao dos documentos obrigatorios do motorista. */
  async ultimosDocumentos(driverId: string) {
    const docs = await this.prisma.driverDocument.findMany({
      where: { driverId },
      orderBy: { createdAt: 'desc' },
      select: { id: true, type: true, status: true, rejectionReason: true, fileUrl: true, uploadedAt: true },
    });
    const vistos = new Set<string>();
    return docs.filter((d) => (vistos.has(d.type) ? false : (vistos.add(d.type), true)));
  }

  async getDocumentProgress(driverId: string) {
    const documents = await this.prisma.driverDocument.findMany({
      where: { driverId },
      orderBy: { createdAt: 'desc' },
      select: { type: true, status: true, uploadedAt: true },
    });

    // Vale o ultimo enviado de cada tipo — MAS um documento ja aprovado
    // continua valendo enquanto a troca dele (foto nova, CNH renovada) espera
    // a Central ou se a troca for recusada. Assim o motorista aprovado que
    // troca a foto de perfil nao fica impedido de trabalhar (Evandro, 09/10/2026).
    const latestByType = new Map<string, { status: DocumentStatus; uploadedAt: Date | null }>();
    for (const doc of documents) {
      if (!latestByType.has(doc.type)) latestByType.set(doc.type, { status: doc.status, uploadedAt: doc.uploadedAt });
    }
    for (const doc of documents) {
      if (doc.status === DocumentStatus.APPROVED) latestByType.set(doc.type, { status: doc.status, uploadedAt: doc.uploadedAt });
    }

    const missing = REQUIRED_DRIVER_DOCUMENTS.filter((type) => !latestByType.has(type));
    const pending = REQUIRED_DRIVER_DOCUMENTS.filter(
      (type) => latestByType.get(type)?.status === DocumentStatus.PENDING,
    );
    const rejected = REQUIRED_DRIVER_DOCUMENTS.filter(
      (type) => latestByType.get(type)?.status === DocumentStatus.REJECTED,
    );

    return {
      total: REQUIRED_DRIVER_DOCUMENTS.length,
      sent: latestByType.size,
      approved: REQUIRED_DRIVER_DOCUMENTS.filter(
        (type) => latestByType.get(type)?.status === DocumentStatus.APPROVED,
      ).length,
      missing,
      pending,
      rejected,
      isComplete:
        missing.length === 0 &&
        pending.length === 0 &&
        rejected.length === 0 &&
        REQUIRED_DRIVER_DOCUMENTS.every(
          (type) => latestByType.get(type)?.status === DocumentStatus.APPROVED,
        ),
    };
  }

  private async withProgress(driverId: string) {
    const driver = await this.prisma.driver.findUnique({
      where: { id: driverId },
      include: {
        user: { select: { id: true, name: true, phone: true, email: true, avatarUrl: true } },
        vehicles: { where: { isActive: true } },
        wallet: true,
      },
    });

    const dono = driver?.userId
      ? await this.prisma.user.findUnique({ where: { id: driver.userId }, select: { metadata: true } })
      : null;

    const fotos =
      driver?.status === DriverStatus.APPROVED ? (await situacaoDasFotos(this.prisma, [driverId])).get(driverId) : undefined;

    return {
      ...driver,
      ...resumoDasFotos(fotos),
      formasDePagamento: formasDoMotorista(dono?.metadata),
      progress: await this.getDocumentProgress(driverId),
      ...(await this.ondeAbrirOMapa(driverId)),
    };
  }

  /**
   * Onde o mapa do motorista abre antes do GPS acertar (29/10/2026: na
   * primeira abertura, sem posicao guardada, o app ficava em "Localizando
   * voce" ate o GPS responder — dentro de casa, 20 s ou mais). Vai a ultima
   * posicao que o servidor conhece e o centro da cidade (praca) dele.
   */
  private async ondeAbrirOMapa(driverId: string) {
    try {
      const [l] = await this.prisma.$queryRaw<Array<{ lat: number | null; lng: number | null; em: Date | null }>>`
        SELECT ST_Y(location::geometry) AS lat, ST_X(location::geometry) AS lng, last_seen_at AS em
        FROM driver_locations WHERE driver_id = ${driverId}::uuid`;
      const p = await this.pracas.buscar(await this.pracas.pracaDoMotorista(driverId));
      return {
        ultimaPosicao: l?.lat != null && l?.lng != null ? { latitude: Number(l.lat), longitude: Number(l.lng), em: l.em } : null,
        praca: p ? { id: p.id, nome: p.nome, uf: p.uf, latitude: p.latitude, longitude: p.longitude } : null,
      };
    } catch {
      return { ultimaPosicao: null, praca: null };
    }
  }
}
