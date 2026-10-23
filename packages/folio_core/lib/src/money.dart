/// Portfolio Performance stores amounts as integers.
///
/// Money uses 2 decimal places (cents). Shares and quotes use 8 decimal
/// places, matching the current file format after historical upgrades.
const int moneyScale = 2;
const int shareScale = 8;
const int quoteScale = 8;

const int moneyFactor = 100;
const int shareFactor = 100000000;
const int quoteFactor = 100000000;

/// `round(numerator / denominator)` with half away from zero, matching
/// `BigDecimal` `HALF_UP`.
///
/// The product of a share count and a quote does not fit in 64 bits, and this
/// Dart runtime wraps that product. The division therefore goes through
/// [BigInt].
int divideHalfUp(int numerator, int denominator) {
  return divideHalfUpBig(
    BigInt.from(numerator),
    BigInt.from(denominator),
  ).toInt();
}

BigInt divideHalfUpBig(BigInt numerator, BigInt denominator) {
  return _divideHalf(numerator, denominator, tieAway: true);
}

/// `round(numerator / denominator)` with half toward zero, matching
/// `BigDecimal` `HALF_DOWN`.
BigInt divideHalfDownBig(BigInt numerator, BigInt denominator) {
  return _divideHalf(numerator, denominator, tieAway: false);
}

/// `round(numerator / denominator)` with half to even, matching
/// `BigDecimal` `HALF_EVEN`.
BigInt divideHalfEvenBig(BigInt numerator, BigInt denominator) {
  if (denominator == BigInt.zero) {
    throw ArgumentError('division by zero');
  }
  final negative = numerator.isNegative != denominator.isNegative;
  final n = numerator.abs();
  final d = denominator.abs();
  final q = n ~/ d;
  final twice = (n % d) * BigInt.two;
  final bump = twice > d || (twice == d && q.isOdd);
  final rounded = bump ? q + BigInt.one : q;
  return negative ? -rounded : rounded;
}

BigInt _divideHalf(
  BigInt numerator,
  BigInt denominator, {
  required bool tieAway,
}) {
  if (denominator == BigInt.zero) {
    throw ArgumentError('division by zero');
  }
  final negative = numerator.isNegative != denominator.isNegative;
  final n = numerator.abs();
  final d = denominator.abs();
  final q = n ~/ d;
  final remainder = n % d;
  final twice = remainder * BigInt.two;
  final bump = twice > d || (tieAway && twice == d);
  final rounded = bump ? q + BigInt.one : q;
  return negative ? -rounded : rounded;
}

/// Market value in cents: shares (8 dp) × quote (8 dp).
///
/// This follows `SecurityPosition.calculateValue`: shift shares by 8, multiply
/// by the quote, then shift by the 6 digits that separate quote precision
/// from money precision.
int marketValueCents(int shares, int quote) {
  final numerator = BigInt.from(shares) * BigInt.from(quote);
  final denominator =
      BigInt.from(shareFactor) *
      (BigInt.from(quoteFactor) ~/ BigInt.from(moneyFactor));
  return divideHalfUpBig(numerator, denominator).toInt();
}

/// `round(a * b / c)` without wrapping the product.
int multiplyDivideHalfUp(int a, int b, int c) {
  return divideHalfUpBig(
    BigInt.from(a) * BigInt.from(b),
    BigInt.from(c),
  ).toInt();
}

/// Parse a decimal string into a scaled integer. `1.2` at scale 2 is 120.
int parseScaled(String raw, int scale) {
  final text = raw.trim().replaceAll(' ', '').replaceAll(',', '');
  if (text.isEmpty) {
    throw FormatException('empty number');
  }
  var sign = 1;
  var body = text;
  if (body.startsWith('+')) {
    body = body.substring(1);
  } else if (body.startsWith('-')) {
    sign = -1;
    body = body.substring(1);
  }
  final parts = body.split('.');
  if (parts.length > 2 || parts.any((p) => p.isEmpty && parts.length > 1)) {
    throw FormatException('invalid number $raw');
  }
  if (!RegExp(r'^\d+$').hasMatch(parts[0].isEmpty ? '0' : parts[0])) {
    throw FormatException('invalid number $raw');
  }
  final whole = parts[0].isEmpty ? 0 : int.parse(parts[0]);
  var frac = parts.length == 2 ? parts[1] : '';
  if (frac.isNotEmpty && !RegExp(r'^\d+$').hasMatch(frac)) {
    throw FormatException('invalid number $raw');
  }
  if (frac.length > scale) {
    final extra = frac[scale];
    frac = frac.substring(0, scale);
    final base = whole * _pow10(scale) + int.parse(frac.padRight(scale, '0'));
    final rounded = int.parse(extra) >= 5 ? base + 1 : base;
    return sign * rounded;
  }
  final digits = frac.padRight(scale, '0');
  final value =
      whole * _pow10(scale) + (digits.isEmpty ? 0 : int.parse(digits));
  return sign * value;
}

int _pow10(int n) {
  var v = 1;
  for (var i = 0; i < n; i++) {
    v *= 10;
  }
  return v;
}

int requireInt(Object? value, String field) {
  if (value is int) return value;
  if (value is num) return value.toInt();
  if (value is String && value.isNotEmpty) return int.parse(value);
  throw FormatException('missing $field');
}

int optionalInt(Object? value, [int fallback = 0]) {
  if (value == null) return fallback;
  return requireInt(value, 'int');
}

String scaledToJson(int value) => value.toString();
