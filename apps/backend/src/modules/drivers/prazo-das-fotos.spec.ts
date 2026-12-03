import { reviewDriverSchema } from '@ride/shared';
import {
  avisoDeAtraso,
  FOTOS_DO_APLICATIVO,
  fotosQueFaltam,
  novoPrazo,
  prazoDoRegistro,
  resumoDasFotos,
  situacaoDasFotos,
} from './prazo-das-fotos';

const foto = (type: string, status = 'PENDING', enviada = true) => ({ type, status, uploadedAt: enviada ? new Date() : null });
const todas = (status = 'PENDING') => FOTOS_DO_APLICATIVO.map((t) => foto(t, status));
const AGORA = new Date('2026-12-10T12:00:00Z');

function banco(registros: Array<{ entityId: string; prazo?: string }>, fotos: Array<ReturnType<typeof foto> & { driverId: string }> = []) {
  return {
    auditLog: { findMany: jest.fn(async () => registros.map((r) => ({ entityId: r.entityId, after: { prazoDasFotos: r.prazo } }))) },
    driverDocument: { findMany: jest.fn(async () => fotos) },
  };
}

describe('Prazo das fotos do motorista', () => {
  it('sem nenhuma foto, faltam todas as que o app pede', () => {
    expect(fotosQueFaltam([])).toEqual([...FOTOS_DO_APLICATIVO]);
  });

  it('enviada e esperando a Central ja conta; sem terminar o envio nao conta', () => {
    expect(fotosQueFaltam(todas())).toEqual([]);
    expect(fotosQueFaltam([...todas().slice(1), foto('PROFILE_PHOTO', 'PENDING', false)])).toEqual(['PROFILE_PHOTO']);
  });

  it('recusada volta a faltar, a nao ser que ja exista uma aprovada', () => {
    const resto = todas().slice(1);
    expect(fotosQueFaltam([foto('PROFILE_PHOTO', 'REJECTED'), ...resto])).toEqual(['PROFILE_PHOTO']);
    expect(fotosQueFaltam([foto('PROFILE_PHOTO', 'REJECTED'), foto('PROFILE_PHOTO', 'APPROVED'), ...resto])).toEqual([]);
  });

  it.each([null, {}, { prazoDasFotos: 5 }, { prazoDasFotos: 'ontem' }])('registro sem prazo valido (%j)', (after) => {
    expect(prazoDoRegistro(after)).toBeNull();
  });

  it('o prazo padrao e de 7 dias', () => {
    expect(novoPrazo(undefined, AGORA).toISOString()).toBe('2026-12-17T12:00:00.000Z');
  });

  it('atrasado so quando o prazo passou e ainda falta foto', async () => {
    const r = await situacaoDasFotos(
      banco(
        [
          { entityId: 'vencido', prazo: '2026-12-01T00:00:00Z' },
          { entityId: 'noPrazo', prazo: '2026-12-20T00:00:00Z' },
          { entityId: 'enviou', prazo: '2026-12-01T00:00:00Z' },
        ],
        todas().map((f) => ({ ...f, driverId: 'enviou' })),
      ),
      ['vencido', 'noPrazo', 'enviou'],
      AGORA,
    );
    expect([r.get('vencido')?.atrasado, r.get('noPrazo')?.atrasado, r.get('enviou')?.atrasado]).toEqual([true, false, false]);
  });

  it('vale a aprovacao mais recente; aprovado antes da regra nao tem prazo', async () => {
    const r = await situacaoDasFotos(
      banco([{ entityId: 'a' }, { entityId: 'a', prazo: '2020-01-01T00:00:00Z' }]),
      ['a'],
      AGORA,
    );
    expect(r.size).toBe(0);
    expect(resumoDasFotos(r.get('a'))).toEqual({ prazoDasFotos: null, fotosQueFaltam: [], fotosAtrasadas: false });
  });

  it('sem motoristas nao consulta nada', async () => {
    const db = banco([]);
    expect((await situacaoDasFotos(db, [])).size).toBe(0);
    expect(db.auditLog.findMany).not.toHaveBeenCalled();
  });

  it('o aviso diz a data e o que enviar', () => {
    const texto = avisoDeAtraso({ prazo: new Date('2026-12-05T15:00:00Z'), faltam: ['CNH_FRONT', 'CRLV'], atrasado: true });
    expect(texto).toContain('05/12/2026');
    expect(texto).toContain('CNH, CRLV');
  });

  it.each([0, 61, 2.5, '7'])('a Central nao pode dar prazo %j', (prazoDiasFotos) => {
    expect(reviewDriverSchema.safeParse({ status: 'APPROVED', prazoDiasFotos }).success).toBe(false);
  });
});
