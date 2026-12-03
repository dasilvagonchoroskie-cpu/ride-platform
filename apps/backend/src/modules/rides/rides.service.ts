import { Injectable, Logger } from '@nestjs/common';
import { Interval } from '@nestjs/schedule';
import { Prisma, RideStatus, OfferStatus, UserRole } from '@prisma/client';
import type { Ride, RideOffer } from '@prisma/client';
import { ERROR_CODES, generateNumericCode } from '@ride/shared';
import { BusinessException } from '../../common/errors/business.exception';
import { PrismaService } from '../../database/prisma.service';
import { FareService } from './fare.service';
import { GeoService } from '../geo/geo.service';
import { tocarJornada } from '../painel-motorista/jornada';
import { regrasDaCarteira, semSaldo } from '../painel-motorista/regras-carteira';
import { recebeEstaForma } from '../drivers/formas-de-pagamento';
import { situacaoDasFotos } from '../drivers/prazo-das-fotos';
import { cuponsDisponiveis, descontoDoCupom, validarCupom } from './cupons';
import { categoriasQueAtendem, ehMoto } from './categorias';
import { distanciaDoTaximetro, lerCobranca, paradasQueValem } from './cobranca';
import type { ModoCobranca } from './cobranca';
import { guardarTarifaDoPedido, lerTarifaDoPedido } from './tarifa-do-pedido';
import type { FareConfig } from '@prisma/client';
import { CHAVE_VEICULOS, lerMapaDeCarros } from '../vehicles/vehicles.situacao';
import { avisarOfertaNova, esperarOferta } from './ofertas-ao-vivo';
import { HistoricoDeDestinos } from './destinos';
import { PushService } from '../../integrations/notifications/push.service';
import { AppConfigService } from '../../config/app-config.service';
import { assinarCotacao, lerCotacao } from './cotacao';
import { cidadePedeCodigo, conferirCodigoDeEmbarque, exigeCodigoDeEmbarque } from './codigo-de-embarque';
import {
  filaDaChamada,
  distanciaDaChamadaM,
  separarMotoristas,
  MARCA_UMA_CHAMADA,
  MINUTOS_DE_PAUSA_DA_RECUSA,
  MINUTOS_PARA_TENTAR_OUTRO,
  MOTIVO_NAO_ACEITOU,
  SEGUNDOS_PARA_RESPONDER,
} from './chamada';
import { CHAVE_PRACAS, lerListaDePracas, pracaDoPonto } from '../pracas/pracas.store';
import { EntregasService } from '../entregas/entregas.service';
import { CODIGO_ENTREGA, codigoDaEntrega, ehEntrega, veiculosDaCidade } from '../entregas/entregas.regras';
import { MAX_ENTREGAS_POR_PEDIDO } from '../entregas/entregas.service';
import { diaDeBrasilia, idAnonimo, posicaoAproximada, rumoArredondado } from './carros-perto';
import type {
  CancelRideInput,
  EstimateRideInput,
  FinishRideInput,
  ListRidesInput,
  RequestRideInput,
  RidePointInput,
} from './dto';

/**
 * Para onde cada situacao pode ir. Escrito uma vez, em tabela, em vez de
 * espalhado em `if` pelos metodos: assim uma transicao invalida e
 * impossivel de passar despercebida, e da para ler o ciclo inteiro de uma
 * olhada.
 */
const TRANSICOES: Record<RideStatus, RideStatus[]> = {
  SCHEDULED: ['REQUESTED', 'SEARCHING', 'CANCELLED_BY_PASSENGER', 'CANCELLED_BY_SYSTEM', 'EXPIRED'],
  REQUESTED: ['SEARCHING', 'CANCELLED_BY_PASSENGER', 'CANCELLED_BY_SYSTEM', 'EXPIRED'],
  SEARCHING: ['DRIVER_ASSIGNED', 'CANCELLED_BY_PASSENGER', 'CANCELLED_BY_SYSTEM', 'EXPIRED'],
  // "Cheguei" direto do aceite tambem vale: se o "a caminho" se perdeu (sem
  // rede, tela de chamado nativa), o motorista nao fica travado.
  DRIVER_ASSIGNED: ['DRIVER_ARRIVING', 'DRIVER_WAITING', 'CANCELLED_BY_PASSENGER', 'CANCELLED_BY_DRIVER', 'CANCELLED_BY_SYSTEM'],
  DRIVER_ARRIVING: ['DRIVER_WAITING', 'IN_PROGRESS', 'CANCELLED_BY_PASSENGER', 'CANCELLED_BY_DRIVER'],
  DRIVER_WAITING: ['IN_PROGRESS', 'CANCELLED_BY_PASSENGER', 'CANCELLED_BY_DRIVER'],
  IN_PROGRESS: ['COMPLETED', 'CANCELLED_BY_SYSTEM'],
  COMPLETED: [],
  CANCELLED_BY_PASSENGER: [],
  CANCELLED_BY_DRIVER: [],
  CANCELLED_BY_SYSTEM: [],
  EXPIRED: [],
};

/** Nome de cada situacao para as mensagens que aparecem nos aplicativos. */
const NOME_DA_SITUACAO: Partial<Record<RideStatus, string>> = {
  SCHEDULED: 'agendada',
  REQUESTED: 'pedida',
  SEARCHING: 'procurando motorista',
  DRIVER_ASSIGNED: 'aceita',
  DRIVER_ARRIVING: 'com o motorista a caminho',
  DRIVER_WAITING: 'com o motorista no local',
  IN_PROGRESS: 'em viagem',
  COMPLETED: 'concluída',
  CANCELLED_BY_PASSENGER: 'cancelada pelo passageiro',
  CANCELLED_BY_DRIVER: 'cancelada pelo motorista',
  CANCELLED_BY_SYSTEM: 'cancelada',
  EXPIRED: 'expirada',
};

/** O que a pessoa tentou fazer (para a mesma mensagem). */
const ACAO_DA_SITUACAO: Partial<Record<RideStatus, string>> = {
  SEARCHING: 'procurar motorista',
  DRIVER_ASSIGNED: 'aceitar',
  DRIVER_ARRIVING: 'avisar que está a caminho',
  DRIVER_WAITING: 'avisar que chegou ao local',
  IN_PROGRESS: 'iniciar a viagem',
  COMPLETED: 'finalizar a corrida',
  CANCELLED_BY_PASSENGER: 'cancelar',
  CANCELLED_BY_DRIVER: 'cancelar',
  CANCELLED_BY_SYSTEM: 'cancelar',
  EXPIRED: 'encerrar',
};

/** Situacoes em que a corrida ainda ocupa o motorista e o passageiro. */
/** Marca da corrida sem destino (no placeId do destino; sem mudar o banco). */
export const SEM_DESTINO = 'SEM_DESTINO';
export const TEXTO_SEM_DESTINO = 'Sem destino definido (pelo taxímetro)';

/** Corrida encerrada ha mais de um dia: o contato entre as duas pontas acabou. */
export function contatoEncerrado(
  corrida: { status: string; finishedAt?: Date | null; cancelledAt?: Date | null; updatedAt?: Date | null },
  agora: number = Date.now(),
): boolean {
  const abertas = ['SCHEDULED', 'REQUESTED', 'SEARCHING', 'DRIVER_ASSIGNED', 'DRIVER_ARRIVING', 'DRIVER_WAITING', 'IN_PROGRESS'];
  if (abertas.includes(corrida.status)) return false;
  const fim = corrida.finishedAt ?? corrida.cancelledAt ?? corrida.updatedAt;
  return !!fim && agora - fim.getTime() > 24 * 60 * 60_000;
}

/**
 * Varias entregas num pedido: cada parada do caminho leva quem recebe, o que vai e se ja
 * foi entregue (para o motorista confirmar uma a uma). Corrida comum: as paradas seguem como eram.
 */
export function mesclarParadas<T extends { sequence: number }>(
  stops: T[],
  entregas: Array<{ sequencia: number; descricao: string; destinatarioNome: string; destinatarioTelefone: string; entregueEm: string | null }>,
) {
  if (!entregas.length) return stops;
  return stops.map((p) => {
    const e = entregas.find((x) => x.sequencia === p.sequence);
    return e
      ? { ...p, entrega: { descricao: e.descricao, destinatarioNome: e.destinatarioNome, destinatarioTelefone: e.destinatarioTelefone, entregue: !!e.entregueEm } }
      : p;
  });
}

/** Minutos ate o embarque pela distancia em linha reta (x1,35 nas ruas, 25 km/h, +1 min para sair). */
export function chegadaEmMinutos(distanciaMetros: number): number {
  return Math.max(2, Math.ceil(((distanciaMetros / 1000) * 1.35 * 60) / 25) + 1);
}

/** No maximo ~400 pontos no caminho (o desenho fica igual e a resposta leve). */
export function resumirCaminho(c: Array<[number, number]>, maximo = 400): Array<[number, number]> {
  if (c.length <= maximo) return c;
  const passo = (c.length - 1) / (maximo - 1);
  return Array.from({ length: maximo }, (_, i) => c[Math.round(i * passo)]);
}

const EM_ABERTO: RideStatus[] = [
  'REQUESTED', 'SEARCHING', 'DRIVER_ASSIGNED', 'DRIVER_ARRIVING', 'DRIVER_WAITING', 'IN_PROGRESS',
];

@Injectable()
export class RidesService {
  private readonly logger = new Logger(RidesService.name);

  /** Destinos recentes do passageiro, no servidor (etapas 3 e 4). */
  readonly destinos: HistoricoDeDestinos;

  constructor(
    private readonly prisma: PrismaService,
    private readonly fare: FareService,
    private readonly geo: GeoService,
    private readonly push: PushService,
    private readonly config: AppConfigService,
    private readonly entregas: EntregasService,
  ) {
    this.destinos = new HistoricoDeDestinos(prisma);
  }

  /**
   * Destino da corrida. "Sem destino" (Evandro, 29/10/2026): o destino fica
   * no proprio embarque, marcado com placeId SEM_DESTINO, e o valor sai pelo
   * taximetro (o app mostra que o valor e estimado).
   */
  private destinoDe(input: { pickup: RidePointInput; dropoff?: RidePointInput; semDestino?: boolean }): RidePointInput {
    if (input.semDestino || !input.dropoff) {
      return {
        address: TEXTO_SEM_DESTINO,
        latitude: input.pickup.latitude,
        longitude: input.pickup.longitude,
        placeId: SEM_DESTINO,
      };
    }
    return input.dropoff;
  }

  /**
   * Distancia e tempo da viagem inteira: embarque -> paradas -> destino
   * (cada trecho pela estrada e guardado). Sem destino: so ate a ultima
   * parada (ou zero, so a bandeirada).
   */
  /** Pontos da viagem na ordem: embarque, paradas e destino (sem destino: sem ele). */
  private pontosDaViagem(
    pickup: { latitude: number; longitude: number },
    paradas: Array<{ latitude: number; longitude: number }>,
    destino: RidePointInput,
  ) {
    return [pickup, ...paradas, ...(destino.placeId === SEM_DESTINO ? [] : [destino])];
  }

  private async medirViagem(
    pickup: { latitude: number; longitude: number },
    paradas: Array<{ latitude: number; longitude: number }>,
    destino: RidePointInput,
  ): Promise<{ distanceMeters: number; durationSeconds: number; caminho: Array<[number, number]> }> {
    const pontos = this.pontosDaViagem(pickup, paradas, destino);
    let distanceMeters = 0;
    let durationSeconds = 0;
    const caminho: Array<[number, number]> = [];
    for (let i = 1; i < pontos.length; i++) {
      const t = await this.medirRota(pontos[i - 1], pontos[i]);
      distanceMeters += t.distanceMeters;
      durationSeconds += t.durationSeconds;
      caminho.push(...t.pontos);
    }
    return { distanceMeters, durationSeconds, caminho: resumirCaminho(caminho) };
  }

  /**
   * Distancia e tempo pela estrada (TomTom, pelo GeoService). Sem rota por rua, a estimativa
   * antiga (linha reta x 1,35 a 25 km/h) — que dava 479 min para Goiania.
   */
  private async medirRota(
    origem: { latitude: number; longitude: number },
    destino: { latitude: number; longitude: number },
  ): Promise<{ distanceMeters: number; durationSeconds: number; pontos: Array<[number, number]> }> {
    const r = await this.geo.rota(origem, destino).catch(() => null);
    if (r?.porRua && r.distanceMeters > 0) return { distanceMeters: r.distanceMeters, durationSeconds: r.durationSeconds, pontos: r.pontos };
    return { ...this.fare.estimarRota(origem, destino), pontos: [] };
  }

  // ------------------------------------------------------------------
  // Orcamento antes de chamar
  // ------------------------------------------------------------------

  // Sem limite de distancia (decisao do Evandro em 05/10/2026): o passageiro
  // pode ver quanto da uma corrida para qualquer lugar, mesmo fora da regiao.

  async estimar(input: EstimateRideInput, passengerId?: string) {
    // Entrega (Etapa 5): so na cidade com entrega ligada; nunca sem destino.
    const entrega = ehEntrega(input.category);
    let veiculosDaEntrega: Array<'CARRO' | 'MOTO'> = [];
    if (entrega) {
      veiculosDaEntrega = veiculosDaCidade((await this.entregas.exigirLigada(input.pickup)).veiculos);
      if (!input.dropoff || input.semDestino) throw BusinessException.validation('Informe o endereço de entrega.');
    }
    const destino = this.destinoDe(input);
    const semDestino = destino.placeId === SEM_DESTINO;
    // Trocou so a categoria ou o cupom (mesmos pontos, cotacao no prazo):
    // usa a medida assinada e nao pede a rota de novo a TomTom.
    const pontos = this.pontosDaViagem(input.pickup, input.paradas ?? [], destino);
    const medida = lerCotacao(input.cotacao, pontos, this.config.jwt.accessSecret);
    const rota = medida ? { ...medida, caminho: [] as Array<[number, number]> } : await this.medirViagem(input.pickup, input.paradas ?? [], destino);
    const orcamento = await this.fare.calcular({
      distanceMeters: rota.distanceMeters,
      durationSeconds: rota.durationSeconds,
      ...(input.scheduledFor ? { quando: input.scheduledFor } : {}),
      category: input.category ?? 'CARRO',
      pickup: input.pickup,
    });
    let descontoCents = 0;
    let cupom: string | null = null;
    if (input.couponCode && passengerId) {
      const v = await validarCupom(this.prisma, passengerId, input.couponCode, orcamento.totalCents);
      descontoCents = v.descontoCents;
      cupom = v.cupom.code;
    }
    return {
      flag: orcamento.flag,
      estimatedFareCents: orcamento.totalCents,
      discountCents: descontoCents,
      couponCode: cupom,
      totalToPayCents: orcamento.totalCents - descontoCents,
      category: orcamento.category,
      multiplier: orcamento.multiplier,
      timeCents: orcamento.timeCents,
      baseFareCents: orcamento.baseFareCents,
      distanceCents: orcamento.distanceCents,
      distanceMeters: orcamento.distanceMeters,
      durationSeconds: orcamento.durationSeconds,
      chargedDistanceMeters: orcamento.chargedDistanceMeters,
      minFareApplied: orcamento.minFareApplied,
      /** TAXIMETRO: o valor final sai do trajeto feito; FECHADO: e este. Sem destino: sempre taximetro. */
      cobranca: semDestino ? 'TAXIMETRO' : await lerCobranca(this.prisma),
      /** Sem destino: o valor e so a partida (bandeirada) — o final sai do taximetro. */
      semDestino,
      paradas: (input.paradas ?? []).length,
      moto: ehMoto(orcamento.category),
      // Mototaxi (Evandro, 10/10/2026): o passageiro escolhe Carro ou Moto,
      // vendo o preco de cada categoria ativa.
      opcoes: entrega ? [] : await this.opcoesDeCategoria(input, rota, passengerId),
      /** Entrega (10/11/2026): moto e/ou carro que a cidade aceita, com o preco de cada. */
      opcoesEntrega: entrega ? await this.opcoesDeEntrega(input, rota, veiculosDaEntrega) : [],
      /** Entrega de encomenda (tarifa propria da cidade). */
      entrega,
      /** Medida assinada: o app manda de volta no pedido (a rota nao e pedida de novo). */
      cotacao: medida && input.cotacao ? input.cotacao : assinarCotacao(pontos, rota, this.config.jwt.accessSecret),
      /** true = mesma medida da consulta anterior (o app mantem o caminho que ja desenhou). */
      medidaReaproveitada: !!medida,
      /**
       * Caminho pelas ruas desta mesma consulta (para o app de quem pediu
       * desenhar na confirmacao sem pedir a rota de novo). Vazio = sem rota.
       */
      pontos: rota.caminho,
    };
  }

  /** Preco da entrega de moto e de carro (a mesma rota, medida uma vez). */
  private async opcoesDeEntrega(
    input: EstimateRideInput,
    rota: { distanceMeters: number; durationSeconds: number },
    veiculos: Array<'CARRO' | 'MOTO'>,
  ) {
    const opcoes: Array<{ veiculo: 'CARRO' | 'MOTO'; category: string; nome: string; moto: boolean; estimatedFareCents: number }> = [];
    for (const veiculo of veiculos) {
      const category = codigoDaEntrega(veiculo);
      try {
        const o = await this.fare.calcular({
          distanceMeters: rota.distanceMeters,
          durationSeconds: rota.durationSeconds,
          category,
          pickup: input.pickup,
        });
        opcoes.push({ veiculo, category, nome: veiculo === 'MOTO' ? 'Moto' : 'Carro', moto: veiculo === 'MOTO', estimatedFareCents: o.totalCents });
      } catch {
        // Sem tarifa deste veiculo ainda: nao oferece.
      }
    }
    return opcoes;
  }

  /**
   * Preco da mesma viagem em cada categoria ligada NA CIDADE do embarque
   * (Popular, Conforto, Premium, Moto...), com o tempo de chegada do carro
   * mais perto daquela categoria. A rota (distancia e tempo) e a mesma para
   * todas: medida uma vez so.
   */
  private async opcoesDeCategoria(
    input: EstimateRideInput,
    rota: { distanceMeters: number; durationSeconds: number },
    passengerId?: string,
  ) {
    // A tarifa "Entrega" nunca aparece como opcao de corrida.
    const todas = await this.fare.categoriasNoPonto(input.pickup);
    const ativas = todas.filter((c) => c.ativa && !ehEntrega(c.codigo));
    const teste = passengerId ? await this.prisma.contaDeTeste(passengerId) : false;
    const opcoes: Array<{
      category: string;
      nome: string;
      moto: boolean;
      icone: string;
      descricao: string;
      capacidade: number;
      chegadaMinutos: number | null;
      estimatedFareCents: number;
      totalToPayCents: number;
    }> = [];
    for (const c of ativas) {
      try {
        const o = await this.fare.calcular({
          distanceMeters: rota.distanceMeters,
          durationSeconds: rota.durationSeconds,
          ...(input.scheduledFor ? { quando: input.scheduledFor } : {}),
          category: c.codigo,
          pickup: input.pickup,
        });
        let desconto = 0;
        if (input.couponCode && passengerId) {
          try {
            desconto = (await validarCupom(this.prisma, passengerId, input.couponCode, o.totalCents)).descontoCents;
          } catch {
            desconto = 0;
          }
        }
        // Chegada: o carro livre mais perto desta categoria, em linha reta
        // (sem gastar rota da TomTom); null = nenhum perto agora.
        const [perto] = await this.prisma.findNearbyDrivers({
          latitude: input.pickup.latitude,
          longitude: input.pickup.longitude,
          radiusMeters: 10_000,
          limit: 1,
          category: c.codigo,
          categorias: categoriasQueAtendem(c.codigo, todas),
          teste,
        });
        opcoes.push({
          category: c.codigo,
          nome: c.nome || c.codigo,
          moto: ehMoto(c.codigo),
          icone: c.icone,
          descricao: c.descricao,
          capacidade: c.capacidade,
          chegadaMinutos: perto ? chegadaEmMinutos(perto.distanceMeters) : null,
          estimatedFareCents: o.totalCents,
          totalToPayCents: Math.max(0, o.totalCents - desconto),
        });
      } catch {
        // Categoria sem tarifa configurada: nao aparece para escolher.
      }
    }
    return opcoes;
  }

  // ------------------------------------------------------------------
  // Passageiro chama
  // ------------------------------------------------------------------

  /**
   * `opcoes` e so do aplicativo Comercio (12/11/2026): a loja pode ter varias
   * entregas abertas ao mesmo tempo (`varias`) e grava o pedido comercial na
   * MESMA transacao da corrida (`aoCriar`), para que um toque repetido nao
   * crie duas entregas. Sem `opcoes`, nada muda para o passageiro.
   */
  async pedir(
    passengerId: string,
    input: RequestRideInput,
    opcoes: {
      varias?: boolean;
      paradasDeEntrega?: boolean;
      aoCriar?: (tx: Prisma.TransactionClient, rideId: string) => Promise<void>;
      /** Lancada pelo motorista ou pela Central: o passageiro pode nao ter o app para ver o codigo. */
      semCodigoDeEmbarque?: boolean;
      /** Pedido pelo app do passageiro: se o motorista chamado nao aceitar, o pedido acaba. */
      umaChamada?: boolean;
    } = {},
  ) {
    const jaTem = opcoes.varias
      ? null
      : await this.prisma.ride.findFirst({
          where: { passengerId, status: { in: EM_ABERTO } },
        });
    if (jaTem) {
      throw BusinessException.conflict(
        'Voce ja tem uma corrida em andamento.',
        ERROR_CODES.RIDE_INVALID_STATE,
      );
    }

    // Entrega (Etapa 5): com os dados de quem recebe vira categoria ENTREGA.
    const entrega = input.entrega ?? null;
    if (entrega || ehEntrega(input.category)) {
      if (!entrega) throw BusinessException.validation('Faltam os dados da entrega (o que vai e quem recebe).');
      if (!input.dropoff || input.semDestino) throw BusinessException.validation('Informe o endereço de entrega.');
      if (input.scheduledFor) throw BusinessException.validation('Entrega agendada ainda não está disponível.');
      // Varias entregas num pedido so (um veiculo, uma rota): so o app Comercio, que grava cada parada com o seu codigo.
      if ((input.paradas ?? []).length > 0 && !opcoes.paradasDeEntrega) throw BusinessException.validation('Entrega com paradas ainda não está disponível.');
      if ((input.paradas ?? []).length > MAX_ENTREGAS_POR_PEDIDO - 1) throw BusinessException.validation(`No máximo ${MAX_ENTREGAS_POR_PEDIDO} entregas por pedido.`);
      input = { ...input, category: entrega.veiculo ? codigoDaEntrega(entrega.veiculo) : CODIGO_ENTREGA };
    }
    const naCidade = entrega ? await this.entregas.exigirLigada(input.pickup) : null;
    // 10/11/2026: o cliente escolheu moto ou carro; tem que ser um que a cidade aceita.
    if (entrega?.veiculo && naCidade && !veiculosDaCidade(naCidade.veiculos).includes(entrega.veiculo)) {
      throw BusinessException.validation(entrega.veiculo === 'MOTO' ? 'Entrega de moto não está disponível nesta cidade.' : 'Entrega de carro não está disponível nesta cidade.');
    }
    const daEntrega = naCidade ? { ...naCidade, veiculos: entrega?.veiculo ?? naCidade.veiculos } : null;
    if (input.category && !entrega) {
      const categorias = await this.fare.categoriasNoPonto(input.pickup);
      if (!categorias.some((c) => c.codigo === input.category && c.ativa && !ehEntrega(c.codigo))) {
        throw BusinessException.validation('Esta categoria não está disponível agora.');
      }
    }

    // Agendada: de 30 minutos a 7 dias a frente, ate 3 por passageiro.
    const agendadaPara = input.scheduledFor ? new Date(input.scheduledFor) : null;
    if (agendadaPara) {
      const minutos = (agendadaPara.getTime() - Date.now()) / 60_000;
      if (minutos < 30) throw BusinessException.validation('Agende com pelo menos 30 minutos de antecedência.');
      if (minutos > 7 * 24 * 60) throw BusinessException.validation('Dá para agendar até 7 dias à frente.');
      const agendadas = await this.prisma.ride.count({ where: { passengerId, status: RideStatus.SCHEDULED } });
      if (agendadas >= 3) throw BusinessException.validation('Você já tem 3 corridas agendadas.');
    }

    const destino = this.destinoDe(input);
    const paradas = input.paradas ?? [];
    // A medida do orcamento (assinada) vale para os mesmos pontos: sem ela,
    // ou vencida, mede de novo.
    const rota =
      lerCotacao(input.cotacao, this.pontosDaViagem(input.pickup, paradas, destino), this.config.jwt.accessSecret) ??
      (await this.medirViagem(input.pickup, paradas, destino));
    const pedidoEm = new Date();
    // A bandeira e a do horario da viagem: agendada para as 23h paga noturna.
    let combinada: FareConfig | null = null;
    const orcamento = await this.fare.calcular({
      aoEscolherTabela: (linha) => (combinada = linha),
      distanceMeters: rota.distanceMeters,
      durationSeconds: rota.durationSeconds,
      quando: agendadaPara ?? pedidoEm,
      category: input.category ?? 'CARRO',
      pickup: input.pickup,
    });
    const cupom = input.couponCode
      ? await validarCupom(this.prisma, passengerId, input.couponCode, orcamento.totalCents)
      : null;

    // Codigo de embarque: so nas corridas de passageiro pedidas pelo app, nas
    // cidades que pedem (entrega usa o codigo proprio dela).
    const comCodigo = !entrega && !opcoes.semCodigoDeEmbarque && (await cidadePedeCodigo(this.prisma, input.pickup));

    const corrida = await this.prisma.withTransaction(async (tx) => {
      const criada = await tx.ride.create({
        data: {
          code: await this.codigoUnico(tx),
          // O passageiro diz ao motorista, que digita para iniciar —
          // garante que entrou a pessoa certa.
          pin: comCodigo ? generateNumericCode(4) : null,
          passengerId,
          status: agendadaPara ? RideStatus.SCHEDULED : RideStatus.REQUESTED,
          scheduledFor: agendadaPara,
          category: orcamento.category,
          multiplier: orcamento.multiplier,
          couponId: cupom?.cupom.id ?? null,
          discountCents: cupom?.descontoCents ?? 0,
          fareFlag: orcamento.flag,
          pickupAddress: input.pickup.address,
          pickupLat: input.pickup.latitude,
          pickupLng: input.pickup.longitude,
          pickupPlaceId: input.pickup.placeId,
          dropoffAddress: destino.address,
          dropoffLat: destino.latitude,
          dropoffLng: destino.longitude,
          dropoffPlaceId: destino.placeId,
          distanceMeters: orcamento.distanceMeters,
          durationSeconds: orcamento.durationSeconds,
          estimatedFareCents: orcamento.totalCents,
          commissionPercent: new Prisma.Decimal(orcamento.commissionPercent),
          paymentMethodType: input.paymentMethodType,
        },
      });
      if (combinada) await guardarTarifaDoPedido(tx, criada.id, combinada, await lerCobranca(this.prisma));
      if (entrega && daEntrega) await this.entregas.criar(tx, criada.id, entrega, daEntrega.veiculos);
      if (opcoes.aoCriar) await opcoes.aoCriar(tx, criada.id);
      if (paradas.length > 0) {
        await tx.rideStop.createMany({
          data: paradas.map((p, i) => ({
            rideId: criada.id,
            sequence: i + 1,
            address: p.address,
            latitude: p.latitude,
            longitude: p.longitude,
            placeId: p.placeId ?? null,
          })),
        });
      }
      await tx.rideStatusHistory.create({
        data: {
          rideId: criada.id,
          status: agendadaPara ? RideStatus.SCHEDULED : RideStatus.REQUESTED,
          actorId: passengerId,
          actorRole: UserRole.PASSENGER,
          latitude: input.pickup.latitude,
          longitude: input.pickup.longitude,
          // Agendada e entrega seguem procurando um motorista por vez.
          note: opcoes.umaChamada && !agendadaPara && !entrega ? MARCA_UMA_CHAMADA : null,
        },
      });
      return criada;
    });

    // A procura comeca em seguida, fora da transacao: gravar a corrida
    // nao pode depender de haver motorista livre neste instante. A
    // agendada espera a rotina de minuto (10 min antes do horario).
    if (!agendadaPara) await this.procurarMotorista(corrida.id);
    return this.detalhe(corrida.id, { userId: passengerId, papel: UserRole.PASSENGER });
  }

  /**
   * Chama UM motorista: o disponivel mais perto, dentro da distancia maxima
   * da cidade (regras em ./chamada).
   */
  async procurarMotorista(rideId: string) {
    const corrida = await this.prisma.ride.findUnique({ where: { id: rideId } });
    if (!corrida) throw BusinessException.notFound('Corrida nao encontrada.');
    if (corrida.status !== RideStatus.REQUESTED && corrida.status !== RideStatus.SEARCHING) {
      return { offered: 0 };
    }

    // Velocidade (09/10/2026, "ta demorando para notificar"): as consultas
    // independentes vao juntas e a busca dos motoristas e uma so.
    const [aberta, carteira, proprio, favoritos, bloqueados, ofertasAntes, teste, umaChamada, cidades] = await Promise.all([
      this.abrirProcura(rideId),
      // Carteira pre-paga: com o bloqueio ligado na Central, quem esta abaixo
      // do saldo minimo nao recebe chamado (a comissao nao teria de onde sair).
      regrasDaCarteira(this.prisma),
      // Motorista que pediu corrida como passageiro nao recebe o proprio chamado.
      this.prisma.driver.findUnique({ where: { userId: corrida.passengerId }, select: { id: true } }),
      // Favorito do passageiro livre dentro da distancia e chamado primeiro.
      this.favoritosDe(corrida.passengerId),
      // Motorista bloqueado pelo passageiro nunca recebe as corridas dele.
      this.bloqueadosDe(corrida.passengerId),
      // Quem ja foi chamado (ou recusou) esta corrida nao e chamado de novo.
      this.prisma.rideOffer.findMany({ where: { rideId }, select: { driverId: true, status: true, expiresAt: true } }),
      this.prisma.contaDeTeste(corrida.passengerId),
      this.pedidoDeUmaChamada(rideId),
      this.prisma.setting.findUnique({ where: { key: CHAVE_PRACAS } }),
    ]);
    // A corrida ja saiu da fase de procura.
    if (!aberta) return { offered: 0 };
    // Um por vez: enquanto um chamado toca, ninguem mais e chamado.
    if (ofertasAntes.some((o) => o.status === OfferStatus.PENDING && o.expiresAt > new Date())) return { offered: 0 };
    // Pedido pelo app: o motorista chamado nao aceitou, o pedido acaba aqui.
    if (umaChamada && ofertasAntes.length > 0) {
      await this.encerrarSemMotorista(rideId, MOTIVO_NAO_ACEITOU);
      return { offered: 0 };
    }
    const primeiraRodada = ofertasAntes.length === 0;
    const jaChamados = new Set(ofertasAntes.map((o) => o.driverId));
    const coleta = { latitude: corrida.pickupLat, longitude: corrida.pickupLng };

    // Revisao da loja: quem testa esta longe do motorista de teste, entao
    // vale qualquer distancia (so entre contas de teste).
    const revisao = teste && (await this.prisma.contaDeRevisao(corrida.passengerId));
    const raio = revisao ? 25_000_000 : distanciaDaChamadaM(pracaDoPonto(lerListaDePracas(cidades?.value), coleta));

    const daEntrega = ehEntrega(corrida.category) ? await this.entregas.daCorrida(rideId) : null;
    const achados = await this.prisma.findNearbyDrivers({
      ...coleta,
      radiusMeters: raio,
      // Folga para os ocupados e calados nao esconderem quem pode atender.
      limit: 60,
      // Online e calado (o Android derrubou o vigia) vai para o fim da fila: o push acorda o aparelho.
      incluirSemSinal: true,
      category: corrida.category,
      // So a categoria escolhida pelo passageiro (Evandro, 11/11/2026).
      categorias: daEntrega ? undefined : categoriasQueAtendem(corrida.category, await this.fare.categoriasNoPonto(coleta)),
      // Entrega: carro, moto ou os dois, como a Central ligou na cidade.
      ...(daEntrega ? { veiculos: (daEntrega.veiculos as 'CARRO' | 'MOTO' | 'TODOS') ?? 'TODOS' } : {}),
      teste,
    });
    let aptos = achados.filter(
      (m) => !bloqueados.includes(m.driverId) && !jaChamados.has(m.driverId) && !(proprio && m.driverId === proprio.id),
    );
    if (carteira.bloquear && aptos.length > 0) {
      const carteiras = await this.prisma.wallet.findMany({
        where: { driverId: { in: aptos.map((m) => m.driverId) } },
        select: { driverId: true, balanceCents: true },
      });
      const saldo = new Map(carteiras.map((w) => [w.driverId, w.balanceCents]));
      aptos = aptos.filter((m) => !semSaldo(saldo.get(m.driverId) ?? 0, carteira.minimoCents));
    }
    // So chama quem recebe a forma de pagamento escolhida no pedido.
    if (aptos.length > 0) {
      const donos = await this.prisma.driver.findMany({
        where: { id: { in: aptos.map((m) => m.driverId) } },
        select: { id: true, user: { select: { metadata: true } } },
      });
      const naoRecebe = new Set(
        donos.filter((d) => !recebeEstaForma(d.user?.metadata, corrida.paymentMethodType)).map((d) => d.id),
      );
      aptos = aptos.filter((m) => !naoRecebe.has(m.driverId));
    }
    // Aprovado sem as fotos e com o prazo vencido: nao recebe ate enviar.
    if (aptos.length > 0) {
      const fotos = await situacaoDasFotos(this.prisma, aptos.map((m) => m.driverId));
      aptos = aptos.filter((m) => !fotos.get(m.driverId)?.atrasado);
    }

    let fila: typeof aptos = [];
    if (aptos.length > 0) {
      const janela = (Math.max(MINUTOS_DE_PAUSA_DA_RECUSA, MINUTOS_PARA_TENTAR_OUTRO) + 1) * 60_000;
      const desde = new Date(Date.now() - janela);
      const recentes = await this.prisma.rideOffer.findMany({
        where: {
          driverId: { in: aptos.map((m) => m.driverId) },
          OR: [{ expiresAt: { gt: desde } }, { respondedAt: { gt: desde } }],
        },
        select: { driverId: true, status: true, expiresAt: true, respondedAt: true, ride: { select: { passengerId: true } } },
      });
      const { tocando, emPausa, deixouVencer } = separarMotoristas(recentes, corrida.passengerId);
      fila = filaDaChamada(
        aptos.filter((m) => !tocando.has(m.driverId) && !emPausa.has(m.driverId)),
        { favoritos: primeiraRodada ? favoritos : [], deixouVencer },
      );
    }

    for (const m of fila) {
      // Tempo de chegada pelas ruas; sem a rota, linha reta x 1,35 a 25 km/h.
      const r = (await this.chegadaPelaRua([m], coleta)).get(m.driverId);
      const resultado = await this.chamarUm(rideId, m.driverId, {
        distanceKm: (r?.distanceMeters ?? m.distanceMeters * 1.35) / 1000,
        etaSeconds: r?.durationSeconds ?? Math.round(((m.distanceMeters * 1.35) / 1000 / 25) * 3600),
      });
      // Outro pedido pegou este motorista neste instante: tenta o seguinte.
      if (resultado === 'ocupado') continue;
      if (resultado === 'parar') return { offered: 0 };
      avisarOfertaNova(m.driverId);
      // Push (Firebase): acorda o celular mesmo se o Android fechou o app.
      void this.push.chamadoParaMotorista(m.driverId).catch(() => undefined);
      return { offered: 1, radiusMeters: raio };
    }

    this.logger.warn(`Corrida ${rideId}: nenhum motorista disponivel.`);
    return { offered: 0 };
  }

  /**
   * Grava o chamado com a corrida e o motorista travados: duas consultas ao
   * mesmo tempo nao chamam dois motoristas, nem dois pedidos o mesmo.
   */
  private async chamarUm(
    rideId: string,
    driverId: string,
    chegada: { distanceKm: number; etaSeconds: number },
  ): Promise<'chamado' | 'ocupado' | 'parar'> {
    return this.prisma.withTransaction(async (tx) => {
      await tx.$queryRaw`SELECT id FROM rides WHERE id = ${rideId}::uuid FOR UPDATE`;
      const agora = new Date();
      const corrida = await tx.ride.findUnique({ where: { id: rideId }, select: { status: true } });
      if (!corrida || (corrida.status !== RideStatus.SEARCHING && corrida.status !== RideStatus.REQUESTED)) return 'parar';
      const tocandoNela = await tx.rideOffer.count({ where: { rideId, status: OfferStatus.PENDING, expiresAt: { gt: agora } } });
      if (tocandoNela > 0) return 'parar';
      await tx.$queryRaw`SELECT id FROM drivers WHERE id = ${driverId}::uuid FOR NO KEY UPDATE`;
      const tocandoNele = await tx.rideOffer.count({ where: { driverId, status: OfferStatus.PENDING, expiresAt: { gt: agora } } });
      if (tocandoNele > 0) return 'ocupado';
      const criada = await tx.rideOffer.createMany({
        data: [{ rideId, driverId, ...chegada, expiresAt: new Date(agora.getTime() + SEGUNDOS_PARA_RESPONDER * 1000) }],
        skipDuplicates: true,
      });
      return criada.count === 1 ? 'chamado' : 'ocupado';
    });
  }

  /** Pedido feito pelo app (uma chamada so), sem a Central ter assumido depois. */
  private async pedidoDeUmaChamada(rideId: string): Promise<boolean> {
    const marcas = await this.prisma.rideStatusHistory.findMany({
      where: { rideId, OR: [{ note: MARCA_UMA_CHAMADA }, { actorRole: UserRole.ADMIN }] },
      select: { actorRole: true },
    });
    return marcas.length > 0 && marcas.every((m) => m.actorRole !== UserRole.ADMIN);
  }

  /** Encerra a procura sem motorista (o passageiro pode pedir de novo). */
  private async encerrarSemMotorista(rideId: string, motivo: string): Promise<void> {
    const mudou = await this.prisma.ride.updateMany({
      where: { id: rideId, status: { in: [RideStatus.SEARCHING, RideStatus.REQUESTED] } },
      data: { status: RideStatus.EXPIRED, cancelledAt: new Date(), cancellationReason: motivo },
    });
    if (mudou.count === 0) return;
    await this.prisma.rideOffer.updateMany({
      where: { rideId, status: OfferStatus.PENDING },
      data: { status: OfferStatus.EXPIRED, respondedAt: new Date() },
    });
    await this.prisma.rideStatusHistory.create({
      data: { rideId, status: RideStatus.EXPIRED, note: motivo },
    });
  }

  /**
   * Quantos dos motoristas mais perto (em linha reta) ganham a rota pelas
   * ruas ate o embarque, para o tempo de chegada certo. Variavel
   * ROTA_NOS_MAIS_PROXIMOS no Render (0 desliga). Cada um gasta 1 pedido de
   * rota da TomTom; no modo economia nao pede (fica a linha reta).
   *
   * Padrao 0 desde 30/10/2026 (Etapa 4, custo da TomTom): o app do motorista
   * ja pede a mesma rota (dele ate o embarque) quando o chamado chega e mostra
   * a distancia e o tempo dela. O servidor manda so a conta aproximada
   * (linha reta x 1,35 a 25 km/h) e nao paga a rota duas vezes. Nao mexe no
   * preco (o preco vem do orcamento).
   */
  static quantosPelaRua(env: Record<string, string | undefined> = process.env): number {
    const n = Number(env.ROTA_NOS_MAIS_PROXIMOS ?? 0);
    return Number.isInteger(n) && n >= 0 && n <= 5 ? n : 0;
  }

  private async chegadaPelaRua(
    motoristas: Array<{ driverId: string; latitude: number; longitude: number }>,
    embarque: { latitude: number; longitude: number },
  ): Promise<Map<string, { distanceMeters: number; durationSeconds: number }>> {
    const mapa = new Map<string, { distanceMeters: number; durationSeconds: number }>();
    const primeiros = motoristas.slice(0, RidesService.quantosPelaRua());
    const rotas = await Promise.all(
      primeiros.map((m) => this.geo.rota({ latitude: m.latitude, longitude: m.longitude }, embarque, false).catch(() => null)),
    );
    primeiros.forEach((m, i) => {
      const r = rotas[i];
      if (r?.porRua && r.distanceMeters > 0) mapa.set(m.driverId, { distanceMeters: r.distanceMeters, durationSeconds: r.durationSeconds });
    });
    return mapa;
  }

  // ------------------------------------------------------------------
  // Motorista responde
  // ------------------------------------------------------------------

  /** Ultima vez que a pergunta por chamados marcou o motorista como vivo. */
  private readonly vivoEm = new Map<string, number>();

  /**
   * Chamados abertos para este motorista. Com [aguardarSegundos], se nao ha
   * nenhum agora, espera ate esse tempo por um novo (resposta na hora em que
   * a corrida e oferecida).
   */
  async chamados(driverId: string, aguardarSegundos = 0) {
    const lista = await this.chamadosAgora(driverId);
    if (lista.length > 0 || aguardarSegundos <= 0) return lista;
    await esperarOferta(driverId, Math.min(aguardarSegundos, 25) * 1000);
    return this.chamadosAgora(driverId);
  }

  private async chamadosAgora(driverId: string) {
    const agora = new Date();
    // Enquanto o aparelho pergunta por chamados, ele esta online.
    await tocarJornada(this.prisma, driverId).catch(() => undefined);
    // E continua valendo para receber corrida mesmo PARADO: a posicao so era
    // renovada quando o GPS andava 20 m, e o motorista parado no ponto saia
    // da busca em 2 minutos (o chamado so chegava quando ele se mexia).
    const ultimo = this.vivoEm.get(driverId) ?? 0;
    if (agora.getTime() - ultimo > 30_000) {
      this.vivoEm.set(driverId, agora.getTime());
      await this.prisma.driverLocation
        .updateMany({ where: { driverId, isOnline: true }, data: { lastSeenAt: agora } })
        .catch(() => undefined);
    }
    const ofertas: Array<
      RideOffer & {
        ride: Ride & {
          passenger: { name: string };
          stops: Array<{ sequence: number; address: string; latitude: number; longitude: number }>;
          entrega: Parameters<EntregasService['publico']>[0];
        };
      }
    > =
      await this.prisma.rideOffer.findMany({
      where: { driverId, status: OfferStatus.PENDING, expiresAt: { gt: agora } },
      include: {
        ride: {
          include: {
            passenger: { select: { name: true } },
            stops: { orderBy: { sequence: 'asc' }, select: { sequence: true, address: true, latitude: true, longitude: true } },
            entrega: true,
          },
        },
      },
      orderBy: { createdAt: 'asc' },
    });
    const abertas = ofertas.filter((o) => o.ride.status === RideStatus.SEARCHING);
    if (abertas.length === 0) return [];
    // Valor liquido do motorista (depende do modelo financeiro dele) e a
    // nota do passageiro: as duas consultas juntas (cada uma custa ~0,2 s).
    const [motorista, notas] = await Promise.all([
      this.prisma.driver.findUnique({
        where: { id: driverId },
        select: { financeModel: true, customCommissionPercent: true, fixedFeeCents: true },
      }),
      this.prisma.rating.groupBy({
        by: ['targetId'],
        where: { targetId: { in: abertas.map((o) => o.ride.passengerId) }, targetDriverId: null },
        _avg: { score: true },
        _count: { _all: true },
      }),
    ]);
    const liquido = (valor: number, percentual: number) => {
      if (motorista?.financeModel === 'PERCENTUAL' && motorista.customCommissionPercent != null) {
        return Math.round(valor * (1 - Number(motorista.customCommissionPercent) / 100));
      }
      if (motorista?.financeModel === 'TAXA_FIXA') return Math.max(valor - (motorista.fixedFeeCents ?? 0), 0);
      if (motorista?.financeModel === 'MENSALIDADE') return valor;
      return Math.round(valor * (1 - percentual / 100));
    };
    const notaDe = (id: string) => {
      const n = notas.find((x) => x.targetId === id);
      return n?._avg.score ? Math.round(n._avg.score * 10) / 10 : 5;
    };
    // Varias entregas: quem recebe em cada parada (so as ofertas que sao entrega).
    const daEntrega = new Map<string, ReturnType<EntregasService['publicoParadas']>>();
    for (const o of abertas) {
      if (o.ride.entrega) daEntrega.set(o.ride.id, this.entregas.publicoParadas(await this.entregas.paradasDaCorrida(o.ride.id), 'motorista'));
    }
    return abertas
      .map((o) => ({
        offerId: o.id,
        rideId: o.rideId,
        code: o.ride.code,
        pickupAddress: o.ride.pickupAddress,
        dropoffAddress: o.ride.dropoffAddress,
        estimatedFareCents: o.ride.estimatedFareCents,
        distanceKm: o.distanceKm,
        etaSeconds: o.etaSeconds,
        expiresAt: o.expiresAt,
        /** Corrida agendada: horario combinado com o passageiro. */
        scheduledFor: o.ride.scheduledFor,
        /** Desconto de cupom (o motorista recebe do passageiro o valor menos isto). */
        discountCents: o.ride.discountCents,
        // Coordenadas: a tela de oferta desenha embarque e destino no mapa
        // ANTES do motorista aceitar. So o endereco escrito nao basta.
        pickupLat: o.ride.pickupLat,
        pickupLng: o.ride.pickupLng,
        dropoffLat: o.ride.dropoffLat,
        dropoffLng: o.ride.dropoffLng,
        tripDistanceMeters: o.ride.distanceMeters,
        tripDurationSeconds: o.ride.durationSeconds,
        commissionPercent: Number(o.ride.commissionPercent),
        /** O que sobra para o motorista depois da taxa da Central. */
        driverNetCents: liquido(o.ride.estimatedFareCents, Number(o.ride.commissionPercent)),
        passengerName: o.ride.passenger?.name ?? 'Passageiro',
        passengerRating: notaDe(o.ride.passengerId),
        // O motorista precisa saber antes de aceitar como vai receber.
        paymentMethodType: o.ride.paymentMethodType,
        /** Etapa 3: paradas no caminho e corrida sem destino (taximetro). */
        paradas: mesclarParadas(o.ride.stops, daEntrega.get(o.ride.id) ?? []),
        semDestino: o.ride.dropoffPlaceId === SEM_DESTINO,
        /** Etapa 5: entrega de encomenda (o item e quem recebe; o codigo nunca). */
        entrega: this.entregas.publico(o.ride.entrega, 'motorista'),
      }));
  }

  /**
   * Carros disponiveis perto do passageiro, para o mapa da tela inicial.
   * Sem identificar o motorista; posicao de ~11 m e rumo para o carro andar
   * no sentido da rua (regras em carros-perto.ts).
   */
  async carrosPerto(lat: number, lng: number, userId?: string) {
    const teste = userId ? await this.prisma.contaDeTeste(userId) : false;
    // Cada categoria ativa (carro e moto aparecem com o desenho certo).
    const todas = await this.fare.categoriasNoPonto({ latitude: lat, longitude: lng });
    const ativas = todas.filter((c) => c.ativa);
    const listas = await Promise.all(
      ativas.map(async (c) =>
        (
          await this.prisma.findNearbyDrivers({
            latitude: lat,
            longitude: lng,
            radiusMeters: 5000,
            limit: 12,
            category: c.codigo,
            categorias: categoriasQueAtendem(c.codigo, todas),
            teste,
          })
        ).map((m) => ({ ...m, category: c.codigo })),
      ),
    );
    const vistos = new Set<string>();
    const perto = listas
      .flat()
      .sort((a, b) => a.distanceMeters - b.distanceMeters)
      .filter((m) => (vistos.has(m.driverId) ? false : (vistos.add(m.driverId), true)))
      .slice(0, 12);
    const dia = diaDeBrasilia();
    const segredo = this.config.jwt.accessSecret;
    return perto.map((m) => ({
      id: idAnonimo(m.driverId, segredo, dia),
      latitude: posicaoAproximada(Number(m.latitude)),
      longitude: posicaoAproximada(Number(m.longitude)),
      distanceMeters: Math.round(m.distanceMeters),
      rumo: rumoArredondado(m.heading == null ? null : Number(m.heading)),
      situacao: 'LIVRE' as const,
      category: m.category,
      moto: ehMoto(m.category),
    }));
  }

  async aceitar(driverId: string, rideId: string) {
    return this.prisma.withTransaction(async (tx) => {
      // Trava a linha da corrida: dois motoristas tocando "aceitar" no
      // mesmo segundo nao podem ambos levar a mesma corrida.
      const travadas = await tx.$queryRaw<Array<{ id: string; status: RideStatus }>>`
        SELECT id, status FROM rides WHERE id = ${rideId}::uuid FOR UPDATE
      `;
      if (travadas.length === 0) throw BusinessException.notFound('Corrida nao encontrada.');
      if (travadas[0].status !== RideStatus.SEARCHING) {
        throw new BusinessException(
          ERROR_CODES.RIDE_INVALID_STATE,
          'Esta corrida ja foi atendida por outro motorista.',
        );
      }

      const oferta = await tx.rideOffer.findUnique({
        where: { rideId_driverId: { rideId, driverId } },
      });
      if (!oferta) throw BusinessException.forbidden('Esta corrida nao foi oferecida a voce.');
      if (oferta.expiresAt < new Date()) {
        throw new BusinessException(ERROR_CODES.RIDE_INVALID_STATE, 'O tempo para aceitar terminou.');
      }

      // Mesma trava da mudanca de dados do carro: uma coisa de cada vez.
      await tx.$queryRaw`SELECT id FROM drivers WHERE id = ${driverId}::uuid FOR NO KEY UPDATE`;
      const motorista = await tx.driver.findUnique({
        where: { id: driverId },
        include: { vehicles: { where: { isActive: true }, take: 1 } },
      });
      if (!motorista) throw BusinessException.notFound('Motorista nao encontrado.');
      if (!motorista.vehicles[0]) {
        throw BusinessException.validation('Voce esta sem carro liberado. Confira em Meus veiculos.');
      }

      await tx.ride.update({
        where: { id: rideId },
        data: {
          driverId,
          vehicleId: motorista.vehicles[0].id,
          status: RideStatus.DRIVER_ASSIGNED,
          acceptedAt: new Date(),
        },
      });
      await tx.rideOffer.update({
        where: { id: oferta.id },
        data: { status: OfferStatus.ACCEPTED, respondedAt: new Date() },
      });
      // As demais ofertas desta corrida perdem a validade na hora.
      await tx.rideOffer.updateMany({
        where: { rideId, status: OfferStatus.PENDING },
        data: { status: OfferStatus.EXPIRED, respondedAt: new Date() },
      });
      // O motorista sai da fila enquanto estiver nesta corrida.
      await tx.driverLocation.updateMany({
        where: { driverId },
        data: { isAvailable: false },
      });
      await tx.rideStatusHistory.create({
        data: {
          rideId,
          status: RideStatus.DRIVER_ASSIGNED,
          actorId: driverId,
          actorRole: UserRole.DRIVER,
        },
      });
      // O codigo de embarque nunca vai para o motorista.
      return { ok: true, rideId };
    });
  }

  async recusar(driverId: string, rideId: string) {
    const oferta = await this.prisma.rideOffer.findUnique({
      where: { rideId_driverId: { rideId, driverId } },
    });
    if (!oferta) throw BusinessException.notFound('Chamado nao encontrado.');
    // Toque atrasado (o tempo ja acabou, ou o chamado ja foi fechado) nao
    // vale como recusa: quem so deixou vencer nao e punido.
    const recusou = await this.prisma.rideOffer.updateMany({
      where: { id: oferta.id, status: OfferStatus.PENDING, expiresAt: { gt: new Date() } },
      data: { status: OfferStatus.DECLINED, respondedAt: new Date() },
    });
    if (recusou.count === 1) await this.procurarMotorista(rideId);
    return { ok: true };
  }

  // ------------------------------------------------------------------
  // Andamento da corrida
  // ------------------------------------------------------------------

  async cheguei(driverId: string, rideId: string, onde?: { latitude: number; longitude: number }) {
    const corrida = await this.daCorridaDoMotorista(driverId, rideId);
    this.exigirTransicao(corrida.status, RideStatus.DRIVER_WAITING);
    await this.gravarSeNaoMudou(this.prisma, rideId, [corrida.status], driverId, {
      status: RideStatus.DRIVER_WAITING,
      arrivedAt: new Date(),
    });
    await this.registrar(rideId, RideStatus.DRIVER_WAITING, driverId, UserRole.DRIVER, onde);
    return this.detalhe(rideId);
  }

  async aCaminho(driverId: string, rideId: string, onde?: { latitude: number; longitude: number }) {
    const corrida = await this.daCorridaDoMotorista(driverId, rideId);
    this.exigirTransicao(corrida.status, RideStatus.DRIVER_ARRIVING);
    await this.gravarSeNaoMudou(this.prisma, rideId, [corrida.status], driverId, {
      status: RideStatus.DRIVER_ARRIVING,
    });
    await this.registrar(rideId, RideStatus.DRIVER_ARRIVING, driverId, UserRole.DRIVER, onde);
    return this.detalhe(rideId);
  }

  async iniciar(driverId: string, rideId: string, onde?: { latitude: number; longitude: number }, codigoEmbarque?: string) {
    const corrida = await this.daCorridaDoMotorista(driverId, rideId);
    this.exigirTransicao(corrida.status, RideStatus.IN_PROGRESS);
    await conferirCodigoDeEmbarque(this.prisma, corrida, driverId, codigoEmbarque);
    await this.gravarSeNaoMudou(this.prisma, rideId, [corrida.status], driverId, {
      status: RideStatus.IN_PROGRESS,
      startedAt: new Date(),
    });
    await this.registrar(rideId, RideStatus.IN_PROGRESS, driverId, UserRole.DRIVER, onde);
    // Entrega: "iniciar" e o motorista confirmando que coletou a encomenda.
    if (ehEntrega(corrida.category)) await this.entregas.coletou(rideId);
    return this.detalhe(rideId);
  }

  // ------------------------------------------------------------------
  // Taximetro (Evandro, 08/10/2026: "a contagem do valor na corrida")
  // ------------------------------------------------------------------

  /**
   * Ultima medicao do celular do motorista durante a viagem. Fica so na
   * memoria: serve para o passageiro acompanhar o valor; no fim, o celular
   * manda a medicao de novo.
   */
  private readonly taximetros = new Map<string, { distanceMeters: number; stoppedSeconds?: number; em: number }>();

  async registrarTaximetro(driverId: string, rideId: string, distanceMeters: number, stoppedSeconds?: number) {
    const corrida = await this.daCorridaDoMotorista(driverId, rideId);
    if (corrida.status !== RideStatus.IN_PROGRESS) return { ok: false };
    this.taximetros.set(rideId, {
      distanceMeters: Math.round(distanceMeters),
      stoppedSeconds: stoppedSeconds != null ? Math.round(stoppedSeconds) : undefined,
      em: Date.now(),
    });
    if (this.taximetros.size > 500) {
      const velho = Date.now() - 6 * 3_600_000;
      for (const [id, t] of this.taximetros) if (t.em < velho) this.taximetros.delete(id);
    }
    return { ok: true };
  }

  /**
   * Distancia, tempo e espera que valem no fim.
   * TAXIMETRO: distancia medida pelo celular (conferida), tempo de viagem e
   * espera no embarque pelo relogio do SERVIDOR (do "cheguei" ao "iniciar").
   * FECHADO: o estimado no pedido, sem espera.
   */
  private async medicaoFinal(corrida: Ride, input: FinishRideInput, combinado?: ModoCobranca) {
    const modo = corrida.dropoffPlaceId === SEM_DESTINO ? 'TAXIMETRO' : (combinado ?? (await lerCobranca(this.prisma)));
    if (modo === 'FECHADO') {
      return { modo, distanceMeters: corrida.distanceMeters, durationSeconds: corrida.durationSeconds, waitingSeconds: 0, paradasSeconds: 0 };
    }
    const agora = Date.now();
    const durationSeconds = corrida.startedAt
      ? Math.max(0, Math.round((agora - corrida.startedAt.getTime()) / 1000))
      : (input.durationSeconds ?? corrida.durationSeconds);
    const waitingSeconds =
      corrida.arrivedAt && corrida.startedAt
        ? Math.max(0, Math.round((corrida.startedAt.getTime() - corrida.arrivedAt.getTime()) / 1000))
        : 0;
    let fim: { latitude: number; longitude: number } | null =
      input.latitude != null && input.longitude != null ? { latitude: input.latitude, longitude: input.longitude } : null;
    if (!fim && corrida.driverId) {
      const p = await this.posicaoDoMotorista(corrida.driverId).catch(() => null);
      if (p) fim = { latitude: p.latitude, longitude: p.longitude };
    }
    const embarque = { latitude: corrida.pickupLat, longitude: corrida.pickupLng };
    const distanceMeters = await distanciaDoTaximetro({
      medida: input.distanceMeters ?? this.taximetros.get(corrida.id)?.distanceMeters,
      embarque,
      fim,
      estimadaMetros: corrida.distanceMeters,
      porRuaAte: async (ate) => (await this.medirRota(embarque, ate)).distanceMeters,
      duracaoSegundos: corrida.startedAt ? durationSeconds : null,
    });
    // Paradas no meio da viagem (passageiro pediu para esperar) somam com a
    // espera no embarque: a mesma tarifa de minuto parado e a mesma franquia.
    const paradasSeconds = paradasQueValem(
      input.stoppedSeconds ?? this.taximetros.get(corrida.id)?.stoppedSeconds,
      durationSeconds,
      distanceMeters,
    );
    return { modo, distanceMeters, durationSeconds, waitingSeconds: waitingSeconds + paradasSeconds, paradasSeconds };
  }

  /**
   * O que o taximetro marca agora (aparece no canto da tela do motorista e
   * do passageiro). Mesma conta do fim da corrida.
   */
  private async taximetroAoVivo(corrida: Ride) {
    const guardada = await lerTarifaDoPedido(this.prisma, corrida.id);
    const modo = corrida.dropoffPlaceId === SEM_DESTINO ? 'TAXIMETRO' : (guardada?.cobranca ?? (await lerCobranca(this.prisma)));
    const embarque = { latitude: corrida.pickupLat, longitude: corrida.pickupLng };
    const tabela = guardada?.linha ?? (await this.fare.tabelaDaCorrida(corrida.category, corrida.fareFlag, embarque));
    const tarifa = tabela
      ? {
          baseFareCents: tabela.baseFareCents,
          perKmCents: tabela.perKmCents,
          perMinuteCents: tabela.perMinuteCents,
          waitingPerMinuteCents: tabela.waitingPerMinuteCents,
          freeDistanceMeters: tabela.freeDistanceMeters,
          freeWaitingSeconds: tabela.freeWaitingSeconds,
          minFareCents: tabela.minFareCents,
          multiplier: Number(corrida.multiplier),
        }
      : null;
    let taximetro: {
      distanceMeters: number;
      durationSeconds: number;
      waitingSeconds: number;
      paradasSeconds: number;
      valorCents: number;
      atualizadoEm: string | null;
    } | null = null;
    if (corrida.status === RideStatus.IN_PROGRESS && corrida.startedAt && modo === 'TAXIMETRO') {
      const medida = this.taximetros.get(corrida.id);
      const durationSeconds = Math.max(0, Math.round((Date.now() - corrida.startedAt.getTime()) / 1000));
      const waitingSeconds = corrida.arrivedAt
        ? Math.max(0, Math.round((corrida.startedAt.getTime() - corrida.arrivedAt.getTime()) / 1000))
        : 0;
      const distanceMeters = medida?.distanceMeters ?? 0;
      const paradasSeconds = paradasQueValem(medida?.stoppedSeconds, durationSeconds, distanceMeters);
      const o = await this.fare.calcular({
        distanceMeters,
        durationSeconds,
        waitingSeconds: waitingSeconds + paradasSeconds,
        flag: corrida.fareFlag,
        category: corrida.category,
        multiplier: Number(corrida.multiplier),
        pickup: embarque,
        tabela: guardada?.linha,
      });
      taximetro = {
        distanceMeters,
        durationSeconds,
        waitingSeconds,
        paradasSeconds,
        valorCents: o.totalCents,
        atualizadoEm: medida ? new Date(medida.em).toISOString() : null,
      };
    }
    return { cobranca: modo, tarifa, taximetro };
  }

  /**
   * Varias entregas num pedido: o motorista confirma uma parada do caminho com o
   * codigo de quem recebeu, na ordem da rota, com a corrida em andamento.
   */
  async entregarParada(driverId: string, rideId: string, sequencia: number, codigo: string | null | undefined) {
    const corrida = await this.daCorridaDoMotorista(driverId, rideId);
    if (!ehEntrega(corrida.category)) throw BusinessException.validation('Esta corrida não é uma entrega.');
    if (corrida.status !== RideStatus.IN_PROGRESS) throw BusinessException.validation('Inicie a viagem (coleta feita) antes de entregar.');
    await this.entregas.entregarParada(rideId, sequencia, codigo);
    return { ok: true, sequencia };
  }

  /**
   * Fim da corrida.
   *
   * O aplicativo manda o que mediu, e o servidor recalcula o preco pela
   * tabela vigente. Se o GPS falhou e nao veio medicao, usa-se o que foi
   * estimado no pedido — melhor cobrar o combinado do que cobrar zero.
   */
  async finalizar(driverId: string, rideId: string, input: FinishRideInput) {
    const corrida = await this.daCorridaDoMotorista(driverId, rideId);
    this.exigirTransicao(corrida.status, RideStatus.COMPLETED);
    // Entrega: so termina com o codigo de 4 digitos de quem recebe.
    if (ehEntrega(corrida.category)) {
      // Varias entregas: as do caminho precisam estar entregues (cada uma com o seu codigo) antes da ultima.
      await this.entregas.exigirParadasEntregues(rideId);
      await this.entregas.conferirAoEntregar(rideId, input.codigoEntrega);
    }

    const guardada = await lerTarifaDoPedido(this.prisma, rideId);
    const medida = await this.medicaoFinal(corrida, input, guardada?.cobranca);
    const distancia = medida.distanceMeters;
    const duracao = medida.durationSeconds;
    this.taximetros.delete(rideId);

    // A bandeira e a do PEDIDO, nao a do instante em que terminou: quem
    // chamou as 21h55 nao paga noturna por ter descido as 22h05.
    const orcamento = await this.fare.calcular({
      tabela: guardada?.linha,
      distanceMeters: distancia,
      durationSeconds: duracao,
      waitingSeconds: medida.waitingSeconds,
      flag: corrida.fareFlag,
      category: corrida.category,
      multiplier: Number(corrida.multiplier),
      // Cidade do embarque: os mesmos valores da cidade usados no pedido.
      pickup: { latitude: corrida.pickupLat, longitude: corrida.pickupLng },
      motorista: await this.prisma.driver.findUnique({
        where: { id: driverId },
        select: { financeModel: true, customCommissionPercent: true, fixedFeeCents: true },
      }),
    });

    // Cupom: o desconto e recalculado sobre o valor final e a plataforma
    // devolve esse valor ao motorista na carteira.
    const cupom = corrida.couponId ? await this.prisma.coupon.findUnique({ where: { id: corrida.couponId } }) : null;
    const descontoCents = cupom ? descontoDoCupom(cupom, orcamento.totalCents) : 0;

    return this.prisma.withTransaction(async (tx) => {
      // Grava o encerramento; a carteira vem depois.
      await this.gravarSeNaoMudou(tx, rideId, [corrida.status], driverId, {
        status: RideStatus.COMPLETED,
        discountCents: descontoCents,
        finishedAt: new Date(),
        distanceMeters: distancia,
        durationSeconds: duracao,
        finalFareCents: orcamento.totalCents,
        commissionCents: orcamento.commissionCents,
        driverEarningCents: orcamento.driverEarningCents,
        chargedDistanceMeters: orcamento.chargedDistanceMeters,
        chargedWaitingSeconds: orcamento.chargedWaitingSeconds,
      });

      // Carteira PRE-PAGA: o passageiro paga o motorista direto (o dinheiro
      // nao passa pela plataforma). Por isso a carteira nao recebe o valor
      // da corrida — so desconta a comissao dos creditos que o motorista
      // comprou com a Central. Nada se apaga: correcao vira lancamento novo,
      // e cada linha guarda o saldo que ficou depois dela.
      const carteira = await tx.wallet.upsert({ where: { driverId }, update: {}, create: { driverId } });
      // O saldo muda por soma no proprio banco.
      const bonusCents = cupom && descontoCents > 0 ? descontoCents : 0;
      const atualizada = await tx.wallet.update({
        where: { id: carteira.id },
        data: {
          balanceCents: { increment: bonusCents - orcamento.commissionCents },
          totalEarnedCents: { increment: orcamento.driverEarningCents },
        },
      });
      const aposComissao = atualizada.balanceCents - bonusCents;
      if (orcamento.commissionCents > 0) {
        await tx.walletTransaction.create({
          data: {
            walletId: carteira.id,
            type: 'COMMISSION',
            amountCents: -orcamento.commissionCents,
            balanceAfterCents: aposComissao,
            description: 'Corrida finalizada',
            rideId,
          },
        });
      }
      if (cupom && bonusCents > 0) {
        await tx.walletTransaction.create({
          data: {
            walletId: carteira.id,
            type: 'BONUS',
            amountCents: bonusCents,
            balanceAfterCents: atualizada.balanceCents,
            description: `Cupom ${cupom.code}: desconto pago pela plataforma`,
            rideId,
          },
        });
        await tx.coupon.update({ where: { id: cupom.id }, data: { usedCount: { increment: 1 } } });
      }
      await tx.driver.update({ where: { id: driverId }, data: { totalRides: { increment: 1 } } });

      // O motorista volta para a fila assim que encerra.
      await tx.driverLocation.updateMany({ where: { driverId }, data: { isAvailable: true } });
      await tx.rideStatusHistory.create({
        data: { rideId, status: RideStatus.COMPLETED, actorId: driverId, actorRole: UserRole.DRIVER },
      });

      return {
        rideId,
        code: corrida.code,
        flag: orcamento.flag,
        baseFareCents: orcamento.baseFareCents,
        distanceCents: orcamento.distanceCents,
        waitingCents: orcamento.waitingCents,
        chargedDistanceMeters: orcamento.chargedDistanceMeters,
        chargedWaitingSeconds: orcamento.chargedWaitingSeconds,
        finalFareCents: orcamento.totalCents,
        discountCents: descontoCents,
        couponCode: cupom?.code ?? null,
        /** O que o motorista recebe do passageiro (o desconto vem na carteira). */
        toCollectCents: orcamento.totalCents - descontoCents,
        commissionCents: orcamento.commissionCents,
        driverEarningCents: orcamento.driverEarningCents,
        distanceMeters: distancia,
        durationSeconds: duracao,
        /** Tempo parado que entrou na conta: espera no embarque + paradas. */
        waitingSeconds: medida.waitingSeconds,
        paradasSeconds: medida.paradasSeconds,
        minFareApplied: orcamento.minFareApplied,
      };
    });
  }

  // ------------------------------------------------------------------
  // Cancelamento
  // ------------------------------------------------------------------

  async cancelar(
    atorId: string,
    papel: UserRole,
    rideId: string,
    input: CancelRideInput,
    driverId?: string | null,
  ) {
    const corrida = await this.prisma.ride.findUnique({ where: { id: rideId } });
    if (!corrida) throw BusinessException.notFound('Corrida nao encontrada.');

    // O motorista e identificado pelo cadastro de motorista (driverId), nao
    // pelo usuario — antes a comparacao era com o usuario e o motorista
    // nunca conseguia cancelar ("Esta corrida nao e sua").
    const ehMotorista = !!driverId && corrida.driverId === driverId && papel === UserRole.DRIVER;
    const ehPassageiro = !ehMotorista && corrida.passengerId === atorId;
    if (!ehPassageiro && !ehMotorista && papel !== UserRole.ADMIN) {
      throw BusinessException.forbidden('Esta corrida nao e sua.');
    }

    const destino = ehPassageiro
      ? RideStatus.CANCELLED_BY_PASSENGER
      : ehMotorista
        ? RideStatus.CANCELLED_BY_DRIVER
        : RideStatus.CANCELLED_BY_SYSTEM;
    this.exigirTransicao(corrida.status, destino);

    // Multa so depois que o motorista ja estava a caminho. Cancelar
    // enquanto ainda procura nao custa nada — seria injusto cobrar por
    // uma corrida que ninguem aceitou.
    let multaCents = 0;
    if (ehPassageiro && corrida.driverId) {
      multaCents =
        (await lerTarifaDoPedido(this.prisma, rideId))?.linha.cancellationFeeCents ??
        (await this.fare.taxaDeCancelamento(new Date(), corrida.category, { latitude: corrida.pickupLat, longitude: corrida.pickupLng }));
    }

    // Enquanto procura, a corrida alterna entre "pedida" e "procurando".
    const lidas: RideStatus[] =
      corrida.status === RideStatus.REQUESTED || corrida.status === RideStatus.SEARCHING
        ? [RideStatus.REQUESTED, RideStatus.SEARCHING]
        : [corrida.status];

    await this.prisma.withTransaction(async (tx) => {
      await this.gravarSeNaoMudou(tx, rideId, lidas, corrida.driverId, {
        status: destino,
        cancelledAt: new Date(),
        cancelledBy: atorId,
        cancellationReason: input.reason,
        finalFareCents: multaCents > 0 ? multaCents : null,
      });
      await tx.rideOffer.updateMany({
        where: { rideId, status: OfferStatus.PENDING },
        data: { status: OfferStatus.EXPIRED, respondedAt: new Date() },
      });
      if (corrida.driverId) {
        await tx.driverLocation.updateMany({
          where: { driverId: corrida.driverId },
          data: { isAvailable: true },
        });
      }
      await tx.rideStatusHistory.create({
        data: { rideId, status: destino, actorId: atorId, actorRole: papel, note: input.reason },
      });
    });

    return { rideId, status: destino, cancellationFeeCents: multaCents };
  }

  // ------------------------------------------------------------------
  // Consultas
  // ------------------------------------------------------------------

  /** A corrida aberta do passageiro, se houver. */
  async atualDoPassageiro(passengerId: string) {
    const corrida = await this.prisma.ride.findFirst({
      where: { passengerId, status: { in: EM_ABERTO } },
      orderBy: { requestedAt: 'desc' },
    });
    if (!corrida) return { ride: null };
    await this.acompanharProcura(corrida.id);
    return this.detalhe(corrida.id, { userId: passengerId, papel: UserRole.PASSENGER });
  }

  /** Tempo maximo procurando motorista antes de desistir. */
  private static readonly MINUTOS_PROCURANDO = 4;
  /** Agendada comeca 10 min antes e procura ate 5 min depois do horario. */
  private static readonly MINUTOS_PROCURANDO_AGENDADA = 15;
  private rotinaRodando = false;

  /**
   * A cada minuto: dispara as agendadas que estao chegando (10 min antes)
   * e mantem a procura de todas as corridas abertas — mesmo com o
   * aplicativo do passageiro fechado.
   */
  @Interval(60_000)
  async rotinaDeMinuto(): Promise<void> {
    if (this.rotinaRodando) return;
    this.rotinaRodando = true;
    try {
      const agora = Date.now();
      const chegando = await this.prisma.ride.findMany({
        where: { status: RideStatus.SCHEDULED, scheduledFor: { lte: new Date(agora + 10 * 60_000) } },
        take: 50,
      });
      for (const c of chegando) {
        // Servidor ficou parado e o horario ja passou ha muito: nao adianta chamar.
        if (c.scheduledFor && c.scheduledFor.getTime() < agora - 30 * 60_000) {
          await this.prisma.ride.updateMany({
            where: { id: c.id, status: RideStatus.SCHEDULED },
            data: { status: RideStatus.EXPIRED, cancelledAt: new Date(), cancellationReason: 'Horario agendado passou.' },
          });
          continue;
        }
        const mudou = await this.prisma.ride.updateMany({
          where: { id: c.id, status: RideStatus.SCHEDULED },
          data: { status: RideStatus.REQUESTED, requestedAt: new Date() },
        });
        if (mudou.count === 0) continue;
        await this.prisma.rideStatusHistory.create({
          data: { rideId: c.id, status: RideStatus.REQUESTED, note: 'Agendada: inicio da procura.' },
        });
        await this.procurarMotorista(c.id).catch((e) => this.logger.error(`Agendada ${c.id}: ${(e as Error).message}`));
      }

      const procurando = await this.prisma.ride.findMany({
        where: { status: { in: [RideStatus.SEARCHING, RideStatus.REQUESTED] } },
        select: { id: true },
        take: 100,
      });
      for (const c of procurando) {
        await this.acompanharProcura(c.id).catch((e) => this.logger.error(`Procura ${c.id}: ${(e as Error).message}`));
      }
    } catch (e) {
      this.logger.error(`Rotina de minuto: ${(e as Error).message}`);
    } finally {
      this.rotinaRodando = false;
    }
  }

  /** Corridas agendadas do passageiro (proximas primeiro). */
  async agendadas(passengerId: string) {
    const itens = await this.prisma.ride.findMany({
      where: { passengerId, status: RideStatus.SCHEDULED },
      orderBy: { scheduledFor: 'asc' },
    });
    return { items: itens };
  }

  async cupons(passengerId: string) {
    return cuponsDisponiveis(this.prisma, passengerId);
  }

  // ---------------- Motoristas favoritos (guardados no usuario) ----------------

  private async favoritosDe(userId: string): Promise<string[]> {
    const u = await this.prisma.user.findUnique({ where: { id: userId }, select: { metadata: true } });
    const m = (u?.metadata ?? {}) as { motoristasFavoritos?: unknown };
    return Array.isArray(m.motoristasFavoritos) ? m.motoristasFavoritos.filter((x): x is string => typeof x === 'string') : [];
  }

  private async gravarFavoritos(userId: string, lista: string[]): Promise<void> {
    const u = await this.prisma.user.findUnique({ where: { id: userId }, select: { metadata: true } });
    const meta = u?.metadata && typeof u.metadata === 'object' && !Array.isArray(u.metadata) ? (u.metadata as object) : {};
    await this.prisma.user.update({
      where: { id: userId },
      data: { metadata: { ...meta, motoristasFavoritos: lista.slice(0, 20) } as never },
    });
  }

  async favoritos(userId: string) {
    const ids = await this.favoritosDe(userId);
    if (ids.length === 0) return { items: [] };
    const motoristas = await this.prisma.driver.findMany({
      where: { id: { in: ids } },
      select: {
        id: true,
        ratingAvg: true,
        totalRides: true,
        status: true,
        user: { select: { name: true } },
        vehicles: { where: { isActive: true }, select: { brand: true, model: true, color: true, plate: true }, take: 1 },
        location: { select: { isOnline: true, isAvailable: true } },
      },
    });
    return {
      items: motoristas.map((m) => ({
        driverId: m.id,
        name: m.user.name,
        rating: Number(m.ratingAvg),
        totalRides: m.totalRides,
        vehicle: m.vehicles[0] ? `${m.vehicles[0].brand} ${m.vehicles[0].model}` : '',
        color: m.vehicles[0]?.color ?? '',
        plate: m.vehicles[0]?.plate ?? '',
        online: !!m.location?.isOnline && m.status === 'APPROVED',
      })),
    };
  }

  /** Corridas em que este motorista ja foi (ou esta sendo) o motorista do passageiro. */
  private async jaFoiMotoristaDe(userId: string, driverId: string): Promise<boolean> {
    const n = await this.prisma.ride.count({
      where: {
        passengerId: userId,
        driverId,
        status: {
          in: [
            RideStatus.DRIVER_ASSIGNED,
            RideStatus.DRIVER_ARRIVING,
            RideStatus.DRIVER_WAITING,
            RideStatus.IN_PROGRESS,
            RideStatus.COMPLETED,
          ],
        },
      },
    });
    return n > 0;
  }

  /** Da para favoritar o motorista que ja levou ou que esta vindo buscar. */
  async favoritar(userId: string, driverId: string) {
    if (!(await this.jaFoiMotoristaDe(userId, driverId))) {
      throw BusinessException.validation('Só dá para favoritar um motorista que já aceitou uma corrida sua.');
    }
    const atual = await this.favoritosDe(userId);
    if (!atual.includes(driverId)) await this.gravarFavoritos(userId, [driverId, ...atual]);
    const bloq = await this.bloqueadosDe(userId);
    if (bloq.includes(driverId)) await this.gravarBloqueados(userId, bloq.filter((d) => d !== driverId));
    return this.favoritos(userId);
  }

  // ---------------- Motoristas bloqueados pelo passageiro ----------------

  private async bloqueadosDe(userId: string): Promise<string[]> {
    const u = await this.prisma.user.findUnique({ where: { id: userId }, select: { metadata: true } });
    const m = (u?.metadata ?? {}) as { motoristasBloqueados?: unknown };
    return Array.isArray(m.motoristasBloqueados) ? m.motoristasBloqueados.filter((x): x is string => typeof x === 'string') : [];
  }

  private async gravarBloqueados(userId: string, lista: string[]): Promise<void> {
    const u = await this.prisma.user.findUnique({ where: { id: userId }, select: { metadata: true } });
    const meta = u?.metadata && typeof u.metadata === 'object' && !Array.isArray(u.metadata) ? (u.metadata as object) : {};
    await this.prisma.user.update({
      where: { id: userId },
      data: { metadata: { ...meta, motoristasBloqueados: lista.slice(0, 50) } as never },
    });
  }

  async bloqueados(userId: string) {
    const ids = await this.bloqueadosDe(userId);
    if (ids.length === 0) return { items: [] };
    const motoristas = await this.prisma.driver.findMany({
      where: { id: { in: ids } },
      select: {
        id: true,
        user: { select: { name: true } },
        vehicles: { where: { isActive: true }, select: { brand: true, model: true, plate: true }, take: 1 },
      },
    });
    return {
      items: motoristas.map((m) => ({
        driverId: m.id,
        name: m.user.name,
        vehicle: m.vehicles[0] ? `${m.vehicles[0].brand} ${m.vehicles[0].model}` : '',
        plate: m.vehicles[0]?.plate ?? '',
      })),
    };
  }

  /** O motorista nao recebe mais corridas deste passageiro. A corrida atual continua (cancelar e outro botao). */
  async bloquear(userId: string, driverId: string) {
    if (!(await this.jaFoiMotoristaDe(userId, driverId))) {
      throw BusinessException.validation('Só dá para bloquear um motorista que já aceitou uma corrida sua.');
    }
    const atual = await this.bloqueadosDe(userId);
    if (!atual.includes(driverId)) await this.gravarBloqueados(userId, [driverId, ...atual]);
    const fav = await this.favoritosDe(userId);
    if (fav.includes(driverId)) await this.gravarFavoritos(userId, fav.filter((d) => d !== driverId));
    return this.bloqueados(userId);
  }

  async desbloquear(userId: string, driverId: string) {
    const atual = await this.bloqueadosDe(userId);
    await this.gravarBloqueados(userId, atual.filter((d) => d !== driverId));
    return this.bloqueados(userId);
  }

  // ---------------- Conversa (chat) da corrida ----------------

  private static readonly COM_CONVERSA: RideStatus[] = [
    RideStatus.DRIVER_ASSIGNED,
    RideStatus.DRIVER_ARRIVING,
    RideStatus.DRIVER_WAITING,
    RideStatus.IN_PROGRESS,
  ];

  private async participante(rideId: string, quem: { userId: string; driverId?: string | null }) {
    const corrida = await this.prisma.ride.findUnique({
      where: { id: rideId },
      select: { id: true, passengerId: true, driverId: true, status: true },
    });
    if (!corrida) throw BusinessException.notFound('Corrida nao encontrada.');
    const ehPassageiro = corrida.passengerId === quem.userId;
    const ehMotorista = !!quem.driverId && corrida.driverId === quem.driverId;
    if (!ehPassageiro && !ehMotorista) throw BusinessException.forbidden('Esta corrida nao e sua.');
    return { corrida, papel: ehPassageiro ? 'PASSENGER' : 'DRIVER' };
  }

  /** Mensagens da corrida. Ao ler, as mensagens do outro lado ficam como lidas. */
  async mensagens(rideId: string, quem: { userId: string; driverId?: string | null }, depois?: string) {
    const { corrida } = await this.participante(rideId, quem);
    const desde = depois ? new Date(depois) : null;
    const itens = await this.prisma.rideMessage.findMany({
      where: { rideId, ...(desde && !Number.isNaN(desde.getTime()) ? { createdAt: { gt: desde } } : {}) },
      orderBy: { createdAt: 'asc' },
      take: 200,
    });
    await this.prisma.rideMessage.updateMany({
      where: { rideId, authorId: { not: quem.userId }, readAt: null },
      data: { readAt: new Date() },
    });
    return {
      podeEscrever: RidesService.COM_CONVERSA.includes(corrida.status),
      items: itens.map((m) => ({
        id: m.id,
        minha: m.authorId === quem.userId,
        autor: m.authorRole,
        texto: m.text,
        criadaEm: m.createdAt.toISOString(),
        lida: !!m.readAt,
      })),
    };
  }

  async enviarMensagem(rideId: string, quem: { userId: string; driverId?: string | null }, texto: string) {
    const { corrida, papel } = await this.participante(rideId, quem);
    if (!RidesService.COM_CONVERSA.includes(corrida.status)) {
      throw BusinessException.validation('A conversa fica aberta só enquanto a corrida está em andamento.');
    }
    const limpo = texto.trim().slice(0, 500);
    if (!limpo) throw BusinessException.validation('Escreva a mensagem.');
    const m = await this.prisma.rideMessage.create({
      data: { rideId, authorId: quem.userId, authorRole: papel, text: limpo },
    });
    void this.push.mensagemDaCorrida(rideId, papel === 'DRIVER', limpo).catch(() => undefined);
    return { id: m.id, minha: true, autor: papel, texto: m.text, criadaEm: m.createdAt.toISOString(), lida: false };
  }

  async desfavoritar(userId: string, driverId: string) {
    const atual = await this.favoritosDe(userId);
    await this.gravarFavoritos(userId, atual.filter((d) => d !== driverId));
    return this.favoritos(userId);
  }

  /**
   * Enquanto o passageiro acompanha a tela, a procura continua: chamado
   * vencido sem resposta abre para os outros motoristas (inclusive quem
   * ficou online depois) e, passado o limite, a corrida e encerrada como
   * "nenhum motorista disponivel" em vez de ficar procurando para sempre.
   */
  async acompanharProcura(rideId: string): Promise<void> {
    const corrida = await this.prisma.ride.findUnique({ where: { id: rideId } });
    if (!corrida || (corrida.status !== RideStatus.SEARCHING && corrida.status !== RideStatus.REQUESTED)) return;

    const minutos = corrida.scheduledFor ? RidesService.MINUTOS_PROCURANDO_AGENDADA : RidesService.MINUTOS_PROCURANDO;
    const limite = new Date(corrida.requestedAt.getTime() + minutos * 60_000);
    if (new Date() > limite) {
      await this.encerrarSemMotorista(rideId, 'Nenhum motorista disponivel.');
      return;
    }

    const abertos = await this.prisma.rideOffer.count({
      where: { rideId, status: OfferStatus.PENDING, expiresAt: { gt: new Date() } },
    });
    if (abertos === 0) await this.procurarMotorista(rideId);
  }

  /** Corrida que o passageiro esta acompanhando (a procura continua por aqui). */
  async acompanharDoPassageiro(userId: string, papel: UserRole, rideId: string, driverId?: string | null) {
    const corrida = await this.prisma.ride.findUnique({ where: { id: rideId }, select: { passengerId: true, driverId: true } });
    if (!corrida) throw BusinessException.notFound('Corrida nao encontrada.');
    const participa = corrida.passengerId === userId || (!!driverId && corrida.driverId === driverId);
    if (papel !== UserRole.ADMIN && !participa) throw BusinessException.forbidden('Esta corrida nao e sua.');
    await this.acompanharProcura(rideId);
    return this.detalhe(rideId, { userId, papel, driverId });
  }

  /** Passageiro avalia o motorista depois da corrida concluida (uma vez). */
  /** O motorista avalia o passageiro (1 a 5 estrelas) depois de finalizar. */
  async avaliarPassageiro(driverId: string, userId: string, rideId: string, input: { score: number; tags?: string[] }) {
    const corrida = await this.prisma.ride.findUnique({ where: { id: rideId } });
    if (!corrida) throw BusinessException.notFound('Corrida nao encontrada.');
    if (corrida.driverId !== driverId) throw BusinessException.forbidden('Esta corrida nao e sua.');
    if (corrida.status !== RideStatus.COMPLETED) throw BusinessException.validation('So da para avaliar depois de finalizar.');
    const ja = await this.prisma.rating.findUnique({ where: { rideId_authorId: { rideId, authorId: userId } } });
    if (ja) return { score: ja.score };
    const r = await this.prisma.rating.create({
      data: { rideId, authorId: userId, targetId: corrida.passengerId, score: input.score, tags: input.tags ?? [] },
    });
    return { score: r.score };
  }

  async avaliar(passengerId: string, rideId: string, input: { score: number; comment?: string; tags?: string[] }) {
    const corrida = await this.prisma.ride.findUnique({
      where: { id: rideId },
      include: { driver: { select: { id: true, userId: true, ratingAvg: true, ratingCount: true } } },
    });
    if (!corrida) throw BusinessException.notFound('Corrida nao encontrada.');
    if (corrida.passengerId !== passengerId) throw BusinessException.forbidden('Esta corrida nao e sua.');
    if (corrida.status !== RideStatus.COMPLETED || !corrida.driver) {
      throw BusinessException.validation('So da para avaliar corrida concluida.');
    }
    const ja = await this.prisma.rating.findUnique({ where: { rideId_authorId: { rideId, authorId: passengerId } } });
    if (ja) return { rideId, score: ja.score, jaAvaliada: true };

    const motorista = corrida.driver;
    const contagem = motorista.ratingCount;
    const media = Number(motorista.ratingAvg);
    const nova = contagem === 0 ? input.score : (media * contagem + input.score) / (contagem + 1);
    await this.prisma.withTransaction(async (tx) => {
      await tx.rating.create({
        data: {
          rideId,
          authorId: passengerId,
          targetId: motorista.userId,
          targetDriverId: motorista.id,
          score: input.score,
          comment: input.comment,
          tags: input.tags ?? [],
        },
      });
      await tx.driver.update({
        where: { id: motorista.id },
        data: { ratingAvg: new Prisma.Decimal(nova.toFixed(2)), ratingCount: contagem + 1 },
      });
    });
    return { rideId, score: input.score, jaAvaliada: false };
  }

  /** A corrida aberta do motorista, se houver. */
  async atualDoMotorista(driverId: string, userId?: string) {
    const corrida = await this.prisma.ride.findFirst({
      where: { driverId, status: { in: EM_ABERTO } },
      orderBy: { acceptedAt: 'desc' },
    });
    if (!corrida) return { ride: null };
    return userId ? this.detalhe(corrida.id, { userId, papel: UserRole.DRIVER, driverId }) : this.detalhe(corrida.id);
  }

  /**
   * Detalhe da corrida. Com [quem], so o passageiro dela, o motorista dela
   * ou a Central enxergam (antes qualquer conta lia qualquer corrida, com
   * nome e telefone das duas pontas).
   */
  async detalhe(rideId: string, quem?: { userId: string; papel: UserRole; driverId?: string | null }) {
    const corrida = await this.prisma.ride.findUnique({
      where: { id: rideId },
      include: {
        passenger: { select: { id: true, name: true, phone: true } },
        driver: {
          select: {
            id: true,
            ratingAvg: true,
            totalRides: true,
            user: { select: { name: true, phone: true, avatarUrl: true } },
            documents: {
              where: { type: 'VEHICLE_FRONT' },
              orderBy: { uploadedAt: 'desc' },
              take: 1,
              select: { fileUrl: true },
            },
          },
        },
        vehicle: { select: { plate: true, brand: true, model: true, color: true } },
        ratings: { select: { authorId: true, score: true, targetDriverId: true } },
        stops: { orderBy: { sequence: 'asc' }, select: { sequence: true, address: true, latitude: true, longitude: true, arrivedAt: true } },
        entrega: true,
      },
    });
    if (!corrida) throw BusinessException.notFound('Corrida nao encontrada.');
    if (quem && quem.papel !== UserRole.ADMIN) {
      const ehDono = corrida.passengerId === quem.userId;
      const ehMotorista = !!quem.driverId && corrida.driverId === quem.driverId;
      if (!ehDono && !ehMotorista) throw BusinessException.forbidden('Esta corrida nao e sua.');
    }

    // Onde o carro esta agora: o passageiro acompanha o motorista chegando.
    const comCarro: RideStatus[] = [
      RideStatus.DRIVER_ASSIGNED,
      RideStatus.DRIVER_ARRIVING,
      RideStatus.DRIVER_WAITING,
      RideStatus.IN_PROGRESS,
    ];
    const driverPosition =
      corrida.driverId && comCarro.includes(corrida.status) ? await this.posicaoDoMotorista(corrida.driverId) : null;
    // A nota que ESTA ponta deu: passageiro avalia o motorista (com
    // targetDriverId), motorista avalia o passageiro (sem).
    const minhaNota = quem
      ? (corrida.ratings.find(
          (r) =>
            r.authorId === quem.userId &&
            (quem.papel === UserRole.DRIVER ? r.targetDriverId == null : r.targetDriverId != null),
        )?.score ?? null)
      : null;
    const { ratings: _notas, stops: paradas, entrega: daEntrega, pin: codigoDeEmbarque, ...semNotas } = corrida;
    // Entrega: o codigo so vai para o cliente e a Central (o motorista pede a
    // quem recebe). Sem saber quem pergunta, trata como motorista.
    const quemVe: 'cliente' | 'motorista' | 'central' =
      quem?.papel === UserRole.ADMIN ? 'central' : quem && quem.userId === corrida.passengerId ? 'cliente' : 'motorista';
    // Codigo de embarque: o cliente (e a Central) so veem enquanto a cidade
    // pede; o motorista nunca.
    const pedeCodigo = await exigeCodigoDeEmbarque(this.prisma, corrida);
    // Foto do carro (de frente): a do carro desta corrida (carro cadastrado
    // depois, conferido pela Central) ou a que o motorista mandou nos documentos.
    const fotoDoCarro = corrida.vehicleId
      ? lerMapaDeCarros((await this.prisma.setting.findUnique({ where: { key: CHAVE_VEICULOS } }))?.value)[corrida.vehicleId]?.foto
      : null;
    // Um dia depois do fim, uma ponta nao ve mais o telefone da outra.
    const semTelefone = !!quem && quem.papel !== UserRole.ADMIN && contatoEncerrado(corrida);
    const driver = corrida.driver
      ? (() => {
          const { documents, ...resto } = corrida.driver;
          return {
            ...resto,
            ...(semTelefone && resto.user ? { user: { ...resto.user, phone: null } } : {}),
            fotoCarroUrl: fotoDoCarro ?? documents[0]?.fileUrl ?? null,
          };
        })()
      : null;
    const paradasEntrega = daEntrega ? this.entregas.publicoParadas(await this.entregas.paradasDaCorrida(rideId), quemVe) : [];
    const mensagensNaoLidas = quem
      ? await this.prisma.rideMessage.count({ where: { rideId, authorId: { not: quem.userId }, readAt: null } })
      : 0;
    const ultimaMensagemNaoLida = quem ? ((await this.prisma.rideMessage.findFirst({ where: { rideId, authorId: { not: quem.userId }, readAt: null }, orderBy: { createdAt: "desc" }, select: { text: true } }))?.text.slice(0, 80) ?? null) : null;
    let favorito = false;
    let bloqueado = false;
    if (quem && corrida.driverId && corrida.passengerId === quem.userId) {
      favorito = (await this.favoritosDe(quem.userId)).includes(corrida.driverId);
      bloqueado = (await this.bloqueadosDe(quem.userId)).includes(corrida.driverId);
    }
    const aoVivo = comCarro.includes(corrida.status)
      ? await this.taximetroAoVivo(corrida).catch(() => null)
      : null;
    return {
      ride: {
        ...semNotas,
        ...(semTelefone && semNotas.passenger ? { passenger: { ...semNotas.passenger, phone: null } } : {}),
        // Sem codigo o campo nao vai (os apps ja instalados leriam "null").
        ...(pedeCodigo && quemVe !== 'motorista' ? { pin: codigoDeEmbarque } : {}),
        exigeCodigoEmbarque: pedeCodigo,
        driver,
        driverPosition,
        minhaNota,
        mensagensNaoLidas,
        ultimaMensagemNaoLida,
        favorito,
        bloqueado,
        cobranca: aoVivo?.cobranca ?? null,
        tarifa: aoVivo?.tarifa ?? null,
        taximetro: aoVivo?.taximetro ?? null,
        /** Etapa 3: paradas no caminho, na ordem, e "sem destino" (taximetro). Entrega com varias paradas: cada uma leva quem recebe e se ja foi entregue. */
        paradas: mesclarParadas(paradas, paradasEntrega),
        semDestino: corrida.dropoffPlaceId === SEM_DESTINO,
        /** Etapa 5: entrega de encomenda (null = corrida de passageiro). */
        entrega: this.entregas.publico(daEntrega, quemVe),
        /** Varias entregas num pedido: as do caminho, com o codigo de cada uma (vazio = entrega unica). */
        paradasEntrega,
      },
    };
  }

  /** A corrida e deste passageiro e ainda nao terminou (para compartilhar). */
  async corridaAbertaDoPassageiro(passengerId: string, rideId: string): Promise<void> {
    const r = await this.prisma.ride.findUnique({ where: { id: rideId }, select: { passengerId: true, status: true } });
    if (!r || r.passengerId !== passengerId) throw BusinessException.forbidden('Esta corrida nao e sua.');
    const abertas: RideStatus[] = ['SEARCHING', 'DRIVER_ASSIGNED', 'DRIVER_ARRIVING', 'DRIVER_WAITING', 'IN_PROGRESS', 'REQUESTED'];
    if (!abertas.includes(r.status)) throw BusinessException.validation('Esta corrida ja terminou.');
  }

  /**
   * O que a familia ve pelo link (Evandro, 10/10/2026): situacao, primeiro
   * nome do motorista, carro e placa, embarque, destino e onde o carro esta.
   * Sem telefone de ninguem. O link vale ate 30 min depois do fim.
   */
  async acompanharPublico(rideId: string) {
    const r = await this.prisma.ride.findUnique({
      where: { id: rideId },
      select: {
        status: true, category: true, driverId: true, finishedAt: true, cancelledAt: true, updatedAt: true,
        pickupAddress: true, pickupLat: true, pickupLng: true,
        dropoffAddress: true, dropoffLat: true, dropoffLng: true,
        vehicle: { select: { brand: true, model: true, color: true, plate: true } },
        driver: { select: { user: { select: { name: true } } } },
      },
    });
    if (!r) throw BusinessException.notFound('Link de acompanhamento invalido.');
    const encerrada = !['REQUESTED', 'SEARCHING', 'DRIVER_ASSIGNED', 'DRIVER_ARRIVING', 'DRIVER_WAITING', 'IN_PROGRESS'].includes(r.status);
    const fim = r.finishedAt ?? r.cancelledAt ?? r.updatedAt;
    if (encerrada && fim && Date.now() - fim.getTime() > 30 * 60_000) {
      throw BusinessException.notFound('Este acompanhamento terminou.');
    }
    const situacoes: Record<string, string> = {
      REQUESTED: 'Procurando motorista',
      SEARCHING: 'Procurando motorista',
      DRIVER_ASSIGNED: 'Motorista a caminho do embarque',
      DRIVER_ARRIVING: 'Motorista a caminho do embarque',
      DRIVER_WAITING: 'Motorista no local de embarque',
      IN_PROGRESS: 'Em viagem',
      COMPLETED: 'Viagem concluida: chegou ao destino',
    };
    const posicao = !encerrada && r.driverId ? await this.posicaoDoMotorista(r.driverId) : null;
    return {
      situacao: situacoes[r.status] ?? 'Corrida cancelada',
      encerrada,
      moto: ehMoto(r.category),
      motorista: r.driver?.user?.name?.trim().split(/\s+/)[0] ?? null,
      carro: r.vehicle ? [r.vehicle.brand, r.vehicle.model, r.vehicle.color].filter(Boolean).join(' ') : null,
      placa: r.vehicle?.plate ?? null,
      embarque: { endereco: r.pickupAddress, latitude: r.pickupLat, longitude: r.pickupLng },
      destino: { endereco: r.dropoffAddress, latitude: r.dropoffLat, longitude: r.dropoffLng },
      posicao: posicao ? { latitude: posicao.latitude, longitude: posicao.longitude } : null,
    };
  }

  /** Onde o carro esta e para onde aponta (rumo do GPS; null se o celular nao mandou). */
  async posicaoDoMotorista(
    driverId: string,
  ): Promise<{ latitude: number; longitude: number; heading: number | null; updatedAt: string } | null> {
    const linhas = await this.prisma.$queryRaw<Array<{ latitude: number; longitude: number; heading: number | null; atualizado: Date }>>`
      SELECT ST_Y(location::geometry) AS "latitude", ST_X(location::geometry) AS "longitude", heading AS "heading", last_seen_at AS "atualizado"
      FROM driver_locations WHERE driver_id = ${driverId}::uuid LIMIT 1`;
    const l = linhas[0];
    return l
      ? {
          latitude: Number(l.latitude),
          longitude: Number(l.longitude),
          heading: rumoArredondado(l.heading == null ? null : Number(l.heading)),
          updatedAt: l.atualizado.toISOString(),
        }
      : null;
  }

  async historico(userId: string, papel: UserRole, filtro: ListRidesInput) {
    const onde: Prisma.RideWhereInput =
      papel === UserRole.DRIVER ? { driverId: userId } : { passengerId: userId };
    if (filtro.status) onde.status = filtro.status as RideStatus;
    if (filtro.period) {
      // Dia, semana (desde segunda) e mes pela hora de Brasilia.
      const b = new Date(Date.now() - 3 * 3_600_000);
      let inicio = new Date(Date.UTC(b.getUTCFullYear(), b.getUTCMonth(), b.getUTCDate(), 3));
      if (filtro.period === 'week') inicio = new Date(inicio.getTime() - ((b.getUTCDay() + 6) % 7) * 86_400_000);
      if (filtro.period === 'month') inicio = new Date(Date.UTC(b.getUTCFullYear(), b.getUTCMonth(), 1, 3));
      onde.status = RideStatus.COMPLETED;
      onde.finishedAt = { gte: inicio };
    }

    const [total, itens, soma] = await Promise.all([
      this.prisma.ride.count({ where: onde }),
      this.prisma.ride.findMany({
        where: onde,
        orderBy: { requestedAt: 'desc' },
        skip: (filtro.page - 1) * filtro.pageSize,
        take: filtro.pageSize,
      }),
      this.prisma.ride.aggregate({
        where: { ...onde, status: RideStatus.COMPLETED },
        _sum: { finalFareCents: true, commissionCents: true, discountCents: true },
        _count: { _all: true },
      }),
    ]);
    let desempenho: Record<string, number> | undefined;
    if (papel === UserRole.DRIVER && filtro.period) {
      const desde = (onde.finishedAt as { gte: Date }).gte;
      const [ofertas, canceladas, motorista] = await Promise.all([
        this.prisma.rideOffer.groupBy({
          by: ['status'],
          where: { driverId: userId, createdAt: { gte: desde }, status: { not: OfferStatus.PENDING } },
          _count: { _all: true },
        }),
        this.prisma.ride.count({
          where: { driverId: userId, status: RideStatus.CANCELLED_BY_DRIVER, cancelledAt: { gte: desde } },
        }),
        this.prisma.driver.findUnique({ where: { id: userId }, select: { ratingAvg: true } }),
      ]);
      const conta = (s: OfferStatus) => ofertas.find((o) => o.status === s)?._count._all ?? 0;
      const respondidas = conta(OfferStatus.ACCEPTED) + conta(OfferStatus.DECLINED) + conta(OfferStatus.EXPIRED);
      desempenho = {
        offers: respondidas,
        accepted: conta(OfferStatus.ACCEPTED),
        acceptanceRate: respondidas ? Math.round((conta(OfferStatus.ACCEPTED) / respondidas) * 100) : 100,
        cancellations: canceladas,
        ratingAvg: Number(motorista?.ratingAvg ?? 5),
      };
    }
    return {
      total,
      page: filtro.page,
      pageSize: filtro.pageSize,
      // O historico do motorista tambem traz a corrida aberta: sem o codigo.
      items: papel === UserRole.DRIVER ? itens.map(({ pin: _codigo, ...resto }) => resto) : itens,
      /** Taxa de aceitacao, cancelamentos e nota (so com periodo, para o motorista). */
      performance: desempenho ?? null,
      /** Totais das concluidas no filtro: valor, taxa da Central e liquido. */
      summary: {
        rides: soma._count._all,
        totalCents: soma._sum.finalFareCents ?? 0,
        commissionCents: soma._sum.commissionCents ?? 0,
        netCents: (soma._sum.finalFareCents ?? 0) - (soma._sum.commissionCents ?? 0),
      },
    };
  }

  // ------------------------------------------------------------------
  // Apoio
  // ------------------------------------------------------------------

  private exigirTransicao(de: RideStatus, para: RideStatus): void {
    if (!TRANSICOES[de]?.includes(para)) {
      // Mensagem para a pessoa (antes aparecia "DRIVER_ASSIGNED" na tela).
      throw new BusinessException(
        ERROR_CODES.RIDE_INVALID_STATE,
        `Esta corrida está ${NOME_DA_SITUACAO[de] ?? 'em outra etapa'}: não dá para ${ACAO_DA_SITUACAO[para] ?? 'fazer isso'} agora. Atualize a tela.`,
      );
    }
  }

  private async daCorridaDoMotorista(driverId: string, rideId: string) {
    const corrida = await this.prisma.ride.findUnique({ where: { id: rideId } });
    if (!corrida) throw BusinessException.notFound('Corrida nao encontrada.');
    if (corrida.driverId !== driverId) {
      throw BusinessException.forbidden('Esta corrida nao e sua.');
    }
    return corrida;
  }

  /** Passa para "procurando" so se a corrida ainda estiver esperando motorista. */
  private async abrirProcura(rideId: string): Promise<boolean> {
    const mudou = await this.prisma.ride.updateMany({
      where: { id: rideId, status: { in: [RideStatus.REQUESTED, RideStatus.SEARCHING] } },
      data: { status: RideStatus.SEARCHING },
    });
    if (mudou.count !== 1) return false;
    await this.prisma.rideStatusHistory.create({
      data: { rideId, status: RideStatus.SEARCHING, actorId: null, actorRole: null },
    });
    return true;
  }

  /** Grava a mudanca so se a corrida continua como foi lida. */
  private async gravarSeNaoMudou(
    banco: Pick<Prisma.TransactionClient, 'ride'>,
    rideId: string,
    lidas: RideStatus[],
    motoristaLido: string | null,
    data: Prisma.RideUncheckedUpdateManyInput,
  ): Promise<void> {
    const mudou = await banco.ride.updateMany({
      where: { id: rideId, status: { in: lidas }, driverId: motoristaLido },
      data,
    });
    if (mudou.count !== 1) {
      throw new BusinessException(ERROR_CODES.RIDE_INVALID_STATE, 'Esta corrida acabou de mudar. Atualize a tela.');
    }
  }

  private async registrar(
    rideId: string,
    status: RideStatus,
    atorId: string,
    papel: UserRole,
    onde?: { latitude: number; longitude: number },
  ) {
    await this.prisma.rideStatusHistory.create({
      data: {
        rideId,
        status,
        actorId: atorId,
        actorRole: papel,
        latitude: onde?.latitude,
        longitude: onde?.longitude,
      },
    });
  }

  /** Codigo curto que o passageiro le em voz alta para conferir o carro. */
  private async codigoUnico(tx: Prisma.TransactionClient): Promise<string> {
    for (let tentativa = 0; tentativa < 10; tentativa += 1) {
      const codigo = generateNumericCode(6);
      const existe = await tx.ride.findUnique({ where: { code: codigo } });
      if (!existe) return codigo;
    }
    throw new BusinessException(ERROR_CODES.INTERNAL_ERROR, 'Nao foi possivel gerar o codigo da corrida.');
  }
}
