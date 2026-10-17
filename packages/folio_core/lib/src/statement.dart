import 'calculations.dart';
import 'exchange.dart';
import 'model.dart';
import 'money.dart';

/// The categories in Portfolio Performance's client performance snapshot.
///
/// The interval is half-open: [start] is the valuation date that is excluded
/// from the transactions, and [end] is included. Figures are cents in the
/// client's base currency.
class PerformanceStatement {
  PerformanceStatement({
    required this.initialValue,
    required this.finalValue,
    required this.capitalGains,
    required this.realizedCapitalGains,
    required this.earnings,
    required this.fees,
    required this.taxes,
    required this.transfers,
    required this.currencyGains,
  });

  final int initialValue;
  final int finalValue;
  final int capitalGains;
  final int realizedCapitalGains;
  final int earnings;
  final int fees;
  final int taxes;
  final int transfers;
  final int currencyGains;

  /// Cents by which [finalValue] differs from the other categories.
  ///
  /// The 2–14 January 2015 fixture sums to 285,431 and the final value is
  /// 285,432. Portfolio Performance publishes that split. Its absolute delta
  /// ignores the opening value, transfers, and the final value, so the
  /// categories are not an identity. The published figures stay as printed.
  int get categoryResidual =>
      finalValue -
      (initialValue +
          capitalGains +
          realizedCapitalGains +
          earnings -
          fees -
          taxes +
          currencyGains +
          transfers);
}

bool _inPeriod(DateTime date, DateTime start, DateTime end) {
  final day = dateOnly(date);
  return day.isAfter(dateOnly(start)) && !day.isAfter(dateOnly(end));
}

/// Snapshot categories for [start] through [end], using [rates] (units of
/// foreign currency per euro). A currency with no rate is converted 1:1, which
/// is what Portfolio Performance's test converter does for an unknown code.
PerformanceStatement performanceStatement(
  Client client,
  ExchangeRates rates, {
  required DateTime start,
  required DateTime end,
}) {
  final base = client.baseCurrency;
  int convert(int cents, String currency, DateTime day) {
    if (currency == base) return cents;
    return rates.convert(cents, currency, base, day) ?? cents;
  }

  final initial =
      portfolioTotal(client, rates, currency: base, asOf: start) ?? 0;
  final ending = portfolioTotal(client, rates, currency: base, asOf: end) ?? 0;

  var earnings = 0;
  var fees = 0;
  var taxes = 0;
  var deposits = 0;
  var removals = 0;

  for (final account in client.accounts) {
    for (final tx in account.transactions) {
      if (!_inPeriod(tx.date, start, end)) continue;
      final value = convert(tx.amount, tx.currency, tx.date);
      switch (tx.type) {
        case AccountTransactionType.dividends:
        case AccountTransactionType.interest:
          earnings += convert(tx.grossAmount, tx.currency, tx.date);
          fees += convert(tx.unitSum(UnitType.fee), tx.currency, tx.date);
          taxes += convert(tx.unitSum(UnitType.tax), tx.currency, tx.date);
        case AccountTransactionType.interestCharge:
          earnings -= value;
        case AccountTransactionType.deposit:
          deposits += value;
        case AccountTransactionType.removal:
          removals += value;
        case AccountTransactionType.fees:
          fees += value;
        case AccountTransactionType.feesRefund:
          fees -= value;
        case AccountTransactionType.taxes:
          taxes += value;
        case AccountTransactionType.taxRefund:
          taxes -= value;
        case AccountTransactionType.buy:
        case AccountTransactionType.sell:
        case AccountTransactionType.transferIn:
        case AccountTransactionType.transferOut:
          break;
      }
    }
  }

  for (final portfolio in client.portfolios) {
    for (final tx in portfolio.transactions) {
      if (!_inPeriod(tx.date, start, end)) continue;
      fees += convert(tx.unitSum(UnitType.fee), tx.currency, tx.date);
      taxes += convert(tx.unitSum(UnitType.tax), tx.currency, tx.date);
      switch (tx.type) {
        case PortfolioTransactionType.deliveryInbound:
          deposits += convert(tx.amount, tx.currency, tx.date);
        case PortfolioTransactionType.deliveryOutbound:
          removals += convert(tx.amount, tx.currency, tx.date);
        default:
          break;
      }
    }
  }

  final currencyGains = _currencyGains(client, start, end, convert);
  final capital = _periodCapitalGains(client, rates, start, end, convert);
  return PerformanceStatement(
    initialValue: initial,
    finalValue: ending,
    capitalGains: capital.unrealized,
    realizedCapitalGains: capital.realized,
    earnings: earnings,
    fees: fees,
    taxes: taxes,
    transfers: deposits - removals,
    currencyGains: currencyGains,
  );
}

int _currencyGains(
  Client client,
  DateTime start,
  DateTime end,
  int Function(int cents, String currency, DateTime day) convert,
) {
  final base = client.baseCurrency;
  var total = 0;
  for (final account in client.accounts) {
    if (account.currency == base) continue;
    total -= convert(
      accountBalance(account, asOf: start),
      account.currency,
      start,
    );
    for (final tx in account.transactions) {
      if (!_inPeriod(tx.date, start, end)) continue;
      final value = convert(tx.amount, tx.currency, tx.date);
      switch (tx.type) {
        case AccountTransactionType.dividends:
        case AccountTransactionType.interest:
        case AccountTransactionType.deposit:
        case AccountTransactionType.taxRefund:
        case AccountTransactionType.sell:
        case AccountTransactionType.feesRefund:
        case AccountTransactionType.transferIn:
          total -= value;
        case AccountTransactionType.removal:
        case AccountTransactionType.fees:
        case AccountTransactionType.interestCharge:
        case AccountTransactionType.taxes:
        case AccountTransactionType.buy:
        case AccountTransactionType.transferOut:
          total += value;
      }
    }
    total += convert(accountBalance(account, asOf: end), account.currency, end);
  }
  return total;
}

class _Capital {
  _Capital(this.realized, this.unrealized);
  final int realized;
  final int unrealized;
}

class _Line {
  _Line({
    required this.owner,
    required this.shares,
    required this.value,
    required this.valueForex,
    required this.opening,
  }) : originalShares = shares;

  String owner;
  int shares;
  final int originalShares;
  int value;
  int valueForex;
  final bool opening;
}

class _Trade {
  _Trade(this.portfolioId, this.tx);
  final String portfolioId;
  final PortfolioTransaction tx;
}

/// Capital gains inside a reporting interval.
///
/// The opening position is valued at the market price on [start], in the
/// reporting currency. Purchases inside the interval add their gross cost
/// (taxes and fees stay in the fees and taxes categories). Sales realize
/// gross proceeds minus that cost, oldest lots first, and only against lots
/// in the same portfolio. A transfer moves the lot. The unrealized figure is
/// the closing market value minus the cost still open.
_Capital _periodCapitalGains(
  Client client,
  ExchangeRates rates,
  DateTime start,
  DateTime end,
  int Function(int cents, String currency, DateTime day) convert,
) {
  final base = client.baseCurrency;
  var realized = 0;
  var unrealized = 0;
  final opening = holdingsOf(client, asOf: start);
  final closing = holdingsOf(client, asOf: end);

  for (final security in client.securities) {
    final fifo = <_Line>[];
    final open = opening.firstWhere(
      (holding) => holding.security.uuid == security.uuid,
    );
    final openQuote = priceOn(security, start);
    for (final portfolio in client.portfolios) {
      final shares = open.sharesByPortfolio[portfolio.uuid] ?? 0;
      if (shares <= 0 || openQuote == null) continue;
      final forex = marketValueCents(shares, openQuote.value);
      fifo.add(
        _Line(
          owner: portfolio.uuid,
          shares: shares,
          value: convert(forex, security.currency, start),
          valueForex: forex,
          opening: true,
        ),
      );
    }

    final trades = <_Trade>[];
    for (final portfolio in client.portfolios) {
      for (final tx in portfolio.transactions) {
        if (tx.securityId != security.uuid) continue;
        if (!_inPeriod(tx.date, start, end)) continue;
        trades.add(_Trade(portfolio.uuid, tx));
      }
    }
    trades.sort((a, b) {
      final byDate = a.tx.date.compareTo(b.tx.date);
      if (byDate != 0) return byDate;
      return a.tx.uuid.compareTo(b.tx.uuid);
    });

    final moved = <PortfolioTransaction>{};
    for (var i = 0; i < trades.length; i++) {
      final trade = trades[i];
      final tx = trade.tx;
      if (moved.contains(tx)) continue;
      if (tx.type == PortfolioTransactionType.transferOut) {
        final match = _matchInbound(trades, i, moved);
        if (match != null) {
          moved.add(tx);
          moved.add(match.tx);
          _transferLots(fifo, trade.portfolioId, match.portfolioId, tx.shares);
        }
        continue;
      }
      if (tx.type == PortfolioTransactionType.transferIn) continue;
      if (tx.type == PortfolioTransactionType.buy ||
          tx.type == PortfolioTransactionType.deliveryInbound) {
        final forex = _amountIn(tx, security.currency, rates, tx.date);
        fifo.add(
          _Line(
            owner: trade.portfolioId,
            shares: tx.shares,
            value: _grossTerm(tx, security, base, convert),
            valueForex: forex,
            opening: false,
          ),
        );
        continue;
      }
      if (tx.type != PortfolioTransactionType.sell &&
          tx.type != PortfolioTransactionType.deliveryOutbound) {
        continue;
      }
      final proceeds = _grossTerm(tx, security, base, convert);
      var sold = tx.shares;
      for (final line in fifo) {
        if (line.owner != trade.portfolioId || line.shares == 0 || sold <= 0)
          continue;
        final take = sold < line.shares ? sold : line.shares;
        final cost = multiplyDivideHalfUp(take, line.value, line.shares);
        final costForex = multiplyDivideHalfUp(
          take,
          line.valueForex,
          line.shares,
        );
        final endValue = multiplyDivideHalfUp(take, proceeds, tx.shares);
        realized += endValue - cost;
        line.shares -= take;
        line.value -= cost;
        line.valueForex -= costForex;
        sold -= take;
      }
    }

    _squashOpenings(fifo, security, base, start, convert);

    final close = closing.firstWhere(
      (holding) => holding.security.uuid == security.uuid,
    );
    final endQuote = priceOn(security, end);
    var endForex = 0;
    if (endQuote != null) {
      for (final shares in close.sharesByPortfolio.values) {
        if (shares <= 0) continue;
        endForex += marketValueCents(shares, endQuote.value);
      }
    }
    if (endForex == 0) continue;
    final basis = fifo.fold<int>(0, (sum, line) => sum + line.value);
    unrealized += convert(endForex, security.currency, end) - basis;
  }
  return _Capital(realized, unrealized);
}

/// Gross proceeds or cost in the reporting currency.
///
/// A gross-value unit recorded on the trade wins over the historic rate when
/// the security is already priced in that currency.
int _grossTerm(
  PortfolioTransaction tx,
  Security security,
  String base,
  int Function(int cents, String currency, DateTime day) convert,
) {
  if (tx.currency == base) return tx.grossAmount;
  if (security.currency == base) {
    for (final unit in tx.units) {
      if (unit.type == UnitType.grossValue &&
          unit.forexCurrency == base &&
          unit.forexAmount != null) {
        return unit.forexAmount!;
      }
    }
  }
  return convert(tx.grossAmount, tx.currency, tx.date);
}

int _amountIn(
  PortfolioTransaction tx,
  String currency,
  ExchangeRates rates,
  DateTime day,
) {
  if (tx.currency == currency) return tx.grossAmount;
  for (final unit in tx.units) {
    if (unit.type != UnitType.grossValue) continue;
    if (unit.forexCurrency == currency && unit.forexAmount != null)
      return unit.forexAmount!;
    if (unit.currency == currency) return unit.amount;
  }
  return rates.convert(tx.grossAmount, tx.currency, currency, day) ??
      tx.grossAmount;
}

void _squashOpenings(
  List<_Line> fifo,
  Security security,
  String base,
  DateTime start,
  int Function(int cents, String currency, DateTime day) convert,
) {
  if (security.currency == base) return;
  final open = fifo
      .where((line) => line.opening && line.shares == line.originalShares)
      .toList();
  if (open.length < 2) return;
  var shares = 0;
  var forex = 0;
  for (final line in open) {
    shares += line.shares;
    forex += line.valueForex;
  }
  fifo.removeWhere(open.contains);
  fifo.insert(
    0,
    _Line(
      owner: open.first.owner,
      shares: shares,
      value: convert(forex, security.currency, start),
      valueForex: forex,
      opening: true,
    ),
  );
}

_Trade? _matchInbound(
  List<_Trade> trades,
  int index,
  Set<PortfolioTransaction> moved,
) {
  final tx = trades[index].tx;
  for (var j = index + 1; j < trades.length; j++) {
    final other = trades[j];
    if (dateOnly(other.tx.date) != dateOnly(tx.date)) break;
    if (moved.contains(other.tx)) continue;
    if (other.tx.type == PortfolioTransactionType.transferIn &&
        other.tx.shares == tx.shares &&
        other.portfolioId != trades[index].portfolioId) {
      return other;
    }
  }
  return null;
}

void _transferLots(List<_Line> fifo, String from, String to, int shares) {
  var remaining = shares;
  for (var i = 0; i < fifo.length && remaining > 0; i++) {
    final line = fifo[i];
    if (line.owner != from || line.shares == 0) continue;
    final take = remaining < line.shares ? remaining : line.shares;
    final value = multiplyDivideHalfUp(take, line.value, line.shares);
    final forex = multiplyDivideHalfUp(take, line.valueForex, line.shares);
    final moved = _Line(
      owner: to,
      shares: take,
      value: value,
      valueForex: forex,
      opening: false,
    );
    line.shares -= take;
    line.value -= value;
    line.valueForex -= forex;
    fifo.insert(i + 1, moved);
    i++;
    remaining -= take;
  }
}
