import 'package:flutter/widgets.dart';

class DashboardData {
  const DashboardData({
    required this.monthlyIncome,
    required this.monthlyExpenses,
    required this.pendingReviews,
    required this.budgets,
    required this.transactions,
    this.reviews = const [],
    this.trend = const [],
    this.allTransactions = const [],
    this.categories = const [],
    this.accounts = const [],
    this.nextTransactionCursor,
  });

  final double monthlyIncome;
  final double monthlyExpenses;
  final int pendingReviews;
  final List<BudgetProgress> budgets;
  final List<RecentTransaction> transactions;
  final List<PendingReview> reviews;
  final List<MonthlyTrend> trend;
  final List<RecentTransaction> allTransactions;
  final List<CategorySpending> categories;
  final List<FinancialAccount> accounts;
  final String? nextTransactionCursor;
}

class CategorySpending {
  const CategorySpending({
    required this.name,
    required this.value,
    required this.color,
    this.id,
  });

  final String? id;
  final String name;
  final double value;
  final int color;
}

class MobileCategory {
  const MobileCategory({
    required this.id,
    required this.name,
    required this.color,
  });

  final String id;
  final String name;
  final String color;
}

class FinancialAccount {
  const FinancialAccount({
    required this.id,
    required this.name,
    required this.accountType,
    this.openingBalance,
    this.openingBalanceDate,
  });

  final String id;
  final String name;
  final String accountType;
  final double? openingBalance;
  final DateTime? openingBalanceDate;
}

class BudgetProgress {
  const BudgetProgress({
    required this.name,
    required this.spent,
    required this.limit,
    required this.color,
    required this.icon,
    this.id,
    this.categoryId,
  });

  final String? id;
  final String? categoryId;
  final String name;
  final double spent;
  final double limit;
  final int color;
  final IconData icon;

  double get progress =>
      limit <= 0 ? 0 : (spent / limit).clamp(0.0, 1.0).toDouble();
}

class RecentTransaction {
  const RecentTransaction({
    required this.merchant,
    required this.category,
    required this.amount,
    required this.isIncome,
    required this.dateLabel,
    required this.icon,
    required this.color,
    this.id,
    this.date,
    this.categoryId,
    this.needsReview = false,
    this.classification = 'PAYMENT',
    this.sourceAccountId,
    this.destinationAccountId,
    this.transferPurpose,
    this.reversalOfId,
    this.accountId,
    this.transactionKind,
    this.currency,
    this.sourceKind,
    this.sourceReferenceHash,
    this.manualOverrideAt,
    this.manualOverrideFields = const [],
    this.reviewStatus = 'CONFIRMED',
  });

  final String? id;
  final DateTime? date;
  final String? categoryId;
  final String merchant;
  final String category;
  final double amount;
  final bool isIncome;
  final String dateLabel;
  final IconData icon;
  final int color;
  final bool needsReview;
  final String classification;
  final String? sourceAccountId;
  final String? destinationAccountId;
  final String? transferPurpose;
  final String? reversalOfId;
  final String? accountId;
  final String? transactionKind;
  final String? currency;
  final String? sourceKind;
  final String? sourceReferenceHash;
  final DateTime? manualOverrideAt;
  final List<String> manualOverrideFields;
  final String reviewStatus;
}

class PendingReview {
  const PendingReview({
    required this.id,
    required this.merchant,
    required this.amount,
    required this.isIncome,
    required this.detectedAt,
    required this.date,
    this.sourceKind,
    this.classification = 'PAYMENT',
    this.reversalOfId,
  });

  final String id;
  final String merchant;
  final double amount;
  final bool isIncome;
  final DateTime? detectedAt;
  final DateTime date;
  final String? sourceKind;
  final String classification;
  final String? reversalOfId;
}

class MonthlyTrend {
  const MonthlyTrend(
      {required this.month, required this.expenses, this.income = 0});

  final String month;
  final double expenses;
  final double income;
}
