import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:folio_core/folio_core.dart';

import 'store.dart';

class Session {
  Session({
    required this.client,
    required this.label,
    this.warnings = const [],
    this.sample = false,
    ExchangeRates? rates,
  }) : rates = rates ?? ExchangeRates.empty();

  final Client client;
  final String label;
  final List<String> warnings;
  final bool sample;
  final ExchangeRates rates;

  List<PerformanceSeries>? _series;
  PerformanceSeries? _combined;
  List<Holding>? _holdings;
  List<ActivityEntry>? _activity;
  GainReport? _gains;
  final Map<String, double?> _irr = {};

  List<PerformanceSeries> get series => _series ??= performanceSeries(client);

  PerformanceSeries? get combined {
    if (rates.isEmpty) return seriesFor(client.baseCurrency);
    return _combined ??= ttwrorConverted(
      client,
      rates,
      currency: client.baseCurrency,
    );
  }

  GainReport get gains => _gains ??= gainReport(client, rates: rates);

  int? totalInBase({DateTime? asOf}) =>
      portfolioTotal(client, rates, currency: client.baseCurrency, asOf: asOf);

  double? irrCombined() {
    if (rates.isEmpty) return irrFor(client.baseCurrency);
    return _irr.putIfAbsent('combined:${client.baseCurrency}', () {
      final series = combined;
      if (series == null) return null;
      return irrOfSeries(series);
    });
  }

  List<Holding> get holdings {
    return _holdings ??=
        holdingsOf(client).where((holding) => holding.shares != 0).toList()
          ..sort((a, b) => (b.marketValue ?? 0).compareTo(a.marketValue ?? 0));
  }

  List<ActivityEntry> get activity => _activity ??= activityOf(client);

  double? irrFor(String currency) => _irr.putIfAbsent(
    currency,
    () => portfolioIrr(client, currency: currency),
  );

  PerformanceSeries? seriesFor(String currency) {
    for (final item in series) {
      if (item.currency == currency) return item;
    }
    return null;
  }
}

class SessionController extends AsyncNotifier<Session> {
  final _store = PortfolioStore();
  ExchangeRates _rates = ExchangeRates.empty();

  /// Parsed once per process. The history is large, and reading it again under
  /// the widget-test binding does not finish.
  static ExchangeRates? _sharedRates;

  @override
  Future<Session> build() async {
    await _loadRates();
    try {
      final stored = await _store.load();
      if (stored != null) {
        return Session(
          client: stored.client,
          label: stored.label,
          warnings: stored.warnings,
          sample: stored.sample,
          rates: _rates,
        );
      }
    } catch (_) {
      // A damaged local snapshot should not block opening a sample.
    }
    return _fromAsset(
      'assets/samples/client_performance_snapshot.xml',
      'Sample · performance snapshot',
      sample: true,
    );
  }

  Future<void> openBytes(
    List<int> bytes, {
    required String label,
    String? password,
  }) async {
    final imported = importPortfolioBytes(
      bytes,
      name: label,
      password: password,
    );
    final session = Session(
      client: imported.client,
      label: label,
      warnings: imported.warnings,
      rates: _rates,
    );
    state = AsyncData(session);
    await _persist(session);
  }

  Future<void> openAsset(String asset, String label) async {
    state = const AsyncLoading();
    state = AsyncData(await _fromAsset(asset, label, sample: true));
  }

  Future<String?> mutate(
    void Function(Client client) change, {
    String? label,
  }) async {
    final current = state.value;
    if (current == null) return 'Open a portfolio first.';
    try {
      change(current.client);
    } on LedgerException catch (error) {
      return error.message;
    } on FormatException catch (error) {
      return error.message;
    } on CsvImportException catch (error) {
      return error.message;
    } on StatementImportException catch (error) {
      return error.message;
    }
    final next = Session(
      client: current.client,
      label: label ?? current.label,
      warnings: current.warnings,
      sample: false,
      rates: current.rates,
    );
    state = AsyncData(next);
    await _persist(next);
    return null;
  }

  Future<Session> _fromAsset(
    String asset,
    String label, {
    required bool sample,
  }) async {
    final data = await rootBundle.load(asset);
    final imported = importPortfolioBytes(
      data.buffer.asUint8List(),
      name: label,
    );
    final session = Session(
      client: imported.client,
      label: label,
      warnings: imported.warnings,
      sample: sample,
      rates: _rates,
    );
    await _persist(session);
    return session;
  }

  Future<String?> importCsvText(String csv, {String? name}) {
    return mutate((client) => importBrokerCsv(client, csv, name: name));
  }

  Future<String?> importStatementBytes(List<int> bytes) {
    return mutate((client) {
      final header = bytes.length >= 5
          ? String.fromCharCodes(bytes.take(5))
          : '';
      if (header == '%PDF-') {
        importBrokerPdf(client, bytes);
      } else {
        importBrokerStatement(client, decodeStatementText(bytes));
      }
    });
  }

  Future<String?> importCsvAsset(String asset) async {
    final text = await rootBundle.loadString(asset);
    return importCsvText(text);
  }

  Future<void> replaceRates(ExchangeRates rates) async {
    _rates = rates;
    _sharedRates = rates;
    final current = state.value;
    if (current == null) return;
    final next = Session(
      client: current.client,
      label: current.label,
      warnings: current.warnings,
      sample: current.sample,
      rates: rates,
    );
    state = AsyncData(next);
  }

  Future<void> _loadRates() async {
    final shared = _sharedRates;
    if (shared != null && !shared.isEmpty) {
      _rates = shared;
      return;
    }
    if (!_rates.isEmpty) return;
    try {
      final csv = await rootBundle.loadString('assets/ecb/eurofxref.csv');
      _rates = ExchangeRates.parseCsv(csv);
      if (!_rates.isEmpty) _sharedRates = _rates;
    } catch (_) {
      _rates = ExchangeRates.empty();
    }
  }

  Future<void> startFresh() async {
    final account = Account(uuid: newId(), name: 'Cash', currency: 'EUR');
    final client = Client(
      baseCurrency: 'EUR',
      accounts: [account],
      portfolios: [
        Portfolio(
          uuid: newId(),
          name: 'Portfolio',
          referenceAccountId: account.uuid,
        ),
      ],
    );
    final session = Session(
      client: client,
      label: 'My portfolio',
      rates: _rates,
    );
    state = AsyncData(session);
    await _persist(session);
  }

  Future<void> _persist(Session session) async {
    try {
      await _store.save(
        StoredSession(
          label: session.label,
          client: session.client,
          warnings: session.warnings,
          sample: session.sample,
        ),
      );
    } catch (_) {
      // The in-memory portfolio remains usable when local storage rejects the snapshot.
    }
  }
}

final sessionProvider = AsyncNotifierProvider<SessionController, Session>(
  SessionController.new,
);
