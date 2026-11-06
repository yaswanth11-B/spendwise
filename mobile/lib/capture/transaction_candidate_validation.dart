bool isValidOffsetTimestamp(Object? value) {
  if (value is! String) return false;
  final match = RegExp(
    r'^(\d{4})-(\d{2})-(\d{2})T(\d{2}):(\d{2}):(\d{2})(?:\.\d{1,9})?(Z|([+-])(\d{2}):(\d{2}))$',
  ).firstMatch(value);
  if (match == null) return false;

  final year = int.parse(match.group(1)!);
  final month = int.parse(match.group(2)!);
  final day = int.parse(match.group(3)!);
  final hour = int.parse(match.group(4)!);
  final minute = int.parse(match.group(5)!);
  final second = int.parse(match.group(6)!);
  if (year == 0 ||
      month < 1 ||
      month > 12 ||
      day < 1 ||
      day > DateTime.utc(year, month + 1, 0).day ||
      hour > 23 ||
      minute > 59 ||
      second > 59) {
    return false;
  }
  if (match.group(8) != null) {
    final offsetHour = int.parse(match.group(9)!);
    final offsetMinute = int.parse(match.group(10)!);
    if (offsetHour > 23 || offsetMinute > 59) return false;
  }
  return DateTime.tryParse(value) != null;
}

bool isValidInrAmount(Object? value) =>
    value is num &&
    value.isFinite &&
    value > 0 &&
    value <= 9999999999.99 &&
    (value * 100 - (value * 100).round()).abs() <= 0.0000001;

bool isValidFormattedAmount(String value) {
  final normalized = value.trim();
  if (!RegExp(
    r'^(?:\d+|\d{1,3}(?:,\d{3})+|\d{1,2}(?:,\d{2})+,\d{3})(?:\.\d{1,2})?$',
  ).hasMatch(normalized)) {
    return false;
  }
  final amount = double.tryParse(normalized.replaceAll(',', ''));
  return isValidInrAmount(amount);
}
