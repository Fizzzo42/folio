import 'calculations.dart';
import 'model.dart';

enum ActivityKind { cash, trade, income, charge, delivery }

class ActivityEntry {
  ActivityEntry({
    required this.date,
    required this.kind,
    required this.title,
    required this.currency,
    required this.amount,
    this.shares,
    this.securityId,
    this.accountName,
    this.portfolioName,
    this.note,
  });

  final DateTime date;
  final ActivityKind kind;
  final String title;
  final String currency;

  /// Signed cash effect. Purchases and deliveries-in are negative.
  final int amount;
  final int? shares;
  final String? securityId;
  final String? accountName;
  final String? portfolioName;
  final String? note;
}

/// One row per economic event. A buy stored on both the cash account and the
/// securities account is shown once.
List<ActivityEntry> activityOf(Client client) {
  final used = <AccountTransaction>{};
  final rows = <ActivityEntry>[];

  for (final portfolio in client.portfolios) {
    for (final tx in portfolio.transactions) {
      AccountTransaction? cash;
      if (tx.type == PortfolioTransactionType.buy || tx.type == PortfolioTransactionType.sell) {
        final wanted = tx.type == PortfolioTransactionType.buy ? AccountTransactionType.buy : AccountTransactionType.sell;
        for (final account in client.accounts) {
          for (final candidate in account.transactions) {
            if (used.contains(candidate)) continue;
            if (candidate.type != wanted) continue;
            if (candidate.amount != tx.amount || candidate.currency != tx.currency) continue;
            if (dateOnly(candidate.date) != dateOnly(tx.date)) continue;
            if (candidate.securityId != tx.securityId) continue;
            cash = candidate;
            break;
          }
          if (cash != null) break;
        }
        if (cash != null) used.add(cash);
      }
      final purchase = tx.type.isPurchase;
      rows.add(ActivityEntry(
        date: tx.date,
        kind: tx.type == PortfolioTransactionType.deliveryInbound || tx.type == PortfolioTransactionType.deliveryOutbound
            ? ActivityKind.delivery
            : ActivityKind.trade,
        title: _portfolioTitle(tx.type),
        currency: tx.currency,
        amount: purchase ? -tx.amount : tx.amount,
        shares: purchase ? tx.shares : -tx.shares,
        securityId: tx.securityId,
        portfolioName: portfolio.name,
        accountName: cash == null ? null : _accountName(client, cash),
        note: tx.note,
      ));
    }
  }

  for (final account in client.accounts) {
    for (final tx in account.transactions) {
      if (used.contains(tx)) continue;
      if (tx.type == AccountTransactionType.buy || tx.type == AccountTransactionType.sell) {
        rows.add(ActivityEntry(
          date: tx.date,
          kind: ActivityKind.trade,
          title: tx.type == AccountTransactionType.buy ? 'Buy' : 'Sell',
          currency: tx.currency,
          amount: tx.type == AccountTransactionType.buy ? -tx.amount : tx.amount,
          securityId: tx.securityId,
          accountName: account.name,
          note: tx.note,
        ));
        continue;
      }
      rows.add(ActivityEntry(
        date: tx.date,
        kind: _kind(tx.type),
        title: _accountTitle(tx.type),
        currency: tx.currency,
        amount: signedAccountAmount(tx),
        securityId: tx.securityId,
        accountName: account.name,
        note: tx.note,
      ));
    }
  }

  rows.sort((a, b) {
    final byDate = b.date.compareTo(a.date);
    if (byDate != 0) return byDate;
    return a.title.compareTo(b.title);
  });
  return rows;
}

String? _accountName(Client client, AccountTransaction tx) {
  for (final account in client.accounts) {
    if (account.transactions.contains(tx)) return account.name;
  }
  return null;
}

ActivityKind _kind(AccountTransactionType type) {
  switch (type) {
    case AccountTransactionType.dividends:
    case AccountTransactionType.interest:
    case AccountTransactionType.interestCharge:
      return ActivityKind.income;
    case AccountTransactionType.fees:
    case AccountTransactionType.feesRefund:
    case AccountTransactionType.taxes:
    case AccountTransactionType.taxRefund:
      return ActivityKind.charge;
    default:
      return ActivityKind.cash;
  }
}

String _portfolioTitle(PortfolioTransactionType type) => switch (type) {
      PortfolioTransactionType.buy => 'Buy',
      PortfolioTransactionType.sell => 'Sell',
      PortfolioTransactionType.transferIn => 'Transfer in',
      PortfolioTransactionType.transferOut => 'Transfer out',
      PortfolioTransactionType.deliveryInbound => 'Delivery in',
      PortfolioTransactionType.deliveryOutbound => 'Delivery out',
    };

String _accountTitle(AccountTransactionType type) => switch (type) {
      AccountTransactionType.deposit => 'Deposit',
      AccountTransactionType.removal => 'Withdrawal',
      AccountTransactionType.interest => 'Interest',
      AccountTransactionType.interestCharge => 'Interest charge',
      AccountTransactionType.dividends => 'Dividend',
      AccountTransactionType.fees => 'Fee',
      AccountTransactionType.feesRefund => 'Fee refund',
      AccountTransactionType.taxes => 'Tax',
      AccountTransactionType.taxRefund => 'Tax refund',
      AccountTransactionType.buy => 'Buy',
      AccountTransactionType.sell => 'Sell',
      AccountTransactionType.transferIn => 'Transfer in',
      AccountTransactionType.transferOut => 'Transfer out',
    };
