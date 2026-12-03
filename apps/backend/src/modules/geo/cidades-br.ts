import { CIDADES_BR } from './cidades-br.dados';

/**
 * Cidade digitada pelo nome na busca de destino (Evandro, 27/11/2026): a busca
 * do mapa fica na regiao de operacao, entao "Uberlandia" ou "Sao Paulo" nao
 * apareciam. A lista fica no servidor: nao gasta a cota do mapa.
 */
export interface CidadeBr {
  nome: string;
  uf: string;
  latitude: number;
  longitude: number;
  /** true = o nome digitado e o da cidade inteiro. */
  exata: boolean;
}

interface Linha {
  nome: string;
  uf: string;
  latitude: number;
  longitude: number;
  capital: boolean;
  chave: string;
}

const normalizar = (t: string) =>
  t
    .normalize('NFD')
    .replace(/[̀-ͯ]/g, '')
    .toLowerCase()
    .replace(/[^a-z0-9]+/g, ' ')
    .trim();

let lista: Linha[] | null = null;

function todas(): Linha[] {
  lista ??= CIDADES_BR.trim()
    .split('\n')
    .map((l) => {
      const [nome, uf, lat, lng, capital] = l.split(';');
      return { nome, uf, latitude: Number(lat), longitude: Number(lng), capital: capital === '1', chave: normalizar(nome) };
    });
  return lista;
}

export function buscarCidades(texto: string, max = 3): CidadeBr[] {
  const q = normalizar(texto);
  // Curto demais ou com numero: e endereco, nao nome de cidade.
  if (q.length < 4 || /\d/.test(q)) return [];
  const achadas: Array<Linha & { exata: boolean }> = [];
  for (const c of todas()) {
    const comUf = `${c.chave} ${c.uf.toLowerCase()}`;
    const exata = c.chave === q || comUf === q;
    if (exata || comUf.startsWith(q)) achadas.push({ ...c, exata });
  }
  return achadas
    .sort(
      (a, b) =>
        Number(b.exata) - Number(a.exata) ||
        Number(b.capital) - Number(a.capital) ||
        a.chave.length - b.chave.length ||
        a.uf.localeCompare(b.uf),
    )
    .slice(0, max)
    .map(({ nome, uf, latitude, longitude, exata }) => ({ nome, uf, latitude, longitude, exata }));
}
