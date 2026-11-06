import 'package:flutter_test/flutter_test.dart';
import 'package:spendwise_mobile/models/dashboard_data.dart';
import 'package:spendwise_mobile/services/api_client.dart';
import 'package:spendwise_mobile/services/credential_vault.dart';
import 'package:spendwise_mobile/services/spendwise_api.dart';

class _MemoryVault implements CredentialVault {
  final Map<String, String> values = {};

  @override
  Future<String?> read(String key) async => values[key];

  @override
  Future<void> write(String key, String value) async {
    values[key] = value;
  }

  @override
  Future<void> delete(String key) async {
    values.remove(key);
  }
}

class _RecordedRequest {
  const _RecordedRequest(this.method, this.path, this.body, this.token);

  final String method;
  final String path;
  final Map<String, Object?>? body;
  final String? token;
}

class _RecordingApiClient extends ApiClient {
  _RecordingApiClient() : super(baseUrl: 'http://127.0.0.1:3000/api');

  final requests = <_RecordedRequest>[];

  Map<String, Object?> get _transaction => {
        'id': 'txn-1',
        'merchant': 'Coffee Shop',
        'amount': 125.5,
        'type': 'EXPENSE',
        'date': '2026-10-12T12:00:00.000Z',
        'reviewStatus': 'CONFIRMED',
        'category': {
          'id': 'cat-1',
          'name': 'Food',
          'color': '#57D6A0',
        },
      };

  @override
  Future<Object?> getJson(String path, {String? bearerToken}) async {
    requests.add(_RecordedRequest('GET', path, null, bearerToken));
    if (path.startsWith('mobile/dashboard?')) {
      return {
        'analytics': {
          'income': 0,
          'expenses': 0,
          'budgets': <Object?>[],
          'transactions': <Object?>[],
          'trend': <Object?>[],
          'categories': <Object?>[],
        },
        'pendingReviews': <Object?>[],
        'pendingReviewCount': 0,
      };
    }
    if (path.startsWith('mobile/transactions?')) {
      return {
        'transactions': [_transaction],
        'nextCursor': null,
      };
    }
    if (path == 'mobile/categories') {
      return {
        'categories': [
          {'id': 'cat-1', 'name': 'Food', 'color': '#57D6A0'},
        ],
      };
    }
    if (path == 'mobile/financial-accounts') {
      return {
        'accounts': [
          {'id': 'acct-1', 'name': 'Checking', 'accountType': 'CHECKING'},
        ],
      };
    }
    if (path.startsWith('mobile/budgets?')) {
      return {
        'budgets': [
          {
            'id': 'budget-1',
            'categoryId': 'cat-1',
            'category': 'Food',
            'color': '#57D6A0',
            'limit': 1000,
            'spent': 250,
          },
        ],
      };
    }
    throw StateError('Unexpected GET $path');
  }

  @override
  Future<Object?> postJson(
    String path,
    Map<String, Object?> body, {
    String? bearerToken,
  }) async {
    requests.add(_RecordedRequest('POST', path, body, bearerToken));
    if (path == 'auth/mobile/login') {
      return {
        'accessToken': List.filled(43, 'A').join(),
        'refreshToken': List.filled(43, 'B').join(),
        'expiresIn': 900,
      };
    }
    if (path == 'mobile/transactions') return {'transaction': _transaction};
    if (path == 'mobile/categories') {
      return {
        'category': {
          'id': 'cat-1',
          'name': body['name'],
          'color': body['color']
        },
      };
    }
    if (path == 'mobile/financial-accounts') {
      return {
        'account': {
          'id': 'acct-1',
          'name': body['name'],
          'accountType': body['accountType'],
        },
      };
    }
    if (path == 'mobile/budgets') {
      return {
        'budget': {'id': 'budget-1'}
      };
    }
    throw StateError('Unexpected POST $path');
  }

  @override
  Future<Object?> patchJson(
    String path,
    Map<String, Object?> body, {
    String? bearerToken,
  }) async {
    requests.add(_RecordedRequest('PATCH', path, body, bearerToken));
    if (path.startsWith('mobile/transactions/')) {
      return {'transaction': _transaction};
    }
    if (path.startsWith('mobile/categories/')) {
      return {
        'category': {
          'id': 'cat-1',
          'name': body['name'] ?? 'Food',
          'color': body['color'] ?? '#57D6A0',
        },
      };
    }
    if (path.startsWith('mobile/financial-accounts/')) {
      return {
        'account': {
          'id': 'acct-1',
          'name': body['name'],
          'accountType': body['accountType'],
        },
      };
    }
    if (path.startsWith('mobile/budgets/')) {
      return {
        'budget': {'id': 'budget-1'}
      };
    }
    throw StateError('Unexpected PATCH $path');
  }

  @override
  Future<Object?> deleteJson(String path, {String? bearerToken}) async {
    requests.add(_RecordedRequest('DELETE', path, null, bearerToken));
    return {'success': true};
  }
}

void main() {
  test('mobile CRUD clients use bearer authentication and resource contracts',
      () async {
    final client = _RecordingApiClient();
    final service = SpendWiseApi(client: client, vault: _MemoryVault());
    await service.signIn('person@example.com', 'password');

    final transactions = await service.loadTransactions(
      type: 'EXPENSE',
      categoryId: 'cat-1',
      search: 'Coffee',
      from: DateTime(2026, 10, 1),
      to: DateTime(2026, 10, 31),
    );
    expect(transactions, hasLength(1));
    expect(transactions.single, isA<RecentTransaction>());
    final transactionRequest =
        client.requests.singleWhere((request) => request.method == 'GET');
    final query = Uri.parse(
      'https://placeholder.invalid/?${transactionRequest.path.split('?').last}',
    ).queryParameters;
    expect(query, {
      'limit': '100',
      'type': 'EXPENSE',
      'categoryId': 'cat-1',
      'search': 'Coffee',
      'from': '2026-10-01',
      'to': '2026-10-31',
    });

    await service.createTransaction(
      merchant: 'Coffee Shop',
      amount: 125.5,
      isIncome: false,
      date: DateTime(2026, 10, 12),
      categoryId: 'cat-1',
    );
    await service.updateTransaction(
      id: 'txn-1',
      categoryId: null,
      clearCategory: true,
    );
    await service.deleteTransaction('txn-1');

    final create = client.requests.firstWhere(
      (request) =>
          request.method == 'POST' && request.path == 'mobile/transactions',
    );
    expect(create.body, containsPair('merchant', 'Coffee Shop'));
    expect(create.body, containsPair('type', 'EXPENSE'));
    expect(create.token, startsWith(List.filled(43, 'A').join()));

    final update = client.requests.firstWhere(
      (request) =>
          request.method == 'PATCH' &&
          request.path == 'mobile/transactions/txn-1',
    );
    expect(update.body, containsPair('categoryId', null));
    expect(update.token, startsWith(List.filled(43, 'A').join()));

    final categories = await service.loadCategories();
    expect(categories.single.name, 'Food');
    await service.createCategory(name: 'Travel');
    await service.updateCategory(id: 'cat-1', name: 'Dining');
    await service.deleteCategory('cat-1');

    final accounts = await service.loadDashboard();
    expect(accounts.accounts.single.name, 'Checking');
    await service.createFinancialAccount(
      name: 'Savings',
      accountType: 'SAVINGS',
    );
    await service.updateFinancialAccount(
      id: 'acct-1',
      name: 'Primary savings',
      accountType: 'SAVINGS',
    );
    await service.deleteFinancialAccount('acct-1');

    final budgets = await service.loadBudgets(month: DateTime.utc(2026, 10));
    expect(budgets.single.id, 'budget-1');
    expect(budgets.single.categoryId, 'cat-1');
    await service.saveBudget(
      categoryId: 'cat-1',
      month: DateTime.utc(2026, 10),
      limit: 1500,
    );
    await service.saveBudget(
      id: 'budget-1',
      categoryId: 'cat-1',
      month: DateTime.utc(2026, 10),
      limit: 1600,
    );
    await service.deleteBudget('budget-1');

    expect(
      client.requests.any((request) =>
          request.method == 'DELETE' &&
          request.path == 'mobile/transactions/txn-1'),
      isTrue,
    );
    expect(
      client.requests.any((request) =>
          request.method == 'PATCH' &&
          request.path == 'mobile/financial-accounts/acct-1'),
      isTrue,
    );
    expect(
      client.requests.any((request) =>
          request.method == 'POST' &&
          request.path == 'mobile/financial-accounts'),
      isTrue,
    );
    expect(
      client.requests.any((request) =>
          request.method == 'DELETE' &&
          request.path == 'mobile/financial-accounts/acct-1'),
      isTrue,
    );
    expect(
      client.requests.any((request) =>
          request.method == 'PATCH' &&
          request.path == 'mobile/budgets/budget-1'),
      isTrue,
    );
  });
}
