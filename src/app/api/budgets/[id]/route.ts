import { Prisma } from "@prisma/client";
import { NextResponse } from "next/server";
import { authenticatedUserId, isSameOrigin, privateJson } from "@/lib/api-auth";
import { prisma } from "@/lib/prisma";
import { budgetUpsertSchema, resourceIdSchema } from "@/lib/validation";

type RouteContext = { params: Promise<{ id: string }> };

export async function PATCH(request: Request, context: RouteContext) {
  const userId = await authenticatedUserId();
  if (!userId) return NextResponse.json({ error: "Unauthorized" }, { status: 401 });
  if (!isSameOrigin(request)) {
    return NextResponse.json({ error: "Invalid request origin" }, { status: 403 });
  }

  const { id } = await context.params;
  if (!resourceIdSchema.safeParse(id).success) {
    return NextResponse.json({ error: "Budget not found" }, { status: 404 });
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
  const parsed = budgetUpsertSchema.safeParse(body);
  if (!parsed.success) {
    return NextResponse.json(
      { error: "Invalid budget", issues: parsed.error.flatten().fieldErrors },
      { status: 400 },
    );
  }
  const category = await prisma.category.findFirst({
    where: { id: parsed.data.categoryId, userId },
    select: { id: true },
  });
  if (!category) return NextResponse.json({ error: "Category not found" }, { status: 404 });

  const monthStart = new Date(`${parsed.data.month}-01T00:00:00.000Z`);
  let result;
  try {
    result = await prisma.budget.updateMany({
      where: { id, userId },
      data: {
        categoryId: parsed.data.categoryId,
        monthStart,
        limit: parsed.data.limit,
      },
    });
  } catch (error) {
    if (
      error instanceof Prisma.PrismaClientKnownRequestError &&
      error.code === "P2002"
    ) {
      return NextResponse.json(
        { error: "A budget already exists for this category and month" },
        { status: 409 },
      );
    }
    throw error;
  }
  if (result.count === 0) {
    return NextResponse.json({ error: "Budget not found" }, { status: 404 });
  }
  const budget = await prisma.budget.findFirst({ where: { id, userId } });
  return privateJson({
    budget: budget && { ...budget, limit: Number(budget.limit) },
  });
}
