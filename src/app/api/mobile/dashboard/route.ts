import { privateJson } from "@/lib/api-auth";
import { authenticatedMobileUserId } from "@/lib/mobile-auth";
import { getDashboardAnalytics } from "@/lib/analytics";
import { prisma } from "@/lib/prisma";
import { analyticsQuerySchema } from "@/lib/validation";

export async function GET(request: Request) {
  const userId = await authenticatedMobileUserId(request);
  if (!userId) return privateJson({ error: "Unauthorized" }, { status: 401 });

  const url = new URL(request.url);
  const requestedMonth = url.searchParams.get("month") ?? new Date().toISOString().slice(0, 7);
  const parsed = analyticsQuerySchema.safeParse({ month: requestedMonth });
  if (!parsed.success) {
    return privateJson({ error: "Invalid month" }, { status: 400 });
  }

  const [analytics, pendingReviews, pendingReviewCount] = await Promise.all([
    getDashboardAnalytics(userId, parsed.data.month),
    prisma.transaction.findMany({
      where: { userId, reviewStatus: "NEEDS_REVIEW" },
      select: {
        id: true,
        merchant: true,
        amount: true,
        type: true,
        classification: true,
        reversalOfId: true,
        date: true,
        detectedAt: true,
        sourceKind: true,
      },
      orderBy: [{ detectedAt: "desc" }, { createdAt: "desc" }],
      take: 100,
    }),
    prisma.transaction.count({
      where: { userId, reviewStatus: "NEEDS_REVIEW" },
    }),
  ]);

  return privateJson({
    analytics,
    pendingReviewCount,
    pendingReviews: pendingReviews.map((transaction) => ({
      ...transaction,
      amount: Number(transaction.amount),
      date: transaction.date.toISOString(),
      detectedAt: transaction.detectedAt?.toISOString() ?? null,
    })),
  });
}
