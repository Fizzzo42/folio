import 'money.dart';

enum AccountTransactionType {
  deposit,
  removal,
  interest,
  interestCharge,
  dividends,
  fees,
  feesRefund,
  taxes,
  taxRefund,
  buy,
  sell,
  transferIn,
  transferOut;

  bool get isDebit => switch (this) {
        AccountTransactionType.removal ||
        AccountTransactionType.interestCharge ||
        AccountTransactionType.fees ||
        AccountTransactionType.taxes ||
        AccountTransactionType.buy ||
        AccountTransactionType.transferOut =>
          true,
        _ => false,
      };

  bool get isCredit => !isDebit;

  static AccountTransactionType parse(String raw) {
    switch (raw.trim().toUpperCase()) {
      case 'DEPOSIT':
        return AccountTransactionType.deposit;
      case 'REMOVAL':
        return AccountTransactionType.removal;
      case 'INTEREST':
        return AccountTransactionType.interest;
      case 'INTEREST_CHARGE':
        return AccountTransactionType.interestCharge;
      case 'DIVIDENDS':
      case 'DIVIDEND':
        return AccountTransactionType.dividends;
      case 'FEES':
      case 'FEE':
        return AccountTransactionType.fees;
      case 'FEES_REFUND':
      case 'FEE_REFUND':
        return AccountTransactionType.feesRefund;
      case 'TAXES':
      case 'TAX':
        return AccountTransactionType.taxes;
      case 'TAX_REFUND':
        return AccountTransactionType.taxRefund;
      case 'BUY':
      case 'PURCHASE':
        return AccountTransactionType.buy;
      case 'SELL':
      case 'SALE':
        return AccountTransactionType.sell;
      case 'TRANSFER_IN':
        return AccountTransactionType.transferIn;
      case 'TRANSFER_OUT':
        return AccountTransactionType.transferOut;
      default:
        throw FormatException('unknown account transaction type $raw');
    }
  }

  String get code => switch (this) {
        AccountTransactionType.deposit => 'DEPOSIT',
        AccountTransactionType.removal => 'REMOVAL',
        AccountTransactionType.interest => 'INTEREST',
        AccountTransactionType.interestCharge => 'INTEREST_CHARGE',
        AccountTransactionType.dividends => 'DIVIDENDS',
        AccountTransactionType.fees => 'FEES',
        AccountTransactionType.feesRefund => 'FEES_REFUND',
        AccountTransactionType.taxes => 'TAXES',
        AccountTransactionType.taxRefund => 'TAX_REFUND',
        AccountTransactionType.buy => 'BUY',
        AccountTransactionType.sell => 'SELL',
        AccountTransactionType.transferIn => 'TRANSFER_IN',
        AccountTransactionType.transferOut => 'TRANSFER_OUT',
      };
}

enum PortfolioTransactionType {
  buy,
  sell,
  transferIn,
  transferOut,
  deliveryInbound,
  deliveryOutbound;

  bool get isPurchase => switch (this) {
        PortfolioTransactionType.buy ||
        PortfolioTransactionType.transferIn ||
        PortfolioTransactionType.deliveryInbound =>
          true,
        _ => false,
      };

  static PortfolioTransactionType parse(String raw) {
    switch (raw.trim().toUpperCase()) {
      case 'BUY':
      case 'PURCHASE':
        return PortfolioTransactionType.buy;
      case 'SELL':
      case 'SALE':
        return PortfolioTransactionType.sell;
      case 'TRANSFER_IN':
        return PortfolioTransactionType.transferIn;
      case 'TRANSFER_OUT':
        return PortfolioTransactionType.transferOut;
      case 'DELIVERY_INBOUND':
      case 'INBOUND_DELIVERY':
        return PortfolioTransactionType.deliveryInbound;
      case 'DELIVERY_OUTBOUND':
      case 'OUTBOUND_DELIVERY':
        return PortfolioTransactionType.deliveryOutbound;
      default:
        throw FormatException('unknown portfolio transaction type $raw');
    }
  }

  String get code => switch (this) {
        PortfolioTransactionType.buy => 'BUY',
        PortfolioTransactionType.sell => 'SELL',
        PortfolioTransactionType.transferIn => 'TRANSFER_IN',
        PortfolioTransactionType.transferOut => 'TRANSFER_OUT',
        PortfolioTransactionType.deliveryInbound => 'DELIVERY_INBOUND',
        PortfolioTransactionType.deliveryOutbound => 'DELIVERY_OUTBOUND',
      };
}

enum UnitType {
  grossValue,
  tax,
  fee;

  static UnitType? parse(String raw) {
    switch (raw.trim().toUpperCase()) {
      case 'GROSS_VALUE':
        return UnitType.grossValue;
      case 'TAX':
        return UnitType.tax;
      case 'FEE':
        return UnitType.fee;
      default:
        return null;
    }
  }

  String get code => switch (this) {
        UnitType.grossValue => 'GROSS_VALUE',
        UnitType.tax => 'TAX',
        UnitType.fee => 'FEE',
      };
}

class TransactionUnit {
  TransactionUnit({
    required this.type,
    required this.currency,
    required this.amount,
    this.forexCurrency,
    this.forexAmount,
    this.exchangeRate,
  });

  final UnitType type;
  final String currency;
  final int amount;
  final String? forexCurrency;
  final int? forexAmount;
  final String? exchangeRate;

  Map<String, Object?> toJson() => {
        'type': type.code,
        'currency': currency,
        'amount': scaledToJson(amount),
        if (forexCurrency != null) 'forexCurrency': forexCurrency,
        if (forexAmount != null) 'forexAmount': scaledToJson(forexAmount!),
        if (exchangeRate != null) 'exchangeRate': exchangeRate,
      };

  factory TransactionUnit.fromJson(Map<String, Object?> json) {
    return TransactionUnit(
      type: UnitType.parse(json['type'] as String? ?? '') ?? UnitType.fee,
      currency: json['currency'] as String? ?? '',
      amount: requireInt(json['amount'], 'amount'),
      forexCurrency: json['forexCurrency'] as String?,
      forexAmount: json['forexAmount'] == null ? null : requireInt(json['forexAmount'], 'forexAmount'),
      exchangeRate: json['exchangeRate'] as String?,
    );
  }
}

class Price {
  Price({
    required this.date,
    required this.value,
    this.high,
    this.low,
    this.volume,
    this.previousClose,
  });

  final DateTime date;
  int value;
  int? high;
  int? low;
  int? volume;
  int? previousClose;

  Map<String, Object?> toJson() => {
        'date': _dateToJson(date),
        'value': scaledToJson(value),
        if (high != null) 'high': scaledToJson(high!),
        if (low != null) 'low': scaledToJson(low!),
        if (volume != null) 'volume': scaledToJson(volume!),
        if (previousClose != null) 'previousClose': scaledToJson(previousClose!),
      };

  factory Price.fromJson(Map<String, Object?> json) => Price(
        date: _dateFromJson(json['date']),
        value: requireInt(json['value'], 'value'),
        high: json['high'] == null ? null : requireInt(json['high'], 'high'),
        low: json['low'] == null ? null : requireInt(json['low'], 'low'),
        volume: json['volume'] == null ? null : requireInt(json['volume'], 'volume'),
        previousClose: json['previousClose'] == null ? null : requireInt(json['previousClose'], 'previousClose'),
      );
}

class SecurityEvent {
  SecurityEvent({required this.type, required this.date, this.details, this.source});

  final String type;
  final DateTime date;
  final String? details;
  final String? source;

  Map<String, Object?> toJson() => {
        'type': type,
        'date': _dateToJson(date),
        if (details != null) 'details': details,
        if (source != null) 'source': source,
      };

  factory SecurityEvent.fromJson(Map<String, Object?> json) => SecurityEvent(
        type: json['type'] as String? ?? 'NOTE',
        date: _dateFromJson(json['date']),
        details: json['details'] as String?,
        source: json['source'] as String?,
      );
}

class SecurityProperty {
  SecurityProperty({required this.type, required this.name, required this.value});

  final String type;
  final String name;
  final String value;

  Map<String, Object?> toJson() => {'type': type, 'name': name, 'value': value};

  factory SecurityProperty.fromJson(Map<String, Object?> json) => SecurityProperty(
        type: json['type'] as String? ?? '',
        name: json['name'] as String? ?? '',
        value: json['value'] as String? ?? '',
      );
}

class Security {
  Security({
    required this.uuid,
    this.name,
    this.currency = 'EUR',
    this.isin,
    this.tickerSymbol,
    this.wkn,
    this.note,
    this.feed,
    this.feedUrl,
    this.retired = false,
    List<Price>? prices,
    this.latest,
    List<SecurityEvent>? events,
    List<SecurityProperty>? properties,
    Map<String, String>? attributes,
  })  : prices = prices ?? [],
        events = events ?? [],
        properties = properties ?? [],
        attributes = attributes ?? {};

  final String uuid;
  String? name;
  String currency;
  String? isin;
  String? tickerSymbol;
  String? wkn;
  String? note;
  String? feed;
  String? feedUrl;
  bool retired;
  final List<Price> prices;
  Price? latest;
  final List<SecurityEvent> events;
  final List<SecurityProperty> properties;
  final Map<String, String> attributes;

  String get label {
    final n = name?.trim();
    if (n != null && n.isNotEmpty) return n;
    if (tickerSymbol != null && tickerSymbol!.isNotEmpty) return tickerSymbol!;
    if (isin != null && isin!.isNotEmpty) return isin!;
    return 'Unnamed security';
  }

  Map<String, Object?> toJson() => {
        'uuid': uuid,
        if (name != null) 'name': name,
        'currency': currency,
        if (isin != null) 'isin': isin,
        if (tickerSymbol != null) 'tickerSymbol': tickerSymbol,
        if (wkn != null) 'wkn': wkn,
        if (note != null) 'note': note,
        if (feed != null) 'feed': feed,
        if (feedUrl != null) 'feedUrl': feedUrl,
        'retired': retired,
        'prices': prices.map((p) => p.toJson()).toList(),
        if (latest != null) 'latest': latest!.toJson(),
        'events': events.map((e) => e.toJson()).toList(),
        'properties': properties.map((p) => p.toJson()).toList(),
        if (attributes.isNotEmpty) 'attributes': attributes,
      };

  factory Security.fromJson(Map<String, Object?> json) => Security(
        uuid: json['uuid'] as String,
        name: json['name'] as String?,
        currency: json['currency'] as String? ?? 'EUR',
        isin: json['isin'] as String?,
        tickerSymbol: json['tickerSymbol'] as String?,
        wkn: json['wkn'] as String?,
        note: json['note'] as String?,
        feed: json['feed'] as String?,
        feedUrl: json['feedUrl'] as String?,
        retired: json['retired'] as bool? ?? false,
        prices: _list(json['prices'], (m) => Price.fromJson(m)),
        latest: json['latest'] is Map<String, Object?> ? Price.fromJson(json['latest']! as Map<String, Object?>) : json['latest'] is Map ? Price.fromJson((json['latest'] as Map).cast()) : null,
        events: _list(json['events'], SecurityEvent.fromJson),
        properties: _list(json['properties'], SecurityProperty.fromJson),
        attributes: _stringMap(json['attributes']),
      );
}

class AccountTransaction {
  AccountTransaction({
    required this.uuid,
    required this.date,
    required this.currency,
    required this.amount,
    required this.type,
    this.shares = 0,
    this.securityId,
    this.note,
    this.source,
    this.exDate,
    List<TransactionUnit>? units,
  }) : units = units ?? [];

  final String uuid;
  final DateTime date;
  String currency;
  final int amount;
  final int shares;
  final AccountTransactionType type;
  final String? securityId;
  final String? note;
  final String? source;
  final DateTime? exDate;
  final List<TransactionUnit> units;

  int unitSum(UnitType type) => units.where((u) => u.type == type).fold(0, (s, u) => s + u.amount);

  /// Gross amount before taxes and fees, using Portfolio Performance's sign convention.
  int get grossAmount {
    final charges = unitSum(UnitType.tax) + unitSum(UnitType.fee);
    return amount + (type.isCredit ? charges : -charges);
  }

  Map<String, Object?> toJson() => {
        'uuid': uuid,
        'date': _dateToJson(date),
        'currency': currency,
        'amount': scaledToJson(amount),
        'shares': scaledToJson(shares),
        'type': type.code,
        if (securityId != null) 'securityId': securityId,
        if (note != null) 'note': note,
        if (source != null) 'source': source,
        if (exDate != null) 'exDate': _dateToJson(exDate!),
        'units': units.map((u) => u.toJson()).toList(),
      };

  factory AccountTransaction.fromJson(Map<String, Object?> json) => AccountTransaction(
        uuid: json['uuid'] as String,
        date: _dateFromJson(json['date']),
        currency: json['currency'] as String? ?? 'EUR',
        amount: requireInt(json['amount'], 'amount'),
        shares: optionalInt(json['shares']),
        type: AccountTransactionType.parse(json['type'] as String? ?? ''),
        securityId: json['securityId'] as String?,
        note: json['note'] as String?,
        source: json['source'] as String?,
        exDate: json['exDate'] == null ? null : _dateFromJson(json['exDate']),
        units: _list(json['units'], TransactionUnit.fromJson),
      );
}

class PortfolioTransaction {
  PortfolioTransaction({
    required this.uuid,
    required this.date,
    required this.currency,
    required this.amount,
    required this.shares,
    required this.type,
    this.securityId,
    this.note,
    this.source,
    List<TransactionUnit>? units,
  }) : units = units ?? [];

  final String uuid;
  final DateTime date;
  String currency;
  final int amount;
  final int shares;
  final PortfolioTransactionType type;
  final String? securityId;
  final String? note;
  final String? source;
  final List<TransactionUnit> units;

  int unitSum(UnitType type) => units.where((u) => u.type == type).fold(0, (s, u) => s + u.amount);

  int get grossAmount {
    final charges = unitSum(UnitType.tax) + unitSum(UnitType.fee);
    return type.isPurchase ? amount - charges : amount + charges;
  }

  Map<String, Object?> toJson() => {
        'uuid': uuid,
        'date': _dateToJson(date),
        'currency': currency,
        'amount': scaledToJson(amount),
        'shares': scaledToJson(shares),
        'type': type.code,
        if (securityId != null) 'securityId': securityId,
        if (note != null) 'note': note,
        if (source != null) 'source': source,
        'units': units.map((u) => u.toJson()).toList(),
      };

  factory PortfolioTransaction.fromJson(Map<String, Object?> json) => PortfolioTransaction(
        uuid: json['uuid'] as String,
        date: _dateFromJson(json['date']),
        currency: json['currency'] as String? ?? 'EUR',
        amount: requireInt(json['amount'], 'amount'),
        shares: optionalInt(json['shares']),
        type: PortfolioTransactionType.parse(json['type'] as String? ?? ''),
        securityId: json['securityId'] as String?,
        note: json['note'] as String?,
        source: json['source'] as String?,
        units: _list(json['units'], TransactionUnit.fromJson),
      );
}

class Account {
  Account({
    required this.uuid,
    required this.name,
    this.currency = 'EUR',
    this.note,
    this.retired = false,
    List<AccountTransaction>? transactions,
    Map<String, String>? attributes,
  })  : transactions = transactions ?? [],
        attributes = attributes ?? {};

  final String uuid;
  String name;
  String currency;
  String? note;
  bool retired;
  final List<AccountTransaction> transactions;
  final Map<String, String> attributes;

  Map<String, Object?> toJson() => {
        'uuid': uuid,
        'name': name,
        'currency': currency,
        if (note != null) 'note': note,
        'retired': retired,
        'transactions': transactions.map((t) => t.toJson()).toList(),
        if (attributes.isNotEmpty) 'attributes': attributes,
      };

  factory Account.fromJson(Map<String, Object?> json) => Account(
        uuid: json['uuid'] as String,
        name: json['name'] as String? ?? 'Account',
        currency: json['currency'] as String? ?? 'EUR',
        note: json['note'] as String?,
        retired: json['retired'] as bool? ?? false,
        transactions: _list(json['transactions'], AccountTransaction.fromJson),
        attributes: _stringMap(json['attributes']),
      );
}

class Portfolio {
  Portfolio({
    required this.uuid,
    required this.name,
    this.note,
    this.retired = false,
    this.referenceAccountId,
    List<PortfolioTransaction>? transactions,
    Map<String, String>? attributes,
  })  : transactions = transactions ?? [],
        attributes = attributes ?? {};

  final String uuid;
  String name;
  String? note;
  bool retired;
  String? referenceAccountId;
  final List<PortfolioTransaction> transactions;
  final Map<String, String> attributes;

  Map<String, Object?> toJson() => {
        'uuid': uuid,
        'name': name,
        if (note != null) 'note': note,
        'retired': retired,
        if (referenceAccountId != null) 'referenceAccountId': referenceAccountId,
        'transactions': transactions.map((t) => t.toJson()).toList(),
        if (attributes.isNotEmpty) 'attributes': attributes,
      };

  factory Portfolio.fromJson(Map<String, Object?> json) => Portfolio(
        uuid: json['uuid'] as String,
        name: json['name'] as String? ?? 'Portfolio',
        note: json['note'] as String?,
        retired: json['retired'] as bool? ?? false,
        referenceAccountId: json['referenceAccountId'] as String?,
        transactions: _list(json['transactions'], PortfolioTransaction.fromJson),
        attributes: _stringMap(json['attributes']),
      );
}

class Watchlist {
  Watchlist({required this.name, List<String>? securityIds}) : securityIds = securityIds ?? [];

  final String name;
  final List<String> securityIds;

  Map<String, Object?> toJson() => {'name': name, 'securityIds': securityIds};

  factory Watchlist.fromJson(Map<String, Object?> json) => Watchlist(
        name: json['name'] as String? ?? 'Watchlist',
        securityIds: (json['securityIds'] as List?)?.map((e) => e.toString()).toList() ?? [],
      );
}

class Assignment {
  Assignment({
    required this.investmentVehicleId,
    required this.kind,
    required this.weight,
    this.rank = 0,
  });

  /// `security` or `account`.
  final String kind;
  final String investmentVehicleId;

  /// 10000 means 100 percent, matching Portfolio Performance's weight scale.
  final int weight;
  final int rank;

  Map<String, Object?> toJson() => {
        'kind': kind,
        'investmentVehicleId': investmentVehicleId,
        'weight': weight,
        'rank': rank,
      };

  factory Assignment.fromJson(Map<String, Object?> json) => Assignment(
        kind: json['kind'] as String? ?? 'security',
        investmentVehicleId: json['investmentVehicleId'] as String? ?? '',
        weight: optionalInt(json['weight']),
        rank: optionalInt(json['rank']),
      );
}

class ClassificationNode {
  ClassificationNode({
    required this.id,
    required this.name,
    this.color,
    this.weight = 0,
    this.rank = 0,
    List<ClassificationNode>? children,
    List<Assignment>? assignments,
  })  : children = children ?? [],
        assignments = assignments ?? [];

  final String id;
  final String name;
  final String? color;
  final int weight;
  final int rank;
  final List<ClassificationNode> children;
  final List<Assignment> assignments;

  Map<String, Object?> toJson() => {
        'id': id,
        'name': name,
        if (color != null) 'color': color,
        'weight': weight,
        'rank': rank,
        'children': children.map((c) => c.toJson()).toList(),
        'assignments': assignments.map((a) => a.toJson()).toList(),
      };

  factory ClassificationNode.fromJson(Map<String, Object?> json) => ClassificationNode(
        id: json['id'] as String? ?? '',
        name: json['name'] as String? ?? '',
        color: json['color'] as String?,
        weight: optionalInt(json['weight']),
        rank: optionalInt(json['rank']),
        children: _list(json['children'], ClassificationNode.fromJson),
        assignments: _list(json['assignments'], Assignment.fromJson),
      );
}

class Taxonomy {
  Taxonomy({required this.id, required this.name, this.source, required this.root});

  final String id;
  final String name;
  final String? source;
  final ClassificationNode root;

  Map<String, Object?> toJson() => {
        'id': id,
        'name': name,
        if (source != null) 'source': source,
        'root': root.toJson(),
      };

  factory Taxonomy.fromJson(Map<String, Object?> json) => Taxonomy(
        id: json['id'] as String? ?? '',
        name: json['name'] as String? ?? 'Taxonomy',
        source: json['source'] as String?,
        root: ClassificationNode.fromJson(_map(json['root'])),
      );
}

class InvestmentPlan {
  InvestmentPlan({
    this.name,
    this.note,
    this.securityId,
    this.portfolioId,
    this.accountId,
    this.autoGenerate = false,
    this.start,
    this.interval = 1,
    this.amount = 0,
    this.fees = 0,
    this.taxes = 0,
    this.type,
    Map<String, String>? attributes,
  }) : attributes = attributes ?? {};

  final String? name;
  final String? note;
  final String? securityId;
  final String? portfolioId;
  final String? accountId;
  final bool autoGenerate;
  final DateTime? start;
  final int interval;
  final int amount;
  final int fees;
  final int taxes;
  final String? type;
  final Map<String, String> attributes;

  Map<String, Object?> toJson() => {
        if (name != null) 'name': name,
        if (note != null) 'note': note,
        if (securityId != null) 'securityId': securityId,
        if (portfolioId != null) 'portfolioId': portfolioId,
        if (accountId != null) 'accountId': accountId,
        'autoGenerate': autoGenerate,
        if (start != null) 'start': _dateToJson(start!),
        'interval': interval,
        'amount': scaledToJson(amount),
        'fees': scaledToJson(fees),
        'taxes': scaledToJson(taxes),
        if (type != null) 'type': type,
        if (attributes.isNotEmpty) 'attributes': attributes,
      };

  factory InvestmentPlan.fromJson(Map<String, Object?> json) => InvestmentPlan(
        name: json['name'] as String?,
        note: json['note'] as String?,
        securityId: json['securityId'] as String?,
        portfolioId: json['portfolioId'] as String?,
        accountId: json['accountId'] as String?,
        autoGenerate: json['autoGenerate'] as bool? ?? false,
        start: json['start'] == null ? null : _dateFromJson(json['start']),
        interval: optionalInt(json['interval'], 1),
        amount: optionalInt(json['amount']),
        fees: optionalInt(json['fees']),
        taxes: optionalInt(json['taxes']),
        type: json['type'] as String?,
        attributes: _stringMap(json['attributes']),
      );
}

class Bookmark {
  Bookmark({required this.label, required this.pattern});

  final String label;
  final String pattern;

  Map<String, Object?> toJson() => {'label': label, 'pattern': pattern};

  factory Bookmark.fromJson(Map<String, Object?> json) => Bookmark(
        label: json['label'] as String? ?? '',
        pattern: json['pattern'] as String? ?? '',
      );
}

class AttributeType {
  AttributeType({
    required this.id,
    required this.name,
    required this.target,
    this.columnLabel,
    this.source,
    this.type,
    this.converterClass,
  });

  final String id;
  final String name;
  final String target;
  final String? columnLabel;
  final String? source;
  final String? type;
  final String? converterClass;

  Map<String, Object?> toJson() => {
        'id': id,
        'name': name,
        'target': target,
        if (columnLabel != null) 'columnLabel': columnLabel,
        if (source != null) 'source': source,
        if (type != null) 'type': type,
        if (converterClass != null) 'converterClass': converterClass,
      };

  factory AttributeType.fromJson(Map<String, Object?> json) => AttributeType(
        id: json['id'] as String? ?? '',
        name: json['name'] as String? ?? '',
        target: json['target'] as String? ?? '',
        columnLabel: json['columnLabel'] as String?,
        source: json['source'] as String?,
        type: json['type'] as String?,
        converterClass: json['converterClass'] as String?,
      );
}

class DashboardWidgetModel {
  DashboardWidgetModel({required this.type, required this.label, Map<String, String>? configuration})
      : configuration = configuration ?? {};

  final String type;
  final String label;
  final Map<String, String> configuration;

  Map<String, Object?> toJson() => {
        'type': type,
        'label': label,
        if (configuration.isNotEmpty) 'configuration': configuration,
      };

  factory DashboardWidgetModel.fromJson(Map<String, Object?> json) => DashboardWidgetModel(
        type: json['type'] as String? ?? '',
        label: json['label'] as String? ?? '',
        configuration: _stringMap(json['configuration']),
      );
}

class DashboardColumn {
  DashboardColumn({this.weight = 1, List<DashboardWidgetModel>? widgets}) : widgets = widgets ?? [];

  final int weight;
  final List<DashboardWidgetModel> widgets;

  Map<String, Object?> toJson() => {
        'weight': weight,
        'widgets': widgets.map((widget) => widget.toJson()).toList(),
      };

  factory DashboardColumn.fromJson(Map<String, Object?> json) => DashboardColumn(
        weight: optionalInt(json['weight'], 1),
        widgets: _list(json['widgets'], DashboardWidgetModel.fromJson),
      );
}

class Dashboard {
  Dashboard({required this.name, Map<String, String>? configuration, List<DashboardColumn>? columns})
      : configuration = configuration ?? {},
        columns = columns ?? [];

  final String name;
  final Map<String, String> configuration;
  final List<DashboardColumn> columns;

  Map<String, Object?> toJson() => {
        'name': name,
        if (configuration.isNotEmpty) 'configuration': configuration,
        'columns': columns.map((column) => column.toJson()).toList(),
      };

  factory Dashboard.fromJson(Map<String, Object?> json) => Dashboard(
        name: json['name'] as String? ?? 'Dashboard',
        configuration: _stringMap(json['configuration']),
        columns: _list(json['columns'], DashboardColumn.fromJson),
      );
}

class SavedConfiguration {
  SavedConfiguration({required this.uuid, required this.name, required this.data});

  final String uuid;
  final String name;
  final String data;

  Map<String, Object?> toJson() => {'uuid': uuid, 'name': name, 'data': data};

  factory SavedConfiguration.fromJson(Map<String, Object?> json) => SavedConfiguration(
        uuid: json['uuid'] as String? ?? '',
        name: json['name'] as String? ?? '',
        data: json['data'] as String? ?? '',
      );
}

class ConfigurationSet {
  ConfigurationSet({required this.key, List<SavedConfiguration>? configurations}) : configurations = configurations ?? [];

  final String key;
  final List<SavedConfiguration> configurations;

  Map<String, Object?> toJson() => {
        'key': key,
        'configurations': configurations.map((item) => item.toJson()).toList(),
      };

  factory ConfigurationSet.fromJson(Map<String, Object?> json) => ConfigurationSet(
        key: json['key'] as String? ?? '',
        configurations: _list(json['configurations'], SavedConfiguration.fromJson),
      );
}

class Client {
  Client({
    this.version = 70,
    this.baseCurrency = 'EUR',
    List<Security>? securities,
    List<Account>? accounts,
    List<Portfolio>? portfolios,
    List<Watchlist>? watchlists,
    List<Taxonomy>? taxonomies,
    List<InvestmentPlan>? plans,
    List<Bookmark>? bookmarks,
    Map<String, String>? properties,
    List<Dashboard>? dashboards,
    List<AttributeType>? attributeTypes,
    List<ConfigurationSet>? configurationSets,
  })  : securities = securities ?? [],
        accounts = accounts ?? [],
        portfolios = portfolios ?? [],
        watchlists = watchlists ?? [],
        taxonomies = taxonomies ?? [],
        plans = plans ?? [],
        bookmarks = bookmarks ?? [],
        properties = properties ?? {},
        dashboards = dashboards ?? [],
        attributeTypes = attributeTypes ?? [],
        configurationSets = configurationSets ?? [];

  /// File-format version as stored by Portfolio Performance. Current upstream is 70.
  int version;
  String baseCurrency;
  final List<Security> securities;
  final List<Account> accounts;
  final List<Portfolio> portfolios;
  final List<Watchlist> watchlists;
  final List<Taxonomy> taxonomies;
  final List<InvestmentPlan> plans;
  final List<Bookmark> bookmarks;
  final Map<String, String> properties;
  final List<Dashboard> dashboards;
  final List<AttributeType> attributeTypes;
  final List<ConfigurationSet> configurationSets;

  Security? security(String? id) {
    if (id == null) return null;
    for (final s in securities) {
      if (s.uuid == id) return s;
    }
    return null;
  }

  Account? account(String? id) {
    if (id == null) return null;
    for (final a in accounts) {
      if (a.uuid == id) return a;
    }
    return null;
  }

  Portfolio? portfolio(String? id) {
    if (id == null) return null;
    for (final p in portfolios) {
      if (p.uuid == id) return p;
    }
    return null;
  }

  Map<String, Object?> toJson() => {
        'version': version,
        'baseCurrency': baseCurrency,
        'securities': securities.map((s) => s.toJson()).toList(),
        'accounts': accounts.map((a) => a.toJson()).toList(),
        'portfolios': portfolios.map((p) => p.toJson()).toList(),
        'watchlists': watchlists.map((w) => w.toJson()).toList(),
        'taxonomies': taxonomies.map((t) => t.toJson()).toList(),
        'plans': plans.map((p) => p.toJson()).toList(),
        'bookmarks': bookmarks.map((b) => b.toJson()).toList(),
        'properties': properties,
        'dashboards': dashboards.map((d) => d.toJson()).toList(),
        'attributeTypes': attributeTypes.map((a) => a.toJson()).toList(),
        'configurationSets': configurationSets.map((c) => c.toJson()).toList(),
      };

  factory Client.fromJson(Map<String, Object?> json) => Client(
        version: optionalInt(json['version'], 70),
        baseCurrency: json['baseCurrency'] as String? ?? 'EUR',
        securities: _list(json['securities'], Security.fromJson),
        accounts: _list(json['accounts'], Account.fromJson),
        portfolios: _list(json['portfolios'], Portfolio.fromJson),
        watchlists: _list(json['watchlists'], Watchlist.fromJson),
        taxonomies: _list(json['taxonomies'], Taxonomy.fromJson),
        plans: _list(json['plans'], InvestmentPlan.fromJson),
        bookmarks: _list(json['bookmarks'], Bookmark.fromJson),
        properties: _stringMap(json['properties']),
        dashboards: _list(json['dashboards'], Dashboard.fromJson),
        attributeTypes: _list(json['attributeTypes'], AttributeType.fromJson),
        configurationSets: _list(json['configurationSets'], ConfigurationSet.fromJson),
      );
}

List<T> _list<T>(Object? raw, T Function(Map<String, Object?>) decode) {
  if (raw is! List) return [];
  return raw.map((e) => decode(_map(e))).toList();
}

Map<String, String> _stringMap(Object? raw) {
  if (raw is! Map) return {};
  return raw.map((key, value) => MapEntry(key.toString(), value.toString()));
}

Map<String, Object?> _map(Object? raw) {
  if (raw is Map<String, Object?>) return raw;
  if (raw is Map) return raw.cast<String, Object?>();
  throw FormatException('expected object');
}

String _dateToJson(DateTime date) => date.toIso8601String();

DateTime _dateFromJson(Object? raw) {
  if (raw is! String) throw FormatException('expected date');
  return DateTime.parse(raw);
}
