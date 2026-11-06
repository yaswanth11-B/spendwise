import { Prisma, type Budget, type Category, type Transaction, type TransactionType } from "@prisma/client";
import { prisma } from "@/lib/prisma";

type AnalyticsTransaction = Pick<
  Transaction,
  "id" | "merchant" | "amount" | "date" | "type" | "classification" | "categoryId" | "reviewStatus"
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
  upcomingRecurring: {
    count: number;
    amount: number;
  };
  insights: DashboardInsight[];
};

export type DashboardInsight = {
  eyebrow: string;
  title: string;
  description: string;
  metric: string;
  icon: "sparkles" | "shopping" | "activity";
  tone: "mint" | "peach";
  href: "#transactions" | "#budgets";
};

const MINIMUM_OUTLIER_AMOUNT = 1_000;
const OUTLIER_MEDIAN_MULTIPLIER = 3;
const MINIMUM_BASELINE_EXPENSES = 3;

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

function formatInsightAmount(value: number) {
  return `₹${value.toLocaleString("en-IN", { maximumFractionDigits: 2 })}`;
}

function median(values: number[]) {
  const sorted = [...values].sort((first, second) => first - second);
  const middle = Math.floor(sorted.length / 2);
  return sorted.length % 2 === 0
    ? (sorted[middle - 1] + sorted[middle]) / 2
    : sorted[middle];
}

function buildInsights({
  month,
  expenses,
  categories,
  budgets,
  trend,
  confirmedTransactions,
  upcomingRecurring,
}: {
  month: string;
  expenses: number;
  categories: DashboardAnalytics["categories"];
  budgets: DashboardAnalytics["budgets"];
  trend: DashboardAnalytics["trend"];
  confirmedTransactions: AnalyticsTransaction[];
  upcomingRecurring: { count: number; amount: number };
}): DashboardInsight[] {
  const { start, end } = monthBounds(month);
  const baselineStart = new Date(start.getTime() - 90 * 24 * 60 * 60 * 1000);
  const baselineExpenses = confirmedTransactions
    .filter((transaction) =>
      transaction.type === "EXPENSE" &&
      transaction.classification === "PAYMENT" &&
      transaction.date >= baselineStart &&
      transaction.date < start)
    .map((transaction) => amount(transaction.amount));
  const baselineMedian = baselineExpenses.length >= MINIMUM_BASELINE_EXPENSES
    ? median(baselineExpenses)
    : null;
  const outlier = baselineMedian === null
    ? null
    : confirmedTransactions
      .filter((transaction) =>
        transaction.type === "EXPENSE" &&
        transaction.classification === "PAYMENT" &&
        transaction.date >= start &&
        transaction.date < end &&
        amount(transaction.amount) >= Math.max(
          MINIMUM_OUTLIER_AMOUNT,
          baselineMedian * OUTLIER_MEDIAN_MULTIPLIER,
        ))
      .sort((first, second) => amount(second.amount) - amount(first.amount))[0] ?? null;

  const category = categories[0];
  const previousMonth = new Date(Date.UTC(
    start.getUTCFullYear(),
    start.getUTCMonth() - 1,
    1,
  ));
  const previousTrend = trend.find((entry) => entry.month === monthKey(previousMonth));
  const spendingChange = previousTrend && previousTrend.expenses > 0
    ? ((expenses - previousTrend.expenses) / previousTrend.expenses) * 100
    : null;
  const spendingInsight: DashboardInsight = outlier && baselineMedian !== null
    ? {
      eyebrow: "CONFIRMED TRANSACTION",
      title: "Potentially unusual expense",
      description: `${formatInsightAmount(amount(outlier.amount))} at ${outlier.merchant} is at least ${OUTLIER_MEDIAN_MULTIPLIER}× the median of ${baselineExpenses.length} confirmed expenses from the prior 90 days (${formatInsightAmount(baselineMedian)}).`,
      metric: `${(amount(outlier.amount) / baselineMedian).toFixed(1)}× MEDIAN`,
      icon: "activity",
      tone: "mint",
      href: "#transactions",
    }
    : category
      ? {
        eyebrow: "CONFIRMED SPENDING",
        title: `Your top category is ${category.name}`,
        description: `${formatInsightAmount(category.value)} of confirmed expenses this month${expenses > 0 ? ` (${Math.round((category.value / expenses) * 100)}%)` : ""}.${spendingChange === null ? "" : ` Monthly expenses are ${spendingChange >= 0 ? "up" : "down"} ${Math.abs(spendingChange).toFixed(0)}% from the previous month.`}`,
        metric: expenses > 0
          ? `${Math.round((category.value / expenses) * 100)}% OF SPENDING`
          : "NO CONFIRMED EXPENSES",
        icon: "shopping",
        tone: "mint",
        href: "#transactions",
      }
      : {
        eyebrow: "CONFIRMED SPENDING",
        title: "No confirmed expenses yet",
        description: "Spending patterns will appear here as confirmed transactions are recorded.",
        metric: "AWAITING DATA",
        icon: "shopping",
        tone: "mint",
        href: "#transactions",
      };

  const overBudget = budgets
    .filter((budget) => budget.percentage >= 100)
    .sort((first, second) => second.percentage - first.percentage)[0];
  const nearLimit = budgets
    .filter((budget) => budget.percentage >= 80 && budget.percentage < 100)
    .sort((first, second) => second.percentage - first.percentage)[0];
  const highestBudget = budgets
    .filter((budget) => budget.percentage < 80)
    .sort((first, second) => second.percentage - first.percentage)[0];
  const recurringNote = upcomingRecurring.count > 0
    ? `${upcomingRecurring.count} active recurring payment(s) have their next due date in the next 30 days; those next occurrences total ${formatInsightAmount(upcomingRecurring.amount)}.`
    : "No active recurring payment is due in the next 30 days.";
  const budgetInsight: DashboardInsight = overBudget
    ? {
      eyebrow: "BUDGET CHECK",
      title: `${overBudget.category} is over budget`,
      description: `Confirmed spending is ${formatInsightAmount(Math.max(0, overBudget.spent - overBudget.limit))} above its ${formatInsightAmount(overBudget.limit)} monthly limit. ${recurringNote}`,
      metric: `${Math.round(overBudget.percentage)}% USED`,
      icon: "activity",
      tone: "peach",
      href: "#budgets",
    }
    : nearLimit
      ? {
        eyebrow: "BUDGET CHECK",
        title: `${nearLimit.category} is nearing its limit`,
        description: `${formatInsightAmount(nearLimit.remaining)} remains from its ${formatInsightAmount(nearLimit.limit)} monthly limit (${Math.round(nearLimit.percentage)}% used). ${recurringNote}`,
        metric: `${Math.round(nearLimit.percentage)}% USED`,
        icon: "activity",
        tone: "peach",
        href: "#budgets",
      }
      : highestBudget
        ? {
          eyebrow: "BUDGET CHECK",
          title: `${highestBudget.category} budget is on track`,
          description: `${formatInsightAmount(highestBudget.remaining)} remains from its ${formatInsightAmount(highestBudget.limit)} monthly limit. ${recurringNote}`,
          metric: `${Math.round(highestBudget.percentage)}% USED`,
          icon: "activity",
          tone: "peach",
          href: "#budgets",
        }
        : {
          eyebrow: "BUDGET CHECK",
          title: "No monthly budgets yet",
          description: `Add category budgets to compare confirmed spending with the limits you choose. ${recurringNote}`,
          metric: "YOUR PLAN",
          icon: "activity",
          tone: "peach",
          href: "#budgets",
        };

  return [spendingInsight, budgetInsight];
}

export function calculateDashboardAnalytics({
  month,
  transactions,
  lifetimeTotals,
  budgets,
  categoryOptions,
  upcomingRecurring = { count: 0, amount: 0 },
}: {
  month: string;
  transactions: AnalyticsTransaction[];
  lifetimeTotals: {
    type: TransactionType;
    classification: Transaction["classification"];
    amount: unknown;
  }[];
  budgets: AnalyticsBudget[];
  categoryOptions: Pick<Category, "id" | "name" | "color">[];
  upcomingRecurring?: { count: number; amount: number };
}): DashboardAnalytics {
  const { start, end } = monthBounds(month);
  const confirmedTransactions = transactions.filter(
    (transaction) => transaction.reviewStatus === "CONFIRMED",
  );
  const currentMonthTransactions = confirmedTransactions.filter(
    (transaction) => transaction.date >= start && transaction.date < end,
  );
  const accountingDelta = (
    type: TransactionType,
    classification: Transaction["classification"],
    value: unknown,
  ) => {
    const amountValue = decimal(value);
    if (classification === "TRANSFER") {
      return { income: decimal(0), expenses: decimal(0) };
    }
    if (classification === "PAYMENT") {
      return type === "INCOME"
        ? { income: amountValue, expenses: decimal(0) }
        : { income: decimal(0), expenses: amountValue };
    }
    if (classification === "REFUND") {
      return { income: decimal(0), expenses: amountValue.negated() };
    }
    if (classification === "REVERSAL") {
      return type === "INCOME"
        ? {
            income: classification === "REVERSAL" ? amountValue.negated() : decimal(0),
            expenses: decimal(0),
          }
        : { income: decimal(0), expenses: amountValue.negated() };
    }
    return { income: decimal(0), expenses: decimal(0) };
  };
  const currentTotals = currentMonthTransactions.reduce(
    (totals, transaction) => {
      const delta = accountingDelta(
        transaction.type,
        transaction.classification,
        transaction.amount,
      );
      return {
        income: totals.income.plus(delta.income),
        expenses: totals.expenses.plus(delta.expenses),
      };
    },
    { income: decimal(0), expenses: decimal(0) },
  );
  const income = currentTotals.income.toNumber();
  const expenses = currentTotals.expenses.toNumber();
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
      const delta = accountingDelta(
        transaction.type,
        transaction.classification,
        transaction.amount,
      );
      monthTotal.income = monthTotal.income.plus(delta.income);
      monthTotal.expenses = monthTotal.expenses.plus(delta.expenses);
    }

    if (
      (transaction.type === "EXPENSE" || transaction.classification === "REFUND") &&
      transaction.date >= start &&
      transaction.date < end
    ) {
      const id = transaction.categoryId ?? "uncategorized";
      const category = categoryTotals.get(id) ?? {
        name: transaction.category?.name ?? "Uncategorized",
        color: transaction.category?.color ?? "#dce5df",
        value: new Prisma.Decimal(0),
      };
      category.value = category.value.plus(
        accountingDelta(
          transaction.type,
          transaction.classification,
          transaction.amount,
        ).expenses,
      );
      categoryTotals.set(id, category);
    }
  }

  const allTotals = lifetimeTotals.reduce(
    (sum, total) => {
      const delta = accountingDelta(total.type, total.classification, total.amount);
      return {
        income: sum.income.plus(delta.income),
        expenses: sum.expenses.plus(delta.expenses),
      };
    },
    { income: decimal(0), expenses: decimal(0) },
  );
  const allIncome = allTotals.income;
  const allExpenses = allTotals.expenses;

  const dashboardCategories = Array.from(categoryTotals, ([id, category]) => ({
    id: id === "uncategorized" ? null : id,
    name: category.name,
    color: category.color,
    value: category.value.toNumber(),
  })).sort((first, second) => second.value - first.value);
  const dashboardBudgets = budgets.map((budget) => {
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
  });
  const dashboardTrend = Array.from(totalsByMonth, ([key, values]) => ({
    month: key,
    income: values.income.toNumber(),
    expenses: values.expenses.toNumber(),
  }));
  return {
    month,
    income,
    expenses,
    balance: allIncome.minus(allExpenses).toNumber(),
    savingsRate: income > 0 ? ((income - expenses) / income) * 100 : 0,
    trend: dashboardTrend,
    categories: dashboardCategories,
    categoryOptions,
    budgets: dashboardBudgets,
    transactions: confirmedTransactions.slice(0, 8).map((transaction) => ({
      id: transaction.id,
      merchant: transaction.merchant,
      amount: amount(transaction.amount),
      type: transaction.type,
      date: transaction.date.toISOString(),
      category: transaction.category?.name ?? "Uncategorized",
      color: transaction.category?.color ?? "#dce5df",
    })),
    upcomingRecurring,
    insights: buildInsights({
      month,
      expenses,
      categories: dashboardCategories,
      budgets: dashboardBudgets,
      trend: dashboardTrend,
      confirmedTransactions,
      upcomingRecurring,
    }),
  };
}

export async function getDashboardAnalytics(userId: string, month: string) {
  const { start } = monthBounds(month);
  const startOfTrend = new Date(Date.UTC(start.getUTCFullYear(), start.getUTCMonth() - 11, 1));
  const { end } = monthBounds(month);
  const today = new Date();
  const startOfToday = new Date(Date.UTC(
    today.getUTCFullYear(),
    today.getUTCMonth(),
    today.getUTCDate(),
  ));
  const thirtyDaysFromToday = new Date(startOfToday.getTime() + 30 * 24 * 60 * 60 * 1000);
  const [transactions, lifetimeTotals, budgets, categoryOptions, recurringDue] = await Promise.all([
    prisma.transaction.findMany({
      where: { userId, reviewStatus: "CONFIRMED", date: { gte: startOfTrend, lt: end } },
      select: {
        id: true,
        merchant: true,
        amount: true,
        date: true,
        type: true,
        classification: true,
        reviewStatus: true,
        categoryId: true,
        category: { select: { id: true, name: true, color: true } },
      },
      orderBy: { date: "desc" },
    }),
    prisma.transaction.groupBy({
      by: ["type", "classification"],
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
    prisma.recurringExpense.aggregate({
      where: {
        userId,
        isActive: true,
        nextDueDate: { gte: startOfToday, lt: thirtyDaysFromToday },
      },
      _count: { _all: true },
      _sum: { amount: true },
    }),
  ]);

  return calculateDashboardAnalytics({
    month,
    transactions,
    lifetimeTotals: lifetimeTotals.map((total) => ({
      type: total.type,
      classification: total.classification,
      amount: total._sum.amount ?? 0,
    })),
    budgets,
    categoryOptions,
    upcomingRecurring: {
      count: recurringDue._count._all,
      amount: Number(recurringDue._sum.amount ?? 0),
    },
  });
}
