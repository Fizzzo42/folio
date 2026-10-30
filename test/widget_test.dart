import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:folio/main.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<void> launch(WidgetTester tester, Size size) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(const FolioApp());
    // The ECB history is large enough that the test binding only finishes
    // reading it on the real event loop.
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(seconds: 8)),
    );
    await tester.pumpAndSettle();
    if (find.text('Continue').evaluate().isNotEmpty) {
      await tester.tap(find.text('Continue'));
      await tester.pumpAndSettle();
    }
    if (find.text('Try the demo').evaluate().isNotEmpty) {
      await tester.tap(find.text('Try the demo'));
      await tester.pumpAndSettle();
    }
  }

  Future<void> open(WidgetTester tester, String label) async {
    const insights = {'Assets', 'Allocation', 'Payments', 'Trades'};
    const book = {'Accounts', 'Securities', 'Prices', 'Structure'};
    if (insights.contains(label)) {
      await tester.tap(find.text('Insights').first);
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(find.text(label), 240);
    } else if (book.contains(label)) {
      await tester.tap(find.text('More').first);
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(find.text(label), 240);
    } else if (label == 'Holdings') {
      await tester.tap(find.text('Home').first);
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(find.text('Holdings'), 240);
    }
    await tester.tap(find.text(label).first);
    await tester.pumpAndSettle();
  }

  testWidgets('sample portfolio shows cash, holdings, and a security quote', (
    tester,
  ) async {
    await launch(tester, const Size(1280, 900));

    expect(find.textContaining('performance snapshot'), findsWidgets);
    expect(find.text('1,012.65'), findsOneWidget);

    await tester.scrollUntilVisible(find.textContaining('BASF'), 400);
    expect(find.textContaining('BASF'), findsWidgets);

    await open(tester, 'Holdings');
    expect(find.textContaining('moving average'), findsOneWidget);
    expect(find.textContaining('14.00'), findsWidgets);
    expect(find.textContaining('APPLE'), findsWidgets);

    await tester.tap(find.textContaining('BASF').first);
    await tester.pumpAndSettle();
    expect(find.textContaining('prices'), findsOneWidget);
    await tester.tap(find.text('Close'));
    await tester.pumpAndSettle();

    await open(tester, 'Securities');
    await tester.enterText(find.byType(TextField), 'APPLE');
    await tester.pump();
    expect(find.textContaining('APPLE'), findsWidgets);
    expect(find.textContaining('BASF'), findsNothing);

    await open(tester, 'Assets');
    expect(find.text('Statement of assets'), findsOneWidget);
    expect(find.text('Cash Account 1'), findsOneWidget);

    await open(tester, 'Payments');
    expect(find.text('Payments'), findsWidgets);
    expect(find.text('Dividends'), findsOneWidget);

    await open(tester, 'Trades');
    expect(find.textContaining('oldest of those lots'), findsOneWidget);
    expect(find.textContaining('APPLE'), findsWidgets);
    expect(find.text('USD -20.40'), findsOneWidget);
    expect(find.text('USD -4.90'), findsOneWidget);
    await tester.tap(find.text('Moving average'));
    await tester.pumpAndSettle();
    expect(find.text('USD -20.40'), findsOneWidget);

    await open(tester, 'Prices');
    expect(find.text('Historical prices'), findsOneWidget);
    expect(find.text('Save price'), findsOneWidget);
  });

  testWidgets('a recorded deposit increases the cash balance', (tester) async {
    await launch(tester, const Size(1280, 900));

    await tester.tap(find.byTooltip('Record'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).first, '100');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();

    expect(find.text('1,112.65'), findsOneWidget);
  });

  testWidgets('protobuf sample shows the booked dividend', (tester) async {
    await launch(tester, const Size(1280, 900));

    await tester.tap(find.byTooltip('More'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Samples'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Protobuf dividend'));
    await tester.pumpAndSettle();

    expect(find.textContaining('protobuf dividend'), findsWidgets);
    await tester.scrollUntilVisible(find.textContaining('Commerzbank'), 400);
    expect(find.textContaining('Commerzbank'), findsWidgets);
    expect(find.textContaining('10.07'), findsWidgets);
    await open(tester, 'Accounts');
    expect(find.text('dividendExdate'), findsWidgets);
  });

  testWidgets('narrow layout opens classifications', (tester) async {
    await launch(tester, const Size(420, 900));

    await tester.tap(find.byTooltip('More'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Samples'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Taxonomy cases'));
    await tester.pumpAndSettle();

    await open(tester, 'Structure');
    expect(find.text('Classifications'), findsOneWidget);
    expect(find.textContaining('case_1'), findsWidgets);

    await open(tester, 'Allocation');
    expect(find.text('Rebalancing'), findsOneWidget);
    expect(find.text('Difference'), findsOneWidget);
  });

  testWidgets('structure lists the sample dashboard and custom attributes', (
    tester,
  ) async {
    await launch(tester, const Size(1280, 900));

    await open(tester, 'Structure');

    expect(find.text('Dashboard'), findsWidgets);
    expect(find.textContaining('TTWROR'), findsWidgets);
    await tester.scrollUntilVisible(find.text('Custom attributes'), 400);
    expect(find.text('Custom attributes'), findsOneWidget);
    expect(find.textContaining('Gesamtkostenquote'), findsOneWidget);
  });

  testWidgets('the sample broker CSV changes the euro cash balance', (
    tester,
  ) async {
    await launch(tester, const Size(1280, 900));

    await tester.tap(find.byTooltip('More'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Samples'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Broker CSV'));
    await tester.pumpAndSettle();

    expect(find.text('963.85'), findsOneWidget);
    expect(
      find.textContaining('Imported the sample broker CSV'),
      findsOneWidget,
    );
  });

  testWidgets('import statement names the brokers it can read', (tester) async {
    await launch(tester, const Size(1280, 900));

    await tester.tap(find.byTooltip('More'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Import statement'));
    await tester.pumpAndSettle();

    expect(find.text('Import statement'), findsWidgets);
    expect(find.textContaining('Swissquote and Yuh'), findsOneWidget);
    expect(find.textContaining('PostFinance'), findsOneWidget);
    expect(find.textContaining('UBS'), findsOneWidget);
    expect(find.textContaining('neon'), findsOneWidget);
    expect(find.textContaining('DEGIRO'), findsOneWidget);
    expect(find.textContaining('Saxo'), findsOneWidget);
    expect(find.text('Choose file'), findsOneWidget);

    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(find.text('Choose file'), findsNothing);
  });
}
