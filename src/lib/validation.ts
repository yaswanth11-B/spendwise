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
  sourceKind: z.enum(["SMS", "NOTIFICATION", "STATEMENT_IMPORT", "MANUAL"]),
  sourceEventId: z.string().min(1).max(120).regex(/^[A-Za-z0-9._:-]+$/).optional(),
  merchant: z.string().trim().min(1).max(120),
  amount: moneyAmountSchema,
  currency: z.literal("INR"),
  type: z.enum(["INCOME", "EXPENSE"]),
  classification: z.enum(["PAYMENT", "REFUND", "REVERSAL"]).optional(),
  sourceTransactionAt: autopilotTimestampSchema.optional(),
  detectedAt: autopilotTimestampSchema,
  locationConsent: z.boolean(),
  latitude: z.number().finite().min(-90).max(90).nullable().optional(),
  longitude: z.number().finite().min(-180).max(180).nullable().optional(),
  confidence: z.enum(["HIGH", "MEDIUM"]).optional(),
  confidenceReason: z.enum([
    "complete_parse_unique_reference",
    "possible_duplicate_requires_review",
    "plausible_transaction_incomplete",
    "missing_transaction_reference",
    "missing_transaction_timestamp",
    "missing_transaction_reference_and_timestamp",
    "automatic_confirmation_disabled",
    "refund_or_reversal_requires_accounting_review",
  ]).optional(),
  referenceId: z.string().regex(/^[A-Za-z0-9-]{6,32}$/).optional(),
  alertKind: z.enum(["TRANSACTION", "REFUND", "REVERSAL"]).optional(),
  suggestedCategory: z.enum([
    "Food & Dining",
    "Transport",
    "Shopping",
    "Bills & Utilities",
    "Entertainment",
    "Health",
    "Income",
    "Other",
  ]).optional(),
}).strict().superRefine((candidate, context) => {
  const classification = candidate.classification ??
    (candidate.alertKind === "REFUND"
      ? "REFUND"
      : candidate.alertKind === "REVERSAL"
        ? "REVERSAL"
        : "PAYMENT");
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
  if (candidate.confidence === "HIGH" &&
      (candidate.confidenceReason !== "complete_parse_unique_reference" ||
        !candidate.referenceId ||
        !candidate.sourceTransactionAt ||
        classification !== "PAYMENT" ||
        !["SMS", "NOTIFICATION"].includes(candidate.sourceKind) ||
        !candidate.sourceEventId)) {
    context.addIssue({
      code: "custom",
      message: "High-confidence candidates require a trusted source, reference, and transaction timestamp",
      path: ["confidence"],
    });
  }
});

export const autopilotSyncSchema = z.object({
  candidates: z.array(autopilotCandidateSchema).min(1).max(25),
}).strict();

export const smartConfirmSchema = z.discriminatedUnion("action", [
  z.object({
    action: z.literal("confirm"),
    idempotencyKey: z.string().regex(/^[A-Za-z0-9._:-]{8,128}$/).optional(),
  }).strict(),
  z.object({
    action: z.literal("reject"),
    idempotencyKey: z.string().regex(/^[A-Za-z0-9._:-]{8,128}$/).optional(),
    reason: z.string().trim().min(1).max(240).optional(),
  }).strict(),
  z.object({
    action: z.literal("review_later"),
    idempotencyKey: z.string().regex(/^[A-Za-z0-9._:-]{8,128}$/).optional(),
  }).strict(),
  z.object({
    action: z.literal("correct"),
    idempotencyKey: z.string().regex(/^[A-Za-z0-9._:-]{8,128}$/).optional(),
    merchant: z.string().trim().min(1).max(120),
    amount: moneyAmountSchema,
    currency: z.literal("INR"),
    type: z.enum(["INCOME", "EXPENSE"]),
    classification: z.enum(["PAYMENT", "REFUND", "REVERSAL"]).optional(),
    reversalOfId: z.string().cuid().optional(),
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

const financialAccountFieldsSchema = z.object({
  name: z.string().trim().min(1).max(80),
  accountType: z.enum(["CASH", "CHECKING", "SAVINGS", "CREDIT", "INVESTMENT", "OTHER"]),
  openingBalance: z.number().finite().min(-9999999999.99).max(9999999999.99)
    .refine((value) => Math.abs(value * 100 - Math.round(value * 100)) < 1e-7)
    .nullable().optional(),
  openingBalanceDate: z.iso.datetime({ offset: true }).nullable().optional(),
}).strict();

function validateOpeningBalancePair(
  value: { openingBalance?: number | null; openingBalanceDate?: string | null },
  context: z.RefinementCtx,
) {
  const hasBalance = value.openingBalance !== undefined && value.openingBalance !== null;
  const hasDate = value.openingBalanceDate !== undefined && value.openingBalanceDate !== null;
  if (hasBalance !== hasDate) {
    context.addIssue({
      code: "custom",
      message: "Opening balance and its as-of date must be provided together",
      path: [hasBalance ? "openingBalanceDate" : "openingBalance"],
    });
  }
}

export const financialAccountCreateSchema = financialAccountFieldsSchema
  .superRefine(validateOpeningBalancePair);

export const financialAccountUpdateSchema = financialAccountFieldsSchema.partial()
  .strict()
  .refine((value) => Object.keys(value).length > 0, "At least one field is required")
  .superRefine((value, context) => {
    const hasBalanceField = Object.hasOwn(value, "openingBalance");
    const hasDateField = Object.hasOwn(value, "openingBalanceDate");
    if (hasBalanceField !== hasDateField) {
      context.addIssue({
        code: "custom",
        message: "Opening balance and its as-of date must be updated together",
        path: [hasBalanceField ? "openingBalanceDate" : "openingBalance"],
      });
    }
    validateOpeningBalancePair(value, context);
  });

export const dateOnlySchema = z.string().regex(/^\d{4}-\d{2}-\d{2}$/).refine((value) => {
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

const transactionBaseSchema = z.object({
  merchant: z.string().trim().min(1).max(120),
  description: z.string().trim().max(500).optional(),
  amount: moneyAmountSchema,
  type: z.enum(["INCOME", "EXPENSE"]).default("EXPENSE"),
  classification: z.enum(["PAYMENT", "REFUND", "REVERSAL", "TRANSFER"]).default("PAYMENT"),
  date: z.iso.datetime().optional(),
  categoryId: z.string().cuid().optional(),
  sourceAccountId: z.string().cuid().nullable().optional(),
  destinationAccountId: z.string().cuid().nullable().optional(),
  transferPurpose: z.enum([
    "PERSONAL",
    "BILL_SPLIT",
    "SAVINGS",
    "INVESTMENT",
    "DEBT_PAYMENT",
    "OTHER",
  ]).nullable().optional(),
  reversalOfId: z.string().cuid().nullable().optional(),
  accountId: z.string().cuid().nullable().optional(),
  transactionKind: z.enum([
    "PERSON_TO_PERSON", "MERCHANT_POS", "ONLINE_PAYMENT", "ATM_WITHDRAWAL",
    "CASH_DEPOSIT", "BANK_CHARGE", "INTEREST", "BILL_PAYMENT",
    "SUBSCRIPTION", "INVESTMENT", "OTHER",
  ]).nullable().optional(),
  currency: z.literal("INR").nullable().optional(),
  sourceReferenceHash: z.string().regex(/^[a-fA-F0-9]{64}$/).optional(),
}).strict();

function validateTransactionClassification(
  transaction: {
    classification?: "PAYMENT" | "REFUND" | "REVERSAL" | "TRANSFER";
    sourceAccountId?: string | null;
    destinationAccountId?: string | null;
    transferPurpose?: "PERSONAL" | "BILL_SPLIT" | "SAVINGS" | "INVESTMENT" | "DEBT_PAYMENT" | "OTHER" | null;
    categoryId?: string | null;
    reversalOfId?: string | null;
    accountId?: string | null;
  },
  context: z.RefinementCtx,
) {
  const classification = transaction.classification ?? "PAYMENT";
  if (classification === "TRANSFER") {
    if (transaction.accountId) {
      context.addIssue({
        code: "custom",
        message: "Transfers use source and destination accounts, not a single account",
        path: ["accountId"],
      });
    }
    if (!transaction.sourceAccountId || !transaction.destinationAccountId) {
      context.addIssue({
        code: "custom",
        message: "Transfers require source and destination accounts",
        path: ["sourceAccountId"],
      });
    } else if (transaction.sourceAccountId === transaction.destinationAccountId) {
      context.addIssue({
        code: "custom",
        message: "Transfer accounts must be different",
        path: ["destinationAccountId"],
      });
    }
    if (!transaction.transferPurpose) {
      context.addIssue({
        code: "custom",
        message: "Transfers require a purpose",
        path: ["transferPurpose"],
      });
    }
    if (transaction.categoryId || transaction.reversalOfId) {
      context.addIssue({
        code: "custom",
        message: "Transfers cannot have an expense category or reversal link",
        path: ["classification"],
      });
    }
  } else {
    if (transaction.sourceAccountId || transaction.destinationAccountId ||
        transaction.transferPurpose) {
      context.addIssue({
        code: "custom",
        message: "Account endpoints and purpose are only valid for transfers",
        path: ["classification"],
      });
    }
    if ((classification === "REVERSAL" || classification === "REFUND") &&
        !transaction.reversalOfId) {
      context.addIssue({
        code: "custom",
        message: "Refunds and reversals must identify the original transaction",
        path: ["reversalOfId"],
      });
    }
    if (classification !== "REVERSAL" && classification !== "REFUND" &&
        transaction.reversalOfId) {
      context.addIssue({
        code: "custom",
        message: "Only refunds and reversals may identify an original transaction",
        path: ["reversalOfId"],
      });
    }
  }
}

export const transactionCreateSchema = transactionBaseSchema.superRefine(
  validateTransactionClassification,
);

export const transactionUpdateSchema = transactionBaseSchema
  .omit({ sourceReferenceHash: true, type: true, classification: true })
  .extend({
    type: z.enum(["INCOME", "EXPENSE"]).optional(),
    classification: z.enum(["PAYMENT", "REFUND", "REVERSAL", "TRANSFER"]).optional(),
  })
  .partial()
  .extend({ categoryId: z.union([z.string().cuid(), z.null()]).optional() })
  .strict()
  .refine((value) => Object.keys(value).length > 0, "At least one field is required")
  .superRefine(validateTransactionClassification);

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
  classification: z.enum(["PAYMENT", "REFUND", "REVERSAL", "TRANSFER"]).optional(),
}).strict();

export const mobileTransactionQuerySchema = z.object({
  limit: z.coerce.number().int().min(1).max(100).default(50),
  cursor: z.string().cuid().optional(),
  categoryId: z.string().cuid().optional(),
  type: z.enum(["INCOME", "EXPENSE"]).optional(),
  classification: z.enum(["PAYMENT", "REFUND", "REVERSAL", "TRANSFER"]).optional(),
  reviewStatus: z.enum(["CONFIRMED", "NEEDS_REVIEW", "REJECTED"]).optional(),
  search: z.string().trim().min(1).max(80).optional(),
  from: dateOnlySchema.optional(),
  to: dateOnlySchema.optional(),
}).strict().refine(
  (value) => !value.from || !value.to || value.from <= value.to,
  { message: "from must be on or before to", path: ["from"] },
);

export const resourceIdSchema = z.string().cuid();
