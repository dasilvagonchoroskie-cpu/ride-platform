import { z } from 'zod';
import { cpfSchema, emailSchema, nameSchema, phoneSchema, uuidSchema } from './common.schema';

/** O que o motorista recebe. CARD = credito ou debito na maquininha dele. */
export const FORMAS_DO_MOTORISTA = ['CASH', 'PIX', 'CARD'] as const;
export type FormaDoMotorista = (typeof FORMAS_DO_MOTORISTA)[number];

const listaDeFormas = z.array(z.enum(FORMAS_DO_MOTORISTA)).min(1, 'Marque pelo menos uma forma de pagamento.').max(3);

export const formasDePagamentoSchema = z.object({ formasDePagamento: listaDeFormas });

export const driverOnboardingSchema = z.object({
  /** Nome completo (a conta nasce como "Motorista 1234"). */
  name: nameSchema.optional(),
  email: emailSchema.optional(),
  /** So para quem entrou pelo e-mail e ainda nao tem telefone. */
  phone: phoneSchema.optional(),
  cpf: cpfSchema,
  birthDate: z.coerce.date().refine((date) => date < new Date(), 'Data de nascimento invalida.'),
  cnhNumber: z
    .string()
    .trim()
    .transform((value) => value.replace(/\D+/g, ''))
    .refine((value) => value.length === 11, 'Numero da CNH deve ter 11 digitos.'),
  cnhCategory: z.enum(['A', 'B', 'AB', 'C', 'D', 'E', 'AC', 'AD', 'AE']),
  cnhExpiresAt: z.coerce.date().refine((date) => date > new Date(), 'CNH vencida ou a vencer.'),
  pixKey: z.string().trim().max(200).optional(),
  /** Cidade onde vai trabalhar (codigo da praca, de /app/config). */
  praca: z.string().trim().max(40).optional(),
  /** Sem marcar nada, o motorista recebe todas. */
  formasDePagamento: listaDeFormas.optional(),
});

export const updateDriverSchema = driverOnboardingSchema.omit({ formasDePagamento: true }).partial().extend({
  pixKey: z.string().trim().max(200).optional(),
});

export const setOnlineStatusSchema = z.object({
  isOnline: z.boolean(),
});

export const updateDriverLocationSchema = z.object({
  latitude: z.number().min(-90).max(90),
  longitude: z.number().min(-180).max(180),
  heading: z.number().min(0).max(360).optional(),
  speed: z.number().min(0).max(300).optional(),
  accuracy: z.number().min(0).max(1000).optional(),
});

export const reviewDriverSchema = z
  .object({
    status: z.enum(['APPROVED', 'REJECTED', 'SUSPENDED', 'BLOCKED']),
    reason: z.string().trim().min(3).max(500).optional(),
    /**
     * Aprovacao com conferencia PRESENCIAL dos documentos, enquanto o envio
     * de fotos pelo aplicativo nao existe. Exige descrever o que foi
     * conferido — fica gravado na auditoria.
     */
    presentialCheck: z.boolean().optional(),
    /** Aprovado sem as fotos: em quantos dias precisa enviar pelo app. */
    prazoDiasFotos: z.number().int().min(1).max(60).optional(),
  })
  .refine((v) => !v.presentialCheck || (v.reason?.length ?? 0) >= 10, {
    message: 'Descreva o que foi conferido pessoalmente.',
    path: ['reason'],
  });

export const listDriversSchema = z.object({
  status: z.enum(['PENDING', 'APPROVED', 'REJECTED', 'SUSPENDED', 'BLOCKED']).optional(),
  isOnline: z
    .enum(['true', 'false'])
    .optional()
    .transform((value) => (value === undefined ? undefined : value === 'true')),
});

export const driverIdParamSchema = z.object({ id: uuidSchema });

export type DriverOnboardingInput = z.infer<typeof driverOnboardingSchema>;
export type UpdateDriverInput = z.infer<typeof updateDriverSchema>;
export type SetOnlineStatusInput = z.infer<typeof setOnlineStatusSchema>;
export type UpdateDriverLocationInput = z.infer<typeof updateDriverLocationSchema>;
export type ReviewDriverInput = z.infer<typeof reviewDriverSchema>;
