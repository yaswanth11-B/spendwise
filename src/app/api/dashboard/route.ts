import { NextResponse } from "next/server";
import { authenticatedUserId, privateJson } from "@/lib/api-auth";
import { getDashboardAnalytics } from "@/lib/analytics";
import { analyticsQuerySchema } from "@/lib/validation";

export async function GET(request: Request) {
  const userId = await authenticatedUserId();
  if (!userId) return NextResponse.json({ error: "Unauthorized" }, { status: 401 });

  const parsed = analyticsQuerySchema.safeParse(
    Object.fromEntries(new URL(request.url).searchParams.entries()),
  );
  if (!parsed.success) {
    return NextResponse.json(
      { error: "Invalid month", issues: parsed.error.flatten().fieldErrors },
      { status: 400 },
    );
  }

  return privateJson(await getDashboardAnalytics(userId, parsed.data.month));
}
