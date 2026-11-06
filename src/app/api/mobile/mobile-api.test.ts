import { beforeEach, describe, expect, it, vi } from "vitest";
import { Prisma } from "@prisma/client";

const { authenticate, hash, prisma, analytics } = vi.hoisted(() => ({
  authenticate: vi.fn(),
  hash: vi.fn(),
  analytics: vi.fn(),
  prisma: {
    $queryRaw: vi.fn(),
    user: { create: vi.fn() },
    transaction: { findMany: vi.fn(), findFirst: vi.fn(), count: vi.fn() },
  },
}));

vi.mock("@/lib/mobile-auth", () => ({
  authenticatedMobileUserId: authenticate,
  consumeMobileRegistrationAttempt: vi.fn(),
}));
vi.mock("@/lib/prisma", () => ({ prisma }));
vi.mock("@/lib/analytics", () => ({ getDashboardAnalytics: analytics }));
vi.mock("argon2", () => ({ default: { argon2id: 2, hash } }));
vi.mock("@/lib/api-auth", () => ({
  privateJson: (body: unknown, init?: ResponseInit) => Response.json(body, init),
}));

import { POST as registerMobile } from "@/app/api/auth/mobile/register/route";
import { GET as getMobileDashboard } from "@/app/api/mobile/dashboard/route";
import { GET as getMobileTransactions } from "@/app/api/mobile/transactions/route";
import { consumeMobileRegistrationAttempt } from "@/lib/mobile-auth";

function request(path: string, method = "GET", body?: unknown) {
  return new Request(`http://localhost${path}`, {
    method,
    headers: {
      authorization: `Bearer ${"A".repeat(43)}`,
      ...(body === undefined ? {} : { "content-type": "application/json" }),
    },
    ...(body === undefined ? {} : { body: JSON.stringify(body) }),
  });
}

describe("mobile API data and registration", () => {
  beforeEach(() => {
    vi.clearAllMocks();
    authenticate.mockResolvedValue("user-a");
    hash.mockResolvedValue("$argon2id$hash");
    vi.mocked(consumeMobileRegistrationAttempt).mockResolvedValue(true);
    prisma.user.create.mockResolvedValue({ id: "user-a" });
    prisma.transaction.findMany.mockResolvedValue([]);
    prisma.transaction.findFirst.mockResolvedValue({ id: "cursor-a" });
    prisma.transaction.count.mockResolvedValue(0);
    analytics.mockResolvedValue({
      month: "2026-10",
      income: 100,
      expenses: 50,
      balance: 50,
      savingsRate: 50,
      trend: [],
      categories: [],
      categoryOptions: [],
      budgets: [],
      transactions: [],
    });
  });

  it("creates mobile accounts using existing password rules and generic registration confirmation", async () => {
    const response = await registerMobile(
      request("/api/auth/mobile/register", "POST", {
        name: "Arjun Rao",
        email: "ARJUN@example.com",
        password: "StrongPassword123",
      }),
    );

    expect(response.status).toBe(202);
    await expect(response.json()).resolves.toMatchObject({ success: true });
    expect(consumeMobileRegistrationAttempt).toHaveBeenCalledWith("arjun@example.com");
    expect(hash).toHaveBeenCalledWith("StrongPassword123", expect.objectContaining({ type: 2 }));
    expect(prisma.user.create).toHaveBeenCalledWith(expect.objectContaining({
      data: expect.objectContaining({
        email: "arjun@example.com",
        passwordHash: "$argon2id$hash",
      }),
    }));
  });

  it("returns the same registration confirmation when account creation is rate-limited", async () => {
    vi.mocked(consumeMobileRegistrationAttempt).mockResolvedValue(false);

    const response = await registerMobile(
      request("/api/auth/mobile/register", "POST", {
        name: "Arjun Rao",
        email: "arjun@example.com",
        password: "StrongPassword123",
      }),
    );

    expect(response.status).toBe(202);
    await expect(response.json()).resolves.toMatchObject({ success: true });
    expect(prisma.user.create).not.toHaveBeenCalled();
    expect(hash).not.toHaveBeenCalled();
  });

  it("returns the same generic confirmation for a duplicate email", async () => {
    prisma.user.create.mockRejectedValue(
      new Prisma.PrismaClientKnownRequestError("Unique constraint", {
        code: "P2002",
        clientVersion: "7.10.1",
      }),
    );

    const response = await registerMobile(
      request("/api/auth/mobile/register", "POST", {
        name: "Arjun Rao",
        email: "arjun@example.com",
        password: "StrongPassword123",
      }),
    );

    expect(response.status).toBe(202);
    await expect(response.json()).resolves.toMatchObject({ success: true });
  });

  it("requires a bearer identity and scopes dashboard queries to that user", async () => {
    authenticate.mockResolvedValue(null);
    const denied = await getMobileDashboard(request("/api/mobile/dashboard"));
    expect(denied.status).toBe(401);
    expect(analytics).not.toHaveBeenCalled();

    authenticate.mockResolvedValue("user-a");
    const response = await getMobileDashboard(
      request("/api/mobile/dashboard?month=2026-10"),
    );
    expect(response.status).toBe(200);
    expect(analytics).toHaveBeenCalledWith("user-a", "2026-10");
    expect(prisma.transaction.findMany).toHaveBeenCalledWith(expect.objectContaining({
      where: { userId: "user-a", reviewStatus: "NEEDS_REVIEW" },
    }));
    expect(prisma.transaction.count).toHaveBeenCalledWith({
      where: { userId: "user-a", reviewStatus: "NEEDS_REVIEW" },
    });
  });

  it("validates mobile transaction filters and scopes results to the token user", async () => {
    const invalid = await getMobileTransactions(
      request("/api/mobile/transactions?reviewStatus=UNKNOWN"),
    );
    expect(invalid.status).toBe(400);

    const suppliedUser = await getMobileTransactions(
      request("/api/mobile/transactions?userId=user-b"),
    );
    expect(suppliedUser.status).toBe(400);

    const response = await getMobileTransactions(
      request(
        "/api/mobile/transactions?reviewStatus=NEEDS_REVIEW&limit=10&categoryId=clxxxxxxxxxxxxxxxxxxxxxxxxx&from=2026-10-01&to=2026-10-31",
      ),
    );
    expect(response.status).toBe(200);
    expect(prisma.transaction.findMany).toHaveBeenLastCalledWith(expect.objectContaining({
      where: {
        userId: "user-a",
        categoryId: "clxxxxxxxxxxxxxxxxxxxxxxxxx",
        reviewStatus: "NEEDS_REVIEW",
        date: {
          gte: new Date("2026-10-01T00:00:00.000Z"),
          lt: new Date("2026-11-01T00:00:00.000Z"),
        },
      },
      take: 10,
    }));
  });

  it("rejects malformed or reversed mobile transaction date filters", async () => {
    const invalidDate = await getMobileTransactions(
      request("/api/mobile/transactions?from=2026-02-30"),
    );
    expect(invalidDate.status).toBe(400);

    const reversed = await getMobileTransactions(
      request("/api/mobile/transactions?from=2026-11-01&to=2026-10-01"),
    );
    expect(reversed.status).toBe(400);
    expect(prisma.transaction.findMany).not.toHaveBeenCalled();
  });

  it("rejects a pagination cursor not owned by the authenticated user", async () => {
    prisma.transaction.findFirst.mockResolvedValue(null);

    const response = await getMobileTransactions(
      request("/api/mobile/transactions?cursor=clxxxxxxxxxxxxxxxxxxxxxxxxx"),
    );

    expect(response.status).toBe(404);
    expect(prisma.transaction.findFirst).toHaveBeenCalledWith({
      where: { id: "clxxxxxxxxxxxxxxxxxxxxxxxxx", userId: "user-a" },
      select: { id: true },
    });
    expect(prisma.transaction.findMany).not.toHaveBeenCalled();
  });
});
