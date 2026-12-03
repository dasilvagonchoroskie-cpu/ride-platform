import { CentralService } from './central.service';
import { posicaoSosSchema, sosSchema } from './central.controller';

/** O socorro sai mesmo sem GPS, e posicao antiga nunca passa por atual. */
function montar(aberto: Record<string, unknown> | null = null) {
  const prisma = {
    safetyEvent: {
      findFirst: jest.fn(async () => aberto),
      create: jest.fn(async (a: { data: Record<string, unknown> }) => ({ id: 'novo', ...a.data })),
      update: jest.fn(async (a: { data: Record<string, unknown> }) => ({ id: 'aberto', ...a.data })),
    },
    driver: { findUnique: jest.fn(async () => null) },
    ride: { findFirst: jest.fn(async () => null) },
  };
  const servico = Object.create(CentralService.prototype) as CentralService;
  Object.assign(servico, { prisma });
  return { servico, prisma };
}

describe('Pedido de SOS', () => {
  it('aceita com posicao, sem posicao e recusa so uma das duas', () => {
    expect(sosSchema.safeParse({}).success).toBe(true);
    expect(sosSchema.safeParse({ latitude: -18, longitude: -49 }).success).toBe(true);
    expect(sosSchema.safeParse({ latitude: -18 }).success).toBe(false);
    expect(sosSchema.safeParse({ longitude: -49 }).success).toBe(false);
    expect(sosSchema.safeParse({ latitude: 999, longitude: 0 }).success).toBe(false);
    expect(sosSchema.safeParse({ latitude: '1', longitude: '1' }).success).toBe(false);
    expect(sosSchema.safeParse({ posicaoAntiga: 'sim' }).success).toBe(false);
  });

  it('sem posicao grava o alerta sem coordenadas (nada inventado)', async () => {
    const { servico, prisma } = montar();
    await servico.acionarSos('u', {});
    const dados = prisma.safetyEvent.create.mock.calls[0][0].data;
    expect(dados).not.toHaveProperty('latitude');
    expect(dados).not.toHaveProperty('longitude');
    expect(dados.userId).toBe('u');
  });

  it('ultima posicao conhecida fica marcada como antiga', async () => {
    const { servico, prisma } = montar();
    await servico.acionarSos('u', { latitude: -18, longitude: -49, posicaoAntiga: true });
    expect(prisma.safetyEvent.create.mock.calls[0][0].data.metadata).toMatchObject({ posicaoAntiga: true });
    await montar().servico.acionarSos('u', { latitude: -18, longitude: -49 });
  });

  it.each([
    ['sem posicao', {}],
    ['com posicao antiga', { latitude: 1, longitude: 1, posicaoAntiga: true }],
  ])('apertar de novo %s nao apaga a posicao que ja havia', async (_n, entrada) => {
    const { servico, prisma } = montar({ id: 'aberto', latitude: -18, longitude: -49, rideId: null });
    await servico.acionarSos('u', entrada);
    const dados = prisma.safetyEvent.update.mock.calls[0][0].data;
    expect(dados).not.toHaveProperty('latitude');
    expect(dados).not.toHaveProperty('metadata');
  });

  it('apertar de novo com posicao de agora atualiza e tira a marca de antiga', async () => {
    const { servico, prisma } = montar({ id: 'aberto', latitude: null, longitude: null, rideId: null });
    await servico.acionarSos('u', { latitude: -18, longitude: -49 });
    const dados = prisma.safetyEvent.update.mock.calls[0][0].data;
    expect(dados).toMatchObject({ latitude: -18, longitude: -49 });
    expect(dados.metadata).not.toHaveProperty('posicaoAntiga');
  });
});

describe('Acompanhamento do SOS aberto', () => {
  const alerta = (extra: Record<string, unknown>) => {
    const m = montar();
    Object.assign(m.prisma.safetyEvent, { findUnique: jest.fn(async () => ({ id: 'a', userId: 'u', resolved: false, ...extra })) });
    return m;
  };

  it('sem posicao de agora: so responde se foi encerrado, sem alterar o mapa', async () => {
    expect(posicaoSosSchema.safeParse({}).success).toBe(true);
    expect(posicaoSosSchema.safeParse({ latitude: 1 }).success).toBe(false);
    const aberto = alerta({});
    await expect(aberto.servico.posicaoSos('u', 'a', {})).resolves.toEqual({ resolved: false });
    expect(aberto.prisma.safetyEvent.update).not.toHaveBeenCalled();
    await expect(alerta({ resolved: true }).servico.posicaoSos('u', 'a', {})).resolves.toEqual({ resolved: true });
  });

  it('outra pessoa nao consulta o alerta', async () => {
    await expect(alerta({}).servico.posicaoSos('outro', 'a', {})).rejects.toThrow('Alerta nao encontrado.');
  });
});
