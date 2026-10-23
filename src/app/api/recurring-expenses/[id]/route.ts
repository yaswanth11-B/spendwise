import { authenticatedUserId, isSameOrigin, privateJson } from "@/lib/api-auth";
import { prisma } from "@/lib/prisma";
import {
  recurringExpenseCreateSchema,
  recurringExpenseUpdateSchema,
  resourceIdSchema,
} from "@/lib/validation";

type RouteContext = { params: Promise<{ id: string }> };

function dateString(date: Date) {
  return date.toISOString().slice(0, 10);
}

function serializeRule<T extends {
  amount: unknown;
  startDate: Date;
  nextDueDate: Date;
  endDate: Date | null;
}>(rule: T) {
  return {
    ...rule,
    amount: Number(rule.amount),
    startDate: dateString(rule.startDate),
    nextDueDate: dateString(rule.nextDueDate),
    endDate: rule.endDate ? dateString(rule.endDate) : null,
  };
}

export async function PATCH(request: Request, context: RouteContext) {
  const userId = await authenticatedUserId();
  if (!userId) return privateJson({ error: "Unauthorized" }, { status: 401 });
  if (!isSameOrigin(request)) {
    return privateJson({ error: "Invalid request origin" }, { status: 403 });
  }

  const { id } = await context.params;
  if (!resourceIdSchema.safeParse(id).success) {
    return privateJson({ error: "Recurring expense not found" }, { status: 404 });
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
  const parsed = recurringExpenseUpdateSchema.safeParse(body);
  if (!parsed.success) {
    return privateJson(
      { error: "Invalid recurring expense", issues: parsed.error.flatten().fieldErrors },
      { status: 400 },
    );
  }

  const current = await prisma.recurringExpense.findFirst({
    where: { id, userId },
    include: { category: { select: { id: true, name: true, color: true } } },
  });
  if (!current) return privateJson({ error: "Recurring expense not found" }, { status: 404 });

  const categoryId = parsed.data.categoryId ?? current.categoryId;
  if (parsed.data.categoryId) {
    const category = await prisma.category.findFirst({
      where: { id: parsed.data.categoryId, userId },
      select: { id: true },
    });
    if (!category) return privateJson({ error: "Category not found" }, { status: 404 });
  }
  const startDate = parsed.data.startDate ?? dateString(current.startDate);
  const nextDueDate = parsed.data.nextDueDate ?? dateString(current.nextDueDate);
  const endDate = parsed.data.endDate === undefined
    ? current.endDate ? dateString(current.endDate) : undefined
    : parsed.data.endDate ?? undefined;
  const combined = recurringExpenseCreateSchema.safeParse({
    description: parsed.data.description ?? current.description,
    amount: parsed.data.amount ?? Number(current.amount),
    categoryId,
    frequency: parsed.data.frequency ?? current.frequency,
    startDate,
    nextDueDate,
    ...(endDate ? { endDate } : {}),
  });
  if (!combined.success) {
    return privateJson(
      { error: "Dates must be ordered start, next due, then optional end." },
      { status: 400 },
    );
  }

  const result = await prisma.recurringExpense.updateMany({
    where: { id, userId },
    data: {
      ...parsed.data,
      ...(parsed.data.startDate ? { startDate: new Date(`${parsed.data.startDate}T00:00:00.000Z`) } : {}),
      ...(parsed.data.nextDueDate ? { nextDueDate: new Date(`${parsed.data.nextDueDate}T00:00:00.000Z`) } : {}),
      ...(parsed.data.endDate !== undefined
        ? { endDate: parsed.data.endDate ? new Date(`${parsed.data.endDate}T00:00:00.000Z`) : null }
        : {}),
    },
  });
  if (!result.count) return privateJson({ error: "Recurring expense not found" }, { status: 404 });
  const rule = await prisma.recurringExpense.findFirst({
    where: { id, userId },
    include: { category: { select: { id: true, name: true, color: true } } },
  });
  return privateJson({ rule: rule && serializeRule(rule) });
}

export async function DELETE(request: Request, context: RouteContext) {
  const userId = await authenticatedUserId();
  if (!userId) return privateJson({ error: "Unauthorized" }, { status: 401 });
  if (!isSameOrigin(request)) {
    return privateJson({ error: "Invalid request origin" }, { status: 403 });
  }
  const { id } = await context.params;
  if (!resourceIdSchema.safeParse(id).success) {
    return privateJson({ error: "Recurring expense not found" }, { status: 404 });
  }
  const result = await prisma.recurringExpense.deleteMany({ where: { id, userId } });
  if (!result.count) return privateJson({ error: "Recurring expense not found" }, { status: 404 });
  return privateJson({ success: true });
}
