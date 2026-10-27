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

const moneyAmountSchema = z.number()
  .finite()
  .positive()
  .max(9999999999.99)
  .refine((value) => Math.abs(value * 100 - Math.round(value * 100)) < 1e-7, {
    error: "Use no more than two decimal places",
  });

const autopilotTimestampSchema = z.iso.datetime({ offset: true });

const autopilotCandidateSchema = z.object({
  candidateId: z.string().min(1).max(100).regex(/^[A-Za-z0-9._:-]+$/),
  sourceKind: z.enum(["SMS", "NOTIFICATION", "STATEMENT_IMPORT"]),
  sourceEventId: z.string().min(1).max(120).regex(/^[A-Za-z0-9._:-]+$/).optional(),
  merchant: z.string().trim().min(1).max(120),
  amount: moneyAmountSchema,
  currency: z.literal("INR"),
  type: z.enum(["INCOME", "EXPENSE"]),
  sourceTransactionAt: autopilotTimestampSchema.optional(),
  detectedAt: autopilotTimestampSchema,
  locationConsent: z.boolean(),
  latitude: z.number().finite().min(-90).max(90).nullable().optional(),
  longitude: z.number().finite().min(-180).max(180).nullable().optional(),
}).strict().superRefine((candidate, context) => {
  const hasLatitude = typeof candidate.latitude === "number";
  const hasLongitude = typeof candidate.longitude === "number";
  if (hasLatitude !== hasLongitude) {
    context.addIssue({
      code: "custom",
      message: "Coordinates must be supplied together",
      path: [hasLatitude ? "longitude" : "latitude"],
    });
  }
  if ((hasLatitude || hasLongitude) && !candidate.locationConsent) {
    context.addIssue({
      code: "custom",
      message: "Location consent is required",
      path: ["locationConsent"],
    });
  }
});

export const autopilotSyncSchema = z.object({
  candidates: z.array(autopilotCandidateSchema).min(1).max(25),
}).strict();

export const smartConfirmSchema = z.discriminatedUnion("action", [
  z.object({ action: z.literal("confirm") }).strict(),
  z.object({ action: z.literal("review_later") }).strict(),
  z.object({
    action: z.literal("correct"),
    merchant: z.string().trim().min(1).max(120),
    amount: moneyAmountSchema,
    currency: z.literal("INR"),
    type: z.enum(["INCOME", "EXPENSE"]),
    categoryId: z.union([z.string().cuid(), z.null()]).optional(),
    sourceTransactionAt: autopilotTimestampSchema.optional(),
  }).strict(),
]);

export const categoryCreateSchema = z.object({
  name: z.string().trim().min(1).max(60),
  color: z.string().regex(/^#[\da-fA-F]{6}$/).optional(),
}).strict();

export const categoryUpdateSchema = categoryCreateSchema.partial().refine(
  (value) => Object.keys(value).length > 0,
  "At least one field is required",
);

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
