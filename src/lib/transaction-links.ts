import { Prisma } from "@prisma/client";
import type { TransactionClassification, TransactionType } from "@prisma/client";

type LinkInput = {
  id?: string;
  amount: Prisma.Decimal.Value;
  type: TransactionType;
  classification: TransactionClassification;
  sourceAccountId?: string | null;
  destinationAccountId?: string | null;
  accountId?: string | null;
  transferPurpose?: "PERSONAL" | "BILL_SPLIT" | "SAVINGS" | "INVESTMENT" | "DEBT_PAYMENT" | "OTHER" | null;
  reversalOfId?: string | null;
  categoryId?: string | null;
};

export class TransactionLinkError extends Error {
  constructor(
    readonly kind: "account" | "original" | "amount",
  ) {
    super(kind);
  }
}

export async function validateTransactionLinks(
  transactionClient: Prisma.TransactionClient,
  userId: string,
  input: LinkInput,
) {
  if (input.accountId) {
    const account = await transactionClient.financialAccount.findFirst({
      where: { id: input.accountId, userId },
      select: { id: true },
    });
    if (!account) throw new TransactionLinkError("account");
  }

  if (input.classification === "TRANSFER") {
    const sourceAccountId = input.sourceAccountId;
    const destinationAccountId = input.destinationAccountId;
    if (!sourceAccountId || !destinationAccountId || sourceAccountId === destinationAccountId) {
      throw new TransactionLinkError("account");
    }
    const accounts = await transactionClient.financialAccount.findMany({
      where: {
        userId,
        id: { in: [sourceAccountId, destinationAccountId] },
      },
      select: { id: true },
    });
    if (accounts.length !== 2) throw new TransactionLinkError("account");
    return {};
  }

  if (input.classification !== "REFUND" && input.classification !== "REVERSAL") {
    if (input.id) {
      await transactionClient.$queryRaw`
        SELECT pg_advisory_xact_lock(
          hashtextextended(${`spendwise:adjustment:${userId}:${input.id}`}, 0)
        )
      `;
      const adjustments = await transactionClient.transaction.findMany({
        where: {
          userId,
          reversalOfId: input.id,
          reviewStatus: "CONFIRMED",
        },
        select: {
          amount: true,
          classification: true,
          type: true,
          categoryId: true,
          accountId: true,
        },
      });
      if (adjustments.length > 0) {
        if (
          input.classification !== "PAYMENT" ||
          adjustments.some((adjustment) =>
            (adjustment.classification === "REFUND" &&
              input.type !== "EXPENSE") ||
            (adjustment.classification === "REVERSAL" &&
              input.type !== adjustment.type) ||
            adjustment.categoryId !== (input.categoryId ?? null) ||
            (adjustment.accountId ?? null) !== (input.accountId ?? null)
          )
        ) {
          throw new TransactionLinkError("original");
        }
        const total = adjustments.reduce(
          (sum, adjustment) => sum.plus(adjustment.amount),
          new Prisma.Decimal(0),
        );
        if (total.greaterThan(input.amount)) {
          throw new TransactionLinkError("amount");
        }
      }
    }
    return {};
  }
  if (!input.reversalOfId) throw new TransactionLinkError("original");

  await transactionClient.$queryRaw`
    SELECT pg_advisory_xact_lock(
      hashtextextended(${`spendwise:adjustment:${userId}:${input.reversalOfId}`}, 0)
    )
  `;
  const original = await transactionClient.transaction.findFirst({
    where: {
      id: input.reversalOfId,
      userId,
      classification: "PAYMENT",
      reviewStatus: "CONFIRMED",
      ...(input.id ? { id: { not: input.id } } : {}),
    },
    select: { id: true, type: true, amount: true, categoryId: true, accountId: true },
  });
  if (
    !original ||
    (input.classification === "REFUND" &&
      (original.type !== "EXPENSE" || input.type !== "INCOME")) ||
    (input.classification === "REVERSAL" && input.type !== original.type)
  ) {
    throw new TransactionLinkError("original");
  }
  if (input.accountId && input.accountId !== original.accountId) {
    throw new TransactionLinkError("account");
  }

  const existingAdjustments = await transactionClient.transaction.findMany({
    where: {
      userId,
      reversalOfId: original.id,
      reviewStatus: "CONFIRMED",
      ...(input.id ? { id: { not: input.id } } : {}),
    },
    select: { amount: true, classification: true },
  });
  const hasReversal = existingAdjustments.some(
    (adjustment) => adjustment.classification === "REVERSAL",
  );
  const adjustmentTotal = existingAdjustments.reduce(
    (sum, adjustment) => sum.plus(adjustment.amount),
    new Prisma.Decimal(0),
  ).plus(input.amount);
  if (
    hasReversal ||
    adjustmentTotal.greaterThan(original.amount) ||
    (input.classification === "REVERSAL" &&
      !adjustmentTotal.equals(original.amount))
  ) {
    throw new TransactionLinkError("amount");
  }
  return {
    categoryId: original.categoryId ?? undefined,
    accountId: original.accountId,
  };
}
