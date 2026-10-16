import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';

import 'calculations.dart';
import 'model.dart';
import 'proto_import.dart';

/// ZIP container with `data.portfolio`, the layout Portfolio Performance opens.
Uint8List exportPortfolioZip(Client client) {
  final payload = exportPortfolioProtobuf(client);
  final archive = Archive()
    ..addFile(ArchiveFile('data.portfolio', payload.length, payload));
  return Uint8List.fromList(ZipEncoder().encode(archive));
}

/// Writes a `PPPBV1` protobuf client.
///
/// A buy or sell is one protobuf transaction, with the portfolio leg's id in
/// the transaction and the cash leg's id in `otherUuid`. Same-day transfers
/// are paired the same way. Re-importing the bytes rebuilds both legs.
Uint8List exportPortfolioProtobuf(Client client) {
  final writer = _ProtoWriter();
  writer.varintField(1, client.version <= 0 ? 70 : client.version);
  for (final security in client.securities) {
    writer.messageField(2, (child) => _security(child, security));
  }
  for (final account in client.accounts) {
    writer.messageField(3, (child) => _account(child, account));
  }
  for (final portfolio in client.portfolios) {
    writer.messageField(4, (child) => _portfolio(child, portfolio));
  }
  for (final tx in _transactions(client)) {
    writer.messageField(5, (child) => tx(child));
  }
  for (final plan in client.plans) {
    writer.messageField(6, (child) => _plan(child, plan));
  }
  for (final watchlist in client.watchlists) {
    writer.messageField(7, (child) {
      child.stringField(1, watchlist.name);
      for (final id in watchlist.securityIds) {
        child.stringField(2, id);
      }
    });
  }
  for (final taxonomy in client.taxonomies) {
    writer.messageField(8, (child) => _taxonomy(child, taxonomy));
  }
  for (final entry in client.properties.entries) {
    writer.messageField(10, (child) {
      child.stringField(1, entry.key);
      child.stringField(2, entry.value);
    });
  }
  if (client.bookmarks.isNotEmpty) {
    writer.messageField(11, (child) {
      for (final bookmark in client.bookmarks) {
        child.messageField(1, (inner) {
          inner.stringField(1, bookmark.label);
          inner.stringField(2, bookmark.pattern);
        });
      }
    });
  }
  writer.stringField(12, client.baseCurrency);
  return Uint8List.fromList([
    ...utf8.encode(protobufSignature),
    ...writer.bytes,
  ]);
}

void _security(_ProtoWriter writer, Security security) {
  writer.stringField(1, security.uuid);
  if (security.name != null) writer.stringField(3, security.name!);
  writer.stringField(4, security.currency);
  if (security.note != null) writer.stringField(6, security.note!);
  if (security.isin != null) writer.stringField(7, security.isin!);
  if (security.tickerSymbol != null) {
    writer.stringField(8, security.tickerSymbol!);
  }
  if (security.wkn != null) writer.stringField(9, security.wkn!);
  if (security.feed != null) writer.stringField(11, security.feed!);
  if (security.feedUrl != null) writer.stringField(12, security.feedUrl!);
  for (final price in security.prices) {
    writer.messageField(13, (child) {
      child.varintField(1, _epochDay(price.date));
      child.varintField(2, price.value);
    });
  }
  final latest = security.latest;
  if (latest != null) {
    writer.messageField(16, (child) {
      child.varintField(1, _epochDay(latest.date));
      child.varintField(2, latest.value);
      if (latest.high != null) child.varintField(3, latest.high!);
      if (latest.low != null) child.varintField(4, latest.low!);
      if (latest.volume != null) child.varintField(5, latest.volume!);
    });
  }
  if (security.retired) writer.varintField(20, 1);
}

void _account(_ProtoWriter writer, Account account) {
  writer.stringField(1, account.uuid);
  writer.stringField(2, account.name);
  writer.stringField(3, account.currency);
  if (account.note != null) writer.stringField(4, account.note!);
  if (account.retired) writer.varintField(5, 1);
}

void _portfolio(_ProtoWriter writer, Portfolio portfolio) {
  writer.stringField(1, portfolio.uuid);
  writer.stringField(2, portfolio.name);
  if (portfolio.note != null) writer.stringField(3, portfolio.note!);
  if (portfolio.retired) writer.varintField(4, 1);
  if (portfolio.referenceAccountId != null) {
    writer.stringField(5, portfolio.referenceAccountId!);
  }
}

typedef _TxWriter = void Function(_ProtoWriter writer);

List<_TxWriter> _transactions(Client client) {
  final usedCash = <AccountTransaction>{};
  final usedShares = <PortfolioTransaction>{};
  final writers = <_TxWriter>[];

  for (final portfolio in client.portfolios) {
    for (final tx in portfolio.transactions) {
      if (usedShares.contains(tx)) continue;
      if (tx.type == PortfolioTransactionType.transferOut) {
        final match = _matchShareTransfer(client, portfolio, tx, usedShares);
        if (match != null) {
          usedShares.add(tx);
          usedShares.add(match.$2);
          writers.add(
            (child) => _shareTransfer(child, tx, portfolio, match.$1, match.$2),
          );
          continue;
        }
      }
      if (tx.type == PortfolioTransactionType.transferIn) continue;
      final cash = _matchCash(client, tx, usedCash);
      if (cash != null) usedCash.add(cash.$2);
      usedShares.add(tx);
      writers.add(
        (child) => _portfolioTx(child, tx, portfolio, cash?.$1, cash?.$2),
      );
    }
  }
  for (final account in client.accounts) {
    for (final tx in account.transactions) {
      if (usedCash.contains(tx)) continue;
      if (tx.type == AccountTransactionType.transferOut) {
        final match = _matchCashTransfer(client, account, tx, usedCash);
        if (match != null) {
          usedCash.add(tx);
          usedCash.add(match.$2);
          writers.add(
            (child) => _cashTransfer(child, tx, account, match.$1, match.$2),
          );
          continue;
        }
      }
      if (tx.type == AccountTransactionType.transferIn ||
          tx.type == AccountTransactionType.buy ||
          tx.type == AccountTransactionType.sell) {
        continue;
      }
      writers.add((child) => _cashTx(child, tx, account));
    }
  }
  return writers;
}

void _portfolioTx(
  _ProtoWriter writer,
  PortfolioTransaction tx,
  Portfolio portfolio,
  Account? account,
  AccountTransaction? cash,
) {
  writer.stringField(1, tx.uuid);
  writer.varintField(2, switch (tx.type) {
    PortfolioTransactionType.buy => 0,
    PortfolioTransactionType.sell => 1,
    PortfolioTransactionType.deliveryInbound => 2,
    PortfolioTransactionType.deliveryOutbound => 3,
    PortfolioTransactionType.transferOut => 4,
    PortfolioTransactionType.transferIn => 4,
  });
  if (account != null) writer.stringField(3, account.uuid);
  writer.stringField(4, portfolio.uuid);
  if (cash != null) writer.stringField(7, cash.uuid);
  writer.messageField(9, (child) => _timestamp(child, tx.date));
  writer.stringField(10, tx.currency);
  writer.varintField(11, tx.amount);
  writer.varintField(12, tx.shares);
  if (tx.note != null) writer.stringField(13, tx.note!);
  if (tx.securityId != null) writer.stringField(14, tx.securityId!);
  for (final unit in tx.units) {
    writer.messageField(15, (child) => _unit(child, unit));
  }
  if (tx.source != null) writer.stringField(17, tx.source!);
}

void _shareTransfer(
  _ProtoWriter writer,
  PortfolioTransaction tx,
  Portfolio source,
  Portfolio target,
  PortfolioTransaction incoming,
) {
  writer.stringField(1, tx.uuid);
  writer.varintField(2, 4);
  writer.stringField(4, source.uuid);
  writer.stringField(6, target.uuid);
  writer.stringField(7, incoming.uuid);
  writer.messageField(9, (child) => _timestamp(child, tx.date));
  writer.stringField(10, tx.currency);
  writer.varintField(11, tx.amount);
  writer.varintField(12, tx.shares);
  if (tx.note != null) writer.stringField(13, tx.note!);
  if (tx.securityId != null) writer.stringField(14, tx.securityId!);
}

void _cashTx(_ProtoWriter writer, AccountTransaction tx, Account account) {
  writer.stringField(1, tx.uuid);
  writer.varintField(2, switch (tx.type) {
    AccountTransactionType.deposit => 6,
    AccountTransactionType.removal => 7,
    AccountTransactionType.dividends => 8,
    AccountTransactionType.interest => 9,
    AccountTransactionType.interestCharge => 10,
    AccountTransactionType.taxes => 11,
    AccountTransactionType.taxRefund => 12,
    AccountTransactionType.fees => 13,
    AccountTransactionType.feesRefund => 14,
    _ => 6,
  });
  writer.stringField(3, account.uuid);
  writer.messageField(9, (child) => _timestamp(child, tx.date));
  writer.stringField(10, tx.currency);
  writer.varintField(11, tx.amount);
  if (tx.shares != 0) writer.varintField(12, tx.shares);
  if (tx.note != null) writer.stringField(13, tx.note!);
  if (tx.securityId != null) writer.stringField(14, tx.securityId!);
  for (final unit in tx.units) {
    writer.messageField(15, (child) => _unit(child, unit));
  }
  if (tx.source != null) writer.stringField(17, tx.source!);
  if (tx.exDate != null) {
    writer.messageField(18, (child) => _localDate(child, tx.exDate!));
  }
}

void _cashTransfer(
  _ProtoWriter writer,
  AccountTransaction tx,
  Account source,
  Account target,
  AccountTransaction incoming,
) {
  writer.stringField(1, tx.uuid);
  writer.varintField(2, 5);
  writer.stringField(3, source.uuid);
  writer.stringField(5, target.uuid);
  writer.stringField(7, incoming.uuid);
  writer.messageField(9, (child) => _timestamp(child, tx.date));
  writer.stringField(10, tx.currency);
  writer.varintField(11, tx.amount);
  if (tx.note != null) writer.stringField(13, tx.note!);
  if (incoming.currency != tx.currency) {
    writer.messageField(15, (child) {
      child.varintField(1, 0);
      child.varintField(2, tx.amount);
      child.stringField(3, tx.currency);
      child.varintField(4, incoming.amount);
      child.stringField(5, incoming.currency);
    });
  }
}

void _unit(_ProtoWriter writer, TransactionUnit unit) {
  writer.varintField(1, switch (unit.type) {
    UnitType.grossValue => 0,
    UnitType.tax => 1,
    UnitType.fee => 2,
  });
  writer.varintField(2, unit.amount);
  writer.stringField(3, unit.currency);
  if (unit.forexAmount != null) writer.varintField(4, unit.forexAmount!);
  if (unit.forexCurrency != null) writer.stringField(5, unit.forexCurrency!);
}

void _plan(_ProtoWriter writer, InvestmentPlan plan) {
  if (plan.name != null) writer.stringField(1, plan.name!);
  if (plan.note != null) writer.stringField(2, plan.note!);
  if (plan.securityId != null) writer.stringField(3, plan.securityId!);
  if (plan.portfolioId != null) writer.stringField(4, plan.portfolioId!);
  if (plan.accountId != null) writer.stringField(5, plan.accountId!);
  if (plan.autoGenerate) writer.varintField(7, 1);
  if (plan.start != null) writer.varintField(8, _epochDay(plan.start!));
  writer.varintField(9, plan.interval);
  writer.varintField(10, plan.amount);
  writer.varintField(11, plan.fees);
  writer.varintField(13, plan.taxes);
  if (plan.type != null) {
    writer.varintField(14, switch (plan.type) {
      'DEPOSIT' => 1,
      'REMOVAL' => 2,
      'INTEREST' => 3,
      _ => 0,
    });
  }
}

void _taxonomy(_ProtoWriter writer, Taxonomy taxonomy) {
  writer.stringField(1, taxonomy.id);
  writer.stringField(2, taxonomy.name);
  if (taxonomy.source != null) writer.stringField(3, taxonomy.source!);
  void walk(ClassificationNode node, String? parent) {
    writer.messageField(5, (child) {
      child.stringField(1, node.id);
      if (parent != null) child.stringField(2, parent);
      child.stringField(3, node.name);
      if (node.color != null) child.stringField(5, node.color!);
      child.varintField(6, node.weight);
      child.varintField(7, node.rank);
      for (final assignment in node.assignments) {
        child.messageField(9, (inner) {
          inner.stringField(1, assignment.investmentVehicleId);
          inner.varintField(2, assignment.weight);
          inner.varintField(3, assignment.rank);
        });
      }
    });
    for (final childNode in node.children) {
      walk(childNode, node.id);
    }
  }

  walk(taxonomy.root, null);
}

(Account, AccountTransaction)? _matchCash(
  Client client,
  PortfolioTransaction tx,
  Set<AccountTransaction> used,
) {
  if (tx.type != PortfolioTransactionType.buy && tx.type != PortfolioTransactionType.sell) {
    return null;
  }
  final wanted = tx.type == PortfolioTransactionType.buy
      ? AccountTransactionType.buy
      : AccountTransactionType.sell;
  for (final account in client.accounts) {
    for (final cash in account.transactions) {
      if (used.contains(cash)) continue;
      if (cash.type == wanted &&
          cash.amount == tx.amount &&
          cash.currency == tx.currency &&
          cash.securityId == tx.securityId &&
          dateOnly(cash.date) == dateOnly(tx.date)) {
        return (account, cash);
      }
    }
  }
  return null;
}

(Portfolio, PortfolioTransaction)? _matchShareTransfer(
  Client client,
  Portfolio source,
  PortfolioTransaction tx,
  Set<PortfolioTransaction> used,
) {
  for (final portfolio in client.portfolios) {
    if (identical(portfolio, source)) continue;
    for (final other in portfolio.transactions) {
      if (used.contains(other)) continue;
      if (other.type == PortfolioTransactionType.transferIn &&
          other.securityId == tx.securityId &&
          other.shares == tx.shares &&
          dateOnly(other.date) == dateOnly(tx.date)) {
        return (portfolio, other);
      }
    }
  }
  return null;
}

(Account, AccountTransaction)? _matchCashTransfer(
  Client client,
  Account source,
  AccountTransaction tx,
  Set<AccountTransaction> used,
) {
  for (final account in client.accounts) {
    if (identical(account, source)) continue;
    for (final other in account.transactions) {
      if (used.contains(other)) continue;
      if (other.type == AccountTransactionType.transferIn &&
          dateOnly(other.date) == dateOnly(tx.date)) {
        final sameMoney =
            other.currency == tx.currency && other.amount == tx.amount;
        final forex = other.currency != tx.currency;
        if (sameMoney || forex) return (account, other);
      }
    }
  }
  return null;
}

void _timestamp(_ProtoWriter writer, DateTime date) {
  final utc = date.toUtc();
  writer.varintField(1, utc.millisecondsSinceEpoch ~/ 1000);
}

void _localDate(_ProtoWriter writer, DateTime date) {
  final utc = date.toUtc();
  writer.varintField(1, _epochDay(utc));
  writer.varintField(2, utc.hour * 3600 + utc.minute * 60 + utc.second);
}

int _epochDay(DateTime date) => DateTime.utc(
  date.year,
  date.month,
  date.day,
).difference(DateTime.utc(1970)).inDays;

class _ProtoWriter {
  final bytes = <int>[];

  void varintField(int field, int value) {
    _varint((field << 3) | 0);
    _varint(value);
  }

  void stringField(int field, String value) {
    messageField(field, (child) => child.bytes.addAll(utf8.encode(value)));
  }

  void messageField(int field, void Function(_ProtoWriter child) build) {
    final child = _ProtoWriter();
    build(child);
    _varint((field << 3) | 2);
    _varint(child.bytes.length);
    bytes.addAll(child.bytes);
  }

  void _varint(int value) {
    var remaining = BigInt.from(value).toUnsigned(64);
    while (true) {
      final byte = (remaining & BigInt.from(0x7f)).toInt();
      remaining >>= 7;
      if (remaining == BigInt.zero) {
        bytes.add(byte);
        return;
      }
      bytes.add(byte | 0x80);
    }
  }
}
