import { privateJson } from "@/lib/api-auth";
import { authenticatedMobileUserId } from "@/lib/mobile-auth";
import { prisma } from "@/lib/prisma";
import {
  resourceIdSchema,
  transactionUpdateSchema,
} from "@/lib/validation";
import {
  TransactionLinkError,
  validateTransactionLinks,
} from "@/lib/transaction-links";

type RouteContext = { params: Promise<{ id: string }> };

export async function GET(request: Request, context: RouteContext) {
  const userId = await authenticatedMobileUserId(request);
  if (!userId) return privateJson({ error: "Unauthorized" }, { status: 401 });

  const { id } = await context.params;
  if (!resourceIdSchema.safeParse(id).success) {
    return privateJson({ error: "Transaction not found" }, { status: 404 });
  }
  const transaction = await prisma.transaction.findFirst({
    where: { id, userId },
    include: { category: true },
  });
  if (!transaction) {
    return privateJson({ error: "Transaction not found" }, { status: 404 });
  }
  return privateJson({
    transaction: { ...transaction, amount: Number(transaction.amount) },
  });
}

export async function PATCH(request: Request, context: RouteContext) {
  const userId = await authenticatedMobileUserId(request);
  if (!userId) return privateJson({ error: "Unauthorized" }, { status: 401 });

  const { id } = await context.params;
  if (!resourceIdSchema.safeParse(id).success) {
    return privateJson({ error: "Transaction not found" }, { status: 404 });
  }

  let body: unknown;
  try {
    body = await request.json();
  } catch (error) {
    if (error instanceof SyntaxError) {
      return privateJson({ error: "Invalid request body" }, { status: 400 });
    }
    throw error;
  }
  const parsed = transactionUpdateSchema.safeParse(body);
  if (!parsed.success) {
    return privateJson(
      { error: "Invalid transaction", issues: parsed.error.flatten().fieldErrors },
      { status: 400 },
    );
  }

  if (typeof parsed.data.categoryId === "string") {
    const category = await prisma.category.findFirst({
      where: { id: parsed.data.categoryId, userId },
      select: { id: true },
    });
    if (!category) return privateJson({ error: "Category not found" }, { status: 404 });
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
          sourceKind: "MANUAL",
          manualOverrideAt: new Date(),
          manualOverrideFields: [...new Set([
            ...(current.manualOverrideFields ?? []),
            ...Object.keys(parsed.data),
          ])],
          date: parsed.data.date ? new Date(parsed.data.date) : undefined,
        },
        include: { category: true },
      });
    });
  } catch (error) {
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
    if (error instanceof Error && error.message === "TRANSACTION_CATEGORY_NOT_FOUND") {
      return privateJson({ error: "Category not found" }, { status: 404 });
    }
    throw error;
  }
  if (!transaction) {
    return privateJson({ error: "Transaction not found" }, { status: 404 });
  }
  return privateJson({
    transaction: { ...transaction, amount: Number(transaction.amount) },
  });
}

export async function DELETE(request: Request, context: RouteContext) {
  const userId = await authenticatedMobileUserId(request);
  if (!userId) return privateJson({ error: "Unauthorized" }, { status: 401 });

  const { id } = await context.params;
  if (!resourceIdSchema.safeParse(id).success) {
    return privateJson({ error: "Transaction not found" }, { status: 404 });
  }
  const result = await prisma.transaction.deleteMany({ where: { id, userId } });
  if (result.count === 0) {
    return privateJson({ error: "Transaction not found" }, { status: 404 });
  }
  return privateJson({ success: true });
}
