import { NextResponse } from "next/server";
import { authenticatedUserId, isSameOrigin, privateJson } from "@/lib/api-auth";
import { getDashboardAnalytics } from "@/lib/analytics";
import { prisma } from "@/lib/prisma";
import { budgetUpsertSchema, analyticsQuerySchema } from "@/lib/validation";

export async function GET(request: Request) {
  const userId = await authenticatedUserId();
  if (!userId) return NextResponse.json({ error: "Unauthorized" }, { status: 401 });

  const parsed = analyticsQuerySchema.safeParse(
    Object.fromEntries(new URL(request.url).searchParams.entries()),
  );
  if (!parsed.success) {
    return NextResponse.json({ error: "Invalid month" }, { status: 400 });
  }
  const analytics = await getDashboardAnalytics(userId, parsed.data.month);
  return privateJson({ budgets: analytics.budgets });
}

export async function POST(request: Request) {
  const userId = await authenticatedUserId();
  if (!userId) return NextResponse.json({ error: "Unauthorized" }, { status: 401 });
  if (!isSameOrigin(request)) {
    return NextResponse.json({ error: "Invalid request origin" }, { status: 403 });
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
  const budget = await prisma.budget.upsert({
    where: {
      userId_categoryId_monthStart: {
        userId,
        categoryId: parsed.data.categoryId,
        monthStart,
      },
    },
    create: {
      userId,
      categoryId: parsed.data.categoryId,
      monthStart,
      limit: parsed.data.limit,
    },
    update: { limit: parsed.data.limit },
  });
  return privateJson({ budget: { ...budget, limit: Number(budget.limit) } }, { status: 200 });
}
