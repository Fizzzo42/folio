import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:folio_core/folio_core.dart';

void main() {
  test('a cash transfer moves the balance and leaves the total unchanged', () {
    final client = Client();
    final checking = addAccount(client, name: 'Checking', currency: 'EUR');
    final savings = addAccount(client, name: 'Savings', currency: 'EUR');
    addCashTransaction(
      client,
      account: checking,
      type: AccountTransactionType.deposit,
      date: DateTime.utc(2020, 1, 1),
      amount: 10000,
    );
    addAccountTransfer(
      client,
      source: checking,
      target: savings,
      date: DateTime.utc(2020, 1, 2),
      amount: 4000,
    );
    expect(accountBalance(checking), 6000);
    expect(accountBalance(savings), 4000);
    expect(
      portfolioTotal(client, ExchangeRates.empty(), currency: 'EUR'),
      10000,
    );
    expect(
      () => addAccountTransfer(
        client,
        source: checking,
        target: checking,
        date: DateTime.utc(2020, 1, 3),
        amount: 1,
      ),
      throwsA(isA<LedgerException>()),
    );
  });

  test('statement of assets matches the snapshot total and cash line', () {
    final client = _import('client_performance_snapshot.xml').client;
    final rates = ExchangeRates.empty();
    final statement = statementOfAssets(client, rates);
    expect(
      statement.total,
      portfolioTotal(client, rates, currency: client.baseCurrency),
    );
    final cash = statement.lines.singleWhere(
      (line) => line.name == 'Cash Account 1',
    );
    expect(cash.kind, 'cash');
    expect(cash.value, 101265);
    expect(
      statement.lines.every((line) => line.value == null || line.share != null),
      isTrue,
    );
    final share = statement.lines
        .where((line) => line.share != null)
        .fold<double>(0, (sum, line) => sum + line.share!);
    expect(share, closeTo(1, 1e-9));
  });

  test(
    'taxonomy targets follow the rebalancing weight of the classified total',
    () {
      final security = Security(uuid: 'sec', name: 'Widget', currency: 'EUR');
      security.prices.add(
        Price(date: DateTime.utc(2020, 1, 1), value: 10 * quoteFactor),
      );
      final account = Account(uuid: 'acc', name: 'Cash', currency: 'EUR');
      account.transactions.add(
        AccountTransaction(
          uuid: 'dep',
          date: DateTime.utc(2020, 1, 1),
          currency: 'EUR',
          amount: 15000,
          type: AccountTransactionType.deposit,
        ),
      );
      account.transactions.add(
        AccountTransaction(
          uuid: 'buy',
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
          uuid: 'buy-sec',
          date: DateTime.utc(2020, 1, 1),
          currency: 'EUR',
          amount: 10000,
          shares: 10 * shareFactor,
          type: PortfolioTransactionType.buy,
          securityId: 'sec',
        ),
      );
      final client = Client(
        securities: [security],
        accounts: [account],
        portfolios: [portfolio],
        taxonomies: [
          Taxonomy(
            id: 'tax',
            name: 'Asset classes',
            root: ClassificationNode(
              id: 'root',
              name: 'Portfolio',
              weight: classificationFullWeight,
              children: [
                ClassificationNode(
                  id: 'eq',
                  name: 'Equity',
                  weight: 6000,
                  assignments: [
                    Assignment(
                      investmentVehicleId: 'sec',
                      kind: 'security',
                      weight: classificationFullWeight,
                    ),
                  ],
                ),
                ClassificationNode(id: 'bo', name: 'Bonds', weight: 4000),
              ],
            ),
          ),
        ],
      );

      final report = taxonomyAllocation(
        client,
        client.taxonomies.single,
        ExchangeRates.empty(),
      );
      expect(report.total, 15000);
      expect(report.classification.actual, 10000);
      expect(report.classification.target, 10000);
      final equity = report.classification.children.firstWhere(
        (node) => node.name == 'Equity',
      );
      final bonds = report.classification.children.firstWhere(
        (node) => node.name == 'Bonds',
      );
      expect(equity.actual, 10000);
      expect(equity.target, 6000);
      expect(equity.delta, 4000);
      expect(bonds.actual, 0);
      expect(bonds.target, 4000);
      expect(bonds.delta, -4000);
      expect(report.unassigned.actual, 5000);
      expect(report.unassigned.target, 0);
      expect(report.slices.map((node) => node.name), ['Equity', 'Unassigned']);
    },
  );

  test('a one-cent position split in half rounds each side to one cent', () {
    final security = Security(uuid: 'sec', name: 'Cent', currency: 'EUR');
    security.prices.add(
      Price(date: DateTime.utc(2020, 1, 1), value: quoteFactor ~/ 100),
    );
    final portfolio = Portfolio(uuid: 'pf', name: 'Depot');
    portfolio.transactions.add(
      PortfolioTransaction(
        uuid: 'in',
        date: DateTime.utc(2020, 1, 1),
        currency: 'EUR',
        amount: 1,
        shares: shareFactor,
        type: PortfolioTransactionType.deliveryInbound,
        securityId: 'sec',
      ),
    );
    final client = Client(
      securities: [security],
      portfolios: [portfolio],
      taxonomies: [
        Taxonomy(
          id: 'tax',
          name: 'Split',
          root: ClassificationNode(
            id: 'root',
            name: 'Portfolio',
            weight: classificationFullWeight,
            assignments: [
              Assignment(
                investmentVehicleId: 'sec',
                kind: 'security',
                weight: 5000,
              ),
            ],
          ),
        ),
      ],
    );
    final report = taxonomyAllocation(
      client,
      client.taxonomies.single,
      ExchangeRates.empty(),
    );
    expect(report.classification.actual, 1);
    expect(report.unassigned.actual, 1);
  });

  test(
    'payments calendar keeps dividend gross and signs taxes and interest charges',
    () {
      final security = Security(uuid: 'sec', name: 'Widget', currency: 'EUR');
      final account = Account(uuid: 'acc', name: 'Cash', currency: 'EUR');
      account.transactions.add(
        AccountTransaction(
          uuid: 'div',
          date: DateTime.utc(2020, 3, 15),
          currency: 'EUR',
          amount: 10000,
          type: AccountTransactionType.dividends,
          securityId: 'sec',
          units: [
            TransactionUnit(type: UnitType.tax, currency: 'EUR', amount: 1000),
          ],
        ),
      );
      account.transactions.add(
        AccountTransaction(
          uuid: 'int',
          date: DateTime.utc(2020, 3, 20),
          currency: 'EUR',
          amount: 500,
          type: AccountTransactionType.interest,
        ),
      );
      account.transactions.add(
        AccountTransaction(
          uuid: 'chg',
          date: DateTime.utc(2020, 4, 1),
          currency: 'EUR',
          amount: 200,
          type: AccountTransactionType.interestCharge,
        ),
      );
      account.transactions.add(
        AccountTransaction(
          uuid: 'fee',
          date: DateTime.utc(2020, 5, 2),
          currency: 'EUR',
          amount: 50,
          type: AccountTransactionType.fees,
        ),
      );
      final client = Client(securities: [security], accounts: [account]);
      final rates = ExchangeRates.empty();

      final earnings = paymentCalendar(client, rates, year: 2020);
      expect(earnings.months[2], 11500);
      expect(earnings.months[3], -200);
      expect(
        earnings.lines.singleWhere((line) => line.name == 'Widget').months[2],
        11000,
      );
      expect(
        earnings.lines.singleWhere((line) => line.name == 'Cash').total,
        300,
      );

      final taxes = paymentCalendar(
        client,
        rates,
        year: 2020,
        mode: PaymentMode.taxes,
      );
      expect(taxes.total, -1000);
      expect(taxes.lines.single.name, 'Widget');

      final fees = paymentCalendar(
        client,
        rates,
        year: 2020,
        mode: PaymentMode.fees,
      );
      expect(fees.months[4], -50);
      expect(paymentYears(client), [2020]);
    },
  );

  test(
    'saving a quote replaces the same day and deleting it restores the previous latest',
    () {
      final security = Security(uuid: 'sec', name: 'Widget', currency: 'EUR');
      security.prices.add(
        Price(date: DateTime.utc(2020, 1, 1), value: 10 * quoteFactor),
      );
      security.latest = security.prices.single;
      final client = Client(securities: [security]);

      setQuote(
        client,
        security,
        date: DateTime.utc(2020, 1, 2),
        quote: 11 * quoteFactor,
      );
      setQuote(
        client,
        security,
        date: DateTime.utc(2020, 1, 2),
        quote: 12 * quoteFactor,
      );
      expect(security.prices, hasLength(2));
      expect(security.latest!.value, 12 * quoteFactor);

      removeQuote(client, security, DateTime.utc(2020, 1, 2));
      expect(security.prices, hasLength(1));
      expect(security.latest!.value, 10 * quoteFactor);
      expect(
        () => removeQuote(client, security, DateTime.utc(2020, 1, 2)),
        throwsA(isA<LedgerException>()),
      );
    },
  );

  test('classification fixture root target equals the classified value', () {
    final client = _import('classification_test_case.xml').client;
    final rates = ExchangeRates.empty();
    for (final taxonomy in client.taxonomies.where(
      (item) => item.root.weight == classificationFullWeight,
    )) {
      final report = taxonomyAllocation(client, taxonomy, rates);
      expect(
        report.classification.target,
        report.classification.actual,
        reason: taxonomy.name,
      );
    }
  });
}

ImportResult _import(String name) {
  final bytes = File('assets/samples/$name').readAsBytesSync();
  return importPortfolioBytes(bytes, name: name);
}
