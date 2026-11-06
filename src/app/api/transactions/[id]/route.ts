import { NextResponse } from "next/server";
import { authenticatedUserId, isSameOrigin, privateJson } from "@/lib/api-auth";
import { prisma } from "@/lib/prisma";
import { resourceIdSchema, transactionUpdateSchema } from "@/lib/validation";
import {
  TransactionLinkError,
  validateTransactionLinks,
} from "@/lib/transaction-links";

type RouteContext = { params: Promise<{ id: string }> };

export async function GET(_request: Request, context: RouteContext) {
  const userId = await authenticatedUserId();
  if (!userId) return NextResponse.json({ error: "Unauthorized" }, { status: 401 });

  const { id } = await context.params;
  if (!resourceIdSchema.safeParse(id).success) {
    return NextResponse.json({ error: "Transaction not found" }, { status: 404 });
  }
  const transaction = await prisma.transaction.findFirst({
    where: { id, userId },
    include: { category: true },
  });
  if (!transaction) {
    return NextResponse.json({ error: "Transaction not found" }, { status: 404 });
  }
  return privateJson({ transaction: { ...transaction, amount: Number(transaction.amount) } });
}

export async function PATCH(request: Request, context: RouteContext) {
  const userId = await authenticatedUserId();
  if (!userId) return NextResponse.json({ error: "Unauthorized" }, { status: 401 });
  if (!isSameOrigin(request)) {
    return NextResponse.json({ error: "Invalid request origin" }, { status: 403 });
  }

  const { id } = await context.params;
  if (!resourceIdSchema.safeParse(id).success) {
    return NextResponse.json({ error: "Transaction not found" }, { status: 404 });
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
  const parsed = transactionUpdateSchema.safeParse(body);
  if (!parsed.success) {
    return NextResponse.json(
      { error: "Invalid transaction", issues: parsed.error.flatten().fieldErrors },
      { status: 400 },
    );
  }

  if (typeof parsed.data.categoryId === "string") {
    const category = await prisma.category.findFirst({
      where: { id: parsed.data.categoryId, userId },
      select: { id: true },
    });
    if (!category) return NextResponse.json({ error: "Category not found" }, { status: 404 });
  }

  let transaction;
  try {
    transaction = await prisma.$transaction(async (transactionClient) => {
      const current = await transactionClient.transaction.findFirst({
        where: { id, userId },
      });
      if (!current) return null;
      const values = { ...current, ...parsed.data };
      const links = await validateTransactionLinks(
        transactionClient,
        userId,
        values,
      );
      if (typeof values.categoryId === "string") {
        const category = await transactionClient.category.findFirst({
          where: { id: values.categoryId, userId },
          select: { id: true },
        });
        if (!category) throw new Error("TRANSACTION_CATEGORY_NOT_FOUND");
      }
      return transactionClient.transaction.update({
        where: { id },
        data: {
          ...parsed.data,
          ...links,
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
    if (error instanceof Error && error.message === "TRANSACTION_CATEGORY_NOT_FOUND") {
      return NextResponse.json({ error: "Category not found" }, { status: 404 });
    }
    throw error;
  }
  if (!transaction) {
    return NextResponse.json({ error: "Transaction not found" }, { status: 404 });
  }
  return privateJson({
    transaction: { ...transaction, amount: Number(transaction.amount) },
  });
}

export async function DELETE(request: Request, context: RouteContext) {
  const userId = await authenticatedUserId();
  if (!userId) return NextResponse.json({ error: "Unauthorized" }, { status: 401 });
  if (!isSameOrigin(request)) {
    return NextResponse.json({ error: "Invalid request origin" }, { status: 403 });
  }

  const { id } = await context.params;
  if (!resourceIdSchema.safeParse(id).success) {
    return NextResponse.json({ error: "Transaction not found" }, { status: 404 });
  }
  const result = await prisma.transaction.deleteMany({ where: { id, userId } });
  if (result.count === 0) {
    return NextResponse.json({ error: "Transaction not found" }, { status: 404 });
  }
  return privateJson({ success: true });
}
