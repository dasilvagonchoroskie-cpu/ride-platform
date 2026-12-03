import { buscarCidades } from './cidades-br';
import { GeoService } from './geo.service';
import type { ProvedorGeo } from './tomtom';
import { UsoDoMapaService } from './uso-do-mapa';

describe('Cidades do Brasil na busca de destino', () => {
  it('acha as cidades que o Evandro testou, a digitada inteira primeiro', () => {
    for (const [texto, esperada] of [
      ['Uberlandia', 'Uberlândia - MG'],
      ['são paulo', 'São Paulo - SP'],
      ['Porto Alegre', 'Porto Alegre - RS'],
      ['porto alegre - rs', 'Porto Alegre - RS'],
      ['GOIATUBA GO', 'Goiatuba - GO'],
    ]) {
      const [c] = buscarCidades(texto);
      expect(`${c.nome} - ${c.uf}`).toBe(esperada);
      expect(c.exata).toBe(true);
    }
  });

  it('comeco do nome mostra no maximo 3', () => {
    const r = buscarCidades('santa');
    expect(r).toHaveLength(3);
    expect(r.every((c) => !c.exata && c.nome.startsWith('Santa'))).toBe(true);
  });

  it('vazio, curto, com numero, rua ou texto estranho: nada', () => {
    for (const texto of ['', '   ', 'sao', 'Rua Sao Paulo', 'Goiatuba 123', '%%%%', 'x'.repeat(500)]) {
      expect(buscarCidades(texto)).toEqual([]);
    }
  });

  function servico(daRegiao: string[]) {
    const pedidos: string[] = [];
    const p: ProvedorGeo = {
      nome: 'falso',
      geocodificar: async (q) => {
        pedidos.push(q);
        return daRegiao.map((address, i) => ({ address, detail: 'Goiatuba - GO', latitude: -18.01 - i / 1000, longitude: -49.35 }));
      },
      lugares: async () => [],
      enderecoDoPonto: async () => null,
      rota: async () => null,
    };
    const prisma = { setting: { findUnique: async () => null, upsert: async () => null } };
    return { g: GeoService.comProvedor(new UsoDoMapaService(prisma as never), p), pedidos };
  }

  it('cidade distante aparece para escolher, sem gastar chamada a mais do mapa', async () => {
    const { g, pedidos } = servico(['Rua Uberlândia, 10', 'Rua B', 'Rua C']);
    const r = await g.buscar('Uberlândia', -18.0128, -49.3556, { raioMetros: 40_000 });
    expect(r[0]).toMatchObject({ address: 'Uberlândia - MG', detail: 'Cidade' });
    expect(r[0].distanceKm).toBeGreaterThan(100);
    expect(r[1].address).toBe('Rua Uberlândia, 10');
    expect(pedidos).toHaveLength(1);
  });

  it('nao repete a cidade que o mapa ja trouxe e nunca passa de 12', async () => {
    const { g } = servico(['Goiatuba - GO', 'Rua B', 'Rua C']);
    const r = await g.buscar('Goiatuba', -18.0128, -49.3556);
    expect(r.filter((l) => l.address === 'Goiatuba - GO')).toHaveLength(1);

    const cheio = servico(Array.from({ length: 13 }, (_, i) => `Rua ${i}`));
    const s = await cheio.g.buscar('santa', -18.0128, -49.3556);
    expect(s).toHaveLength(12);
    expect(s[0].address).toBe('Rua 0');
    expect(s[11].detail).toBe('Cidade');
  });
});
