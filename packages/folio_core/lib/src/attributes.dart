import 'model.dart';

/// Formats a custom-attribute value using its Portfolio Performance converter.
///
/// XML stores a typed value as `double:0.0125` or `long:150000`. A plain
/// string is what a person typed, and percent converters treat that as a
/// percentage (19 means 19%). A stored double is already a fraction.
String formatAttributeValue(AttributeType type, String stored) {
  final split = _split(stored);
  final converter = (type.converterClass ?? '').split(r'$').last;
  switch (converter) {
    case 'PercentConverter':
      final fraction = _percent(split.kind, split.text, divideStrings: true);
      return fraction == null ? split.text : _percentText(fraction);
    case 'PercentPlainConverter':
      final fraction = _percent(split.kind, split.text, divideStrings: false);
      return fraction == null ? split.text : _percentText(fraction);
    case 'AmountConverter':
    case 'AmountPlainConverter':
      return _scaled(split.kind, split.text, 2) ?? split.text;
    case 'QuoteConverter':
    case 'ShareConverter':
      return _scaled(split.kind, split.text, 8) ?? split.text;
    case 'BooleanConverter':
      if (split.text == 'true') return 'Yes';
      if (split.text == 'false') return 'No';
      return split.text;
    default:
      return split.text;
  }
}

({String kind, String text}) _split(String stored) {
  for (final kind in ['double', 'long', 'boolean', 'date']) {
    final prefix = '$kind:';
    if (stored.startsWith(prefix)) {
      return (kind: kind, text: stored.substring(prefix.length));
    }
  }
  return (kind: 'string', text: stored);
}

double? _percent(String kind, String text, {required bool divideStrings}) {
  final cleaned = text.replaceAll('%', '').replaceAll(',', '').trim();
  final number = double.tryParse(cleaned);
  if (number == null) return null;
  if (kind == 'double') return number;
  if (text.contains('%') || divideStrings) return number / 100;
  return number;
}

String _percentText(double fraction) {
  return '${(fraction * 100).toStringAsFixed(2)}%';
}

String? _scaled(String kind, String text, int scale) {
  if (kind == 'long') {
    final raw = int.tryParse(text.trim());
    if (raw == null) return null;
    return _decimal(raw, scale);
  }
  final number = num.tryParse(text.replaceAll(',', '').trim());
  if (number == null) return null;
  return number.toString();
}

String _decimal(int scaled, int scale) {
  final negative = scaled < 0;
  final digits = scaled.abs().toString().padLeft(scale + 1, '0');
  final whole = digits.substring(0, digits.length - scale);
  final frac = digits.substring(digits.length - scale);
  final trimmed = frac.replaceFirst(RegExp(r'0+$'), '');
  final body = trimmed.isEmpty ? whole : '$whole.$trimmed';
  return negative ? '-$body' : body;
}
