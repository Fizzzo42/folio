import 'dart:math' as math;

import 'exchange.dart';
import 'model.dart';
import 'money.dart';

DateTime dateOnly(DateTime date) =>
    DateTime.utc(date.year, date.month, date.day);

int signedAccountAmount(AccountTransaction tx) =>
    tx.type.isCredit ? tx.amount : -tx.amount;

int signedShares(PortfolioTransaction tx) =>
    tx.type.isPurchase ? tx.shares : -tx.shares;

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
  if (security.latest != null &&
      !dateOnly(security.latest!.date).isAfter(limit)) {
    if (best == null ||
        dateOnly(best.date).isBefore(dateOnly(security.latest!.date))) {
      best = security.latest;
    }
  }
  if (best != null) return best;
  // A date before the first historic quote uses that quote. A future
  // "latest" quote is not pulled backwards.
  Price? earliest;
  for (final price in security.prices) {
    if (earliest == null ||
        dateOnly(price.date).isBefore(dateOnly(earliest.date))) {
      earliest = price;
    }
  }
  return earliest;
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
        byPortfolio[portfolio.uuid] =
            (byPortfolio[portfolio.uuid] ?? 0) + delta;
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
    final market = quote == null || shares == 0
        ? (shares == 0 ? 0 : null)
        : marketValueCents(shares, quote.value);
    result.add(
      Holding(
        security: security,
        shares: shares,
        quote: quote?.value,
        quoteDate: quote?.date,
        marketValue: shares == 0 ? 0 : market,
        costBasis: foreign ? null : cost,
        sharesByPortfolio: byPortfolio,
      ),
    );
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

List<DividendTotal> dividendTotals(
  Client client, {
  DateTime? from,
  DateTime? to,
}) {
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
  final list = byCurrency.values.toList()
    ..sort((a, b) => a.currency.compareTo(b.currency));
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
  ///
  /// Leading days with a zero valuation are skipped, matching the drawdown
  /// that starts on the first day the portfolio actually holds assets.
  double get maxDrawdown {
    var startAt = 0;
    while (startAt < points.length && points[startAt].value == 0) {
      startAt++;
    }
    if (startAt >= points.length) return 0;
    var peak = 1 + points[startAt].accumulated;
    var worst = 0.0;
    for (var i = startAt; i < points.length; i++) {
      final index = 1 + points[i].accumulated;
      if (index > peak) peak = index;
      if (peak > 0) {
        final dd = (peak - index) / peak;
        if (dd > worst) worst = dd;
      }
    }
    return worst;
  }

  /// Calendar days of the longest stretch since a previous peak.
  ///
  /// Portfolio Performance measures this on the growth index, including the
  /// day a new peak is made. A series that never falls still reports the
  /// longest gap between peaks.
  int get maxDrawdownDuration {
    if (points.isEmpty) return 0;
    var startAt = 0;
    while (startAt < points.length && points[startAt].value == 0) {
      startAt++;
    }
    if (startAt >= points.length) startAt = points.length - 1;
    var peak = 1 + points[startAt].accumulated;
    var peakDate = points[startAt].date;
    var worst = 0;
    for (var i = startAt; i < points.length; i++) {
      final point = points[i];
      final span = point.date.difference(peakDate).inDays;
      if (span > worst) worst = span;
      final index = 1 + point.accumulated;
      if (index > peak) {
        peak = index;
        peakDate = point.date;
      }
    }
    return worst;
  }

  /// Most recent day's simple return.
  double get delta => points.isEmpty ? 0 : points.last.delta;

  /// Invested capital at the last point.
  ///
  /// It starts as the opening valuation. Each later day adds deposits and
  /// inbound deliveries and subtracts withdrawals and outbound deliveries.
  int get investedCapital {
    if (points.isEmpty) return 0;
    var invested = points.first.value;
    for (final point in points.skip(1)) {
      invested += point.inbound - point.outbound;
    }
    return invested;
  }

  /// Last total minus [investedCapital]. This is the DELTA widget.
  int get capitalDelta {
    if (points.isEmpty) return 0;
    return points.last.value - investedCapital;
  }

  /// Ending value minus opening value, after putting external flows back.
  ///
  /// Deposits and inbound deliveries are subtracted and withdrawals are added,
  /// so the result is the profit earned inside the portfolio. For a series
  /// that starts at the interval's opening valuation, this equals [capitalDelta].
  int get absoluteChange {
    if (points.isEmpty) return 0;
    var flows = 0;
    for (final point in points.skip(1)) {
      flows += point.inbound - point.outbound;
    }
    return points.last.value - points.first.value - flows;
  }

  /// Standard deviation of daily log returns, as Portfolio Performance reports it.
  ///
  /// The first day, empty days, and exchange holidays (weekends plus the
  /// default calendar) are left out. The result is not scaled by √365.
  double? get volatility => _logDeviation(semi: false);

  /// Semi-deviation around the same mean log return. Only days below the mean
  /// contribute, and the divisor stays the full filtered count.
  double? get semiVolatility => _logDeviation(semi: true);

  double? _logDeviation({required bool semi}) {
    if (points.length < 2) return null;
    final logs = <double>[];
    for (var i = 1; i < points.length; i++) {
      final point = points[i];
      final previous = points[i - 1];
      if (point.value == 0 || previous.value == 0) continue;
      if (isExchangeHoliday(point.date)) continue;
      final base = 1 + point.delta;
      if (base <= 0) continue;
      logs.add(math.log(base));
    }
    if (logs.length <= 1) return 0;
    final mean =
        logs.fold<double>(0, (sum, value) => sum + value) / logs.length;
    var standard = 0.0;
    var below = 0.0;
    for (final value in logs) {
      final add = (value - mean) * (value - mean);
      standard += add;
      if (value < mean) below += add;
    }
    final count = logs.length;
    final temp = semi ? below : standard;
    return math.sqrt(temp / (count - 1) * count);
  }
}

/// Weekends and the holidays on Portfolio Performance's default trade calendar.
bool isExchangeHoliday(DateTime day) {
  final date = dateOnly(day);
  if (date.weekday == DateTime.saturday || date.weekday == DateTime.sunday)
    return true;
  if (date.month == 1 && date.day == 1) return true;
  if (date.month == 5 && date.day == 1) return true;
  if (date.month == 12 && (date.day == 24 || date.day == 25 || date.day == 26))
    return true;
  final easter = _easterSunday(date.year);
  if (date == easter.subtract(const Duration(days: 2))) return true;
  if (date == easter.add(const Duration(days: 1))) return true;
  return false;
}

/// A Portfolio Performance reporting-period code, measured back from [relative].
///
/// `L1Y0` is the last year. `T1` is the last trading day on the default
/// exchange calendar. `D5` is the last five calendar days. `Z` is the previous
/// calendar year. `X` is year to date. `F2014-01-31_2014-07-31` is an explicit
/// from-to interval. Unknown codes return null and the caller keeps the full
/// history.
({DateTime start, DateTime end})? reportingWindow(
  String? code,
  DateTime relative,
) {
  if (code == null || code.isEmpty) return null;
  final end = dateOnly(relative);
  final kind = code[0];
  final rest = code.substring(1);
  if (kind == 'L') {
    final yearMark = rest.indexOf('Y');
    if (yearMark < 0) return null;
    final years = int.tryParse(rest.substring(0, yearMark));
    final months = int.tryParse(rest.substring(yearMark + 1));
    if (years == null || months == null) return null;
    return (start: _shiftMonths(end, -(years * 12 + months)), end: end);
  }
  if (kind == 'D') {
    final days = int.tryParse(rest);
    if (days == null) return null;
    return (start: end.subtract(Duration(days: days)), end: end);
  }
  if (kind == 'T') {
    final days = int.tryParse(rest);
    if (days == null || days < 0) return null;
    var start = end;
    var left = days;
    while (left > 0) {
      start = start.subtract(const Duration(days: 1));
      if (!isExchangeHoliday(start)) left--;
    }
    return (start: start, end: end);
  }
  // Previous calendar year. 25 May 2023 covers 31 Dec 2021 through 31 Dec 2022.
  if (kind == 'Z' && rest.isEmpty) {
    final year = end.year - 1;
    return (
      start: DateTime.utc(year - 1, 12, 31),
      end: DateTime.utc(year, 12, 31),
    );
  }
  // Year to date, measured from the reporting date rather than the wall clock,
  // so a 2023 file is not compared with the current year.
  if (kind == 'X' && rest.isEmpty) {
    return (start: DateTime.utc(end.year - 1, 12, 31), end: end);
  }
  // From-to: F2014-01-31_2014-07-31. The dates are the interval bounds.
  if (kind == 'F') {
    final parts = rest.split('_');
    if (parts.length != 2) return null;
    final start = DateTime.tryParse(parts[0]);
    final finish = DateTime.tryParse(parts[1]);
    if (start == null || finish == null) return null;
    return (start: dateOnly(start), end: dateOnly(finish));
  }
  return null;
}

DateTime _shiftMonths(DateTime day, int months) {
  final total = day.year * 12 + (day.month - 1) + months;
  final year = total ~/ 12;
  var monthIndex = total % 12;
  if (monthIndex < 0) {
    monthIndex += 12;
  }
  final month = monthIndex + 1;
  final last = DateTime.utc(year, month + 1, 0).day;
  return DateTime.utc(year, month, day.day > last ? last : day.day);
}

/// Gregorian computus. The result is Easter Sunday in UTC.
DateTime _easterSunday(int year) {
  final a = year % 19;
  final b = year ~/ 100;
  final c = year % 100;
  final d = b ~/ 4;
  final e = b % 4;
  final f = (b + 8) ~/ 25;
  final g = (b - f + 1) ~/ 3;
  final h = (19 * a + b - d - g + 15) % 30;
  final i = c ~/ 4;
  final k = c % 4;
  final l = (32 + 2 * e + 2 * i - h - k) % 7;
  final m = (a + 11 * h + 22 * l) ~/ 451;
  final month = (h + l - 7 * m + 114) ~/ 31;
  final day = ((h + l - 7 * m + 114) % 31) + 1;
  return DateTime.utc(year, month, day);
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
    return PerformanceSeries(
      currency: currency,
      points: [],
      warnings: warnings,
    );
  }
  final startDay = dateOnly(
    start ?? bounds.start.subtract(const Duration(days: 1)),
  );
  final endDay = dateOnly(end ?? bounds.end);
  if (endDay.isBefore(startDay)) {
    return PerformanceSeries(
      currency: currency,
      points: [],
      warnings: ['End date is before the start date.'],
    );
  }
  final days = endDay.difference(startDay).inDays;
  if (days > 20000) {
    warnings.add(
      'Performance window is longer than 20,000 days and was not calculated.',
    );
    return PerformanceSeries(
      currency: currency,
      points: [],
      warnings: warnings,
    );
  }

  final accounts = client.accounts
      .where((a) => a.currency == currency)
      .toList();
  final securities = client.securities
      .where((s) => s.currency == currency)
      .toList();
  final ignored =
      client.securities.where((s) => s.currency != currency).length +
      client.accounts.where((a) => a.currency != currency).length;
  if (ignored > 0) {
    warnings.add(
      '$currency performance leaves out holdings and accounts in other currencies.',
    );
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
      if (security != null && security.currency == currency)
        portfolioTx.add(tx);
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
    while (accountIndex < accountTx.length &&
        !dateOnly(accountTx[accountIndex].date).isAfter(day)) {
      final tx = accountTx[accountIndex++];
      cash += signedAccountAmount(tx);
      if (!dateOnly(tx.date).isAfter(startDay) ||
          internalTransfers.contains(tx))
        continue;
      if (tx.type == AccountTransactionType.deposit) {
        inbound += tx.amount;
      } else if (tx.type == AccountTransactionType.removal) {
        outbound += tx.amount;
      }
    }
    while (portfolioIndex < portfolioTx.length &&
        !dateOnly(portfolioTx[portfolioIndex].date).isAfter(day)) {
      final tx = portfolioTx[portfolioIndex++];
      if (tx.securityId != null) {
        shares[tx.securityId!] =
            (shares[tx.securityId!] ?? 0) + signedShares(tx);
      }
      if (!dateOnly(tx.date).isAfter(startDay)) continue;
      if (tx.type == PortfolioTransactionType.deliveryInbound)
        inbound += tx.amount;
      if (tx.type == PortfolioTransactionType.deliveryOutbound)
        outbound += tx.amount;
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
    points.add(
      PerformancePoint(
        date: day,
        value: value,
        delta: delta,
        accumulated: accumulated,
        inbound: inbound,
        outbound: outbound,
      ),
    );
    previous = value;
  }
  return PerformanceSeries(
    currency: currency,
    points: points,
    warnings: warnings,
  );
}

/// Time-weighted return of the whole client in [currency], converting other
/// currencies with [rates]. Missing rates are left out and named in
/// [PerformanceSeries.warnings].
PerformanceSeries ttwrorConverted(
  Client client,
  ExchangeRates rates, {
  required String currency,
  DateTime? start,
  DateTime? end,
}) {
  final warnings = <String>[];
  final bounds = _boundsAny(client);
  if (bounds == null) {
    return PerformanceSeries(
      currency: currency,
      points: [],
      warnings: warnings,
    );
  }
  final startDay = dateOnly(
    start ?? bounds.start.subtract(const Duration(days: 1)),
  );
  final endDay = dateOnly(end ?? bounds.end);
  if (endDay.isBefore(startDay)) {
    return PerformanceSeries(
      currency: currency,
      points: [],
      warnings: ['End date is before the start date.'],
    );
  }
  final days = endDay.difference(startDay).inDays;
  if (days > 20000) {
    warnings.add(
      'Performance window is longer than 20,000 days and was not calculated.',
    );
    return PerformanceSeries(
      currency: currency,
      points: [],
      warnings: warnings,
    );
  }

  final missing = <String>{};
  int? money(int cents, String code, DateTime day) {
    final converted = rates.convert(cents, code, currency, day);
    if (converted == null) missing.add(code);
    return converted;
  }

  final accountTx = <AccountTransaction>[];
  for (final account in client.accounts) {
    accountTx.addAll(account.transactions);
  }
  accountTx.sort((a, b) => a.date.compareTo(b.date));
  final internalTransfers = _matchedTransfers(accountTx);
  final portfolioTx = <PortfolioTransaction>[];
  for (final portfolio in client.portfolios) {
    for (final tx in portfolio.transactions) {
      portfolioTx.add(tx);
    }
  }
  portfolioTx.sort((a, b) => a.date.compareTo(b.date));
  final priceCursors = client.securities.map(_PriceCursor.new).toList();
  var accountIndex = 0;
  var portfolioIndex = 0;
  final cash = <String, int>{};
  final shares = {for (final security in client.securities) security.uuid: 0};

  int valuation(DateTime day) {
    var total = 0;
    for (final entry in cash.entries) {
      if (entry.value == 0) continue;
      total += money(entry.value, entry.key, day) ?? 0;
    }
    for (final cursor in priceCursors) {
      final held = shares[cursor.security.uuid] ?? 0;
      final quote = cursor.current;
      if (held == 0 || quote == null) continue;
      final native = marketValueCents(held, quote.value);
      total += money(native, cursor.security.currency, day) ?? 0;
    }
    return total;
  }

  final points = <PerformancePoint>[];
  var previous = 0;
  for (var offset = 0; offset <= days; offset++) {
    final day = startDay.add(Duration(days: offset));
    var inbound = 0;
    var outbound = 0;
    while (accountIndex < accountTx.length &&
        !dateOnly(accountTx[accountIndex].date).isAfter(day)) {
      final tx = accountTx[accountIndex++];
      cash[tx.currency] = (cash[tx.currency] ?? 0) + signedAccountAmount(tx);
      if (!dateOnly(tx.date).isAfter(startDay) ||
          internalTransfers.contains(tx))
        continue;
      final flow = money(tx.amount, tx.currency, day);
      if (flow == null) continue;
      if (tx.type == AccountTransactionType.deposit) {
        inbound += flow;
      } else if (tx.type == AccountTransactionType.removal) {
        outbound += flow;
      }
    }
    while (portfolioIndex < portfolioTx.length &&
        !dateOnly(portfolioTx[portfolioIndex].date).isAfter(day)) {
      final tx = portfolioTx[portfolioIndex++];
      if (tx.securityId != null) {
        shares[tx.securityId!] =
            (shares[tx.securityId!] ?? 0) + signedShares(tx);
      }
      if (!dateOnly(tx.date).isAfter(startDay)) continue;
      if (tx.type == PortfolioTransactionType.deliveryInbound ||
          tx.type == PortfolioTransactionType.deliveryOutbound) {
        final flow = money(tx.amount, tx.currency, day);
        if (flow == null) continue;
        if (tx.type == PortfolioTransactionType.deliveryInbound)
          inbound += flow;
        if (tx.type == PortfolioTransactionType.deliveryOutbound)
          outbound += flow;
      }
    }
    for (final cursor in priceCursors) {
      cursor.advanceTo(day);
    }
    final value = valuation(day);
    double delta = 0;
    var accumulated = points.isEmpty ? 0.0 : points.last.accumulated;
    if (offset > 0) {
      final denominator = previous + inbound;
      if (denominator != 0) {
        delta = (value + outbound) / denominator - 1;
      }
      accumulated = ((accumulated + 1) * (delta + 1)) - 1;
    }
    points.add(
      PerformancePoint(
        date: day,
        value: value,
        delta: delta,
        accumulated: accumulated,
        inbound: inbound,
        outbound: outbound,
      ),
    );
    previous = value;
  }
  if (missing.isNotEmpty) {
    final codes = missing.toList()..sort();
    warnings.add(
      '${codes.join(', ')} ${codes.length == 1 ? 'has' : 'have'} no euro rate, so ${codes.length == 1 ? 'it is' : 'they are'} left out of the $currency total.',
    );
  }
  return PerformanceSeries(
    currency: currency,
    points: points,
    warnings: warnings,
  );
}

_Span? _boundsAny(Client client) {
  DateTime? min;
  DateTime? max;
  void consider(DateTime date) {
    final day = dateOnly(date);
    if (min == null || day.isBefore(min!)) min = day;
    if (max == null || day.isAfter(max!)) max = day;
  }

  for (final account in client.accounts) {
    for (final tx in account.transactions) {
      consider(tx.date);
    }
  }
  for (final security in client.securities) {
    for (final price in security.prices) {
      consider(price.date);
    }
    if (security.latest != null) consider(security.latest!.date);
  }
  for (final portfolio in client.portfolios) {
    for (final tx in portfolio.transactions) {
      consider(tx.date);
    }
  }
  if (min == null || max == null) return null;
  return _Span(min!, max!);
}

/// Cash plus holdings, marked in [currency] with [rates].
int? portfolioTotal(
  Client client,
  ExchangeRates rates, {
  required String currency,
  DateTime? asOf,
}) {
  final day = dateOnly(asOf ?? DateTime.utc(9999, 12, 31));
  var total = 0;
  var missing = false;
  for (final account in client.accounts) {
    final balance = accountBalance(account, asOf: asOf);
    if (balance == 0) continue;
    final converted = rates.convert(balance, account.currency, currency, day);
    if (converted == null) {
      missing = true;
      continue;
    }
    total += converted;
  }
  for (final holding in holdingsOf(client, asOf: asOf)) {
    final value = holding.marketValue;
    if (value == null || value == 0) continue;
    final on = holding.quoteDate ?? day;
    final converted = rates.convert(
      value,
      holding.security.currency,
      currency,
      on,
    );
    if (converted == null) {
      missing = true;
      continue;
    }
    total += converted;
  }
  if (missing && total == 0) return null;
  return total;
}

/// Transfers between two accounts of the same currency are internal. A transfer
/// whose other leg is in a different currency stays an external flow.
Set<AccountTransaction> _matchedTransfers(
  List<AccountTransaction> transactions,
) {
  final inbound = transactions
      .where((tx) => tx.type == AccountTransactionType.transferIn)
      .toList();
  final internal = <AccountTransaction>{};
  for (final outbound in transactions.where(
    (tx) => tx.type == AccountTransactionType.transferOut,
  )) {
    final index = inbound.indexWhere(
      (tx) =>
          !internal.contains(tx) &&
          tx.amount == outbound.amount &&
          dateOnly(tx.date) == dateOnly(outbound.date),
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
  for (final security in client.securities.where(
    (s) => s.currency == currency,
  )) {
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
  _PriceCursor(this.security);

  final Security security;
  Price? current;

  void advanceTo(DateTime day) {
    current = priceOn(security, day);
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
    final moved = perf.points.any(
      (p) => p.value != 0 || p.inbound != 0 || p.outbound != 0,
    );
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
  return irrOfSeries(ttwror(client, currency: currency, end: end));
}

double? portfolioIrrConverted(
  Client client,
  ExchangeRates rates, {
  required String currency,
  DateTime? end,
}) {
  return irrOfSeries(
    ttwrorConverted(client, rates, currency: currency, end: end),
  );
}

double? irrOfSeries(PerformanceSeries series) {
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

double _halve(
  double Function(double) f,
  double left,
  double right,
  double fLeft,
  double fRight,
) {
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

/// Quote-only series used for a benchmark security.
///
/// The window ends on the last quote when that quote is earlier than [end].
/// [firstHolding] is the first day the client index is non-zero. The series
/// starts on that day, or one day earlier when the holding begins after
/// [start], and never before the first quote.
PerformanceSeries quoteIndex(
  Security security, {
  required DateTime start,
  required DateTime end,
  DateTime? firstHolding,
}) {
  final prices = [...security.prices];
  if (security.latest != null &&
      prices.every(
        (price) => dateOnly(price.date) != dateOnly(security.latest!.date),
      )) {
    prices.add(security.latest!);
  }
  prices.sort((a, b) => a.date.compareTo(b.date));
  if (prices.isEmpty) {
    return PerformanceSeries(
      currency: security.currency,
      points: const [],
      warnings: ['${security.label} has no quotes.'],
    );
  }
  final intervalStart = dateOnly(start);
  final intervalEnd = dateOnly(end);
  final firstPrice = dateOnly(prices.first.date);
  final lastPrice = dateOnly(prices.last.date);
  if (firstPrice.isAfter(intervalEnd)) {
    return PerformanceSeries(
      currency: security.currency,
      points: const [],
      warnings: ['${security.label} has no quotes in this window.'],
    );
  }
  var startDate = dateOnly(firstHolding ?? intervalEnd);
  if (startDate.isAfter(intervalStart)) {
    startDate = startDate.subtract(const Duration(days: 1));
  }
  if (firstPrice.isAfter(startDate)) startDate = firstPrice;
  var endDate = intervalEnd;
  if (lastPrice.isBefore(endDate)) endDate = lastPrice;
  if (endDate.isBefore(startDate)) {
    return PerformanceSeries(
      currency: security.currency,
      points: const [],
      warnings: ['${security.label} has no quotes in this window.'],
    );
  }
  final points = <PerformancePoint>[];
  var previous = 0;
  var accumulated = 0.0;
  for (
    var offset = 0;
    offset <= endDate.difference(startDate).inDays;
    offset++
  ) {
    final day = startDate.add(Duration(days: offset));
    final quote = priceOn(security, day);
    final value = quote?.value ?? 0;
    var delta = 0.0;
    if (offset > 0 && previous != 0) {
      delta = (value - previous) / previous;
      accumulated = ((accumulated + 1) * (delta + 1)) - 1;
    }
    points.add(
      PerformancePoint(
        date: day,
        value: value,
        delta: delta,
        accumulated: accumulated,
        inbound: 0,
        outbound: 0,
      ),
    );
    previous = value;
  }
  return PerformanceSeries(
    currency: security.currency,
    points: points,
    warnings: const [],
  );
}

/// A client that contains only [security] and the flows that belong to it.
///
/// Buys and sells become deliveries, with taxes removed from the amount.
/// A dividend is kept and then removed, so the cash does not stay in the
/// account but the dividend still counts as a return. Account taxes are
/// dropped. This is the filter behind a single-security performance index.
Client investmentClient(Client client, Security security) {
  final filtered = Client(
    version: client.version,
    baseCurrency: client.baseCurrency,
    securities: [security],
  );
  final accounts = <String, Account>{};
  final portfolios = <String, Portfolio>{};

  Account accountFor(Account source) {
    return accounts.putIfAbsent(source.uuid, () {
      final copy = Account(
        uuid: source.uuid,
        name: source.name,
        currency: source.currency,
      );
      filtered.accounts.add(copy);
      return copy;
    });
  }

  Portfolio portfolioFor(Portfolio source) {
    return portfolios.putIfAbsent(source.uuid, () {
      final copy = Portfolio(
        uuid: source.uuid,
        name: source.name,
        referenceAccountId: source.referenceAccountId,
      );
      filtered.portfolios.add(copy);
      final reference = client.account(source.referenceAccountId);
      if (reference != null) accountFor(reference);
      return copy;
    });
  }

  List<TransactionUnit> withoutTax(List<TransactionUnit> units) =>
      units.where((unit) => unit.type != UnitType.tax).toList();

  for (final portfolio in client.portfolios) {
    for (final tx in portfolio.transactions) {
      if (tx.securityId != security.uuid) continue;
      final taxes = tx.unitSum(UnitType.tax);
      switch (tx.type) {
        case PortfolioTransactionType.buy:
        case PortfolioTransactionType.deliveryInbound:
          portfolioFor(portfolio).transactions.add(
            PortfolioTransaction(
              uuid: tx.uuid,
              date: tx.date,
              currency: tx.currency,
              amount: tx.amount - taxes,
              shares: tx.shares,
              type: PortfolioTransactionType.deliveryInbound,
              securityId: security.uuid,
              note: tx.note,
              units: withoutTax(tx.units),
            ),
          );
        case PortfolioTransactionType.sell:
        case PortfolioTransactionType.deliveryOutbound:
          portfolioFor(portfolio).transactions.add(
            PortfolioTransaction(
              uuid: tx.uuid,
              date: tx.date,
              currency: tx.currency,
              amount: tx.amount + taxes,
              shares: tx.shares,
              type: PortfolioTransactionType.deliveryOutbound,
              securityId: security.uuid,
              note: tx.note,
              units: withoutTax(tx.units),
            ),
          );
        case PortfolioTransactionType.transferIn:
        case PortfolioTransactionType.transferOut:
          portfolioFor(portfolio).transactions.add(tx);
      }
    }
  }

  for (final account in client.accounts) {
    for (final tx in account.transactions) {
      if (tx.securityId != security.uuid) continue;
      final taxes = tx.unitSum(UnitType.tax);
      switch (tx.type) {
        case AccountTransactionType.dividends:
          final gross = tx.amount + taxes;
          accountFor(account).transactions.add(
            AccountTransaction(
              uuid: tx.uuid,
              date: tx.date,
              currency: tx.currency,
              amount: gross,
              type: AccountTransactionType.dividends,
              securityId: security.uuid,
              note: tx.note,
              units: withoutTax(tx.units),
            ),
          );
          accountFor(account).transactions.add(
            AccountTransaction(
              uuid: '${tx.uuid}-removal',
              date: tx.date,
              currency: tx.currency,
              amount: gross,
              type: AccountTransactionType.removal,
            ),
          );
        case AccountTransactionType.fees:
          accountFor(account).transactions.add(tx);
          accountFor(account).transactions.add(
            AccountTransaction(
              uuid: '${tx.uuid}-deposit',
              date: tx.date,
              currency: tx.currency,
              amount: tx.amount,
              type: AccountTransactionType.deposit,
            ),
          );
        case AccountTransactionType.feesRefund:
          accountFor(account).transactions.add(tx);
          accountFor(account).transactions.add(
            AccountTransaction(
              uuid: '${tx.uuid}-removal',
              date: tx.date,
              currency: tx.currency,
              amount: tx.amount,
              type: AccountTransactionType.removal,
            ),
          );
        case AccountTransactionType.taxes:
        case AccountTransactionType.taxRefund:
          break;
        default:
          break;
      }
    }
  }
  return filtered;
}

/// Time-weighted return of one security, using [investmentClient].
PerformanceSeries ttwrorForInvestment(
  Client client,
  Security security, {
  DateTime? start,
  DateTime? end,
}) {
  return ttwror(
    investmentClient(client, security),
    currency: security.currency,
    start: start,
    end: end,
  );
}
