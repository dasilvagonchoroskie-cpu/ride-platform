import { Body, Controller, Delete, Get, Param, Put, Query, UseGuards } from '@nestjs/common';
import { ApiBearerAuth, ApiOperation, ApiTags } from '@nestjs/swagger';
import { UserRole, multiplierSchema, saveCategorySchema } from '@ride/shared';
import type { SaveCategoryInput } from '@ride/shared';
import { mudancasDePreco } from '../pracas/historico-texto';
import { ZodValidationPipe } from '../../common/pipes/zod-validation.pipe';
import { Roles } from '../../common/decorators/roles.decorator';
import { TariffsService } from './tariffs.service';
import { DonoGravaGuard } from '../pracas/so-dono.guard';
import { updateTariffsSchema } from './dto';
import { z } from 'zod';
import { BusinessException } from '../../common/errors/business.exception';
import { CurrentUser } from '../../common/decorators/current-user.decorator';
import { PracasService } from '../pracas/pracas.service';
import type { AuthenticatedUser } from '../../common/decorators/current-user.decorator';
import { ACAO, FiliaisService } from '../pracas/filiais.service';
import { FilialComChave } from '../pracas/so-dono.guard';

const cobrancaSchema = z.object({ modo: z.enum(['TAXIMETRO', 'FECHADO']) });

@ApiTags('Admin - Bandeiras')
@ApiBearerAuth()
@Roles(UserRole.ADMIN)
@UseGuards(DonoGravaGuard)
@Controller('admin/tariffs')
export class TariffsController {
  constructor(
    private readonly tariffs: TariffsService,
    private readonly pracas: PracasService,
    private readonly filiais: FiliaisService,
  ) {}

  /** Cidade pedida (?praca=...) que existe; operador fica sempre na dele. */
  private async cidade(userId: string, praca?: string): Promise<string | null> {
    const minha = await this.pracas.escopoDe(userId);
    if (minha) return minha;
    if (!praca) return null;
    const p = await this.pracas.buscar(praca);
    if (!p) throw BusinessException.notFound('Cidade nao encontrada.');
    return p.id;
  }

  @Get()
  @ApiOperation({ summary: 'Categorias e bandeiras (?praca=: valores daquela cidade)' })
  async list(@CurrentUser('id') userId: string, @Query('praca') praca?: string) {
    return this.tariffs.listar(await this.cidade(userId, praca));
  }

  @Put()
  @ApiOperation({ summary: 'Altera as duas bandeiras do Carro; vale na corrida seguinte' })
  update(@Body(new ZodValidationPipe(updateTariffsSchema)) body: never) {
    return this.tariffs.salvar(body);
  }

  @Put('multiplicador')
  @ApiOperation({ summary: 'Multiplicador dinamico (cidade toda e zonas)' })
  multiplicador(@Body(new ZodValidationPipe(multiplierSchema)) body: never) {
    return this.tariffs.salvarMultiplicador(body);
  }

  @Put('cobranca')
  @ApiOperation({ summary: 'Como cobrar a corrida: TAXIMETRO (pelo trajeto) ou FECHADO (o estimado)' })
  cobranca(@Body(new ZodValidationPipe(cobrancaSchema)) body: { modo: 'TAXIMETRO' | 'FECHADO' }) {
    return this.tariffs.salvarCobranca(body.modo);
  }

  @Put('categoria/:codigo')
  @FilialComChave()
  @ApiOperation({ summary: 'Cria (codigo NOVA) ou altera uma categoria (?praca=: so naquela cidade)' })
  async categoria(
    @CurrentUser() user: AuthenticatedUser,
    @Param('codigo') codigo: string,
    @Body(new ZodValidationPipe(saveCategorySchema)) body: SaveCategoryInput,
    @Query('praca') praca?: string,
  ) {
    const minha = await this.pracas.escopoDe(user.id);
    if (minha) {
      // Filial: so a cidade dela, so com a chave "precos" e nunca categoria nova.
      await this.filiais.exigirChave(user, praca || minha, 'precos');
      if (codigo.toUpperCase() === 'NOVA') throw BusinessException.forbidden('Categoria nova é só com a matriz.');
    }
    const cidade = minha ?? (await this.cidade(user.id, praca));
    if (!cidade) return this.tariffs.salvarCategoria(codigo, body, null, user.id);

    const nova = codigo.toUpperCase() === 'NOVA';
    const antes = nova ? null : await this.fotoDoPreco(codigo.toUpperCase(), cidade);
    const r = minha
      ? await this.tariffs.salvarPrecosDaFilial(codigo, body, cidade, user.id)
      : await this.tariffs.salvarCategoria(codigo, body, cidade, user.id);
    if (!nova) await this.anotarPreco(user.id, cidade, codigo.toUpperCase(), antes!, !!minha);
    return r;
  }

  /** Como esta o preco da categoria na cidade (o ajuste guardado e o que vale). */
  private async fotoDoPreco(codigo: string, praca: string) {
    const c = (await this.tariffs.listar(praca)).categorias.find((x) => x.codigo === codigo);
    return {
      nome: c?.nome ?? codigo,
      ajuste: await this.tariffs.ajusteDaCidade(codigo, praca),
      vigente: c ? { ativa: c.ativa, multiplicador: c.multiplicador, diurna: c.diurna, noturna: c.noturna } : null,
    };
  }

  private async anotarPreco(
    quem: string,
    praca: string,
    codigo: string,
    antes: Awaited<ReturnType<TariffsController['fotoDoPreco']>>,
    porFilial: boolean,
  ) {
    const depois = await this.fotoDoPreco(codigo, praca);
    const mudou = mudancasDePreco(antes.vigente as never, depois.vigente as never);
    if (!mudou.length) return;
    await this.filiais.registrar(
      quem,
      ACAO.preco,
      praca,
      { ajuste: antes.ajuste },
      { codigo, nome: depois.nome, ajuste: depois.ajuste, vigenteAntes: antes.vigente, vigenteDepois: depois.vigente, porFilial },
    );
  }

  @Delete('categoria/:codigo')
  @ApiOperation({ summary: 'A categoria volta aos valores padrao nesta cidade (?praca= obrigatorio)' })
  async voltarAoPadrao(@CurrentUser('id') userId: string, @Param('codigo') codigo: string, @Query('praca') praca?: string) {
    const cidade = await this.cidade(userId, praca);
    if (!cidade) throw BusinessException.validation('Escolha a cidade.');
    const antes = await this.fotoDoPreco(codigo.toUpperCase(), cidade);
    const r = await this.tariffs.voltarAoPadrao(codigo, cidade, userId);
    await this.anotarPreco(userId, cidade, codigo.toUpperCase(), antes, false);
    return r;
  }
}
