import { Prisma } from "@prisma/client";
import { privateJson } from "@/lib/api-auth";
import { authenticatedMobileUserId } from "@/lib/mobile-auth";
import { readBoundedJson } from "@/lib/request-body";
import { resourceIdSchema, smartConfirmSchema } from "@/lib/validation";
import { prisma } from "@/lib/prisma";

type RouteContext = { params: Promise<{ id: string }> };

export async function POST(request: Request, context: RouteContext) {
  const userId = await authenticatedMobileUserId(request);
  if (!userId) return privateJson({ error: "Unauthorized" }, { status: 401 });

  const { id } = await context.params;
  if (!resourceIdSchema.safeParse(id).success) {
    return privateJson({ error: "Transaction not found" }, { status: 404 });
  }

  const body = await readBoundedJson(request, 8 * 1024);
  if (!body.ok) {
    return privateJson({ error: body.reason === "too_large" ? "Request is too large" : "Invalid request body" }, { status: 400 });
  }
  const parsed = smartConfirmSchema.safeParse(body.value);
  if (!parsed.success) {
    return privateJson({ error: "Invalid review action" }, { status: 400 });
  }

  const transaction = await prisma.transaction.findFirst({
    where: { id, userId },
    select: { id: true, reviewStatus: true },
  });
  if (!transaction) {
    return privateJson({ error: "Transaction not found" }, { status: 404 });
  }

  if (parsed.data.action === "review_later") {
    return privateJson({ transactionId: id, reviewStatus: transaction.reviewStatus });
  }

  if (parsed.data.action === "confirm") {
    await prisma.transaction.updateMany({
      where: { id, userId, reviewStatus: "NEEDS_REVIEW" },
      data: { reviewStatus: "CONFIRMED" },
    });
  } else if (transaction.reviewStatus === "NEEDS_REVIEW") {
    if (typeof parsed.data.categoryId === "string") {
      const category = await prisma.category.findFirst({
        where: { id: parsed.data.categoryId, userId },
        select: { id: true },
      });
      if (!category) {
        return privateJson({ error: "Category not found" }, { status: 404 });
      }
    }

    const sourceTransactionAt = parsed.data.sourceTransactionAt
      ? new Date(parsed.data.sourceTransactionAt)
      : undefined;
    await prisma.transaction.updateMany({
      where: { id, userId, reviewStatus: "NEEDS_REVIEW" },
      data: {
        merchant: parsed.data.merchant,
        amount: new Prisma.Decimal(String(parsed.data.amount)),
        type: parsed.data.type,
        ...(parsed.data.categoryId !== undefined ? { categoryId: parsed.data.categoryId } : {}),
        ...(sourceTransactionAt
          ? {
              date: sourceTransactionAt,
              sourceTransactionAt,
              sourceTransactionAtOriginal: parsed.data.sourceTransactionAt,
            }
          : {}),
      },
    });
  }

  const updated = await prisma.transaction.findFirst({
    where: { id, userId },
    select: { id: true, reviewStatus: true, merchant: true, amount: true, type: true },
  });
  if (!updated) return privateJson({ error: "Transaction not found" }, { status: 404 });

  return privateJson({
    transaction: {
      ...updated,
      amount: Number(updated.amount),
    },
  });
}
