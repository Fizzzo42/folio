import 'package:flutter/material.dart';
import 'package:folio_core/folio_core.dart';

import 'format.dart';
import 'state.dart';
import 'theme.dart';

/// Live reading of one saved Portfolio Performance dashboard.
class DashboardGrid extends StatelessWidget {
  const DashboardGrid({
    super.key,
    required this.session,
    required this.dashboard,
  });

  final Session session;
  final Dashboard dashboard;

  @override
  Widget build(BuildContext context) {
    final figures = _Figures(session);
    return LayoutBuilder(
      builder: (context, constraints) {
        final stacked = constraints.maxWidth < 840;
        final columns = [
          for (final column in dashboard.columns)
            _ColumnView(dashboard: dashboard, column: column, figures: figures),
        ];
        if (stacked) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: columns,
          );
        }
        return Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [for (final column in columns) Expanded(child: column)],
        );
      },
    );
  }
}

class _ColumnView extends StatelessWidget {
  const _ColumnView({
    required this.dashboard,
    required this.column,
    required this.figures,
  });

  final Dashboard dashboard;
  final DashboardColumn column;
  final _Figures figures;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(right: 8, bottom: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [for (final widget in column.widgets) _tile(context, widget)],
      ),
    );
  }

  Widget _tile(BuildContext context, DashboardWidgetModel widget) {
    if (widget.type == 'HEADING' || widget.type == 'DESCRIPTION') {
      return Padding(
        padding: const EdgeInsets.fromLTRB(4, 12, 4, 6),
        child: Text(
          widget.label,
          style: Theme.of(context).textTheme.titleMedium,
        ),
      );
    }
    final reading = figures.read(dashboard, widget);
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(widget.label, style: Theme.of(context).textTheme.bodySmall),
            const SizedBox(height: 6),
            Text(
              reading.value,
              style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                color: reading.tone == null
                    ? null
                    : gainColor(context, reading.tone!),
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
            const SizedBox(height: 4),
            Text(
              '${widget.type} · ${reading.detail}',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
        ),
      ),
    );
  }
}

class _Reading {
  _Reading(this.value, this.detail, [this.tone]);
  final String value;
  final String detail;
  final num? tone;
}

class _Figures {
  _Figures(this.session);

  final Session session;
  final _series = <String, PerformanceSeries>{};
  final _statements = <String, PerformanceStatement>{};

  DateTime get _asOf {
    final points = session.combined?.points;
    if (points != null && points.isNotEmpty) return points.last.date;
    final now = DateTime.now().toUtc();
    return DateTime.utc(now.year, now.month, now.day);
  }

  _Reading read(Dashboard dashboard, DashboardWidgetModel widget) {
    final code =
        widget.configuration['REPORTING_PERIOD'] ??
        dashboard.configuration['REPORTING_PERIOD'] ??
        '';
    final series = _seriesFor(code);
    final base = session.client.baseCurrency;
    switch (widget.type) {
      case 'TTWROR':
        return _Reading(
          formatPercent(series.ttwror),
          _detail(code),
          series.ttwror,
        );
      case 'TTWROR_ANNUALIZED':
        return _Reading(
          formatPercent(series.ttwrorAnnualized),
          _detail(code),
          series.ttwrorAnnualized,
        );
      case 'IRR':
        final irr = irrOfSeries(series);
        return _Reading(formatPercent(irr), _detail(code), irr);
      case 'ABSOLUTE_CHANGE':
        final change = series.points.length < 2
            ? 0
            : series.points.last.value - series.points.first.value;
        return _Reading(
          formatAmount(change, signed: true),
          'End minus start · $base',
          change,
        );
      case 'DELTA':
        return _Reading(
          formatAmount(series.capitalDelta, signed: true),
          'Closing value minus invested capital · $base',
          series.capitalDelta,
        );
      case 'ABSOLUTE_DELTA':
        final sinceStart = _absoluteDelta(series);
        return _Reading(
          formatAmount(sinceStart, signed: true),
          'Closing value minus invested capital since the first flow · $base',
          sinceStart,
        );
      case 'TOTAL_SUM':
        final total = series.points.isEmpty ? null : series.points.last.value;
        return _Reading(
          total == null ? '—' : formatAmount(total),
          'Closing value · $base',
          total,
        );
      case 'MAXDRAWDOWN':
        return _Reading(
          formatPercent(series.maxDrawdown, signed: false),
          _detail(code),
          series.maxDrawdown,
        );
      case 'MAXDRAWDOWNDURATION':
        return _Reading('${series.maxDrawdownDuration} days', _detail(code));
      case 'VOLATILITY':
        return _Reading(
          formatPercent(series.volatility, signed: false),
          'Log returns, exchange days',
        );
      case 'SEMIVOLATILITY':
        return _Reading(
          formatPercent(series.semiVolatility, signed: false),
          'Days below the mean log return',
        );
      case 'CALCULATION':
        final statement = _statementFor(code);
        return _Reading(
          formatAmount(statement.finalValue),
          'Start ${formatAmount(statement.initialValue)} · realized ${formatAmount(statement.realizedCapitalGains, signed: true)} · earnings ${formatAmount(statement.earnings, signed: true)}',
          statement.finalValue - statement.initialValue,
        );
      default:
        return _Reading('—', 'This widget type is stored and not drawn yet');
    }
  }

  String _detail(String code) {
    if (code.isEmpty) return 'Full history · ${session.client.baseCurrency}';
    final window = reportingWindow(code, _asOf);
    if (window == null) return code;
    return '${formatDate(window.start)} – ${formatDate(window.end)}';
  }

  PerformanceSeries _seriesFor(String code) {
    return _series.putIfAbsent(code, () {
      final window = reportingWindow(code, _asOf);
      return ttwrorConverted(
        session.client,
        session.rates,
        currency: session.client.baseCurrency,
        start: window?.start,
        end: window?.end,
      );
    });
  }

  int _absoluteDelta(PerformanceSeries window) {
    final life = session.combined;
    if (life == null || life.points.isEmpty || window.points.isEmpty) {
      return window.capitalDelta;
    }
    final end = window.points.last.date;
    var flows = 0;
    for (final point in life.points.skip(1)) {
      if (point.date.isAfter(end)) break;
      flows += point.inbound - point.outbound;
    }
    return window.points.last.value - flows;
  }

  PerformanceStatement _statementFor(String code) {
    return _statements.putIfAbsent(code, () {
      final window = reportingWindow(code, _asOf);
      final end = window?.end ?? _asOf;
      final start = window?.start ?? end.subtract(const Duration(days: 365));
      return performanceStatement(
        session.client,
        session.rates,
        start: start,
        end: end,
      );
    });
  }
}
