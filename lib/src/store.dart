import 'dart:convert';

import 'package:folio_core/folio_core.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'feeds.dart';

class StoredSession {
  StoredSession({
    required this.label,
    required this.client,
    this.warnings = const [],
    this.sample = false,
  });

  final String label;
  final Client client;
  final List<String> warnings;
  final bool sample;
}

class PortfolioStore {
  static const _key = 'folio.session.v1';

  Future<StoredSession?> load() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_key);
    if (raw == null || raw.isEmpty) return null;
    final json = jsonDecode(raw);
    if (json is! Map) return null;
    final map = json.cast<String, Object?>();
    return StoredSession(
      label: map['label'] as String? ?? 'Portfolio',
      sample: map['sample'] as bool? ?? false,
      warnings:
          (map['warnings'] as List?)?.map((e) => e.toString()).toList() ??
          const [],
      client: Client.fromJson((map['client'] as Map).cast<String, Object?>()),
    );
  }

  Future<QuoteKeys> quoteKeys() async {
    final prefs = await SharedPreferences.getInstance();
    return QuoteKeys(
      finnhub: prefs.getString(_finnhubKey) ?? '',
      alphaVantage: prefs.getString(_alphaVantageKey) ?? '',
      twelveData: prefs.getString(_twelveDataKey) ?? '',
      eod: prefs.getString(_eodKey) ?? '',
      quandl: prefs.getString(_quandlKey) ?? '',
      leeway: prefs.getString(_leewayKey) ?? '',
    );
  }

  Future<void> saveQuoteKeys(QuoteKeys keys) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_finnhubKey, keys.finnhub.trim());
    await prefs.setString(_alphaVantageKey, keys.alphaVantage.trim());
    await prefs.setString(_twelveDataKey, keys.twelveData.trim());
    await prefs.setString(_eodKey, keys.eod.trim());
    await prefs.setString(_quandlKey, keys.quandl.trim());
    await prefs.setString(_leewayKey, keys.leeway.trim());
  }

  static const _finnhubKey = 'folio.quote.finnhub';
  static const _alphaVantageKey = 'folio.quote.alphavantage';
  static const _twelveDataKey = 'folio.quote.twelvedata';
  static const _eodKey = 'folio.quote.eod';
  static const _quandlKey = 'folio.quote.quandl';
  static const _leewayKey = 'folio.quote.leeway';

  Future<void> save(StoredSession session) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _key,
      jsonEncode({
        'label': session.label,
        'sample': session.sample,
        'warnings': session.warnings,
        'client': session.client.toJson(),
      }),
    );
  }
}
