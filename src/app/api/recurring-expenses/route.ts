import { authenticatedUserId, isSameOrigin, privateJson } from "@/lib/api-auth";
import { prisma } from "@/lib/prisma";
import {
  recurringExpenseCreateSchema,
} from "@/lib/validation";

function serializeRule<T extends {
  amount: unknown;
  startDate: Date;
  nextDueDate: Date;
  endDate: Date | null;
}>(rule: T) {
  return {
    ...rule,
    amount: Number(rule.amount),
    startDate: rule.startDate.toISOString().slice(0, 10),
    nextDueDate: rule.nextDueDate.toISOString().slice(0, 10),
    endDate: rule.endDate?.toISOString().slice(0, 10) ?? null,
  };
}

export async function GET() {
  const userId = await authenticatedUserId();
  if (!userId) return privateJson({ error: "Unauthorized" }, { status: 401 });

  const rules = await prisma.recurringExpense.findMany({
    where: { userId },
    include: { category: { select: { id: true, name: true, color: true } } },
    orderBy: [{ isActive: "desc" }, { nextDueDate: "asc" }],
  });
  return privateJson({ rules: rules.map(serializeRule) });
}

export async function POST(request: Request) {
  const userId = await authenticatedUserId();
  if (!userId) return privateJson({ error: "Unauthorized" }, { status: 401 });
  if (!isSameOrigin(request)) {
    return privateJson({ error: "Invalid request origin" }, { status: 403 });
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
  const parsed = recurringExpenseCreateSchema.safeParse(body);
  if (!parsed.success) {
    return privateJson(
      { error: "Invalid recurring expense", issues: parsed.error.flatten().fieldErrors },
      { status: 400 },
    );
  }

  const category = await prisma.category.findFirst({
    where: { id: parsed.data.categoryId, userId },
    select: { id: true },
  });
  if (!category) return privateJson({ error: "Category not found" }, { status: 404 });

  const rule = await prisma.recurringExpense.create({
    data: {
      userId,
      categoryId: parsed.data.categoryId,
      description: parsed.data.description,
      amount: parsed.data.amount,
      frequency: parsed.data.frequency,
      startDate: new Date(`${parsed.data.startDate}T00:00:00.000Z`),
      nextDueDate: new Date(`${parsed.data.nextDueDate}T00:00:00.000Z`),
      endDate: parsed.data.endDate ? new Date(`${parsed.data.endDate}T00:00:00.000Z`) : null,
    },
    include: { category: { select: { id: true, name: true, color: true } } },
  });
  return privateJson({ rule: serializeRule(rule) }, { status: 201 });
}
