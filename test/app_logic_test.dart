import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:folio/src/appearance.dart';
import 'package:folio/src/feeds.dart';
import 'package:folio/src/format.dart';
import 'package:folio/src/state.dart';
import 'package:folio/src/store.dart';
import 'package:folio_core/folio_core.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  ProviderContainer container() {
    final c = ProviderContainer();
    addTearDown(c.dispose);
    return c;
  }

  test('formatting of money, shares, percent, dates and weights', () {
    expect(formatAmount(123456789), '1,234,567.89');
    expect(formatAmount(-5, currency: 'EUR'), 'EUR -0.05');
    expect(formatAmount(100, signed: true), '+1.00');
    expect(formatAmount(0, signed: true), '0.00');
    expect(formatShares(parseScaled('1500.25', shareScale)), '1,500.25');
    expect(formatShares(parseScaled('-2', shareScale)), '-2.00');
    expect(formatQuote(parseScaled('46.425', quoteScale)), '46.425');
    expect(formatPercent(0.1234), '+12.34%');
    expect(formatPercent(0.5, signed: false), '50.00%');
    expect(formatPercent(null), '—');
    expect(formatPercent(double.nan), '—');
    expect(formatDate(DateTime(2026, 3, 9)), '9 Mar 2026');
    expect(formatWeight(2550), '25.50%');
  });

  test('store round-trips a session and trims quote keys', () async {
    final store = PortfolioStore();
    expect(await store.load(), isNull);
    final client = importPortfolioBytes(
      File('assets/samples/client69.xml').readAsBytesSync(),
      name: 'c',
    ).client;
    await store.save(
      StoredSession(
        label: 'Mine',
        client: client,
        warnings: ['w'],
        sample: true,
      ),
    );
    final back = (await store.load())!;
    expect(back.label, 'Mine');
    expect(back.warnings, ['w']);
    expect(back.sample, isTrue);
    expect(back.client.toJson(), client.toJson());

    await store.saveQuoteKeys(const QuoteKeys(finnhub: ' a ', leeway: 'b'));
    final keys = await store.quoteKeys();
    expect(keys.finnhub, 'a');
    expect(keys.hasLeeway, isTrue);
    expect(keys.hasEod, isFalse);
  });

  test('appearance and welcome flags persist', () async {
    final c = container();
    expect(c.read(themeModeProvider), ThemeMode.dark);
    expect(c.read(welcomedProvider), isFalse);
    await Future<void>.delayed(Duration.zero);
    await c.read(themeModeProvider.notifier).setMode(ThemeMode.light);
    await c.read(welcomedProvider.notifier).complete();
    final d = container();
    d.read(themeModeProvider);
    d.read(welcomedProvider);
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(d.read(themeModeProvider), ThemeMode.light);
    expect(d.read(welcomedProvider), isTrue);
  });

  test('session controller loads, mutates, imports and restores', () async {
    SharedPreferences.setMockInitialValues({'folio.session.v1': '{broken'});
    final c = container();
    final first = await c.read(sessionProvider.future);
    expect(first.sample, isTrue);
    expect(first.rates.isEmpty, isFalse);
    expect(first.holdings, isNotEmpty);
    expect(first.activity, isNotEmpty);
    expect(first.combined, isNotNull);
    expect(first.totalInBase(), greaterThan(0));
    final ctl = c.read(sessionProvider.notifier);

    final before = first.activity.length;
    expect(await ctl.importCsvAsset('assets/samples/broker.csv'), isNull);
    final next = c.read(sessionProvider).value!;
    expect(next.sample, isFalse);
    expect(next.activity.length, greaterThan(before));

    expect(await ctl.importStatementBytes('nonsense'.codeUnits), isNotNull);
    expect(
      await ctl.importStatementBytes(
        File('assets/samples/comdirect_kauf01.txt').readAsBytesSync(),
      ),
      isNull,
    );
    expect(await ctl.mutate((_) => throw const FormatException('bad')), 'bad');

    await ctl.startFresh();
    final fresh = c.read(sessionProvider).value!;
    expect(fresh.label, 'My portfolio');
    expect(fresh.holdings, isEmpty);
    expect(
      await container().read(sessionProvider.future).then((s) => s.label),
      'My portfolio',
    );

    await ctl.openBytes(
      File('assets/samples/client69.xml').readAsBytesSync(),
      label: 'File',
    );
    expect(c.read(sessionProvider).value!.label, 'File');
    await ctl.openAsset('assets/samples/volatility.xml', 'Vol');
    expect(c.read(sessionProvider).value!.sample, isTrue);
    await ctl.replaceRates(ExchangeRates.empty());
    expect(c.read(sessionProvider).value!.rates.isEmpty, isTrue);
  });

  group('feeds', () {
    const yahoo =
        '{"chart":{"result":[{"timestamp":[1704153600],"indicators":{"quote":[{"close":[46.5]}]}}]}}';
    const stooq = 'Date,Open,High,Low,Close,Volume\n2024-01-02,1,2,1,46.5,10\n';
    Security sec({String ticker = 'AAPL', String? feed, String? url}) =>
        Security(
          uuid: 's',
          name: 'S',
          currency: 'USD',
          tickerSymbol: ticker,
          feed: feed,
          feedUrl: url,
        );

    test('Yahoo first, Stooq as fallback', () async {
      final y = await fetchQuotes(
        MockClient((r) async => http.Response(yahoo, 200)),
        sec(),
      );
      expect(y!.feed, 'YAHOO');
      expect(y.prices.single.value, parseScaled('46.5', quoteScale));
      final s = await fetchQuotes(
        MockClient(
          (r) async => r.url.host == 'stooq.com'
              ? http.Response(stooq, 200)
              : http.Response('', 500),
        ),
        sec(),
      );
      expect(s!.feed, 'STOQQ');
    });

    test('HTML table feed uses the stored address', () async {
      final html = File(
        'assets/samples/quotes/HTMLTableQuoteFeedHistoricalSample.html',
      ).readAsStringSync();
      final r = await fetchQuotes(
        MockClient((r) async {
          expect(r.url.host, 'quotes.test');
          return http.Response(html, 200);
        }),
        sec(feed: 'GENERIC_HTML_TABLE', url: 'https://quotes.test/t'),
      );
      expect(r!.feed, 'GENERIC_HTML_TABLE');
    });

    test('keyed sources are only called with a key', () async {
      final hosts = <String>{};
      final client = MockClient((r) async {
        hosts.add(r.url.host);
        return http.Response('', 404);
      });
      expect(await fetchQuotes(client, sec(feed: 'TWELVEDATA')), isNull);
      expect(
        hosts.any((h) => h.contains('twelvedata') || h.contains('finnhub')),
        isFalse,
      );
      const keys = QuoteKeys(
        finnhub: 'k',
        alphaVantage: 'k',
        twelveData: 'k',
        eod: 'k',
        leeway: 'k',
      );
      expect(
        await fetchQuotes(client, sec(feed: 'LEEWAY'), keys: keys),
        isNull,
      );
      for (final h in [
        'twelvedata',
        'finnhub',
        'alphavantage',
        'eod',
        'leeway',
      ]) {
        expect(hosts.any((x) => x.contains(h)), isTrue, reason: h);
      }
    });

    test('crypto and index feeds reach their own hosts', () async {
      final hosts = <String>{};
      final client = MockClient((r) async {
        hosts.add(r.url.host);
        throw http.ClientException('offline');
      });
      expect(await fetchQuotes(client, sec(ticker: 'BTC/EUR')), isNull);
      await fetchQuotes(client, sec(ticker: 'BTCUSDT'));
      await fetchQuotes(client, sec(ticker: 'BTC'));
      await fetchQuotes(client, sec(ticker: 'DE', feed: 'EUROSTATHICP'));
      for (final h in ['kraken', 'binance', 'coingecko', 'europa']) {
        expect(hosts.any((x) => x.contains(h)), isTrue, reason: h);
      }
    });

    test('ECB daily rates', () async {
      const xml =
          '<Envelope><Cube><Cube time="2026-01-02"><Cube currency="USD" rate="1.10"/></Cube></Cube></Envelope>';
      final rates = await fetchEcbDaily(
        MockClient((r) async => http.Response(xml, 200)),
      );
      expect(rates.isEmpty, isFalse);
      await expectLater(
        fetchEcbDaily(MockClient((r) async => http.Response('', 503))),
        throwsFormatException,
      );
      await expectLater(
        fetchEcbDaily(MockClient((r) async => http.Response('<a/>', 200))),
        throwsFormatException,
      );
    });
  });
}
