import 'dart:io';

import 'package:archive/archive.dart';
import 'package:folio_core/folio_core.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('market value uses half-up rounding at the money scale', () {
    final shares = 10 * shareFactor;
    final quote = parseScaled('77.48', quoteScale);
    expect(marketValueCents(shares, quote), 77480);
  });

  test('irr is 10 percent when 1000 grows to 1100 in 365 days', () {
    final rate = irr(
      [DateTime.utc(2019, 1, 1), DateTime.utc(2020, 1, 1)],
      [-1000, 1100],
    );
    expect(rate, isNotNull);
    expect(rate!, closeTo(0.10, 1e-4));
  });

  test('irr is about zero when the ending value equals the contribution', () {
    final rate = irr(
      [DateTime.utc(2019, 1, 1), DateTime.utc(2020, 1, 1)],
      [-1000, 1000],
    );
    expect(rate, isNotNull);
    expect(rate!, closeTo(0, 1e-4));
  });

  test('ttwror links a price move and ignores the purchase as an external flow', () {
    final security = Security(uuid: 'sec', name: 'Widget', currency: 'EUR');
    security.prices.add(Price(date: DateTime.utc(2020, 1, 1), value: 100 * quoteFactor));
    security.prices.add(Price(date: DateTime.utc(2020, 1, 2), value: 110 * quoteFactor));
    final account = Account(uuid: 'acc', name: 'Cash', currency: 'EUR');
    account.transactions.add(AccountTransaction(
      uuid: 'dep',
      date: DateTime.utc(2020, 1, 1),
      currency: 'EUR',
      amount: 10000,
      type: AccountTransactionType.deposit,
    ));
    account.transactions.add(AccountTransaction(
      uuid: 'buy-cash',
      date: DateTime.utc(2020, 1, 1),
      currency: 'EUR',
      amount: 10000,
      type: AccountTransactionType.buy,
      securityId: 'sec',
    ));
    final portfolio = Portfolio(uuid: 'pf', name: 'Depot', referenceAccountId: 'acc');
    portfolio.transactions.add(PortfolioTransaction(
      uuid: 'buy',
      date: DateTime.utc(2020, 1, 1),
      currency: 'EUR',
      amount: 10000,
      shares: shareFactor,
      type: PortfolioTransactionType.buy,
      securityId: 'sec',
    ));
    final client = Client(
      baseCurrency: 'EUR',
      securities: [security],
      accounts: [account],
      portfolios: [portfolio],
    );

    final series = ttwror(client, currency: 'EUR');
    expect(series.ttwror, closeTo(0.10, 1e-9));
    expect(series.points.last.value, 11000);
  });

  test('moving average cost reduces in proportion to shares sold', () {
    final client = _book(
      buys: [
        (shares: 10 * shareFactor, amount: 100000),
        (shares: 10 * shareFactor, amount: 200000),
      ],
      sells: [(shares: 10 * shareFactor, amount: 180000)],
      quote: 200 * quoteFactor,
    );
    final holding = holdingsOf(client).single;
    expect(holding.shares, 10 * shareFactor);
    expect(holding.costBasis, 150000);
    expect(holding.marketValue, 200000);
    expect(holding.unrealizedGain, 50000);
  });

  test('dividends report net cash and gross value before tax', () {
    final account = Account(uuid: 'a', name: 'Cash', currency: 'EUR');
    account.transactions.add(AccountTransaction(
      uuid: 'd',
      date: DateTime.utc(2019, 5, 27),
      currency: 'EUR',
      amount: 1007,
      shares: 70 * shareFactor,
      type: AccountTransactionType.dividends,
      securityId: 'sec',
      exDate: DateTime.utc(2019, 5, 23),
      units: [TransactionUnit(type: UnitType.tax, currency: 'EUR', amount: 393)],
    ));
    final client = Client(accounts: [account], securities: [Security(uuid: 'sec', name: 'CBK', currency: 'EUR')]);
    final total = dividendTotals(client).single;
    expect(total.net, 1007);
    expect(total.gross, 1400);
    expect(total.tax, 393);
  });

  test('xml id references share one latest price', () {
    final result = _import('client_with_id_references.xml');
    expect(result.client.securities, hasLength(2));
    expect(result.client.securities[0].latest!.value, 10);
    expect(result.client.securities[1].latest!.value, 10);
  });

  test('xml xpath references share one latest price', () {
    final result = _import('client_with_relative_references.xml');
    expect(result.client.securities[1].latest!.value, result.client.securities[0].latest!.value);
  });

  test('version 25 quotes and shares are upgraded to the current scale', () {
    const xml = '''
<client>
  <version>25</version>
  <securities>
    <security>
      <name>Example</name>
      <prices><price t="2014-01-01" v="7748"/></prices>
    </security>
  </securities>
  <accounts><account><name>Cash</name><currencyCode>EUR</currencyCode><transactions/></account></accounts>
  <portfolios>
    <portfolio>
      <name>Depot</name>
      <transactions>
        <portfolio-transaction>
          <date>2014-01-02</date>
          <amount>100</amount>
          <shares>100000</shares>
          <type>BUY</type>
          <security reference="../../../../../securities/security"/>
        </portfolio-transaction>
      </transactions>
    </portfolio>
  </portfolios>
</client>
''';
    final client = importPortfolioBytes(xml.codeUnits).client;
    expect(client.securities.single.currency, 'EUR');
    expect(client.securities.single.prices.single.value, 7748000000);
    expect(client.portfolios.single.transactions.single.shares, shareFactor);
  });

  test('a shared quote is scaled only once', () {
    const xml = '''
<client id="1">
  <version>25</version>
  <securities>
    <security id="2">
      <name>One</name>
      <prices/>
      <latest id="3" t="2014-01-01" v="100"><high>-1</high><low>-1</low><volume>0</volume></latest>
    </security>
    <security id="4">
      <name>Two</name>
      <prices/>
      <latest reference="3"/>
    </security>
  </securities>
  <accounts/>
  <portfolios/>
</client>
''';
    final client = importPortfolioBytes(xml.codeUnits).client;
    expect(client.securities[0].latest!.value, 100000000);
    expect(client.securities[1].latest!.value, 100000000);
    expect(client.securities[0].latest!.high, -1);
  });

  test('account performance sample keeps the cash balance and upgraded BASF quote', () {
    final client = _import('account_performance_tax_refund.xml').client;
    expect(client.securities.single.name, 'Basf SE');
    expect(client.securities.single.prices.first.value, 7748000000);
    expect(accountBalance(client.accounts.single), 990000);
    expect(client.portfolios.single.referenceAccountId, client.accounts.single.uuid);
  });

  test('performance snapshot resolves cross-entry references', () {
    final client = _import('client_performance_snapshot.xml').client;
    expect(client.baseCurrency, 'EUR');
    expect(client.accounts.map((a) => a.name), ['Cash Account 1', 'Cach Account 2']);
    expect(accountBalance(client.accounts[0]), 101265);
    expect(client.portfolios.map((p) => p.name), ['Securities Account 1', 'Securities Account 2']);

    final basf = client.securities.firstWhere((s) => s.name!.contains('BASF'));
    final apple = client.securities.firstWhere((s) => s.name!.contains('APPLE'));
    final byId = {for (final holding in holdingsOf(client)) holding.security.uuid: holding};
    expect(byId[basf.uuid]!.shares, 14 * shareFactor);
    expect(byId[apple.uuid]!.shares, 3 * shareFactor);

    final buys = activityOf(client).where((row) => row.title == 'Buy');
    expect(buys, hasLength(3));
    final dividend = dividendTotals(client).single;
    expect(dividend.currency, 'EUR');
    expect(dividend.net, 1020);
  });

  test('classification file keeps taxonomy assignments and 4-decimal quotes', () {
    final client = _import('classification_test_case.xml').client;
    final adidas = client.securities.firstWhere((s) => s.name == 'Adidas AG');
    expect(adidas.prices.first.value, 4966000000);
    final taxonomy = client.taxonomies.firstWhere((t) => t.name == 'case_1');
    final assigned = _assignments(taxonomy.root);
    expect(assigned.any((a) => a.investmentVehicleId == adidas.uuid && a.weight == 10000), isTrue);
    expect(client.taxonomies, hasLength(12));
  });

  test('client 69 xml and protobuf describe the same dividend', () {
    final xml = _import('client69.xml').client;
    final binary = _import('client69.binary.portfolio').client;
    expect(binary.version, xml.version);
    expect(binary.baseCurrency, 'EUR');
    expect(binary.securities.single.name, xml.securities.single.name);
    expect(binary.securities.single.isin, 'DE000CBK1001');
    expect(binary.accounts.single.name, 'dividendExdate');
    expect(binary.portfolios.single.referenceAccountId, binary.accounts.single.uuid);

    final fromXml = xml.accounts.single.transactions.single;
    final fromBinary = binary.accounts.single.transactions.single;
    expect(fromBinary.type, AccountTransactionType.dividends);
    expect(fromBinary.amount, fromXml.amount);
    expect(fromBinary.shares, 70 * shareFactor);
    expect(fromBinary.unitSum(UnitType.tax), 393);
    expect(fromBinary.grossAmount, 1400);
    expect(fromBinary.note, fromXml.note);
    expect(dateOnly(fromBinary.exDate!), DateTime.utc(2019, 5, 23));
    expect(dateOnly(fromBinary.date), DateTime.utc(2019, 5, 27));
  });

  test('zipped xml and encrypted files are detected', () {
    const xml = '<client><version>70</version><baseCurrency>EUR</baseCurrency><securities/><accounts/><portfolios/></client>';
    final archive = Archive()..addFile(ArchiveFile('data.xml', xml.length, xml.codeUnits));
    final zipped = ZipEncoder().encode(archive);
    final imported = importPortfolioBytes(zipped);
    expect(imported.kind, PortfolioFileKind.xmlZip);
    expect(imported.client.baseCurrency, 'EUR');

    expect(
      () => importPortfolioBytes('PORTFOLIO'.codeUnits),
      throwsA(isA<PortfolioFormatException>()),
    );
  });

  test('json round trip keeps a trade', () {
    final client = Client(baseCurrency: 'USD', securities: [
      Security(uuid: 's', name: 'Fund', currency: 'USD', prices: [Price(date: DateTime.utc(2024, 1, 1), value: 5 * quoteFactor)]),
    ]);
    addAccount(client, name: 'Broker', currency: 'USD');
    addPortfolio(client, name: 'Taxable', referenceAccountId: client.accounts.single.uuid);
    addTrade(
      client,
      portfolio: client.portfolios.single,
      account: client.accounts.single,
      security: client.securities.single,
      type: PortfolioTransactionType.buy,
      date: DateTime.utc(2024, 1, 2),
      shares: parseScaled('2.5', shareScale),
      amount: 125000,
      fees: 100,
    );
    final restored = Client.fromJson(client.toJson());
    expect(restored.accounts.single.transactions.single.amount, 125000);
    expect(restored.portfolios.single.transactions.single.shares, parseScaled('2.5', shareScale));
    expect(holdingsOf(restored).single.shares, parseScaled('2.5', shareScale));
  });

  test('a sale cannot exceed shares held in that portfolio', () {
    final client = _book(buys: [(shares: shareFactor, amount: 10000)], sells: [], quote: quoteFactor);
    expect(
      () => addTrade(
        client,
        portfolio: client.portfolios.single,
        account: client.accounts.single,
        security: client.securities.single,
        type: PortfolioTransactionType.sell,
        date: DateTime.utc(2024, 2, 1),
        shares: 2 * shareFactor,
        amount: 10000,
      ),
      throwsA(isA<LedgerException>()),
    );
  });
}

ImportResult _import(String name) {
  final bytes = File('assets/samples/$name').readAsBytesSync();
  return importPortfolioBytes(bytes, name: name);
}

List<Assignment> _assignments(ClassificationNode node) {
  return [...node.assignments, for (final child in node.children) ..._assignments(child)];
}

Client _book({
  required List<({int shares, int amount})> buys,
  required List<({int shares, int amount})> sells,
  required int quote,
}) {
  final security = Security(uuid: 'sec', name: 'Fund', currency: 'EUR');
  security.prices.add(Price(date: DateTime.utc(2024, 6, 1), value: quote));
  final account = Account(uuid: 'acc', name: 'Cash', currency: 'EUR');
  final portfolio = Portfolio(uuid: 'pf', name: 'Depot');
  var day = 1;
  for (final buy in buys) {
    portfolio.transactions.add(PortfolioTransaction(
      uuid: 'b$day',
      date: DateTime.utc(2024, 1, day),
      currency: 'EUR',
      amount: buy.amount,
      shares: buy.shares,
      type: PortfolioTransactionType.buy,
      securityId: 'sec',
    ));
    day++;
  }
  for (final sell in sells) {
    portfolio.transactions.add(PortfolioTransaction(
      uuid: 's$day',
      date: DateTime.utc(2024, 1, day),
      currency: 'EUR',
      amount: sell.amount,
      shares: sell.shares,
      type: PortfolioTransactionType.sell,
      securityId: 'sec',
    ));
    day++;
  }
  return Client(securities: [security], accounts: [account], portfolios: [portfolio]);
}
