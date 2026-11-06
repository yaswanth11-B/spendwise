import { beforeEach, describe, expect, it, vi } from "vitest";
import { Prisma } from "@prisma/client";

const { auth, hash, prisma, verify } = vi.hoisted(() => ({
  auth: vi.fn(),
  hash: vi.fn(),
  verify: vi.fn(),
  prisma: {
    user: { findUnique: vi.fn(), create: vi.fn() },
    transaction: {
      findMany: vi.fn(),
      findFirst: vi.fn(),
      create: vi.fn(),
      updateMany: vi.fn(),
      deleteMany: vi.fn(),
      groupBy: vi.fn(),
    },
    category: {
      findMany: vi.fn(),
      findFirst: vi.fn(),
      create: vi.fn(),
      updateMany: vi.fn(),
      deleteMany: vi.fn(),
    },
    budget: {
      findMany: vi.fn(),
      findFirst: vi.fn(),
      upsert: vi.fn(),
      updateMany: vi.fn(),
    },
    recurringExpense: { aggregate: vi.fn() },
  },
}));

vi.mock("@/auth", () => ({ auth }));
vi.mock("@/lib/prisma", () => ({ prisma }));
vi.mock("argon2", () => ({ default: { argon2id: 2, verify, hash } }));

import { authorizeCredentials } from "@/lib/credentials";
import { GET, PATCH, DELETE } from "@/app/api/transactions/[id]/route";
import {
  GET as getTransactions,
  POST as createTransaction,
} from "@/app/api/transactions/route";
import { GET as getCategories } from "@/app/api/categories/route";
import {
  PATCH as patchCategory,
  DELETE as deleteCategory,
} from "@/app/api/categories/[id]/route";
import {
  PATCH as patchBudget,
} from "@/app/api/budgets/[id]/route";
import { POST as createBudget } from "@/app/api/budgets/route";
import { GET as getDashboard } from "@/app/api/dashboard/route";
import { POST as register } from "@/app/api/auth/register/route";

const transactionId = `c${"a".repeat(24)}`;
const categoryId = `c${"b".repeat(24)}`;

describe("authentication and ownership boundaries", () => {
  beforeEach(() => {
    vi.clearAllMocks();
    auth.mockResolvedValue(null);
  });

  it("rejects unauthenticated API requests before querying private records", async () => {
    const response = await getTransactions(new Request("http://localhost/api/transactions"));

    expect(response.status).toBe(401);
    expect(prisma.transaction.findMany).not.toHaveBeenCalled();
  });

  it("rejects unauthenticated dashboard and budget reads", async () => {
    const dashboard = await getDashboard(new Request("http://localhost/api/dashboard?month=2026-10"));
    const budget = await (await import("@/app/api/budgets/route")).GET(
      new Request("http://localhost/api/budgets?month=2026-10"),
    );

    expect(dashboard.status).toBe(401);
    expect(budget.status).toBe(401);
    expect(prisma.budget.findMany).not.toHaveBeenCalled();
  });

  it("rejects malformed analytics queries and transaction input before database writes", async () => {
    auth.mockResolvedValue({ user: { id: "user-a" } });
    const invalidDashboard = await getDashboard(
      new Request("http://localhost/api/dashboard?month=2026-13"),
    );
    const invalidTransaction = await createTransaction(
      new Request("http://localhost/api/transactions", {
        method: "POST",
        headers: { origin: "http://localhost", "content-type": "application/json" },
        body: JSON.stringify({ merchant: "Coffee", amount: -10, type: "TRANSFER" }),
      }),
    );

    expect(invalidDashboard.status).toBe(400);
    expect(invalidTransaction.status).toBe(400);
    expect(prisma.transaction.create).not.toHaveBeenCalled();
    expect(prisma.transaction.findMany).not.toHaveBeenCalled();
  });

  it("authenticates a valid email and password without returning the password hash", async () => {
    prisma.user.findUnique.mockResolvedValue({
      id: "user-a",
      name: "Arjun Kumar",
      email: "arjun@example.com",
      passwordHash: "$argon2id$stored-hash",
    });
    verify.mockResolvedValue(true);

    await expect(
      authorizeCredentials({ email: "ARJUN@example.com", password: "StrongPassword123" }),
    ).resolves.toEqual({
      id: "user-a",
      name: "Arjun Kumar",
      email: "arjun@example.com",
    });
    expect(verify).toHaveBeenCalledWith("$argon2id$stored-hash", "StrongPassword123");
  });

  it("hashes registration passwords before persisting the user", async () => {
    hash.mockResolvedValue("$argon2id$hashed");
    prisma.user.create.mockResolvedValue({
      id: "user-a",
      name: "Arjun Kumar",
      email: "arjun@example.com",
      createdAt: new Date("2026-10-20T00:00:00.000Z"),
    });
    const response = await register(
      new Request("http://localhost/api/auth/register", {
        method: "POST",
        headers: { origin: "http://localhost", "content-type": "application/json" },
        body: JSON.stringify({
          name: "Arjun Kumar",
          email: "ARJUN@example.com",
          password: "StrongPassword123",
        }),
      }),
    );

    expect(response.status).toBe(201);
    expect(hash).toHaveBeenCalledWith(
      "StrongPassword123",
      expect.objectContaining({ type: 2 }),
    );
    expect(prisma.user.create).toHaveBeenCalledWith(
      expect.objectContaining({
        data: expect.objectContaining({
          email: "arjun@example.com",
          passwordHash: "$argon2id$hashed",
        }),
      }),
    );
    expect(await response.json()).toEqual({ success: true });
  });

  it("returns the same public registration result for an existing email", async () => {
    hash.mockResolvedValue("$argon2id$hashed");
    prisma.user.create.mockRejectedValue(
      new Prisma.PrismaClientKnownRequestError("Unique constraint failed", {
        code: "P2002",
        clientVersion: "7.10.1",
      }),
    );

    const response = await register(
      new Request("http://localhost/api/auth/register", {
        method: "POST",
        headers: { origin: "http://localhost", "content-type": "application/json" },
        body: JSON.stringify({
          name: "Taylor Example",
          email: "taylor@example.com",
          password: "StrongPassword123",
        }),
      }),
    );

    expect(response.status).toBe(201);
    expect(await response.json()).toEqual({ success: true });
  });

  it("uses a generic result for invalid credentials", async () => {
    prisma.user.findUnique.mockResolvedValue(null);

    await expect(
      authorizeCredentials({ email: "unknown@example.com", password: "incorrect" }),
    ).resolves.toBeNull();
    expect(verify).not.toHaveBeenCalled();
  });

  it("scopes transaction reads, updates, and deletes to the authenticated owner", async () => {
    auth.mockResolvedValue({ user: { id: "user-a" } });
    prisma.transaction.findFirst.mockResolvedValue(null);
    prisma.transaction.updateMany.mockResolvedValue({ count: 0 });
    prisma.transaction.deleteMany.mockResolvedValue({ count: 0 });

    const context = { params: Promise.resolve({ id: transactionId }) };
    const request = () =>
      new Request(`http://localhost/api/transactions/${transactionId}`, {
        method: "PATCH",
        headers: { origin: "http://localhost", "content-type": "application/json" },
        body: JSON.stringify({ merchant: "Changed" }),
      });

    expect((await GET(request(), context)).status).toBe(404);
    expect(prisma.transaction.findFirst).toHaveBeenCalledWith(
      expect.objectContaining({ where: { id: transactionId, userId: "user-a" } }),
    );

    expect((await PATCH(request(), context)).status).toBe(404);
    expect(prisma.transaction.updateMany).toHaveBeenCalledWith(
      expect.objectContaining({ where: { id: transactionId, userId: "user-a" } }),
    );

    expect((await DELETE(request(), context)).status).toBe(404);
    expect(prisma.transaction.deleteMany).toHaveBeenCalledWith({
      where: { id: transactionId, userId: "user-a" },
    });
  });

  it("assigns new transactions to the session user and rejects client-supplied ownership", async () => {
    auth.mockResolvedValue({ user: { id: "user-a" } });
    prisma.transaction.create.mockResolvedValue({
      id: transactionId,
      userId: "user-a",
      merchant: "Coffee",
      amount: 4.5,
      categoryId: null,
      category: null,
    });

    const response = await createTransaction(
      new Request("http://localhost/api/transactions", {
        method: "POST",
        headers: { origin: "http://localhost", "content-type": "application/json" },
        body: JSON.stringify({ merchant: "Coffee", amount: 4.5, userId: "user-b" }),
      }),
    );
    expect(response.status).toBe(400);
    expect(prisma.transaction.create).not.toHaveBeenCalled();

    const ownedResponse = await createTransaction(
      new Request("http://localhost/api/transactions", {
        method: "POST",
        headers: { origin: "http://localhost", "content-type": "application/json" },
        body: JSON.stringify({ merchant: "Coffee", amount: 4.5 }),
      }),
    );
    expect(ownedResponse.status).toBe(201);
    expect(ownedResponse.headers.get("cache-control")).toContain("no-store");
    expect(prisma.transaction.create).toHaveBeenCalledWith(
      expect.objectContaining({
        data: expect.objectContaining({ userId: "user-a", merchant: "Coffee" }),
      }),
    );
  });

  it("scopes category listings to the authenticated owner", async () => {
    auth.mockResolvedValue({ user: { id: "user-b" } });
    prisma.category.findMany.mockResolvedValue([]);

    expect((await getCategories()).status).toBe(200);
    expect(prisma.category.findMany).toHaveBeenCalledWith({
      where: { userId: "user-b" },
      orderBy: { name: "asc" },
    });
  });

  it("scopes category updates and deletes to the authenticated owner", async () => {
    auth.mockResolvedValue({ user: { id: "user-b" } });
    prisma.category.updateMany.mockResolvedValue({ count: 0 });
    prisma.category.deleteMany.mockResolvedValue({ count: 0 });
    const context = { params: Promise.resolve({ id: categoryId }) };
    const patchRequest = new Request(`http://localhost/api/categories/${categoryId}`, {
      method: "PATCH",
      headers: { origin: "http://localhost", "content-type": "application/json" },
      body: JSON.stringify({ name: "Travel" }),
    });
    const deleteRequest = new Request(`http://localhost/api/categories/${categoryId}`, {
      method: "DELETE",
      headers: { origin: "http://localhost" },
    });

    expect((await patchCategory(patchRequest, context)).status).toBe(404);
    expect(prisma.category.updateMany).toHaveBeenCalledWith(
      expect.objectContaining({ where: { id: categoryId, userId: "user-b" } }),
    );
    expect((await deleteCategory(deleteRequest, context)).status).toBe(404);
    expect(prisma.category.deleteMany).toHaveBeenCalledWith({
      where: { id: categoryId, userId: "user-b" },
    });
  });

  it("creates budgets only for a category owned by the session user", async () => {
    auth.mockResolvedValue({ user: { id: "user-a" } });
    prisma.category.findFirst.mockResolvedValue({ id: categoryId });
    prisma.budget.upsert.mockResolvedValue({
      id: "budget-a",
      userId: "user-a",
      categoryId,
      monthStart: new Date("2026-10-01T00:00:00.000Z"),
      limit: 500,
    });
    const response = await createBudget(
      new Request("http://localhost/api/budgets", {
        method: "POST",
        headers: { origin: "http://localhost", "content-type": "application/json" },
        body: JSON.stringify({ categoryId, month: "2026-10", limit: 500 }),
      }),
    );

    expect(response.status).toBe(200);
    expect(prisma.category.findFirst).toHaveBeenCalledWith({
      where: { id: categoryId, userId: "user-a" },
      select: { id: true },
    });
    expect(prisma.budget.upsert).toHaveBeenCalledWith(
      expect.objectContaining({
        where: {
          userId_categoryId_monthStart: {
            userId: "user-a",
            categoryId,
            monthStart: new Date("2026-10-01T00:00:00.000Z"),
          },
        },
      }),
    );
  });

  it("does not update a budget owned by another user", async () => {
    auth.mockResolvedValue({ user: { id: "user-a" } });
    prisma.category.findFirst.mockResolvedValue({ id: categoryId });
    prisma.budget.updateMany.mockResolvedValue({ count: 0 });
    const response = await patchBudget(
      new Request("http://localhost/api/budgets/budget-a", {
        method: "PATCH",
        headers: { origin: "http://localhost", "content-type": "application/json" },
        body: JSON.stringify({ categoryId, month: "2026-10", limit: 600 }),
      }),
      { params: Promise.resolve({ id: `c${"d".repeat(24)}` }) },
    );

    expect(response.status).toBe(404);
    expect(prisma.budget.updateMany).toHaveBeenCalledWith(
      expect.objectContaining({
        where: { id: `c${"d".repeat(24)}`, userId: "user-a" },
      }),
    );
  });

  it("returns refreshed analytics from persisted transaction changes", async () => {
    auth.mockResolvedValue({ user: { id: "user-a" } });
    const income = {
      id: "income-a",
      merchant: "Salary",
      amount: 1000,
      date: new Date("2026-10-03T12:00:00.000Z"),
      type: "INCOME",
      reviewStatus: "CONFIRMED",
      categoryId: null,
      category: null,
    };
    prisma.transaction.findMany.mockResolvedValue([income]);
    prisma.transaction.groupBy.mockResolvedValue([{ type: "INCOME", _sum: { amount: 1000 } }]);
    prisma.budget.findMany.mockResolvedValue([]);
    prisma.category.findMany.mockResolvedValue([]);
    prisma.recurringExpense.aggregate.mockResolvedValue({
      _count: { _all: 0 },
      _sum: { amount: null },
    });
    const request = () =>
      getDashboard(new Request("http://localhost/api/dashboard?month=2026-10"));

    const before = await request();
    expect((await before.json()).income).toBe(1000);

    prisma.transaction.findMany.mockResolvedValue([
      income,
      {
        ...income,
        id: "expense-a",
        merchant: "Groceries",
        amount: 250,
        type: "EXPENSE",
        categoryId,
      },
    ]);
    const after = await request();
    expect((await after.json()).expenses).toBe(250);
    expect(prisma.transaction.findMany).toHaveBeenLastCalledWith(
      expect.objectContaining({
        where: {
          userId: "user-a",
          reviewStatus: "CONFIRMED",
          date: expect.any(Object),
        },
      }),
    );
  });
});
