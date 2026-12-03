import { FiliaisService, ACAO } from './filiais.service';
import { igual, mudancasDePreco } from './historico-texto';
import { lerPermissoesDe } from './permissoes-da-filial';
import { PracasService } from './pracas.service';

const base = { id: '', nome: '', uf: 'GO', latitude: -18, longitude: -49, raioKm: 60, ativa: true };

function montar() {
  const settings = new Map<string, unknown>([
    ['pracas', [{ ...base, id: 'a', nome: 'Cidade A' }, { ...base, id: 'b', nome: 'Cidade B' }]],
  ]);
  const contas: Record<string, { role: string; metadata: Record<string, unknown> }> = {
    dono: { role: 'ADMIN', metadata: {} },
    opA: { role: 'ADMIN', metadata: { praca: 'a' } },
  };
  const historico: Array<Record<string, any>> = [];
  const prisma = {
    setting: {
      findUnique: async ({ where }: any) => (settings.has(where.key) ? { value: settings.get(where.key) } : null),
      upsert: async ({ where, update }: any) => void settings.set(where.key, JSON.parse(JSON.stringify(update.value))),
    },
    user: {
      findUnique: async ({ where }: any) => contas[where.id] ?? null,
    },
    auditLog: {
      create: async ({ data }: any) => void historico.push({ id: `h${historico.length + 1}`, createdAt: new Date(), ...data }),
      findMany: async () => [...historico].reverse(),
      findUnique: async ({ where }: any) => historico.find((h) => h.id === where.id) ?? null,
      findFirst: async ({ where }: any) =>
        [...historico].reverse().find((h) => where.action.in.includes(h.action) && h.after?.porFilial === where.after.equals) ?? null,
    },
  };
  const pracas = new PracasService(prisma as never);
  const filiais = new FiliaisService(prisma as never, pracas);
  return { filiais, pracas, historico };
}

const user = (id: string) => ({ id, role: 'ADMIN' }) as never;
const tudo = { precos: true, distancia: true, codigoEmbarque: true };

describe('Matriz e filiais: chaves por filial', () => {
  it('filial nova nao muda nada; a matriz passa sempre', async () => {
    const { filiais } = montar();
    expect(await filiais.permissoesDe('a')).toEqual({ precos: false, distancia: false, codigoEmbarque: false });
    for (const chave of ['precos', 'distancia', 'codigoEmbarque'] as const) {
      await expect(filiais.exigirChave(user('opA'), 'a', chave)).rejects.toThrow('não liberou');
      await expect(filiais.exigirChave(user('dono'), 'a', chave)).resolves.toBeNull();
    }
    await expect(filiais.exigirChave(undefined, 'a', 'precos')).rejects.toThrow('Sem permissao');
  });

  it('com a chave ligada vale so na cidade dela; desligar vale na hora', async () => {
    const { filiais } = montar();
    await filiais.definirPermissoes('a', tudo, 'dono');
    await filiais.definirPermissoes('b', tudo, 'dono');
    await expect(filiais.exigirChave(user('opA'), 'a', 'precos')).resolves.toBe('a');
    await expect(filiais.exigirChave(user('opA'), 'b', 'precos')).rejects.toThrow('outra cidade');
    await filiais.definirPermissoes('a', { ...tudo, precos: false }, 'dono');
    await expect(filiais.exigirChave(user('opA'), 'a', 'precos')).rejects.toThrow('não liberou');
    await expect(filiais.exigirChave(user('opA'), 'a', 'distancia')).resolves.toBe('a');
  });

  it('cidade que nao existe e recusada; repetir o mesmo valor nao enche o historico', async () => {
    const { filiais, historico } = montar();
    await expect(filiais.definirPermissoes('x', tudo, 'dono')).rejects.toThrow('nao encontrada');
    await filiais.definirPermissoes('a', tudo, 'dono');
    await filiais.definirPermissoes('a', tudo, 'dono');
    expect(historico).toHaveLength(1);
  });

  it('trocar o operador desliga tudo e anota o motivo', async () => {
    const { filiais, historico } = montar();
    await filiais.definirPermissoes('a', tudo, 'dono');
    await filiais.desligarTudo('a', 'dono', 'entrou um operador novo');
    expect(await filiais.permissoesDe('a')).toEqual({ precos: false, distancia: false, codigoEmbarque: false });
    expect(historico.at(-1)!.after.motivo).toBe('entrou um operador novo');
    await filiais.desligarTudo('a', 'dono', 'de novo');
    expect(historico).toHaveLength(2);
  });

  it('ultima mudanca de filial: ignora as da matriz, as chaves e a equipe', async () => {
    const { filiais } = montar();
    expect(await filiais.ultimaDaFilial()).toBeNull();
    await filiais.registrar('opA', ACAO.cidade, 'a', { campos: { distanciaMaximaKm: 10 } }, { campos: { distanciaMaximaKm: 5 }, porFilial: true });
    await filiais.registrar('dono', ACAO.cidade, 'a', { campos: { distanciaMaximaKm: 5 } }, { campos: { distanciaMaximaKm: 7 }, porFilial: false });
    await filiais.definirPermissoes('a', tudo, 'dono');
    expect(await filiais.ultimaDaFilial()).toMatchObject({
      id: 'h1',
      cityName: 'Cidade A',
      title: 'Ajuste da cidade',
      lines: ['Distância de chamada: 10 km → 5 km'],
    });
  });

  it('desfazer ajuste da cidade volta o campo, e recusa se ja mudou de novo', async () => {
    const { filiais, pracas, historico } = montar();
    const mudar = async (km: number) => {
      const lista = await pracas.listar();
      await pracas.gravar(lista.map((p) => (p.id === 'a' ? { ...p, distanciaMaximaKm: km } : p)));
    };
    await mudar(5);
    await filiais.registrar('opA', ACAO.cidade, 'a', { campos: { distanciaMaximaKm: null } }, { campos: { distanciaMaximaKm: 5 }, porFilial: true });
    await mudar(8);
    await filiais.registrar('opA', ACAO.cidade, 'a', { campos: { distanciaMaximaKm: 5 } }, { campos: { distanciaMaximaKm: 8 }, porFilial: true });

    await expect(filiais.desfazer('h1', 'dono')).rejects.toThrow('mudado de novo');
    let itens = (await filiais.historico()).items;
    expect(itens.map((i) => i.podeDesfazer)).toEqual([true, false]);
    expect(itens[0].linhas).toEqual(['Distância de chamada: 5 km → 8 km']);

    await filiais.desfazer('h2', 'dono');
    expect((await pracas.buscar('a'))!.distanciaMaximaKm).toBe(5);
    await filiais.desfazer('h1', 'dono');
    expect((await pracas.buscar('a'))!.distanciaMaximaKm).toBeUndefined();
    expect(historico).toHaveLength(4);
    itens = (await filiais.historico()).items;
    expect(itens[0].porFilial).toBe(false);
  });

  it('desfazer so aceita mudanca de preco ou de cidade', async () => {
    const { filiais } = montar();
    await filiais.definirPermissoes('a', tudo, 'dono');
    await expect(filiais.desfazer('h1', 'dono')).rejects.toThrow('nao encontrada');
    await expect(filiais.desfazer('nao-existe', 'dono')).rejects.toThrow('nao encontrada');
  });

  it('lixo no banco fica desligado; textos de preco e comparacao', () => {
    expect(lerPermissoesDe({ a: { precos: 'true', distancia: 1, codigoEmbarque: true } })).toEqual({
      a: { precos: false, distancia: false, codigoEmbarque: true },
    });
    expect(lerPermissoesDe('x')).toEqual({});
    expect(mudancasDePreco({ diurna: { baseFareCents: 1000 }, multiplicador: 1 }, { diurna: { baseFareCents: 1250 }, multiplicador: 1.2 })).toEqual([
      'bandeirada (dia): R$ 10,00 → R$ 12,50',
      'multiplicador: 1 → 1.2',
    ]);
    expect(igual({ a: 1, b: { c: 2 }, em: 'x' }, { b: { c: 2 }, a: 1 })).toBe(true);
    expect(igual({ a: 1 }, { a: 2 })).toBe(false);
  });
});
