import 'package:flutter/foundation.dart';

const debugLocalAccountId = 'local-test-account-v1';
const localGuestAccountId = 'local-account-v1';

const debugAuthBypassOptIn = bool.fromEnvironment(
  'SPENDWISE_DEBUG_AUTH_BYPASS',
  defaultValue: false,
);

bool get isDebugAuthBypassEnabled => debugAuthBypassIsAllowed(
      isDebugBuild: kDebugMode,
      requested: debugAuthBypassOptIn,
    );

bool debugAuthBypassIsAllowed({
  required bool isDebugBuild,
  required bool requested,
}) =>
    isDebugBuild && requested;
