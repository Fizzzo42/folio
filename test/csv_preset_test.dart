import 'package:flutter_test/flutter_test.dart';
import 'package:folio_core/folio_core.dart';

void main() {
  test('security attributes stay separate from the note column', () {
    final client = Client(
      attributeTypes: [
        AttributeType(
          id: 'note',
          name: 'Rating',
          columnLabel: 'Rating',
          target: 'Security',
          converterClass:
              r'name.abuchen.portfolio.model.AttributeType$StringConverter',
        ),
        AttributeType(
          id: 'ter',
          name: 'TER',
          target: 'Security',
          converterClass:
              r'name.abuchen.portfolio.model.AttributeType$PercentConverter',
        ),
        AttributeType(
          id: 'logo',
          name: 'MyLogo',
          target: 'Security',
          converterClass:
              r'name.abuchen.portfolio.model.AttributeType$ImageConverter',
        ),
      ],
    );
    importBrokerCsv(
      client,
      'ISIN,Security Name,Note,Rating,TER,MyLogo\n'
      'DE0007164600,SAP SE,a note,A,1.25,picture\n',
    );
    final security = client.securities.single;
    expect(security.note, 'a note');
    expect(security.attributes['note'], 'A');
    expect(security.attributes['ter'], 'double:0.0125');
    expect(security.attributes.containsKey('logo'), isFalse);

    importBrokerCsv(
      client,
      'ISIN,Security Name,Note,Rating,TER\n'
      'DE0007164600,SAP SE,a note,,\n',
    );
    expect(security.attributes['note'], 'A');
    expect(security.attributes['ter'], 'double:0.0125');
  });

  test('a bad percent attribute rejects the row', () {
    final client = Client(
      attributeTypes: [
        AttributeType(
          id: 'ter',
          name: 'TER',
          target: 'Security',
          converterClass:
              r'name.abuchen.portfolio.model.AttributeType$PercentConverter',
        ),
      ],
    );
    expect(
      () => importBrokerCsv(
        client,
        'ISIN,Security Name,TER\nDE0007164600,SAP SE,not-a-number\n',
      ),
      throwsA(isA<CsvImportException>()),
    );
    expect(client.securities, isEmpty);
  });

  test('comdirect Musterdepot preset books the purchase and the quote', () {
    final client = Client();
    importBrokerCsv(
      client,
      'ignore\nignore\nignore\nignore\nignore\n'
      'Stück/Nom.;Bezeichnung;WKN;Typ;Währung;Akt. Kurs;Diff. abs.;Diff. %;Wert in EUR;Diff. abs.;Diff. %;Datum;Zeit;Börse;Kaufkurs in EUR;Kaufdatum;Kaufwert in EUR;Limit+;Limit-\n'
      '1,5;SAP;716460;Aktie;EUR;100,00;0;0;0;0;0;02.01.15;10:00;Xetra;90,00;01.01.15;150,00;;\n',
    );
    final security = client.securities.single;
    expect(security.name, 'SAP');
    expect(security.wkn, '716460');
    expect(security.latest!.date, DateTime.utc(2015, 1, 2));
    expect(security.latest!.value, 100 * quoteFactor);
    final trade = client.portfolios.single.transactions.single;
    expect(trade.type, PortfolioTransactionType.buy);
    expect(trade.date, DateTime.utc(2015, 1, 1));
    expect(trade.shares, (1.5 * shareFactor).round());
    expect(trade.amount, 15000);
  });

  test('Finpension preset books a deposit and a buy', () {
    final client = Client();
    importBrokerCsv(
      client,
      'Date;Category;Asset Name;ISIN;Number of Shares;Asset Currency;Currency Rate;Asset Price in CHF;Cash Flow;Balance\n'
      '2020-03-01;Deposit;;;;CHF;;;250.00;250.00\n'
      '2020-03-02;Buy;World;IE00B4L5Y983;1.5;CHF;;;100.00;\n',
    );
    final deposit = client.accounts.single.transactions.firstWhere(
      (tx) => tx.type == AccountTransactionType.deposit,
    );
    expect(deposit.amount, 25000);
    expect(deposit.currency, 'CHF');
    final buy = client.portfolios.single.transactions.single;
    expect(buy.securityId, client.securities.single.uuid);
    expect(client.securities.single.isin, 'IE00B4L5Y983');
    expect(buy.shares, (1.5 * shareFactor).round());
    expect(buy.amount, 10000);
    expect(buy.date, DateTime.utc(2020, 3, 2));
  });

  test('headerless presets match by column count and a signed amount', () {
    final watchlist = Client();
    importBrokerCsv(
      watchlist,
      'ignored header\n'
      '10,00;12,50;1.250,00;15.03.2024;SAP SE;100;0;0;120,00;0;0;10:00;15.03.2024;716460;XETRA;EUR;extra\n',
    );
    final security = watchlist.securities.single;
    expect(security.name, 'SAP SE');
    expect(security.wkn, '716460');
    final buy = watchlist.portfolios.single.transactions.single;
    expect(buy.type, PortfolioTransactionType.buy);
    expect(buy.shares, 10 * shareFactor);
    expect(buy.amount, 125000);
    expect(buy.date, DateTime.utc(2024, 3, 15));

    final bank = Client();
    importBrokerCsv(
      bank,
      '02.04.2024;Gehalt;2.500,00\n'
      '03.04.2024;Miete;-800,00\n',
    );
    final cash = bank.accounts.single.transactions;
    expect(cash, hasLength(2));
    expect(cash[0].type, AccountTransactionType.deposit);
    expect(cash[0].amount, 250000);
    expect(cash[0].date, DateTime.utc(2024, 4, 2));
    expect(cash[0].note, 'Gehalt');
    expect(cash[1].type, AccountTransactionType.removal);
    expect(cash[1].amount, 80000);
    expect(cash[1].date, DateTime.utc(2024, 4, 3));
    expect(cash[1].note, 'Miete');
  });
}
