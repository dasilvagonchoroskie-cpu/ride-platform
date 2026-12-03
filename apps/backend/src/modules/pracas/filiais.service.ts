import { Injectable } from '@nestjs/common';
import { UserRole } from '@prisma/client';
import type { AuthenticatedUser } from '../../common/decorators/current-user.decorator';
import { BusinessException } from '../../common/errors/business.exception';
import { PrismaService } from '../../database/prisma.service';
import { ajusteDe, gravarAjuste, lerAjustes } from '../rides/tarifas-da-cidade';
import type { AjusteDaCidade } from '../rides/tarifas-da-cidade';
import { igual, mudancasDaCidade, mudancasDePreco } from './historico-texto';
import { CHAVES_DA_FILIAL, gravarPermissoes, lerPermissoes, NOME_DA_CHAVE, semPermissoes } from './permissoes-da-filial';
import type { ChaveDaFilial, PermissoesDaFilial } from './permissoes-da-filial';
import { PracasService } from './pracas.service';
import type { Praca } from './pracas.store';

export const ACAO = {
  permissoes: 'FILIAL_PERMISSOES',
  cidade: 'CIDADE_ALTERADA',
  preco: 'PRECO_DA_CIDADE',
  equipe: 'EQUIPE_DA_FILIAL',
} as const;

type Json = Record<string, unknown>;

/**
 * Matriz e filiais: o que cada filial pode mudar, o historico de quem mudou
 * o que (com como voltar) e a ultima mudanca de filial, para a Central da
 * matriz avisar.
 */
@Injectable()
export class FiliaisService {
  constructor(
    private readonly prisma: PrismaService,
    private readonly pracas: PracasService,
  ) {}

  /** Lido direto do banco, sem cache: desligar a chave vale no mesmo instante. */
  async permissoesDe(praca: string): Promise<PermissoesDaFilial> {
    return (await lerPermissoes(this.prisma))[praca] ?? semPermissoes();
  }

  async todasAsPermissoes(): Promise<Record<string, PermissoesDaFilial>> {
    return lerPermissoes(this.prisma);
  }

  /**
   * Dono: passa. Operador: so na cidade dele e com a chave ligada.
   * Devolve a cidade do operador (null = e o dono).
   */
  async exigirChave(user: AuthenticatedUser | undefined, praca: string, chave: ChaveDaFilial): Promise<string | null> {
    if (!user) throw BusinessException.forbidden('Sem permissao.');
    const minha = await this.pracas.escopoDe(user.id);
    if (!minha) return null;
    if (minha !== praca) throw BusinessException.forbidden('Isto e de outra cidade. Voce so ve e mexe na sua cidade.');
    if (!(await this.permissoesDe(minha))[chave]) {
      throw BusinessException.forbidden(`${NOME_DA_CHAVE[chave]}: a matriz não liberou para a sua cidade.`);
    }
    return minha;
  }

  async definirPermissoes(praca: string, novas: PermissoesDaFilial, adminId: string): Promise<PermissoesDaFilial> {
    if (!(await this.pracas.buscar(praca))) throw BusinessException.notFound('Cidade nao encontrada.');
    const antes = await this.permissoesDe(praca);
    if (CHAVES_DA_FILIAL.every((c) => antes[c] === novas[c])) return antes;
    await gravarPermissoes(this.prisma, praca, novas, adminId);
    await this.registrar(adminId, ACAO.permissoes, praca, antes, novas);
    return novas;
  }

  /** Trocou o operador da filial: tudo desligado ate a matriz religar. */
  async desligarTudo(praca: string, adminId: string, motivo: string): Promise<void> {
    const antes = await this.permissoesDe(praca);
    if (!CHAVES_DA_FILIAL.some((c) => antes[c])) return;
    await gravarPermissoes(this.prisma, praca, semPermissoes(), adminId);
    await this.registrar(adminId, ACAO.permissoes, praca, antes, { ...semPermissoes(), motivo });
  }

  async registrar(actorId: string, acao: string, praca: string, antes: unknown, depois: unknown): Promise<void> {
    await this.prisma.auditLog.create({
      data: {
        actorId,
        actorRole: UserRole.ADMIN,
        action: acao,
        entity: 'Praca',
        entityId: praca,
        before: (antes ?? undefined) as never,
        after: (depois ?? undefined) as never,
      },
    });
  }

  /** A ultima mudanca feita por uma filial: a Central da matriz avisa quando aparece uma nova. */
  async ultimaDaFilial() {
    const l = await this.prisma.auditLog.findFirst({
      where: { entity: 'Praca', action: { in: [ACAO.preco, ACAO.cidade] }, after: { path: ['porFilial'], equals: true } },
      orderBy: { createdAt: 'desc' },
      include: { actor: { select: { name: true } } },
    });
    if (!l) return null;
    const cidade = l.entityId ? await this.pracas.buscar(l.entityId) : null;
    const { titulo, linhas } = this.explicar(l.action, (l.before ?? {}) as Json, (l.after ?? {}) as Json);
    return {
      id: l.id,
      createdAt: l.createdAt,
      name: l.actor?.name ?? '—',
      cityName: cidade?.nome ?? l.entityId ?? '',
      title: titulo,
      lines: linhas.slice(0, 3),
    };
  }

  async historico(praca?: string | null) {
    const linhas = await this.prisma.auditLog.findMany({
      where: { entity: 'Praca', action: { in: Object.values(ACAO) }, ...(praca ? { entityId: praca } : {}) },
      orderBy: { createdAt: 'desc' },
      take: 100,
      include: { actor: { select: { name: true } } },
    });
    const [pracas, ajustes] = await Promise.all([this.pracas.listar(), lerAjustes(this.prisma)]);
    return {
      items: linhas.map((l) => {
        const antes = (l.before ?? {}) as Json;
        const depois = (l.after ?? {}) as Json;
        const cidade = pracas.find((p) => p.id === l.entityId);
        return {
          id: l.id,
          quando: l.createdAt,
          quem: l.actor?.name ?? '—',
          praca: l.entityId,
          pracaNome: cidade?.nome ?? l.entityId,
          porFilial: depois.porFilial === true,
          ...this.explicar(l.action, antes, depois),
          podeDesfazer: this.aindaVale(l.action, l.entityId ?? '', depois, cidade, ajustes),
        };
      }),
    };
  }

  private explicar(acao: string, antes: Json, depois: Json): { titulo: string; linhas: string[] } {
    if (acao === ACAO.preco) {
      const a = depois.vigenteAntes as never;
      const d = depois.vigenteDepois as never;
      return { titulo: `Preço: ${String(depois.nome ?? depois.codigo)}`, linhas: mudancasDePreco(a, d) };
    }
    if (acao === ACAO.cidade) {
      return { titulo: 'Ajuste da cidade', linhas: mudancasDaCidade((antes.campos ?? {}) as Json, (depois.campos ?? {}) as Json) };
    }
    if (acao === ACAO.permissoes) {
      return {
        titulo: depois.motivo ? `Chaves desligadas: ${String(depois.motivo)}` : 'O que a filial pode mudar',
        linhas: CHAVES_DA_FILIAL.filter((c) => antes[c] !== depois[c]).map((c) => `${NOME_DA_CHAVE[c]}: ${depois[c] ? 'liberado' : 'bloqueado'}`),
      };
    }
    return { titulo: 'Equipe', linhas: [String(depois.texto ?? '')] };
  }

  /** So da para voltar se nada mudou depois desta alteracao. */
  private aindaVale(
    acao: string,
    praca: string,
    depois: Json,
    cidade: Praca | undefined,
    ajustes: Awaited<ReturnType<typeof lerAjustes>>,
  ): boolean {
    if (acao === ACAO.preco) {
      return igual(ajusteDe(ajustes, praca, String(depois.codigo)) ?? null, depois.ajuste ?? null);
    }
    if (acao === ACAO.cidade && cidade) {
      const campos = (depois.campos ?? {}) as Json;
      return Object.keys(campos).every((c) => igual((cidade as unknown as Json)[c] ?? null, campos[c] ?? null));
    }
    return false;
  }

  /** Volta ao que era antes daquela alteracao (so a matriz). */
  async desfazer(id: string, adminId: string): Promise<void> {
    const l = await this.prisma.auditLog.findUnique({ where: { id } });
    if (!l || l.entity !== 'Praca' || (l.action !== ACAO.preco && l.action !== ACAO.cidade) || !l.entityId) {
      throw BusinessException.notFound('Alteracao nao encontrada.');
    }
    const praca = l.entityId;
    const antes = (l.before ?? {}) as Json;
    const depois = (l.after ?? {}) as Json;
    const pracas = await this.pracas.listar();
    const cidade = pracas.find((p) => p.id === praca);
    if (!this.aindaVale(l.action, praca, depois, cidade, await lerAjustes(this.prisma))) {
      throw BusinessException.conflict('Isto já foi mudado de novo depois. Desfaça primeiro a mudança mais nova, ou ajuste o valor direto.');
    }
    if (l.action === ACAO.preco) {
      const codigo = String(depois.codigo);
      await gravarAjuste(this.prisma, praca, codigo, (antes.ajuste ?? null) as AjusteDaCidade | null, adminId);
      await this.registrar(
        adminId,
        ACAO.preco,
        praca,
        { ajuste: depois.ajuste ?? null },
        { codigo, nome: depois.nome, ajuste: antes.ajuste ?? null, vigenteAntes: depois.vigenteDepois, vigenteDepois: depois.vigenteAntes, desfez: id },
      );
      return;
    }
    const campos = (antes.campos ?? {}) as Json;
    const voltou = pracas.map((p) => {
      if (p.id !== praca) return p;
      const nova = { ...p } as unknown as Json;
      for (const [c, v] of Object.entries(campos)) {
        // null = o campo nao existia antes (vale o padrao).
        if (v === null && c !== 'whatsapp') delete nova[c];
        else nova[c] = v;
      }
      return nova as unknown as Praca;
    });
    await this.pracas.gravar(voltou, adminId);
    await this.registrar(adminId, ACAO.cidade, praca, { campos: depois.campos }, { campos, desfez: id });
  }
}
