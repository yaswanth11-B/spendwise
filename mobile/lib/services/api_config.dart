class ApiConfig {
  const ApiConfig._();

  static const _isReleaseBuild = bool.fromEnvironment('dart.vm.product');
  static const _configuredBaseUrl = String.fromEnvironment(
    'SPENDWISE_API_BASE_URL',
    defaultValue: _isReleaseBuild ? '' : 'http://10.0.2.2:3000/api',
  );

  static String get baseUrl => validateBaseUrl(
        _configuredBaseUrl,
        releaseBuild: _isReleaseBuild,
      );

  static String validateBaseUrl(
    String value, {
    required bool releaseBuild,
  }) {
    final uri = Uri.tryParse(value);
    if (uri == null ||
        !uri.hasAuthority ||
        uri.userInfo.isNotEmpty ||
        uri.hasQuery ||
        uri.hasFragment ||
        (releaseBuild && uri.scheme != 'https')) {
      throw const ApiConfigurationException(
        'Configure SPENDWISE_API_BASE_URL with a valid SpendWise API URL.',
      );
    }
    return value;
  }
}

class ApiConfigurationException extends FormatException {
  const ApiConfigurationException(super.message);
}
