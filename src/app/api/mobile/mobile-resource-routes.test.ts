import { beforeEach, describe, expect, it, vi } from "vitest";

const categoryId = "clxxxxxxxxxxxxxxxxxxxxxxxxx";
const budgetId = "clyyyyyyyyyyyyyyyyyyyyyyyyy";
const transactionId = "clzzzzzzzzzzzzzzzzzzzzzzzzz";

const { authenticate, analytics, prisma } = vi.hoisted(() => ({
  authenticate: vi.fn(),
  analytics: vi.fn(),
  prisma: {
    financialAccount: {
      findFirst: vi.fn(),
      findMany: vi.fn(),
      create: vi.fn(),
      updateMany: vi.fn(),
      deleteMany: vi.fn(),
    },
    category: {
      findMany: vi.fn(),
      findFirst: vi.fn(),
      create: vi.fn(),
      updateMany: vi.fn(),
      deleteMany: vi.fn(),
    },
    budget: {
      upsert: vi.fn(),
      updateMany: vi.fn(),
      findFirst: vi.fn(),
      deleteMany: vi.fn(),
    },
    transaction: {
      findFirst: vi.fn(),
      findMany: vi.fn(),
      create: vi.fn(),
      update: vi.fn(),
      updateMany: vi.fn(),
      deleteMany: vi.fn(),
    },
    $queryRaw: vi.fn(),
    $transaction: vi.fn(),
  },
}));

vi.mock("@/lib/mobile-auth", () => ({
  authenticatedMobileUserId: authenticate,
}));
vi.mock("@/lib/prisma", () => ({ prisma }));
vi.mock("@/lib/analytics", () => ({ getDashboardAnalytics: analytics }));
vi.mock("@/lib/api-auth", () => ({
  privateJson: (body: unknown, init?: ResponseInit) => Response.json(body, init),
}));

import {
  DELETE as deleteMobileBudget,
  PATCH as patchMobileBudget,
} from "@/app/api/mobile/budgets/[id]/route";
import {
  GET as getMobileBudgets,
  POST as createMobileBudget,
} from "@/app/api/mobile/budgets/route";
import {
  DELETE as deleteMobileCategory,
  PATCH as patchMobileCategory,
} from "@/app/api/mobile/categories/[id]/route";
import {
  GET as getMobileCategories,
  POST as createMobileCategory,
} from "@/app/api/mobile/categories/route";
import {
  DELETE as deleteMobileTransaction,
  GET as getMobileTransaction,
  PATCH as patchMobileTransaction,
} from "@/app/api/mobile/transactions/[id]/route";
import { POST as createMobileTransaction } from "@/app/api/mobile/transactions/route";
import {
  GET as getMobileAccounts,
  POST as createMobileAccount,
} from "@/app/api/mobile/financial-accounts/route";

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

function context(id: string) {
  return { params: Promise.resolve({ id }) };
}

describe("mobile bearer resource APIs", () => {
  beforeEach(() => {
    vi.clearAllMocks();
    prisma.$transaction.mockImplementation((callback: (client: unknown) => unknown) => callback(prisma));
    prisma.$queryRaw.mockResolvedValue([]);
    prisma.financialAccount.findFirst.mockResolvedValue(null);
    prisma.financialAccount.findMany.mockResolvedValue([]);
    prisma.transaction.findMany.mockResolvedValue([]);
    authenticate.mockResolvedValue("user-a");
    analytics.mockResolvedValue({ budgets: [{ id: budgetId, limit: 125 }] });
    prisma.category.findMany.mockResolvedValue([{ id: categoryId, name: "Food" }]);
    prisma.category.findFirst.mockResolvedValue({ id: categoryId, name: "Food" });
    prisma.category.create.mockResolvedValue({ id: categoryId, name: "Food" });
    prisma.category.updateMany.mockResolvedValue({ count: 1 });
    prisma.category.deleteMany.mockResolvedValue({ count: 1 });
    prisma.budget.upsert.mockResolvedValue({ id: budgetId, limit: 125 });
    prisma.budget.updateMany.mockResolvedValue({ count: 1 });
    prisma.budget.findFirst.mockResolvedValue({ id: budgetId, limit: 125 });
    prisma.budget.deleteMany.mockResolvedValue({ count: 1 });
    prisma.transaction.findFirst.mockResolvedValue({
      id: transactionId,
      merchant: "Market",
      amount: 10,
    });
    prisma.transaction.create.mockResolvedValue({
      id: transactionId,
      merchant: "Market",
      amount: 10,
      category: null,
    });
    prisma.transaction.update.mockResolvedValue({
      id: transactionId,
      merchant: "Store",
      amount: 10,
      category: null,
    });
    prisma.transaction.updateMany.mockResolvedValue({ count: 1 });
    prisma.transaction.deleteMany.mockResolvedValue({ count: 1 });
    prisma.financialAccount.create.mockResolvedValue({
      id: "claaaaaaaaaaaaaaaaaaaaaaaa",
      name: "Checking",
      accountType: "CHECKING",
      openingBalance: null,
      openingBalanceDate: null,
    });
    prisma.financialAccount.findMany.mockResolvedValue([]);
  });

  it("lists categories and month budgets only for the bearer user", async () => {
    const categories = await getMobileCategories(request("/api/mobile/categories"));
    expect(categories.status).toBe(200);
    expect(prisma.category.findMany).toHaveBeenCalledWith({
      where: { userId: "user-a" },
      orderBy: { name: "asc" },
    });

    const budgets = await getMobileBudgets(
      request("/api/mobile/budgets?month=2026-10"),
    );
    expect(budgets.status).toBe(200);
    expect(analytics).toHaveBeenCalledWith("user-a", "2026-10");
    await expect(budgets.json()).resolves.toEqual({
      budgets: [{ id: budgetId, limit: 125 }],
    });
  });

  it("creates transactions, categories, and budgets using the authenticated owner", async () => {
    const createdTransaction = await createMobileTransaction(
      request("/api/mobile/transactions", "POST", {
        merchant: "Market",
        amount: 10,
        categoryId,
      }),
    );
    expect(createdTransaction.status).toBe(201);
    expect(prisma.transaction.create).toHaveBeenCalledWith(expect.objectContaining({
      data: expect.objectContaining({
        userId: "user-a",
        categoryId,
        sourceKind: "MANUAL",
        manualOverrideFields: [],
      }),
    }));

    const createdCategory = await createMobileCategory(
      request("/api/mobile/categories", "POST", { name: "Food", color: "#123456" }),
    );
    expect(createdCategory.status).toBe(201);
    expect(prisma.category.create).toHaveBeenCalledWith({
      data: { name: "Food", color: "#123456", userId: "user-a" },
    });

    const createdBudget = await createMobileBudget(
      request("/api/mobile/budgets", "POST", {
        categoryId,
        month: "2026-10",
        limit: 125,
      }),
    );
    expect(createdBudget.status).toBe(200);
    expect(prisma.budget.upsert).toHaveBeenCalledWith(expect.objectContaining({
      where: {
        userId_categoryId_monthStart: {
          userId: "user-a",
          categoryId,
          monthStart: new Date("2026-10-01T00:00:00.000Z"),
        },
      },
      create: expect.objectContaining({ userId: "user-a", categoryId }),
    }));
  });

  it("supports legacy and explicit account-balance payloads without trusting owner IDs", async () => {
    const legacy = await createMobileAccount(
      request("/api/mobile/financial-accounts", "POST", {
        name: "Checking",
        accountType: "CHECKING",
      }),
    );
    expect(legacy.status).toBe(201);
    expect(prisma.financialAccount.create).toHaveBeenLastCalledWith(expect.objectContaining({
      data: expect.objectContaining({ userId: "user-a" }),
    }));

    prisma.financialAccount.create.mockResolvedValueOnce({
      id: "claaaaaaaaaaaaaaaaaaaaaaaa",
      name: "Savings",
      accountType: "SAVINGS",
      openingBalance: { toString: () => "1200.50" },
      openingBalanceDate: new Date("2026-11-01T00:00:00.000Z"),
    });
    const response = await createMobileAccount(
      request("/api/mobile/financial-accounts", "POST", {
        name: "Savings",
        accountType: "SAVINGS",
        openingBalance: 1200.5,
        openingBalanceDate: "2026-11-01T00:00:00.000Z",
        userId: "attacker-controlled",
      }),
    );
    expect(response.status).toBe(400); // strict schema rejects client ownership fields
    const accepted = await createMobileAccount(
      request("/api/mobile/financial-accounts", "POST", {
        name: "Savings",
        accountType: "SAVINGS",
        openingBalance: 1200.5,
        openingBalanceDate: "2026-11-01T00:00:00.000Z",
      }),
    );
    expect(accepted.status).toBe(201);
    const json = await accepted.json();
    expect(json.account.openingBalance).toBe(1200.5);
    expect(json.account.openingBalanceDate).toBe("2026-11-01T00:00:00.000Z");
    expect(prisma.financialAccount.create).toHaveBeenLastCalledWith(expect.objectContaining({
      data: expect.objectContaining({
        userId: "user-a",
        openingBalanceDate: new Date("2026-11-01T00:00:00.000Z"),
      }),
    }));
  });

  it("returns only nullable opening-balance fields for legacy accounts", async () => {
    prisma.financialAccount.findMany.mockResolvedValueOnce([{
      id: "claaaaaaaaaaaaaaaaaaaaaaaa",
      name: "Old account",
      accountType: "OTHER",
      openingBalance: null,
      openingBalanceDate: null,
    }]);
    const response = await getMobileAccounts(request("/api/mobile/financial-accounts"));
    await expect(response.json()).resolves.toEqual({ accounts: [{
      id: "claaaaaaaaaaaaaaaaaaaaaaaa",
      name: "Old account",
      accountType: "OTHER",
      openingBalance: null,
      openingBalanceDate: null,
    }] });
  });

  it("rejects duplicate source hashes before creating another transaction", async () => {
    prisma.transaction.findFirst.mockResolvedValueOnce({ id: transactionId });
    const response = await createMobileTransaction(
      request("/api/mobile/transactions", "POST", {
        merchant: "Market",
        amount: 10,
        sourceReferenceHash: "a".repeat(64),
      }),
    );
    expect(response.status).toBe(409);
    expect(prisma.transaction.create).not.toHaveBeenCalled();
  });

  it("reads, updates, and deletes transactions with owner-scoped lookups", async () => {
    const readResponse = await getMobileTransaction(
      request(`/api/mobile/transactions/${transactionId}`),
      context(transactionId),
    );
    expect(readResponse.status).toBe(200);
    expect(prisma.transaction.findFirst).toHaveBeenCalledWith({
      where: { id: transactionId, userId: "user-a" },
      include: { category: true },
    });

    const patchResponse = await patchMobileTransaction(
      request(`/api/mobile/transactions/${transactionId}`, "PATCH", { merchant: "Store" }),
      context(transactionId),
    );
    expect(patchResponse.status).toBe(200);
    expect(prisma.transaction.findFirst).toHaveBeenCalledWith({
      where: { id: transactionId, userId: "user-a" },
    });
    expect(prisma.transaction.update).toHaveBeenCalledWith(expect.objectContaining({
      where: { id: transactionId },
      data: expect.objectContaining({
        sourceKind: "MANUAL",
        manualOverrideAt: expect.any(Date),
        manualOverrideFields: ["merchant"],
      }),
    }));

    const deleteResponse = await deleteMobileTransaction(
      request(`/api/mobile/transactions/${transactionId}`, "DELETE"),
      context(transactionId),
    );
    expect(deleteResponse.status).toBe(200);
    expect(prisma.transaction.deleteMany).toHaveBeenCalledWith({
      where: { id: transactionId, userId: "user-a" },
    });
  });

  it("updates and deletes budgets only within the authenticated user's scope", async () => {
    const patchResponse = await patchMobileBudget(
      request(`/api/mobile/budgets/${budgetId}`, "PATCH", {
        categoryId,
        month: "2026-10",
        limit: 150,
      }),
      context(budgetId),
    );
    expect(patchResponse.status).toBe(200);
    expect(prisma.budget.updateMany).toHaveBeenCalledWith(expect.objectContaining({
      where: { id: budgetId, userId: "user-a" },
    }));

    const deleteResponse = await deleteMobileBudget(
      request(`/api/mobile/budgets/${budgetId}`, "DELETE"),
      context(budgetId),
    );
    expect(deleteResponse.status).toBe(200);
    expect(prisma.budget.deleteMany).toHaveBeenCalledWith({
      where: { id: budgetId, userId: "user-a" },
    });
  });

  it("updates and deletes categories only within the authenticated user's scope", async () => {
    const patchResponse = await patchMobileCategory(
      request(`/api/mobile/categories/${categoryId}`, "PATCH", { name: "Dining" }),
      context(categoryId),
    );
    expect(patchResponse.status).toBe(200);
    expect(prisma.category.updateMany).toHaveBeenCalledWith({
      where: { id: categoryId, userId: "user-a" },
      data: { name: "Dining" },
    });

    const deleteResponse = await deleteMobileCategory(
      request(`/api/mobile/categories/${categoryId}`, "DELETE"),
      context(categoryId),
    );
    expect(deleteResponse.status).toBe(200);
    expect(prisma.category.deleteMany).toHaveBeenCalledWith({
      where: { id: categoryId, userId: "user-a" },
    });
  });

  it("rejects unauthorized requests before touching resource data", async () => {
    authenticate.mockResolvedValue(null);

    const response = await patchMobileTransaction(
      request(`/api/mobile/transactions/${transactionId}`, "PATCH", { merchant: "Store" }),
      context(transactionId),
    );

    expect(response.status).toBe(401);
    expect(prisma.transaction.updateMany).not.toHaveBeenCalled();
  });

  it("rejects invalid input and never accepts a caller-supplied user id", async () => {
    const invalidCategory = await createMobileCategory(
      request("/api/mobile/categories", "POST", { name: "Food", userId: "user-b" }),
    );
    expect(invalidCategory.status).toBe(400);
    expect(prisma.category.create).not.toHaveBeenCalled();

    const invalidBudget = await createMobileBudget(
      request("/api/mobile/budgets", "POST", {
        categoryId,
        month: "2026-13",
        limit: 0,
      }),
    );
    expect(invalidBudget.status).toBe(400);
    expect(prisma.budget.upsert).not.toHaveBeenCalled();
  });

  it("hides another user's transaction and reports ownership-aware missing mutations", async () => {
    prisma.transaction.findFirst.mockResolvedValue(null);
    const readResponse = await getMobileTransaction(
      request(`/api/mobile/transactions/${transactionId}`),
      context(transactionId),
    );
    expect(readResponse.status).toBe(404);
    expect(prisma.transaction.findFirst).toHaveBeenCalledWith({
      where: { id: transactionId, userId: "user-a" },
      include: { category: true },
    });

    prisma.budget.updateMany.mockResolvedValue({ count: 0 });
    const budgetResponse = await patchMobileBudget(
      request(`/api/mobile/budgets/${budgetId}`, "PATCH", {
        categoryId,
        month: "2026-10",
        limit: 150,
      }),
      context(budgetId),
    );
    expect(budgetResponse.status).toBe(404);
    expect(prisma.budget.updateMany).toHaveBeenCalledWith(expect.objectContaining({
      where: { id: budgetId, userId: "user-a" },
    }));

    prisma.category.deleteMany.mockResolvedValue({ count: 0 });
    const categoryResponse = await deleteMobileCategory(
      request(`/api/mobile/categories/${categoryId}`, "DELETE"),
      context(categoryId),
    );
    expect(categoryResponse.status).toBe(404);
    expect(prisma.category.deleteMany).toHaveBeenCalledWith({
      where: { id: categoryId, userId: "user-a" },
    });
  });
});
