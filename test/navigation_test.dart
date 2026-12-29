import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:folio/main.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<void> tap(WidgetTester tester, Finder f) async {
    await tester.tap(f);
    await tester.pumpAndSettle();
  }

  Future<void> launch(
    WidgetTester tester,
    Size size, {
    String choice = 'Try the demo',
  }) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(const FolioApp());
    for (var i = 0; i < 40 && find.text('Continue').evaluate().isEmpty; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 500)),
      );
      await tester.pump(const Duration(milliseconds: 100));
    }
    await tester.pumpAndSettle();
    await tap(tester, find.text('Continue'));
    await tap(tester, find.text(choice));
  }

  Future<void> menu(WidgetTester tester, String item) async {
    await tap(tester, find.byTooltip('More'));
    await tap(tester, find.text(item).last);
  }

  for (final size in const [Size(1280, 900), Size(420, 900)]) {
    testWidgets('every section renders at width ${size.width.toInt()}', (
      tester,
    ) async {
      await launch(tester, size);
      await tap(tester, find.text('Activity').first);
      expect(find.textContaining('shown once'), findsOneWidget);
      for (final f in ['Trades', 'Cash', 'Income', 'Charges', 'All']) {
        final chip = find.widgetWithText(ChoiceChip, f);
        await tester.ensureVisible(chip);
        await tester.pumpAndSettle();
        await tap(tester, chip);
        expect(tester.widget<ChoiceChip>(chip).selected, isTrue);
      }
      const groups = {
        'Insights': ['Assets', 'Allocation', 'Payments', 'Trades'],
        'More': ['Accounts', 'Securities', 'Prices', 'Structure'],
      };
      for (final g in groups.entries) {
        for (final label in g.value) {
          await tap(tester, find.text(g.key).first);
          await tester.scrollUntilVisible(find.text(label), 200);
          await tap(tester, find.text(label).first);
          expect(tester.takeException(), isNull, reason: label);
        }
      }
      await tap(tester, find.text('Home').first);
      expect(find.textContaining('performance snapshot'), findsWidgets);
    });
  }

  testWidgets('menu dialogs: appearance, encryption, keys, plans', (
    tester,
  ) async {
    await launch(tester, const Size(1280, 900));
    await menu(tester, 'Appearance');
    await tap(tester, find.text('Light'));
    expect(
      tester.widget<MaterialApp>(find.byType(MaterialApp)).themeMode,
      ThemeMode.light,
    );

    await menu(tester, 'Export encrypted');
    final fields = find.descendant(
      of: find.byType(AlertDialog),
      matching: find.byType(TextField),
    );
    await tester.enterText(fields.at(0), 'one');
    await tester.enterText(fields.at(1), 'two');
    await tap(tester, find.text('Encrypt'));
    expect(find.text('The two passwords differ.'), findsOneWidget);
    await tap(tester, find.text('Cancel'));

    await menu(tester, 'Quote source keys');
    await tester.enterText(fields.first, 'test-key');
    await tap(tester, find.text('Save'));
    final prefs = await SharedPreferences.getInstance();
    expect(
      prefs.getKeys().any(
        (k) => k.startsWith('folio.quote.') && prefs.getString(k) == 'test-key',
      ),
      isTrue,
    );

    await menu(tester, 'Book due plans');
    expect(find.byType(SnackBar), findsOneWidget);
  });

  testWidgets('start fresh gives an empty ledger and records a new account', (
    tester,
  ) async {
    await launch(tester, const Size(1280, 900), choice: 'Start fresh');
    expect(find.textContaining('My portfolio'), findsWidgets);
    await tap(tester, find.text('Activity').first);
    expect(find.text('No transactions in this filter.'), findsOneWidget);

    await tap(tester, find.byTooltip('Record'));
    await tap(tester, find.text('Save'));
    expect(
      find.byType(AlertDialog),
      findsOneWidget,
      reason: 'empty amount is rejected',
    );
    await tap(tester, find.text('Deposit').last);
    await tap(tester, find.text('Account').last);
    await tester.enterText(find.widgetWithText(TextField, 'Name'), 'Savings');
    await tap(tester, find.text('Save'));
    expect(find.byType(AlertDialog), findsNothing);
    await tap(tester, find.text('More').first);
    await tap(tester, find.text('Accounts'));
    expect(find.textContaining('Savings'), findsWidgets);
  });
}
