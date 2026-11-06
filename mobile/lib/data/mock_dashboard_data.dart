import 'package:flutter/material.dart';

import '../models/dashboard_data.dart';

final mockDashboardData = DashboardData(
  monthlyIncome: 84500,
  monthlyExpenses: 32780,
  pendingReviews: 3,
  budgets: [
    BudgetProgress(
      name: 'Food & dining',
      spent: 8400,
      limit: 12000,
      color: 0xFF57D6A0,
      icon: Icons.restaurant_rounded,
    ),
    BudgetProgress(
      name: 'Transport',
      spent: 3600,
      limit: 6000,
      color: 0xFF8F9DFF,
      icon: Icons.directions_car_rounded,
    ),
    BudgetProgress(
      name: 'Shopping',
      spent: 7200,
      limit: 10000,
      color: 0xFFFFB86B,
      icon: Icons.shopping_bag_rounded,
    ),
  ],
  transactions: [
    RecentTransaction(
      merchant: 'Green Basket',
      category: 'Groceries',
      amount: 1240,
      isIncome: false,
      dateLabel: 'Today · 10:42 AM',
      icon: Icons.shopping_basket_rounded,
      color: 0xFF57D6A0,
    ),
    RecentTransaction(
      merchant: 'Monthly salary',
      category: 'Income',
      amount: 72000,
      isIncome: true,
      dateLabel: 'Yesterday',
      icon: Icons.account_balance_wallet_rounded,
      color: 0xFF8F9DFF,
    ),
    RecentTransaction(
      merchant: 'Metro top-up',
      category: 'Transport',
      amount: 500,
      isIncome: false,
      dateLabel: 'Yesterday',
      icon: Icons.train_rounded,
      color: 0xFFFFB86B,
    ),
    RecentTransaction(
      merchant: 'Sunday Coffee',
      category: 'Dining',
      amount: 380,
      isIncome: false,
      dateLabel: 'Oct 24',
      icon: Icons.local_cafe_rounded,
      color: 0xFFFF8B8B,
    ),
  ],
);
