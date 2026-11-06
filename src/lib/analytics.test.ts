import { Prisma, type TransactionClassification, type TransactionType } from "@prisma/client";
import { describe, expect, it, vi } from "vitest";
import { calculateDashboardAnalytics, getDashboardAnalytics, monthBounds } from "@/lib/analytics";
import { budgetUpsertSchema, transactionCreateSchema } from "@/lib/validation";

const { prismaMock } = vi.hoisted(() => ({
  prismaMock: {
    transaction: { findMany: vi.fn(), groupBy: vi.fn() },
    budget: { findMany: vi.fn() },
    category: { findMany: vi.fn() },
    recurringExpense: { aggregate: vi.fn() },
  },
}));
vi.mock("@/lib/prisma", () => ({ prisma: prismaMock }));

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
  classification = "PAYMENT",
  reviewStatus = "CONFIRMED",
  category = foodCategory,
}: {
  id: string;
  date: string;
  amount: number;
  type: TransactionType;
  classification?: TransactionClassification;
  reviewStatus?: "CONFIRMED" | "NEEDS_REVIEW" | "REJECTED";
  category?: typeof foodCategory | null;
}) {
  return {
    id,
    merchant: id,
    amount: new Prisma.Decimal(amount),
    date: new Date(date),
    type,
    classification,
    reviewStatus,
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
        { type: "INCOME", classification: "PAYMENT", amount: new Prisma.Decimal(20000) },
        { type: "EXPENSE", classification: "PAYMENT", amount: new Prisma.Decimal(6000) },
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

  it("excludes transfers, nets refunds and reversals, and ignores unresolved rows", () => {
    const result = calculateDashboardAnalytics({
      month: "2026-10",
      transactions: [
        transaction({ id: "payroll", date: "2026-10-02T12:00:00.000Z", amount: 5000, type: "INCOME" }),
        transaction({ id: "purchase", date: "2026-10-03T12:00:00.000Z", amount: 750, type: "EXPENSE" }),
        transaction({
          id: "refund",
          date: "2026-10-04T12:00:00.000Z",
          amount: 100,
          type: "INCOME",
          classification: "REFUND",
        }),
        transaction({
          id: "reversal",
          date: "2026-10-05T12:00:00.000Z",
          amount: 50,
          type: "EXPENSE",
          classification: "REVERSAL",
        }),
        transaction({
          id: "transfer",
          date: "2026-10-06T12:00:00.000Z",
          amount: 2000,
          type: "EXPENSE",
          classification: "TRANSFER",
        }),
        transaction({
          id: "pending",
          date: "2026-10-07T12:00:00.000Z",
          amount: 900,
          type: "INCOME",
          reviewStatus: "NEEDS_REVIEW",
        }),
        transaction({
          id: "rejected",
          date: "2026-10-08T12:00:00.000Z",
          amount: 1000,
          type: "EXPENSE",
          reviewStatus: "REJECTED",
        }),
      ],
      lifetimeTotals: [
        { type: "INCOME", classification: "PAYMENT", amount: 5000 },
        { type: "INCOME", classification: "REFUND", amount: 100 },
        { type: "EXPENSE", classification: "PAYMENT", amount: 750 },
        { type: "EXPENSE", classification: "REVERSAL", amount: 50 },
        { type: "EXPENSE", classification: "TRANSFER", amount: 2000 },
      ],
      budgets: [],
      categoryOptions: [foodCategory],
    });

    expect(result).toMatchObject({
      income: 5000,
      expenses: 600,
      balance: 4400,
      trend: expect.arrayContaining([
        { month: "2026-10", income: 5000, expenses: 600 },
      ]),
      categories: [
        { id: foodCategory.id, name: foodCategory.name, color: foodCategory.color, value: 600 },
      ],
    });
  });

  it("builds confirmed-data spending and budget insights", () => {
    const result = calculateDashboardAnalytics({
      month: "2026-10",
      transactions: [
        transaction({ id: "food", date: "2026-10-03T12:00:00.000Z", amount: 125, type: "EXPENSE" }),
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
      upcomingRecurring: { count: 2, amount: 800 },
    });

    expect(result.insights[0]).toMatchObject({
      title: `Your top category is ${foodCategory.name}`,
      description: expect.stringContaining("₹125"),
    });
    expect(result.insights[1]).toMatchObject({
      title: `${foodCategory.name} is over budget`,
      description: expect.stringContaining("₹25"),
      href: "#budgets",
    });
    expect(result.insights[1].description).toContain(
      "2 active recurring payment(s) have their next due date in the next 30 days",
    );
  });

  it("flags a large expense only against enough confirmed 90-day history", () => {
    const result = calculateDashboardAnalytics({
      month: "2026-10",
      transactions: [
        transaction({ id: "baseline-one", date: "2026-07-10T12:00:00.000Z", amount: 100, type: "EXPENSE" }),
        transaction({ id: "baseline-two", date: "2026-08-10T12:00:00.000Z", amount: 200, type: "EXPENSE" }),
        transaction({ id: "baseline-three", date: "2026-09-10T12:00:00.000Z", amount: 300, type: "EXPENSE" }),
        transaction({ id: "large-expense", date: "2026-10-03T12:00:00.000Z", amount: 1000, type: "EXPENSE" }),
      ],
      lifetimeTotals: [],
      budgets: [],
      categoryOptions: [foodCategory],
    });

    expect(result.insights[0]).toMatchObject({
      title: "Potentially unusual expense",
      description: expect.stringContaining("3× the median of 3 confirmed expenses"),
      metric: "5.0× MEDIAN",
    });
  });

  it("does not claim an unusual expense without three prior confirmed expenses", () => {
    const result = calculateDashboardAnalytics({
      month: "2026-10",
      transactions: [
        transaction({ id: "baseline-one", date: "2026-09-10T12:00:00.000Z", amount: 100, type: "EXPENSE" }),
        transaction({ id: "baseline-two", date: "2026-09-20T12:00:00.000Z", amount: 200, type: "EXPENSE" }),
        transaction({ id: "large-expense", date: "2026-10-03T12:00:00.000Z", amount: 5000, type: "EXPENSE" }),
      ],
      lifetimeTotals: [],
      budgets: [],
      categoryOptions: [foodCategory],
    });

    expect(result.insights[0].title).toBe(`Your top category is ${foodCategory.name}`);
  });

  it("excludes NEEDS_REVIEW transactions from confirmed accounting while retaining CONFIRMED ones", () => {
    const result = calculateDashboardAnalytics({
      month: "2026-10",
      transactions: [
        transaction({ id: "confirmed-income", date: "2026-10-02T12:00:00.000Z", amount: 1000, type: "INCOME" }),
        transaction({ id: "confirmed-expense", date: "2026-10-03T12:00:00.000Z", amount: 100, type: "EXPENSE" }),
        transaction({ id: "review-income", date: "2026-10-04T12:00:00.000Z", amount: 800, type: "INCOME", reviewStatus: "NEEDS_REVIEW" }),
        transaction({ id: "review-expense", date: "2026-10-05T12:00:00.000Z", amount: 50, type: "EXPENSE", reviewStatus: "NEEDS_REVIEW" }),
      ],
      lifetimeTotals: [
        { type: "INCOME", classification: "PAYMENT", amount: new Prisma.Decimal(1000) },
        { type: "EXPENSE", classification: "PAYMENT", amount: new Prisma.Decimal(100) },
      ],
      budgets: [
        {
          id: "budget-a",
          categoryId: foodCategory.id,
          limit: new Prisma.Decimal(200),
          category: foodCategory,
        },
      ],
      categoryOptions: [foodCategory],
    });

    expect(result).toMatchObject({
      income: 1000,
      expenses: 100,
      balance: 900,
      trend: expect.arrayContaining([
        { month: "2026-10", income: 1000, expenses: 100 },
      ]),
      categories: [
        { id: foodCategory.id, name: foodCategory.name, color: foodCategory.color, value: 100 },
      ],
      budgets: [{ spent: 100, remaining: 100, percentage: 50 }],
    });
    expect(result.transactions.map(({ id }) => id)).toEqual(["confirmed-income", "confirmed-expense"]);
  });

  it("queries only CONFIRMED transactions for dashboard totals and trends", async () => {
    prismaMock.transaction.findMany.mockResolvedValue([]);
    prismaMock.transaction.groupBy.mockResolvedValue([]);
    prismaMock.budget.findMany.mockResolvedValue([]);
    prismaMock.category.findMany.mockResolvedValue([]);
    prismaMock.recurringExpense.aggregate.mockResolvedValue({
      _count: { _all: 0 },
      _sum: { amount: null },
    });

    await getDashboardAnalytics("user-a", "2026-10");

    expect(prismaMock.transaction.findMany).toHaveBeenCalledWith(
      expect.objectContaining({
        where: expect.objectContaining({ userId: "user-a", reviewStatus: "CONFIRMED" }),
      }),
    );
    expect(prismaMock.transaction.groupBy).toHaveBeenCalledWith(
      expect.objectContaining({
        where: expect.objectContaining({ userId: "user-a", reviewStatus: "CONFIRMED" }),
      }),
    );
    expect(prismaMock.recurringExpense.aggregate).toHaveBeenCalledWith(
      expect.objectContaining({
        where: expect.objectContaining({ userId: "user-a", isActive: true }),
      }),
    );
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

  it("requires distinct owned-account identifiers and a purpose for transfers", () => {
    const base = {
      merchant: "Account transfer",
      amount: 100,
      type: "EXPENSE" as const,
      classification: "TRANSFER" as const,
    };
    expect(transactionCreateSchema.safeParse(base).success).toBe(false);
    expect(transactionCreateSchema.safeParse({
      ...base,
      sourceAccountId: `c${"a".repeat(24)}`,
      destinationAccountId: `c${"a".repeat(24)}`,
      transferPurpose: "SAVINGS",
    }).success).toBe(false);
    expect(transactionCreateSchema.safeParse({
      ...base,
      sourceAccountId: `c${"a".repeat(24)}`,
      destinationAccountId: `c${"b".repeat(24)}`,
      transferPurpose: "SAVINGS",
    }).success).toBe(true);
  });

  it("requires original-payment linkage for refunds and reversals", () => {
    expect(transactionCreateSchema.safeParse({
      merchant: "Refund",
      amount: 25,
      type: "INCOME",
      classification: "REFUND",
    }).success).toBe(false);
    expect(transactionCreateSchema.safeParse({
      merchant: "Reversal",
      amount: 25,
      type: "EXPENSE",
      classification: "REVERSAL",
      reversalOfId: `c${"a".repeat(24)}`,
    }).success).toBe(true);
  });
});
