import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:spendwise_mobile/models/dashboard_data.dart';
import 'package:spendwise_mobile/main.dart';
import 'package:spendwise_mobile/services/api_client.dart';
import 'package:spendwise_mobile/services/credential_vault.dart';
import 'package:spendwise_mobile/services/spendwise_api.dart';

class _MemoryVault implements CredentialVault {
  @override
  Future<String?> read(String key) async => null;

  @override
  Future<void> write(String key, String value) async {}

  @override
  Future<void> delete(String key) async {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late ApiClient client;
  late SpendWiseApi api;
  final data = DashboardData(
    monthlyIncome: 50000,
    monthlyExpenses: 1200,
    pendingReviews: 0,
    budgets: [],
    transactions: [],
    allTransactions: [
      RecentTransaction(
        id: 'txn-expense',
        merchant: 'Market',
        category: 'Food',
        categoryId: 'category-food',
        amount: 1200,
        isIncome: false,
        dateLabel: '01/10/2026',
        date: DateTime(2026, 10, 1),
        icon: Icons.shopping_bag_rounded,
        color: 0xFF57D6A0,
      ),
      RecentTransaction(
        id: 'txn-income',
        merchant: 'Employer',
        category: 'Salary',
        categoryId: 'category-salary',
        amount: 50000,
        isIncome: true,
        dateLabel: '02/10/2026',
        date: DateTime(2026, 10, 2),
        icon: Icons.account_balance_wallet_rounded,
        color: 0xFF57D6A0,
      ),
    ],
  );

  setUp(() {
    client = ApiClient(baseUrl: 'http://127.0.0.1:3000/api');
    api = SpendWiseApi(client: client, vault: _MemoryVault());
  });

  tearDown(() {
    client.close();
  });

  testWidgets('transaction filters and details use loaded account records',
      (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: TransactionsPage(
            api: api,
            data: data,
            onRefresh: () async {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Market'), findsOneWidget);
    expect(find.text('Employer'), findsOneWidget);

    await tester.tap(find.widgetWithText(ChoiceChip, 'Expense'));
    await tester.pumpAndSettle();
    expect(find.text('Market'), findsOneWidget);
    expect(find.text('Employer'), findsNothing);

    await tester.tap(find.text('Market'));
    await tester.pumpAndSettle();
    expect(find.text('Category · Food'), findsOneWidget);
    expect(find.text('Date · 01/10/2026'), findsOneWidget);
  });

  testWidgets('analytics shows server dashboard totals without adding data',
      (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: AnalyticsPage(data: data)),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('₹50,000'), findsOneWidget);
    expect(find.text('₹1,200'), findsOneWidget);
    expect(find.textContaining('server-calculated'), findsNothing);
  });
}
