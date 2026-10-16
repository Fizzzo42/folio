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

/// Tries Yahoo Finance, then Stooq. Both are public and need no key.
/// Returns null when neither source answers with a close.
Future<QuoteFetch?> fetchQuotes(http.Client client, Security security) async {
  for (final symbol in yahooSymbols(security)) {
    final prices = await _yahoo(client, symbol);
    if (prices.isNotEmpty) return QuoteFetch(prices, 'YAHOO');
  }
  for (final symbol in stooqSymbols(security)) {
    final prices = await _stooq(client, symbol);
    if (prices.isNotEmpty) return QuoteFetch(prices, 'STOQQ');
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
