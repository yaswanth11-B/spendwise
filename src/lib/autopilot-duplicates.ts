import { createHmac } from "node:crypto";
import { Prisma } from "@prisma/client";

export function normalizeMerchant(merchant: string) {
  return merchant
    .normalize("NFKC")
    .trim()
    .toLocaleLowerCase("en-US")
    .replace(/[^\p{L}\p{N}]+/gu, " ")
    .replace(/\s+/g, " ");
}

export function hashSourceReference(referenceId: string) {
  const secret = process.env.AUTH_SECRET ?? process.env.NEXTAUTH_SECRET;
  if (!secret) throw new Error("AUTH_SECRET must be configured for reference matching.");
  return createHmac("sha256", secret)
    .update(referenceId.trim().toUpperCase())
    .digest("hex");
}

export async function possibleFingerprintMatch(
  transactionClient: Prisma.TransactionClient,
  userId: string,
  candidate: {
    merchant: string;
    amount: number;
    type: "INCOME" | "EXPENSE";
    classification?: "PAYMENT" | "REFUND" | "REVERSAL";
    alertKind?: "TRANSACTION" | "REFUND" | "REVERSAL";
    sourceTransactionAt?: string;
    detectedAt: string;
    referenceId?: string;
  },
  excludeTransactionId?: string,
) {
  const classification = candidate.classification ??
    (candidate.alertKind === "REFUND"
      ? "REFUND"
      : candidate.alertKind === "REVERSAL"
        ? "REVERSAL"
        : "PAYMENT");
  const timestamp = new Date(candidate.sourceTransactionAt ?? candidate.detectedAt);
  const duplicateWindowMs = 5 * 60_000;
  const referenceWindowMs = 24 * 60 * 60_000;
  const windowStart = new Date(timestamp.getTime() - duplicateWindowMs);
  const windowEnd = new Date(timestamp.getTime() + duplicateWindowMs);
  const normalizedMerchant = normalizeMerchant(candidate.merchant);
  if (candidate.referenceId) {
    const referenceHash = hashSourceReference(candidate.referenceId);
    const referenced = await transactionClient.transaction.findMany({
      where: {
        userId,
        ...(excludeTransactionId ? { id: { not: excludeTransactionId } } : {}),
        sourceReferenceHash: referenceHash,
        amount: new Prisma.Decimal(String(candidate.amount)),
        type: candidate.type,
        classification,
        date: {
          gte: new Date(timestamp.getTime() - referenceWindowMs),
          lte: new Date(timestamp.getTime() + referenceWindowMs),
        },
      },
      select: { id: true },
      take: 11,
    });
    if (referenced.length > 0) {
      return {
        transactionIds: referenced.slice(0, 10).map(({ id }) => id),
        truncated: referenced.length > 10,
      };
    }
  }
  const matches = await transactionClient.transaction.findMany({
    where: {
      userId,
      ...(excludeTransactionId ? { id: { not: excludeTransactionId } } : {}),
      amount: new Prisma.Decimal(String(candidate.amount)),
      type: candidate.type,
      classification,
      date: { gte: windowStart, lte: windowEnd },
    },
    select: {
      id: true,
      merchant: true,
      amount: true,
      type: true,
      classification: true,
      sourceTransactionAt: true,
      date: true,
    },
    take: 101,
  });
  const matchingIds = matches.flatMap((existing) =>
    normalizeMerchant(existing.merchant) === normalizedMerchant &&
    Math.abs(
      (existing.sourceTransactionAt ?? existing.date).getTime() -
        timestamp.getTime(),
    ) <= duplicateWindowMs
      ? [existing.id]
      : [],
  );
  return {
    transactionIds: matchingIds.slice(0, 10),
    truncated: matchingIds.length > 10 || matches.length > 100,
  };
}
