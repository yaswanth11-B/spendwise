import { z } from "zod";

export const registerSchema = z.object({
  name: z.string().trim().min(2).max(80),
  email: z.email().trim().toLowerCase().max(254),
  password: z
    .string()
    .min(12)
    .max(128)
    .regex(/[a-z]/, "Include a lowercase letter")
    .regex(/[A-Z]/, "Include an uppercase letter")
    .regex(/[0-9]/, "Include a number"),
}).strict();

export const loginSchema = z.object({
  email: z.email().trim().toLowerCase().max(254),
  password: z.string().min(1).max(128),
});

export const mobileLoginSchema = loginSchema.strict();

export const mobileRefreshSchema = z.object({
  refreshToken: z.string().regex(/^[A-Za-z0-9_-]{43}$/),
}).strict();

export const categoryCreateSchema = z.object({
  name: z.string().trim().min(1).max(60),
  color: z.string().regex(/^#[\da-fA-F]{6}$/).optional(),
}).strict();

export const categoryUpdateSchema = categoryCreateSchema.partial().refine(
  (value) => Object.keys(value).length > 0,
  "At least one field is required",
);

const moneyAmountSchema = z.number()
  .finite()
  .positive()
  .max(9999999999.99)
  .refine((value) => Math.abs(value * 100 - Math.round(value * 100)) < 1e-7, {
    error: "Use no more than two decimal places",
  });

const dateOnlySchema = z.string().regex(/^\d{4}-\d{2}-\d{2}$/).refine((value) => {
  const date = new Date(`${value}T00:00:00.000Z`);
  return Number.isFinite(date.getTime()) && date.toISOString().slice(0, 10) === value;
}, "Use a valid YYYY-MM-DD date");

export const importCommitSchema = z.object({
  batchId: z.string().cuid(),
}).strict();

export const recurringExpenseCreateSchema = z.object({
  description: z.string().trim().min(1).max(120),
  amount: moneyAmountSchema,
  categoryId: z.string().cuid(),
  frequency: z.enum(["WEEKLY", "MONTHLY", "YEARLY"]),
  startDate: dateOnlySchema,
  nextDueDate: dateOnlySchema,
  endDate: dateOnlySchema.optional(),
}).strict().refine((value) =>
  value.startDate <= value.nextDueDate &&
  (!value.endDate || value.nextDueDate <= value.endDate),
"Dates must be ordered start, next due, then optional end");

export const recurringExpenseUpdateSchema = z.object({
  description: z.string().trim().min(1).max(120).optional(),
  amount: moneyAmountSchema.optional(),
  categoryId: z.string().cuid().optional(),
  frequency: z.enum(["WEEKLY", "MONTHLY", "YEARLY"]).optional(),
  startDate: dateOnlySchema.optional(),
  nextDueDate: dateOnlySchema.optional(),
  endDate: dateOnlySchema.nullable().optional(),
  isActive: z.boolean().optional(),
}).strict().refine((value) => Object.keys(value).length > 0, "At least one field is required");

export const transactionCreateSchema = z.object({
  merchant: z.string().trim().min(1).max(120),
  description: z.string().trim().max(500).optional(),
  amount: moneyAmountSchema,
  type: z.enum(["INCOME", "EXPENSE"]).default("EXPENSE"),
  date: z.iso.datetime().optional(),
  categoryId: z.string().cuid().optional(),
}).strict();

export const transactionUpdateSchema = transactionCreateSchema
  .partial()
  .extend({ categoryId: z.union([z.string().cuid(), z.null()]).optional() })
  .refine((value) => Object.keys(value).length > 0, "At least one field is required");

export const budgetUpsertSchema = z.object({
  categoryId: z.string().cuid(),
  month: z.string().regex(/^\d{4}-(0[1-9]|1[0-2])$/, "Use YYYY-MM format"),
  limit: moneyAmountSchema,
}).strict();

export const analyticsQuerySchema = z.object({
  month: z.string().regex(/^\d{4}-(0[1-9]|1[0-2])$/, "Use YYYY-MM format"),
}).strict();

export const transactionQuerySchema = z.object({
  limit: z.coerce.number().int().min(1).max(100).default(50),
  categoryId: z.string().cuid().optional(),
  type: z.enum(["INCOME", "EXPENSE"]).optional(),
}).strict();

export const resourceIdSchema = z.string().cuid();
