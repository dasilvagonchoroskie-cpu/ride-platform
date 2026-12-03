import { OfferStatus, RideStatus, UserRole } from '@prisma/client';
import { RidesService } from './rides.service';
import { distanciaDaChamadaM, MARCA_UMA_CHAMADA, MOTIVO_NAO_ACEITOU } from './chamada';
import { alterarPracaSchema } from '../pracas/pracas.controller';
import { lerListaDePracas } from '../pracas/pracas.store';

const COLETA = { latitude: -18.0125, longitude: -49.3547 };
const cidade = (extra: object = {}) => [{ id: 'goiatuba', nome: 'Goiatuba', uf: 'GO', ...COLETA, raioKm: 60, ativa: true, ...extra }];

interface Oferta { id: string; rideId: string; driverId: string; status: OfferStatus; expiresAt: Date; respondedAt: Date | null }
interface Motorista { driverId: string; distanceMeters: number; semSinal?: boolean }

function montar(opcoes: {
  motoristas: Motorista[];
  umaChamada?: boolean;
  pracas?: unknown;
  favoritos?: string[];
  teste?: boolean;
  revisao?: boolean;
  pagamento?: string;
  formas?: Record<string, string[]>;
  prazoVencido?: string[];
}) {
  const corridas: Record<string, any> = {
    r1: { id: 'r1', passengerId: 'p1', status: RideStatus.REQUESTED, category: 'CARRO', paymentMethodType: opcoes.pagamento ?? 'PIX', pickupLat: COLETA.latitude, pickupLng: COLETA.longitude, requestedAt: new Date(), scheduledFor: null },
  };
  const passageiroDa: Record<string, string> = { r1: 'p1' };
  const ofertas: Oferta[] = [];
  const historico: any[] = [];
  if (opcoes.umaChamada !== false) historico.push({ rideId: 'r1', note: MARCA_UMA_CHAMADA, actorRole: UserRole.PASSENGER });

  const confere = (o: any, where: any) =>
    Object.entries(where).every(([campo, v]: [string, any]) => {
      if (v && typeof v === 'object' && 'gt' in v) return o[campo] > v.gt;
      if (v && typeof v === 'object' && 'in' in v) return v.in.includes(o[campo]);
      return o[campo] === v;
    });

  const prisma: any = {
    ride: {
      findUnique: jest.fn(async ({ where }) => (corridas[where.id] ? { ...corridas[where.id] } : null)),
      updateMany: jest.fn(async ({ where, data }) => {
        const c = corridas[where.id];
        if (!c || !confere(c, where)) return { count: 0 };
        Object.assign(c, data);
        return { count: 1 };
      }),
    },
    rideStatusHistory: {
      create: jest.fn(async ({ data }) => historico.push(data)),
      findMany: jest.fn(async ({ where }) =>
        historico.filter((h) => h.rideId === where.rideId && where.OR.some((c: object) => confere(h, c)))),
    },
    rideOffer: {
      findMany: jest.fn(async ({ where }) =>
        ofertas
          .filter((o) => (where.rideId ? o.rideId === where.rideId : where.driverId.in.includes(o.driverId) && where.OR.some((c: object) => confere(o, c))))
          .map((o) => ({ ...o, ride: { passengerId: passageiroDa[o.rideId] } }))),
      findUnique: jest.fn(async ({ where }) => ofertas.find((o) => confere(o, where.rideId_driverId)) ?? null),
      count: jest.fn(async ({ where }) => ofertas.filter((o) => confere(o, where)).length),
      createMany: jest.fn(async ({ data }) => {
        let count = 0;
        for (const d of data) {
          if (ofertas.some((o) => o.rideId === d.rideId && o.driverId === d.driverId)) continue;
          ofertas.push({ id: `o${ofertas.length}`, status: OfferStatus.PENDING, respondedAt: null, ...d });
          count++;
        }
        return { count };
      }),
      updateMany: jest.fn(async ({ where, data }) => {
        const alvo = ofertas.filter((o) => confere(o, where));
        alvo.forEach((o) => Object.assign(o, data));
        return { count: alvo.length };
      }),
    },
    setting: {
      findUnique: jest.fn(async () => (opcoes.pracas ? { value: opcoes.pracas } : null)),
      findMany: jest.fn(async () => []),
    },
    driver: {
      findUnique: jest.fn(async () => null),
      findMany: jest.fn(async ({ where }) =>
        where.id.in.map((id: string) => ({ id, user: { metadata: opcoes.formas?.[id] ? { formasDePagamento: opcoes.formas[id] } : null } }))),
    },
    auditLog: {
      findMany: jest.fn(async ({ where }) =>
        where.entityId.in
          .filter((id: string) => opcoes.prazoVencido?.includes(id))
          .map((entityId: string) => ({ entityId, after: { prazoDasFotos: '2020-01-01T00:00:00.000Z' } }))),
    },
    driverDocument: { findMany: jest.fn(async () => []) },
    user: { findUnique: jest.fn(async () => ({ metadata: { motoristasFavoritos: opcoes.favoritos ?? [] } })) },
    contaDeTeste: jest.fn(async () => !!opcoes.teste),
    contaDeRevisao: jest.fn(async () => !!opcoes.revisao),
    findNearbyDrivers: jest.fn(async ({ radiusMeters }) =>
      opcoes.motoristas
        .filter((m) => m.distanceMeters <= radiusMeters)
        .sort((a, b) => a.distanceMeters - b.distanceMeters)
        .map((m) => ({ ...COLETA, heading: null, semSinal: false, ...m }))),
    $queryRaw: jest.fn(async () => []),
  };
  prisma.withTransaction = jest.fn(async (fn: (tx: unknown) => unknown) => fn(prisma));

  const push = { chamadoParaMotorista: jest.fn(async () => undefined) };
  const rides = new RidesService(
    prisma,
    { categoriasNoPonto: jest.fn(async () => []) } as never,
    { rota: jest.fn(async () => null) } as never,
    push as never,
    {} as never,
    {} as never,
  );

  /** Uma oferta antiga, de outra corrida. */
  const antiga = (driverId: string, passengerId: string, status: OfferStatus, venceuHaMin: number, respondidaHaMin: number | null = null) => {
    const rideId = `antiga${ofertas.length}`;
    passageiroDa[rideId] = passengerId;
    ofertas.push({
      id: `a${ofertas.length}`, rideId, driverId, status,
      expiresAt: new Date(Date.now() - venceuHaMin * 60_000),
      respondedAt: respondidaHaMin === null ? null : new Date(Date.now() - respondidaHaMin * 60_000),
    });
  };
  const chamados = () => ofertas.filter((o) => o.rideId === 'r1').map((o) => o.driverId);
  /** Faz o tempo do chamado desta corrida acabar. */
  const vencer = () => ofertas.filter((o) => o.rideId === 'r1').forEach((o) => (o.expiresAt = new Date(Date.now() - 1000)));
  return { rides, prisma, push, ofertas, historico, corrida: corridas.r1, antiga, chamados, vencer };
}

const ana = { driverId: 'ana', distanceMeters: 400 };
const bia = { driverId: 'bia', distanceMeters: 900 };

describe('Chamada: um motorista por vez', () => {
  it('chama so o mais perto, por 30 segundos, e avisa so ele', async () => {
    const t = montar({ motoristas: [bia, ana] });
    const antes = Date.now();
    await expect(t.rides.procurarMotorista('r1')).resolves.toMatchObject({ offered: 1 });
    expect(t.chamados()).toEqual(['ana']);
    expect(t.push.chamadoParaMotorista).toHaveBeenCalledTimes(1);
    const prazo = t.ofertas[0]!.expiresAt.getTime() - antes;
    expect(prazo).toBeGreaterThanOrEqual(30_000);
    expect(prazo).toBeLessThan(31_000);
  });

  it('com um chamado tocando, ninguem mais e chamado', async () => {
    const t = montar({ motoristas: [ana, bia] });
    await t.rides.procurarMotorista('r1');
    await t.rides.procurarMotorista('r1');
    await t.rides.acompanharProcura('r1');
    expect(t.chamados()).toEqual(['ana']);
  });

  it('usa a distancia maxima gravada na cidade', async () => {
    const t = montar({ motoristas: [{ driverId: 'longe', distanceMeters: 1500 }], pracas: cidade({ distanciaMaximaKm: 1 }) });
    await expect(t.rides.procurarMotorista('r1')).resolves.toEqual({ offered: 0 });
    expect(t.prisma.findNearbyDrivers).toHaveBeenCalledWith(expect.objectContaining({ radiusMeters: 1000 }));
    // Ainda nao chamou ninguem: o pedido continua procurando.
    expect(t.corrida.status).toBe(RideStatus.SEARCHING);
    await t.rides.acompanharProcura('r1');
    expect(t.corrida.status).toBe(RideStatus.SEARCHING);
  });

  it('sem o campo na cidade vale 10 km', async () => {
    const t = montar({ motoristas: [{ driverId: 'x', distanceMeters: 9000 }], pracas: cidade() });
    await t.rides.procurarMotorista('r1');
    expect(t.chamados()).toEqual(['x']);
    expect(distanciaDaChamadaM(null)).toBe(10_000);
  });

  it('pula quem esta com outro chamado tocando', async () => {
    const t = montar({ motoristas: [ana, bia] });
    t.antiga('ana', 'outro', OfferStatus.PENDING, -0.4);
    await t.rides.procurarMotorista('r1');
    expect(t.chamados()).toEqual(['bia']);
  });

  it('se outro pedido pegar o motorista no mesmo instante, chama o seguinte', async () => {
    const t = montar({ motoristas: [ana, bia] });
    const contar = t.prisma.rideOffer.count.getMockImplementation();
    t.prisma.rideOffer.count.mockImplementation(async (a: any) => (a.where.driverId === 'ana' ? 1 : contar(a)));
    await t.rides.procurarMotorista('r1');
    expect(t.chamados()).toEqual(['bia']);
  });

  it('quem esta calado vai para depois de quem esta com sinal', async () => {
    const t = montar({ motoristas: [{ ...ana, semSinal: true }, bia] });
    await t.rides.procurarMotorista('r1');
    expect(t.chamados()).toEqual(['bia']);
  });

  it('favorito dentro da distancia vem antes', async () => {
    const t = montar({ motoristas: [ana, bia], favoritos: ['bia'] });
    await t.rides.procurarMotorista('r1');
    expect(t.chamados()).toEqual(['bia']);
  });
});

describe('Chamada: recusa e tempo esgotado', () => {
  it('quem recusou ha menos de 5 minutos nao recebe, de nenhum passageiro', async () => {
    const t = montar({ motoristas: [ana, bia] });
    t.antiga('ana', 'outro', OfferStatus.DECLINED, 1.5, 2);
    await t.rides.procurarMotorista('r1');
    expect(t.chamados()).toEqual(['bia']);
  });

  it('passados os 5 minutos volta a receber', async () => {
    const t = montar({ motoristas: [ana, bia] });
    t.antiga('ana', 'p1', OfferStatus.DECLINED, 5.5, 5.8);
    await t.rides.procurarMotorista('r1');
    expect(t.chamados()).toEqual(['ana']);
  });

  it('deixar vencer o chamado de outro passageiro nao pune', async () => {
    const t = montar({ motoristas: [ana, bia] });
    t.antiga('ana', 'outro', OfferStatus.PENDING, 1);
    await t.rides.procurarMotorista('r1');
    expect(t.chamados()).toEqual(['ana']);
  });

  it('pedido novo do mesmo passageiro chama o proximo', async () => {
    for (const [status, respondida] of [[OfferStatus.PENDING, null], [OfferStatus.EXPIRED, 0.9]] as const) {
      const t = montar({ motoristas: [ana, bia] });
      t.antiga('ana', 'p1', status, 1, respondida);
      await t.rides.procurarMotorista('r1');
      expect(t.chamados()).toEqual(['bia']);
    }
  });

  it('se nao houver outro, chama o mesmo de novo', async () => {
    const t = montar({ motoristas: [ana] });
    t.antiga('ana', 'p1', OfferStatus.PENDING, 1);
    await t.rides.procurarMotorista('r1');
    expect(t.chamados()).toEqual(['ana']);
  });

  it('chamado que o passageiro cancelou antes do prazo nao conta como vencido', async () => {
    const t = montar({ motoristas: [ana, bia] });
    t.antiga('ana', 'p1', OfferStatus.EXPIRED, 1, 1.2);
    await t.rides.procurarMotorista('r1');
    expect(t.chamados()).toEqual(['ana']);
  });

  it('pedido do app: sem resposta, o pedido acaba e ninguem mais e chamado', async () => {
    const t = montar({ motoristas: [ana, bia] });
    await t.rides.procurarMotorista('r1');
    t.vencer();
    await t.rides.acompanharProcura('r1');
    expect(t.corrida).toMatchObject({ status: RideStatus.EXPIRED, cancellationReason: MOTIVO_NAO_ACEITOU });
    expect(t.chamados()).toEqual(['ana']);
    expect(t.ofertas[0]!.status).toBe(OfferStatus.EXPIRED);
    // O sistema fechou depois do prazo: nao e recusa.
    expect(t.ofertas[0]!.respondedAt!.getTime()).toBeGreaterThanOrEqual(t.ofertas[0]!.expiresAt.getTime());
  });

  it('pedido do app: recusou, o pedido acaba na hora', async () => {
    const t = montar({ motoristas: [ana, bia] });
    await t.rides.procurarMotorista('r1');
    await t.rides.recusar('ana', 'r1');
    expect(t.ofertas[0]!.status).toBe(OfferStatus.DECLINED);
    expect(t.corrida.status).toBe(RideStatus.EXPIRED);
    expect(t.chamados()).toEqual(['ana']);
  });

  it('recusa que chega depois do prazo nao vale (nao pune)', async () => {
    const t = montar({ motoristas: [ana] });
    await t.rides.procurarMotorista('r1');
    t.vencer();
    await t.rides.recusar('ana', 'r1');
    expect(t.ofertas[0]!.status).toBe(OfferStatus.PENDING);
  });

  it('corrida agendada ou lancada pela Central segue para o proximo, um por vez', async () => {
    const t = montar({ motoristas: [ana, bia], umaChamada: false });
    await t.rides.procurarMotorista('r1');
    t.vencer();
    await t.rides.acompanharProcura('r1');
    expect(t.corrida.status).toBe(RideStatus.SEARCHING);
    expect(t.chamados()).toEqual(['ana', 'bia']);
  });

  it('se a Central assumiu o pedido do app, a procura continua', async () => {
    const t = montar({ motoristas: [ana, bia] });
    await t.rides.procurarMotorista('r1');
    t.historico.push({ rideId: 'r1', actorRole: UserRole.ADMIN, note: 'Central enviou para Ana.' });
    t.vencer();
    await t.rides.acompanharProcura('r1');
    expect(t.chamados()).toEqual(['ana', 'bia']);
  });

  it('revisao da loja continua achando o motorista de teste longe', async () => {
    const t = montar({ motoristas: [{ driverId: 'teste', distanceMeters: 2_000_000 }], teste: true, revisao: true });
    await t.rides.procurarMotorista('r1');
    expect(t.chamados()).toEqual(['teste']);
  });
});

describe('Distancia para chamar no cadastro da cidade', () => {
  it('aceita de 0,3 a 50 km e recusa o resto', () => {
    expect(alterarPracaSchema.parse({ distanciaMaximaKm: 1 })).toEqual({ distanciaMaximaKm: 1 });
    for (const ruim of [0, 0.1, 51, -1, '1', null, Number.NaN]) {
      expect(alterarPracaSchema.safeParse({ distanciaMaximaKm: ruim }).success).toBe(false);
    }
  });

  it('grava e le de volta; cidade antiga fica sem o campo', () => {
    expect(lerListaDePracas(cidade({ distanciaMaximaKm: 1.5 }))[0]!.distanciaMaximaKm).toBe(1.5);
    expect(lerListaDePracas(cidade())[0]!.distanciaMaximaKm).toBeUndefined();
    expect(lerListaDePracas(cidade({ distanciaMaximaKm: 'abc' }))[0]!.distanciaMaximaKm).toBeUndefined();
    expect(lerListaDePracas(cidade({ distanciaMaximaKm: 900 }))[0]!.distanciaMaximaKm).toBe(50);
  });
});

describe('Chamada: forma de pagamento do pedido', () => {
  it('nao chama quem nao recebe a forma escolhida, mesmo sendo o mais perto', async () => {
    const t = montar({ motoristas: [ana, bia], pagamento: 'PIX', formas: { ana: ['CASH'] } });
    await t.rides.procurarMotorista('r1');
    expect(t.chamados()).toEqual(['bia']);
  });

  it('se ninguem recebe, nao chama ninguem e o pedido segue na procura', async () => {
    const t = montar({ motoristas: [ana, bia], pagamento: 'CASH', formas: { ana: ['PIX'], bia: ['CARD'] } });
    await expect(t.rides.procurarMotorista('r1')).resolves.toMatchObject({ offered: 0 });
    expect(t.chamados()).toEqual([]);
    expect(t.corrida.status).toBe(RideStatus.SEARCHING);
  });

  it.each(['CREDIT_CARD', 'DEBIT_CARD'])('%s vale para quem marcou cartao', async (pagamento) => {
    const t = montar({ motoristas: [ana, bia], pagamento, formas: { ana: ['CASH', 'PIX'], bia: ['CARD'] } });
    await t.rides.procurarMotorista('r1');
    expect(t.chamados()).toEqual(['bia']);
  });

  it('quem nunca marcou continua recebendo todas', async () => {
    const t = montar({ motoristas: [ana, bia], pagamento: 'CASH' });
    await t.rides.procurarMotorista('r1');
    expect(t.chamados()).toEqual(['ana']);
  });
});

describe('Chamada: prazo das fotos', () => {
  it('quem passou do prazo sem enviar nao e chamado', async () => {
    const t = montar({ motoristas: [ana, bia], prazoVencido: ['ana'] });
    await t.rides.procurarMotorista('r1');
    expect(t.chamados()).toEqual(['bia']);
  });
});
