import { z } from "zod";
import { authenticatedUserId, isSameOrigin, privateJson } from "@/lib/api-auth";
import { nextRecurringDate } from "@/lib/recurrence";
import { prisma } from "@/lib/prisma";
import { resourceIdSchema } from "@/lib/validation";

type RouteContext = { params: Promise<{ id: string }> };
const advanceSchema = z.object({
  expectedNextDueDate: z.iso.date(),
}).strict();

export async function POST(request: Request, context: RouteContext) {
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
  const parsed = advanceSchema.safeParse(body);
  if (!parsed.success) return privateJson({ error: "A valid expected due date is required." }, { status: 400 });

  const current = await prisma.recurringExpense.findFirst({ where: { id, userId } });
  if (!current) return privateJson({ error: "Recurring expense not found" }, { status: 404 });
  if (!current.isActive) return privateJson({ error: "Resume this rule before advancing its due date." }, { status: 409 });
  const currentDate = current.nextDueDate.toISOString().slice(0, 10);
  if (currentDate !== parsed.data.expectedNextDueDate) {
    return privateJson({ error: "The due date has changed. Refresh and try again." }, { status: 409 });
  }

  const nextDueDate = nextRecurringDate(
    current.nextDueDate,
    current.frequency,
    current.startDate,
  );
  const pastEndDate = current.endDate && nextDueDate > current.endDate;
  const result = await prisma.recurringExpense.updateMany({
    where: { id, userId, isActive: true, nextDueDate: current.nextDueDate },
    data: pastEndDate
      ? { isActive: false }
      : { nextDueDate },
  });
  if (!result.count) {
    return privateJson({ error: "The due date has changed. Refresh and try again." }, { status: 409 });
  }
  return privateJson({
    success: true,
    nextDueDate: pastEndDate ? currentDate : nextDueDate.toISOString().slice(0, 10),
    isActive: !pastEndDate,
  });
}
