import { createHash } from "node:crypto";
import { Prisma } from "@prisma/client";
import { privateJson } from "@/lib/api-auth";
import { authenticatedMobileUserId } from "@/lib/mobile-auth";
import { readBoundedJson } from "@/lib/request-body";
import { resourceIdSchema, smartConfirmSchema } from "@/lib/validation";
import { prisma } from "@/lib/prisma";
import {
  TransactionLinkError,
  validateTransactionLinks,
} from "@/lib/transaction-links";

type RouteContext = { params: Promise<{ id: string }> };

function actionType(action: "confirm" | "reject") {
  return action === "confirm" ? "CONFIRM" : "REJECT";
}

function fallbackIdempotencyKey(userId: string, transactionId: string, action: string) {
  return createHash("sha256")
    .update(`${userId}:${transactionId}:${action}`)
    .digest("hex");
}

export async function POST(request: Request, context: RouteContext) {
  const userId = await authenticatedMobileUserId(request);
  if (!userId) return privateJson({ error: "Unauthorized" }, { status: 401 });

  const { id } = await context.params;
  if (!resourceIdSchema.safeParse(id).success) {
    return privateJson({ error: "Transaction not found" }, { status: 404 });
  }

  const body = await readBoundedJson(request, 8 * 1024);
  if (!body.ok) {
    return privateJson(
      { error: body.reason === "too_large" ? "Request is too large" : "Invalid request body" },
      { status: 400 },
    );
  }
  const parsed = smartConfirmSchema.safeParse(body.value);
  if (!parsed.success) {
    return privateJson({ error: "Invalid review action" }, { status: 400 });
  }

  const terminalAction =
    parsed.data.action === "confirm" || parsed.data.action === "reject"
      ? parsed.data.action
      : null;
  const terminalIdempotencyKey = terminalAction
    ? parsed.data.idempotencyKey ?? fallbackIdempotencyKey(userId, id, terminalAction)
    : null;
  const terminalStatus =
    terminalAction === "confirm"
      ? "CONFIRMED"
      : terminalAction === "reject"
        ? "REJECTED"
        : null;
  const terminalReason =
    parsed.data.action === "reject" ? parsed.data.reason ?? null : null;

  try {
    const result = await prisma.$transaction(async (transactionClient) => {
    const transaction = await transactionClient.transaction.findFirst({
      where: { id, userId },
      select: {
        id: true,
        reviewStatus: true,
        merchant: true,
        amount: true,
        type: true,
        classification: true,
        reversalOfId: true,
        sourceAccountId: true,
        destinationAccountId: true,
        transferPurpose: true,
        categoryId: true,
      },
    });
    if (!transaction) {
      return { status: 404, body: { error: "Transaction not found" } };
    }

    if (parsed.data.action === "review_later") {
      return {
        status: 200,
        body: { transactionId: id, reviewStatus: transaction.reviewStatus },
      };
    }

    if (parsed.data.action === "correct") {
      if (transaction.reviewStatus === "NEEDS_REVIEW") {
        if (typeof parsed.data.categoryId === "string") {
          const category = await transactionClient.category.findFirst({
            where: { id: parsed.data.categoryId, userId },
            select: { id: true },
          });
          if (!category) {
            return { status: 404, body: { error: "Category not found" } };
          }
        }

        const sourceTransactionAt = parsed.data.sourceTransactionAt
          ? new Date(parsed.data.sourceTransactionAt)
          : undefined;
        const values = {
          ...transaction,
          ...parsed.data,
          classification: parsed.data.classification ?? transaction.classification,
          reversalOfId: parsed.data.reversalOfId ?? transaction.reversalOfId,
        };
        const links = await validateTransactionLinks(
          transactionClient,
          userId,
          values,
        );
        await transactionClient.transaction.update({
          where: { id },
          data: {
            merchant: parsed.data.merchant,
            amount: new Prisma.Decimal(String(parsed.data.amount)),
            type: parsed.data.type,
            classification: values.classification,
            reversalOfId: values.reversalOfId,
            ...(values.classification === "REFUND" ||
            values.classification === "REVERSAL"
              ? { categoryId: links.categoryId ?? null }
              : parsed.data.categoryId !== undefined
                ? { categoryId: parsed.data.categoryId }
                : {}),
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

      const updated = await transactionClient.transaction.findFirst({
        where: { id, userId },
        select: { id: true, reviewStatus: true, merchant: true, amount: true, type: true },
      });
      if (!updated) return { status: 404, body: { error: "Transaction not found" } };
      return {
        status: 200,
        body: { transaction: { ...updated, amount: Number(updated.amount) } },
      };
    }

    if (!terminalAction || !terminalIdempotencyKey || !terminalStatus) {
      throw new Error("Expected a terminal SmartConfirm action.");
    }
    const action = terminalAction;
    const requestedStatus = terminalStatus;
    const idempotencyKey = terminalIdempotencyKey;
    const reason = terminalReason;
    const priorByKey = await transactionClient.transactionReviewAction.findUnique({
      where: { userId_idempotencyKey: { userId, idempotencyKey } },
      select: { transactionId: true, action: true, reason: true },
    });
    if (priorByKey) {
      if (
        priorByKey.transactionId !== id ||
        priorByKey.action !== actionType(action) ||
        priorByKey.reason !== reason
      ) {
        return {
          status: 409,
          body: { error: "Idempotency key was already used for a different action." },
        };
      }
      return {
        status: 200,
        body: {
          transaction: { ...transaction, amount: Number(transaction.amount) },
          reviewStatus: transaction.reviewStatus,
          idempotent: true,
        },
      };
    }

    if (transaction.reviewStatus !== "NEEDS_REVIEW") {
      if (transaction.reviewStatus !== requestedStatus) {
        return {
          status: 409,
          body: {
            error: "Transaction has already been resolved.",
            reviewStatus: transaction.reviewStatus,
          },
        };
      }
      await transactionClient.transactionReviewAction.create({
        data: {
          transactionId: id,
          userId,
          action: actionType(action),
          idempotencyKey,
          reason,
        },
      });
      return {
        status: 200,
        body: {
          transaction: { ...transaction, amount: Number(transaction.amount) },
          reviewStatus: transaction.reviewStatus,
          idempotent: true,
        },
      };
    }

    try {
      await validateTransactionLinks(transactionClient, userId, transaction);
    } catch (error) {
      if (error instanceof TransactionLinkError) {
        return {
          status: error.kind === "amount" ? 400 : 409,
          body: {
            error: error.kind === "amount"
              ? "Adjustment exceeds the original transaction amount"
              : "Transaction needs valid account or original transaction details before confirmation",
          },
        };
      }
      throw error;
    }

    const changed = await transactionClient.transaction.updateMany({
      where: { id, userId, reviewStatus: "NEEDS_REVIEW" },
      data: { reviewStatus: requestedStatus },
    });
    if (changed.count !== 1) {
      const current = await transactionClient.transaction.findFirst({
        where: { id, userId },
        select: { id: true, reviewStatus: true, merchant: true, amount: true, type: true },
      });
      if (!current) return { status: 404, body: { error: "Transaction not found" } };
      if (current.reviewStatus !== requestedStatus) {
        return {
          status: 409,
          body: {
            error: "Transaction has already been resolved.",
            reviewStatus: current.reviewStatus,
          },
        };
      }
      const racedByKey = await transactionClient.transactionReviewAction.findUnique({
        where: { userId_idempotencyKey: { userId, idempotencyKey } },
        select: { transactionId: true, action: true, reason: true },
      });
      if (
        racedByKey &&
        (racedByKey.transactionId !== id ||
          racedByKey.action !== actionType(action) ||
          racedByKey.reason !== reason)
      ) {
        return {
          status: 409,
          body: { error: "Idempotency key was already used for a different action." },
        };
      }
      if (!racedByKey) {
        await transactionClient.transactionReviewAction.create({
          data: {
            transactionId: id,
            userId,
            action: actionType(action),
            idempotencyKey,
            reason,
          },
        });
      }
      return {
        status: 200,
        body: {
          transaction: { ...current, amount: Number(current.amount) },
          reviewStatus: current.reviewStatus,
          idempotent: true,
        },
      };
    }

    await transactionClient.transactionReviewAction.create({
      data: {
        transactionId: id,
        userId,
        action: actionType(action),
        idempotencyKey,
        reason,
      },
    });
    const updated = await transactionClient.transaction.findFirst({
      where: { id, userId },
      select: { id: true, reviewStatus: true, merchant: true, amount: true, type: true },
    });
    if (!updated) return { status: 404, body: { error: "Transaction not found" } };
    return {
      status: 200,
      body: {
        transaction: { ...updated, amount: Number(updated.amount) },
        reviewStatus: updated.reviewStatus,
        idempotent: false,
      },
    };
    });

    return privateJson(result.body, { status: result.status });
  } catch (error) {
    if (
      !(error instanceof Prisma.PrismaClientKnownRequestError) ||
      error.code !== "P2002" ||
      !terminalAction ||
      !terminalIdempotencyKey ||
      !terminalStatus
    ) {
      throw error;
    }

    const existing = await prisma.transactionReviewAction.findUnique({
      where: {
        userId_idempotencyKey: {
          userId,
          idempotencyKey: terminalIdempotencyKey,
        },
      },
      select: { transactionId: true, action: true, reason: true },
    });
    if (
      !existing ||
      existing.transactionId !== id ||
      existing.action !== actionType(terminalAction) ||
      existing.reason !== terminalReason
    ) {
      return privateJson(
        { error: "Idempotency key was already used for a different action." },
        { status: 409 },
      );
    }
    const current = await prisma.transaction.findFirst({
      where: { id, userId },
      select: { id: true, reviewStatus: true, merchant: true, amount: true, type: true },
    });
    if (!current) return privateJson({ error: "Transaction not found" }, { status: 404 });
    if (current.reviewStatus !== terminalStatus) {
      return privateJson(
        {
          error: "Transaction has already been resolved.",
          reviewStatus: current.reviewStatus,
        },
        { status: 409 },
      );
    }
    return privateJson({
      transaction: { ...current, amount: Number(current.amount) },
      reviewStatus: current.reviewStatus,
      idempotent: true,
    });
  }
}
