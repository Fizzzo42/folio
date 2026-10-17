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
  if (results is! List || results.isEmpty || results.first is! Map)
    return const [];
  final result = results.first as Map;
  final timestamps = result['timestamp'];
  final indicators = result['indicators'];
  if (timestamps is! List || indicators is! Map) return const [];
  final quote = indicators['quote'];
  if (quote is! List || quote.isEmpty || quote.first is! Map) return const [];
  final closes = (quote.first as Map)['close'];
  if (closes is! List) return const [];
  final prices = <Price>[];
  final count = timestamps.length < closes.length
      ? timestamps.length
      : closes.length;
  for (var i = 0; i < count; i++) {
    final stamp = timestamps[i];
    final close = closes[i];
    if (stamp is! num || close is! num || close.isNaN) continue;
    final date = DateTime.fromMillisecondsSinceEpoch(
      stamp.toInt() * 1000,
      isUtc: true,
    );
    prices.add(
      Price(
        date: DateTime.utc(date.year, date.month, date.day),
        value: parseScaled(close.toStringAsFixed(8), quoteScale),
      ),
    );
  }
  prices.sort((a, b) => a.date.compareTo(b.date));
  return prices;
}

/// Finnhub stock candles: `{"s":"ok","c":[...],"t":[...]}`. Needs an API key at request time.
List<Price> parseFinnhubCandles(String body) {
  final decoded = jsonDecode(body);
  if (decoded is! Map || decoded['s'] != 'ok') return const [];
  final closes = decoded['c'];
  final times = decoded['t'];
  if (closes is! List || times is! List) return const [];
  return _closes(times, closes, seconds: true);
}

/// Alpha Vantage `TIME_SERIES_DAILY`. Needs an API key at request time.
List<Price> parseAlphaVantageDaily(String body) {
  final decoded = jsonDecode(body);
  if (decoded is! Map) return const [];
  final series = decoded['Time Series (Daily)'];
  if (series is! Map) return const [];
  final prices = <Price>[];
  for (final entry in series.entries) {
    final date = DateTime.tryParse(entry.key.toString());
    final row = entry.value;
    if (date == null || row is! Map) continue;
    final close = row['4. close'];
    if (close == null) continue;
    prices.add(
      Price(
        date: DateTime.utc(date.year, date.month, date.day),
        value: parseScaled(close.toString(), quoteScale),
      ),
    );
  }
  prices.sort((a, b) => a.date.compareTo(b.date));
  return prices;
}

/// Kraken public OHLC. Each row is time, open, high, low, close, vwap, volume, count.
/// A non-empty `error` array, or a close of zero, is left out. No API key.
List<Price> parseKrakenOhlc(String body) {
  final decoded = jsonDecode(body);
  if (decoded is! Map) return const [];
  final errors = decoded['error'];
  if (errors is List && errors.isNotEmpty) return const [];
  final result = decoded['result'];
  if (result is! Map) return const [];
  List<dynamic>? rows;
  for (final entry in result.entries) {
    if (entry.key == 'last') continue;
    if (entry.value is List) {
      rows = entry.value as List;
      break;
    }
  }
  if (rows == null) return const [];
  final prices = <Price>[];
  for (final row in rows) {
    if (row is! List || row.length < 5) continue;
    final stamp = num.tryParse(row[0].toString());
    final close = num.tryParse(row[4].toString());
    if (stamp == null || close == null || close <= 0) continue;
    final date = DateTime.fromMillisecondsSinceEpoch(
      stamp.toInt() * 1000,
      isUtc: true,
    );
    prices.add(
      Price(
        date: DateTime.utc(date.year, date.month, date.day),
        value: parseScaled(close.toString(), quoteScale),
      ),
    );
  }
  prices.sort((a, b) => a.date.compareTo(b.date));
  return prices;
}

/// Binance daily klines. Each row starts with the open time in milliseconds
/// and the close at index 4. No API key.
List<Price> parseBinanceKlines(String body) {
  final decoded = jsonDecode(body);
  if (decoded is! List) return const [];
  final prices = <Price>[];
  for (final row in decoded) {
    if (row is! List || row.length < 5) continue;
    final stamp = num.tryParse(row[0].toString());
    final close = num.tryParse(row[4].toString());
    if (stamp == null || close == null || close <= 0) continue;
    final date = DateTime.fromMillisecondsSinceEpoch(
      stamp.toInt(),
      isUtc: true,
    );
    prices.add(
      Price(
        date: DateTime.utc(date.year, date.month, date.day),
        value: parseScaled(close.toString(), quoteScale),
      ),
    );
  }
  prices.sort((a, b) => a.date.compareTo(b.date));
  return prices;
}

/// CoinGecko market chart `prices` pairs of millisecond timestamp and price. No API key.
List<Price> parseCoinGeckoChart(String body) {
  final decoded = jsonDecode(body);
  if (decoded is! Map) return const [];
  final rows = decoded['prices'];
  if (rows is! List) return const [];
  final prices = <Price>[];
  for (final row in rows) {
    if (row is! List || row.length < 2) continue;
    final stamp = row[0];
    final close = row[1];
    if (stamp is! num || close is! num) continue;
    final date = DateTime.fromMillisecondsSinceEpoch(
      stamp.toInt(),
      isUtc: true,
    );
    prices.add(
      Price(
        date: DateTime.utc(date.year, date.month, date.day),
        value: parseScaled(close.toStringAsFixed(8), quoteScale),
      ),
    );
  }
  prices.sort((a, b) => a.date.compareTo(b.date));
  return prices;
}

List<Price> _closes(
  List<dynamic> times,
  List<dynamic> closes, {
  required bool seconds,
}) {
  final prices = <Price>[];
  final count = times.length < closes.length ? times.length : closes.length;
  for (var i = 0; i < count; i++) {
    final stamp = times[i];
    final close = closes[i];
    if (stamp is! num || close is! num || close.isNaN) continue;
    final millis = seconds ? stamp.toInt() * 1000 : stamp.toInt();
    final date = DateTime.fromMillisecondsSinceEpoch(millis, isUtc: true);
    prices.add(
      Price(
        date: DateTime.utc(date.year, date.month, date.day),
        value: parseScaled(close.toStringAsFixed(8), quoteScale),
      ),
    );
  }
  prices.sort((a, b) => a.date.compareTo(b.date));
  return prices;
}

/// Stooq daily CSV: `Date,Open,High,Low,Close,Volume`.
List<Price> parseStooqCsv(String body) {
  final lines = body
      .split(RegExp(r'\r?\n'))
      .where((line) => line.trim().isNotEmpty)
      .toList();
  if (lines.length < 2) return const [];
  final header = lines.first
      .split(',')
      .map((cell) => cell.trim().toLowerCase())
      .toList();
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
    prices.add(
      Price(
        date: DateTime.utc(date.year, date.month, date.day),
        value: parseScaled(close, quoteScale),
      ),
    );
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

/// CoinGecko coin id for a few common crypto tickers. The public chart needs no key.
String? coinGeckoId(Security security) {
  final ticker = security.tickerSymbol?.trim().toLowerCase();
  if (ticker == null || ticker.isEmpty) return null;
  return const {
    'btc': 'bitcoin',
    'xbt': 'bitcoin',
    'bitcoin': 'bitcoin',
    'eth': 'ethereum',
    'ethereum': 'ethereum',
  }[ticker];
}

void applyQuotes(
  Security security,
  List<Price> prices, {
  required String feed,
}) {
  if (prices.isEmpty) return;
  final byDay = <DateTime, Price>{};
  for (final price in security.prices) {
    byDay[DateTime.utc(price.date.year, price.date.month, price.date.day)] =
        price;
  }
  for (final price in prices) {
    byDay[DateTime.utc(price.date.year, price.date.month, price.date.day)] =
        price;
  }
  final merged = byDay.values.toList()
    ..sort((a, b) => a.date.compareTo(b.date));
  security.prices
    ..clear()
    ..addAll(merged);
  security.latest = merged.last;
  security.feed = feed;
}
