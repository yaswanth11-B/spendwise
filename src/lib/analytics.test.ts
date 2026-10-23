import { Prisma, type TransactionType } from "@prisma/client";
import { describe, expect, it, vi } from "vitest";
import { calculateDashboardAnalytics, monthBounds } from "@/lib/analytics";
import { budgetUpsertSchema, transactionCreateSchema } from "@/lib/validation";

vi.mock("@/lib/prisma", () => ({ prisma: {} }));

const foodCategory = {
  id: `c${"a".repeat(24)}`,
  name: "Food & dining",
  color: "#79a995",
};

const shoppingCategory = {
  id: `c${"b".repeat(24)}`,
  name: "Shopping",
  color: "#edbb73",
};

function transaction({
  id,
  date,
  amount,
  type,
  category = foodCategory,
}: {
  id: string;
  date: string;
  amount: number;
  type: TransactionType;
  category?: typeof foodCategory | null;
}) {
  return {
    id,
    merchant: id,
    amount: new Prisma.Decimal(amount),
    date: new Date(date),
    type,
    categoryId: category?.id ?? null,
    category,
  };
}

describe("dashboard analytics calculations", () => {
  it("uses UTC month boundaries with an exclusive next-month end", () => {
    expect(monthBounds("2026-10")).toEqual({
      start: new Date("2026-10-01T00:00:00.000Z"),
      end: new Date("2026-11-01T00:00:00.000Z"),
    });
  });

  it("calculates period income, expenses, net balance, rate, trends, and category totals", () => {
    const result = calculateDashboardAnalytics({
      month: "2026-10",
      transactions: [
        transaction({ id: "salary", date: "2026-10-05T11:00:00.000Z", amount: 5000, type: "INCOME" }),
        transaction({ id: "groceries", date: "2026-10-06T11:00:00.000Z", amount: 750, type: "EXPENSE" }),
        transaction({ id: "dinner", date: "2026-10-07T11:00:00.000Z", amount: 450, type: "EXPENSE" }),
        transaction({ id: "last-month", date: "2026-09-30T23:59:00.000Z", amount: 1000, type: "EXPENSE", category: shoppingCategory }),
      ],
      lifetimeTotals: [
        { type: "INCOME", amount: new Prisma.Decimal(20000) },
        { type: "EXPENSE", amount: new Prisma.Decimal(6000) },
      ],
      budgets: [],
      categoryOptions: [foodCategory, shoppingCategory],
    });

    expect(result.income).toBe(5000);
    expect(result.expenses).toBe(1200);
    expect(result.balance).toBe(14000);
    expect(result.savingsRate).toBeCloseTo(76);
    expect(result.categories).toEqual([
      { id: foodCategory.id, name: foodCategory.name, color: foodCategory.color, value: 1200 },
    ]);
    expect(result.trend.at(-1)).toEqual({ month: "2026-10", income: 5000, expenses: 1200 });
    expect(result.trend).toHaveLength(12);
  });

  it("calculates budget usage from expense transactions, including overspending", () => {
    const result = calculateDashboardAnalytics({
      month: "2026-10",
      transactions: [
        transaction({ id: "expense", date: "2026-10-03T12:00:00.000Z", amount: 125, type: "EXPENSE" }),
        transaction({ id: "income", date: "2026-10-04T12:00:00.000Z", amount: 500, type: "INCOME" }),
      ],
      lifetimeTotals: [],
      budgets: [
        {
          id: "budget-a",
          categoryId: foodCategory.id,
          limit: new Prisma.Decimal(100),
          category: foodCategory,
        },
      ],
      categoryOptions: [foodCategory],
    });

    expect(result.budgets[0]).toMatchObject({
      limit: 100,
      spent: 125,
      remaining: -25,
      percentage: 125,
    });
  });

  it("calculates zero savings rate when the period has no income", () => {
    const result = calculateDashboardAnalytics({
      month: "2026-10",
      transactions: [],
      lifetimeTotals: [],
      budgets: [],
      categoryOptions: [],
    });
    expect(result.savingsRate).toBe(0);
    expect(result.income).toBe(0);
  });

  it("keeps decimal currency sums exact to paise precision", () => {
    const result = calculateDashboardAnalytics({
      month: "2026-10",
      transactions: [
        transaction({ id: "one", date: "2026-10-03T12:00:00.000Z", amount: 0.1, type: "EXPENSE" }),
        transaction({ id: "two", date: "2026-10-04T12:00:00.000Z", amount: 0.2, type: "EXPENSE" }),
      ],
      lifetimeTotals: [],
      budgets: [],
      categoryOptions: [foodCategory],
    });
    expect(result.expenses).toBe(0.3);
    expect(result.categories[0].value).toBe(0.3);
  });

  it("rejects invalid transaction types, non-paise amounts, and malformed budget months", () => {
    expect(transactionCreateSchema.safeParse({
      merchant: "Coffee",
      amount: 10,
      type: "TRANSFER",
    }).success).toBe(false);
    expect(transactionCreateSchema.safeParse({
      merchant: "Coffee",
      amount: 10.001,
      type: "EXPENSE",
    }).success).toBe(false);
    expect(budgetUpsertSchema.safeParse({
      categoryId: foodCategory.id,
      month: "2026-13",
      limit: 100,
    }).success).toBe(false);
  });
});
