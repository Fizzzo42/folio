import 'calculations.dart';
import 'exchange.dart';
import 'model.dart';
import 'money.dart';

/// A sale matched to the shares it closed.
class RealizedGain {
  RealizedGain({
    required this.security,
    required this.portfolioId,
    required this.acquired,
    required this.sold,
    required this.shares,
    required this.proceeds,
    required this.cost,
    required this.method,
    required this.closing,
    this.unmatchedShares = 0,
    this.tax = 0,
    this.fee = 0,
  });

  final Security security;
  final String portfolioId;
  final DateTime acquired;
  final DateTime sold;
  final int shares;
  final int proceeds;
  final int cost;
  final String method;

  /// `sale` for a sell, `delivery` for an outbound delivery.
  final String closing;
  final int unmatchedShares;
  final int tax;
  final int fee;

  int get gain => proceeds - cost;
}

class GainReport {
  GainReport({required this.fifo, required this.average});

  final List<RealizedGain> fifo;
  final List<RealizedGain> average;

  int total(List<RealizedGain> rows, String currency) {
    var sum = 0;
    for (final row in rows) {
      if (row.security.currency == currency) sum += row.gain;
    }
    return sum;
  }
}

/// FIFO and moving-average realized gains, in the security currency.
///
/// A buy's cost is the cash amount recorded on the portfolio transaction.
/// A sale's proceeds are that transaction's cash amount. Taxes and fees on
/// the sale are kept on the realized row. Portfolio transfers move the oldest
/// lots without realizing a gain. Partial lots are reduced with half-up
/// rounding.
///
/// A trade in another currency is converted into the security currency. The
/// gross-value unit on the trade supplies the rate when it is present;
/// otherwise [rates] does. A trade that cannot be converted is left out.
GainReport gainReport(Client client, {ExchangeRates? rates}) {
  final fifo = <RealizedGain>[];
  final average = <RealizedGain>[];
  for (final security in client.securities) {
    final events = <_Event>[];
    for (final portfolio in client.portfolios) {
      for (final tx in portfolio.transactions) {
        if (tx.securityId != security.uuid) continue;
        final cash = _inSecurityCurrency(tx, security, rates);
        if (cash == null) continue;
        events.add(
          _Event(
            portfolio.uuid,
            tx,
            cash,
            _charge(tx, security, rates, UnitType.tax),
            _charge(tx, security, rates, UnitType.fee),
          ),
        );
      }
    }
    events.sort((a, b) {
      final byDate = a.tx.date.compareTo(b.tx.date);
      if (byDate != 0) return byDate;
      return a.tx.uuid.compareTo(b.tx.uuid);
    });
    fifo.addAll(_fifo(security, events));
    average.addAll(_average(security, events));
  }
  return GainReport(fifo: fifo, average: average);
}

class _Event {
  _Event(this.portfolioId, this.tx, this.cash, this.tax, this.fee);
  final String portfolioId;
  final PortfolioTransaction tx;
  final int cash;
  final int tax;
  final int fee;
}

int? _inSecurityCurrency(
  PortfolioTransaction tx,
  Security security,
  ExchangeRates? rates,
) {
  if (tx.currency == security.currency) return tx.amount;
  for (final unit in tx.units) {
    if (unit.type != UnitType.grossValue ||
        unit.forexCurrency != security.currency ||
        unit.forexAmount == null) {
      continue;
    }
    if (unit.amount == 0) return unit.forexAmount;
    return multiplyDivideHalfUp(tx.amount, unit.forexAmount!, unit.amount);
  }
  return rates?.convert(tx.amount, tx.currency, security.currency, tx.date);
}

int _charge(
  PortfolioTransaction tx,
  Security security,
  ExchangeRates? rates,
  UnitType type,
) {
  final amount = tx.unitSum(type);
  if (amount == 0 || tx.currency == security.currency) return amount;
  for (final unit in tx.units) {
    if (unit.type != UnitType.grossValue ||
        unit.forexCurrency != security.currency ||
        unit.forexAmount == null) {
      continue;
    }
    if (unit.amount == 0) return amount;
    return multiplyDivideHalfUp(amount, unit.forexAmount!, unit.amount);
  }
  return rates?.convert(amount, tx.currency, security.currency, tx.date) ?? 0;
}

class _Lot {
  _Lot({required this.acquired, required this.shares, required this.cost});

  final DateTime acquired;
  int shares;
  int cost;
}

List<RealizedGain> _fifo(Security security, List<_Event> events) {
  final lots = <String, List<_Lot>>{};
  final usedTransfers = <PortfolioTransaction>{};
  final gains = <RealizedGain>[];
  for (var i = 0; i < events.length; i++) {
    final event = events[i];
    final tx = event.tx;
    final book = lots.putIfAbsent(event.portfolioId, () => []);
    if (tx.type == PortfolioTransactionType.transferOut) {
      final match = _matchTransfer(events, i, usedTransfers);
      if (match != null) {
        usedTransfers.add(tx);
        usedTransfers.add(match.tx);
        _moveLots(
          book,
          lots.putIfAbsent(match.portfolioId, () => []),
          tx.shares,
        );
        continue;
      }
    }
    if (usedTransfers.contains(tx)) continue;
    if (tx.type.isPurchase) {
      book.add(
        _Lot(acquired: dateOnly(tx.date), shares: tx.shares, cost: event.cash),
      );
      continue;
    }
    final closed = _consume(book, tx.shares);
    gains.add(
      RealizedGain(
        security: security,
        portfolioId: event.portfolioId,
        acquired: closed.acquired,
        sold: dateOnly(tx.date),
        shares: tx.shares,
        proceeds: event.cash,
        cost: closed.cost,
        method: 'fifo',
        closing: tx.type == PortfolioTransactionType.deliveryOutbound
            ? 'delivery'
            : 'sale',
        unmatchedShares: closed.unmatched,
        tax: event.tax,
        fee: event.fee,
      ),
    );
  }
  return gains;
}

List<RealizedGain> _average(Security security, List<_Event> events) {
  final cost = <String, int>{};
  final shares = <String, int>{};
  final usedTransfers = <PortfolioTransaction>{};
  final gains = <RealizedGain>[];
  for (var i = 0; i < events.length; i++) {
    final event = events[i];
    final tx = event.tx;
    final id = event.portfolioId;
    if (tx.type == PortfolioTransactionType.transferOut) {
      final match = _matchTransfer(events, i, usedTransfers);
      if (match != null && (shares[id] ?? 0) > 0) {
        usedTransfers.add(tx);
        usedTransfers.add(match.tx);
        final moved = multiplyDivideHalfUp(
          cost[id] ?? 0,
          tx.shares,
          shares[id]!,
        );
        cost[id] = (cost[id] ?? 0) - moved;
        shares[id] = (shares[id] ?? 0) - tx.shares;
        cost[match.portfolioId] = (cost[match.portfolioId] ?? 0) + moved;
        shares[match.portfolioId] =
            (shares[match.portfolioId] ?? 0) + tx.shares;
        continue;
      }
    }
    if (usedTransfers.contains(tx)) continue;
    if (tx.type.isPurchase) {
      cost[id] = (cost[id] ?? 0) + event.cash;
      shares[id] = (shares[id] ?? 0) + tx.shares;
      continue;
    }
    final held = shares[id] ?? 0;
    final basis = held <= 0
        ? 0
        : multiplyDivideHalfUp(
            cost[id] ?? 0,
            tx.shares > held ? held : tx.shares,
            held,
          );
    cost[id] = (cost[id] ?? 0) - basis;
    shares[id] = held - tx.shares;
    if ((shares[id] ?? 0) <= 0) {
      shares[id] = 0;
      cost[id] = 0;
    }
    gains.add(
      RealizedGain(
        security: security,
        portfolioId: id,
        acquired: dateOnly(tx.date),
        sold: dateOnly(tx.date),
        shares: tx.shares,
        proceeds: event.cash,
        cost: basis,
        method: 'average',
        closing: tx.type == PortfolioTransactionType.deliveryOutbound
            ? 'delivery'
            : 'sale',
        unmatchedShares: tx.shares > held ? tx.shares - held : 0,
        tax: event.tax,
        fee: event.fee,
      ),
    );
  }
  return gains;
}

_Event? _matchTransfer(
  List<_Event> events,
  int index,
  Set<PortfolioTransaction> used,
) {
  final tx = events[index].tx;
  if (tx.type != PortfolioTransactionType.transferOut) return null;
  for (var j = index + 1; j < events.length; j++) {
    final other = events[j];
    if (dateOnly(other.tx.date) != dateOnly(tx.date)) break;
    if (used.contains(other.tx)) continue;
    if (other.tx.type == PortfolioTransactionType.transferIn &&
        other.tx.shares == tx.shares &&
        other.portfolioId != events[index].portfolioId) {
      return other;
    }
  }
  return null;
}

void _moveLots(List<_Lot> from, List<_Lot> to, int shares) {
  var remaining = shares;
  while (remaining > 0 && from.isNotEmpty) {
    final lot = from.first;
    final take = remaining < lot.shares ? remaining : lot.shares;
    final part = take == lot.shares
        ? lot.cost
        : multiplyDivideHalfUp(lot.cost, take, lot.shares);
    to.add(_Lot(acquired: lot.acquired, shares: take, cost: part));
    lot.shares -= take;
    lot.cost -= part;
    remaining -= take;
    if (lot.shares == 0) from.removeAt(0);
  }
}

class _Closed {
  _Closed(this.cost, this.acquired, this.unmatched);
  final int cost;
  final DateTime acquired;
  final int unmatched;
}

_Closed _consume(List<_Lot> lots, int shares) {
  var remaining = shares;
  var cost = 0;
  DateTime acquired = DateTime.utc(1970);
  var started = false;
  while (remaining > 0 && lots.isNotEmpty) {
    final lot = lots.first;
    if (!started) {
      acquired = lot.acquired;
      started = true;
    }
    final take = remaining < lot.shares ? remaining : lot.shares;
    final part = take == lot.shares
        ? lot.cost
        : multiplyDivideHalfUp(lot.cost, take, lot.shares);
    cost += part;
    lot.shares -= take;
    lot.cost -= part;
    remaining -= take;
    if (lot.shares == 0) lots.removeAt(0);
  }
  return _Closed(cost, acquired, remaining);
}
