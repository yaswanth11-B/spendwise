import { NextResponse } from "next/server";
import { authenticatedUserId, isSameOrigin, privateJson } from "@/lib/api-auth";
import { prisma } from "@/lib/prisma";
import {
  transactionCreateSchema,
  transactionQuerySchema,
} from "@/lib/validation";
import {
  TransactionLinkError,
  validateTransactionLinks,
} from "@/lib/transaction-links";

export async function GET(request: Request) {
  const userId = await authenticatedUserId();
  if (!userId) return NextResponse.json({ error: "Unauthorized" }, { status: 401 });

  const url = new URL(request.url);
  const parsedQuery = transactionQuerySchema.safeParse(
    Object.fromEntries(url.searchParams.entries()),
  );
  if (!parsedQuery.success) {
    return NextResponse.json(
      { error: "Invalid query parameters", issues: parsedQuery.error.flatten().fieldErrors },
      { status: 400 },
    );
  }

  const transactions = await prisma.transaction.findMany({
    where: {
      userId,
      ...(parsedQuery.data.categoryId ? { categoryId: parsedQuery.data.categoryId } : {}),
      ...(parsedQuery.data.type ? { type: parsedQuery.data.type } : {}),
      ...(parsedQuery.data.classification
        ? { classification: parsedQuery.data.classification }
        : {}),
    },
    include: { category: true },
    orderBy: { date: "desc" },
    take: parsedQuery.data.limit,
  });
  return privateJson({
    transactions: transactions.map((transaction) => ({
      ...transaction,
      amount: Number(transaction.amount),
    })),
  });
}

export async function POST(request: Request) {
  const userId = await authenticatedUserId();
  if (!userId) return NextResponse.json({ error: "Unauthorized" }, { status: 401 });
  if (!isSameOrigin(request)) {
    return NextResponse.json({ error: "Invalid request origin" }, { status: 403 });
  }

  let body: unknown;
  try {
    body = await request.json();
  } catch (error) {
    if (error instanceof SyntaxError) {
      return NextResponse.json({ error: "Invalid request body" }, { status: 400 });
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
    if (!category) return NextResponse.json({ error: "Category not found" }, { status: 404 });
  }

  let transaction;
  try {
    transaction = await prisma.$transaction(async (transactionClient) => {
      const links = await validateTransactionLinks(
        transactionClient,
        userId,
        parsed.data,
      );
      return transactionClient.transaction.create({
        data: {
          ...parsed.data,
          ...links,
          userId,
          date: parsed.data.date ? new Date(parsed.data.date) : undefined,
        },
        include: { category: true },
      });
    });
  } catch (error) {
    if (error instanceof TransactionLinkError) {
      const status = error.kind === "amount" ? 400 : 404;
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
