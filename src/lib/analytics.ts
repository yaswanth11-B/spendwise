import { Prisma, type Budget, type Category, type Transaction, type TransactionType } from "@prisma/client";
import { prisma } from "@/lib/prisma";

type AnalyticsTransaction = Pick<
  Transaction,
  "id" | "merchant" | "amount" | "date" | "type" | "categoryId" | "reviewStatus"
> & {
  category: Pick<Category, "id" | "name" | "color"> | null;
};

type AnalyticsBudget = Pick<Budget, "id" | "categoryId" | "limit"> & {
  category: Pick<Category, "id" | "name" | "color">;
};

export type DashboardAnalytics = {
  month: string;
  income: number;
  expenses: number;
  balance: number;
  savingsRate: number;
  trend: { month: string; income: number; expenses: number }[];
  categories: { id: string | null; name: string; color: string; value: number }[];
  categoryOptions: { id: string; name: string; color: string }[];
  budgets: {
    id: string;
    categoryId: string;
    category: string;
    color: string;
    limit: number;
    spent: number;
    remaining: number;
    percentage: number;
  }[];
  transactions: {
    id: string;
    merchant: string;
    amount: number;
    type: TransactionType;
    date: string;
    category: string;
    color: string;
  }[];
};

function monthKey(date: Date) {
  return `${date.getUTCFullYear()}-${String(date.getUTCMonth() + 1).padStart(2, "0")}`;
}

export function monthBounds(month: string) {
  const [year, monthNumber] = month.split("-").map(Number);
  const start = new Date(Date.UTC(year, monthNumber - 1, 1));
  const end = new Date(Date.UTC(year, monthNumber, 1));
  return { start, end };
}

function amount(value: unknown) {
  return Number(value);
}

function decimal(value: unknown) {
  return new Prisma.Decimal(String(value ?? 0));
}

export function calculateDashboardAnalytics({
  month,
  transactions,
  lifetimeTotals,
  budgets,
  categoryOptions,
}: {
  month: string;
  transactions: AnalyticsTransaction[];
  lifetimeTotals: { type: TransactionType; amount: unknown }[];
  budgets: AnalyticsBudget[];
  categoryOptions: Pick<Category, "id" | "name" | "color">[];
}): DashboardAnalytics {
  const { start, end } = monthBounds(month);
  const confirmedTransactions = transactions.filter(
    (transaction) => transaction.reviewStatus === "CONFIRMED",
  );
  const currentMonthTransactions = confirmedTransactions.filter(
    (transaction) => transaction.date >= start && transaction.date < end,
  );
  const income = currentMonthTransactions
    .filter((transaction) => transaction.type === "INCOME")
    .reduce((total, transaction) => total.plus(transaction.amount), new Prisma.Decimal(0))
    .toNumber();
  const expenses = currentMonthTransactions
    .filter((transaction) => transaction.type === "EXPENSE")
    .reduce((total, transaction) => total.plus(transaction.amount), new Prisma.Decimal(0))
    .toNumber();
  const totalsByMonth = new Map<string, { income: Prisma.Decimal; expenses: Prisma.Decimal }>();
  const categoryTotals = new Map<string, { name: string; color: string; value: Prisma.Decimal }>();

  for (let offset = 11; offset >= 0; offset -= 1) {
    const date = new Date(Date.UTC(start.getUTCFullYear(), start.getUTCMonth() - offset, 1));
    totalsByMonth.set(monthKey(date), {
      income: new Prisma.Decimal(0),
      expenses: new Prisma.Decimal(0),
    });
  }

  for (const transaction of confirmedTransactions) {
    const key = monthKey(transaction.date);
    const monthTotal = totalsByMonth.get(key);
    if (monthTotal) {
      const key = transaction.type === "INCOME" ? "income" : "expenses";
      monthTotal[key] = monthTotal[key].plus(transaction.amount);
    }

    if (
      transaction.type === "EXPENSE" &&
      transaction.date >= start &&
      transaction.date < end
    ) {
      const id = transaction.categoryId ?? "uncategorized";
      const category = categoryTotals.get(id) ?? {
        name: transaction.category?.name ?? "Uncategorized",
        color: transaction.category?.color ?? "#dce5df",
        value: new Prisma.Decimal(0),
      };
      category.value = category.value.plus(transaction.amount);
      categoryTotals.set(id, category);
    }
  }

  const allIncome = lifetimeTotals
    .filter((total) => total.type === "INCOME")
    .reduce((sum, total) => sum.plus(decimal(total.amount)), new Prisma.Decimal(0));
  const allExpenses = lifetimeTotals
    .filter((total) => total.type === "EXPENSE")
    .reduce((sum, total) => sum.plus(decimal(total.amount)), new Prisma.Decimal(0));

  return {
    month,
    income,
    expenses,
    balance: allIncome.minus(allExpenses).toNumber(),
    savingsRate: income > 0 ? ((income - expenses) / income) * 100 : 0,
    trend: Array.from(totalsByMonth, ([key, values]) => ({
      month: key,
      income: values.income.toNumber(),
      expenses: values.expenses.toNumber(),
    })),
    categories: Array.from(categoryTotals, ([id, category]) => ({
      id: id === "uncategorized" ? null : id,
      name: category.name,
      color: category.color,
      value: category.value.toNumber(),
    })).sort((first, second) => second.value - first.value),
    categoryOptions,
    budgets: budgets.map((budget) => {
      const limitDecimal = decimal(budget.limit);
      const spentDecimal = categoryTotals.get(budget.categoryId)?.value ?? new Prisma.Decimal(0);
      const limit = limitDecimal.toNumber();
      const spent = spentDecimal.toNumber();
      return {
        id: budget.id,
        categoryId: budget.categoryId,
        category: budget.category.name,
        color: budget.category.color,
        limit,
        spent,
        remaining: limitDecimal.minus(spentDecimal).toNumber(),
        percentage: limitDecimal.greaterThan(0)
          ? spentDecimal.dividedBy(limitDecimal).times(100).toNumber()
          : 0,
      };
    }),
    transactions: confirmedTransactions.slice(0, 8).map((transaction) => ({
      id: transaction.id,
      merchant: transaction.merchant,
      amount: amount(transaction.amount),
      type: transaction.type,
      date: transaction.date.toISOString(),
      category: transaction.category?.name ?? "Uncategorized",
      color: transaction.category?.color ?? "#dce5df",
    })),
  };
}

export async function getDashboardAnalytics(userId: string, month: string) {
  const { start } = monthBounds(month);
  const startOfTrend = new Date(Date.UTC(start.getUTCFullYear(), start.getUTCMonth() - 11, 1));
  const { end } = monthBounds(month);
  const [transactions, lifetimeTotals, budgets, categoryOptions] = await Promise.all([
    prisma.transaction.findMany({
      where: { userId, reviewStatus: "CONFIRMED", date: { gte: startOfTrend, lt: end } },
      select: {
        id: true,
        merchant: true,
        amount: true,
        date: true,
        type: true,
        reviewStatus: true,
        categoryId: true,
        category: { select: { id: true, name: true, color: true } },
      },
      orderBy: { date: "desc" },
    }),
    prisma.transaction.groupBy({
      by: ["type"],
      where: { userId, reviewStatus: "CONFIRMED", date: { lt: end } },
      _sum: { amount: true },
    }),
    prisma.budget.findMany({
      where: { userId, monthStart: start },
      select: {
        id: true,
        categoryId: true,
        limit: true,
        category: { select: { id: true, name: true, color: true } },
      },
      orderBy: { category: { name: "asc" } },
    }),
    prisma.category.findMany({
      where: { userId },
      select: { id: true, name: true, color: true },
      orderBy: { name: "asc" },
    }),
  ]);

  return calculateDashboardAnalytics({
    month,
    transactions,
    lifetimeTotals: lifetimeTotals.map((total) => ({
      type: total.type,
      amount: total._sum.amount ?? 0,
    })),
    budgets,
    categoryOptions,
  });
}
