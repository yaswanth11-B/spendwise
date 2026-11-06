import 'package:flutter_test/flutter_test.dart';
import 'package:spendwise_mobile/services/api_config.dart';

void main() {
  group('ApiConfig.validateBaseUrl', () {
    test('allows loopback HTTP for debug builds', () {
      expect(
        ApiConfig.validateBaseUrl(
          'http://10.0.2.2:3000/api',
          releaseBuild: false,
        ),
        'http://10.0.2.2:3000/api',
      );
    });

    test('requires HTTPS for release builds', () {
      expect(
        () => ApiConfig.validateBaseUrl(
          'http://10.0.2.2:3000/api',
          releaseBuild: true,
        ),
        throwsFormatException,
      );
    });

    test('rejects a missing release endpoint', () {
      expect(
        () => ApiConfig.validateBaseUrl('', releaseBuild: true),
        throwsA(isA<ApiConfigurationException>()),
      );
    });

    test('accepts an HTTPS deployment URL in release builds', () {
      expect(
        ApiConfig.validateBaseUrl(
          'https://api.example.com/api',
          releaseBuild: true,
        ),
        'https://api.example.com/api',
      );
    });

    test('rejects credentials and query parameters in API URLs', () {
      for (final value in [
        'https://user:password@api.example.com/api',
        'https://api.example.com/api?token=secret',
      ]) {
        expect(
          () => ApiConfig.validateBaseUrl(value, releaseBuild: false),
          throwsFormatException,
        );
      }
    });
  });
}
