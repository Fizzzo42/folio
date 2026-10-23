import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:folio_core/folio_core.dart';
import 'package:flutter_test/flutter_test.dart';

String _fixtureText(String path) {
  final bytes = File(path).readAsBytesSync();
  try {
    return utf8.decode(bytes);
  } on FormatException {
    return latin1.decode(bytes);
  }
}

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

  test(
    'ttwror links a price move and ignores the purchase as an external flow',
    () {
      final security = Security(uuid: 'sec', name: 'Widget', currency: 'EUR');
      security.prices.add(
        Price(date: DateTime.utc(2020, 1, 1), value: 100 * quoteFactor),
      );
      security.prices.add(
        Price(date: DateTime.utc(2020, 1, 2), value: 110 * quoteFactor),
      );
      final account = Account(uuid: 'acc', name: 'Cash', currency: 'EUR');
      account.transactions.add(
        AccountTransaction(
          uuid: 'dep',
          date: DateTime.utc(2020, 1, 1),
          currency: 'EUR',
          amount: 10000,
          type: AccountTransactionType.deposit,
        ),
      );
      account.transactions.add(
        AccountTransaction(
          uuid: 'buy-cash',
          date: DateTime.utc(2020, 1, 1),
          currency: 'EUR',
          amount: 10000,
          type: AccountTransactionType.buy,
          securityId: 'sec',
        ),
      );
      final portfolio = Portfolio(
        uuid: 'pf',
        name: 'Depot',
        referenceAccountId: 'acc',
      );
      portfolio.transactions.add(
        PortfolioTransaction(
          uuid: 'buy',
          date: DateTime.utc(2020, 1, 1),
          currency: 'EUR',
          amount: 10000,
          shares: shareFactor,
          type: PortfolioTransactionType.buy,
          securityId: 'sec',
        ),
      );
      final client = Client(
        baseCurrency: 'EUR',
        securities: [security],
        accounts: [account],
        portfolios: [portfolio],
      );

      final series = ttwror(client, currency: 'EUR');
      expect(series.ttwror, closeTo(0.10, 1e-9));
      expect(series.points.last.value, 11000);
    },
  );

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
    account.transactions.add(
      AccountTransaction(
        uuid: 'd',
        date: DateTime.utc(2019, 5, 27),
        currency: 'EUR',
        amount: 1007,
        shares: 70 * shareFactor,
        type: AccountTransactionType.dividends,
        securityId: 'sec',
        exDate: DateTime.utc(2019, 5, 23),
        units: [
          TransactionUnit(type: UnitType.tax, currency: 'EUR', amount: 393),
        ],
      ),
    );
    final client = Client(
      accounts: [account],
      securities: [Security(uuid: 'sec', name: 'CBK', currency: 'EUR')],
    );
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
    expect(
      result.client.securities[1].latest!.value,
      result.client.securities[0].latest!.value,
    );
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

  test(
    'account performance sample keeps the cash balance and upgraded BASF quote',
    () {
      final client = _import('account_performance_tax_refund.xml').client;
      expect(client.securities.single.name, 'Basf SE');
      expect(client.securities.single.prices.first.value, 7748000000);
      expect(accountBalance(client.accounts.single), 990000);
      expect(
        client.portfolios.single.referenceAccountId,
        client.accounts.single.uuid,
      );
    },
  );

  test('performance snapshot resolves cross-entry references', () {
    final client = _import('client_performance_snapshot.xml').client;
    expect(client.baseCurrency, 'EUR');
    expect(client.accounts.map((a) => a.name), [
      'Cash Account 1',
      'Cach Account 2',
    ]);
    expect(accountBalance(client.accounts[0]), 101265);
    expect(client.portfolios.map((p) => p.name), [
      'Securities Account 1',
      'Securities Account 2',
    ]);

    final basf = client.securities.firstWhere((s) => s.name!.contains('BASF'));
    final apple = client.securities.firstWhere(
      (s) => s.name!.contains('APPLE'),
    );
    final byId = {
      for (final holding in holdingsOf(client)) holding.security.uuid: holding,
    };
    expect(byId[basf.uuid]!.shares, 14 * shareFactor);
    expect(byId[apple.uuid]!.shares, 3 * shareFactor);

    final buys = activityOf(client).where((row) => row.title == 'Buy');
    expect(buys, hasLength(3));
    final dividend = dividendTotals(client).single;
    expect(dividend.currency, 'EUR');
    expect(dividend.net, 1020);
  });

  test(
    'classification file keeps taxonomy assignments and 4-decimal quotes',
    () {
      final client = _import('classification_test_case.xml').client;
      final adidas = client.securities.firstWhere((s) => s.name == 'Adidas AG');
      expect(adidas.prices.first.value, 4966000000);
      final taxonomy = client.taxonomies.firstWhere((t) => t.name == 'case_1');
      final assigned = _assignments(taxonomy.root);
      expect(
        assigned.any(
          (a) => a.investmentVehicleId == adidas.uuid && a.weight == 10000,
        ),
        isTrue,
      );
      expect(client.taxonomies, hasLength(12));
    },
  );

  test('client 69 xml and protobuf describe the same dividend', () {
    final xml = _import('client69.xml').client;
    final binary = _import('client69.binary.portfolio').client;
    expect(binary.version, xml.version);
    expect(binary.baseCurrency, 'EUR');
    expect(binary.securities.single.name, xml.securities.single.name);
    expect(binary.securities.single.isin, 'DE000CBK1001');
    expect(binary.accounts.single.name, 'dividendExdate');
    expect(
      binary.portfolios.single.referenceAccountId,
      binary.accounts.single.uuid,
    );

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
    const xml =
        '<client><version>70</version><baseCurrency>EUR</baseCurrency><securities/><accounts/><portfolios/></client>';
    final archive = Archive()
      ..addFile(ArchiveFile('data.xml', xml.length, xml.codeUnits));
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
    final client = Client(
      baseCurrency: 'USD',
      securities: [
        Security(
          uuid: 's',
          name: 'Fund',
          currency: 'USD',
          prices: [
            Price(date: DateTime.utc(2024, 1, 1), value: 5 * quoteFactor),
          ],
        ),
      ],
    );
    addAccount(client, name: 'Broker', currency: 'USD');
    addPortfolio(
      client,
      name: 'Taxable',
      referenceAccountId: client.accounts.single.uuid,
    );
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
    expect(
      restored.portfolios.single.transactions.single.shares,
      parseScaled('2.5', shareScale),
    );
    expect(holdingsOf(restored).single.shares, parseScaled('2.5', shareScale));
  });

  test('a sale cannot exceed shares held in that portfolio', () {
    final client = _book(
      buys: [(shares: shareFactor, amount: 10000)],
      sells: [],
      quote: quoteFactor,
    );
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

  test('ECB rates convert through the euro and carry the previous day', () {
    final rates = ExchangeRates.parseCsv(
      'date,USD,GBP\n2023-05-24,1.0785,0.86993\n2023-05-26,1.0800,0.87000\n',
    );
    expect(
      rates.perEuro('USD', DateTime.utc(2023, 5, 24)),
      parseScaled('1.0785', quoteScale),
    );
    expect(
      rates.perEuro('USD', DateTime.utc(2023, 5, 25)),
      parseScaled('1.0785', quoteScale),
    );
    expect(rates.convert(10000, 'USD', 'EUR', DateTime.utc(2023, 5, 24)), 9272);
    final half = ExchangeRates.parseCsv(
      'date,USD\n2024-01-02,1.28\n2024-01-03,1.5\n',
    );
    // 10,000 cents / 1.28 is 7,812.5. The inverse is taken at 10 dp, then
    // half-down, so the cent is 7,812.
    expect(half.convert(10000, 'USD', 'EUR', DateTime.utc(2024, 1, 2)), 7812);
    // 1 cent times 1.5 is 1.5, and half-down keeps 1.
    expect(half.convert(1, 'EUR', 'USD', DateTime.utc(2024, 1, 3)), 1);
    expect(
      rates.convert(10000, 'EUR', 'EUR', DateTime.utc(2023, 5, 24)),
      10000,
    );

    final bundled = ExchangeRates.parseCsv(
      File('assets/ecb/eurofxref.csv').readAsStringSync(),
    );
    expect(
      bundled.perEuro('USD', DateTime.utc(2023, 5, 24)),
      parseScaled('1.0785', quoteScale),
    );
    expect(
      bundled.perEuro('GBP', DateTime.utc(2015, 1, 2)),
      parseScaled('0.78', quoteScale),
    );
  });

  test('a foreign deposit is valued in the base currency', () {
    final rates = ExchangeRates.parseCsv('date,USD\n2024-01-01,2\n');
    final client = Client(baseCurrency: 'EUR');
    final account = addAccount(client, name: 'Dollar', currency: 'USD');
    addCashTransaction(
      client,
      account: account,
      type: AccountTransactionType.deposit,
      date: DateTime.utc(2024, 1, 2),
      amount: 10000,
    );
    final series = ttwrorConverted(client, rates, currency: 'EUR');
    expect(series.points.last.value, 5000);
    expect(series.ttwror, closeTo(0, 1e-9));
    expect(series.warnings, isEmpty);
    expect(
      portfolioTotal(
        client,
        rates,
        currency: 'EUR',
        asOf: DateTime.utc(2024, 1, 2),
      ),
      5000,
    );
  });

  test(
    'volatility, drawdown duration, and absolute change use the daily series',
    () {
      final series = PerformanceSeries(
        currency: 'EUR',
        warnings: const [],
        points: [
          PerformancePoint(
            date: DateTime.utc(2024, 1, 1),
            value: 10000,
            delta: 0,
            accumulated: 0,
            inbound: 0,
            outbound: 0,
          ),
          PerformancePoint(
            date: DateTime.utc(2024, 1, 2),
            value: 11000,
            delta: 0.1,
            accumulated: 0.1,
            inbound: 0,
            outbound: 0,
          ),
          PerformancePoint(
            date: DateTime.utc(2024, 1, 3),
            value: 9900,
            delta: -0.1,
            accumulated: -0.01,
            inbound: 0,
            outbound: 0,
          ),
        ],
      );
      expect(series.absoluteChange, -100);
      expect(series.investedCapital, 10000);
      expect(series.capitalDelta, -100);
      expect(series.delta, -0.1);
      expect(series.maxDrawdownDuration, 1);
      expect(series.volatility, isNotNull);
      expect(series.semiVolatility, isNotNull);
      expect(series.volatility!, greaterThan(0));
    },
  );

  test('fifo and moving average realize different gains on a partial sale', () {
    final client = _book(
      buys: [
        (shares: 10 * shareFactor, amount: 10000),
        (shares: 10 * shareFactor, amount: 30000),
      ],
      sells: [(shares: 15 * shareFactor, amount: 40000)],
      quote: 2 * quoteFactor,
    );
    final report = gainReport(client);
    expect(report.fifo.single.cost, 25000);
    expect(report.fifo.single.gain, 15000);
    expect(report.average.single.cost, 30000);
    expect(report.average.single.gain, 10000);
    expect(report.total(report.fifo, 'EUR'), 15000);
    expect(report.fifo.single.tax, 0);
  });

  test(
    'fifo keeps sale tax on the closed lot and converts a foreign trade',
    () {
      final security = Security(uuid: 'sec', name: 'Fund', currency: 'EUR');
      final portfolio = Portfolio(uuid: 'pf', name: 'Depot');
      portfolio.transactions.add(
        PortfolioTransaction(
          uuid: 'buy',
          date: DateTime.utc(2024, 1, 2),
          currency: 'USD',
          amount: 12000,
          shares: 10 * shareFactor,
          type: PortfolioTransactionType.buy,
          securityId: 'sec',
          units: [
            TransactionUnit(
              type: UnitType.grossValue,
              currency: 'USD',
              amount: 12000,
              forexCurrency: 'EUR',
              forexAmount: 10000,
            ),
          ],
        ),
      );
      portfolio.transactions.add(
        PortfolioTransaction(
          uuid: 'sell',
          date: DateTime.utc(2024, 6, 1),
          currency: 'EUR',
          amount: 15000,
          shares: 10 * shareFactor,
          type: PortfolioTransactionType.sell,
          securityId: 'sec',
          units: [
            TransactionUnit(type: UnitType.tax, currency: 'EUR', amount: 300),
            TransactionUnit(type: UnitType.fee, currency: 'EUR', amount: 50),
          ],
        ),
      );
      final client = Client(securities: [security], portfolios: [portfolio]);
      final row = gainReport(client).fifo.single;
      expect(row.cost, 10000);
      expect(row.proceeds, 15000);
      expect(row.gain, 5000);
      expect(row.tax, 300);
      expect(row.fee, 50);

      final typed = AttributeType(
        id: 'ter',
        name: 'TER',
        target: 'Security',
        converterClass:
            r'name.abuchen.portfolio.model.AttributeType$PercentConverter',
      );
      expect(formatAttributeValue(typed, 'double:0.0125'), '1.25%');
      expect(formatAttributeValue(typed, '19%'), '19.00%');
      final amount = AttributeType(
        id: 'aum',
        name: 'AUM',
        target: 'Security',
        converterClass:
            r'name.abuchen.portfolio.model.AttributeType$AmountPlainConverter',
      );
      expect(formatAttributeValue(amount, 'long:150000'), '1500');
      final window = reportingWindow('L1Y0', DateTime.utc(2015, 1, 14));
      expect(window!.start, DateTime.utc(2014, 1, 14));
      expect(window.end, DateTime.utc(2015, 1, 14));
      final trading = reportingWindow('T1', DateTime.utc(2015, 1, 12));
      expect(trading!.start, DateTime.utc(2015, 1, 9));
      final previousYear = reportingWindow('Z', DateTime.utc(2023, 5, 25));
      expect(previousYear!.start, DateTime.utc(2021, 12, 31));
      expect(previousYear.end, DateTime.utc(2022, 12, 31));
      final yearToDate = reportingWindow('X', DateTime.utc(2023, 5, 25));
      expect(yearToDate!.start, DateTime.utc(2022, 12, 31));
      expect(yearToDate.end, DateTime.utc(2023, 5, 25));
      final fromTo = reportingWindow(
        'F2014-01-31_2014-07-31',
        DateTime.utc(2023, 5, 25),
      );
      expect(fromTo!.start, DateTime.utc(2014, 1, 31));
      expect(fromTo.end, DateTime.utc(2014, 7, 31));
    },
  );

  test('quote files from Yahoo and Stooq become price points', () {
    final stamp = DateTime.utc(2024, 1, 2).millisecondsSinceEpoch ~/ 1000;
    final yahoo = parseYahooChart(
      '{"chart":{"result":[{"timestamp":[$stamp],"indicators":{"quote":[{"close":[46.425]}]}}]}}',
    );
    expect(yahoo.single.value, parseScaled('46.425', quoteScale));
    final stooq = parseStooqCsv(
      'Date,Open,High,Low,Close,Volume\n2024-01-02,1,2,1,46.425,10\n',
    );
    expect(stooq.single.value, parseScaled('46.425', quoteScale));
    final finnhub = parseFinnhubCandles('{"s":"ok","c":[46.425],"t":[$stamp]}');
    expect(finnhub.single.value, parseScaled('46.425', quoteScale));
    final alpha = parseAlphaVantageDaily(
      '{"Time Series (Daily)":{"2024-01-02":{"4. close":"46.425"}}}',
    );
    expect(alpha.single.date, DateTime.utc(2024, 1, 2));
    expect(alpha.single.value, parseScaled('46.425', quoteScale));
    final gecko = parseCoinGeckoChart('{"prices":[[${stamp * 1000},46.425]]}');
    expect(gecko.single.value, parseScaled('46.425', quoteScale));
    final kraken = parseKrakenOhlc(
      '{"error":[],"result":{"XXBTZEUR":[[$stamp,"1","2","1","46.425","1","3",1]],"last":$stamp}}',
    );
    expect(kraken.single.date, DateTime.utc(2024, 1, 2));
    expect(kraken.single.value, parseScaled('46.425', quoteScale));
    expect(parseKrakenOhlc('{"error":["EGeneral"],"result":{}}'), isEmpty);
    final binance = parseBinanceKlines(
      '[[${stamp * 1000},"1","2","1","46.425","10"]]',
    );
    expect(binance.single.value, parseScaled('46.425', quoteScale));
    final eurostat = parseEurostatHicp(
      '{"value":{"0":100.67,"1":100.79},"dimension":{"time":{"category":{"index":{"2025-12":0,"2026-01":1}}}}}',
    );
    expect(eurostat, hasLength(2));
    expect(eurostat.first.date, DateTime.utc(2025, 12, 1));
    expect(eurostat.first.value, parseScaled('100.67', quoteScale));
    expect(eurostat.last.date, DateTime.utc(2026, 1, 1));
    expect(eurostat.last.value, parseScaled('100.79', quoteScale));
    expect(parseEurostatHicp('{"value":{"0":100.67}}'), isEmpty);
    final twelve = parseTwelveDataSeries(
      '{"values":[{"datetime":"2024-01-02","close":"46.425"}]}',
    );
    expect(twelve.single.value, parseScaled('46.425', quoteScale));
    expect(parseTwelveDataSeries('{"status":"error","code":401}'), isEmpty);
    final quandl = parseQuandlDataset(
      '{"dataset_data":{"column_names":["Date","Open","High","Low","Close","Traded Volume"],"data":[["2024-01-02",1,2,1,46.425,10],["2024-01-03",1,2,1,0,1]]}}',
    );
    expect(quandl, hasLength(1));
    expect(quandl.single.date, DateTime.utc(2024, 1, 2));
    expect(quandl.single.value, parseScaled('46.425', quoteScale));
    expect(quandl.single.high, parseScaled('2', quoteScale));
    final settled = parseQuandlDataset(
      '{"dataset_data":{"column_names":["Date","Settle"],"data":[["2024-01-04",12.5]]}}',
      closeColumn: 'Settle',
    );
    expect(settled.single.value, parseScaled('12.5', quoteScale));
    expect(
      parseQuandlDataset(
        '{"dataset_data":{"column_names":["Date","Open"],"data":[["2024-01-02",1]]}}',
      ),
      isEmpty,
    );
    final leeway = parseLeewayQuotes(
      '[{"date":"2024-01-02","open":1,"high":47,"low":46,"close":46.425,"adjusted_close":40,"volume":10}]',
    );
    expect(leeway.single.date, DateTime.utc(2024, 1, 2));
    expect(leeway.single.value, parseScaled('46.425', quoteScale));
    expect(leeway.single.high, parseScaled('47', quoteScale));
    expect(parseLeewayQuotes('{"msg":"No quotes found for FOO.XETRA"}'), isEmpty);
    final eod = parseEodHistorical(
      '[{"date":"2024-01-02","close":46.425,"high":47,"low":46,"volume":10}]',
    );
    expect(eod.single.date, DateTime.utc(2024, 1, 2));
    expect(eod.single.high, parseScaled('47', quoteScale));
    final html = parseHtmlPriceTable(
      '<table><tr><th>Datum</th><th>Schluss</th></tr><tr><td>02.01.2024</td><td>46,425</td></tr></table>',
    );
    expect(html.single.date, DateTime.utc(2024, 1, 2));
    expect(html.single.value, parseScaled('46.425', quoteScale));
    final historical = parseHtmlPriceTable(
      File(
        'assets/samples/quotes/HTMLTableQuoteFeedHistoricalSample.html',
      ).readAsStringSync(),
    );
    expect(historical, hasLength(3));
    expect(historical.first.date, DateTime.utc(2020, 12, 3));
    expect(historical.first.value, parseScaled('675', quoteScale));
    expect(historical.first.high, parseScaled('675', quoteScale));
    expect(historical.first.low, parseScaled('665.89', quoteScale));
    expect(historical[1].value, parseScaled('675.37', quoteScale));
    expect(historical[1].low, parseScaled('667.46', quoteScale));
    expect(historical.last.date, DateTime.utc(2020, 12, 7));
    expect(historical.last.value, parseScaled('677.13', quoteScale));
    expect(historical.last.high, parseScaled('680.31', quoteScale));
    expect(historical.last.low, parseScaled('677.13', quoteScale));
    final priced = parseHtmlPriceTable(
      File(
        'assets/samples/quotes/HTMLTableQuoteFeedHistoricalSample2.html',
      ).readAsStringSync(),
    );
    expect(priced, hasLength(2));
    expect(priced.last.date, DateTime.utc(2022, 8, 24));
    expect(priced.last.value, parseScaled('1.55', quoteScale));
    expect(priced.last.high, parseScaled('1.78', quoteScale));
    expect(priced.last.low, parseScaled('1.54', quoteScale));
    final times = parseHtmlPriceTable(
      File(
        'assets/samples/quotes/HTMLTableQuoteFeedNonHistoricalSample.html',
      ).readAsStringSync(),
    );
    expect(times.single.value, parseScaled('671.4', quoteScale));
    final hun = parseHtmlPriceTable(
      '<table><tbody><tr class="header"><td>Date</td><td>Unit price</td><td>Net asset value</td></tr>'
      '<tr><td>2021.12.28.</td><td>2.307738</td><td>5,100,101,762</td></tr></tbody></table>',
    );
    expect(hun.single.date, DateTime.utc(2021, 12, 28));
    expect(hun.single.value, parseScaled('2.307738', quoteScale));
    expect(
      parseBinanceKlines('[[${stamp * 1000},"1","2","1","0","10"]]'),
      isEmpty,
    );
    expect(
      coinGeckoId(
        Security(
          uuid: 'b',
          name: 'Bitcoin',
          currency: 'EUR',
          tickerSymbol: 'BTC',
        ),
      ),
      'bitcoin',
    );
    final basf = Security(
      uuid: 's',
      name: 'BASF',
      currency: 'EUR',
      tickerSymbol: 'BAS',
    );
    expect(yahooSymbols(basf), ['BAS', 'BAS.DE']);
    expect(stooqSymbols(basf), ['bas.de']);
  });

  test('a broker csv buys shares and books a dividend', () {
    final client = Client(baseCurrency: 'EUR');
    importBrokerCsv(client, '''
Date,Type,Ticker,ISIN,Shares,Amount,Currency,Fees,Taxes,Note
2024-02-01,Buy,BAS,DE000BASF111,2,100.00,EUR,1.00,0,open
01.03.2024,Dividende,BAS,DE000BASF111,,5.00,EUR,0,1.25,div
''');
    expect(client.securities.single.isin, 'DE000BASF111');
    expect(holdingsOf(client).single.shares, 2 * shareFactor);
    expect(accountBalance(client.accounts.single), -9500);
    expect(client.accounts.single.transactions.last.unitSum(UnitType.tax), 125);
  });

  test(
    'Portfolio Performance and Trade Republic CSV exports book the same cash',
    () {
      final portfolio = Client(baseCurrency: 'EUR');
      importBrokerCsv(portfolio, '''
Datum;Typ;Wert;Buchungswährung;Bruttobetrag;Währung Bruttobetrag;Wechselkurs;Gebühren;Steuern;Stück;ISIN;WKN;Ticker-Symbol;Wertpapiername;Notiz
2024-01-02T10:00;BUY;-100,50;EUR;;;;1,00;;2;IE00B4L5Y983;;;World;open
2024-03-01T00:00;DIVIDENDS;5,00;EUR;;;;;1,25;;IE00B4L5Y983;;;World;
''');
      expect(portfolio.securities.single.name, 'World');
      expect(portfolio.securities.single.isin, 'IE00B4L5Y983');
      final buy = portfolio.portfolios.single.transactions.single;
      expect(buy.amount, 10050);
      expect(buy.shares, 2 * shareFactor);
      expect(buy.unitSum(UnitType.fee), 100);
      expect(
        portfolio.accounts.single.transactions.last.type,
        AccountTransactionType.dividends,
      );
      expect(
        portfolio.accounts.single.transactions.last.unitSum(UnitType.tax),
        125,
      );

      final tradeRepublic = Client(baseCurrency: 'EUR');
      importBrokerCsv(tradeRepublic, '''
datetime;date;account_type;category;type;asset_class;name;symbol;shares;price;amount;fee;tax;currency;original_amount;original_currency;fx_rate;description
2021-08-06T00:00:00.000000Z;2021-08-06;DEFAULT;CASH;CUSTOMER_INPAYMENT;;;;;;352.450000;-2.45;;EUR;;;;inpayed
2021-08-06T00:00:00.000000Z;2021-08-06;DEFAULT;TRADING;BUY;STOCK;Deutsche Telekom;DE0005557508;15.0000000000;17.664000;-264.96;-1.00;;EUR;;;;BUY DE0005557508
2021-09-08T00:00:00.000000Z;2021-09-08;DEFAULT;TRADING;SELL;STOCK;Aker Carbon Capture;NO0010890304;-35.0000000000;2.315000;81.03;-1.00;;EUR;;;;SELL NO0010890304
''');
      final telekom = tradeRepublic.securities.firstWhere(
        (security) => security.isin == 'DE0005557508',
      );
      final purchase = tradeRepublic.portfolios.single.transactions.firstWhere(
        (tx) => tx.securityId == telekom.uuid,
      );
      expect(purchase.type, PortfolioTransactionType.buy);
      expect(purchase.shares, 15 * shareFactor);
      expect(purchase.amount, 26596);
      expect(purchase.unitSum(UnitType.fee), 100);
      final sale = tradeRepublic.portfolios.single.transactions.firstWhere(
        (tx) => tx.type == PortfolioTransactionType.sell,
      );
      expect(sale.shares, 35 * shareFactor);
      expect(sale.amount, 8003);
      expect(sale.unitSum(UnitType.fee), 100);
      final cash = tradeRepublic.accounts.single.transactions
          .where((tx) => tx.securityId == null)
          .toList();
      expect(cash.map((tx) => tx.type), [
        AccountTransactionType.deposit,
        AccountTransactionType.fees,
      ]);
      expect(cash.map((tx) => tx.amount), [35245, 245]);
    },
  );

  test(
    'an XTB cash-operations CSV matches the Portfolio Performance fixture',
    () {
      final raw = _fixtureText(
        'assets/samples/statements/xtb_eur_account_sample.csv',
      );
      void check(Client client) {
        expect(client.securities, hasLength(1));
        expect(client.securities.single.name, 'Example ETF');
        expect(client.securities.single.tickerSymbol, 'EXAM.DE');
        expect(client.portfolios.single.transactions, hasLength(4));
        final buys = client.portfolios.single.transactions
            .where((tx) => tx.type == PortfolioTransactionType.buy)
            .toList();
        expect(buys.map((tx) => tx.shares), [
          2 * shareFactor,
          parseScaled('0.02', shareScale),
        ]);
        expect(buys.map((tx) => tx.amount), [5025, 56]);
        final sells = client.portfolios.single.transactions
            .where((tx) => tx.type == PortfolioTransactionType.sell)
            .toList();
        expect(sells.map((tx) => tx.shares), [
          parseScaled('0.5', shareScale),
          parseScaled('0.1', shareScale),
        ]);
        expect(sells.map((tx) => tx.amount), [2475, 500]);
        final cash = client.accounts.single.transactions;
        AccountTransaction typed(AccountTransactionType type, int amount) {
          return cash.firstWhere(
            (tx) => tx.type == type && tx.amount == amount,
          );
        }

        expect(
          typed(AccountTransactionType.deposit, 10000).note,
          'Deposit (XTB ID: 1)',
        );
        expect(typed(AccountTransactionType.removal, 1000).amount, 1000);
        final dividend = typed(AccountTransactionType.dividends, 35);
        expect(dividend.securityId, client.securities.single.uuid);
        final spinoff = typed(AccountTransactionType.dividends, 96);
        expect(spinoff.securityId, client.securities.single.uuid);
        expect(
          cash
              .where((tx) => tx.type == AccountTransactionType.taxes)
              .map((tx) => tx.amount),
          containsAll([5, 12]),
        );
        expect(
          typed(AccountTransactionType.interestCharge, 4).securityId,
          isNull,
        );
        expect(typed(AccountTransactionType.interest, 3).securityId, isNull);
        final interest = typed(AccountTransactionType.interest, 6);
        expect(interest.unitSum(UnitType.tax), 1);
        expect(interest.securityId, isNull);
        expect(
          typed(AccountTransactionType.interestCharge, 250).note,
          'ETHEREUM: Profit of position #102 (XTB ID: 18)',
        );
        expect(
          typed(AccountTransactionType.interestCharge, 20).note,
          'ETHEREUM: Swap of position #102 (XTB ID: 19)',
        );
        expect(
          typed(AccountTransactionType.interest, 125).note,
          'Example ETF: Profit of position #103 (XTB ID: 20)',
        );
        expect(typed(AccountTransactionType.interest, 125).securityId, isNull);
        expect(accountBalance(client.accounts.single), 6868);
        expect(
          cash.where(
            (tx) => tx.note?.contains('Transfer between accounts') ?? false,
          ),
          isEmpty,
        );
      }

      final eight = Client(baseCurrency: 'EUR');
      importBrokerCsv(eight, raw, name: 'EUR_account_sample.csv');
      check(eight);

      final lines = raw.split(RegExp(r'\r?\n'));
      final ten = StringBuffer();
      for (var i = 0; i < 4; i++) {
        ten.writeln('${lines[i]};;');
      }
      ten.writeln(
        'Type;Instrument;Ticker;Category;Time;Amount;ID;Comment;Product;Position ID',
      );
      for (var i = 5; i < lines.length; i++) {
        if (lines[i].trim().isEmpty) continue;
        final columns = lines[i].split(';');
        if (columns[0] == 'Total') {
          ten.writeln('Total;;;;;${columns[4]};;;;');
        } else {
          ten.writeln(
            [
              columns[0],
              columns[2],
              columns[1],
              '',
              columns[3],
              columns[4],
              columns[5],
              columns[6],
              columns[7],
              '',
            ].join(';'),
          );
        }
      }
      final wide = Client(baseCurrency: 'USD');
      importBrokerCsv(wide, ten.toString(), name: 'EUR_ten_column_sample.csv');
      expect(wide.accounts.single.currency, 'EUR');
      check(wide);
    },
  );

  test(
    'Portfolio Performance security, portfolio, and price CSV files match the extractor fixtures',
    () {
      final created = Client(baseCurrency: 'EUR');
      importBrokerCsv(
        created,
        'DE0007164600,716460,SAP.DE,SAP SE,EUR,Notiz',
        format: PpCsvFormat.securities,
      );
      final sap = created.securities.single;
      expect(sap.isin, 'DE0007164600');
      expect(sap.wkn, '716460');
      expect(sap.tickerSymbol, 'SAP.DE');
      expect(sap.name, 'SAP SE');
      expect(sap.currency, 'EUR');
      expect(sap.note, 'Notiz');
      expect(sap.feed, 'YAHOO');

      sap.feed = 'ALPHAVANTAGE';
      importBrokerCsv(
        created,
        'DE0007164600,716460,SAP.DE,SAP SE,EUR,Notiz',
        format: PpCsvFormat.securities,
      );
      expect(created.securities, hasLength(1));
      expect(sap.feed, 'ALPHAVANTAGE');

      final isinOnly = Client(baseCurrency: 'EUR');
      importBrokerCsv(
        isinOnly,
        'DE0007164600,,,,,',
        format: PpCsvFormat.securities,
      );
      expect(
        isinOnly.securities.single.name,
        'Imported security: DE0007164600',
      );
      expect(isinOnly.securities.single.wkn, isNull);
      expect(isinOnly.securities.single.tickerSymbol, isNull);
      expect(isinOnly.securities.single.feed, isNull);
      expect(isinOnly.securities.single.currency, 'EUR');

      final wknOnly = Client(baseCurrency: 'EUR');
      importBrokerCsv(wknOnly, ',716460,,,,', format: PpCsvFormat.securities);
      expect(wknOnly.securities.single.name, 'Imported security: 716460');
      expect(wknOnly.securities.single.feed, isNull);

      final tickerOnly = Client(baseCurrency: 'EUR');
      importBrokerCsv(
        tickerOnly,
        ',,SAP.DE,,,',
        format: PpCsvFormat.securities,
      );
      expect(tickerOnly.securities.single.name, 'Imported security: SAP.DE');
      expect(tickerOnly.securities.single.feed, 'YAHOO');

      final named = Client(baseCurrency: 'EUR');
      importBrokerCsv(named, ',,,SAP SE,,', format: PpCsvFormat.securities);
      expect(named.securities.single.name, 'SAP SE');
      expect(named.securities.single.feed, isNull);

      final twice = Client(baseCurrency: 'EUR');
      importBrokerCsv(
        twice,
        'DE0007164600,716460,SAP.DE,SAP SE,EUR,Notiz\n'
        'DE0007164600,716460,SAP.DE,SAP SE,EUR,Notiz',
        format: PpCsvFormat.securities,
      );
      expect(twice.securities, hasLength(1));

      expect(
        () => importBrokerCsv(
          Client(baseCurrency: 'EUR'),
          ',,,,USD,Notiz',
          format: PpCsvFormat.securities,
        ),
        throwsA(isA<CsvImportException>()),
      );

      final headed = Client(baseCurrency: 'EUR');
      importBrokerCsv(headed, '''
ISIN,WKN,Ticker Symbol,Security Name,Currency,Note
DE0007164600,716460,SAP.DE,SAP SE,EUR,Notiz
''');
      expect(headed.securities.single.feed, 'YAHOO');
      expect(headed.securities.single.note, 'Notiz');

      final delivery = Client(baseCurrency: 'EUR');
      importBrokerCsv(
        delivery,
        '2013-01-01,,DE0007164600,SAP.DE,,SAP SE,100,EUR,11,10,,,,1.2,DELIVERY_INBOUND,Notiz',
        format: PpCsvFormat.portfolioTransactions,
      );
      expect(delivery.accounts, isEmpty);
      expect(delivery.securities.single.tickerSymbol, 'SAP.DE');
      expect(delivery.securities.single.wkn, isNull);
      final inbound = delivery.portfolios.single.transactions.single;
      expect(inbound.type, PortfolioTransactionType.deliveryInbound);
      expect(inbound.amount, 10000);
      expect(inbound.date, DateTime.utc(2013, 1, 1));
      expect(inbound.shares, parseScaled('1.2', shareScale));
      expect(inbound.note, 'Notiz');
      expect(inbound.unitSum(UnitType.fee), 1100);
      expect(inbound.unitSum(UnitType.tax), 1000);

      final transfer = Client(baseCurrency: 'EUR');
      final existing = addSecurity(
        transfer,
        name: 'SAP',
        currency: 'EUR',
        tickerSymbol: 'SAP.DE',
      );
      importBrokerCsv(
        transfer,
        '2013-01-01T14:05,10:07,DE0007164600,SAP,,SAP SE,100,EUR,11,10,,,,1.2,TRANSFER_IN,Notiz',
        format: PpCsvFormat.portfolioTransactions,
      );
      expect(transfer.securities, hasLength(1));
      expect(transfer.accounts, isEmpty);
      final source = transfer.portfolios
          .firstWhere((portfolio) => portfolio.name == 'CSV portfolio')
          .transactions
          .single;
      final target = transfer.portfolios
          .firstWhere((portfolio) => portfolio.name == 'CSV offset portfolio')
          .transactions
          .single;
      expect(source.type, PortfolioTransactionType.transferOut);
      expect(target.type, PortfolioTransactionType.transferIn);
      expect(source.securityId, existing.uuid);
      expect(source.amount, 10000);
      expect(source.date, DateTime.utc(2013, 1, 1, 10, 7));
      expect(source.shares, parseScaled('1.2', shareScale));
      expect(source.unitSum(UnitType.fee), 0);
      expect(source.unitSum(UnitType.tax), 0);
      expect(target.unitSum(UnitType.fee), 0);

      final buy = Client(baseCurrency: 'EUR');
      final bought = addSecurity(
        buy,
        name: 'SAP',
        currency: 'EUR',
        tickerSymbol: 'SAP.DE',
      );
      importBrokerCsv(
        buy,
        '2013-01-02,10:00,DE0007164600,SAP,,SAP SE,100,EUR,11,,,,,1.9,BUY,Notiz',
        format: PpCsvFormat.portfolioTransactions,
      );
      expect(buy.securities, hasLength(1));
      final purchase = buy.portfolios.single.transactions.single;
      expect(purchase.type, PortfolioTransactionType.buy);
      expect(purchase.securityId, bought.uuid);
      expect(purchase.amount, 10000);
      expect(purchase.date, DateTime.utc(2013, 1, 2, 10));
      expect(purchase.shares, parseScaled('1.9', shareScale));
      expect(purchase.unitSum(UnitType.fee), 1100);
      expect(purchase.unitSum(UnitType.tax), 0);
      expect(
        buy.accounts.single.transactions.single.type,
        AccountTransactionType.buy,
      );
      expect(buy.accounts.single.transactions.single.units, isEmpty);

      final forex = Client(baseCurrency: 'EUR');
      final dollar = addSecurity(
        forex,
        name: 'SAP',
        currency: 'USD',
        tickerSymbol: 'SAP.DE',
      );
      importBrokerCsv(
        forex,
        '2013-01-02,,DE0007164600,SAP,,SAP SE,-100,EUR,,12,110,USD,0.9091,1.9,SELL,Notiz',
        format: PpCsvFormat.portfolioTransactions,
      );
      final sale = forex.portfolios.single.transactions.single;
      expect(sale.type, PortfolioTransactionType.sell);
      expect(sale.securityId, dollar.uuid);
      expect(sale.amount, 10000);
      expect(sale.unitSum(UnitType.tax), 1200);
      final gross = sale.units.singleWhere(
        (unit) => unit.type == UnitType.grossValue,
      );
      expect(gross.amount, 11200);
      expect(gross.currency, 'EUR');
      expect(gross.forexAmount, 12320);
      expect(gross.forexCurrency, 'USD');
      expect(gross.exchangeRate, '0.9091');

      final inferred = Client(baseCurrency: 'EUR');
      addSecurity(
        inferred,
        name: 'SAP',
        currency: 'EUR',
        tickerSymbol: 'SAP.DE',
      );
      importBrokerCsv(
        inferred,
        '2013-01-02,12:00,,SAP,,SAP SE,-100,EUR,11,,,,,1.9,,Notiz',
        format: PpCsvFormat.portfolioTransactions,
      );
      expect(
        inferred.portfolios.single.transactions.single.type,
        PortfolioTransactionType.buy,
      );
      expect(inferred.portfolios.single.transactions.single.amount, 10000);

      final byName = Client(baseCurrency: 'EUR');
      importBrokerCsv(
        byName,
        '2013-01-02,,,,,SAP SE,100,EUR,11,,,,,1.9,BUY,Notiz',
        format: PpCsvFormat.portfolioTransactions,
      );
      expect(byName.securities.single.name, 'SAP SE');

      expect(
        () => importBrokerCsv(
          Client(baseCurrency: 'EUR'),
          ',DE0007164600,,,SAP SE,100,EUR,11,,,,,1.9,BUY,Notiz',
          format: PpCsvFormat.portfolioTransactions,
        ),
        throwsA(isA<CsvImportException>()),
      );
      expect(
        () => importBrokerCsv(
          Client(baseCurrency: 'EUR'),
          '2013-01-02,,DE0007164600,,,SAP SE,,EUR,11,,,,,1.9,BUY,Notiz',
          format: PpCsvFormat.portfolioTransactions,
        ),
        throwsA(isA<CsvImportException>()),
      );

      final rateOnly = Client(baseCurrency: 'EUR');
      addSecurity(
        rateOnly,
        name: 'Fund',
        currency: 'USD',
        isin: 'LU0419741177',
      );
      importBrokerCsv(
        rateOnly,
        '2015-09-15,XX:XX,LU0419741177,,,,56,EUR,0.14,,,USD,1.1194,-0.701124,BUY,Notiz',
        format: PpCsvFormat.portfolioTransactions,
      );
      final fund = rateOnly.portfolios.single.transactions.single;
      expect(fund.amount, 5600);
      expect(fund.shares, parseScaled('0.701124', shareScale));
      expect(fund.unitSum(UnitType.fee), 14);
      expect(
        fund.units
            .singleWhere((unit) => unit.type == UnitType.grossValue)
            .forexAmount,
        6253,
      );

      final plus = Client(baseCurrency: 'EUR');
      importBrokerCsv(
        plus,
        '2013-01-02,,IE00B4L5Y983,,,ISHSIII-CORE MSCI WLD DLA,99.97,EUR,,,,,,+ 1.978,BUY,Notiz',
        format: PpCsvFormat.portfolioTransactions,
      );
      expect(plus.securities.single.name, 'ISHSIII-CORE MSCI WLD DLA');
      expect(plus.portfolios.single.transactions.single.amount, 9997);
      expect(
        plus.portfolios.single.transactions.single.shares,
        parseScaled('1.978', shareScale),
      );

      final prices = Client(baseCurrency: 'EUR');
      importBrokerCsv(
        prices,
        '2015-01-01,14.20\n2015-01-02,15.20',
        format: PpCsvFormat.prices,
      );
      expect(prices.securities.single.name, 'Historical Quotes');
      expect(prices.securities.single.prices.map((price) => price.value), [
        parseScaled('14.20', quoteScale),
        parseScaled('15.20', quoteScale),
      ]);
      expect(
        () => importBrokerCsv(
          Client(baseCurrency: 'EUR'),
          ',"14,20"',
          format: PpCsvFormat.prices,
        ),
        throwsA(isA<CsvImportException>()),
      );
      expect(
        () => importBrokerCsv(
          Client(baseCurrency: 'EUR'),
          '2015-01-01,',
          format: PpCsvFormat.prices,
        ),
        throwsA(isA<CsvImportException>()),
      );
      final quoted = Client(baseCurrency: 'EUR');
      importBrokerCsv(quoted, '''
Date,Quote
2015-01-01,14.20
''');
      expect(
        quoted.securities.single.prices.single.value,
        parseScaled('14.20', quoteScale),
      );
    },
  );

  test('due plan bookings can be written once', () {
    final client = Client(baseCurrency: 'EUR');
    final account = addAccount(client, name: 'Cash', currency: 'EUR');
    client.plans.add(
      InvestmentPlan(
        name: 'Monthly',
        accountId: account.uuid,
        type: 'DEPOSIT',
        start: DateTime.utc(2024, 1, 15),
        interval: 1,
        amount: 10000,
      ),
    );
    final due = duePlanBookings(client, today: DateTime.utc(2024, 3, 20));
    expect(due.map((row) => row.date.month), [1, 2, 3]);
    for (final row in due) {
      bookPlan(client, row);
    }
    expect(accountBalance(account), 30000);
    expect(duePlanBookings(client, today: DateTime.utc(2024, 3, 20)), isEmpty);
  });

  test('client index deltas match the Portfolio Performance excel sample', () {
    final client = Client(baseCurrency: 'EUR');
    final account = addAccount(client, name: 'Cash', currency: 'EUR');
    void cash(AccountTransactionType type, String day, String amount) {
      addCashTransaction(
        client,
        account: account,
        type: type,
        date: DateTime.parse(day),
        amount: parseScaled(amount, moneyScale),
      );
    }

    cash(AccountTransactionType.deposit, '2011-12-31', '10000');
    cash(AccountTransactionType.interest, '2012-01-01', '230');
    cash(AccountTransactionType.deposit, '2012-01-02', '200');
    cash(AccountTransactionType.interest, '2012-01-02', '200');
    cash(AccountTransactionType.removal, '2012-01-03', '400');
    cash(AccountTransactionType.fees, '2012-01-03', '234.41');
    cash(AccountTransactionType.interest, '2012-01-04', '293.99');
    cash(AccountTransactionType.interest, '2012-01-05', '293.99');
    cash(AccountTransactionType.deposit, '2012-01-06', '5400');
    cash(AccountTransactionType.interest, '2012-01-06', '195.99');
    cash(AccountTransactionType.removal, '2012-01-07', '3697.04');
    cash(AccountTransactionType.fees, '2012-01-07', '882.52');
    cash(AccountTransactionType.fees, '2012-01-08', '1003.85');

    final series = ttwror(
      client,
      currency: 'EUR',
      start: DateTime.utc(2011, 12, 31),
      end: DateTime.utc(2012, 1, 8),
    );
    final delta = series.points.map((point) => point.delta).toList();
    expect(delta[0], 0);
    expect(delta[1], closeTo(0.023, 0.00001));
    expect(delta[2], closeTo(0.019175455, 0.00001));
    expect(delta[3], closeTo(-0.0220517, 0.00001));
    expect(delta[4], closeTo(0.0294117647, 0.00001));
    expect(delta[5], closeTo(0.0285714286, 0.00001));
    expect(delta[6], closeTo(0.012261967, 0.00001));
    expect(delta[7], closeTo(-0.0545454545, 0.00001));
    expect(delta[8], closeTo(-0.0865384615, 0.00001));
    expect(series.points.last.accumulated, closeTo(-0.056182678, 0.00001));
  });

  test('volatility of the held-shares fixture matches the excel figure', () {
    final client = _import('volatility.xml').client;
    final series = ttwror(
      client,
      currency: 'EUR',
      start: DateTime.utc(2014, 1, 31),
      end: DateTime.utc(2014, 7, 31),
    );
    expect(series.volatility, closeTo(0.141568791460, 1e-8));
  });

  test('volatility matches the sold, rebought, and benchmark fixtures', () {
    final client = _import('volatility.xml').client;
    Security named(String name) =>
        client.securities.firstWhere((security) => security.name == name);
    final start = DateTime.utc(2014, 1, 31);
    final soldEnd = DateTime.utc(2015, 1, 31);
    final clientSeries = ttwror(
      client,
      currency: 'EUR',
      start: start,
      end: soldEnd,
    );
    expect(clientSeries.volatility, closeTo(0.200599730118, 1e-8));

    final basf = named('Basf SE');
    final sold = ttwrorForInvestment(client, basf, start: start, end: soldEnd);
    expect(sold.volatility, closeTo(0.200573810778, 1e-8));
    expect(sold.points.last.date, soldEnd);

    final rebought = ttwrorForInvestment(
      client,
      basf,
      start: start,
      end: DateTime.utc(2015, 2, 20),
    );
    expect(rebought.volatility, closeTo(0.202942041440, 1e-8));
    expect(rebought.points.last.date, DateTime.utc(2015, 2, 20));

    DateTime? firstHolding;
    for (final point in clientSeries.points) {
      if (point.value != 0) {
        firstHolding = point.date;
        break;
      }
    }
    final sap = quoteIndex(
      named('Sap AG'),
      start: start,
      end: soldEnd,
      firstHolding: firstHolding,
    );
    expect(sap.points.last.date, DateTime.utc(2014, 12, 31));
    expect(sap.volatility, closeTo(0.193062749491, 1e-8));
  });

  test('a security with a late first quote matches the performance record', () {
    final client = _import('security_performance_missing_quotes.xml').client;
    final end = DateTime.utc(2014, 12, 4);
    final holding = holdingsOf(client, asOf: end).single;
    expect(holding.shares, 10000000000);
    expect(holding.marketValue, 728800);
    expect(holding.quote, 7288000000);
    expect(holding.costBasis, 774800);
    expect(holding.unrealizedGain, -46000);

    final series = ttwror(
      client,
      currency: 'EUR',
      start: DateTime.utc(2013, 12, 4),
      end: end,
    );
    expect(series.ttwror, closeTo(-0.05937016004130102, 1e-12));
    expect(irrOfSeries(series), closeTo(-0.0643, 0.0001));
    expect(series.maxDrawdown, closeTo(0.010454854039375412, 1e-12));
    expect(series.maxDrawdownDuration, 336);
    expect(series.volatility, closeTo(0.010509889956936377, 1e-12));
    expect(series.semiVolatility, closeTo(0.01048769375484861, 1e-12));
  });

  test('a comdirect purchase statement books the settled shares', () {
    final text = File('assets/samples/comdirect_kauf01.txt').readAsStringSync();
    final client = Client(baseCurrency: 'EUR');
    importBrokerStatement(client, text);
    expect(client.securities.single.isin, 'FR0000121014');
    expect(client.securities.single.name, contains('LVMH'));
    expect(holdingsOf(client).single.shares, 100 * shareFactor);
    expect(accountBalance(client.accounts.single), -862790);
    expect(
      client.portfolios.single.transactions.single.date,
      DateTime.utc(2007, 5, 19),
    );

    final fromPdf = Client(baseCurrency: 'EUR');
    importBrokerPdf(fromPdf, statementPdf(text));
    expect(fromPdf.securities.single.isin, 'FR0000121014');
    expect(accountBalance(fromPdf.accounts.single), -862790);
  });

  test('a dividend statement keeps the gross tax beside the credit', () {
    final client = Client(baseCurrency: 'EUR');
    importBrokerStatement(client, '''
Dividendengutschrift
Wertpapier-Bezeichnung                                               WKN/ISIN
Example AG                                                               123456
Registered shares                                                  DE000EXAMPLE
Bruttobetrag:                     EUR               10,00
Ausmachender Betrag               EUR                7,50
Verrechnung über Konto            Valuta       Zu Ihren Gunsten
                                  19.02.2018         EUR               7,50
''');
    final credit = client.accounts.single.transactions.single;
    expect(credit.type, AccountTransactionType.dividends);
    expect(credit.amount, 750);
    expect(credit.unitSum(UnitType.tax), 250);
    expect(credit.date, DateTime.utc(2018, 2, 19));
    expect(
      () => importBrokerStatement(client, 'hello'),
      throwsA(isA<StatementImportException>()),
    );
  });

  test('delta subtracts invested capital from the closing value', () {
    final series = PerformanceSeries(
      currency: 'EUR',
      warnings: const [],
      points: [
        PerformancePoint(
          date: DateTime.utc(2024, 1, 1),
          value: 10000,
          delta: 0,
          accumulated: 0,
          inbound: 0,
          outbound: 0,
        ),
        PerformancePoint(
          date: DateTime.utc(2024, 1, 2),
          value: 16000,
          delta: 0.1,
          accumulated: 0.1,
          inbound: 5000,
          outbound: 0,
        ),
      ],
    );
    expect(series.investedCapital, 15000);
    expect(series.capitalDelta, 1000);
  });

  test('common broker statements match the Portfolio Performance fixtures', () {
    void expectBuy(
      String file, {
      required String isin,
      required String name,
      required int shares,
      required int amount,
      required DateTime date,
      int fees = 0,
      String? wkn,
    }) {
      final client = Client(baseCurrency: 'EUR');
      importBrokerStatement(
        client,
        _fixtureText('assets/samples/statements/$file'),
      );
      final security = client.securities.single;
      final trade = client.portfolios.single.transactions.single;
      expect(security.isin, isin);
      expect(security.name, name);
      expect(security.wkn, wkn);
      expect(trade.shares, shares);
      expect(trade.amount, amount);
      expect(trade.date, date);
      expect(trade.type, PortfolioTransactionType.buy);
      expect(trade.unitSum(UnitType.fee), fees);
      expect(accountBalance(client.accounts.single), -amount);
    }

    expectBuy(
      'traderepublic_kauf01.txt',
      isin: 'IE00BKM4GZ66',
      name: 'iShs Core MSCI EM IMI U.ETF Registered Shares o.N.',
      shares: shareFactor,
      amount: 2505,
      fees: 100,
      date: DateTime.utc(2019, 5, 13),
    );
    expectBuy(
      'scalable_kauf01.txt',
      isin: 'IE0008T6IUX0',
      name: 'Vngrd Fds-ESG Dv.As-Pc Al ETF',
      shares: 3 * shareFactor,
      amount: 1949,
      fees: 99,
      date: DateTime.utc(2024, 12, 12),
    );
    expectBuy(
      'ing_kauf01.txt',
      isin: 'DE0002635307',
      wkn: '263530',
      name: 'iSh.STOXX Europe 600 U.ETF DE Inhaber-Anteile',
      shares: 14 * shareFactor,
      amount: 53339,
      date: DateTime.utc(2015, 11, 17),
    );
    expectBuy(
      'dkb_kauf01.txt',
      isin: 'DE000A1HLTD2',
      wkn: 'A1HLTD',
      name: '8,75 % METALCORP GROUP B.V. EO-ANLEIHE 2013(18)',
      shares: 20 * shareFactor,
      amount: 203066,
      fees: 750,
      date: DateTime.utc(2015, 11, 25),
    );
    expectBuy(
      'consorsbank_kauf01.txt',
      isin: 'LU0392494562',
      wkn: 'ETF110',
      name: 'COMS.-MSCI WORL.T.U.ETF I',
      shares: parseScaled('132.80212', shareScale),
      amount: 500000,
      date: DateTime.utc(2015, 1, 15),
    );
    expectBuy(
      'flatex_kauf01.txt',
      isin: 'IE00BKM4GZ66',
      wkn: 'A111X9',
      name: 'IS C.MSCI EMIMI U.ETF DLA',
      shares: 29 * shareFactor,
      amount: 76009,
      fees: 841,
      date: DateTime.utc(2019, 4, 10),
    );
  });

  test(
    'sales, dividends, and interest match the Portfolio Performance fixtures',
    () {
      void load(String file, void Function(Client client) check) {
        final client = Client(baseCurrency: 'EUR');
        importBrokerStatement(
          client,
          _fixtureText('assets/samples/statements/$file'),
        );
        check(client);
      }

      void expectSale(
        String file, {
        required String isin,
        required String name,
        required int shares,
        required int amount,
        required DateTime date,
        int fees = 0,
        int taxes = 0,
        String? wkn,
      }) {
        load(file, (client) {
          final security = client.securities.single;
          final trade = client.portfolios.single.transactions.single;
          expect(security.isin, isin, reason: file);
          expect(security.name, name, reason: file);
          expect(security.wkn, wkn, reason: file);
          expect(trade.type, PortfolioTransactionType.sell, reason: file);
          expect(trade.shares, shares, reason: file);
          expect(trade.amount, amount, reason: file);
          expect(trade.date, date, reason: file);
          expect(trade.unitSum(UnitType.fee), fees, reason: file);
          expect(trade.unitSum(UnitType.tax), taxes, reason: file);
          expect(accountBalance(client.accounts.single), amount, reason: file);
        });
      }

      void expectDividend(
        String file, {
        required String name,
        required int shares,
        required int amount,
        required int taxes,
        required DateTime date,
        String? isin,
        String? wkn,
        String securityCurrency = 'EUR',
        DateTime? exDate,
        int? gross,
        int? forex,
      }) {
        load(file, (client) {
          final security = client.securities.single;
          final credit = client.accounts.single.transactions.single;
          expect(security.isin, isin, reason: file);
          expect(security.wkn, wkn, reason: file);
          expect(security.name, name, reason: file);
          expect(security.currency, securityCurrency, reason: file);
          expect(credit.type, AccountTransactionType.dividends, reason: file);
          expect(credit.shares, shares, reason: file);
          expect(credit.amount, amount, reason: file);
          expect(credit.date, date, reason: file);
          expect(credit.exDate, exDate, reason: file);
          expect(credit.unitSum(UnitType.tax), taxes, reason: file);
          if (gross != null) {
            final unit = credit.units
                .where((item) => item.type == UnitType.grossValue)
                .single;
            expect(unit.amount, gross, reason: file);
            expect(unit.currency, credit.currency, reason: file);
            expect(unit.forexCurrency, securityCurrency, reason: file);
            expect(unit.forexAmount, forex, reason: file);
          }
          expect(accountBalance(client.accounts.single), amount, reason: file);
        });
      }

      expectSale(
        'traderepublic_verkauf01.txt',
        isin: 'AU000000CUV3',
        name: 'Clinuvel Pharmaceuticals Ltd. Registered Shares o.N.',
        shares: 80 * shareFactor,
        amount: 179229,
        fees: 100,
        taxes: 3231,
        date: DateTime.utc(2019, 6, 18),
      );
      expectDividend(
        'traderepublic_dividende01.txt',
        isin: 'IE00B652H904',
        name: 'iShsV-EM Dividend UCITS ETF Registered Shares USD o.N.',
        shares: 10 * shareFactor,
        amount: 418,
        taxes: 93,
        securityCurrency: 'USD',
        date: DateTime.utc(2019, 9, 25),
        exDate: DateTime.utc(2019, 9, 12),
        gross: 511,
        forex: 563,
      );
      expectSale(
        'scalable_verkauf01.txt',
        isin: 'LU2903252349',
        name: 'Scalable MSCI AC World Xtrackers (Acc)',
        shares: shareFactor,
        amount: 860,
        fees: 99,
        date: DateTime.utc(2024, 12, 30),
      );
      expectDividend(
        'scalable_dividende01.txt',
        isin: 'US00123Q1040',
        name: 'AGNC Investment Corp.',
        shares: parseScaled('0.663129', shareScale),
        amount: 7,
        taxes: 1,
        securityCurrency: 'USD',
        date: DateTime.utc(2025, 1, 15),
        exDate: DateTime.utc(2024, 12, 31),
      );
      load('scalable_zinsen01.txt', (client) {
        final credit = client.accounts.single.transactions.single;
        expect(credit.type, AccountTransactionType.interest);
        expect(credit.amount, 1369);
        expect(credit.date, DateTime.utc(2025, 3, 31));
        expect(client.securities, isEmpty);
      });
      expectSale(
        'ing_verkauf01.txt',
        isin: 'DE0006632003',
        wkn: '663200',
        name: 'MorphoSys AG Inhaber-Aktien o.N.',
        shares: 31 * shareFactor,
        amount: 188764,
        fees: 990,
        date: DateTime.utc(2015, 5, 7),
      );
      expectDividend(
        'ing_dividende01.txt',
        isin: 'US5801351017',
        wkn: '856958',
        name: "McDonald's Corp. Registered Shares DL-,01",
        shares: 66 * shareFactor,
        amount: 4401,
        taxes: 1510,
        securityCurrency: 'USD',
        date: DateTime.utc(2016, 12, 15),
        exDate: DateTime.utc(2016, 11, 29),
      );
      expectSale(
        'dkb_verkauf01.txt',
        isin: 'AT0000A0U9J2',
        wkn: 'A1MLSS',
        name: '8,5 % SCHOLZ HOLDING INH.-SCHV. V.2012(2017)',
        shares: 60 * shareFactor,
        amount: 493719,
        fees: 1000,
        taxes: 48117,
        date: DateTime.utc(2015, 10, 27),
      );
      expectDividend(
        'dkb_dividende01.txt',
        isin: 'DE000A1R1AN5',
        wkn: 'A1R1AN',
        name: 'PCC SE INH.-TEILSCHULDV. V.13(13/17)',
        shares: 100 * shareFactor,
        amount: 14452,
        taxes: 3673,
        date: DateTime.utc(2016, 1, 4),
      );
      expectSale(
        'consorsbank_verkauf01.txt',
        isin: 'US9286624021',
        wkn: 'A0DPR2',
        name: 'VOLKSWAGEN AG VZ ADR1/5',
        shares: 140 * shareFactor,
        amount: 579456,
        fees: 2665,
        taxes: 22679,
        date: DateTime.utc(2015, 2, 18),
      );
      expectDividend(
        'consorsbank_dividende01.txt',
        wkn: 'ETF110',
        name: 'COMS.-MSCI WORL.T.U.ETF I Namens-Aktien o.N.',
        shares: 1370 * shareFactor,
        amount: 32690,
        taxes: 11710,
        date: DateTime.utc(2015, 5, 8),
        exDate: DateTime.utc(2015, 5, 8),
      );
      expectSale(
        'flatex_verkauf01.txt',
        isin: 'IE00B41RYL63',
        wkn: 'A1JJTM',
        name: 'SPDR BL.BA.EO AG.BD U.ETF',
        shares: 151 * shareFactor,
        amount: 952981,
        fees: 841,
        date: DateTime.utc(2019, 6, 20),
      );
      expectDividend(
        'flatex_dividende01.txt',
        isin: 'IE00B945VV12',
        wkn: 'A1T8FS',
        name: 'VANG.FTSE DEV.EU.UETF EOD',
        shares: 197 * shareFactor,
        amount: 3607,
        taxes: 0,
        date: DateTime.utc(2019, 4, 10),
        exDate: DateTime.utc(2019, 3, 28),
      );
      expectSale(
        'comdirect_verkauf01.txt',
        isin: 'DE0009848002',
        name: 'DWS Internet-Aktien Typ O',
        shares: 67 * shareFactor,
        amount: 100433,
        date: DateTime.utc(2007, 2, 20),
      );
    },
  );

  test(
    'tax vouchers, transfers, fees, and account statements match the fixtures',
    () {
      Client read(String file) {
        final client = Client(baseCurrency: 'EUR');
        importBrokerStatement(
          client,
          _fixtureText('assets/samples/statements/$file'),
        );
        return client;
      }

      final tax = read('commerzbank_steuerbehandlung_verkauf01.txt');
      expect(tax.securities.single.isin, 'LU0321021155');
      expect(tax.securities.single.wkn, 'A0M16S');
      expect(tax.securities.single.name, 'VERMOEGENSMA.BALANCE A EO');
      final voucher = tax.accounts.single.transactions.single;
      expect(voucher.type, AccountTransactionType.taxes);
      expect(voucher.date, DateTime.utc(2021, 2, 17));
      expect(voucher.amount, 2731);
      expect(voucher.shares, parseScaled('10.195', shareScale));
      expect(tax.portfolios, isEmpty);

      final refund = read('traderepublic_steuerabrechnung01.txt');
      expect(refund.securities, isEmpty);
      final credit = refund.accounts.single.transactions.single;
      expect(credit.type, AccountTransactionType.taxRefund);
      expect(credit.date, DateTime.utc(2020, 11, 23));
      expect(credit.amount, 426);

      final refunded = read('traderepublic_steuerabrechnung02.txt');
      expect(refunded.securities.single.isin, 'DE000HS33QJ0');
      expect(
        refunded.securities.single.name,
        'HSBC Trinkaus & Burkhardt GmbH TurboC O.End salesfor',
      );
      final usTax = refunded.accounts.single.transactions.single;
      expect(usTax.type, AccountTransactionType.taxRefund);
      expect(usTax.date, DateTime.utc(2024, 4, 11));
      expect(usTax.amount, 221);
      expect(usTax.shares, 400 * shareFactor);

      final statement = read('traderepublic_kontoauszug01.txt');
      expect(statement.securities, isEmpty);
      final deposits = statement.accounts.single.transactions;
      expect(deposits.map((tx) => tx.type), [
        AccountTransactionType.deposit,
        AccountTransactionType.deposit,
        AccountTransactionType.deposit,
        AccountTransactionType.deposit,
        AccountTransactionType.deposit,
      ]);
      expect(deposits.map((tx) => tx.amount), [15000, 5000, 5000, 5000, 5000]);
      expect(deposits.map((tx) => tx.date), [
        DateTime.utc(2020, 4, 15),
        DateTime.utc(2020, 4, 27),
        DateTime.utc(2020, 5, 11),
        DateTime.utc(2020, 6, 2),
        DateTime.utc(2020, 6, 10),
      ]);

      final laterPayIn = read('traderepublic_kontoauszug02.txt');
      expect(laterPayIn.securities, isEmpty);
      expect(laterPayIn.accounts.single.transactions.single.amount, 29996);
      expect(
        laterPayIn.accounts.single.transactions.single.date,
        DateTime.utc(2020, 10, 1),
      );

      final taxOnStatement = read('traderepublic_kontoauszug03.txt');
      expect(
        taxOnStatement.accounts.single.transactions.single.type,
        AccountTransactionType.taxRefund,
      );
      expect(taxOnStatement.accounts.single.transactions.single.amount, 420);
      expect(
        taxOnStatement.accounts.single.transactions.single.date,
        DateTime.utc(2020, 11, 4),
      );

      final mixed = read('traderepublic_kontoauszug04.txt');
      expect(mixed.accounts.single.transactions.map((tx) => tx.amount), [
        12345,
        12345,
        12345,
      ]);
      expect(mixed.accounts.single.transactions.map((tx) => tx.date), [
        DateTime.utc(2021, 1, 13),
        DateTime.utc(2021, 1, 28),
        DateTime.utc(2021, 2, 15),
      ]);

      final inbound = read('consorsbank_uebertrag_eingang01.txt');
      expect(inbound.securities.single.wkn, '510440');
      expect(
        inbound.securities.single.name,
        'ATOSS SOFTWARE AG INHABER-AKTIEN O.N.',
      );
      final received = inbound.portfolios.single.transactions.single;
      expect(received.type, PortfolioTransactionType.deliveryInbound);
      expect(received.date, DateTime.utc(2022, 4, 22));
      expect(received.shares, 333 * shareFactor);
      expect(received.amount, 0);

      final outbound = read('consorsbank_uebertrag_ausgang01.txt');
      expect(outbound.securities.single.wkn, 'A110V7');
      expect(
        outbound.securities.single.name,
        'Weibo Corp. R.Sh.Cl.A(sp.ADRs)/1 DL-,00025',
      );
      final sent = outbound.portfolios.single.transactions.single;
      expect(sent.type, PortfolioTransactionType.deliveryOutbound);
      expect(sent.date, DateTime.utc(2023, 12, 22));
      expect(sent.shares, 300 * shareFactor);
      expect(sent.amount, 0);

      final fee = read('onvista_registrierungsgebuehr01.txt');
      expect(fee.securities.single.isin, 'DE000A1ML7J1');
      expect(fee.securities.single.name, 'Vonovia SE Namens-Aktien o.N.');
      final charge = fee.accounts.single.transactions.single;
      expect(charge.type, AccountTransactionType.fees);
      expect(charge.date, DateTime.utc(2017, 7, 24));
      expect(charge.amount, 89);
      expect(charge.shares, 6 * shareFactor);
    },
  );

  test(
    'performance snapshot categories match Portfolio Performance for 2 to 14 Jan 2015',
    () {
      final client = _import('client_performance_snapshot.xml').client;
      final rates = ExchangeRates.parseCsv('''
date,USD,CHF
2014-12-31,1.2141,1.2024
2015-01-02,1.2043,1.2022
2015-01-05,1.1915,1.2016
2015-01-06,1.1914,1.2014
2015-01-07,1.1831,1.2011
2015-01-08,1.1768,1.2010
2015-01-09,1.1813,1.2010
2015-01-12,1.1804,1.2010
2015-01-13,1.1782,1.2010
2015-01-14,1.1775,1.2010
2015-01-15,1.1708,1.0280
2015-01-16,1.1588,1.0128
''');
      final statement = performanceStatement(
        client,
        rates,
        start: DateTime.utc(2015, 1, 2),
        end: DateTime.utc(2015, 1, 14),
      );
      expect(statement.initialValue, 212858);
      expect(statement.finalValue, 285432);
      expect(statement.earnings, 2854);
      expect(statement.fees, 1752);
      expect(statement.taxes, 11650);
      expect(statement.transfers, 78749);
      expect(statement.currencyGains, 1768);
      expect(statement.capitalGains, 2135);
      expect(statement.realizedCapitalGains, 469);
      expect(statement.categoryResidual, 1);
    },
  );

  test('xml and protobuf round trip the sample dividend and a purchase', () {
    final snapshot = _import('client_performance_snapshot.xml');
    expect(
      snapshot.warnings.where(
        (warning) =>
            warning.contains('Dashboard') || warning.contains('attribute'),
      ),
      isEmpty,
    );
    expect(snapshot.client.dashboards.single.name, 'Dashboard');
    expect(
      snapshot.client.dashboards.single.columns.first.widgets.any(
        (widget) => widget.type == 'TTWROR',
      ),
      isTrue,
    );
    expect(
      snapshot.client.attributeTypes.any((type) => type.id == 'ter'),
      isTrue,
    );
    expect(snapshot.client.configurationSets, isNotEmpty);

    final again = importPortfolioBytes(
      utf8.encode(exportPortfolioXml(snapshot.client)),
    ).client;
    expect(
      accountBalance(
        again.accounts.firstWhere(
          (account) => account.name == 'Cash Account 1',
        ),
      ),
      101265,
    );
    final originalShares = {
      for (final holding in holdingsOf(snapshot.client))
        holding.security.isin: holding.shares,
    };
    final roundTripShares = {
      for (final holding in holdingsOf(again))
        holding.security.isin: holding.shares,
    };
    expect(roundTripShares, originalShares);
    expect(again.dashboards.single.name, 'Dashboard');
    expect(again.attributeTypes.any((type) => type.id == 'ter'), isTrue);

    final dividend = _import('client69.xml').client;
    final restored = importPortfolioBytes(
      exportPortfolioProtobuf(dividend),
    ).client;
    final fromZip = importPortfolioBytes(exportPortfolioZip(dividend)).client;
    expect(restored.securities.single.isin, 'DE000CBK1001');
    expect(
      fromZip.accounts.single.transactions.single.amount,
      dividend.accounts.single.transactions.single.amount,
    );
    expect(
      restored.accounts.single.transactions.single.amount,
      dividend.accounts.single.transactions.single.amount,
    );
    expect(
      restored.accounts.single.transactions.single.unitSum(UnitType.tax),
      393,
    );
    expect(
      dateOnly(restored.accounts.single.transactions.single.date),
      DateTime.utc(2019, 5, 27),
    );

    final bought = _book(
      buys: [(shares: 2 * shareFactor, amount: 5000)],
      sells: [],
      quote: quoteFactor,
    );
    bought.accounts.single.transactions.add(
      AccountTransaction(
        uuid: 'cash-buy',
        date: bought.portfolios.single.transactions.single.date,
        currency: 'EUR',
        amount: 5000,
        type: AccountTransactionType.buy,
        securityId: 'sec',
      ),
    );
    final boughtAgain = importPortfolioBytes(
      exportPortfolioProtobuf(bought),
    ).client;
    expect(
      boughtAgain.portfolios.single.transactions.single.shares,
      2 * shareFactor,
    );
    expect(
      boughtAgain.accounts.single.transactions.single.type,
      AccountTransactionType.buy,
    );
  });

  test('password-protected files open and round-trip', () {
    for (final name in ['locked-aes256.portfolio', 'locked-aes128.portfolio']) {
      expect(
        () => importPortfolioBytes(
          File('assets/samples/$name').readAsBytesSync(),
        ),
        throwsA(
          isA<PortfolioFormatException>().having(
            (error) => error.needsPassword,
            'needsPassword',
            isTrue,
          ),
        ),
      );
      final opened = importPortfolioBytes(
        File('assets/samples/$name').readAsBytesSync(),
        password: 'folio-test',
      );
      expect(opened.client.accounts.single.name, 'Locked cash');
      expect(
        () => importPortfolioBytes(
          File('assets/samples/$name').readAsBytesSync(),
          password: 'wrong',
        ),
        throwsA(
          isA<PortfolioFormatException>().having(
            (error) => error.message,
            'message',
            contains('password'),
          ),
        ),
      );
    }

    final client = Client(
      accounts: [Account(uuid: 'a', name: 'Locked cash', currency: 'EUR')],
    );
    final xml = utf8.encode(exportPortfolioXml(client));
    for (final aes256 in [true, false]) {
      final sealed = encryptPortfolio(xml, 'café', aes256: aes256, version: 70);
      final again = importPortfolioBytes(sealed, password: 'café');
      expect(again.client.accounts.single.name, 'Locked cash');
      expect(again.client.baseCurrency, 'EUR');
    }
  });

  test('more broker statements match the Portfolio Performance fixtures', () {
    Client load(String file) {
      final client = Client(baseCurrency: 'EUR');
      importBrokerStatement(
        client,
        _fixtureText('assets/samples/statements/$file'),
      );
      return client;
    }

    void expectTrade(
      String file, {
      required int index,
      required PortfolioTransactionType type,
      required String name,
      required int shares,
      required int amount,
      required DateTime date,
      required int fees,
      required int taxes,
      String? isin,
      String? wkn,
      String? ticker,
      String? currency,
      int securityIndex = 0,
    }) {
      final client = load(file);
      final security = client.securities[securityIndex];
      final trade = client.portfolios.single.transactions[index];
      expect(security.isin, isin, reason: file);
      expect(security.wkn, wkn, reason: file);
      expect(security.name, name, reason: file);
      if (ticker != null) {
        expect(security.tickerSymbol, ticker, reason: file);
      }
      if (currency != null) {
        expect(security.currency, currency, reason: file);
      }
      expect(trade.type, type, reason: file);
      expect(trade.shares, shares, reason: file);
      expect(trade.amount, amount, reason: file);
      expect(trade.date, date, reason: file);
      expect(trade.unitSum(UnitType.fee), fees, reason: file);
      expect(trade.unitSum(UnitType.tax), taxes, reason: file);
    }

    void expectDividend(
      String file, {
      required String name,
      required int shares,
      required int amount,
      required int taxes,
      required DateTime date,
      String? isin,
      String? wkn,
      String currency = 'EUR',
      DateTime? exDate,
      String? ticker,
      String? note,
      int? gross,
      int? forex,
    }) {
      final client = load(file);
      final security = client.securities.single;
      final credit = client.accounts.single.transactions.single;
      expect(security.isin, isin, reason: file);
      expect(security.wkn, wkn, reason: file);
      expect(security.name, name, reason: file);
      expect(security.currency, currency, reason: file);
      if (ticker != null) {
        expect(security.tickerSymbol, ticker, reason: file);
      }
      expect(credit.type, AccountTransactionType.dividends, reason: file);
      expect(credit.shares, shares, reason: file);
      expect(credit.amount, amount, reason: file);
      expect(credit.date, date, reason: file);
      expect(credit.exDate, exDate, reason: file);
      expect(credit.unitSum(UnitType.tax), taxes, reason: file);
      if (note != null) expect(credit.note, note, reason: file);
      if (gross != null) {
        final unit = credit.units
            .where((item) => item.type == UnitType.grossValue)
            .single;
        expect(unit.amount, gross, reason: file);
        expect(unit.currency, credit.currency, reason: file);
        expect(unit.forexCurrency, currency, reason: file);
        expect(unit.forexAmount, forex, reason: file);
      }
      expect(accountBalance(client.accounts.single), amount, reason: file);
    }

    void expectCash(
      String file, {
      required AccountTransactionType type,
      required int amount,
      required DateTime date,
      String currency = 'EUR',
      String? note,
    }) {
      final client = load(file);
      final credit = client.accounts.single.transactions.single;
      expect(client.accounts.single.currency, currency, reason: file);
      expect(credit.type, type, reason: file);
      expect(credit.amount, amount, reason: file);
      expect(credit.date, date, reason: file);
      if (note != null) expect(credit.note, note, reason: file);
      final signed = type == AccountTransactionType.removal ? -amount : amount;
      expect(accountBalance(client.accounts.single), signed, reason: file);
    }

    expectTrade(
      'commerzbank_kauf01.txt',
      index: 0,
      type: PortfolioTransactionType.buy,
      isin: null,
      wkn: 'A0RPWH',
      name: 'i Shs III-Core MSCI World U.ETF Registered Shs USD (Acc)o.N.',
      shares: parseScaled('0.572', shareScale),
      amount: 2496,
      fees: 0,
      taxes: 0,
      date: DateTime.utc(2017, 4, 18),
    );
    expectTrade(
      'commerzbank_verkauf01.txt',
      index: 0,
      type: PortfolioTransactionType.sell,
      isin: null,
      wkn: 'A0M16S',
      name: 'Vermögens Management Balance Inhaber-Anteile A(EUR)o.N.',
      shares: parseScaled('10.195', shareScale),
      amount: 143913,
      fees: 0,
      taxes: 0,
      date: DateTime.utc(2021, 2, 17),
    );
    expectDividend(
      'commerzbank_dividende01.txt',
      isin: 'DE000A0J2060',
      wkn: 'A0J206',
      name: 'iShs-MSCI N . America UCITS ETF Bearer Shares (Dt.Zert.)o.N.',
      currency: 'USD',
      shares: 123 * shareFactor,
      amount: 12345,
      taxes: 0,
      date: DateTime.utc(2015, 6, 18),
    );
    expectTrade(
      'deutschebank_kauf01.txt',
      index: 0,
      type: PortfolioTransactionType.buy,
      isin: 'DE000BASF111',
      wkn: 'BASF11',
      name: 'BASF SE',
      shares: 19 * shareFactor,
      amount: 67550,
      fees: 790 + 200 + 60,
      taxes: 0,
      date: DateTime.utc(2015, 4, 2),
    );
    expectTrade(
      'deutschebank_verkauf01.txt',
      index: 0,
      type: PortfolioTransactionType.sell,
      isin: 'DE000BASF111',
      wkn: 'BASF11',
      name: 'BASF SE',
      shares: 61 * shareFactor,
      amount: 207471,
      fees: 790 + 200 + 60,
      taxes: 12294 + 676 + 123,
      date: DateTime.utc(2015, 4, 2),
    );
    expectDividend(
      'deutschebank_dividende01.txt',
      isin: 'US17275R1023',
      wkn: '878841',
      name: 'CISCO SYSTEMS INC.REGISTERED SHARES DL-,001',
      currency: 'USD',
      shares: 380 * shareFactor,
      amount: 6488,
      taxes: 871 + 47 + 1307,
      date: DateTime.utc(2014, 12, 15),
      exDate: DateTime.utc(2014, 12, 4),
    );
    expectTrade(
      'postbank_kauf01.txt',
      index: 0,
      type: PortfolioTransactionType.buy,
      isin: 'IE00BJ0KDQ92',
      wkn: 'A1XB5U',
      name: 'XTR.(IE) - MSCI WORLD REGISTERED SHARES 1C O.N.',
      shares: 158 * shareFactor,
      amount: 997818,
      fees: 3995 + 4 + 1182 + 65,
      taxes: 0,
      date: DateTime.utc(2020, 2, 4),
    );
    expectTrade(
      'postbank_kauf01.txt',
      index: 1,
      securityIndex: 1,
      type: PortfolioTransactionType.buy,
      isin: 'LU0635178014',
      wkn: 'ETF127',
      name: 'COMSTA.-MSCI EM.MKTS.TRN U.ETF INHABER-ANTEILE I O.N.',
      shares: 140 * shareFactor,
      amount: 606219,
      fees: 3995 + 4 + 715 + 65,
      taxes: 0,
      date: DateTime.utc(2020, 2, 4),
    );
    expectTrade(
      'postbank_verkauf01.txt',
      index: 0,
      type: PortfolioTransactionType.sell,
      isin: 'IE00BF2B0K52',
      wkn: 'A2DTF1',
      name: 'FRAN.LIBERTYQ EM.MAR.EQ.UC.ETF REGISTERED SHARES USD ACC.O.N.',
      shares: 137 * shareFactor,
      amount: 314158,
      fees: 2995 + 2,
      taxes: 0,
      date: DateTime.utc(2021, 3, 11),
    );
    expectDividend(
      'postbank_dividende01.txt',
      isin: 'US4781601046',
      wkn: '853260',
      name: 'JOHNSON & JOHNSON SHARES REGISTERED SHARES DL 1',
      currency: 'USD',
      shares: 12 * shareFactor,
      amount: 864,
      taxes: 153,
      date: DateTime.utc(2021, 3, 9),
      exDate: DateTime.utc(2021, 2, 22),
    );
    expectTrade(
      'onvista_kauf01.txt',
      index: 0,
      type: PortfolioTransactionType.buy,
      isin: 'DE0008490962',
      name: 'DWS Deutschland Inhaber-Anteile LC',
      shares: parseScaled('0.7445', shareScale),
      amount: 15001,
      fees: 100,
      taxes: 0,
      date: DateTime.utc(2019, 8, 15),
    );
    expectTrade(
      'onvista_verkauf01.txt',
      index: 0,
      type: PortfolioTransactionType.sell,
      isin: 'DE000A0Z23Q5',
      name: 'adesso AG Inhaber-Aktien o.N.',
      shares: 20 * shareFactor,
      amount: 62349,
      fees: 500,
      taxes: 143 + 8,
      date: DateTime.utc(2016, 9, 2),
    );
    expectTrade(
      'onvista_verkauf01.txt',
      index: 1,
      type: PortfolioTransactionType.sell,
      isin: 'DE000A0Z23Q5',
      name: 'adesso AG Inhaber-Aktien o.N.',
      shares: 80 * shareFactor,
      amount: 250847,
      fees: 150,
      taxes: 951 + 52,
      date: DateTime.utc(2016, 9, 2),
    );
    expectDividend(
      'onvista_dividende01.txt',
      isin: 'DE000CBK1001',
      name: 'Commerzbank AG Inhaber-Aktien o.N.',
      shares: 50 * shareFactor,
      amount: 1000,
      taxes: 0,
      date: DateTime.utc(2016, 4, 21),
      exDate: DateTime.utc(2016, 4, 21),
    );
    expectTrade(
      'baaderbank_kauf01.txt',
      index: 0,
      type: PortfolioTransactionType.buy,
      isin: 'IE0032895942',
      wkn: '911950',
      name: 'iShs DL Corp Bond UCITS ETF Registered Shares o.N.',
      shares: 2 * shareFactor,
      amount: 20895,
      fees: 21,
      taxes: 0,
      date: DateTime.utc(2017, 3, 20),
    );
    expectTrade(
      'baaderbank_verkauf01.txt',
      index: 0,
      type: PortfolioTransactionType.sell,
      isin: 'LU0446734526',
      wkn: 'A0X97T',
      name: 'UBS-ETF-UBS-ETF MSCI Pa.(ExJ.) Inhaber-Anteile A o.N.',
      shares: 2 * shareFactor,
      amount: 7592,
      fees: 8,
      taxes: 0,
      date: DateTime.utc(2017, 5, 10),
    );
    expectDividend(
      'baaderbank_dividende01.txt',
      isin: 'FR0000130577',
      wkn: '859386',
      name: 'Publicis Groupe S.A.',
      shares: 57 * shareFactor,
      amount: 6822,
      taxes: 1360 + 122 + 75 + 3021,
      date: DateTime.utc(2021, 7, 6),
      exDate: DateTime.utc(2021, 6, 15),
    );
    expectTrade(
      'dab_kauf01.txt',
      index: 0,
      type: PortfolioTransactionType.buy,
      isin: 'LU0360863863',
      name: 'ARERO - Der Weltfonds Inhaber-Anteile o.N.',
      shares: parseScaled('0.9192', shareScale),
      amount: 15000,
      fees: 0,
      taxes: 0,
      date: DateTime.utc(2015, 1, 6),
    );
    expectTrade(
      'dab_verkauf01.txt',
      index: 0,
      type: PortfolioTransactionType.sell,
      isin: 'LU0392495700',
      name: 'ComStage-MSCI USA TRN UCIT.ETF Inhaber-Anteile I o.N.',
      shares: 43 * shareFactor,
      amount: 199412,
      fees: 1009,
      taxes: 4588 + 252 + 412,
      date: DateTime.utc(2015, 12, 23),
    );
    expectDividend(
      'dab_dividende01.txt',
      isin: 'DE0005660104',
      name: 'EUWAX AG Inhaber-Aktien o.N.',
      shares: 100 * shareFactor,
      amount: 32600,
      taxes: 0,
      date: DateTime.utc(2014, 7, 2),
      exDate: DateTime.utc(2014, 7, 2),
    );
    expectTrade(
      'genobroker_kauf01.txt',
      index: 0,
      type: PortfolioTransactionType.buy,
      isin: 'FR001400IRI9',
      wkn: 'A3EJEH',
      name: 'Carbios SA Anrechte Aktie',
      shares: 30 * shareFactor,
      amount: 96747,
      fees: 3295 + 560 + 252,
      taxes: 0,
      date: DateTime.utc(2023, 6, 30),
    );
    expectTrade(
      'genobroker_verkauf01.txt',
      index: 0,
      type: PortfolioTransactionType.sell,
      isin: 'CA84678A5089',
      wkn: 'A3EHTZ',
      name: 'SPARTAN DELTA CORP. REGISTERED SHARES NEW O.N.',
      shares: 2100 * shareFactor,
      amount: 631937,
      fees: 1203 + 10,
      taxes: 0,
      date: DateTime.utc(2023, 7, 25),
    );
    expectDividend(
      'genobroker_dividende01.txt',
      isin: 'DE000A0LAUP1',
      wkn: 'A0LAUP',
      name: 'CROPENERGIES AG INHABER-AKTIEN O.N.',
      shares: 1000 * shareFactor,
      amount: 44594,
      taxes: 1587 + 14603 + 803,
      date: DateTime.utc(2023, 7, 14),
      exDate: DateTime.utc(2023, 7, 12),
    );
    expectTrade(
      'tradegate_kauf01.txt',
      index: 0,
      type: PortfolioTransactionType.buy,
      isin: 'IE00BM67HN09',
      wkn: 'A113FG',
      name: 'Xtr.(IE)-MSCI Wrld Con.Staples Registered Shares 1C USD o.N.',
      shares: 3 * shareFactor,
      amount: 12975,
      fees: 0,
      taxes: 0,
      date: DateTime.utc(2024, 6, 4),
    );
    expectTrade(
      'tradegate_kauf02.txt',
      index: 0,
      type: PortfolioTransactionType.buy,
      isin: 'XS2819844387',
      wkn: 'A4AGV3',
      name: 'WisdomTree Multi Ass.Iss.PLC ETP 30.11.62 WTI 3xShort',
      shares: 1560 * shareFactor,
      amount: 3018600,
      fees: 0,
      taxes: 0,
      date: DateTime.utc(2026, 2, 19),
    );
    expectTrade(
      'tradegate_kauf03.txt',
      index: 0,
      type: PortfolioTransactionType.buy,
      isin: 'IE0005AJA0P1',
      wkn: 'A41L70',
      name: 'Legal&General ETF-Gl.Qual.Div. Reg.Shs USD Dis. oN',
      shares: parseScaled('2.673510', shareScale),
      amount: 2500,
      fees: 0,
      taxes: 0,
      date: DateTime.utc(2026, 5, 27),
    );
    expectTrade(
      'tradegate_verkauf01.txt',
      index: 0,
      type: PortfolioTransactionType.sell,
      isin: 'IE00BM67HN09',
      wkn: 'A113FG',
      name: 'Xtr.(IE)-MSCI Wrld Con.Staples Registered Shares 1C USD o.N.',
      shares: 3 * shareFactor,
      amount: 13075,
      fees: 0,
      taxes: 22 + 1,
      date: DateTime.utc(2024, 6, 5),
    );
    expectTrade(
      'tradegate_verkauf02.txt',
      index: 0,
      type: PortfolioTransactionType.sell,
      isin: 'IE00BVZ6SP04',
      wkn: 'A14PHG',
      name: 'PFI ETFs-EO Sh.Mat.UC.ETF Registered Shares EUR Acc.o.N.',
      shares: 10 * shareFactor,
      amount: 102840,
      fees: 0,
      taxes: 24 + 1 + 2,
      date: DateTime.utc(2024, 11, 13),
    );
    expectDividend(
      'tradegate_dividende01.txt',
      isin: 'IE00BZ163G84',
      wkn: 'A143JK',
      name: 'Vanguard EUR Corp.Bond U.ETF Registered Shares EUR Dis.oN',
      shares: 76 * shareFactor,
      amount: 716,
      taxes: 243 + 13,
      date: DateTime.utc(2024, 6, 26),
      exDate: DateTime.utc(2024, 6, 13),
      note: 'Order-/Ref.nr. 9876543',
    );
    expectDividend(
      'tradegate_dividende02.txt',
      isin: 'IE00BZ163L38',
      wkn: 'A143JQ',
      name: 'Vang.USD Em.Mkts Gov.Bd U.ETF Registered Shares USD Dis.oN',
      currency: 'USD',
      shares: 59 * shareFactor,
      amount: 721,
      taxes: 245 + 13,
      date: DateTime.utc(2024, 9, 25),
      exDate: DateTime.utc(2024, 9, 12),
      note: 'Order-/Ref.nr. 9876543',
      gross: 979,
      forex: 1096,
    );
    expectDividend(
      'tradegate_dividende03.txt',
      isin: 'IE000S9YS762',
      wkn: 'A3D7VW',
      name: 'Linde plc Registered Shares EO -,001',
      currency: 'USD',
      shares: 3 * shareFactor,
      amount: 281,
      taxes: 95 + 5,
      date: DateTime.utc(2025, 9, 18),
      exDate: DateTime.utc(2025, 9, 4),
      note: 'Order-/Ref.nr. 35894402',
      gross: 381,
      forex: 450,
    );
    expectDividend(
      'tradegate_dividende05.txt',
      isin: 'US0382221051',
      wkn: '865177',
      name: 'Applied Materials Inc. Registered Shares o.N.',
      currency: 'USD',
      shares: 6 * shareFactor,
      amount: 187,
      taxes: 33,
      date: DateTime.utc(2025, 3, 13),
      exDate: DateTime.utc(2025, 2, 20),
      note: 'Order-/Ref.nr. 35894402',
      gross: 220,
      forex: 240,
    );
    expectCash(
      'tradegate_kontoauszug01.txt',
      type: AccountTransactionType.deposit,
      amount: 7500,
      date: DateTime.utc(2024, 12, 9),
      note: 'Ref.nr. 9668834',
    );
    expectCash(
      'tradegate_kontoauszug02.txt',
      type: AccountTransactionType.removal,
      amount: 1072,
      date: DateTime.utc(2026, 3, 2),
      note: 'Ref.nr. 38063139',
    );
    expectTrade(
      'revolut_buy01.txt',
      index: 0,
      type: PortfolioTransactionType.buy,
      isin: 'IE00BFY0GT14',
      ticker: 'SPPW',
      currency: 'EUR',
      name: 'SPDR MSCI World UCITS ETF (Acc)',
      shares: parseScaled('2.61848651', shareScale),
      amount: 10000,
      fees: 0,
      taxes: 0,
      date: DateTime.utc(2025, 1, 6),
    );
    expectTrade(
      'revolut_sell01.txt',
      index: 0,
      type: PortfolioTransactionType.sell,
      isin: 'US88160R1014',
      ticker: 'TSLA',
      currency: 'USD',
      name: 'Tesla',
      shares: parseScaled('2.1451261', shareScale),
      amount: 116612,
      fees: 2,
      taxes: 0,
      date: DateTime.utc(2021, 11, 3),
    );
    expectTrade(
      'swissquote_kauf01.txt',
      index: 0,
      type: PortfolioTransactionType.buy,
      isin: 'US0378331005',
      currency: 'USD',
      name: 'APPLE ORD',
      shares: 15 * shareFactor,
      amount: 290060,
      fees: 85,
      taxes: 475,
      date: DateTime.utc(2019, 8, 5),
    );
    expectTrade(
      'swissquote_verkauf01.txt',
      index: 0,
      type: PortfolioTransactionType.sell,
      isin: 'CH0363463438',
      currency: 'CHF',
      name: 'IDORSIA N',
      shares: 322 * shareFactor,
      amount: 819870,
      fees: 3085 + 100,
      taxes: 620,
      date: DateTime.utc(2018, 2, 5),
    );
    expectDividend(
      'swissquote_dividende01.txt',
      isin: 'US41753F1093',
      currency: 'USD',
      name: 'HARVEST CAPITAL CREDIT ORD',
      shares: 350 * shareFactor,
      amount: 1960,
      taxes: 420 + 420,
      date: DateTime.utc(2019, 6, 27),
      note: 'Referenz: 32484929',
    );
    expectDividend(
      'swissquote_dividende12.txt',
      isin: 'SE0015811955',
      wkn: '111465893',
      currency: 'SEK',
      name: 'INVESTOR ORD',
      shares: 175 * shareFactor,
      amount: 3887,
      taxes: 1666,
      date: DateTime.utc(2025, 5, 14),
      note: 'Referenz: 847092627',
      gross: 5553,
      forex: 65625,
    );
    expectCash(
      'swissquote_zahlung01.txt',
      type: AccountTransactionType.deposit,
      amount: 100000,
      date: DateTime.utc(2022, 10, 27),
    );
    expectTrade(
      'postfinance_kauf01.txt',
      index: 0,
      type: PortfolioTransactionType.buy,
      isin: 'NL0000009355',
      currency: 'EUR',
      name: 'UNILEVER DUTCH CERT',
      shares: 60 * shareFactor,
      amount: 285024,
      fees: 858,
      taxes: 426,
      date: DateTime.utc(2018, 9, 25),
    );
    expectTrade(
      'postfinance_verkauf01.txt',
      index: 0,
      type: PortfolioTransactionType.sell,
      isin: 'IE00BD4TYL27',
      currency: 'CHF',
      name: 'UBSETF MSCI USA hdg to CHF',
      shares: 308 * shareFactor,
      amount: 746750,
      fees: 260,
      taxes: 1120,
      date: DateTime.utc(2018, 9, 20),
    );
    expectDividend(
      'postfinance_dividende01.txt',
      isin: 'NL0000009355',
      currency: 'EUR',
      name: 'UNILEVER DUTCH CERT',
      shares: 60 * shareFactor,
      amount: 2093,
      taxes: 369,
      date: DateTime.utc(2019, 6, 5),
    );
    expectTrade(
      'ubs_kauf01.txt',
      index: 0,
      type: PortfolioTransactionType.buy,
      isin: 'LU0950674175',
      wkn: '21966836',
      currency: 'USD',
      name: 'UBS (Lux) Fund Solutions - MSCI Emerging Markets UCITS ETF',
      shares: 450 * shareFactor,
      amount: 491995,
      fees: 734 + 2201,
      taxes: 0,
      date: DateTime.utc(2022, 3, 8),
    );
    expectTrade(
      'ubs_verkauf01.txt',
      index: 0,
      type: PortfolioTransactionType.sell,
      isin: 'IE00BX7RRJ27',
      wkn: '29134652',
      currency: 'USD',
      name: 'UBS (Irl) ETF Plc - Factor MSCI USA Quality UCITS ETF',
      shares: 265 * shareFactor,
      amount: 1105004,
      fees: 1668 + 5003,
      taxes: 0,
      date: DateTime.utc(2021, 11, 29),
    );
    expectDividend(
      'ubs_dividende01.txt',
      isin: 'US6541061031',
      wkn: '957150',
      ticker: 'NKE',
      currency: 'USD',
      name: 'AKT -B- NIKE INC.',
      shares: 20 * shareFactor,
      amount: 385,
      taxes: 165,
      date: DateTime.utc(2021, 12, 28),
      exDate: DateTime.utc(2021, 12, 3),
      note: 'Auftrags-Nr. 3256654',
      gross: 550,
      forex: 610,
    );
    expectDividend(
      'ubs_dividende02.txt',
      isin: 'GB00BP6MXD84',
      wkn: '115606002',
      ticker: 'SHEL',
      currency: 'EUR',
      name: 'N-AKT SHELL PLC',
      shares: 546 * shareFactor,
      amount: 15564,
      taxes: 0,
      date: DateTime.utc(2023, 12, 20),
      exDate: DateTime.utc(2023, 11, 16),
      note: 'Auftrags-Nr. 4083256 | FX-Marge: 2.62 CHF',
      gross: 15564,
      forex: 16762,
    );
    expectTrade(
      'neon_buy01.txt',
      index: 0,
      type: PortfolioTransactionType.buy,
      wkn: '39462806',
      currency: 'CHF',
      name: 'Sc Inv.II Mo.Re.Opp',
      shares: parseScaled('0.102347', shareScale),
      amount: 1000,
      fees: 0,
      taxes: 0,
      date: DateTime.utc(2025, 11, 24),
    );
    expectTrade(
      'neon_buy01.txt',
      index: 1,
      securityIndex: 1,
      type: PortfolioTransactionType.buy,
      wkn: '21580471',
      currency: 'CHF',
      name: 'Sc Ind EqLar Cap CH',
      shares: parseScaled('2.657624', shareScale),
      amount: 48000,
      fees: 0,
      taxes: 0,
      date: DateTime.utc(2025, 11, 24),
    );
    expectTrade(
      'neon_buy01.txt',
      index: 2,
      securityIndex: 2,
      type: PortfolioTransactionType.buy,
      wkn: '13250189',
      currency: 'CHF',
      name: 'Sc Eq S&Mid Caps CH',
      shares: parseScaled('0.351181', shareScale),
      amount: 12000,
      fees: 0,
      taxes: 0,
      date: DateTime.utc(2025, 11, 24),
    );
    expectTrade(
      'neon_sell01.txt',
      index: 0,
      type: PortfolioTransactionType.sell,
      wkn: '11704490',
      currency: 'CHF',
      name: 'Sc Ind Eq Wo.ex.CH',
      shares: parseScaled('0.000439', shareScale),
      amount: 15,
      fees: 0,
      taxes: 0,
      date: DateTime.utc(2025, 12, 4),
    );
    expectTrade(
      'neon_sell01.txt',
      index: 3,
      securityIndex: 3,
      type: PortfolioTransactionType.sell,
      wkn: '21580471',
      currency: 'CHF',
      name: 'Sc Ind EqLar Cap CH',
      shares: parseScaled('0.001239', shareScale),
      amount: 23,
      fees: 0,
      taxes: 0,
      date: DateTime.utc(2025, 12, 4),
    );
    expectCash(
      'degiro_kontoauszug01.txt',
      type: AccountTransactionType.deposit,
      amount: 35000,
      date: DateTime.utc(2017, 8, 2),
    );
    expectDividend(
      'degiro_dividende01.txt',
      isin: 'GB00B03MLX29',
      currency: 'EUR',
      name: 'ROYAL DUTCH SHELLA',
      shares: 20 * shareFactor,
      amount: 241,
      taxes: 43,
      date: DateTime.utc(2020, 6, 22),
      exDate: DateTime.utc(2020, 5, 14),
    );
    final overview = load('degiro_uebersicht01.txt');
    expect(overview.securities, hasLength(17));
    final holdings = overview.portfolios.single.transactions;
    expect(
      holdings.where((tx) => tx.type == PortfolioTransactionType.buy).length,
      19,
    );
    expect(
      holdings.where((tx) => tx.type == PortfolioTransactionType.sell).length,
      9,
    );
    expect(
      holdings
          .where((tx) => tx.type == PortfolioTransactionType.deliveryOutbound)
          .length,
      4,
    );
    PortfolioTransaction tradeOf({
      required PortfolioTransactionType type,
      required String isin,
      required int shares,
      required int amount,
    }) {
      return holdings.firstWhere((tx) {
        final security = overview.securities
            .where((item) => item.uuid == tx.securityId)
            .firstOrNull;
        return tx.type == type &&
            security?.isin == isin &&
            tx.shares == shares &&
            tx.amount == amount;
      });
    }

    final sale = tradeOf(
      type: PortfolioTransactionType.sell,
      isin: 'DE000C21EMZ1',
      shares: 3 * shareFactor,
      amount: 44730,
    );
    expect(sale.date, DateTime.utc(2019, 3, 29, 12, 18));
    expect(sale.unitSum(UnitType.fee), 270);
    final buy = tradeOf(
      type: PortfolioTransactionType.buy,
      isin: 'DE000C25KFF5',
      shares: 2 * shareFactor,
      amount: 13280,
    );
    expect(buy.date, DateTime.utc(2019, 2, 8, 10, 54));
    expect(buy.unitSum(UnitType.fee), 180);
    final expired = tradeOf(
      type: PortfolioTransactionType.deliveryOutbound,
      isin: 'DE000C25KFE8',
      shares: 3 * shareFactor,
      amount: 0,
    );
    expect(expired.date, DateTime.utc(2019, 2, 8, 13, 27));

    void expectSaxo(
      String file, {
      required String name,
      required String isin,
      required String ticker,
      required DateTime date,
      required int shares,
      required int amount,
      required int fees,
      required int taxes,
      required int gross,
      required int forex,
      required String note,
    }) {
      final client = load(file);
      final security = client.securities.single;
      final trade = client.portfolios.single.transactions.single;
      expect(security.name, name, reason: file);
      expect(security.isin, isin, reason: file);
      expect(security.tickerSymbol, ticker, reason: file);
      expect(security.currency, 'USD', reason: file);
      expect(trade.type, PortfolioTransactionType.buy, reason: file);
      expect(trade.date, date, reason: file);
      expect(trade.shares, shares, reason: file);
      expect(trade.amount, amount, reason: file);
      expect(trade.currency, 'CHF', reason: file);
      expect(trade.note, note, reason: file);
      expect(trade.unitSum(UnitType.fee), fees, reason: file);
      expect(trade.unitSum(UnitType.tax), taxes, reason: file);
      final unit = trade.units
          .where((item) => item.type == UnitType.grossValue)
          .single;
      expect(unit.currency, 'CHF', reason: file);
      expect(unit.amount, gross, reason: file);
      expect(unit.forexCurrency, 'USD', reason: file);
      expect(unit.forexAmount, forex, reason: file);
    }

    expectSaxo(
      'saxo_kauf01.txt',
      name: 'iShares Core MSCI World UCITS ETF',
      isin: 'IE00B4L5Y983',
      ticker: 'SWDA',
      date: DateTime.utc(2024, 12, 5, 11, 21, 27),
      shares: 49 * shareFactor,
      amount: 486943,
      fees: 1214,
      taxes: 727,
      gross: 485002,
      forex: 546677,
      note: 'Order-ID 5236807355 | Trade-ID 6093088529',
    );
    expectSaxo(
      'saxo_kauf02.txt',
      name: 'iShares Core MSCI World UCITS ETF',
      isin: 'IE00B4L5Y983',
      ticker: 'SWDA',
      date: DateTime.utc(2024, 12, 5, 11, 21, 27),
      shares: 49 * shareFactor,
      amount: 486943,
      fees: 1214,
      taxes: 727,
      gross: 485002,
      forex: 546677,
      note: 'Order-ID 5236807355 | Trade-ID 6093088529',
    );
    expectSaxo(
      'saxo_kauf03.txt',
      name: 'iShares Core MSCI World UCITS ETF',
      isin: 'IE00B4L5Y983',
      ticker: 'SWDA',
      date: DateTime.utc(2025, 2, 5, 10, 35),
      shares: 214 * shareFactor,
      amount: 2148086,
      fees: 5356,
      taxes: 3209,
      gross: 2139521,
      forex: 2365507,
      note: 'Order-ID 5253341230 | Trade-ID 6154473459',
    );
    expectSaxo(
      'saxo_kauf04.txt',
      name: 'Alphabet Inc. - A Share',
      isin: 'US02079K3059',
      ticker: 'GOOGL',
      date: DateTime.utc(2025, 4, 7, 19, 0, 21),
      shares: 15 * shareFactor,
      amount: 190360,
      fees: 627,
      taxes: 284,
      gross: 189449,
      forex: 220069,
      note: 'Order-ID 5555555555 | Trade-ID 6666666666',
    );

    void expectSaxoCash(
      String file, {
      required AccountTransactionType type,
      required int amount,
      required String currency,
      required DateTime date,
      required String note,
    }) {
      final client = load(file);
      final credit = client.accounts.single.transactions.single;
      expect(client.accounts.single.currency, currency, reason: file);
      expect(credit.type, type, reason: file);
      expect(credit.amount, amount, reason: file);
      expect(credit.date, date, reason: file);
      expect(credit.note, note, reason: file);
      final signed = type == AccountTransactionType.removal ? -amount : amount;
      expect(accountBalance(client.accounts.single), signed, reason: file);
    }

    expectSaxoCash(
      'saxo_cashtransfer01.txt',
      type: AccountTransactionType.deposit,
      amount: 460000,
      currency: 'CHF',
      date: DateTime.utc(2024, 11, 28),
      note: '39482097030',
    );
    expectSaxoCash(
      'saxo_cashtransfer02.txt',
      type: AccountTransactionType.deposit,
      amount: 1000,
      currency: 'EUR',
      date: DateTime.utc(2025, 6, 20),
      note: '45108148786',
    );
    expectSaxoCash(
      'saxo_cashtransfer03.txt',
      type: AccountTransactionType.deposit,
      amount: 8520765,
      currency: 'PLN',
      date: DateTime.utc(2025, 6, 16),
      note: '44951434298',
    );
    expectSaxoCash(
      'saxo_cashtransfer04.txt',
      type: AccountTransactionType.removal,
      amount: 300000,
      currency: 'EUR',
      date: DateTime.utc(2025, 8, 18),
      note: '46769031349',
    );
    expectSaxoCash(
      'saxo_cashtransfer05.txt',
      type: AccountTransactionType.deposit,
      amount: 100000,
      currency: 'CHF',
      date: DateTime.utc(2025, 12, 31),
      note: '50893905564',
    );
  });
}

ImportResult _import(String name) {
  final bytes = File('assets/samples/$name').readAsBytesSync();
  return importPortfolioBytes(bytes, name: name);
}

List<Assignment> _assignments(ClassificationNode node) {
  return [
    ...node.assignments,
    for (final child in node.children) ..._assignments(child),
  ];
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
    portfolio.transactions.add(
      PortfolioTransaction(
        uuid: 'b$day',
        date: DateTime.utc(2024, 1, day),
        currency: 'EUR',
        amount: buy.amount,
        shares: buy.shares,
        type: PortfolioTransactionType.buy,
        securityId: 'sec',
      ),
    );
    day++;
  }
  for (final sell in sells) {
    portfolio.transactions.add(
      PortfolioTransaction(
        uuid: 's$day',
        date: DateTime.utc(2024, 1, day),
        currency: 'EUR',
        amount: sell.amount,
        shares: sell.shares,
        type: PortfolioTransactionType.sell,
        securityId: 'sec',
      ),
    );
    day++;
  }
  return Client(
    securities: [security],
    accounts: [account],
    portfolios: [portfolio],
  );
}
