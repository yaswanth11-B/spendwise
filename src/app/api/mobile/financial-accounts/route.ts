import { privateJson } from "@/lib/api-auth";
import { authenticatedMobileUserId } from "@/lib/mobile-auth";
import { readBoundedJson } from "@/lib/request-body";
import { prisma } from "@/lib/prisma";
import { financialAccountCreateSchema } from "@/lib/validation";

export async function GET(request: Request) {
  const userId = await authenticatedMobileUserId(request);
  if (!userId) return privateJson({ error: "Unauthorized" }, { status: 401 });
  const accounts = await prisma.financialAccount.findMany({
    where: { userId },
    select: { id: true, name: true, accountType: true, openingBalance: true, openingBalanceDate: true },
    orderBy: { name: "asc" },
  });
  return privateJson({ accounts: accounts.map(serializeAccount) });
}

export async function POST(request: Request) {
  const userId = await authenticatedMobileUserId(request);
  if (!userId) return privateJson({ error: "Unauthorized" }, { status: 401 });
  const body = await readBoundedJson(request, 4 * 1024);
  if (!body.ok) return privateJson({ error: "Invalid request body" }, { status: 400 });
  const parsed = financialAccountCreateSchema.safeParse(body.value);
  if (!parsed.success) {
    return privateJson({ error: "Invalid financial account" }, { status: 400 });
  }
  const account = await prisma.financialAccount.create({
    data: {
      ...parsed.data,
      openingBalanceDate: parsed.data.openingBalanceDate
        ? new Date(parsed.data.openingBalanceDate)
        : undefined,
      userId,
    },
    select: { id: true, name: true, accountType: true, openingBalance: true, openingBalanceDate: true },
  });
  return privateJson({ account: serializeAccount(account) }, { status: 201 });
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
