import 'package:folio_core/folio_core.dart';
import 'package:http/http.dart' as http;

/// Daily ECB euro foreign-exchange reference file. No API key.
const ecbDailyUrl =
    'https://www.ecb.europa.eu/stats/eurofxref/eurofxref-daily.xml';

class QuoteFetch {
  QuoteFetch(this.prices, this.feed);

  final List<Price> prices;
  final String feed;
}

/// Keys for quote sources that refuse anonymous calls. Empty means that source is skipped.
class QuoteKeys {
  const QuoteKeys({
    this.finnhub = '',
    this.alphaVantage = '',
    this.twelveData = '',
    this.eod = '',
    this.quandl = '',
    this.leeway = '',
  });

  final String finnhub;
  final String alphaVantage;
  final String twelveData;
  final String eod;
  final String quandl;
  final String leeway;

  bool get hasFinnhub => finnhub.trim().isNotEmpty;
  bool get hasAlphaVantage => alphaVantage.trim().isNotEmpty;
  bool get hasTwelveData => twelveData.trim().isNotEmpty;
  bool get hasEod => eod.trim().isNotEmpty;
  bool get hasQuandl => quandl.trim().isNotEmpty;
  bool get hasLeeway => leeway.trim().isNotEmpty;
}

/// Tries the security's own feed when it is Kraken, Binance, Eurostat HICP
/// (`EUROSTATHICP`), an HTML table (`GENERIC_HTML_TABLE`), Twelve Data, or
/// EOD Historical Data (`EODHISTORICALDATA`), Quandl (`QUANDL-DATASETS`), or
/// Leeway (`LEEWAY`), then Yahoo Finance, Stooq, and CoinGecko for a known
/// crypto ticker. A ticker with a slash is also asked of Kraken, and a ticker
/// ending in USDT, USDC, or BUSD is asked of Binance. Twelve Data, EOD,
/// Finnhub, Alpha Vantage, Quandl, and Leeway run only when [keys] holds a
/// token. Quandl also needs a `QUANDLCODE` feed property on the security.
/// Returns null when no source answers with a close.
Future<QuoteFetch?> fetchQuotes(
  http.Client client,
  Security security, {
  QuoteKeys keys = const QuoteKeys(),
}) async {
  final ticker = security.tickerSymbol?.trim();
  final feed = security.feed?.trim().toUpperCase();
  if (ticker != null && ticker.isNotEmpty && feed == 'KRAKEN') {
    final prices = await _kraken(client, ticker);
    if (prices.isNotEmpty) return QuoteFetch(prices, 'KRAKEN');
  }
  if (ticker != null && ticker.isNotEmpty && feed == 'BINANCE') {
    final prices = await _binance(client, ticker);
    if (prices.isNotEmpty) return QuoteFetch(prices, 'BINANCE');
  }
  if (ticker != null && ticker.isNotEmpty && feed == 'EUROSTATHICP') {
    final prices = await _eurostat(client, ticker);
    if (prices.isNotEmpty) return QuoteFetch(prices, 'EUROSTATHICP');
  }
  if (feed == 'GENERIC_HTML_TABLE') {
    final prices = await _htmlTable(client, security.feedUrl);
    if (prices.isNotEmpty) return QuoteFetch(prices, 'GENERIC_HTML_TABLE');
  }
  if (ticker != null &&
      ticker.isNotEmpty &&
      feed == 'TWELVEDATA' &&
      keys.hasTwelveData) {
    final prices = await _twelveData(client, ticker, keys.twelveData.trim());
    if (prices.isNotEmpty) return QuoteFetch(prices, 'TWELVEDATA');
  }
  if (ticker != null &&
      ticker.isNotEmpty &&
      feed == 'EODHISTORICALDATA' &&
      keys.hasEod) {
    final prices = await _eod(client, ticker, keys.eod.trim());
    if (prices.isNotEmpty) return QuoteFetch(prices, 'EODHISTORICALDATA');
  }
  if (feed == 'QUANDL-DATASETS' && keys.hasQuandl) {
    final code = _feedProperty(security, 'QUANDLCODE');
    if (code != null && code.isNotEmpty) {
      final prices = await _quandl(
        client,
        code,
        keys.quandl.trim(),
        _feedProperty(security, 'QUANDLCLOSE'),
      );
      if (prices.isNotEmpty) return QuoteFetch(prices, 'QUANDL-DATASETS');
    }
  }
  if (ticker != null &&
      ticker.isNotEmpty &&
      feed == 'LEEWAY' &&
      keys.hasLeeway) {
    final prices = await _leeway(client, ticker, keys.leeway.trim());
    if (prices.isNotEmpty) return QuoteFetch(prices, 'LEEWAY');
  }
  for (final symbol in yahooSymbols(security)) {
    final prices = await _yahoo(client, symbol);
    if (prices.isNotEmpty) return QuoteFetch(prices, 'YAHOO');
  }
  for (final symbol in stooqSymbols(security)) {
    final prices = await _stooq(client, symbol);
    if (prices.isNotEmpty) return QuoteFetch(prices, 'STOQQ');
  }
  final coin = coinGeckoId(security);
  if (coin != null) {
    final prices = await _coinGecko(client, coin, security.currency);
    if (prices.isNotEmpty) return QuoteFetch(prices, 'COINGECKO');
  }
  if (ticker != null &&
      ticker.isNotEmpty &&
      feed != 'KRAKEN' &&
      ticker.contains('/')) {
    final prices = await _kraken(client, ticker);
    if (prices.isNotEmpty) return QuoteFetch(prices, 'KRAKEN');
  }
  if (ticker != null &&
      ticker.isNotEmpty &&
      feed != 'BINANCE' &&
      RegExp(r'(USDT|USDC|BUSD)$').hasMatch(ticker.toUpperCase()) &&
      !ticker.contains('.')) {
    final prices = await _binance(client, ticker);
    if (prices.isNotEmpty) return QuoteFetch(prices, 'BINANCE');
  }
  if (ticker != null &&
      ticker.isNotEmpty &&
      keys.hasTwelveData &&
      feed != 'TWELVEDATA') {
    final prices = await _twelveData(client, ticker, keys.twelveData.trim());
    if (prices.isNotEmpty) return QuoteFetch(prices, 'TWELVEDATA');
  }
  if (ticker != null &&
      ticker.isNotEmpty &&
      keys.hasEod &&
      feed != 'EODHISTORICALDATA') {
    final prices = await _eod(client, ticker, keys.eod.trim());
    if (prices.isNotEmpty) return QuoteFetch(prices, 'EODHISTORICALDATA');
  }
  if (ticker != null && ticker.isNotEmpty && keys.hasFinnhub) {
    final prices = await _finnhub(client, ticker, keys.finnhub.trim());
    if (prices.isNotEmpty) return QuoteFetch(prices, 'FINNHUB');
  }
  if (ticker != null && ticker.isNotEmpty && keys.hasAlphaVantage) {
    final prices = await _alphaVantage(
      client,
      ticker,
      keys.alphaVantage.trim(),
    );
    if (prices.isNotEmpty) return QuoteFetch(prices, 'ALPHAVANTAGE');
  }
  return null;
}

Future<ExchangeRates> fetchEcbDaily(http.Client client) async {
  final response = await client
      .get(Uri.parse(ecbDailyUrl), headers: _headers)
      .timeout(const Duration(seconds: 20));
  if (response.statusCode != 200) {
    throw FormatException(
      'The ECB rate file returned HTTP ${response.statusCode}.',
    );
  }
  final rates = ExchangeRates.parseEcbXml(response.body);
  if (rates.isEmpty) {
    throw FormatException('The ECB rate file had no observations.');
  }
  return rates;
}

const _headers = {'User-Agent': 'Folio/1.0'};

Future<List<Price>> _yahoo(http.Client client, String symbol) async {
  try {
    final uri = Uri.parse(
      'https://query1.finance.yahoo.com/v8/finance/chart/${Uri.encodeComponent(symbol)}?interval=1d&range=10y',
    );
    final response = await client
        .get(uri, headers: _headers)
        .timeout(const Duration(seconds: 12));
    if (response.statusCode != 200) return const [];
    return parseYahooChart(response.body);
  } catch (_) {
    return const [];
  }
}

Future<List<Price>> _coinGecko(
  http.Client client,
  String id,
  String currency,
) async {
  final vs = currency.trim().isEmpty ? 'eur' : currency.toLowerCase();
  try {
    final uri = Uri.parse(
      'https://api.coingecko.com/api/v3/coins/${Uri.encodeComponent(id)}/market_chart?vs_currency=${Uri.encodeComponent(vs)}&days=max',
    );
    final response = await client
        .get(uri, headers: _headers)
        .timeout(const Duration(seconds: 12));
    if (response.statusCode != 200) return const [];
    return parseCoinGeckoChart(response.body);
  } catch (_) {
    return const [];
  }
}

Future<List<Price>> _finnhub(
  http.Client client,
  String symbol,
  String token,
) async {
  try {
    final now = DateTime.now().toUtc().millisecondsSinceEpoch ~/ 1000;
    final from = now - 10 * 365 * 24 * 60 * 60;
    final uri = Uri.parse(
      'https://finnhub.io/api/v1/stock/candle?symbol=${Uri.encodeComponent(symbol)}&resolution=D&from=$from&to=$now&token=${Uri.encodeComponent(token)}',
    );
    final response = await client
        .get(uri, headers: _headers)
        .timeout(const Duration(seconds: 12));
    if (response.statusCode != 200) return const [];
    return parseFinnhubCandles(response.body);
  } catch (_) {
    return const [];
  }
}

Future<List<Price>> _alphaVantage(
  http.Client client,
  String symbol,
  String token,
) async {
  try {
    final uri = Uri.parse(
      'https://www.alphavantage.co/query?function=TIME_SERIES_DAILY&symbol=${Uri.encodeComponent(symbol)}&outputsize=full&apikey=${Uri.encodeComponent(token)}',
    );
    final response = await client
        .get(uri, headers: _headers)
        .timeout(const Duration(seconds: 20));
    if (response.statusCode != 200) return const [];
    return parseAlphaVantageDaily(response.body);
  } catch (_) {
    return const [];
  }
}

Future<List<Price>> _kraken(http.Client client, String pair) async {
  try {
    final uri = Uri.parse(
      'https://api.kraken.com/0/public/OHLC?pair=${Uri.encodeComponent(pair)}&interval=1440',
    );
    final response = await client
        .get(uri, headers: _headers)
        .timeout(const Duration(seconds: 12));
    if (response.statusCode != 200) return const [];
    return parseKrakenOhlc(response.body);
  } catch (_) {
    return const [];
  }
}

Future<List<Price>> _binance(http.Client client, String symbol) async {
  try {
    final uri = Uri.parse(
      'https://api.binance.com/api/v3/klines?symbol=${Uri.encodeComponent(symbol)}&interval=1d&limit=1000',
    );
    final response = await client
        .get(uri, headers: _headers)
        .timeout(const Duration(seconds: 12));
    if (response.statusCode != 200) return const [];
    return parseBinanceKlines(response.body);
  } catch (_) {
    return const [];
  }
}

Future<List<Price>> _stooq(http.Client client, String symbol) async {
  try {
    final uri = Uri.parse(
      'https://stooq.com/q/d/l/?s=${Uri.encodeComponent(symbol)}&i=d',
    );
    final response = await client
        .get(uri, headers: _headers)
        .timeout(const Duration(seconds: 12));
    if (response.statusCode != 200) return const [];
    return parseStooqCsv(response.body);
  } catch (_) {
    return const [];
  }
}

Future<List<Price>> _eurostat(http.Client client, String geo) async {
  try {
    final uri = Uri.parse(
      'https://ec.europa.eu/eurostat/api/dissemination/statistics/1.0/data/prc_hicp_minr'
      '?format=JSON&coicop18=TOTAL&unit=I25&lang=EN&geo=${Uri.encodeComponent(geo.toUpperCase())}',
    );
    final response = await client
        .get(uri, headers: _headers)
        .timeout(const Duration(seconds: 20));
    if (response.statusCode != 200) return const [];
    return parseEurostatHicp(response.body);
  } catch (_) {
    return const [];
  }
}

Future<List<Price>> _htmlTable(http.Client client, String? url) async {
  final target = url?.trim() ?? '';
  if (target.isEmpty) return const [];
  try {
    final response = await client
        .get(Uri.parse(target), headers: _headers)
        .timeout(const Duration(seconds: 20));
    if (response.statusCode != 200) return const [];
    return parseHtmlPriceTable(response.body);
  } catch (_) {
    return const [];
  }
}

Future<List<Price>> _twelveData(
  http.Client client,
  String ticker,
  String token,
) async {
  try {
    final upper = ticker.toUpperCase();
    final dot = upper.indexOf('.');
    final symbol = dot < 0 ? upper : upper.substring(0, dot);
    final mic = dot < 0 ? '' : upper.substring(dot + 1);
    final query = {
      'symbol': symbol,
      'interval': '1day',
      'apikey': token,
      if (mic.isNotEmpty) 'mic_code': mic,
    };
    final uri = Uri.https('api.twelvedata.com', '/time_series', query);
    final response = await client
        .get(uri, headers: _headers)
        .timeout(const Duration(seconds: 20));
    if (response.statusCode != 200) return const [];
    return parseTwelveDataSeries(response.body);
  } catch (_) {
    return const [];
  }
}

String? _feedProperty(Security security, String name) {
  for (final property in security.properties) {
    if (property.type.toUpperCase() == 'FEED' && property.name == name) {
      return property.value.trim();
    }
  }
  return null;
}

Future<List<Price>> _quandl(
  http.Client client,
  String code,
  String token,
  String? closeColumn,
) async {
  try {
    final uri = Uri.https('www.quandl.com', '/api/v3/datasets/$code/data.json', {
      'api_key': token,
    });
    final response = await client
        .get(uri, headers: _headers)
        .timeout(const Duration(seconds: 20));
    if (response.statusCode != 200) return const [];
    return parseQuandlDataset(response.body, closeColumn: closeColumn);
  } catch (_) {
    return const [];
  }
}

Future<List<Price>> _leeway(
  http.Client client,
  String ticker,
  String token,
) async {
  try {
    final from = DateTime.now().toUtc().subtract(const Duration(days: 3650));
    final start =
        '${from.year.toString().padLeft(4, '0')}-${from.month.toString().padLeft(2, '0')}-${from.day.toString().padLeft(2, '0')}';
    final uri = Uri.https(
      'api.leeway.tech',
      '/api/v1/public/historicalquotes/${ticker.trim().toUpperCase()}',
      {'apitoken': token, 'from': start},
    );
    final response = await client
        .get(uri, headers: _headers)
        .timeout(const Duration(seconds: 20));
    if (response.statusCode != 200) return const [];
    return parseLeewayQuotes(response.body);
  } catch (_) {
    return const [];
  }
}

Future<List<Price>> _eod(
  http.Client client,
  String ticker,
  String token,
) async {
  try {
    final uri = Uri.https(
      'eodhistoricaldata.com',
      '/api/eod/${Uri.encodeComponent(ticker)}',
      {'api_token': token, 'fmt': 'json', 'period': 'd'},
    );
    final response = await client
        .get(uri, headers: _headers)
        .timeout(const Duration(seconds: 20));
    if (response.statusCode != 200) return const [];
    return parseEodHistorical(response.body);
  } catch (_) {
    return const [];
  }
}
