import { driverOnboardingSchema, formasDePagamentoSchema, updateDriverSchema } from '@ride/shared';
import { formasDoMotorista, nomeDaForma, recebeEstaForma } from './formas-de-pagamento';

describe('Formas de pagamento do motorista', () => {
  it.each([null, undefined, {}, { formasDePagamento: 'PIX' }, { formasDePagamento: [] }, { formasDePagamento: ['CHEQUE'] }])(
    'sem escolha valida (%j) recebe todas',
    (metadata) => {
      expect(formasDoMotorista(metadata)).toEqual(['CASH', 'PIX', 'CARD']);
    },
  );

  it('guarda so o que conhece, sem repetir', () => {
    expect(formasDoMotorista({ formasDePagamento: ['PIX', 'PIX', 'CHEQUE', 'CASH'] })).toEqual(['CASH', 'PIX']);
  });

  it('carteira (se um dia existir) nao depende do motorista', () => {
    expect(recebeEstaForma({ formasDePagamento: ['CASH'] }, 'WALLET')).toBe(true);
  });

  it('da o nome em portugues', () => {
    expect(['CASH', 'PIX', 'CREDIT_CARD', 'DEBIT_CARD'].map(nomeDaForma)).toEqual(['dinheiro', 'Pix', 'cartao', 'cartao']);
  });

  it.each([[[]], [['CHEQUE']], ['PIX'], [undefined]])('recusa a lista %j', (formasDePagamento) => {
    expect(formasDePagamentoSchema.safeParse({ formasDePagamento }).success).toBe(false);
  });

  it('aceita uma escolha valida', () => {
    expect(formasDePagamentoSchema.safeParse({ formasDePagamento: ['CARD'] }).success).toBe(true);
  });

  it('no cadastro e opcional e nao aceita lista vazia', () => {
    expect(driverOnboardingSchema.shape.formasDePagamento.safeParse(undefined).success).toBe(true);
    expect(driverOnboardingSchema.shape.formasDePagamento.safeParse([]).success).toBe(false);
  });

  it('a mudanca dos outros dados nao carrega as formas junto', () => {
    expect(updateDriverSchema.parse({ pixKey: 'x', formasDePagamento: ['PIX'] })).toEqual({ pixKey: 'x' });
  });
});
