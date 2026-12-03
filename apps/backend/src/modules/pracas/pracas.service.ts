import { Injectable } from '@nestjs/common';
import { Prisma, UserRole } from '@prisma/client';
import { BusinessException } from '../../common/errors/business.exception';
import type { AuthenticatedUser } from '../../common/decorators/current-user.decorator';
import { PrismaService } from '../../database/prisma.service';
import { CHAVE_PRACAS, caixaDaPraca, lerListaDePracas, pracaDoPonto } from './pracas.store';
import type { Praca } from './pracas.store';
import { chaveCidade, lerCidades } from '../operacao/operacao.store';

type Meta = Record<string, unknown>;

interface ContaDaCentral {
  praca: string | null;
  provisoria: boolean;
  refazer2fa: boolean;
  /** Operador sem a verificacao em duas etapas ligada. */
  falta2fa: boolean;
}

/**
 * Quem ve o que na Central, por cidade (praca).
 * - Dono: conta da Central SEM praca no cadastro. Ve tudo e pode filtrar.
 * - Operador: conta da Central COM praca (users.metadata.praca). Ve e mexe
 *   so na praca dele: motoristas, corridas, SOS, recargas, saques e
 *   relatorios. Tarifas, cupons, comissao, cidades, equipe e limpeza sao
 *   do dono.
 */
@Injectable()
export class PracasService {
  constructor(private readonly prisma: PrismaService) {}

  private cache: { em: number; lista: Praca[] } | null = null;
  private readonly escopos = new Map<string, ContaDaCentral & { em: number }>();
  private motoristas: { em: number; mapa: Map<string, string | null> } | null = null;

  // ------------------------------------------------------------------
  // Cadastro das pracas
  // ------------------------------------------------------------------

  async listar(): Promise<Praca[]> {
    if (this.cache && Date.now() - this.cache.em < 30_000) return this.cache.lista;
    const s = await this.prisma.setting.findUnique({ where: { key: CHAVE_PRACAS } });
    const lista = lerListaDePracas(s?.value);
    this.cache = { em: Date.now(), lista };
    return lista;
  }

  async gravar(lista: Praca[], adminId?: string): Promise<Praca[]> {
    await this.prisma.setting.upsert({
      where: { key: CHAVE_PRACAS },
      update: { value: lista as never, updatedBy: adminId },
      create: { key: CHAVE_PRACAS, value: lista as never, updatedBy: adminId, description: 'Cidades atendidas (pracas)' },
    });
    this.cache = null;
    this.motoristas = null;
    return this.listar();
  }

  async buscar(id: string | null | undefined): Promise<Praca | null> {
    if (!id) return null;
    return (await this.listar()).find((p) => p.id === id) ?? null;
  }

  async doPonto(ponto: { latitude: number; longitude: number }): Promise<Praca | null> {
    return pracaDoPonto(await this.listar(), ponto);
  }

  // ------------------------------------------------------------------
  // Quem esta pedindo
  // ------------------------------------------------------------------

  /** Praca do operador; null = dono (ve todas). */
  async escopoDe(userId: string): Promise<string | null> {
    return (await this.contaDaCentral(userId)).praca;
  }

  /**
   * Operador com senha provisoria (etapa 7, Evandro 29/10/2026): a senha que
   * o dono criou (ou trocou) vale so para entrar e trocar por uma dele.
   */
  async senhaProvisoria(userId: string): Promise<boolean> {
    return (await this.contaDaCentral(userId)).provisoria;
  }

  /** R5: conta recuperada pelo procedimento excepcional, falta ligar as duas etapas de novo. */
  async refazerDoisFatores(userId: string): Promise<boolean> {
    return (await this.contaDaCentral(userId)).refazer2fa;
  }

  /** Matriz e filiais (27/11/2026): operador so usa a Central com duas etapas ligadas. */
  async faltaDoisFatores(userId: string): Promise<boolean> {
    return (await this.contaDaCentral(userId)).falta2fa;
  }

  private async contaDaCentral(userId: string): Promise<ContaDaCentral> {
    const c = this.escopos.get(userId);
    if (c && Date.now() - c.em < 60_000) return c;
    const u = await this.prisma.user.findUnique({ where: { id: userId }, select: { metadata: true, role: true } });
    const meta = (u?.metadata ?? {}) as Meta & { senhaProvisoria?: boolean; refazerDoisFatores?: boolean };
    const praca = u?.role === UserRole.ADMIN && typeof meta.praca === 'string' && meta.praca ? meta.praca : null;
    const r = {
      em: Date.now(),
      praca,
      provisoria: u?.role === UserRole.ADMIN && meta.senhaProvisoria === true,
      refazer2fa: u?.role === UserRole.ADMIN && meta.refazerDoisFatores === true,
      falta2fa: !!praca && (meta.doisFatores as { ativo?: unknown } | undefined)?.ativo !== true,
    };
    this.escopos.set(userId, r);
    return r;
  }

  esquecerEscopo(userId: string): void {
    this.escopos.delete(userId);
  }

  /**
   * A praca que vale para filtrar este pedido: operador -> a dele, sempre;
   * dono -> a que ele escolheu na Central (ou null = todas).
   */
  async filtro(user: AuthenticatedUser | undefined, pedida?: string | null): Promise<string | null> {
    if (!user) return null;
    const minha = await this.escopoDe(user.id);
    if (minha) return minha;
    const p = pedida && pedida !== 'todas' ? await this.buscar(pedida) : null;
    return p?.id ?? null;
  }

  async exigirDono(user: AuthenticatedUser | undefined): Promise<void> {
    if (!user) throw BusinessException.forbidden('Sem permissao.');
    if (await this.escopoDe(user.id)) {
      throw BusinessException.forbidden('So o dono da Central pode mexer nisto.');
    }
  }

  /** O operador so mexe no que e da praca dele. */
  async exigirAcesso(user: AuthenticatedUser | undefined, pracaDoItem: string | null): Promise<void> {
    if (!user) throw BusinessException.forbidden('Sem permissao.');
    const minha = await this.escopoDe(user.id);
    if (minha && minha !== pracaDoItem) {
      throw BusinessException.forbidden('Isto e de outra cidade. Voce so ve e mexe na sua cidade.');
    }
  }

  // ------------------------------------------------------------------
  // Corridas, motoristas e SOS de cada praca
  // ------------------------------------------------------------------

  /** Filtro das corridas da praca (pelo ponto de embarque). */
  async ondeCorridas(praca: string | null): Promise<Prisma.RideWhereInput> {
    if (!praca) return {};
    const p = await this.buscar(praca);
    if (!p) return { id: { in: [] } };
    const c = caixaDaPraca(p);
    return { pickupLat: { gte: c.latMin, lte: c.latMax }, pickupLng: { gte: c.lngMin, lte: c.lngMax } };
  }

  /**
   * Filtro dos alertas de SOS da praca: onde a pessoa esta OU a corrida que
   * embarcou na cidade. Sem posicao e sem corrida, o do motorista da cidade.
   */
  async ondeSos(praca: string | null): Promise<Prisma.SafetyEventWhereInput> {
    if (!praca) return {};
    const p = await this.buscar(praca);
    if (!p) return { id: { in: [] } };
    const c = caixaDaPraca(p);
    const lat = { gte: c.latMin, lte: c.latMax };
    const lng = { gte: c.lngMin, lte: c.lngMax };
    const motoristas = await this.idsDeMotoristas(praca);
    return {
      OR: [
        { latitude: lat, longitude: lng },
        { ride: { is: { pickupLat: lat, pickupLng: lng } } },
        { latitude: null, rideId: null, user: { is: { driver: { is: { id: { in: motoristas ?? [] } } } } } },
      ],
    };
  }

  /** Praca de cada motorista: a escolhida no cadastro ou, sem ela, onde ele esta. */
  async mapaDeMotoristas(): Promise<Map<string, string | null>> {
    if (this.motoristas && Date.now() - this.motoristas.em < 10_000) return this.motoristas.mapa;
    const pracas = await this.listar();
    const linhas = await this.prisma.$queryRaw<Array<{ id: string; praca: string | null; lat: number | null; lng: number | null }>>`
      SELECT d.id, u.metadata->>'praca' AS praca,
             ST_Y(dl.location::geometry) AS lat, ST_X(dl.location::geometry) AS lng
      FROM drivers d JOIN users u ON u.id = d.user_id
      LEFT JOIN driver_locations dl ON dl.driver_id = d.id`;
    const mapa = new Map<string, string | null>();
    for (const l of linhas) {
      const escolhida = l.praca && pracas.some((p) => p.id === l.praca) ? l.praca : null;
      const pelaPosicao =
        l.lat != null && l.lng != null ? pracaDoPonto(pracas, { latitude: Number(l.lat), longitude: Number(l.lng) })?.id ?? null : null;
      mapa.set(l.id, escolhida ?? pelaPosicao ?? (pracas.length === 1 ? pracas[0].id : null));
    }
    this.motoristas = { em: Date.now(), mapa };
    return mapa;
  }

  esquecerMotoristas(): void {
    this.motoristas = null;
  }

  /** Ids dos motoristas da praca (null = sem filtro). */
  async idsDeMotoristas(praca: string | null): Promise<string[] | null> {
    if (!praca) return null;
    const mapa = await this.mapaDeMotoristas();
    return [...mapa.entries()].filter(([, p]) => p === praca).map(([id]) => id);
  }

  async pracaDoMotorista(driverId: string): Promise<string | null> {
    return (await this.mapaDeMotoristas()).get(driverId) ?? null;
  }

  async pracaDaCorrida(rideId: string): Promise<string | null> {
    const r = await this.prisma.ride.findUnique({ where: { id: rideId }, select: { pickupLat: true, pickupLng: true } });
    if (!r) return null;
    return (await this.doPonto({ latitude: r.pickupLat, longitude: r.pickupLng }))?.id ?? null;
  }

  /** Nome da cidade de trabalho como aparece na lista do app do passageiro. */
  private async cidadeDoPassageiro(id: string): Promise<string | null> {
    const praca = (await this.listar()).find((p) => p.id === id);
    if (!praca) return null;
    const cidades = await lerCidades(this.prisma);
    if (cidades.length === 0) return praca.nome;
    const nomes = new Set([chaveCidade(praca.nome), chaveCidade(`${praca.nome} - ${praca.uf}`)]);
    return cidades.find((c) => nomes.has(chaveCidade(c))) ?? null;
  }

  /** Grava a praca do motorista (cadastro dele ou escolha do dono). */
  async definirPracaDoMotorista(userId: string, praca: string | null): Promise<void> {
    const u = await this.prisma.user.findUnique({ where: { id: userId }, select: { metadata: true } });
    const meta = { ...((u?.metadata ?? {}) as Meta) };
    if (praca) meta.praca = praca;
    else delete meta.praca;
    // Quem abrir o app do passageiro ja encontra a cidade preenchida.
    if (praca && !meta.cidade) {
      const cidade = await this.cidadeDoPassageiro(praca);
      if (cidade) meta.cidade = cidade;
    }
    await this.prisma.user.update({ where: { id: userId }, data: { metadata: meta as never } });
    this.motoristas = null;
  }
}
