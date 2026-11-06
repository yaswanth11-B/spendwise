import { Prisma } from "@prisma/client";
import { privateJson } from "@/lib/api-auth";
import { authenticatedMobileUserId } from "@/lib/mobile-auth";
import { prisma } from "@/lib/prisma";
import {
  financialAccountUpdateSchema,
  resourceIdSchema,
} from "@/lib/validation";

type RouteContext = { params: Promise<{ id: string }> };

export async function PATCH(request: Request, context: RouteContext) {
  const userId = await authenticatedMobileUserId(request);
  if (!userId) return privateJson({ error: "Unauthorized" }, { status: 401 });
  const { id } = await context.params;
  if (!resourceIdSchema.safeParse(id).success) {
    return privateJson({ error: "Financial account not found" }, { status: 404 });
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
  const parsed = financialAccountUpdateSchema.safeParse(body);
  if (!parsed.success) {
    return privateJson({ error: "Invalid financial account" }, { status: 400 });
  }
  const updated = await prisma.financialAccount.updateMany({
    where: { id, userId },
    data: {
      ...parsed.data,
      openingBalanceDate: typeof parsed.data.openingBalanceDate === "string"
        ? new Date(parsed.data.openingBalanceDate)
        : parsed.data.openingBalanceDate,
    },
  });
  if (updated.count !== 1) {
    return privateJson({ error: "Financial account not found" }, { status: 404 });
  }
  const account = await prisma.financialAccount.findFirst({
    where: { id, userId },
    select: { id: true, name: true, accountType: true, openingBalance: true, openingBalanceDate: true },
  });
  return privateJson({ account: account ? serializeAccount(account) : null });
}

export async function DELETE(request: Request, context: RouteContext) {
  const userId = await authenticatedMobileUserId(request);
  if (!userId) return privateJson({ error: "Unauthorized" }, { status: 401 });
  const { id } = await context.params;
  if (!resourceIdSchema.safeParse(id).success) {
    return privateJson({ error: "Financial account not found" }, { status: 404 });
  }
  try {
    const deleted = await prisma.financialAccount.deleteMany({
      where: { id, userId },
    });
    if (deleted.count !== 1) {
      return privateJson({ error: "Financial account not found" }, { status: 404 });
    }
    return privateJson({ success: true });
  } catch (error) {
    if (error instanceof Prisma.PrismaClientKnownRequestError && error.code === "P2003") {
      return privateJson(
        { error: "Remove or reassign transactions before deleting this account" },
        { status: 409 },
      );
    }
    throw error;
  }
}

function serializeAccount(account: {
  id: string;
  name: string;
  accountType: string;
  openingBalance: { toString(): string } | null;
  openingBalanceDate: Date | null;
}) {
  return {
    ...account,
    openingBalance: account.openingBalance === null
      ? null
      : Number(account.openingBalance.toString()),
    openingBalanceDate: account.openingBalanceDate?.toISOString() ?? null,
  };
}
