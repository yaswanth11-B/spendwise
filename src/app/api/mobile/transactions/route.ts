import { privateJson } from "@/lib/api-auth";
import { authenticatedMobileUserId } from "@/lib/mobile-auth";
import { prisma } from "@/lib/prisma";
import {
  mobileTransactionQuerySchema,
  transactionCreateSchema,
} from "@/lib/validation";
import {
  TransactionLinkError,
  validateTransactionLinks,
} from "@/lib/transaction-links";

class DuplicateTransactionError extends Error {}

export async function GET(request: Request) {
  const userId = await authenticatedMobileUserId(request);
  if (!userId) return privateJson({ error: "Unauthorized" }, { status: 401 });

  const parsed = mobileTransactionQuerySchema.safeParse(
    Object.fromEntries(new URL(request.url).searchParams.entries()),
  );
  if (!parsed.success) {
    return privateJson({ error: "Invalid transaction filters" }, { status: 400 });
  }

  if (parsed.data.cursor) {
    const cursor = await prisma.transaction.findFirst({
      where: { id: parsed.data.cursor, userId },
      select: { id: true },
    });
    if (!cursor) return privateJson({ error: "Transaction cursor not found" }, { status: 404 });
  }

  const transactions = await prisma.transaction.findMany({
    where: {
      userId,
      ...(parsed.data.categoryId ? { categoryId: parsed.data.categoryId } : {}),
      ...(parsed.data.reviewStatus ? { reviewStatus: parsed.data.reviewStatus } : {}),
      ...(parsed.data.type ? { type: parsed.data.type } : {}),
      ...(parsed.data.classification
        ? { classification: parsed.data.classification }
        : {}),
      ...(parsed.data.search
        ? { merchant: { contains: parsed.data.search, mode: "insensitive" } }
        : {}),
      ...(parsed.data.from || parsed.data.to
        ? {
            date: {
              ...(parsed.data.from
                ? { gte: new Date(`${parsed.data.from}T00:00:00.000Z`) }
                : {}),
              ...(parsed.data.to
                ? {
                    lt: new Date(
                      new Date(`${parsed.data.to}T00:00:00.000Z`).getTime() +
                        24 * 60 * 60 * 1000,
                    ),
                  }
                : {}),
            },
          }
        : {}),
    },
    select: {
      id: true,
      merchant: true,
      amount: true,
      type: true,
      classification: true,
      transactionKind: true,
      currency: true,
      date: true,
      reviewStatus: true,
      sourceKind: true,
      sourceAccountId: true,
      destinationAccountId: true,
      accountId: true,
      transferPurpose: true,
      reversalOfId: true,
      sourceReferenceHash: true,
      manualOverrideAt: true,
      manualOverrideFields: true,
      category: { select: { id: true, name: true, color: true } },
    },
    orderBy: [{ date: "desc" }, { id: "desc" }],
    take: parsed.data.limit,
    ...(parsed.data.cursor ? { skip: 1, cursor: { id: parsed.data.cursor } } : {}),
  });

  return privateJson({
    transactions: transactions.map(serializeTransaction),
    nextCursor: transactions.length === parsed.data.limit
      ? transactions[transactions.length - 1]?.id ?? null
      : null,
  });
}

function serializeTransaction<T extends {
  amount: { toString(): string };
  date: Date;
  manualOverrideAt: Date | null;
}>(transaction: T) {
  return {
    ...transaction,
    amount: Number(transaction.amount.toString()),
    date: transaction.date.toISOString(),
    manualOverrideAt: transaction.manualOverrideAt?.toISOString() ?? null,
  };
}

export async function POST(request: Request) {
  const userId = await authenticatedMobileUserId(request);
  if (!userId) return privateJson({ error: "Unauthorized" }, { status: 401 });

  let body: unknown;
  try {
    body = await request.json();
  } catch (error) {
    if (error instanceof SyntaxError) {
      return privateJson({ error: "Invalid request body" }, { status: 400 });
    }
    throw error;
  }
  const parsed = transactionCreateSchema.safeParse(body);
  if (!parsed.success) {
    return privateJson(
      { error: "Invalid transaction", issues: parsed.error.flatten().fieldErrors },
      { status: 400 },
    );
  }

  if (parsed.data.categoryId) {
    const category = await prisma.category.findFirst({
      where: { id: parsed.data.categoryId, userId },
      select: { id: true },
    });
    if (!category) return privateJson({ error: "Category not found" }, { status: 404 });
  }

  let transaction;
  try {
    transaction = await prisma.$transaction(async (transactionClient) => {
      const links = await validateTransactionLinks(
        transactionClient,
        userId,
        parsed.data,
      );
      const sourceReferenceHash = parsed.data.sourceReferenceHash?.toLowerCase();
      if (sourceReferenceHash) {
        await transactionClient.$queryRaw`
          SELECT pg_advisory_xact_lock(
            hashtextextended(${`spendwise:source:${userId}:${sourceReferenceHash}`}, 0)
          )
        `;
        const duplicate = await transactionClient.transaction.findFirst({
          where: { userId, sourceReferenceHash },
          select: { id: true },
        });
        if (duplicate) throw new DuplicateTransactionError();
      }
      return transactionClient.transaction.create({
        data: {
          ...parsed.data,
          sourceReferenceHash,
          sourceKind: "MANUAL",
          manualOverrideFields: [],
          ...links,
          userId,
          date: parsed.data.date ? new Date(parsed.data.date) : undefined,
        },
        include: { category: true },
      });
    });
  } catch (error) {
    if (error instanceof DuplicateTransactionError) {
      return privateJson({ error: "This source event was already recorded" }, { status: 409 });
    }
    if (error instanceof TransactionLinkError) {
      const status = error.kind === "account" || error.kind === "original" ? 404 : 400;
      return privateJson(
        { error: error.kind === "amount"
          ? "Adjustment exceeds the original transaction amount"
          : error.kind === "account"
            ? "Financial account not found"
            : "Original transaction not found or incompatible" },
        { status },
      );
    }
    throw error;
  }
  return privateJson(
    { transaction: { ...transaction, amount: Number(transaction.amount) } },
    { status: 201 },
  );
}
