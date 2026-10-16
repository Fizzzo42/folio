import 'dart:convert';

import 'model.dart';
import 'money.dart';

/// Yahoo Finance chart JSON (`v8/finance/chart`). Closes are stored at quote scale.
List<Price> parseYahooChart(String body) {
  final decoded = jsonDecode(body);
  if (decoded is! Map) return const [];
  final chart = decoded['chart'];
  if (chart is! Map) return const [];
  final results = chart['result'];
  if (results is! List || results.isEmpty || results.first is! Map) return const [];
  final result = results.first as Map;
  final timestamps = result['timestamp'];
  final indicators = result['indicators'];
  if (timestamps is! List || indicators is! Map) return const [];
  final quote = indicators['quote'];
  if (quote is! List || quote.isEmpty || quote.first is! Map) return const [];
  final closes = (quote.first as Map)['close'];
  if (closes is! List) return const [];
  final prices = <Price>[];
  final count = timestamps.length < closes.length ? timestamps.length : closes.length;
  for (var i = 0; i < count; i++) {
    final stamp = timestamps[i];
    final close = closes[i];
    if (stamp is! num || close is! num || close.isNaN) continue;
    final date = DateTime.fromMillisecondsSinceEpoch(stamp.toInt() * 1000, isUtc: true);
    prices.add(Price(date: DateTime.utc(date.year, date.month, date.day), value: parseScaled(close.toStringAsFixed(8), quoteScale)));
  }
  prices.sort((a, b) => a.date.compareTo(b.date));
  return prices;
}

/// Stooq daily CSV: `Date,Open,High,Low,Close,Volume`.
List<Price> parseStooqCsv(String body) {
  final lines = body.split(RegExp(r'\r?\n')).where((line) => line.trim().isNotEmpty).toList();
  if (lines.length < 2) return const [];
  final header = lines.first.split(',').map((cell) => cell.trim().toLowerCase()).toList();
  final dateIndex = header.indexOf('date');
  final closeIndex = header.indexOf('close');
  if (dateIndex < 0 || closeIndex < 0) return const [];
  final prices = <Price>[];
  for (final line in lines.skip(1)) {
    final cells = line.split(',');
    if (cells.length <= closeIndex || cells.length <= dateIndex) continue;
    final date = DateTime.tryParse(cells[dateIndex].trim());
    final close = cells[closeIndex].trim();
    if (date == null || close.isEmpty || close == 'null') continue;
    prices.add(Price(
      date: DateTime.utc(date.year, date.month, date.day),
      value: parseScaled(close, quoteScale),
    ));
  }
  prices.sort((a, b) => a.date.compareTo(b.date));
  return prices;
}

/// Yahoo symbols to try, most specific first. No API key is required.
List<String> yahooSymbols(Security security) {
  final ticker = security.tickerSymbol?.trim();
  if (ticker == null || ticker.isEmpty) return const [];
  final symbols = <String>[ticker];
  if (!ticker.contains('.')) {
    switch (security.currency) {
      case 'EUR':
        symbols.add('$ticker.DE');
      case 'GBP':
        symbols.add('$ticker.L');
      case 'CHF':
        symbols.add('$ticker.SW');
      case 'JPY':
        symbols.add('$ticker.T');
    }
  }
  return symbols;
}

/// Stooq symbols, lowercase with a market suffix when the ticker has none.
List<String> stooqSymbols(Security security) {
  final ticker = security.tickerSymbol?.trim().toLowerCase();
  if (ticker == null || ticker.isEmpty) return const [];
  if (ticker.contains('.')) return [ticker];
  return switch (security.currency) {
    'EUR' => ['$ticker.de'],
    'USD' => ['$ticker.us'],
    'GBP' => ['$ticker.uk'],
    'JPY' => ['$ticker.jp'],
    _ => [ticker],
  };
}

void applyQuotes(Security security, List<Price> prices, {required String feed}) {
  if (prices.isEmpty) return;
  final byDay = <DateTime, Price>{};
  for (final price in security.prices) {
    byDay[DateTime.utc(price.date.year, price.date.month, price.date.day)] = price;
  }
  for (final price in prices) {
    byDay[DateTime.utc(price.date.year, price.date.month, price.date.day)] = price;
  }
  final merged = byDay.values.toList()..sort((a, b) => a.date.compareTo(b.date));
  security.prices
    ..clear()
    ..addAll(merged);
  security.latest = merged.last;
  security.feed = feed;
}
