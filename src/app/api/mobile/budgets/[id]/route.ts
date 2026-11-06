import { Prisma } from "@prisma/client";
import { privateJson } from "@/lib/api-auth";
import { authenticatedMobileUserId } from "@/lib/mobile-auth";
import { prisma } from "@/lib/prisma";
import { budgetUpsertSchema, resourceIdSchema } from "@/lib/validation";

type RouteContext = { params: Promise<{ id: string }> };

export async function PATCH(request: Request, context: RouteContext) {
  const userId = await authenticatedMobileUserId(request);
  if (!userId) return privateJson({ error: "Unauthorized" }, { status: 401 });

  const { id } = await context.params;
  if (!resourceIdSchema.safeParse(id).success) {
    return privateJson({ error: "Budget not found" }, { status: 404 });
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
  const parsed = budgetUpsertSchema.safeParse(body);
  if (!parsed.success) {
    return privateJson(
      { error: "Invalid budget", issues: parsed.error.flatten().fieldErrors },
      { status: 400 },
    );
  }
  const category = await prisma.category.findFirst({
    where: { id: parsed.data.categoryId, userId },
    select: { id: true },
  });
  if (!category) return privateJson({ error: "Category not found" }, { status: 404 });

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
    if (error instanceof Prisma.PrismaClientKnownRequestError && error.code === "P2002") {
      return privateJson(
        { error: "A budget already exists for this category and month" },
        { status: 409 },
      );
    }
    throw error;
  }
  if (result.count === 0) return privateJson({ error: "Budget not found" }, { status: 404 });

  const budget = await prisma.budget.findFirst({ where: { id, userId } });
  return privateJson({
    budget: budget && { ...budget, limit: Number(budget.limit) },
  });
}

export async function DELETE(request: Request, context: RouteContext) {
  const userId = await authenticatedMobileUserId(request);
  if (!userId) return privateJson({ error: "Unauthorized" }, { status: 401 });

  const { id } = await context.params;
  if (!resourceIdSchema.safeParse(id).success) {
    return privateJson({ error: "Budget not found" }, { status: 404 });
  }
  const result = await prisma.budget.deleteMany({ where: { id, userId } });
  if (result.count === 0) return privateJson({ error: "Budget not found" }, { status: 404 });
  return privateJson({ success: true });
}
