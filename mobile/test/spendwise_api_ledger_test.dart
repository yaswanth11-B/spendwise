import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:spendwise_mobile/services/api_client.dart';
import 'package:spendwise_mobile/services/credential_vault.dart';
import 'package:spendwise_mobile/services/spendwise_api.dart';

class _MemoryVault implements CredentialVault {
  final values = <String, String>{};

  @override
  Future<String?> read(String key) async => values[key];

  @override
  Future<void> write(String key, String value) async => values[key] = value;

  @override
  Future<void> delete(String key) async => values.remove(key);
}

const _id = 'clxxxxxxxxxxxxxxxxxxxxxxxxx';
const _sourceId = 'clyyyyyyyyyyyyyyyyyyyyyyyyy';
const _destinationId = 'clzzzzzzzzzzzzzzzzzzzzzzzzz';
String _token(String value) => value * 43;

void main() {
  late HttpServer server;
  late ApiClient client;
  late SpendWiseApi api;
  late Map<String, Object?> accountRequest;
  late Map<String, Object?> transactionRequest;
  var legacyResponses = false;

  setUp(() async {
    accountRequest = {};
    transactionRequest = {};
    legacyResponses = false;
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) async {
      final bodyText = await utf8.decoder.bind(request).join();
      final body = bodyText.isEmpty
          ? <String, Object?>{}
          : jsonDecode(bodyText) as Map<String, Object?>;
      request.response.headers.contentType = ContentType.json;
      if (request.uri.path == '/api/auth/mobile/login') {
        request.response.write(jsonEncode({
          'accessToken': _token('A'),
          'refreshToken': _token('B'),
          'expiresIn': 900,
        }));
      } else if (request.uri.path == '/api/mobile/financial-accounts') {
        accountRequest = body;
        request.response.write(jsonEncode({
          'account': {
            'id': _id,
            'name': 'Checking',
            'accountType': 'CHECKING',
            if (!legacyResponses) ...{
              'openingBalance': 1250.5,
              'openingBalanceDate': '2026-11-01T00:00:00.000Z',
            },
          },
        }));
      } else if (request.uri.path == '/api/mobile/transactions') {
        transactionRequest = body;
        request.response.write(jsonEncode({
          'transaction': {
            'id': _id,
            'merchant': 'Cafe',
            'amount': 125,
            'type': body['type'] ?? 'EXPENSE',
            'classification': body['classification'] ?? 'PAYMENT',
            'date': '2026-11-01T12:00:00.000Z',
            if (!legacyResponses) ...{
              'accountId': _id,
              'transactionKind': 'MERCHANT_POS',
              'currency': 'INR',
              'sourceKind': 'MANUAL',
              'sourceReferenceHash': 'a' * 64,
              'manualOverrideAt': '2026-11-01T12:01:00.000Z',
              'manualOverrideFields': ['amount', 'accountId'],
              'reversalOfId': body['reversalOfId'],
              'sourceAccountId': body['sourceAccountId'],
              'destinationAccountId': body['destinationAccountId'],
              'transferPurpose': body['transferPurpose'],
            },
          },
        }));
      } else {
        request.response.statusCode = HttpStatus.notFound;
      }
      await request.response.close();
    });
    client = ApiClient(baseUrl: 'http://127.0.0.1:${server.port}/api');
    api = SpendWiseApi(client: client, vault: _MemoryVault());
    await api.signIn('person@example.com', 'password');
  });

  tearDown(() async {
    client.close();
    await server.close(force: true);
  });

  test('serializes and parses opening balances and ledger transaction fields',
      () async {
    final asOf = DateTime.utc(2026, 11, 1);
    final account = await api.createFinancialAccount(
      name: 'Checking',
      accountType: 'CHECKING',
      openingBalance: 1250.5,
      openingBalanceDate: asOf,
    );
    expect(accountRequest['openingBalance'], 1250.5);
    expect(accountRequest['openingBalanceDate'], asOf.toIso8601String());
    expect(account.openingBalance, 1250.5);
    expect(account.openingBalanceDate?.toUtc(), asOf);

    final transaction = await api.createTransaction(
      merchant: 'Cafe',
      amount: 125,
      isIncome: true,
      date: asOf,
      classification: 'REFUND',
      accountId: _id,
      transactionKind: 'MERCHANT_POS',
      currency: 'INR',
      reversalOfId: _id,
      sourceReferenceHash: 'a' * 64,
    );
    expect(transactionRequest['accountId'], _id);
    expect(transactionRequest['transactionKind'], 'MERCHANT_POS');
    expect(transactionRequest['currency'], 'INR');
    expect(transactionRequest['reversalOfId'], _id);
    expect(transactionRequest['sourceReferenceHash'], 'a' * 64);
    expect(transaction.accountId, _id);
    expect(transaction.transactionKind, 'MERCHANT_POS');
    expect(transaction.currency, 'INR');
    expect(transaction.sourceReferenceHash, 'a' * 64);
    expect(transaction.manualOverrideFields, ['amount', 'accountId']);

    final transfer = await api.createTransaction(
      merchant: 'Internal transfer',
      amount: 300,
      isIncome: false,
      date: asOf,
      classification: 'TRANSFER',
      sourceAccountId: _sourceId,
      destinationAccountId: _destinationId,
      transferPurpose: 'SAVINGS',
    );
    expect(transactionRequest['sourceAccountId'], _sourceId);
    expect(transactionRequest['destinationAccountId'], _destinationId);
    expect(transactionRequest['transferPurpose'], 'SAVINGS');
    expect(transfer.sourceAccountId, _sourceId);
    expect(transfer.destinationAccountId, _destinationId);
    expect(transfer.transferPurpose, 'SAVINGS');
  });

  test('legacy responses without ledger fields remain parseable as unknown',
      () async {
    legacyResponses = true;
    final account = await api.createFinancialAccount(
      name: 'Legacy',
      accountType: 'OTHER',
    );
    final transaction = await api.createTransaction(
      merchant: 'Cafe',
      amount: 10,
      isIncome: false,
      date: DateTime.utc(2026, 11, 1),
    );
    expect(account.openingBalance, isNull);
    expect(account.openingBalanceDate, isNull);
    expect(transaction.accountId, isNull);
    expect(transaction.currency, isNull);
    expect(transaction.manualOverrideFields, isEmpty);
  });
}
