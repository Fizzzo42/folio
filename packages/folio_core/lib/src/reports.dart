import 'calculations.dart';
import 'exchange.dart';
import 'model.dart';

/// 100% on Portfolio Performance's weight scale.
const int classificationFullWeight = 10000;

/// One line of the statement of assets, in the ledger's base currency.
class AssetLine {
  AssetLine({
    required this.name,
    required this.kind,
    required this.currency,
    required this.nativeValue,
    required this.value,
    required this.share,
    this.shares,
    this.quote,
  });

  /// `security` or `cash`.
  final String kind;
  final String name;
  final String currency;
  final int? shares;
  final int? quote;

  /// Market value in [currency], before conversion.
  final int nativeValue;

  /// Value in the base currency. Null when no exchange rate exists.
  final int? value;

  /// [value] divided by the statement total. Null when [value] is null or the
  /// total is zero.
  final double? share;
}

class AssetStatement {
  AssetStatement({
    required this.currency,
    required this.asOf,
    required this.lines,
    required this.total,
    required this.missing,
  });

  final String currency;
  final DateTime? asOf;
  final List<AssetLine> lines;
  final int total;
  final List<String> missing;
}

/// Securities with a non-zero holding and accounts with a non-zero balance.
///
/// Valuations use the quote on or before [asOf] and the same exchange-rate
/// rounding as [portfolioTotal]. A zero balance is left out. The share is the
/// converted value divided by the sum of converted values.
AssetStatement statementOfAssets(
  Client client,
  ExchangeRates rates, {
  DateTime? asOf,
}) {
  final day = dateOnly(asOf ?? DateTime.utc(9999, 12, 31));
  final missing = <String>{};
  final lines = <AssetLine>[];
  var total = 0;

  void add({
    required String name,
    required String kind,
    required String currency,
    required int nativeValue,
    required int? value,
    int? shares,
    int? quote,
  }) {
    if (kind == 'cash' && nativeValue == 0) return;
    if (kind == 'security' && (shares == null || shares == 0)) return;
    if (value == null) {
      missing.add(currency);
    } else {
      total += value;
    }
    lines.add(
      AssetLine(
        name: name,
        kind: kind,
        currency: currency,
        nativeValue: nativeValue,
        value: value,
        share: null,
        shares: shares,
        quote: quote,
      ),
    );
  }

  for (final account in client.accounts) {
    final balance = accountBalance(account, asOf: asOf);
    add(
      name: account.name,
      kind: 'cash',
      currency: account.currency,
      nativeValue: balance,
      value: rates.convert(balance, account.currency, client.baseCurrency, day),
    );
  }
  for (final holding in holdingsOf(client, asOf: asOf)) {
    if (holding.shares == 0) continue;
    final native = holding.marketValue;
    final on = holding.quoteDate ?? day;
    add(
      name: holding.security.label,
      kind: 'security',
      currency: holding.security.currency,
      nativeValue: native ?? 0,
      value: native == null
          ? null
          : rates.convert(
              native,
              holding.security.currency,
              client.baseCurrency,
              on,
            ),
      shares: holding.shares,
      quote: holding.quote,
    );
  }

  lines.sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
  final withShare = [
    for (final line in lines)
      AssetLine(
        name: line.name,
        kind: line.kind,
        currency: line.currency,
        nativeValue: line.nativeValue,
        value: line.value,
        share: line.value == null || total == 0 ? null : line.value! / total,
        shares: line.shares,
        quote: line.quote,
      ),
  ];
  return AssetStatement(
    currency: client.baseCurrency,
    asOf: asOf ?? latestLedgerDate(client),
    lines: withShare,
    total: total,
    missing: missing.toList()..sort(),
  );
}

DateTime? latestLedgerDate(Client client) {
  DateTime? latest;
  void consider(DateTime date) {
    final day = dateOnly(date);
    if (latest == null || day.isAfter(latest!)) latest = day;
  }

  for (final account in client.accounts) {
    for (final tx in account.transactions) {
      consider(tx.date);
    }
  }
  for (final portfolio in client.portfolios) {
    for (final tx in portfolio.transactions) {
      consider(tx.date);
    }
  }
  for (final security in client.securities) {
    for (final price in security.prices) {
      consider(price.date);
    }
    if (security.latest != null) consider(security.latest!.date);
  }
  return latest;
}

class AllocationNode {
  AllocationNode({
    required this.name,
    required this.classification,
    required this.weight,
    required this.actual,
    this.color,
    this.unassigned = false,
    List<AllocationNode>? children,
  }) : children = children ?? [];

  final String name;
  final bool classification;
  final bool unassigned;
  final String? color;
  final int weight;
  int actual;
  int? target;
  final List<AllocationNode> children;

  int? get delta {
    final goal = target;
    if (goal == null) return null;
    return actual - goal;
  }
}

class AllocationReport {
  AllocationReport({
    required this.name,
    required this.currency,
    required this.total,
    required this.classification,
    required this.unassigned,
    required this.missing,
  });

  final String name;
  final String currency;
  final int total;
  final AllocationNode classification;
  final AllocationNode unassigned;
  final List<String> missing;

  /// Top-level categories, direct root assignments, and unassigned value.
  List<AllocationNode> get slices {
    final nodes = classification.children
        .where((node) => node.actual > 0)
        .toList();
    if (unassigned.actual > 0) nodes.add(unassigned);
    return nodes;
  }
}

/// Category values and rebalancing targets for one taxonomy.
///
/// An assignment contributes `round(value * weight / 10000)`, with the same
/// half-up-toward-positive rule as Java's `Math.round`. Anything assigned less
/// than 100% is the remainder on Unassigned. A category target is its weight
/// times the parent's target after the parent's direct assignments, which is
/// how Portfolio Performance's rebalancing column is filled. Unassigned has
/// weight 0, so its target is 0.
AllocationReport taxonomyAllocation(
  Client client,
  Taxonomy taxonomy,
  ExchangeRates rates, {
  DateTime? asOf,
}) {
  final valued = _vehicleValues(client, rates, asOf);
  final byId = {for (final row in valued) row.id: row};
  final classification = _classificationNode(taxonomy.root, byId);
  final used = <String, int>{};
  _collectWeights(taxonomy.root, used);
  final unassignedChildren = <AllocationNode>[];
  for (final row in valued) {
    final assigned = used[row.id] ?? 0;
    if (assigned >= classificationFullWeight ||
        row.value == null ||
        row.value == 0) {
      continue;
    }
    final remainder = classificationFullWeight - assigned;
    unassignedChildren.add(
      AllocationNode(
        name: row.name,
        classification: false,
        weight: remainder,
        actual: _weighted(row.value!, remainder),
      ),
    );
  }
  unassignedChildren.sort(
    (a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()),
  );
  final unassigned = AllocationNode(
    name: 'Unassigned',
    classification: true,
    weight: 0,
    actual: 0,
    unassigned: true,
    children: unassignedChildren,
  );
  unassigned.actual = unassignedChildren.fold(
    0,
    (sum, node) => sum + node.actual,
  );
  final virtualTarget = classification.actual;
  _setTargets(classification, virtualTarget, 0);
  _setTargets(unassigned, virtualTarget, 0);
  final total = valued.fold<int>(0, (sum, row) => sum + (row.value ?? 0));
  return AllocationReport(
    name: taxonomy.name,
    currency: client.baseCurrency,
    total: total,
    classification: classification,
    unassigned: unassigned,
    missing:
        valued.map((row) => row.missing).whereType<String>().toSet().toList()
          ..sort(),
  );
}

class _VehicleValue {
  _VehicleValue({
    required this.id,
    required this.name,
    required this.value,
    this.missing,
  });

  final String id;
  final String name;
  final int? value;
  final String? missing;
}

List<_VehicleValue> _vehicleValues(
  Client client,
  ExchangeRates rates,
  DateTime? asOf,
) {
  final day = dateOnly(asOf ?? DateTime.utc(9999, 12, 31));
  final rows = <_VehicleValue>[];
  for (final account in client.accounts) {
    final balance = accountBalance(account, asOf: asOf);
    final value = rates.convert(
      balance,
      account.currency,
      client.baseCurrency,
      day,
    );
    rows.add(
      _VehicleValue(
        id: account.uuid,
        name: account.name,
        value: value,
        missing: value == null && balance != 0 ? account.currency : null,
      ),
    );
  }
  for (final holding in holdingsOf(client, asOf: asOf)) {
    final native = holding.marketValue;
    final on = holding.quoteDate ?? day;
    final value = native == null
        ? null
        : rates.convert(
            native,
            holding.security.currency,
            client.baseCurrency,
            on,
          );
    rows.add(
      _VehicleValue(
        id: holding.security.uuid,
        name: holding.security.label,
        value: value,
        missing: value == null && native != null && native != 0
            ? holding.security.currency
            : null,
      ),
    );
  }
  return rows;
}

AllocationNode _classificationNode(
  ClassificationNode node,
  Map<String, _VehicleValue> byId,
) {
  final children = <AllocationNode>[
    for (final child in node.children) _classificationNode(child, byId),
    for (final assignment in node.assignments)
      AllocationNode(
        name:
            byId[assignment.investmentVehicleId]?.name ??
            assignment.investmentVehicleId,
        classification: false,
        weight: assignment.weight,
        actual: _weighted(
          byId[assignment.investmentVehicleId]?.value ?? 0,
          assignment.weight,
        ),
      ),
  ];
  final built = AllocationNode(
    name: node.name,
    classification: true,
    weight: node.weight,
    actual: 0,
    color: node.color,
    children: children,
  );
  built.actual = children.fold(0, (sum, child) => sum + child.actual);
  return built;
}

void _collectWeights(ClassificationNode node, Map<String, int> used) {
  for (final child in node.children) {
    _collectWeights(child, used);
  }
  for (final assignment in node.assignments) {
    used[assignment.investmentVehicleId] =
        (used[assignment.investmentVehicleId] ?? 0) + assignment.weight;
  }
}

void _setTargets(AllocationNode node, int parentTarget, int parentDirect) {
  if (!node.classification) return;
  node.target = _weighted(parentTarget - parentDirect, node.weight);
  final direct = node.children
      .where((child) => !child.classification)
      .fold<int>(0, (sum, child) => sum + child.actual);
  for (final child in node.children.where((child) => child.classification)) {
    _setTargets(child, node.target!, direct);
  }
}

/// `Math.round(amount * weight / 10000)`.
int _weighted(int amount, int weight) {
  if (amount == 0 || weight == 0) return 0;
  return (amount * weight / classificationFullWeight + 0.5).floor();
}

enum PaymentMode { dividends, interest, earnings, taxes, fees }

class PaymentLine {
  PaymentLine({required this.name, required this.months});

  final String name;

  /// Twelve month totals, January first.
  final List<int> months;

  int get total => months.fold(0, (sum, value) => sum + value);
}

class PaymentCalendar {
  PaymentCalendar({
    required this.year,
    required this.mode,
    required this.currency,
    required this.lines,
    required this.months,
    required this.missing,
  });

  final int year;
  final PaymentMode mode;
  final String currency;
  final List<PaymentLine> lines;

  /// Twelve month totals, January first.
  final List<int> months;
  final List<String> missing;

  int get total => months.fold(0, (sum, value) => sum + value);
}

/// Dividends, interest, taxes, and fees for one calendar year.
///
/// Amounts are gross, then signed the way the payments view signs them: a
/// debit is negative. Taxes and fees on a dividend reduce the taxes and fees
/// modes and are not subtracted again from the dividend. Values are converted
/// into the base currency on the transaction date.
PaymentCalendar paymentCalendar(
  Client client,
  ExchangeRates rates, {
  required int year,
  PaymentMode mode = PaymentMode.earnings,
}) {
  final buckets = <String, List<int>>{};
  final missing = <String>{};

  void book(String name, DateTime date, int cents, String currency) {
    if (date.year != year || cents == 0) return;
    final converted = rates.convert(
      cents,
      currency,
      client.baseCurrency,
      dateOnly(date),
    );
    if (converted == null) {
      if (cents != 0) missing.add(currency);
      return;
    }
    final months = buckets.putIfAbsent(name, () => List<int>.filled(12, 0));
    months[date.month - 1] += converted;
  }

  for (final account in client.accounts) {
    for (final tx in account.transactions) {
      final security = client.security(tx.securityId);
      final name = security?.label ?? account.name;
      switch (mode) {
        case PaymentMode.dividends:
          if (tx.type == AccountTransactionType.dividends) {
            book(name, tx.date, tx.grossAmount, tx.currency);
          }
        case PaymentMode.interest:
          if (tx.type == AccountTransactionType.interest ||
              tx.type == AccountTransactionType.interestCharge) {
            final signed = tx.type.isDebit ? -tx.grossAmount : tx.grossAmount;
            book(name, tx.date, signed, tx.currency);
          }
        case PaymentMode.earnings:
          if (tx.type == AccountTransactionType.dividends ||
              tx.type == AccountTransactionType.interest ||
              tx.type == AccountTransactionType.interestCharge) {
            final signed = tx.type.isDebit ? -tx.grossAmount : tx.grossAmount;
            book(name, tx.date, signed, tx.currency);
          }
        case PaymentMode.taxes:
          book(name, tx.date, _taxAmount(tx), tx.currency);
        case PaymentMode.fees:
          book(name, tx.date, _feeAmount(tx), tx.currency);
      }
    }
  }
  if (mode == PaymentMode.taxes || mode == PaymentMode.fees) {
    for (final portfolio in client.portfolios) {
      for (final tx in portfolio.transactions) {
        final security = client.security(tx.securityId);
        final amount = mode == PaymentMode.taxes
            ? -tx.unitSum(UnitType.tax)
            : -tx.unitSum(UnitType.fee);
        book(security?.label ?? portfolio.name, tx.date, amount, tx.currency);
      }
    }
  }

  final lines = [
    for (final entry in buckets.entries)
      if (entry.value.any((value) => value != 0))
        PaymentLine(name: entry.key, months: entry.value),
  ]..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
  final months = List<int>.filled(12, 0);
  for (final line in lines) {
    for (var i = 0; i < 12; i++) {
      months[i] += line.months[i];
    }
  }
  return PaymentCalendar(
    year: year,
    mode: mode,
    currency: client.baseCurrency,
    lines: lines,
    months: months,
    missing: missing.toList()..sort(),
  );
}

int _taxAmount(AccountTransaction tx) {
  if (tx.type == AccountTransactionType.taxes) return -tx.amount;
  if (tx.type == AccountTransactionType.taxRefund) return tx.amount;
  if (tx.type == AccountTransactionType.dividends ||
      tx.type == AccountTransactionType.interest ||
      tx.type == AccountTransactionType.interestCharge) {
    return -tx.unitSum(UnitType.tax);
  }
  return 0;
}

int _feeAmount(AccountTransaction tx) {
  if (tx.type == AccountTransactionType.fees) return -tx.amount;
  if (tx.type == AccountTransactionType.feesRefund) return tx.amount;
  if (tx.type == AccountTransactionType.dividends ||
      tx.type == AccountTransactionType.interest ||
      tx.type == AccountTransactionType.interestCharge) {
    return -tx.unitSum(UnitType.fee);
  }
  return 0;
}

List<int> paymentYears(
  Client client, {
  PaymentMode mode = PaymentMode.earnings,
}) {
  final years = <int>{};
  for (final account in client.accounts) {
    for (final tx in account.transactions) {
      if (_matchesMode(tx.type, mode) ||
          (mode == PaymentMode.taxes && tx.unitSum(UnitType.tax) != 0) ||
          (mode == PaymentMode.fees && tx.unitSum(UnitType.fee) != 0)) {
        years.add(tx.date.year);
      }
    }
  }
  if (mode == PaymentMode.taxes || mode == PaymentMode.fees) {
    for (final portfolio in client.portfolios) {
      for (final tx in portfolio.transactions) {
        final amount = mode == PaymentMode.taxes
            ? tx.unitSum(UnitType.tax)
            : tx.unitSum(UnitType.fee);
        if (amount != 0) years.add(tx.date.year);
      }
    }
  }
  final sorted = years.toList()..sort();
  return sorted;
}

bool _matchesMode(AccountTransactionType type, PaymentMode mode) {
  return switch (mode) {
    PaymentMode.dividends => type == AccountTransactionType.dividends,
    PaymentMode.interest =>
      type == AccountTransactionType.interest ||
          type == AccountTransactionType.interestCharge,
    PaymentMode.earnings =>
      type == AccountTransactionType.dividends ||
          type == AccountTransactionType.interest ||
          type == AccountTransactionType.interestCharge,
    PaymentMode.taxes =>
      type == AccountTransactionType.taxes ||
          type == AccountTransactionType.taxRefund,
    PaymentMode.fees =>
      type == AccountTransactionType.fees ||
          type == AccountTransactionType.feesRefund,
  };
}
