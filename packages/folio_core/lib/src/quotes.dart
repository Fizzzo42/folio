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

/// Eurostat HICP JSON (`prc_hicp_minr`). Each index is the first day of its month.
List<Price> parseEurostatHicp(String body) {
  final decoded = jsonDecode(body);
  if (decoded is! Map) return const [];
  final values = decoded['value'];
  final dimension = decoded['dimension'];
  if (values is! Map || dimension is! Map) return const [];
  final time = dimension['time'];
  if (time is! Map) return const [];
  final category = time['category'];
  if (category is! Map) return const [];
  final index = category['index'];
  if (index is! Map) return const [];
  final periodBySlot = <String, String>{};
  for (final entry in index.entries) {
    periodBySlot['${entry.value}'] = '${entry.key}';
  }
  final prices = <Price>[];
  for (final entry in periodBySlot.entries) {
    final raw = values[entry.key];
    final close = raw is num ? raw.toDouble() : double.tryParse('${raw ?? ''}');
    if (close == null || close <= 0) continue;
    final period = RegExp(r'^(\d{4})-(\d{2})$').firstMatch(entry.value);
    if (period == null) continue;
    prices.add(
      Price(
        date: DateTime.utc(
          int.parse(period.group(1)!),
          int.parse(period.group(2)!),
          1,
        ),
        value: parseScaled(close.toStringAsFixed(8), quoteScale),
      ),
    );
  }
  prices.sort((a, b) => a.date.compareTo(b.date));
  return prices;
}

/// Twelve Data `/time_series`. An error status, or a close of zero, is skipped.
List<Price> parseTwelveDataSeries(String body) {
  final decoded = jsonDecode(body);
  if (decoded is! Map || decoded['status'] == 'error') return const [];
  final values = decoded['values'];
  if (values is! List) return const [];
  final prices = <Price>[];
  for (final item in values) {
    if (item is! Map) continue;
    final date = DateTime.tryParse('${item['datetime'] ?? ''}');
    final close = _positiveClose(item['close']);
    if (date == null || close == null) continue;
    prices.add(
      Price(
        date: DateTime.utc(date.year, date.month, date.day),
        value: close,
        high: _positiveClose(item['high']),
        low: _positiveClose(item['low']),
        volume: _volume(item['volume']),
      ),
    );
  }
  prices.sort((a, b) => a.date.compareTo(b.date));
  return prices;
}

/// EOD Historical Data daily JSON. A close of zero is skipped.
List<Price> parseEodHistorical(String body) {
  final decoded = jsonDecode(body);
  if (decoded is! List) return const [];
  final prices = <Price>[];
  for (final item in decoded) {
    if (item is! Map) continue;
    final date = DateTime.tryParse('${item['date'] ?? ''}');
    final close = _positiveClose(item['close']);
    if (date == null || close == null) continue;
    prices.add(
      Price(
        date: DateTime.utc(date.year, date.month, date.day),
        value: close,
        high: _positiveClose(item['high']),
        low: _positiveClose(item['low']),
        volume: _volume(item['volume']),
      ),
    );
  }
  prices.sort((a, b) => a.date.compareTo(b.date));
  return prices;
}

/// Quandl `dataset_data`. The date column is `Date` or `DATE`. The close
/// column is `Close` or `Net Asset Value`, unless [closeColumn] names one.
/// A close of zero is left out. Needs an API key and a dataset code at request time.
List<Price> parseQuandlDataset(String body, {String? closeColumn}) {
  final decoded = jsonDecode(body);
  if (decoded is! Map) return const [];
  final dataset = decoded['dataset_data'];
  if (dataset is! Map) return const [];
  final names = dataset['column_names'];
  final rows = dataset['data'];
  if (names is! List || rows is! List) return const [];
  var dateIndex = -1;
  var closeIndex = -1;
  var highIndex = -1;
  var lowIndex = -1;
  var volumeIndex = -1;
  for (var i = 0; i < names.length; i++) {
    final name = '${names[i]}';
    if (name == 'Date' || name == 'DATE') dateIndex = i;
    if (name == 'High') highIndex = i;
    if (name == 'Low') lowIndex = i;
    if (name == 'Close' || name == 'Net Asset Value') closeIndex = i;
    if (name == 'Traded Volume') volumeIndex = i;
  }
  final wanted = closeColumn?.trim();
  if (wanted != null && wanted.isNotEmpty) {
    for (var i = 0; i < names.length; i++) {
      if ('${names[i]}' == wanted) {
        closeIndex = i;
        break;
      }
    }
  }
  if (dateIndex < 0 || closeIndex < 0) return const [];
  final prices = <Price>[];
  for (final row in rows) {
    if (row is! List || row.length <= dateIndex || row.length <= closeIndex) {
      continue;
    }
    final date = DateTime.tryParse('${row[dateIndex]}');
    final close = _positiveClose(row[closeIndex]);
    if (date == null || close == null) continue;
    prices.add(
      Price(
        date: DateTime.utc(date.year, date.month, date.day),
        value: close,
        high: highIndex < 0 || highIndex >= row.length
            ? null
            : _positiveClose(row[highIndex]),
        low: lowIndex < 0 || lowIndex >= row.length
            ? null
            : _positiveClose(row[lowIndex]),
        volume: volumeIndex < 0 || volumeIndex >= row.length
            ? null
            : _volume(row[volumeIndex]),
      ),
    );
  }
  prices.sort((a, b) => a.date.compareTo(b.date));
  return prices;
}

/// Leeway historical quotes. Each object has `date` and `close`. A message
/// object, or a close of zero, is left out. Needs an API key at request time.
List<Price> parseLeewayQuotes(String body) {
  final decoded = jsonDecode(body);
  if (decoded is! List) return const [];
  final prices = <Price>[];
  for (final item in decoded) {
    if (item is! Map) continue;
    final date = DateTime.tryParse('${item['date'] ?? ''}');
    final close = _positiveClose(item['close']);
    if (date == null || close == null) continue;
    prices.add(
      Price(
        date: DateTime.utc(date.year, date.month, date.day),
        value: close,
        high: _positiveClose(item['high']),
        low: _positiveClose(item['low']),
        volume: _volume(item['volume']),
      ),
    );
  }
  prices.sort((a, b) => a.date.compareTo(b.date));
  return prices;
}

/// A HTML table whose header names a date (or a time) and a close, using the
/// same column names as Portfolio Performance's generic HTML table feed.
/// German headers and decimals are accepted. The first table that has both
/// columns is the one that is read. Several prints of the same day keep the
/// latest time. A time without a date is stored on today's date.
List<Price> parseHtmlPriceTable(String html) {
  final language = RegExp(
    r'<html\b[^>]*\blang="([A-Za-z]+)',
    caseSensitive: false,
  ).firstMatch(html)?.group(1)?.toLowerCase();
  for (final table in _htmlTables(html)) {
    final prices = _htmlTablePrices(table, language);
    if (prices != null) return prices;
  }
  return const [];
}

List<Price>? _htmlTablePrices(String table, String? language) {
  final rows = _htmlRows(table);
  _HtmlSpec? spec;
  var headerAt = -1;
  for (var i = 0; i < rows.length; i++) {
    final cells = _htmlCells(rows[i], expandSpan: true);
    final built = _htmlSpec(cells);
    if (built != null) {
      spec = built;
      headerAt = i;
      break;
    }
  }
  if (spec == null) return null;
  final found = <_HtmlQuote>[];
  for (var i = headerAt + 1; i < rows.length; i++) {
    final cells = _htmlCells(rows[i], expandSpan: false);
    if (cells.length != spec.width) continue;
    final quote = _htmlQuote(cells, spec, language);
    if (quote != null) found.add(quote);
  }
  found.sort((a, b) {
    final byDate = b.date.compareTo(a.date);
    if (byDate != 0) return byDate;
    final aTime = a.time;
    final bTime = b.time;
    if (aTime == null || bTime == null) return 0;
    return bTime.compareTo(aTime);
  });
  final prices = <Price>[];
  DateTime? last;
  for (final quote in found) {
    if (quote.date == last) continue;
    prices.add(
      Price(
        date: quote.date,
        value: quote.value,
        high: quote.high,
        low: quote.low,
      ),
    );
    last = quote.date;
  }
  prices.sort((a, b) => a.date.compareTo(b.date));
  return prices;
}

class _HtmlQuote {
  _HtmlQuote({
    required this.date,
    required this.value,
    this.high,
    this.low,
    this.time,
  });

  final DateTime date;
  final int value;
  final int? high;
  final int? low;
  final Duration? time;
}

class _HtmlSpec {
  _HtmlSpec({
    required this.width,
    this.date = -1,
    this.time = -1,
    this.close = -1,
    this.high = -1,
    this.low = -1,
  });

  final int width;
  final int date;
  final int time;
  final int close;
  final int high;
  final int low;
}

_HtmlSpec? _htmlSpec(List<String> cells) {
  final used = <String>{};
  var date = -1;
  var time = -1;
  var close = -1;
  var high = -1;
  var low = -1;
  for (var i = 0; i < cells.length; i++) {
    final text = cells[i];
    for (final column in _htmlColumns) {
      if (used.contains(column.$1)) continue;
      if (!column.$2.any((pattern) => pattern.hasMatch(text))) continue;
      used.add(column.$1);
      switch (column.$1) {
        case 'date':
          date = i;
        case 'time':
          time = i;
        case 'close':
          close = i;
        case 'high':
          high = i;
        case 'low':
          low = i;
      }
      break;
    }
  }
  if ((date < 0 && time < 0) || close < 0) return null;
  return _HtmlSpec(
    width: cells.length,
    date: date,
    time: time,
    close: close,
    high: high,
    low: low,
  );
}

final _htmlColumns = <(String, List<RegExp>)>[
  ('date', [RegExp(r'^Datum.*$'), RegExp(r'^Date.*$')]),
  ('time', [RegExp(r'^Zeit.*$')]),
  (
    'close',
    [
      RegExp(r'^Schluss.*$'),
      RegExp(r'^Schluß.*$'),
      RegExp(r'^Rücknahmepreis.*$'),
      RegExp(r'^Close.*$'),
      RegExp(r'^Zuletzt$'),
      RegExp(r'^.*[Pp]rice$'),
      RegExp(r'^akt\. Kurs$'),
      RegExp(r'^Kurs$'),
      RegExp(r'^Dernier$'),
      RegExp(r'^.*vl.*$'),
      RegExp(r'^.*liquidative.*$'),
      RegExp(r'^[Cc]l[oô]ture$'),
    ],
  ),
  (
    'high',
    [
      RegExp(r'^Hoch.*$'),
      RegExp(r'^Tageshoch.*$'),
      RegExp(r'^Max.*$'),
      RegExp(r'^High.*$'),
      RegExp(r'^.*haut.*$'),
    ],
  ),
  (
    'low',
    [
      RegExp(r'^Tief.*$'),
      RegExp(r'^Tagestief.*$'),
      RegExp(r'^Low.*$'),
      RegExp(r'^.*bas.*$'),
    ],
  ),
];

_HtmlQuote? _htmlQuote(List<String> cells, _HtmlSpec spec, String? language) {
  final close = _htmlAmount(cells[spec.close], language);
  if (close == null || close <= 0) return null;
  var date = spec.date < 0 ? null : _htmlDate(cells[spec.date]);
  final time = spec.time < 0 ? null : _htmlTime(cells[spec.time]);
  if (date == null && time == null) return null;
  date ??= _today();
  return _HtmlQuote(
    date: date,
    value: close,
    high: spec.high < 0 ? null : _htmlAmount(cells[spec.high], language),
    low: spec.low < 0 ? null : _htmlAmount(cells[spec.low], language),
    time: time,
  );
}

DateTime _today() {
  final now = DateTime.now();
  return DateTime.utc(now.year, now.month, now.day);
}

int? _positiveClose(Object? raw) {
  if (raw == null) return null;
  final text = '$raw'.trim();
  if (text.isEmpty) return null;
  try {
    final value = parseScaled(text, quoteScale);
    return value > 0 ? value : null;
  } on FormatException {
    return null;
  }
}

int? _volume(Object? raw) {
  if (raw is! num) return null;
  return raw.round();
}

String _htmlText(String raw) {
  return raw
      .replaceAll(RegExp(r'<[^>]+>'), '')
      .replaceAll('&nbsp;', ' ')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
}

List<String> _htmlTables(String html) {
  final result = <String>[];
  final tags = RegExp(
    r'</?table\b[^>]*>',
    caseSensitive: false,
  ).allMatches(html);
  var depth = 0;
  var start = -1;
  for (final tag in tags) {
    final token = tag.group(0)!.toLowerCase();
    if (token.startsWith('</')) {
      if (depth == 0) continue;
      depth--;
      if (depth == 0 && start >= 0) {
        result.add(html.substring(start, tag.end));
        start = -1;
      }
    } else {
      if (depth == 0) start = tag.start;
      depth++;
    }
  }
  if (result.isEmpty && html.toLowerCase().contains('<tr')) {
    return [html];
  }
  return result;
}

List<String> _htmlRows(String table) {
  return RegExp(
    r'<tr\b[^>]*>(.*?)</tr>',
    caseSensitive: false,
    dotAll: true,
  ).allMatches(table).map((row) => row.group(1)!).toList();
}

List<String> _htmlCells(String row, {required bool expandSpan}) {
  final cells = <String>[];
  for (final cell in RegExp(
    r'<t([dh])\b([^>]*)>(.*?)</t\1>',
    caseSensitive: false,
    dotAll: true,
  ).allMatches(row)) {
    final text = _htmlText(cell.group(3)!);
    final span = expandSpan
        ? int.tryParse(
                RegExp(
                      r'colspan="(\d+)"',
                      caseSensitive: false,
                    ).firstMatch(cell.group(2)!)?.group(1) ??
                    '',
              ) ??
              1
        : 1;
    for (var i = 0; i < span; i++) {
      cells.add(text);
    }
  }
  return cells;
}

DateTime? _htmlDate(String raw) {
  final text = raw.trim();
  final iso = RegExp(r'^(\d{4})-(\d{1,2})-(\d{1,2})$').firstMatch(text);
  if (iso != null) {
    return _utc(iso.group(1), iso.group(3), iso.group(2));
  }
  final dottedYear = RegExp(r'^(\d{4})\.(\d{2})\.(\d{2})\.$').firstMatch(text);
  if (dottedYear != null) {
    return _utc(dottedYear.group(1), dottedYear.group(3), dottedYear.group(2));
  }
  final dmy = RegExp(r'^(\d{1,2})\.(\d{1,2})\.(\d{4})$').firstMatch(text);
  if (dmy != null) return _utc(dmy.group(3), dmy.group(1), dmy.group(2));
  final shortDmy = RegExp(r'^(\d{1,2})\.(\d{1,2})\.(\d{2})$').firstMatch(text);
  if (shortDmy != null) {
    return _reduced(
      int.parse(shortDmy.group(3)!),
      int.parse(shortDmy.group(2)!),
      int.parse(shortDmy.group(1)!),
    );
  }
  final slash = RegExp(r'^(\d{1,2})/(\d{1,2})/(\d{4})$').firstMatch(text);
  if (slash != null) {
    final monthFirst = _utc(slash.group(3), slash.group(2), slash.group(1));
    if (monthFirst != null) return monthFirst;
    return _utc(slash.group(3), slash.group(1), slash.group(2));
  }
  final shortSlash = RegExp(r'^(\d{1,2})/(\d{1,2})/(\d{2})$').firstMatch(text);
  if (shortSlash != null) {
    return _reduced(
      int.parse(shortSlash.group(3)!),
      int.parse(shortSlash.group(1)!),
      int.parse(shortSlash.group(2)!),
    );
  }
  final dayMonth = RegExp(
    r'^(\d{1,2})\.?\s+([A-Za-zÄÖÜäöüß]+)\.?\s+(\d{4})$',
  ).firstMatch(text);
  if (dayMonth != null) {
    final month = _month(dayMonth.group(2)!);
    if (month != null) {
      return _utc(dayMonth.group(3), dayMonth.group(1), '$month');
    }
  }
  final monthDay = RegExp(
    r'^([A-Za-z]+)\s+(\d{1,2}),?\s+(\d{4})$',
  ).firstMatch(text);
  if (monthDay != null) {
    final month = _month(monthDay.group(1)!);
    if (month != null) {
      return _utc(monthDay.group(3), monthDay.group(2), '$month');
    }
  }
  return null;
}

DateTime? _utc(String? year, String? day, String? month) {
  if (year == null || day == null || month == null) return null;
  final y = int.parse(year);
  final m = int.parse(month);
  final d = int.parse(day);
  if (m < 1 || m > 12 || d < 1 || d > 31) return null;
  final date = DateTime.utc(y, m, d);
  if (date.month != m || date.day != d) return null;
  return date;
}

DateTime? _reduced(int year, int month, int day) {
  final base = DateTime.now().year - 80;
  final century = (base ~/ 100) * 100;
  var full = century + year;
  if (full < base) full += 100;
  return _utc('$full', '$day', '$month');
}

int? _month(String name) {
  return const {
    'jan': 1,
    'january': 1,
    'januar': 1,
    'feb': 2,
    'february': 2,
    'februar': 2,
    'mar': 3,
    'march': 3,
    'mär': 3,
    'märz': 3,
    'maerz': 3,
    'apr': 4,
    'april': 4,
    'may': 5,
    'mai': 5,
    'jun': 6,
    'june': 6,
    'juni': 6,
    'jul': 7,
    'july': 7,
    'juli': 7,
    'aug': 8,
    'august': 8,
    'sep': 9,
    'sept': 9,
    'september': 9,
    'oct': 10,
    'okt': 10,
    'october': 10,
    'oktober': 10,
    'nov': 11,
    'november': 11,
    'dec': 12,
    'dez': 12,
    'december': 12,
    'dezember': 12,
  }[name.toLowerCase().replaceAll('.', '')];
}

Duration? _htmlTime(String raw) {
  final match = RegExp(r'^(\d{2}):(\d{2}):(\d{2})$').firstMatch(raw.trim());
  if (match == null) return null;
  return Duration(
    hours: int.parse(match.group(1)!),
    minutes: int.parse(match.group(2)!),
    seconds: int.parse(match.group(3)!),
  );
}

int? _htmlAmount(String raw, String? language) {
  var text = raw.replaceAll(' ', '');
  if (text.isEmpty || text == '-') return null;
  if (text.contains("'")) {
    text = text.replaceAll("'", '');
  } else if (language != null && language.startsWith('de')) {
    text = text.replaceAll('.', '').replaceAll(',', '.');
  } else if (language != null && language.startsWith('en')) {
    text = text.replaceAll(',', '');
  } else {
    final lastComma = text.lastIndexOf(',');
    final lastDot = text.lastIndexOf('.');
    if (lastComma >= 0 && lastDot >= 0) {
      text = lastComma > lastDot
          ? text.replaceAll('.', '').replaceAll(',', '.')
          : text.replaceAll(',', '');
    } else if (lastComma >= 0) {
      text = text.replaceAll(',', '.');
    }
  }
  return _positiveClose(text);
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
