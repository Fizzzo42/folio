import 'dart:math' as math;

import 'model.dart';
import 'money.dart';

DateTime dateOnly(DateTime date) => DateTime.utc(date.year, date.month, date.day);

int signedAccountAmount(AccountTransaction tx) => tx.type.isCredit ? tx.amount : -tx.amount;

int signedShares(PortfolioTransaction tx) => tx.type.isPurchase ? tx.shares : -tx.shares;

/// Balance of [account] including transactions on or before [asOf].
int accountBalance(Account account, {DateTime? asOf}) {
  final limit = asOf == null ? null : dateOnly(asOf);
  var total = 0;
  for (final tx in account.transactions) {
    if (limit != null && dateOnly(tx.date).isAfter(limit)) continue;
    total += signedAccountAmount(tx);
  }
  return total;
}

class Holding {
  Holding({
    required this.security,
    required this.shares,
    required this.quote,
    required this.quoteDate,
    required this.marketValue,
    required this.costBasis,
    required this.sharesByPortfolio,
  });

  final Security security;
  final int shares;
  final int? quote;
  final DateTime? quoteDate;
  final int? marketValue;
  final int? costBasis;
  final Map<String, int> sharesByPortfolio;

  int? get unrealizedGain {
    if (marketValue == null || costBasis == null) return null;
    return marketValue! - costBasis!;
  }
}

Price? priceOn(Security security, DateTime day) {
  final limit = dateOnly(day);
  Price? best;
  for (final price in security.prices) {
    final d = dateOnly(price.date);
    if (d.isAfter(limit)) continue;
    if (best == null || dateOnly(best.date).isBefore(d)) best = price;
  }
  if (security.latest != null && !dateOnly(security.latest!.date).isAfter(limit)) {
    if (best == null || dateOnly(best.date).isBefore(dateOnly(security.latest!.date))) {
      best = security.latest;
    }
  }
  return best;
}

/// Shares held and moving-average cost, in the security's currency.
///
/// Cost includes fees and taxes embedded in the cash amount of purchases, then
/// reduces proportionally when shares leave. Transactions in another currency
/// still change the share count, but they leave [Holding.costBasis] unset
/// because Folio does not invent an exchange rate.
List<Holding> holdingsOf(Client client, {DateTime? asOf}) {
  final limit = asOf == null ? null : dateOnly(asOf);
  final result = <Holding>[];
  for (final security in client.securities) {
    final byPortfolio = <String, int>{};
    final txs = <_ShareLot>[];
    for (final portfolio in client.portfolios) {
      for (final tx in portfolio.transactions) {
        if (tx.securityId != security.uuid) continue;
        if (limit != null && dateOnly(tx.date).isAfter(limit)) continue;
        final delta = signedShares(tx);
        byPortfolio[portfolio.uuid] = (byPortfolio[portfolio.uuid] ?? 0) + delta;
        txs.add(_ShareLot(tx, delta));
      }
    }
    final shares = byPortfolio.values.fold(0, (s, v) => s + v);
    txs.sort((a, b) {
      final byDate = a.tx.date.compareTo(b.tx.date);
      if (byDate != 0) return byDate;
      return a.tx.uuid.compareTo(b.tx.uuid);
    });
    int? cost;
    var trackedShares = 0;
    var foreign = false;
    for (final lot in txs) {
      final tx = lot.tx;
      if (tx.currency != security.currency) {
        foreign = true;
      }
      if (lot.delta > 0) {
        if (!foreign) {
          cost = (cost ?? 0) + tx.amount;
        }
        trackedShares += lot.delta;
      } else if (lot.delta < 0) {
        final sold = -lot.delta;
        if (!foreign && cost != null && trackedShares > 0) {
          final removed = multiplyDivideHalfUp(cost, sold, trackedShares);
          cost -= removed;
        }
        trackedShares -= sold;
        if (trackedShares == 0) cost = 0;
      }
    }
    final quote = priceOn(security, limit ?? DateTime.utc(9999, 12, 31));
    final market = quote == null || shares == 0 ? (shares == 0 ? 0 : null) : marketValueCents(shares, quote.value);
    result.add(Holding(
      security: security,
      shares: shares,
      quote: quote?.value,
      quoteDate: quote?.date,
      marketValue: shares == 0 ? 0 : market,
      costBasis: foreign ? null : cost,
      sharesByPortfolio: byPortfolio,
    ));
  }
  return result;
}

class _ShareLot {
  _ShareLot(this.tx, this.delta);
  final PortfolioTransaction tx;
  final int delta;
}

class DividendTotal {
  DividendTotal({
    required this.currency,
    required this.net,
    required this.gross,
    required this.tax,
    required this.fees,
    required this.count,
  });

  final String currency;
  final int net;
  final int gross;
  final int tax;
  final int fees;
  final int count;
}

List<DividendTotal> dividendTotals(Client client, {DateTime? from, DateTime? to}) {
  final fromDay = from == null ? null : dateOnly(from);
  final toDay = to == null ? null : dateOnly(to);
  final byCurrency = <String, DividendTotal>{};
  for (final account in client.accounts) {
    for (final tx in account.transactions) {
      if (tx.type != AccountTransactionType.dividends) continue;
      final day = dateOnly(tx.date);
      if (fromDay != null && day.isBefore(fromDay)) continue;
      if (toDay != null && day.isAfter(toDay)) continue;
      final current = byCurrency[tx.currency];
      final tax = tx.unitSum(UnitType.tax);
      final fees = tx.unitSum(UnitType.fee);
      byCurrency[tx.currency] = DividendTotal(
        currency: tx.currency,
        net: (current?.net ?? 0) + tx.amount,
        gross: (current?.gross ?? 0) + tx.grossAmount,
        tax: (current?.tax ?? 0) + tax,
        fees: (current?.fees ?? 0) + fees,
        count: (current?.count ?? 0) + 1,
      );
    }
  }
  final list = byCurrency.values.toList()..sort((a, b) => a.currency.compareTo(b.currency));
  return list;
}

class PerformancePoint {
  PerformancePoint({
    required this.date,
    required this.value,
    required this.delta,
    required this.accumulated,
    required this.inbound,
    required this.outbound,
  });

  final DateTime date;
  final int value;
  final double delta;
  final double accumulated;
  final int inbound;
  final int outbound;
}

class PerformanceSeries {
  PerformanceSeries({
    required this.currency,
    required this.points,
    required this.warnings,
  });

  final String currency;
  final List<PerformancePoint> points;
  final List<String> warnings;

  double get ttwror => points.isEmpty ? 0 : points.last.accumulated;

  double? get ttwrorAnnualized {
    if (points.length < 2) return ttwror;
    final days = points.last.date.difference(points.first.date).inDays;
    if (days <= 0) return ttwror;
    final base = 1 + ttwror;
    if (base <= 0) return null;
    return _pow(base, 365 / days) - 1;
  }

  /// Largest peak-to-trough decline of the growth index `1 + accumulated`.
  double get maxDrawdown {
    var peak = 1.0;
    var worst = 0.0;
    for (final point in points) {
      final index = 1 + point.accumulated;
      if (index > peak) peak = index;
      if (peak > 0) {
        final dd = (peak - index) / peak;
        if (dd > worst) worst = dd;
      }
    }
    return worst;
  }
}

/// True time-weighted rate of return for one currency.
///
/// The interval is half-open `(start, end]`, matching Portfolio Performance.
/// External flows are deposits, removals, and inbound or outbound deliveries.
/// Buys, sells, dividends, interest, fees, and taxes stay inside the portfolio
/// and affect the valuation instead of the linking formula.
///
/// Securities and accounts in other currencies are left out. Folio does not
/// apply a historical exchange rate unless a future phase loads one.
PerformanceSeries ttwror(
  Client client, {
  required String currency,
  DateTime? start,
  DateTime? end,
}) {
  final warnings = <String>[];
  final bounds = _bounds(client, currency);
  if (bounds == null) {
    return PerformanceSeries(currency: currency, points: [], warnings: warnings);
  }
  final startDay = dateOnly(start ?? bounds.start.subtract(const Duration(days: 1)));
  final endDay = dateOnly(end ?? bounds.end);
  if (endDay.isBefore(startDay)) {
    return PerformanceSeries(currency: currency, points: [], warnings: ['End date is before the start date.']);
  }
  final days = endDay.difference(startDay).inDays;
  if (days > 20000) {
    warnings.add('Performance window is longer than 20,000 days and was not calculated.');
    return PerformanceSeries(currency: currency, points: [], warnings: warnings);
  }

  final accounts = client.accounts.where((a) => a.currency == currency).toList();
  final securities = client.securities.where((s) => s.currency == currency).toList();
  final ignored = client.securities.where((s) => s.currency != currency).length +
      client.accounts.where((a) => a.currency != currency).length;
  if (ignored > 0) {
    warnings.add('$currency performance leaves out holdings and accounts in other currencies.');
  }

  final accountTx = <AccountTransaction>[];
  for (final account in accounts) {
    accountTx.addAll(account.transactions);
  }
  accountTx.sort((a, b) => a.date.compareTo(b.date));
  final internalTransfers = _matchedTransfers(accountTx);

  final portfolioTx = <PortfolioTransaction>[];
  for (final portfolio in client.portfolios) {
    for (final tx in portfolio.transactions) {
      final security = client.security(tx.securityId);
      if (security != null && security.currency == currency) portfolioTx.add(tx);
    }
  }
  portfolioTx.sort((a, b) => a.date.compareTo(b.date));

  final priceCursors = securities.map((s) => _PriceCursor(s)).toList();
  var accountIndex = 0;
  var portfolioIndex = 0;
  var cash = 0;
  final shares = {for (final s in securities) s.uuid: 0};

  int valuation() {
    var total = cash;
    for (final cursor in priceCursors) {
      final held = shares[cursor.security.uuid] ?? 0;
      final quote = cursor.current;
      if (held != 0 && quote != null) {
        total += marketValueCents(held, quote.value);
      }
    }
    return total;
  }

  final points = <PerformancePoint>[];
  var previous = 0;
  for (var offset = 0; offset <= days; offset++) {
    final day = startDay.add(Duration(days: offset));
    var inbound = 0;
    var outbound = 0;
    while (accountIndex < accountTx.length && !dateOnly(accountTx[accountIndex].date).isAfter(day)) {
      final tx = accountTx[accountIndex++];
      cash += signedAccountAmount(tx);
      if (!dateOnly(tx.date).isAfter(startDay) || internalTransfers.contains(tx)) continue;
      if (tx.type == AccountTransactionType.deposit || tx.type == AccountTransactionType.transferIn) {
        inbound += tx.amount;
      } else if (tx.type == AccountTransactionType.removal || tx.type == AccountTransactionType.transferOut) {
        outbound += tx.amount;
      }
    }
    while (portfolioIndex < portfolioTx.length && !dateOnly(portfolioTx[portfolioIndex].date).isAfter(day)) {
      final tx = portfolioTx[portfolioIndex++];
      if (tx.securityId != null) {
        shares[tx.securityId!] = (shares[tx.securityId!] ?? 0) + signedShares(tx);
      }
      if (!dateOnly(tx.date).isAfter(startDay)) continue;
      if (tx.type == PortfolioTransactionType.deliveryInbound) inbound += tx.amount;
      if (tx.type == PortfolioTransactionType.deliveryOutbound) outbound += tx.amount;
    }
    for (final cursor in priceCursors) {
      cursor.advanceTo(day);
    }
    final value = valuation();
    double delta = 0;
    var accumulated = points.isEmpty ? 0.0 : points.last.accumulated;
    if (offset > 0) {
      final denominator = previous + inbound;
      if (denominator == 0) {
        delta = 0;
      } else {
        delta = (value + outbound) / denominator - 1;
      }
      accumulated = ((accumulated + 1) * (delta + 1)) - 1;
    }
    points.add(PerformancePoint(
      date: day,
      value: value,
      delta: delta,
      accumulated: accumulated,
      inbound: inbound,
      outbound: outbound,
    ));
    previous = value;
  }
  return PerformanceSeries(currency: currency, points: points, warnings: warnings);
}

/// Transfers between two accounts of the same currency are internal. A transfer
/// whose other leg is in a different currency stays an external flow.
Set<AccountTransaction> _matchedTransfers(List<AccountTransaction> transactions) {
  final inbound = transactions.where((tx) => tx.type == AccountTransactionType.transferIn).toList();
  final internal = <AccountTransaction>{};
  for (final outbound in transactions.where((tx) => tx.type == AccountTransactionType.transferOut)) {
    final index = inbound.indexWhere(
      (tx) => !internal.contains(tx) && tx.amount == outbound.amount && dateOnly(tx.date) == dateOnly(outbound.date),
    );
    if (index >= 0) {
      internal.add(outbound);
      internal.add(inbound[index]);
    }
  }
  return internal;
}

class _Span {
  _Span(this.start, this.end);
  final DateTime start;
  final DateTime end;
}

_Span? _bounds(Client client, String currency) {
  DateTime? min;
  DateTime? max;
  void consider(DateTime date) {
    final day = dateOnly(date);
    if (min == null || day.isBefore(min!)) min = day;
    if (max == null || day.isAfter(max!)) max = day;
  }

  for (final account in client.accounts.where((a) => a.currency == currency)) {
    for (final tx in account.transactions) {
      consider(tx.date);
    }
  }
  for (final security in client.securities.where((s) => s.currency == currency)) {
    for (final price in security.prices) {
      consider(price.date);
    }
    if (security.latest != null) consider(security.latest!.date);
  }
  for (final portfolio in client.portfolios) {
    for (final tx in portfolio.transactions) {
      final security = client.security(tx.securityId);
      if (security != null && security.currency == currency) consider(tx.date);
    }
  }
  if (min == null || max == null) return null;
  return _Span(min!, max!);
}

class _PriceCursor {
  _PriceCursor(this.security) {
    prices = [...security.prices]..sort((a, b) => a.date.compareTo(b.date));
    if (security.latest != null) {
      prices.add(security.latest!);
      prices.sort((a, b) => a.date.compareTo(b.date));
    }
  }

  final Security security;
  late final List<Price> prices;
  int index = 0;
  Price? current;

  void advanceTo(DateTime day) {
    while (index < prices.length && !dateOnly(prices[index].date).isAfter(day)) {
      current = prices[index];
      index++;
    }
  }
}

List<PerformanceSeries> performanceSeries(Client client) {
  final currencies = <String>{client.baseCurrency};
  for (final account in client.accounts) {
    currencies.add(account.currency);
  }
  for (final security in client.securities) {
    currencies.add(security.currency);
  }
  final series = <PerformanceSeries>[];
  for (final currency in currencies) {
    final perf = ttwror(client, currency: currency);
    if (perf.points.isEmpty) continue;
    final moved = perf.points.any((p) => p.value != 0 || p.inbound != 0 || p.outbound != 0);
    if (moved) series.add(perf);
  }
  series.sort((a, b) {
    if (a.currency == client.baseCurrency) return -1;
    if (b.currency == client.baseCurrency) return 1;
    return a.currency.compareTo(b.currency);
  });
  return series;
}

/// Annual internal rate of return.
///
/// [values] are investor cash flows: contributions are negative, withdrawals
/// and the ending value are positive. The method follows Portfolio
/// Performance: net present value discounted with `rate^(days/365)`, solved
/// with a bisection guess and Newton's method. The returned number is the
/// rate minus one, so `0.05` means 5 percent a year.
double? irr(List<DateTime> dates, List<double> values) {
  if (dates.isEmpty || dates.length != values.length) return null;
  if (values.every((v) => v == 0)) return null;
  final days = <int>[];
  final start = dateOnly(dates.first);
  for (final date in dates) {
    days.add(dateOnly(date).difference(start).inDays);
  }
  double npv(double rate) {
    if (rate <= 0) return double.nan;
    var answer = 0.0;
    for (var i = 0; i < days.length; i++) {
      answer += values[i] / _pow(rate, days[i] / 365.0);
    }
    return answer;
  }

  final left = values.last;
  final right = values.fold<double>(0, (s, v) => s + v);
  double guess;
  if (left == 0 || right == 0 || _sign(left) == _sign(right)) {
    guess = 1.05;
  } else {
    guess = _halve(npv, 0, 1, left, right);
  }
  final solved = _newton(npv, guess);
  if (solved == null || solved.isNaN || solved.isInfinite) return null;
  return solved - 1;
}

/// IRR of one currency from the day before the first event through [end].
double? portfolioIrr(Client client, {required String currency, DateTime? end}) {
  final series = ttwror(client, currency: currency, end: end);
  if (series.points.length < 2) return null;
  final dates = <DateTime>[];
  final values = <double>[];
  final first = series.points.first;
  if (first.value != 0) {
    dates.add(first.date);
    values.add(-first.value / moneyFactor);
  }
  for (var i = 1; i < series.points.length; i++) {
    final point = series.points[i];
    final flow = point.outbound - point.inbound;
    if (flow != 0) {
      dates.add(point.date);
      values.add(flow / moneyFactor);
    }
  }
  final last = series.points.last;
  if (last.value != 0) {
    dates.add(last.date);
    values.add(last.value / moneyFactor);
  }
  if (values.isEmpty) return null;
  return irr(dates, values);
}

int _sign(double v) => v > 0 ? 1 : (v < 0 ? -1 : 0);

double _halve(double Function(double) f, double left, double right, double fLeft, double fRight) {
  if (_sign(fLeft) == _sign(fRight)) {
    throw StateError('IRR interval endpoints must have different signs');
  }
  final center = (left + right) / 2;
  if (right - left < 0.001) return center;
  final fCenter = f(center == 0 ? 1e-9 : center);
  if (fCenter == 0) return center;
  if (_sign(fCenter) == _sign(fRight)) {
    return _halve(f, left, center, fLeft, fCenter);
  }
  return _halve(f, center, right, fCenter, fRight);
}

double? _newton(double Function(double) f, double guess) {
  const stop = 0.00001;
  var delta = 1.0;
  var xi = guess;
  for (var i = 0; delta > stop && i < 500; i++) {
    final slope = _derivative(f, xi);
    final y = f(xi);
    if (slope == 0 || y.isNaN || slope.isNaN) return null;
    final next = xi - y / slope;
    if (next.isNaN || next.isInfinite) return null;
    delta = (next - xi).abs();
    xi = next;
  }
  return xi;
}

double _derivative(double Function(double) f, double x) {
  final step = x.abs() / 1e6;
  final delta = step == 0 ? 1e-6 : step;
  return (f(x + delta) - f(x - delta)) / (2 * delta);
}

double _pow(double base, double exp) {
  if (exp == 0) return 1;
  if (base <= 0) return double.nan;
  return math.pow(base, exp).toDouble();
}
