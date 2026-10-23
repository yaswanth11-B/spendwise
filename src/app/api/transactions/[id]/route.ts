import { NextResponse } from "next/server";
import { authenticatedUserId, isSameOrigin, privateJson } from "@/lib/api-auth";
import { prisma } from "@/lib/prisma";
import { resourceIdSchema, transactionUpdateSchema } from "@/lib/validation";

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

  const result = await prisma.transaction.updateMany({
    where: { id, userId },
    data: {
      ...parsed.data,
      amount: parsed.data.amount,
      type: parsed.data.type,
      date: parsed.data.date ? new Date(parsed.data.date) : undefined,
    },
  });
  if (result.count === 0) {
    return NextResponse.json({ error: "Transaction not found" }, { status: 404 });
  }
  const transaction = await prisma.transaction.findFirst({
    where: { id, userId },
    include: { category: true },
  });
  return privateJson({
    transaction: transaction && { ...transaction, amount: Number(transaction.amount) },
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
