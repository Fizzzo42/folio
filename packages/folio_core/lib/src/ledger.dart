import 'dart:math';

import 'calculations.dart';
import 'model.dart';

class LedgerException implements Exception {
  LedgerException(this.message);
  final String message;

  @override
  String toString() => message;
}

String newId() {
  final random = Random.secure();
  final bytes = List<int>.generate(16, (_) => random.nextInt(256));
  bytes[6] = (bytes[6] & 0x0f) | 0x40;
  bytes[8] = (bytes[8] & 0x3f) | 0x80;
  final hex = bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
  return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-${hex.substring(12, 16)}-${hex.substring(16, 20)}-${hex.substring(20)}';
}

Account addAccount(
  Client client, {
  required String name,
  required String currency,
  String? note,
}) {
  final trimmed = name.trim();
  if (trimmed.isEmpty) throw LedgerException('Account name is required.');
  final code = currency.trim().toUpperCase();
  if (!RegExp(r'^[A-Z]{3}$').hasMatch(code)) {
    throw LedgerException('Currency must be a 3-letter code.');
  }
  final account = Account(
    uuid: newId(),
    name: trimmed,
    currency: code,
    note: _blank(note),
  );
  client.accounts.add(account);
  return account;
}

Portfolio addPortfolio(
  Client client, {
  required String name,
  String? referenceAccountId,
  String? note,
}) {
  final trimmed = name.trim();
  if (trimmed.isEmpty) throw LedgerException('Portfolio name is required.');
  if (referenceAccountId != null &&
      client.account(referenceAccountId) == null) {
    throw LedgerException('Reference account was not found.');
  }
  final portfolio = Portfolio(
    uuid: newId(),
    name: trimmed,
    note: _blank(note),
    referenceAccountId: referenceAccountId,
  );
  client.portfolios.add(portfolio);
  return portfolio;
}

Security addSecurity(
  Client client, {
  required String name,
  required String currency,
  String? isin,
  String? tickerSymbol,
  String? wkn,
  String? note,
  DateTime? quoteDate,
  int? quote,
}) {
  final trimmed = name.trim();
  if (trimmed.isEmpty) throw LedgerException('Security name is required.');
  final code = currency.trim().toUpperCase();
  if (!RegExp(r'^[A-Z]{3}$').hasMatch(code)) {
    throw LedgerException('Currency must be a 3-letter code.');
  }
  final security = Security(
    uuid: newId(),
    name: trimmed,
    currency: code,
    isin: _blank(isin),
    tickerSymbol: _blank(tickerSymbol),
    wkn: _blank(wkn),
    note: _blank(note),
    feed: quote == null ? null : 'MANUAL',
  );
  if (quote != null) {
    final price = Price(
      date: dateOnly(quoteDate ?? DateTime.now()),
      value: quote,
    );
    security.prices.add(price);
    security.latest = price;
  }
  client.securities.add(security);
  return security;
}

Price setQuote(
  Client client,
  Security security, {
  required DateTime date,
  required int quote,
}) {
  if (quote < 0) throw LedgerException('Quote cannot be negative.');
  final day = dateOnly(date);
  final price = Price(date: day, value: quote);
  final index = security.prices.indexWhere((p) => dateOnly(p.date) == day);
  if (index >= 0) {
    security.prices[index] = price;
  } else {
    security.prices.add(price);
    security.prices.sort((a, b) => a.date.compareTo(b.date));
  }
  final latest = security.latest;
  if (latest == null || !dateOnly(latest.date).isAfter(day)) {
    security.latest = price;
  }
  security.feed ??= 'MANUAL';
  return price;
}

/// Removes the historic quote on [date]. A newer separate latest quote is kept.
void removeQuote(Client client, Security security, DateTime date) {
  final day = dateOnly(date);
  final before = security.prices.length;
  security.prices.removeWhere((price) => dateOnly(price.date) == day);
  if (security.prices.length == before) {
    throw LedgerException('No price is stored on that date.');
  }
  Price? newest;
  for (final price in security.prices) {
    if (newest == null || dateOnly(price.date).isAfter(dateOnly(newest.date))) {
      newest = price;
    }
  }
  final latest = security.latest;
  if (latest == null || !dateOnly(latest.date).isAfter(day)) {
    security.latest = newest;
  }
}

AccountTransaction addCashTransaction(
  Client client, {
  required Account account,
  required AccountTransactionType type,
  required DateTime date,
  required int amount,
  String? note,
  Security? security,
  int shares = 0,
  DateTime? exDate,
  int tax = 0,
  int fee = 0,
  TransactionUnit? gross,
}) {
  if (amount <= 0) throw LedgerException('Amount must be greater than zero.');
  if (tax < 0 || fee < 0)
    throw LedgerException('Taxes and fees cannot be negative.');
  switch (type) {
    case AccountTransactionType.deposit:
    case AccountTransactionType.removal:
    case AccountTransactionType.interest:
    case AccountTransactionType.interestCharge:
    case AccountTransactionType.fees:
    case AccountTransactionType.feesRefund:
    case AccountTransactionType.taxes:
    case AccountTransactionType.taxRefund:
    case AccountTransactionType.dividends:
      break;
    default:
      throw LedgerException('Use the buy or sell action for trades.');
  }
  if (type == AccountTransactionType.dividends && security == null) {
    throw LedgerException('A dividend needs a security.');
  }
  final units = <TransactionUnit>[];
  if (tax > 0) {
    units.add(
      TransactionUnit(
        type: UnitType.tax,
        currency: account.currency,
        amount: tax,
      ),
    );
  }
  if (fee > 0) {
    units.add(
      TransactionUnit(
        type: UnitType.fee,
        currency: account.currency,
        amount: fee,
      ),
    );
  }
  if (gross != null) units.add(gross);
  final tx = AccountTransaction(
    uuid: newId(),
    date: date,
    currency: account.currency,
    amount: amount,
    shares: shares,
    type: type,
    securityId: security?.uuid,
    note: _blank(note),
    exDate: exDate,
    units: units,
  );
  account.transactions.add(tx);
  account.transactions.sort((a, b) => a.date.compareTo(b.date));
  return tx;
}

/// Moves cash from [source] to [target]. Both accounts use the same currency.
///
/// The two legs share the date and amount, so performance math treats them as
/// one internal transfer.
void addAccountTransfer(
  Client client, {
  required Account source,
  required Account target,
  required DateTime date,
  required int amount,
  String? note,
}) {
  if (source.uuid == target.uuid) {
    throw LedgerException('Choose two different accounts.');
  }
  if (source.currency != target.currency) {
    throw LedgerException(
      'A cash transfer needs both accounts in ${source.currency}.',
    );
  }
  if (amount <= 0) throw LedgerException('Amount must be greater than zero.');
  final day = dateOnly(date);
  final text = _blank(note);
  source.transactions.add(
    AccountTransaction(
      uuid: newId(),
      date: day,
      currency: source.currency,
      amount: amount,
      type: AccountTransactionType.transferOut,
      note: text,
    ),
  );
  target.transactions.add(
    AccountTransaction(
      uuid: newId(),
      date: day,
      currency: target.currency,
      amount: amount,
      type: AccountTransactionType.transferIn,
      note: text,
    ),
  );
  source.transactions.sort((a, b) => a.date.compareTo(b.date));
  target.transactions.sort((a, b) => a.date.compareTo(b.date));
}

/// Records a buy or sell on both the securities account and the cash account.
void addTrade(
  Client client, {
  required Portfolio portfolio,
  required Account account,
  required Security security,
  required PortfolioTransactionType type,
  required DateTime date,
  required int shares,
  required int amount,
  int taxes = 0,
  int fees = 0,
  String? note,
  bool enforceHoldings = true,
  TransactionUnit? gross,
}) {
  if (type != PortfolioTransactionType.buy &&
      type != PortfolioTransactionType.sell) {
    throw LedgerException('Only buy and sell can be recorded here.');
  }
  if (shares <= 0) throw LedgerException('Shares must be greater than zero.');
  if (amount < 0) throw LedgerException('Amount cannot be negative.');
  if (taxes < 0 || fees < 0)
    throw LedgerException('Taxes and fees cannot be negative.');
  if (account.currency != security.currency && gross == null) {
    throw LedgerException(
      'Folio records a trade only when the account and security use ${security.currency}.',
    );
  }
  if (taxes + fees > amount &&
      type == PortfolioTransactionType.buy &&
      amount > 0) {
    throw LedgerException(
      'Taxes and fees cannot exceed the cash amount of a buy.',
    );
  }
  if (enforceHoldings && type == PortfolioTransactionType.sell) {
    final held = _sharesIn(client, security, portfolio);
    if (shares > held) {
      throw LedgerException(
        'That sale is larger than the shares held in ${portfolio.name}.',
      );
    }
  }
  final units = <TransactionUnit>[];
  if (taxes > 0) {
    units.add(
      TransactionUnit(
        type: UnitType.tax,
        currency: account.currency,
        amount: taxes,
      ),
    );
  }
  if (fees > 0) {
    units.add(
      TransactionUnit(
        type: UnitType.fee,
        currency: account.currency,
        amount: fees,
      ),
    );
  }
  if (gross != null) units.add(gross);
  final noteText = _blank(note);
  portfolio.transactions.add(
    PortfolioTransaction(
      uuid: newId(),
      date: date,
      currency: account.currency,
      amount: amount,
      shares: shares,
      type: type,
      securityId: security.uuid,
      note: noteText,
      units: units,
    ),
  );
  portfolio.transactions.sort((a, b) => a.date.compareTo(b.date));
  final cashType = type == PortfolioTransactionType.buy
      ? AccountTransactionType.buy
      : AccountTransactionType.sell;
  account.transactions.add(
    AccountTransaction(
      uuid: newId(),
      date: date,
      currency: account.currency,
      amount: amount,
      type: cashType,
      securityId: security.uuid,
      note: noteText,
    ),
  );
  account.transactions.sort((a, b) => a.date.compareTo(b.date));
}

/// Records a delivery. Shares move without a cash leg.
PortfolioTransaction addDelivery(
  Client client, {
  required Portfolio portfolio,
  required Security security,
  required PortfolioTransactionType type,
  required DateTime date,
  required int shares,
  required int amount,
  required String currency,
  int taxes = 0,
  int fees = 0,
  String? note,
  TransactionUnit? gross,
}) {
  if (type != PortfolioTransactionType.deliveryInbound &&
      type != PortfolioTransactionType.deliveryOutbound) {
    throw LedgerException('Only a delivery can be recorded here.');
  }
  return _addHolding(
    portfolio,
    security: security,
    type: type,
    date: date,
    shares: shares,
    amount: amount,
    currency: currency,
    taxes: taxes,
    fees: fees,
    note: note,
    gross: gross,
  );
}

/// Moves shares from [source] to [target]. Fees and taxes are not stored.
void addPortfolioTransfer(
  Client client, {
  required Portfolio source,
  required Portfolio target,
  required Security security,
  required DateTime date,
  required int shares,
  required int amount,
  required String currency,
  String? note,
}) {
  _addHolding(
    source,
    security: security,
    type: PortfolioTransactionType.transferOut,
    date: date,
    shares: shares,
    amount: amount,
    currency: currency,
    note: note,
  );
  _addHolding(
    target,
    security: security,
    type: PortfolioTransactionType.transferIn,
    date: date,
    shares: shares,
    amount: amount,
    currency: currency,
    note: note,
  );
}

PortfolioTransaction _addHolding(
  Portfolio portfolio, {
  required Security security,
  required PortfolioTransactionType type,
  required DateTime date,
  required int shares,
  required int amount,
  required String currency,
  int taxes = 0,
  int fees = 0,
  String? note,
  TransactionUnit? gross,
}) {
  if (shares <= 0) throw LedgerException('Shares must be greater than zero.');
  if (amount < 0) throw LedgerException('Amount cannot be negative.');
  if (taxes < 0 || fees < 0) {
    throw LedgerException('Taxes and fees cannot be negative.');
  }
  final units = <TransactionUnit>[];
  if (taxes > 0) {
    units.add(
      TransactionUnit(type: UnitType.tax, currency: currency, amount: taxes),
    );
  }
  if (fees > 0) {
    units.add(
      TransactionUnit(type: UnitType.fee, currency: currency, amount: fees),
    );
  }
  if (gross != null) units.add(gross);
  final tx = PortfolioTransaction(
    uuid: newId(),
    date: date,
    currency: currency,
    amount: amount,
    shares: shares,
    type: type,
    securityId: security.uuid,
    note: _blank(note),
    units: units,
  );
  portfolio.transactions.add(tx);
  portfolio.transactions.sort((a, b) => a.date.compareTo(b.date));
  return tx;
}

int _sharesIn(Client client, Security security, Portfolio portfolio) {
  var total = 0;
  for (final tx in portfolio.transactions) {
    if (tx.securityId == security.uuid) total += signedShares(tx);
  }
  return total;
}

String? _blank(String? value) {
  final trimmed = value?.trim();
  if (trimmed == null || trimmed.isEmpty) return null;
  return trimmed;
}
