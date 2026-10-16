import 'model.dart';

/// Writes a Portfolio Performance XML document our importer can read back.
///
/// Values are already at the current money, share, and quote scales, so the
/// file version is at least 49. Objects are linked with numeric id references.
String exportPortfolioXml(Client client) {
  final ids = <Object, String>{};
  var next = 1;
  String idOf(Object object) => ids.putIfAbsent(object, () => '${next++}');
  for (final security in client.securities) {
    idOf(security);
  }
  for (final account in client.accounts) {
    idOf(account);
  }
  for (final portfolio in client.portfolios) {
    idOf(portfolio);
  }

  final buffer = StringBuffer();
  final version = client.version >= 49 ? client.version : 70;
  buffer.writeln('<client>');
  buffer.writeln('  <version>$version</version>');
  buffer.writeln('  <baseCurrency>${_xml(client.baseCurrency)}</baseCurrency>');
  buffer.writeln('  <securities>');
  for (final security in client.securities) {
    _security(buffer, security, idOf);
  }
  buffer.writeln('  </securities>');
  buffer.writeln('  <accounts>');
  for (final account in client.accounts) {
    _account(buffer, client, account, idOf);
  }
  buffer.writeln('  </accounts>');
  buffer.writeln('  <portfolios>');
  for (final portfolio in client.portfolios) {
    _portfolio(buffer, client, portfolio, idOf);
  }
  buffer.writeln('  </portfolios>');
  buffer.writeln('  <watchlists>');
  for (final watchlist in client.watchlists) {
    buffer.writeln('    <watchlist>');
    buffer.writeln('      <name>${_xml(watchlist.name)}</name>');
    buffer.writeln('      <securities>');
    for (final securityId in watchlist.securityIds) {
      final security = client.security(securityId);
      if (security != null)
        buffer.writeln('        <security reference="${idOf(security)}"/>');
    }
    buffer.writeln('      </securities>');
    buffer.writeln('    </watchlist>');
  }
  buffer.writeln('  </watchlists>');
  buffer.writeln('  <taxonomies>');
  for (final taxonomy in client.taxonomies) {
    buffer.writeln('    <taxonomy>');
    buffer.writeln('      <id>${_xml(taxonomy.id)}</id>');
    buffer.writeln('      <name>${_xml(taxonomy.name)}</name>');
    if (taxonomy.source != null)
      buffer.writeln('      <source>${_xml(taxonomy.source!)}</source>');
    _classification(buffer, taxonomy.root, client, idOf, 3);
    buffer.writeln('    </taxonomy>');
  }
  buffer.writeln('  </taxonomies>');
  buffer.writeln('  <plans>');
  for (final plan in client.plans) {
    _plan(buffer, plan, client, idOf);
  }
  buffer.writeln('  </plans>');
  if (client.dashboards.isNotEmpty) {
    buffer.writeln('  <dashboards>');
    for (final dashboard in client.dashboards) {
      _dashboard(buffer, dashboard);
    }
    buffer.writeln('  </dashboards>');
  }
  if (client.properties.isNotEmpty) {
    buffer.writeln('  <properties>');
    for (final entry in client.properties.entries) {
      buffer.writeln(
        '    <entry><string>${_xml(entry.key)}</string><string>${_xml(entry.value)}</string></entry>',
      );
    }
    buffer.writeln('  </properties>');
  }
  buffer.writeln('  <settings>');
  buffer.writeln('    <bookmarks>');
  for (final bookmark in client.bookmarks) {
    buffer.writeln(
      '      <bookmark><label>${_xml(bookmark.label)}</label><pattern>${_xml(bookmark.pattern)}</pattern></bookmark>',
    );
  }
  buffer.writeln('    </bookmarks>');
  if (client.attributeTypes.isNotEmpty) {
    buffer.writeln('    <attributeTypes>');
    for (final type in client.attributeTypes) {
      buffer.writeln('      <attribute-type>');
      buffer.writeln('        <id>${_xml(type.id)}</id>');
      buffer.writeln('        <name>${_xml(type.name)}</name>');
      if (type.columnLabel != null)
        buffer.writeln(
          '        <columnLabel>${_xml(type.columnLabel!)}</columnLabel>',
        );
      if (type.source != null)
        buffer.writeln('        <source>${_xml(type.source!)}</source>');
      buffer.writeln('        <target>${_xml(type.target)}</target>');
      if (type.type != null)
        buffer.writeln('        <type>${_xml(type.type!)}</type>');
      if (type.converterClass != null)
        buffer.writeln(
          '        <converterClass>${_xml(type.converterClass!)}</converterClass>',
        );
      buffer.writeln('      </attribute-type>');
    }
    buffer.writeln('    </attributeTypes>');
  }
  if (client.configurationSets.isNotEmpty) {
    buffer.writeln('    <configurationSets>');
    for (final set in client.configurationSets) {
      buffer.writeln('      <entry>');
      buffer.writeln('        <string>${_xml(set.key)}</string>');
      buffer.writeln('        <config-set><configurations>');
      for (final config in set.configurations) {
        buffer.writeln(
          '          <config><uuid>${_xml(config.uuid)}</uuid><name>${_xml(config.name)}</name><data>${_xml(config.data)}</data></config>',
        );
      }
      buffer.writeln('        </configurations></config-set>');
      buffer.writeln('      </entry>');
    }
    buffer.writeln('    </configurationSets>');
  }
  buffer.writeln('  </settings>');
  buffer.writeln('</client>');
  return buffer.toString();
}

void _security(
  StringBuffer buffer,
  Security security,
  String Function(Object) idOf,
) {
  buffer.writeln('    <security id="${idOf(security)}">');
  buffer.writeln('      <uuid>${_xml(security.uuid)}</uuid>');
  if (security.name != null)
    buffer.writeln('      <name>${_xml(security.name!)}</name>');
  buffer.writeln(
    '      <currencyCode>${_xml(security.currency)}</currencyCode>',
  );
  if (security.isin != null)
    buffer.writeln('      <isin>${_xml(security.isin!)}</isin>');
  if (security.tickerSymbol != null)
    buffer.writeln(
      '      <tickerSymbol>${_xml(security.tickerSymbol!)}</tickerSymbol>',
    );
  if (security.wkn != null)
    buffer.writeln('      <wkn>${_xml(security.wkn!)}</wkn>');
  if (security.note != null)
    buffer.writeln('      <note>${_xml(security.note!)}</note>');
  if (security.feed != null)
    buffer.writeln('      <feed>${_xml(security.feed!)}</feed>');
  if (security.feedUrl != null)
    buffer.writeln('      <feedURL>${_xml(security.feedUrl!)}</feedURL>');
  buffer.writeln('      <prices>');
  for (final price in security.prices) {
    buffer.writeln(
      '        <price t="${_day(price.date)}" v="${price.value}"/>',
    );
  }
  buffer.writeln('      </prices>');
  final latest = security.latest;
  if (latest != null) {
    buffer.writeln(
      '      <latest t="${_day(latest.date)}" v="${latest.value}">',
    );
    if (latest.high != null)
      buffer.writeln('        <high>${latest.high}</high>');
    if (latest.low != null) buffer.writeln('        <low>${latest.low}</low>');
    if (latest.volume != null)
      buffer.writeln('        <volume>${latest.volume}</volume>');
    buffer.writeln('      </latest>');
  }
  _attributes(buffer, security.attributes, 6);
  for (final property in security.properties) {
    buffer.writeln(
      '      <property type="${_xml(property.type)}" name="${_xml(property.name)}">${_xml(property.value)}</property>',
    );
  }
  buffer.writeln('      <isRetired>${security.retired}</isRetired>');
  buffer.writeln('    </security>');
}

void _account(
  StringBuffer buffer,
  Client client,
  Account account,
  String Function(Object) idOf,
) {
  buffer.writeln('    <account id="${idOf(account)}">');
  buffer.writeln('      <uuid>${_xml(account.uuid)}</uuid>');
  buffer.writeln('      <name>${_xml(account.name)}</name>');
  buffer.writeln(
    '      <currencyCode>${_xml(account.currency)}</currencyCode>',
  );
  if (account.note != null)
    buffer.writeln('      <note>${_xml(account.note!)}</note>');
  buffer.writeln('      <isRetired>${account.retired}</isRetired>');
  _attributes(buffer, account.attributes, 6);
  buffer.writeln('      <transactions>');
  for (final tx in account.transactions) {
    buffer.writeln('        <account-transaction>');
    buffer.writeln('          <uuid>${_xml(tx.uuid)}</uuid>');
    buffer.writeln('          <date>${tx.date.toIso8601String()}</date>');
    buffer.writeln(
      '          <currencyCode>${_xml(tx.currency)}</currencyCode>',
    );
    buffer.writeln('          <amount>${tx.amount}</amount>');
    if (tx.shares != 0)
      buffer.writeln('          <shares>${tx.shares}</shares>');
    _securityRef(buffer, client.security(tx.securityId), idOf);
    buffer.writeln('          <type>${tx.type.code}</type>');
    if (tx.note != null)
      buffer.writeln('          <note>${_xml(tx.note!)}</note>');
    if (tx.exDate != null)
      buffer.writeln(
        '          <exDate>${tx.exDate!.toIso8601String()}</exDate>',
      );
    _units(buffer, tx.units);
    buffer.writeln('        </account-transaction>');
  }
  buffer.writeln('      </transactions>');
  buffer.writeln('    </account>');
}

void _portfolio(
  StringBuffer buffer,
  Client client,
  Portfolio portfolio,
  String Function(Object) idOf,
) {
  buffer.writeln('    <portfolio id="${idOf(portfolio)}">');
  buffer.writeln('      <uuid>${_xml(portfolio.uuid)}</uuid>');
  buffer.writeln('      <name>${_xml(portfolio.name)}</name>');
  if (portfolio.note != null)
    buffer.writeln('      <note>${_xml(portfolio.note!)}</note>');
  buffer.writeln('      <isRetired>${portfolio.retired}</isRetired>');
  final reference = client.account(portfolio.referenceAccountId);
  if (reference != null) {
    buffer.writeln('      <referenceAccount reference="${idOf(reference)}"/>');
  }
  _attributes(buffer, portfolio.attributes, 6);
  buffer.writeln('      <transactions>');
  for (final tx in portfolio.transactions) {
    buffer.writeln('        <portfolio-transaction>');
    buffer.writeln('          <uuid>${_xml(tx.uuid)}</uuid>');
    buffer.writeln('          <date>${tx.date.toIso8601String()}</date>');
    buffer.writeln(
      '          <currencyCode>${_xml(tx.currency)}</currencyCode>',
    );
    buffer.writeln('          <amount>${tx.amount}</amount>');
    buffer.writeln('          <shares>${tx.shares}</shares>');
    _securityRef(buffer, client.security(tx.securityId), idOf);
    buffer.writeln('          <type>${tx.type.code}</type>');
    if (tx.note != null)
      buffer.writeln('          <note>${_xml(tx.note!)}</note>');
    _units(buffer, tx.units);
    buffer.writeln('        </portfolio-transaction>');
  }
  buffer.writeln('      </transactions>');
  buffer.writeln('    </portfolio>');
}

void _securityRef(
  StringBuffer buffer,
  Security? security,
  String Function(Object) idOf,
) {
  if (security == null) return;
  buffer.writeln('          <security reference="${idOf(security)}"/>');
}

({String tag, String text}) _typedAttribute(String stored) {
  for (final tag in ['double', 'long', 'boolean', 'date']) {
    final prefix = '$tag:';
    if (stored.startsWith(prefix))
      return (tag: tag, text: stored.substring(prefix.length));
  }
  return (tag: 'string', text: stored);
}

void _attributes(
  StringBuffer buffer,
  Map<String, String> attributes,
  int indent,
) {
  if (attributes.isEmpty) return;
  final pad = ' ' * indent;
  buffer.writeln('$pad<attributes><map>');
  for (final entry in attributes.entries) {
    final typed = _typedAttribute(entry.value);
    buffer.writeln(
      '$pad  <entry><string>${_xml(entry.key)}</string><${typed.tag}>${_xml(typed.text)}</${typed.tag}></entry>',
    );
  }
  buffer.writeln('$pad</map></attributes>');
}

void _units(StringBuffer buffer, List<TransactionUnit> units) {
  if (units.isEmpty) return;
  buffer.writeln('          <units>');
  for (final unit in units) {
    buffer.writeln('            <unit type="${unit.type.code}">');
    buffer.writeln(
      '              <amount currency="${_xml(unit.currency)}" amount="${unit.amount}"/>',
    );
    if (unit.forexCurrency != null && unit.forexAmount != null) {
      buffer.writeln(
        '              <forex currency="${_xml(unit.forexCurrency!)}" amount="${unit.forexAmount}"/>',
      );
    }
    buffer.writeln('            </unit>');
  }
  buffer.writeln('          </units>');
}

void _classification(
  StringBuffer buffer,
  ClassificationNode node,
  Client client,
  String Function(Object) idOf,
  int depth,
) {
  final pad = '  ' * depth;
  final tag = depth == 3 ? 'root' : 'classification';
  buffer.writeln('$pad<$tag>');
  buffer.writeln('$pad  <id>${_xml(node.id)}</id>');
  buffer.writeln('$pad  <name>${_xml(node.name)}</name>');
  if (node.color != null)
    buffer.writeln('$pad  <color>${_xml(node.color!)}</color>');
  buffer.writeln('$pad  <weight>${node.weight}</weight>');
  buffer.writeln('$pad  <rank>${node.rank}</rank>');
  if (node.children.isNotEmpty) {
    buffer.writeln('$pad  <children>');
    for (final child in node.children) {
      _classification(buffer, child, client, idOf, depth + 2);
    }
    buffer.writeln('$pad  </children>');
  }
  if (node.assignments.isNotEmpty) {
    buffer.writeln('$pad  <assignments>');
    for (final assignment in node.assignments) {
      final security = client.security(assignment.investmentVehicleId);
      final account = client.account(assignment.investmentVehicleId);
      buffer.writeln('$pad    <assignment>');
      if (security != null) {
        buffer.writeln(
          '$pad      <investmentVehicle class="security" reference="${idOf(security)}"/>',
        );
      } else if (account != null) {
        buffer.writeln(
          '$pad      <investmentVehicle class="account" reference="${idOf(account)}"/>',
        );
      }
      buffer.writeln('$pad      <weight>${assignment.weight}</weight>');
      buffer.writeln('$pad      <rank>${assignment.rank}</rank>');
      buffer.writeln('$pad    </assignment>');
    }
    buffer.writeln('$pad  </assignments>');
  }
  buffer.writeln('$pad</$tag>');
}

void _plan(
  StringBuffer buffer,
  InvestmentPlan plan,
  Client client,
  String Function(Object) idOf,
) {
  buffer.writeln('    <investment-plan>');
  if (plan.name != null)
    buffer.writeln('      <name>${_xml(plan.name!)}</name>');
  if (plan.note != null)
    buffer.writeln('      <note>${_xml(plan.note!)}</note>');
  final security = client.security(plan.securityId);
  if (security != null)
    buffer.writeln('      <security reference="${idOf(security)}"/>');
  final portfolio = client.portfolio(plan.portfolioId);
  if (portfolio != null)
    buffer.writeln('      <portfolio reference="${idOf(portfolio)}"/>');
  final account = client.account(plan.accountId);
  if (account != null)
    buffer.writeln('      <account reference="${idOf(account)}"/>');
  buffer.writeln('      <autoGenerate>${plan.autoGenerate}</autoGenerate>');
  if (plan.start != null)
    buffer.writeln('      <start>${plan.start!.toIso8601String()}</start>');
  buffer.writeln('      <interval>${plan.interval}</interval>');
  buffer.writeln('      <amount>${plan.amount}</amount>');
  buffer.writeln('      <fees>${plan.fees}</fees>');
  buffer.writeln('      <taxes>${plan.taxes}</taxes>');
  if (plan.type != null)
    buffer.writeln('      <type>${_xml(plan.type!)}</type>');
  buffer.writeln('    </investment-plan>');
}

void _dashboard(StringBuffer buffer, Dashboard dashboard) {
  buffer.writeln('    <dashboard name="${_xml(dashboard.name)}">');
  if (dashboard.configuration.isNotEmpty) {
    buffer.writeln('      <configuration>');
    for (final entry in dashboard.configuration.entries) {
      buffer.writeln(
        '        <entry><string>${_xml(entry.key)}</string><string>${_xml(entry.value)}</string></entry>',
      );
    }
    buffer.writeln('      </configuration>');
  }
  buffer.writeln('      <columns>');
  for (final column in dashboard.columns) {
    buffer.writeln(
      '        <column><weight>${column.weight}</weight><widgets>',
    );
    for (final widget in column.widgets) {
      buffer.writeln(
        '          <widget type="${_xml(widget.type)}"><label>${_xml(widget.label)}</label>',
      );
      if (widget.configuration.isNotEmpty) {
        buffer.write('            <configuration>');
        for (final entry in widget.configuration.entries) {
          buffer.write(
            '<entry><string>${_xml(entry.key)}</string><string>${_xml(entry.value)}</string></entry>',
          );
        }
        buffer.writeln('</configuration>');
      } else {
        buffer.writeln('            <configuration/>');
      }
      buffer.writeln('          </widget>');
    }
    buffer.writeln('        </widgets></column>');
  }
  buffer.writeln('      </columns>');
  buffer.writeln('    </dashboard>');
}

String _day(DateTime date) =>
    '${date.year.toString().padLeft(4, '0')}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}';

String _xml(String value) => value
    .replaceAll('&', '&amp;')
    .replaceAll('<', '&lt;')
    .replaceAll('>', '&gt;')
    .replaceAll('"', '&quot;');
