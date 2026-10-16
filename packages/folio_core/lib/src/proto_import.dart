import 'dart:convert';
import 'dart:typed_data';

import 'ledger.dart';
import 'model.dart';

const protobufSignature = 'PPPBV1';

class ProtoReader {
  ProtoReader(this.bytes, {this.offset = 0, int? end}) : end = end ?? bytes.length;

  final Uint8List bytes;
  int offset;
  final int end;

  bool get done => offset >= end;

  int varint() {
    var result = 0;
    var shift = 0;
    while (offset < end) {
      final byte = bytes[offset++];
      result |= (byte & 0x7f) << shift;
      if ((byte & 0x80) == 0) return result.toSigned(64);
      shift += 7;
      if (shift > 70) throw const FormatException('Malformed protobuf varint.');
    }
    throw const FormatException('Truncated protobuf varint.');
  }

  ProtoReader message() {
    final length = varint();
    if (length < 0 || offset + length > end) {
      throw const FormatException('Malformed protobuf length.');
    }
    final child = ProtoReader(bytes, offset: offset, end: offset + length);
    offset += length;
    return child;
  }

  Uint8List bytesField() {
    final length = varint();
    if (length < 0 || offset + length > end) {
      throw const FormatException('Malformed protobuf bytes.');
    }
    final slice = Uint8List.sublistView(bytes, offset, offset + length);
    offset += length;
    return slice;
  }

  String string() => utf8.decode(bytesField());

  void skip(int wire) {
    switch (wire) {
      case 0:
        varint();
      case 1:
        offset += 8;
      case 2:
        final length = varint();
        offset += length;
      case 5:
        offset += 4;
      default:
        throw FormatException('Unsupported protobuf wire type $wire.');
    }
    if (offset > end) throw const FormatException('Protobuf field ran past its message.');
  }
}

void _each(ProtoReader reader, void Function(int field, int wire, ProtoReader reader) visit) {
  while (!reader.done) {
    final tag = reader.varint();
    visit(tag >> 3, tag & 7, reader);
  }
}

DateTime _epochDay(int day) => DateTime.utc(1970, 1, 1).add(Duration(days: day));

DateTime _timestamp(ProtoReader reader) {
  var seconds = 0;
  var nanos = 0;
  _each(reader, (field, wire, source) {
    if (field == 1 && wire == 0) {
      seconds = source.varint();
    } else if (field == 2 && wire == 0) {
      nanos = source.varint();
    } else {
      source.skip(wire);
    }
  });
  return DateTime.fromMillisecondsSinceEpoch(seconds * 1000 + nanos ~/ 1000000, isUtc: true);
}

DateTime _localDateTime(ProtoReader reader) {
  var day = 0;
  var second = 0;
  _each(reader, (field, wire, source) {
    if (field == 1 && wire == 0) {
      day = source.varint();
    } else if (field == 2 && wire == 0) {
      second = source.varint();
    } else {
      source.skip(wire);
    }
  });
  return DateTime.utc(1970, 1, 1).add(Duration(days: day, seconds: second));
}

class _PbTx {
  String uuid = '';
  int type = 0;
  String? account;
  String? portfolio;
  String? otherAccount;
  String? otherPortfolio;
  String? otherUuid;
  DateTime? date;
  String currency = '';
  int amount = 0;
  int shares = 0;
  String? note;
  String? security;
  String? source;
  DateTime? exDate;
  final List<TransactionUnit> units = [];
}

Client importProtobuf(Uint8List bytes) {
  if (bytes.length < protobufSignature.length || utf8.decode(bytes.sublist(0, protobufSignature.length), allowMalformed: true) != protobufSignature) {
    throw const FormatException('This is not a Portfolio Performance protobuf file.');
  }
  final client = Client();
  final securities = <String, Security>{};
  final accounts = <String, Account>{};
  final portfolios = <String, Portfolio>{};
  final transactions = <_PbTx>[];
  _each(ProtoReader(bytes, offset: protobufSignature.length), (field, wire, reader) {
    switch (field) {
      case 1:
        client.version = reader.varint();
      case 2:
        final security = _security(reader.message());
        client.securities.add(security);
        securities[security.uuid] = security;
      case 3:
        final account = _account(reader.message());
        client.accounts.add(account);
        accounts[account.uuid] = account;
      case 4:
        final portfolio = _portfolio(reader.message());
        client.portfolios.add(portfolio);
        portfolios[portfolio.uuid] = portfolio;
      case 5:
        transactions.add(_transaction(reader.message()));
      case 6:
        client.plans.add(_plan(reader.message()));
      case 7:
        client.watchlists.add(_watchlist(reader.message()));
      case 8:
        client.taxonomies.add(_taxonomy(reader.message()));
      case 10:
        final entry = reader.message();
        String? key;
        String? value;
        _each(entry, (f, w, source) {
          if (f == 1) {
            key = source.string();
          } else if (f == 2) {
            value = source.string();
          } else {
            source.skip(w);
          }
        });
        if (key != null && value != null) client.properties[key!] = value!;
      case 11:
        client.bookmarks.addAll(_bookmarks(reader.message()));
      case 12:
        client.baseCurrency = reader.string();
      default:
        reader.skip(wire);
    }
  });
  if (client.baseCurrency.isEmpty) client.baseCurrency = 'EUR';
  _applyTransactions(client, transactions, securities, accounts, portfolios);
  return client;
}

Security _security(ProtoReader reader) {
  final security = Security(uuid: newId());
  _each(reader, (field, wire, source) {
    switch (field) {
      case 1:
        _setUuid(security, source.string());
      case 3:
        security.name = source.string();
      case 4:
        security.currency = source.string();
      case 6:
        security.note = source.string();
      case 7:
        security.isin = source.string();
      case 8:
        security.tickerSymbol = source.string();
      case 9:
        security.wkn = source.string();
      case 11:
        security.feed = source.string();
      case 12:
        security.feedUrl = source.string();
      case 13:
        security.prices.add(_historical(source.message()));
      case 16:
        security.latest = _fullPrice(source.message());
      case 20:
        security.retired = source.varint() != 0;
      default:
        source.skip(wire);
    }
  });
  if (security.currency.isEmpty) security.currency = 'EUR';
  return security;
}

void _setUuid(Security security, String id) {
  // Security.uuid is final, so a placeholder is replaced by reconstructing
  // when the id arrives. The caller assigns the parsed id via [_securityId].
  _pendingUuid[security] = id;
}

final Expando<String> _pendingUuid = Expando<String>();

Price _historical(ProtoReader reader) {
  var day = 0;
  var close = 0;
  _each(reader, (field, wire, source) {
    if (field == 1) {
      day = source.varint();
    } else if (field == 2) {
      close = source.varint();
    } else {
      source.skip(wire);
    }
  });
  return Price(date: _epochDay(day), value: close);
}

Price _fullPrice(ProtoReader reader) {
  var day = 0;
  var close = 0;
  int? high;
  int? low;
  int? volume;
  _each(reader, (field, wire, source) {
    if (field == 1) {
      day = source.varint();
    } else if (field == 2) {
      close = source.varint();
    } else if (field == 3) {
      high = source.varint();
    } else if (field == 4) {
      low = source.varint();
    } else if (field == 5) {
      volume = source.varint();
    } else {
      source.skip(wire);
    }
  });
  return Price(date: _epochDay(day), value: close, high: high, low: low, volume: volume);
}

Account _account(ProtoReader reader) {
  var uuid = newId();
  var name = 'Account';
  var currency = 'EUR';
  String? note;
  var retired = false;
  _each(reader, (field, wire, source) {
    switch (field) {
      case 1:
        uuid = source.string();
      case 2:
        name = source.string();
      case 3:
        currency = source.string();
      case 4:
        note = source.string();
      case 5:
        retired = source.varint() != 0;
      default:
        source.skip(wire);
    }
  });
  return Account(uuid: uuid, name: name, currency: currency.isEmpty ? 'EUR' : currency, note: note, retired: retired);
}

Portfolio _portfolio(ProtoReader reader) {
  var uuid = newId();
  var name = 'Portfolio';
  String? note;
  var retired = false;
  String? reference;
  _each(reader, (field, wire, source) {
    switch (field) {
      case 1:
        uuid = source.string();
      case 2:
        name = source.string();
      case 3:
        note = source.string();
      case 4:
        retired = source.varint() != 0;
      case 5:
        reference = source.string();
      default:
        source.skip(wire);
    }
  });
  return Portfolio(uuid: uuid, name: name, note: note, retired: retired, referenceAccountId: reference);
}

_PbTx _transaction(ProtoReader reader) {
  final tx = _PbTx();
  _each(reader, (field, wire, source) {
    switch (field) {
      case 1:
        tx.uuid = source.string();
      case 2:
        tx.type = source.varint();
      case 3:
        tx.account = source.string();
      case 4:
        tx.portfolio = source.string();
      case 5:
        tx.otherAccount = source.string();
      case 6:
        tx.otherPortfolio = source.string();
      case 7:
        tx.otherUuid = source.string();
      case 9:
        tx.date = _timestamp(source.message());
      case 10:
        tx.currency = source.string();
      case 11:
        tx.amount = source.varint();
      case 12:
        tx.shares = source.varint();
      case 13:
        tx.note = source.string();
      case 14:
        tx.security = source.string();
      case 15:
        final unit = _unit(source.message());
        if (unit != null) tx.units.add(unit);
      case 17:
        tx.source = source.string();
      case 18:
        tx.exDate = _localDateTime(source.message());
      default:
        source.skip(wire);
    }
  });
  return tx;
}

TransactionUnit? _unit(ProtoReader reader) {
  var type = 0;
  var amount = 0;
  var currency = '';
  int? fxAmount;
  String? fxCurrency;
  _each(reader, (field, wire, source) {
    switch (field) {
      case 1:
        type = source.varint();
      case 2:
        amount = source.varint();
      case 3:
        currency = source.string();
      case 4:
        fxAmount = source.varint();
      case 5:
        fxCurrency = source.string();
      default:
        source.skip(wire);
    }
  });
  final kind = switch (type) {
    0 => UnitType.grossValue,
    1 => UnitType.tax,
    2 => UnitType.fee,
    _ => null,
  };
  if (kind == null) return null;
  return TransactionUnit(
    type: kind,
    currency: currency,
    amount: amount,
    forexCurrency: fxCurrency,
    forexAmount: fxAmount,
  );
}

Watchlist _watchlist(ProtoReader reader) {
  var name = 'Watchlist';
  final ids = <String>[];
  _each(reader, (field, wire, source) {
    if (field == 1) {
      name = source.string();
    } else if (field == 2) {
      ids.add(source.string());
    } else {
      source.skip(wire);
    }
  });
  return Watchlist(name: name, securityIds: ids);
}

Taxonomy _taxonomy(ProtoReader reader) {
  var id = newId();
  var name = 'Taxonomy';
  String? source;
  final nodes = <_FlatClass>[];
  _each(reader, (field, wire, message) {
    switch (field) {
      case 1:
        id = message.string();
      case 2:
        name = message.string();
      case 3:
        source = message.string();
      case 5:
        nodes.add(_flatClass(message.message()));
      default:
        message.skip(wire);
    }
  });
  return Taxonomy(id: id, name: name, source: source, root: _tree(nodes, name));
}

class _FlatClass {
  String id = '';
  String? parentId;
  String name = '';
  String? color;
  int weight = 0;
  int rank = 0;
  final List<Assignment> assignments = [];
}

_FlatClass _flatClass(ProtoReader reader) {
  final node = _FlatClass();
  _each(reader, (field, wire, source) {
    switch (field) {
      case 1:
        node.id = source.string();
      case 2:
        node.parentId = source.string();
      case 3:
        node.name = source.string();
      case 5:
        node.color = source.string();
      case 6:
        node.weight = source.varint();
      case 7:
        node.rank = source.varint();
      case 9:
        final assignment = _assignment(source.message());
        if (assignment != null) node.assignments.add(assignment);
      default:
        source.skip(wire);
    }
  });
  return node;
}

Assignment? _assignment(ProtoReader reader) {
  var vehicle = '';
  var weight = 0;
  var rank = 0;
  _each(reader, (field, wire, source) {
    if (field == 1) {
      vehicle = source.string();
    } else if (field == 2) {
      weight = source.varint();
    } else if (field == 3) {
      rank = source.varint();
    } else {
      source.skip(wire);
    }
  });
  if (vehicle.isEmpty) return null;
  return Assignment(investmentVehicleId: vehicle, kind: 'security', weight: weight, rank: rank);
}

ClassificationNode _tree(List<_FlatClass> nodes, String fallbackName) {
  ClassificationNode convert(_FlatClass node) {
    final children = nodes.where((child) => child.parentId == node.id).map(convert).toList();
    return ClassificationNode(
      id: node.id.isEmpty ? newId() : node.id,
      name: node.name,
      color: node.color,
      weight: node.weight,
      rank: node.rank,
      children: children,
      assignments: node.assignments,
    );
  }

  final roots = nodes.where((node) => node.parentId == null || node.parentId!.isEmpty).toList();
  if (roots.length == 1) return convert(roots.first);
  return ClassificationNode(
    id: newId(),
    name: fallbackName,
    children: (roots.isEmpty ? nodes : roots).map(convert).toList(),
  );
}

InvestmentPlan _plan(ProtoReader reader) {
  String? name;
  String? note;
  String? security;
  String? portfolio;
  String? account;
  var auto = false;
  DateTime? start;
  var interval = 1;
  var amount = 0;
  var fees = 0;
  var taxes = 0;
  String? type;
  _each(reader, (field, wire, source) {
    switch (field) {
      case 1:
        name = source.string();
      case 2:
        note = source.string();
      case 3:
        security = source.string();
      case 4:
        portfolio = source.string();
      case 5:
        account = source.string();
      case 7:
        auto = source.varint() != 0;
      case 8:
        start = _epochDay(source.varint());
      case 9:
        interval = source.varint();
      case 10:
        amount = source.varint();
      case 11:
        fees = source.varint();
      case 13:
        taxes = source.varint();
      case 14:
        type = _planType(source.varint());
      default:
        source.skip(wire);
    }
  });
  return InvestmentPlan(
    name: name,
    note: note,
    securityId: security,
    portfolioId: portfolio,
    accountId: account,
    autoGenerate: auto,
    start: start,
    interval: interval,
    amount: amount,
    fees: fees,
    taxes: taxes,
    type: type,
  );
}

String _planType(int value) => switch (value) {
      1 => 'DEPOSIT',
      2 => 'REMOVAL',
      3 => 'INTEREST',
      _ => 'PURCHASE_OR_DELIVERY',
    };

List<Bookmark> _bookmarks(ProtoReader reader) {
  final bookmarks = <Bookmark>[];
  _each(reader, (field, wire, source) {
    if (field == 1) {
      var label = '';
      var pattern = '';
      _each(source.message(), (f, w, inner) {
        if (f == 1) {
          label = inner.string();
        } else if (f == 2) {
          pattern = inner.string();
        } else {
          inner.skip(w);
        }
      });
      if (label.isNotEmpty) bookmarks.add(Bookmark(label: label, pattern: pattern));
    } else {
      source.skip(wire);
    }
  });
  return bookmarks;
}

void _applyTransactions(
  Client client,
  List<_PbTx> transactions,
  Map<String, Security> securities,
  Map<String, Account> accounts,
  Map<String, Portfolio> portfolios,
) {
  _rewriteSecurityIds(client, securities);
  _fixAssignmentKinds(client);

  for (final tx in transactions) {
    final date = tx.date ?? DateTime.utc(1970);
    final currency = tx.currency.isEmpty ? client.baseCurrency : tx.currency;
    switch (tx.type) {
      case 0:
      case 1:
        final portfolio = portfolios[tx.portfolio];
        final account = accounts[tx.account];
        if (portfolio == null || account == null) continue;
        final trade = tx.type == 0 ? PortfolioTransactionType.buy : PortfolioTransactionType.sell;
        final cash = tx.type == 0 ? AccountTransactionType.buy : AccountTransactionType.sell;
        portfolio.transactions.add(PortfolioTransaction(
          uuid: tx.uuid.isEmpty ? newId() : tx.uuid,
          date: date,
          currency: currency,
          amount: tx.amount,
          shares: tx.shares,
          type: trade,
          securityId: tx.security,
          note: tx.note,
          source: tx.source,
          units: tx.units,
        ));
        account.transactions.add(AccountTransaction(
          uuid: tx.otherUuid ?? newId(),
          date: date,
          currency: currency,
          amount: tx.amount,
          type: cash,
          securityId: tx.security,
          note: tx.note,
          source: tx.source,
        ));
      case 4:
        final source = portfolios[tx.portfolio];
        final target = portfolios[tx.otherPortfolio];
        if (source == null || target == null) continue;
        source.transactions.add(PortfolioTransaction(
          uuid: tx.uuid.isEmpty ? newId() : tx.uuid,
          date: date,
          currency: currency,
          amount: tx.amount,
          shares: tx.shares,
          type: PortfolioTransactionType.transferOut,
          securityId: tx.security,
          note: tx.note,
          source: tx.source,
          units: tx.units,
        ));
        target.transactions.add(PortfolioTransaction(
          uuid: tx.otherUuid ?? newId(),
          date: date,
          currency: currency,
          amount: tx.amount,
          shares: tx.shares,
          type: PortfolioTransactionType.transferIn,
          securityId: tx.security,
          note: tx.note,
          source: tx.source,
        ));
      case 2:
      case 3:
        final portfolio = portfolios[tx.portfolio];
        if (portfolio == null) continue;
        portfolio.transactions.add(PortfolioTransaction(
          uuid: tx.uuid.isEmpty ? newId() : tx.uuid,
          date: date,
          currency: currency,
          amount: tx.amount,
          shares: tx.shares,
          type: tx.type == 2 ? PortfolioTransactionType.deliveryInbound : PortfolioTransactionType.deliveryOutbound,
          securityId: tx.security,
          note: tx.note,
          source: tx.source,
          units: tx.units,
        ));
      case 5:
        final source = accounts[tx.account];
        final target = accounts[tx.otherAccount];
        if (source == null || target == null) continue;
        final forex = tx.units.where((unit) => unit.type == UnitType.grossValue && unit.forexAmount != null).firstOrNull;
        source.transactions.add(AccountTransaction(
          uuid: tx.uuid.isEmpty ? newId() : tx.uuid,
          date: date,
          currency: currency,
          amount: tx.amount,
          type: AccountTransactionType.transferOut,
          note: tx.note,
          source: tx.source,
          units: tx.units,
        ));
        target.transactions.add(AccountTransaction(
          uuid: tx.otherUuid ?? newId(),
          date: date,
          currency: forex?.forexCurrency ?? currency,
          amount: forex?.forexAmount ?? tx.amount,
          type: AccountTransactionType.transferIn,
          note: tx.note,
          source: tx.source,
        ));
      case 6:
      case 7:
      case 8:
      case 9:
      case 10:
      case 11:
      case 12:
      case 13:
      case 14:
        final account = accounts[tx.account];
        if (account == null) continue;
        var type = _accountType(tx.type);
        if (type == AccountTransactionType.dividends && (tx.security == null || tx.security!.isEmpty)) {
          type = AccountTransactionType.interest;
        }
        account.transactions.add(AccountTransaction(
          uuid: tx.uuid.isEmpty ? newId() : tx.uuid,
          date: date,
          currency: currency,
          amount: tx.amount,
          shares: tx.shares,
          type: type,
          securityId: tx.security,
          note: tx.note,
          source: tx.source,
          exDate: tx.exDate,
          units: tx.units,
        ));
      default:
        break;
    }
  }
}

AccountTransactionType _accountType(int type) => switch (type) {
      6 => AccountTransactionType.deposit,
      7 => AccountTransactionType.removal,
      8 => AccountTransactionType.dividends,
      9 => AccountTransactionType.interest,
      10 => AccountTransactionType.interestCharge,
      11 => AccountTransactionType.taxes,
      12 => AccountTransactionType.taxRefund,
      13 => AccountTransactionType.fees,
      14 => AccountTransactionType.feesRefund,
      _ => AccountTransactionType.deposit,
    };

void _fixAssignmentKinds(Client client) {
  final accounts = client.accounts.map((account) => account.uuid).toSet();
  void walk(ClassificationNode node) {
    for (var i = 0; i < node.assignments.length; i++) {
      final assignment = node.assignments[i];
      if (accounts.contains(assignment.investmentVehicleId)) {
        node.assignments[i] = Assignment(
          investmentVehicleId: assignment.investmentVehicleId,
          kind: 'account',
          weight: assignment.weight,
          rank: assignment.rank,
        );
      }
    }
    for (final child in node.children) {
      walk(child);
    }
  }

  for (final taxonomy in client.taxonomies) {
    walk(taxonomy.root);
  }
}

void _rewriteSecurityIds(Client client, Map<String, Security> byId) {
  final rebuilt = <Security>[];
  byId.clear();
  for (final security in client.securities) {
    final id = _pendingUuid[security] ?? security.uuid;
    final copy = Security(
      uuid: id,
      name: security.name,
      currency: security.currency,
      isin: security.isin,
      tickerSymbol: security.tickerSymbol,
      wkn: security.wkn,
      note: security.note,
      feed: security.feed,
      feedUrl: security.feedUrl,
      retired: security.retired,
      prices: security.prices,
      latest: security.latest,
      events: security.events,
      properties: security.properties,
    );
    rebuilt.add(copy);
    byId[id] = copy;
  }
  client.securities
    ..clear()
    ..addAll(rebuilt);
}
