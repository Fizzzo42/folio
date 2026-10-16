import 'package:folio_core/folio_core.dart';

String formatAmount(int cents, {String? currency, bool signed = false}) {
  final negative = cents < 0;
  final abs = cents.abs();
  final whole = _group(abs ~/ 100);
  final frac = (abs % 100).toString().padLeft(2, '0');
  final sign = negative ? '-' : (signed && cents > 0 ? '+' : '');
  final body = '$sign$whole.$frac';
  return currency == null ? body : '$currency $body';
}

String formatShares(int shares) {
  final negative = shares < 0;
  final digits = shares.abs().toString().padLeft(shareScale + 1, '0');
  final whole = digits.substring(0, digits.length - shareScale);
  var frac = digits.substring(digits.length - shareScale);
  while (frac.endsWith('0') && frac.length > 2) {
    frac = frac.substring(0, frac.length - 1);
  }
  return '${negative ? '-' : ''}${_group(int.parse(whole))}.$frac';
}

String formatQuote(int quote) => formatShares(quote);

String formatPercent(double? value, {bool signed = true}) {
  if (value == null || value.isNaN || value.isInfinite) return '—';
  final pct = value * 100;
  final sign = signed && pct > 0 ? '+' : '';
  return '$sign${pct.toStringAsFixed(2)}%';
}

String formatDate(DateTime date) {
  const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
  return '${date.day} ${months[date.month - 1]} ${date.year}';
}

String formatWeight(int weight) => '${(weight / 100).toStringAsFixed(2)}%';

String _group(int value) {
  final text = value.toString();
  final out = StringBuffer();
  for (var i = 0; i < text.length; i++) {
    if (i > 0 && (text.length - i) % 3 == 0) out.write(',');
    out.write(text[i]);
  }
  return out.toString();
}
