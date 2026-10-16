import 'package:xml/xml.dart';

import 'ledger.dart';
import 'model.dart';

class XmlPortfolioImporter {
  final warnings = <String>[];
  final Map<String, XmlElement> _ids = {};
  final Expando<Object> _memo = Expando<Object>();
  late int _version;

  Client import(String xmlText) {
    final document = XmlDocument.parse(xmlText);
    final root = document.rootElement;
    if (root.name.local != 'client') {
      throw FormatException(
        'Expected a Portfolio Performance <client> document.',
      );
    }
    _indexIds(root);
    _version = _int(root, 'version') ?? 1;
    final client = Client(
      version: _version,
      baseCurrency: _text(root, 'baseCurrency') ?? 'EUR',
    );
    _memo[resolve(root)] = client;

    final securities = _child(root, 'securities');
    if (securities != null) {
      for (final element in _named(securities, 'security')) {
        client.securities.add(buildSecurity(element));
      }
    }
    final accounts = _child(root, 'accounts');
    if (accounts != null) {
      for (final element in _named(accounts, 'account')) {
        client.accounts.add(buildAccount(element));
      }
    }
    final portfolios = _child(root, 'portfolios');
    if (portfolios != null) {
      for (final element in _named(portfolios, 'portfolio')) {
        client.portfolios.add(buildPortfolio(element));
      }
    }
    final watchlists = _child(root, 'watchlists');
    if (watchlists != null) {
      for (final element in _named(watchlists, 'watchlist')) {
        client.watchlists.add(buildWatchlist(element));
      }
    }
    final taxonomies = _child(root, 'taxonomies');
    if (taxonomies != null) {
      for (final element in _named(taxonomies, 'taxonomy')) {
        client.taxonomies.add(buildTaxonomy(element));
      }
    }
    final plans = _child(root, 'plans');
    if (plans != null) {
      for (final element in _named(plans, 'investment-plan')) {
        client.plans.add(buildPlan(element));
      }
    }
    final settings = _child(root, 'settings');
    final bookmarks = settings == null ? null : _child(settings, 'bookmarks');
    if (bookmarks != null) {
      for (final element in _named(bookmarks, 'bookmark')) {
        final label = _text(element, 'label');
        final pattern = _text(element, 'pattern');
        if (label != null && pattern != null) {
          client.bookmarks.add(Bookmark(label: label, pattern: pattern));
        }
      }
    }
    final properties = _child(root, 'properties');
    if (properties != null) {
      for (final entry in _named(properties, 'entry')) {
        final strings = _named(entry, 'string');
        if (strings.length >= 2) {
          client.properties[strings[0].innerText] = strings[1].innerText;
        }
      }
    }
    final dashboards = _child(root, 'dashboards');
    if (dashboards != null) {
      for (final element in _named(dashboards, 'dashboard')) {
        client.dashboards.add(_dashboard(element));
      }
    }
    if (settings != null) {
      final types = _child(settings, 'attributeTypes');
      if (types != null) {
        for (final element in _named(types, 'attribute-type')) {
          client.attributeTypes.add(_attributeType(element));
        }
      }
      final sets = _child(settings, 'configurationSets');
      if (sets != null) {
        for (final entry in _named(sets, 'entry')) {
          final strings = _named(entry, 'string');
          final configSet = _child(entry, 'config-set');
          if (strings.isEmpty || configSet == null) continue;
          final configurations = <SavedConfiguration>[];
          final wrapper = _child(configSet, 'configurations');
          if (wrapper != null) {
            for (final config in _named(wrapper, 'config')) {
              configurations.add(
                SavedConfiguration(
                  uuid: _text(config, 'uuid') ?? '',
                  name: _text(config, 'name') ?? '',
                  data: _text(config, 'data') ?? '',
                ),
              );
            }
          }
          client.configurationSets.add(
            ConfigurationSet(
              key: strings.first.innerText,
              configurations: configurations,
            ),
          );
        }
      }
    }
    _upgrade(client);
    return client;
  }

  void _upgrade(Client client) {
    if (_version < 29) {
      client.baseCurrency = 'EUR';
      for (final security in client.securities) {
        security.currency = 'EUR';
      }
      for (final account in client.accounts) {
        account.currency = 'EUR';
        for (final tx in account.transactions) {
          tx.currency = 'EUR';
        }
      }
      for (final portfolio in client.portfolios) {
        for (final tx in portfolio.transactions) {
          tx.currency = 'EUR';
        }
      }
    }
  }

  Security buildSecurity(XmlElement element) {
    final resolved = resolve(element);
    final cached = _memo[resolved];
    if (cached is Security) return cached;
    final security = Security(
      uuid: _text(resolved, 'uuid') ?? newId(),
      name: _text(resolved, 'name'),
      currency: _currency(resolved),
      isin: _text(resolved, 'isin'),
      tickerSymbol: _text(resolved, 'tickerSymbol'),
      wkn: _text(resolved, 'wkn'),
      note: _text(resolved, 'note'),
      feed: _text(resolved, 'feed'),
      feedUrl: _text(resolved, 'feedURL'),
      retired: _bool(resolved, 'isRetired'),
    );
    _memo[resolved] = security;
    final prices = _child(resolved, 'prices');
    if (prices != null) {
      for (final price in _named(prices, 'price')) {
        security.prices.add(_buildPrice(price));
      }
    }
    final latest = _child(resolved, 'latest');
    if (latest != null) security.latest = _buildPrice(latest, full: true);
    final events = _child(resolved, 'events');
    if (events != null) {
      for (final event in events.childElements.where(
        (e) => e.name.local == 'event' || e.name.local == 'dividendEvent',
      )) {
        final date = _date(event, 'date');
        if (date == null) continue;
        security.events.add(
          SecurityEvent(
            type: _text(event, 'type') ?? event.name.local,
            date: date,
            details: _text(event, 'details'),
            source: _text(event, 'source'),
          ),
        );
      }
    }
    for (final property in _named(resolved, 'property')) {
      final type = property.getAttribute('type');
      final name = property.getAttribute('name');
      if (type == null || name == null) continue;
      security.properties.add(
        SecurityProperty(type: type, name: name, value: property.innerText),
      );
    }
    security.attributes.addAll(_attributeMap(resolved));
    return security;
  }

  Map<String, String> _attributeMap(XmlElement element) {
    final values = <String, String>{};
    final attributes = _child(element, 'attributes');
    final map = attributes == null ? null : _child(attributes, 'map');
    if (map == null) return values;
    for (final entry in _named(map, 'entry')) {
      final children = entry.childElements.toList();
      if (children.length < 2) continue;
      final key = children.first.innerText.trim();
      final value = children[1];
      final tag = value.name.local.toLowerCase();
      final text = value.innerText.trim();
      values[key] =
          (tag == 'double' ||
              tag == 'long' ||
              tag == 'boolean' ||
              tag == 'date')
          ? '$tag:$text'
          : text;
    }
    return values;
  }

  Dashboard _dashboard(XmlElement element) {
    final configuration = <String, String>{};
    final config = _child(element, 'configuration');
    if (config != null) {
      for (final entry in _named(config, 'entry')) {
        final strings = _named(entry, 'string');
        if (strings.length >= 2)
          configuration[strings[0].innerText] = strings[1].innerText;
      }
    }
    final columns = <DashboardColumn>[];
    final wrapper = _child(element, 'columns');
    if (wrapper != null) {
      for (final column in _named(wrapper, 'column')) {
        final widgets = <DashboardWidgetModel>[];
        final list = _child(column, 'widgets');
        if (list != null) {
          for (final widget in _named(list, 'widget')) {
            final widgetConfig = <String, String>{};
            final inner = _child(widget, 'configuration');
            if (inner != null) {
              for (final entry in _named(inner, 'entry')) {
                final strings = _named(entry, 'string');
                if (strings.length >= 2)
                  widgetConfig[strings[0].innerText] = strings[1].innerText;
              }
            }
            widgets.add(
              DashboardWidgetModel(
                type: widget.getAttribute('type') ?? '',
                label: _text(widget, 'label') ?? '',
                configuration: widgetConfig,
              ),
            );
          }
        }
        columns.add(
          DashboardColumn(
            weight: _int(column, 'weight') ?? 1,
            widgets: widgets,
          ),
        );
      }
    }
    return Dashboard(
      name: element.getAttribute('name') ?? 'Dashboard',
      configuration: configuration,
      columns: columns,
    );
  }

  AttributeType _attributeType(XmlElement element) {
    return AttributeType(
      id: _text(element, 'id') ?? '',
      name: _text(element, 'name') ?? '',
      columnLabel: _text(element, 'columnLabel'),
      source: _text(element, 'source'),
      target: _text(element, 'target') ?? '',
      type: _text(element, 'type'),
      converterClass: _text(element, 'converterClass'),
    );
  }

  Price _buildPrice(XmlElement element, {bool full = false}) {
    final resolved = resolve(element);
    final cached = _memo[resolved];
    if (cached is Price) return cached;
    final date = _parseDate(
      resolved.getAttribute('t') ??
          _text(resolved, 'date') ??
          _text(resolved, 't'),
    );
    final raw = int.tryParse(
      resolved.getAttribute('v') ??
          _text(resolved, 'value') ??
          _text(resolved, 'v') ??
          '',
    );
    final price = Price(
      date: date ?? DateTime.utc(1970),
      value: _scaleQuote(raw ?? 0),
      high: full ? _scaleQuoteNullable(_int(resolved, 'high')) : null,
      low: full ? _scaleQuoteNullable(_int(resolved, 'low')) : null,
      volume: full ? _int(resolved, 'volume') : null,
      previousClose: full
          ? _scaleQuoteNullable(_int(resolved, 'previousClose'))
          : null,
    );
    _memo[resolved] = price;
    return price;
  }

  Account buildAccount(XmlElement element) {
    final resolved = resolve(element);
    final cached = _memo[resolved];
    if (cached is Account) return cached;
    final account = Account(
      uuid: _text(resolved, 'uuid') ?? newId(),
      name: _text(resolved, 'name') ?? 'Account',
      currency: _currency(resolved),
      note: _text(resolved, 'note'),
      retired: _bool(resolved, 'isRetired'),
    );
    _memo[resolved] = account;
    account.attributes.addAll(_attributeMap(resolved));
    final transactions = _child(resolved, 'transactions');
    if (transactions != null) {
      for (final child in _named(transactions, 'account-transaction')) {
        final tx = buildAccountTransaction(child, account.currency);
        if (!account.transactions.contains(tx)) account.transactions.add(tx);
      }
    }
    return account;
  }

  AccountTransaction buildAccountTransaction(
    XmlElement element,
    String fallbackCurrency,
  ) {
    final resolved = resolve(element);
    final cached = _memo[resolved];
    if (cached is AccountTransaction) return cached;
    final typeName = _text(resolved, 'type');
    final type = AccountTransactionType.parse(typeName ?? 'DEPOSIT');
    final tx = AccountTransaction(
      uuid: _text(resolved, 'uuid') ?? newId(),
      date: _date(resolved, 'date') ?? DateTime.utc(1970),
      currency: _text(resolved, 'currencyCode') ?? fallbackCurrency,
      amount: _int(resolved, 'amount') ?? 0,
      shares: _scaleShares(_int(resolved, 'shares') ?? 0),
      type: type,
      securityId: _securityId(_child(resolved, 'security')),
      note: _text(resolved, 'note'),
      source: _text(resolved, 'source'),
      exDate: _date(resolved, 'exDate'),
      units: _units(
        resolved,
        _text(resolved, 'currencyCode') ?? fallbackCurrency,
      ),
    );
    _memo[resolved] = tx;
    return tx;
  }

  Portfolio buildPortfolio(XmlElement element) {
    final resolved = resolve(element);
    final cached = _memo[resolved];
    if (cached is Portfolio) return cached;
    final portfolio = Portfolio(
      uuid: _text(resolved, 'uuid') ?? newId(),
      name: _text(resolved, 'name') ?? 'Portfolio',
      note: _text(resolved, 'note'),
      retired: _bool(resolved, 'isRetired'),
    );
    _memo[resolved] = portfolio;
    portfolio.attributes.addAll(_attributeMap(resolved));
    final reference = _child(resolved, 'referenceAccount');
    if (reference != null) {
      portfolio.referenceAccountId = buildAccount(reference).uuid;
    }
    final transactions = _child(resolved, 'transactions');
    if (transactions != null) {
      for (final child in _named(transactions, 'portfolio-transaction')) {
        final tx = buildPortfolioTransaction(child);
        if (!portfolio.transactions.contains(tx))
          portfolio.transactions.add(tx);
      }
    }
    return portfolio;
  }

  PortfolioTransaction buildPortfolioTransaction(XmlElement element) {
    final resolved = resolve(element);
    final cached = _memo[resolved];
    if (cached is PortfolioTransaction) return cached;
    final currency = _text(resolved, 'currencyCode') ?? 'EUR';
    final units = _units(resolved, currency);
    final fees = _int(resolved, 'fees') ?? 0;
    final taxes = _int(resolved, 'taxes') ?? 0;
    if (fees != 0 && !units.any((u) => u.type == UnitType.fee)) {
      units.add(
        TransactionUnit(type: UnitType.fee, currency: currency, amount: fees),
      );
    }
    if (taxes != 0 && !units.any((u) => u.type == UnitType.tax)) {
      units.add(
        TransactionUnit(type: UnitType.tax, currency: currency, amount: taxes),
      );
    }
    final tx = PortfolioTransaction(
      uuid: _text(resolved, 'uuid') ?? newId(),
      date: _date(resolved, 'date') ?? DateTime.utc(1970),
      currency: currency,
      amount: _int(resolved, 'amount') ?? 0,
      shares: _scaleShares(_int(resolved, 'shares') ?? 0),
      type: PortfolioTransactionType.parse(_text(resolved, 'type') ?? 'BUY'),
      securityId: _securityId(_child(resolved, 'security')),
      note: _text(resolved, 'note'),
      source: _text(resolved, 'source'),
      units: units,
    );
    _memo[resolved] = tx;
    return tx;
  }

  Watchlist buildWatchlist(XmlElement element) {
    final resolved = resolve(element);
    final ids = <String>[];
    final securities = _child(resolved, 'securities');
    if (securities != null) {
      for (final security in _named(securities, 'security')) {
        ids.add(buildSecurity(security).uuid);
      }
    }
    return Watchlist(
      name: _text(resolved, 'name') ?? 'Watchlist',
      securityIds: ids,
    );
  }

  Taxonomy buildTaxonomy(XmlElement element) {
    final resolved = resolve(element);
    final root = _child(resolved, 'root');
    return Taxonomy(
      id: _text(resolved, 'id') ?? newId(),
      name: _text(resolved, 'name') ?? 'Taxonomy',
      source: _text(resolved, 'source'),
      root: root == null
          ? ClassificationNode(
              id: newId(),
              name: _text(resolved, 'name') ?? 'Taxonomy',
            )
          : buildClassification(root),
    );
  }

  ClassificationNode buildClassification(XmlElement element) {
    final resolved = resolve(element);
    final cached = _memo[resolved];
    if (cached is ClassificationNode) return cached;
    final node = ClassificationNode(
      id: _text(resolved, 'id') ?? newId(),
      name: _text(resolved, 'name') ?? '',
      color: _text(resolved, 'color'),
      weight: _int(resolved, 'weight') ?? 0,
      rank: _int(resolved, 'rank') ?? 0,
    );
    _memo[resolved] = node;
    final children = _child(resolved, 'children');
    if (children != null) {
      for (final child in _named(children, 'classification')) {
        node.children.add(buildClassification(child));
      }
    }
    final assignments = _child(resolved, 'assignments');
    if (assignments != null) {
      for (final assignment in _named(assignments, 'assignment')) {
        final vehicle = _child(assignment, 'investmentVehicle');
        if (vehicle == null) continue;
        final target = resolve(vehicle);
        final kind = target.name.local == 'account' ? 'account' : 'security';
        final id = kind == 'account'
            ? buildAccount(target).uuid
            : buildSecurity(target).uuid;
        node.assignments.add(
          Assignment(
            investmentVehicleId: id,
            kind: kind,
            weight: _int(assignment, 'weight') ?? 0,
            rank: _int(assignment, 'rank') ?? 0,
          ),
        );
      }
    }
    return node;
  }

  InvestmentPlan buildPlan(XmlElement element) {
    final resolved = resolve(element);
    return InvestmentPlan(
      name: _text(resolved, 'name'),
      note: _text(resolved, 'note'),
      securityId: _optionalRef(_child(resolved, 'security'), buildSecurity),
      portfolioId: _optionalRef(
        _child(resolved, 'portfolio'),
        (el) => buildPortfolio(el),
      ),
      accountId: _optionalRef(_child(resolved, 'account'), buildAccount),
      autoGenerate: _bool(resolved, 'autoGenerate'),
      start: _date(resolved, 'start'),
      interval: _int(resolved, 'interval') ?? 1,
      amount: _int(resolved, 'amount') ?? 0,
      fees: _int(resolved, 'fees') ?? 0,
      taxes: _int(resolved, 'taxes') ?? 0,
      type: _text(resolved, 'type'),
    );
  }

  String? _optionalRef<T>(
    XmlElement? element,
    T Function(XmlElement element) build,
  ) {
    if (element == null) return null;
    final built = build(element);
    if (built is Security) return built.uuid;
    if (built is Account) return built.uuid;
    if (built is Portfolio) return built.uuid;
    return null;
  }

  String? _securityId(XmlElement? element) {
    if (element == null) return null;
    return buildSecurity(element).uuid;
  }

  List<TransactionUnit> _units(XmlElement element, String currency) {
    final units = <TransactionUnit>[];
    final wrapper = _child(element, 'units');
    if (wrapper == null) return units;
    for (final unit in _named(wrapper, 'unit')) {
      final type = UnitType.parse(unit.getAttribute('type') ?? '');
      if (type == null) continue;
      final amount = _child(unit, 'amount');
      final forex = _child(unit, 'forex');
      units.add(
        TransactionUnit(
          type: type,
          currency: amount?.getAttribute('currency') ?? currency,
          amount: int.tryParse(amount?.getAttribute('amount') ?? '') ?? 0,
          forexCurrency: forex?.getAttribute('currency'),
          forexAmount: forex == null
              ? null
              : int.tryParse(forex.getAttribute('amount') ?? ''),
          exchangeRate: _text(unit, 'exchangeRate'),
        ),
      );
    }
    return units;
  }

  XmlElement resolve(XmlElement element) {
    var current = element;
    final seen = <XmlElement>[];
    while (true) {
      final ref = current.getAttribute('reference');
      if (ref == null || ref.isEmpty) return current;
      if (seen.any((item) => identical(item, current))) {
        warnings.add('Skipped a cyclic reference.');
        return current;
      }
      seen.add(current);
      if (RegExp(r'^\d+$').hasMatch(ref)) {
        final target = _ids[ref];
        if (target == null) {
          warnings.add('Missing reference id $ref.');
          return current;
        }
        current = target;
        continue;
      }
      current = _xpath(current, ref);
    }
  }

  XmlElement _xpath(XmlElement origin, String ref) {
    var current = origin;
    for (final part in ref.split('/')) {
      if (part.isEmpty || part == '.') continue;
      if (part == '..') {
        final parent = current.parent;
        if (parent is XmlElement) {
          current = parent;
          continue;
        }
        warnings.add('Reference walked above the document: $ref');
        return origin;
      }
      final match = RegExp(
        r'^([A-Za-z_][\w-]*)(?:\[(\d+)\])?$',
      ).firstMatch(part);
      if (match == null) {
        warnings.add('Unrecognized reference segment "$part".');
        return origin;
      }
      final name = match.group(1)!;
      final index = int.parse(match.group(2) ?? '1');
      final kids = current.childElements
          .where((child) => child.name.local == name)
          .toList();
      if (index < 1 || index > kids.length) {
        warnings.add('Could not resolve $ref.');
        return origin;
      }
      current = kids[index - 1];
    }
    return current;
  }

  void _indexIds(XmlElement element) {
    final id = element.getAttribute('id');
    if (id != null && id.isNotEmpty) _ids[id] = element;
    for (final child in element.childElements) {
      _indexIds(child);
    }
  }

  int _scaleQuote(int value) {
    if (value == -1) return value;
    var scaled = value;
    if (_version < 30) scaled *= 100;
    if (_version < 49) scaled *= 10000;
    return scaled;
  }

  int? _scaleQuoteNullable(int? value) =>
      value == null ? null : _scaleQuote(value);

  int _scaleShares(int value) {
    var scaled = value;
    if (_version < 26) scaled *= 10;
    if (_version < 49) scaled *= 100;
    return scaled;
  }

  String _currency(XmlElement element) =>
      _text(element, 'currencyCode') ?? 'EUR';

  XmlElement? _child(XmlElement element, String name) {
    for (final child in element.childElements) {
      if (child.name.local == name) return child;
    }
    return null;
  }

  List<XmlElement> _named(XmlElement element, String name) =>
      element.childElements.where((child) => child.name.local == name).toList();

  String? _text(XmlElement element, String name) {
    final child = _child(element, name);
    if (child == null) return null;
    final resolved = resolve(child);
    final text = resolved.innerText.trim();
    return text.isEmpty ? null : text;
  }

  int? _int(XmlElement element, String name) {
    final text = _text(element, name);
    if (text == null) return null;
    return int.tryParse(text);
  }

  bool _bool(XmlElement element, String name) => _text(element, name) == 'true';

  DateTime? _date(XmlElement element, String name) =>
      _parseDate(_text(element, name));

  DateTime? _parseDate(String? raw) {
    if (raw == null || raw.isEmpty) return null;
    final parsed = DateTime.parse(raw);
    return DateTime.utc(
      parsed.year,
      parsed.month,
      parsed.day,
      parsed.hour,
      parsed.minute,
      parsed.second,
      parsed.millisecond,
      parsed.microsecond,
    );
  }
}
