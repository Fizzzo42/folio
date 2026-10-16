import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:folio_core/folio_core.dart';

import 'store.dart';

class Session {
  Session({required this.client, required this.label, this.warnings = const [], this.sample = false});

  final Client client;
  final String label;
  final List<String> warnings;
  final bool sample;

  List<PerformanceSeries>? _series;
  List<Holding>? _holdings;
  List<ActivityEntry>? _activity;
  final Map<String, double?> _irr = {};

  List<PerformanceSeries> get series => _series ??= performanceSeries(client);

  List<Holding> get holdings {
    return _holdings ??= holdingsOf(client).where((holding) => holding.shares != 0).toList()
      ..sort((a, b) => (b.marketValue ?? 0).compareTo(a.marketValue ?? 0));
  }

  List<ActivityEntry> get activity => _activity ??= activityOf(client);

  double? irrFor(String currency) => _irr.putIfAbsent(currency, () => portfolioIrr(client, currency: currency));

  PerformanceSeries? seriesFor(String currency) {
    for (final item in series) {
      if (item.currency == currency) return item;
    }
    return null;
  }
}

class SessionController extends AsyncNotifier<Session> {
  final _store = PortfolioStore();

  @override
  Future<Session> build() async {
    try {
      final stored = await _store.load();
      if (stored != null) {
        return Session(client: stored.client, label: stored.label, warnings: stored.warnings, sample: stored.sample);
      }
    } catch (_) {
      // A damaged local snapshot should not block opening a sample.
    }
    return _fromAsset('assets/samples/client_performance_snapshot.xml', 'Sample · performance snapshot', sample: true);
  }

  Future<void> openBytes(List<int> bytes, {required String label}) async {
    final imported = importPortfolioBytes(bytes, name: label);
    final session = Session(client: imported.client, label: label, warnings: imported.warnings);
    state = AsyncData(session);
    await _persist(session);
  }

  Future<void> openAsset(String asset, String label) async {
    state = const AsyncLoading();
    state = AsyncData(await _fromAsset(asset, label, sample: true));
  }

  Future<String?> mutate(void Function(Client client) change, {String? label}) async {
    final current = state.value;
    if (current == null) return 'Open a portfolio first.';
    try {
      change(current.client);
    } on LedgerException catch (error) {
      return error.message;
    } on FormatException catch (error) {
      return error.message;
    }
    final next = Session(
      client: current.client,
      label: label ?? current.label,
      warnings: current.warnings,
      sample: false,
    );
    state = AsyncData(next);
    await _persist(next);
    return null;
  }

  Future<Session> _fromAsset(String asset, String label, {required bool sample}) async {
    final data = await rootBundle.load(asset);
    final imported = importPortfolioBytes(data.buffer.asUint8List(), name: label);
    final session = Session(client: imported.client, label: label, warnings: imported.warnings, sample: sample);
    await _persist(session);
    return session;
  }

  Future<void> _persist(Session session) async {
    try {
      await _store.save(StoredSession(
        label: session.label,
        client: session.client,
        warnings: session.warnings,
        sample: session.sample,
      ));
    } catch (_) {
      // The in-memory portfolio remains usable when local storage rejects the snapshot.
    }
  }
}

final sessionProvider = AsyncNotifierProvider<SessionController, Session>(SessionController.new);
