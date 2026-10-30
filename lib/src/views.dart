import 'package:flutter/material.dart';
import 'package:folio_core/folio_core.dart';

import 'chart.dart';
import 'dashboard.dart';
import 'format.dart';
import 'motion.dart';
import 'state.dart';
import 'theme.dart';

class OverviewView extends StatelessWidget {
  const OverviewView({super.key, required this.session, required this.onOpen});

  final Session session;
  final void Function(String section) onOpen;

  @override
  Widget build(BuildContext context) {
    final client = session.client;
    final base = client.baseCurrency;
    final performance = session.combined;
    final cash = client.accounts
        .where((a) => a.currency == base)
        .fold<int>(0, (sum, account) => sum + accountBalance(account));
    final total = session.totalInBase();
    final dividends = dividendTotals(client).fold<int>(0, (sum, row) {
      final converted = session.rates.convert(
        row.net,
        row.currency,
        base,
        DateTime.utc(9999, 12, 31),
      );
      return sum + (converted ?? (row.currency == base ? row.net : 0));
    });
    final irr = session.irrCombined();
    final realized = session.gains.total(session.gains.fifo, base);

    final onHero = Colors.white.withValues(alpha: 0.72);
    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 40),
      children: [
        if (session.sample)
          Padding(
            padding: const EdgeInsets.only(bottom: 16),
            child: Text(
              'A sample is open. Use Open or Import a statement when you want your own file.',
              style: Theme.of(context).textTheme.bodyMedium,
            ),
          ),
        Text(session.label, style: Theme.of(context).textTheme.titleLarge),
        const SizedBox(height: 4),
        Text(
          '$base · ${client.securities.length} securities · ${client.accounts.length} accounts',
          style: Theme.of(context).textTheme.bodyMedium,
        ),
        if (session.warnings.isNotEmpty) ...[
          const SizedBox(height: 16),
          for (final warning in session.warnings) _Note(text: warning),
        ],
        const SizedBox(height: 18),
        Container(
          width: double.infinity,
          padding: const EdgeInsets.fromLTRB(22, 22, 22, 20),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(28),
            gradient: folioAccent,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'PORTFOLIO VALUE',
                style: Theme.of(context).textTheme.labelMedium?.copyWith(color: onHero),
              ),
              const SizedBox(height: 8),
              total == null
                  ? Text(
                      '—',
                      style: Theme.of(context).textTheme.headlineLarge?.copyWith(color: Colors.white),
                    )
                  : AnimatedAmount(
                      cents: total,
                      style: Theme.of(context).textTheme.headlineLarge?.copyWith(color: Colors.white),
                    ),
              const SizedBox(height: 10),
              Text(
                formatPercent(performance?.ttwror),
                style: TextStyle(
                  fontFamily: 'SpaceGrotesk',
                  fontSize: 22,
                  fontWeight: FontWeight.w600,
                  color: (performance?.ttwror ?? 0) < 0 ? folioLoss : folioGain,
                ),
              ),
              const SizedBox(height: 16),
              Text(formatAmount(cash), style: const TextStyle(color: Colors.white, fontFamily: 'Manrope', fontWeight: FontWeight.w700, fontSize: 16)),
              Text('Cash · $base', style: TextStyle(color: onHero, fontSize: 12)),
            ],
          ),
        ),
        const SizedBox(height: 16),
        Wrap(
          spacing: 12,
          runSpacing: 12,
          children: [
            _QuietStat(
              label: 'Return',
              value: formatPercent(performance?.ttwror),
              detail: performance == null
                  ? 'No $base history'
                  : '${formatPercent(performance.ttwrorAnnualized)} annualized',
              tone: performance?.ttwror,
            ),
            _QuietStat(
              label: 'IRR',
              value: formatPercent(irr),
              detail: performance == null
                  ? 'Needs a start and an end'
                  : 'Drawdown ${formatPercent(performance.maxDrawdown, signed: false)}',
              tone: irr,
            ),
            _QuietStat(
              label: 'Dividends',
              value: formatAmount(dividends),
              detail: 'Net, in $base',
            ),
            _QuietStat(
              label: 'Realized',
              value: formatAmount(realized, signed: true),
              detail: 'FIFO, in $base',
              tone: realized.toDouble(),
            ),
          ],
        ),
        const SizedBox(height: 28),
        Text('Performance', style: Theme.of(context).textTheme.titleLarge),
        const SizedBox(height: 6),
        Text(
          performance == null || performance.points.length < 2
              ? 'Each day is linked from the previous close, with deposits treated as external flows.'
              : '${formatDate(performance.points.first.date)} – ${formatDate(performance.points.last.date)}',
          style: Theme.of(context).textTheme.bodyMedium,
        ),
        const SizedBox(height: 12),
        performance == null || performance.points.length < 2
            ? Text(
                performance == null || performance.warnings.isEmpty
                    ? 'Nothing in this currency yet.'
                    : performance.warnings.join(' '),
              )
            : Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  ReturnChart(series: performance),
                  const SizedBox(height: 20),
                  Text(
                    'Market value',
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                  const SizedBox(height: 8),
                  ValueChart(series: performance),
                  if (performance.warnings.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    Text(
                      performance.warnings.join(' '),
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ],
                ],
              ),
        if (session.series.where((s) => s.currency != base).isNotEmpty) ...[
          const SizedBox(height: 12),
          Wrap(
            spacing: 12,
            runSpacing: 12,
            children: [
              for (final series in session.series.where(
                (s) => s.currency != base,
              ))
                MetricCard(
                  label: 'Time-weighted return · ${series.currency}',
                  value: formatPercent(series.ttwror),
                  detail:
                      'Ending value ${formatAmount(series.points.last.value, currency: series.currency)}',
                  tone: series.ttwror,
                ),
            ],
          ),
        ],
        const SizedBox(height: 16),
        LayoutBuilder(
          builder: (context, constraints) {
            final stacked = constraints.maxWidth < 860;
            final holdings = _HoldingsPreview(
              session: session,
              onOpen: () => onOpen('holdings'),
            );
            final activity = _ActivityPreview(
              session: session,
              onOpen: () => onOpen('activity'),
            );
            if (stacked) {
              return Column(
                children: [holdings, const SizedBox(height: 12), activity],
              );
            }
            return Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(child: holdings),
                const SizedBox(width: 12),
                Expanded(child: activity),
              ],
            );
          },
        ),
      ],
    );
  }
}

class _QuietStat extends StatelessWidget {
  const _QuietStat({
    required this.label,
    required this.value,
    required this.detail,
    this.tone,
  });

  final String label;
  final String value;
  final String detail;
  final num? tone;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 160,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: Theme.of(context).textTheme.bodySmall),
          const SizedBox(height: 6),
          Text(
            value,
            style: Theme.of(context).textTheme.titleLarge?.copyWith(
              color: tone == null
                  ? null
                  : gainColor(context, tone!),
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
          const SizedBox(height: 4),
          Text(detail, style: Theme.of(context).textTheme.bodySmall),
        ],
      ),
    );
  }
}

class LibraryView extends StatelessWidget {
  const LibraryView({super.key, required this.onOpen, this.insights = false});

  final void Function(String section) onOpen;
  final bool insights;

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.fromLTRB(28, 12, 28, 56),
      children: [
        Text(
          insights ? 'Insights' : 'More',
          style: Theme.of(context).textTheme.headlineMedium,
        ),
        const SizedBox(height: 8),
        Text(
          insights
              ? 'Reports you open when you want the detail. Home already shows the total, the chart, and what you hold.'
              : 'The ledger itself: accounts, securities, prices, and the file structure. Import and export stay in the top bar.',
          style: Theme.of(context).textTheme.bodyMedium,
        ),
        const SizedBox(height: 32),
        if (insights) ...[
          const _LibraryHeading('Reports'),
          _LibraryLink(
            label: 'Assets',
            detail: 'Statement of assets, valued in the base currency.',
            onTap: () => onOpen('assets'),
          ),
          _LibraryLink(
            label: 'Allocation',
            detail: 'Taxonomy pie and the rebalancing table.',
            onTap: () => onOpen('allocation'),
          ),
          _LibraryLink(
            label: 'Payments',
            detail: 'Dividends, interest, taxes, and fees for one year.',
            onTap: () => onOpen('payments'),
          ),
          _LibraryLink(
            label: 'Trades',
            detail: 'Realized gain on each closed sale and delivery.',
            onTap: () => onOpen('trades'),
          ),
        ] else ...[
          const _LibraryHeading('The book'),
          _LibraryLink(
            label: 'Accounts',
            detail: 'Cash balances and the transactions on each account.',
            onTap: () => onOpen('accounts'),
          ),
          _LibraryLink(
            label: 'Securities',
            detail: 'Names, identifiers, and quote charts.',
            onTap: () => onOpen('securities'),
          ),
          _LibraryLink(
            label: 'Prices',
            detail: 'Edit a historic quote.',
            onTap: () => onOpen('prices'),
          ),
          _LibraryLink(
            label: 'Structure',
            detail: 'Dashboards, classifications, plans, and attributes.',
            onTap: () => onOpen('structure'),
          ),
        ],
      ],
    );
  }
}

class _LibraryHeading extends StatelessWidget {
  const _LibraryHeading(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Text(text, style: Theme.of(context).textTheme.labelMedium),
    );
  }
}

class _LibraryLink extends StatelessWidget {
  const _LibraryLink({
    required this.label,
    required this.detail,
    required this.onTap,
  });

  final String label;
  final String detail;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(16),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 14),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(label, style: Theme.of(context).textTheme.titleMedium),
                  const SizedBox(height: 2),
                  Text(detail, style: Theme.of(context).textTheme.bodySmall),
                ],
              ),
            ),
            Icon(
              Icons.arrow_forward,
              size: 18,
              color: Theme.of(context).textTheme.bodySmall?.color,
            ),
          ],
        ),
      ),
    );
  }
}

class HoldingsView extends StatelessWidget {
  const HoldingsView({super.key, required this.session});

  final Session session;

  @override
  Widget build(BuildContext context) {
    final rows = session.holdings;
    return _Page(
      title: 'Holdings',
      subtitle:
          'Shares are summed across portfolios. Cost is a moving average. FIFO realized in ${session.client.baseCurrency} is ${formatAmount(session.gains.total(session.gains.fifo, session.client.baseCurrency), signed: true)}.',
      child: rows.isEmpty
          ? const _Empty(text: 'No shares are currently held.')
          : Column(
              children: [
                for (final holding in rows) ...[
                  _HoldingRow(holding: holding, session: session),
                  const Divider(height: 1),
                ],
              ],
            ),
    );
  }
}

class TradesView extends StatefulWidget {
  const TradesView({super.key, required this.session});

  final Session session;

  @override
  State<TradesView> createState() => _TradesViewState();
}

class _TradesViewState extends State<TradesView> {
  String _method = 'fifo';

  @override
  Widget build(BuildContext context) {
    final report = widget.session.gains;
    final source = _method == 'fifo' ? report.fifo : report.average;
    final rows = source.toList()
      ..sort((a, b) {
        final byDate = b.sold.compareTo(a.sold);
        if (byDate != 0) return byDate;
        return a.security.label.compareTo(b.security.label);
      });
    final currencies = rows.map((row) => row.security.currency).toSet().toList()
      ..sort();
    final totals = currencies
        .map(
          (currency) =>
              '$currency ${formatAmount(report.total(source, currency), signed: true)}',
        )
        .join(' · ');
    final methodLabel = _method == 'fifo' ? 'FIFO' : 'moving average';
    return _Page(
      title: 'Trades',
      subtitle: rows.isEmpty
          ? 'Realized gain is proceeds minus cost, in the security currency.'
          : 'Cost uses $methodLabel across the lots a close consumes. The acquired date is the oldest of those lots. Totals $totals.',
      trailing: Wrap(
        spacing: 8,
        children: [
          ChoiceChip(
            label: const Text('FIFO'),
            selected: _method == 'fifo',
            onSelected: (_) => setState(() => _method = 'fifo'),
          ),
          ChoiceChip(
            label: const Text('Moving average'),
            selected: _method == 'average',
            onSelected: (_) => setState(() => _method = 'average'),
          ),
        ],
      ),
      child: rows.isEmpty
          ? const _Empty(text: 'No closed trades in this ledger.')
          : Column(
              children: [
                for (final row in rows) ...[
                  _TradeRow(row: row, session: widget.session),
                  const Divider(height: 1),
                ],
              ],
            ),
    );
  }
}

class _TradeRow extends StatelessWidget {
  const _TradeRow({required this.row, required this.session});

  final RealizedGain row;
  final Session session;

  @override
  Widget build(BuildContext context) {
    final currency = row.security.currency;
    final portfolio = session.client.portfolios
        .where((item) => item.uuid == row.portfolioId)
        .firstOrNull
        ?.name;
    final kind = row.closing == 'delivery' ? 'Outbound delivery' : 'Sale';
    final charges = [
      if (row.tax != 0) 'tax ${formatAmount(row.tax, currency: currency)}',
      if (row.fee != 0) 'fee ${formatAmount(row.fee, currency: currency)}',
      if (row.unmatchedShares > 0)
        'unmatched ${formatShares(row.unmatchedShares)}',
    ].join(' · ');
    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 8),
      onTap: () => showSecurityDialog(context, row.security),
      title: Text(row.security.label),
      subtitle: Text(
        '$kind · ${formatShares(row.shares)} shares · ${formatDate(row.acquired)} → ${formatDate(row.sold)}'
        ' · cost ${formatAmount(row.cost, currency: currency)}'
        ' · proceeds ${formatAmount(row.proceeds, currency: currency)}'
        '${portfolio == null ? '' : ' · $portfolio'}'
        '${charges.isEmpty ? '' : ' · $charges'}',
      ),
      isThreeLine: true,
      trailing: Text(
        formatAmount(row.gain, currency: currency, signed: true),
        style: TextStyle(
          color: gainColor(context, row.gain),
          fontFeatures: const [FontFeature.tabularFigures()],
        ),
      ),
    );
  }
}

class ActivityView extends StatefulWidget {
  const ActivityView({super.key, required this.session});

  final Session session;

  @override
  State<ActivityView> createState() => _ActivityViewState();
}

class _ActivityViewState extends State<ActivityView> {
  String _filter = 'All';

  @override
  Widget build(BuildContext context) {
    final rows = widget.session.activity.where((row) {
      return switch (_filter) {
        'Trades' =>
          row.kind == ActivityKind.trade || row.kind == ActivityKind.delivery,
        'Cash' => row.kind == ActivityKind.cash,
        'Income' => row.kind == ActivityKind.income,
        'Charges' => row.kind == ActivityKind.charge,
        _ => true,
      };
    }).toList();
    return _Page(
      title: 'Activity',
      subtitle: 'A buy that moves both cash and shares is shown once.',
      trailing: Wrap(
        spacing: 8,
        children: [
          for (final filter in ['All', 'Trades', 'Cash', 'Income', 'Charges'])
            ChoiceChip(
              label: Text(filter),
              selected: _filter == filter,
              onSelected: (_) => setState(() => _filter = filter),
            ),
        ],
      ),
      child: rows.isEmpty
          ? const _Empty(text: 'No transactions in this filter.')
          : Column(
              children: [
                for (final row in rows.take(400))
                  _ActivityTile(entry: row, session: widget.session),
              ],
            ),
    );
  }
}

class AccountsView extends StatelessWidget {
  const AccountsView({super.key, required this.session});

  final Session session;

  @override
  Widget build(BuildContext context) {
    return _Page(
      title: 'Accounts',
      subtitle:
          'Balances follow Portfolio Performance’s sign convention: deposits, dividends, interest, sales, and refunds add; purchases, fees, taxes, and withdrawals subtract.',
      child: session.client.accounts.isEmpty
          ? const _Empty(text: 'No accounts in this file.')
          : Column(
              children: [
                for (final account in session.client.accounts) ...[
                  _AccountCard(account: account, session: session),
                  const SizedBox(height: 12),
                ],
              ],
            ),
    );
  }
}

class SecuritiesView extends StatefulWidget {
  const SecuritiesView({super.key, required this.session});

  final Session session;

  @override
  State<SecuritiesView> createState() => _SecuritiesViewState();
}

class _SecuritiesViewState extends State<SecuritiesView> {
  String _query = '';

  @override
  Widget build(BuildContext context) {
    final query = _query.trim().toLowerCase();
    final securities = widget.session.client.securities.where((security) {
      if (query.isEmpty) return true;
      return security.label.toLowerCase().contains(query) ||
          (security.isin ?? '').toLowerCase().contains(query) ||
          (security.tickerSymbol ?? '').toLowerCase().contains(query);
    }).toList();
    return _Page(
      title: 'Securities',
      subtitle:
          '${widget.session.client.securities.length} instruments, including ones with no open holding.',
      trailing: SizedBox(
        width: 240,
        child: TextField(
          decoration: const InputDecoration(
            prefixIcon: Icon(Icons.search),
            hintText: 'Name, ISIN, ticker',
          ),
          onChanged: (value) => setState(() => _query = value),
        ),
      ),
      child: securities.isEmpty
          ? const _Empty(text: 'Nothing matches that search.')
          : Column(
              children: [
                for (final security in securities)
                  _SecurityTile(security: security),
              ],
            ),
    );
  }
}

String _converterLabel(AttributeType type) {
  final converter = type.converterClass
      ?.split(r'$')
      .last
      .replaceAll('Converter', '');
  if (converter != null && converter.isNotEmpty) return converter;
  return type.target.split('.').last;
}

List<String> _attributeValues(Client client) {
  final lines = <String>[];
  void take(String owner, Map<String, String> values, String targetSuffix) {
    for (final entry in values.entries) {
      AttributeType? type;
      for (final candidate in client.attributeTypes) {
        if (candidate.id == entry.key &&
            candidate.target.endsWith(targetSuffix)) {
          type = candidate;
          break;
        }
      }
      final shown = type == null
          ? entry.value
          : formatAttributeValue(type, entry.value);
      lines.add('$owner · ${type?.name ?? entry.key}: $shown');
    }
  }

  for (final security in client.securities) {
    take(security.label, security.attributes, 'Security');
  }
  for (final account in client.accounts) {
    take(account.name, account.attributes, 'Account');
  }
  for (final portfolio in client.portfolios) {
    take(portfolio.name, portfolio.attributes, 'Portfolio');
  }
  return lines;
}

class StructureView extends StatelessWidget {
  const StructureView({super.key, required this.session, this.onBookPlans});

  final Session session;
  final VoidCallback? onBookPlans;

  @override
  Widget build(BuildContext context) {
    final client = session.client;
    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 20, 20, 32),
      children: [
        Text(
          'Classifications',
          style: Theme.of(context).textTheme.headlineMedium,
        ),
        if (session.client.dashboards.isNotEmpty) ...[
          const SizedBox(height: 16),
          for (final dashboard in session.client.dashboards)
            _Panel(
              title: dashboard.name,
              subtitle: dashboard.configuration.entries
                  .map((entry) => '${entry.key} ${entry.value}')
                  .join(' · '),
              child: DashboardGrid(session: session, dashboard: dashboard),
            ),
        ],
        if (session.client.attributeTypes.isNotEmpty) ...[
          const SizedBox(height: 12),
          _Panel(
            title: 'Custom attributes',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final type in session.client.attributeTypes)
                  Text(
                    '${type.name} · ${_converterLabel(type)}',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                for (final line in _attributeValues(session.client))
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Text(
                      line,
                      style: Theme.of(context).textTheme.bodyMedium,
                    ),
                  ),
              ],
            ),
          ),
        ],
        if (session.client.plans.isNotEmpty) ...[
          const SizedBox(height: 12),
          _Panel(
            title: 'Due plan bookings',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final booking in duePlanBookings(session.client).take(12))
                  Text(
                    '${formatDate(booking.date)} · ${booking.plan.name ?? 'Plan'} · ${formatAmount(booking.amount)} · ${booking.blocked ?? booking.kind}',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                if (onBookPlans != null)
                  Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton(
                      onPressed: onBookPlans,
                      child: const Text('Book due plans'),
                    ),
                  ),
              ],
            ),
          ),
        ],
        const SizedBox(height: 6),
        Text(
          'Taxonomies assign securities and accounts with a weight. 100% is stored as 10,000, the same scale Portfolio Performance uses.',
          style: Theme.of(context).textTheme.bodyMedium,
        ),
        const SizedBox(height: 16),
        if (client.taxonomies.isEmpty)
          const _Empty(
            text:
                'This file has no taxonomies. Open the “Taxonomy cases” sample to see them.',
          )
        else
          for (final taxonomy in client.taxonomies) ...[
            _Panel(
              title: taxonomy.name,
              subtitle: taxonomy.source,
              child: _ClassificationTree(
                node: taxonomy.root,
                client: client,
                depth: 0,
              ),
            ),
            const SizedBox(height: 12),
          ],
        const SizedBox(height: 8),
        Text('Watchlists', style: Theme.of(context).textTheme.headlineSmall),
        const SizedBox(height: 8),
        if (client.watchlists.isEmpty)
          const _Empty(text: 'No watchlists.')
        else
          for (final watchlist in client.watchlists)
            _Panel(
              title: watchlist.name,
              child: Text(
                watchlist.securityIds
                    .map((id) => client.security(id)?.label ?? id)
                    .join(', '),
              ),
            ),
        if (client.bookmarks.isNotEmpty) ...[
          const SizedBox(height: 16),
          Text(
            'Quote bookmarks',
            style: Theme.of(context).textTheme.headlineSmall,
          ),
          const SizedBox(height: 8),
          _Panel(
            title: '${client.bookmarks.length} patterns',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final bookmark in client.bookmarks.take(8))
                  Padding(
                    padding: const EdgeInsets.only(bottom: 6),
                    child: Text(
                      '${bookmark.label}  ·  ${bookmark.pattern}',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ),
              ],
            ),
          ),
        ],
        if (client.plans.isNotEmpty) ...[
          const SizedBox(height: 16),
          Text(
            'Investment plans',
            style: Theme.of(context).textTheme.headlineSmall,
          ),
          const SizedBox(height: 8),
          for (final plan in client.plans)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: _Panel(
                title: plan.name ?? 'Plan',
                subtitle:
                    '${plan.type ?? 'Purchase'} · ${formatAmount(plan.amount)} every ${plan.interval} month(s)',
                child: const SizedBox.shrink(),
              ),
            ),
        ],
      ],
    );
  }
}

class MetricCard extends StatelessWidget {
  const MetricCard({
    super.key,
    required this.label,
    required this.value,
    required this.detail,
    this.tone,
    this.width = 220,
  });

  final String label;
  final String value;
  final String detail;
  final num? tone;
  final double width;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: width,
      child: Card(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(label, style: Theme.of(context).textTheme.bodySmall),
              const SizedBox(height: 8),
              Text(
                value,
                style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                  color: tone == null ? null : gainColor(context, tone!),
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
              const SizedBox(height: 6),
              Text(detail, style: Theme.of(context).textTheme.bodySmall),
            ],
          ),
        ),
      ),
    );
  }
}

class _Panel extends StatelessWidget {
  const _Panel({required this.title, required this.child, this.subtitle});

  final String title;
  final String? subtitle;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title, style: Theme.of(context).textTheme.titleMedium),
            if (subtitle != null && subtitle!.isNotEmpty) ...[
              const SizedBox(height: 4),
              Text(subtitle!, style: Theme.of(context).textTheme.bodySmall),
            ],
            const SizedBox(height: 12),
            child,
          ],
        ),
      ),
    );
  }
}

class _Page extends StatelessWidget {
  const _Page({
    required this.title,
    required this.child,
    this.subtitle,
    this.trailing,
  });

  final String title;
  final String? subtitle;
  final Widget? trailing;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final header = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title, style: Theme.of(context).textTheme.headlineMedium),
        if (subtitle != null) ...[
          const SizedBox(height: 6),
          Text(subtitle!, style: Theme.of(context).textTheme.bodyMedium),
        ],
      ],
    );
    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 20, 20, 32),
      children: [
        LayoutBuilder(
          builder: (context, constraints) {
            if (trailing == null || constraints.maxWidth >= 640) {
              return Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(child: header),
                  if (trailing != null) trailing!,
                ],
              );
            }
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [header, const SizedBox(height: 12), trailing!],
            );
          },
        ),
        const SizedBox(height: 20),
        child,
      ],
    );
  }
}

class _HoldingsPreview extends StatelessWidget {
  const _HoldingsPreview({required this.session, required this.onOpen});

  final Session session;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final rows = session.holdings.take(5).toList();
    return _Panel(
      title: 'Largest holdings',
      child: Column(
        children: [
          if (rows.isEmpty) const Text('No open positions.'),
          for (final holding in rows)
            _HoldingRow(holding: holding, session: session),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton(
              onPressed: onOpen,
              child: const Text('Holdings'),
            ),
          ),
        ],
      ),
    );
  }
}

class _ActivityPreview extends StatelessWidget {
  const _ActivityPreview({required this.session, required this.onOpen});

  final Session session;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final rows = session.activity.take(5).toList();
    return _Panel(
      title: 'Latest activity',
      child: Column(
        children: [
          if (rows.isEmpty) const Text('No transactions.'),
          for (final row in rows) _ActivityTile(entry: row, session: session),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton(
              onPressed: onOpen,
              child: const Text('Full activity'),
            ),
          ),
        ],
      ),
    );
  }
}

class _HoldingRow extends StatelessWidget {
  const _HoldingRow({required this.holding, required this.session});

  final Holding holding;
  final Session session;

  @override
  Widget build(BuildContext context) {
    final gain = holding.unrealizedGain;
    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 8),
      onTap: () => showSecurityDialog(context, holding.security),
      title: Text(holding.security.label),
      subtitle: Text(
        '${formatShares(holding.shares)} shares · ${holding.security.currency}${holding.quote == null ? '' : ' · quote ${formatQuote(holding.quote!)}'}',
      ),
      trailing: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 148),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Text(
              holding.marketValue == null
                  ? '—'
                  : formatAmount(
                      holding.marketValue!,
                      currency: holding.security.currency,
                    ),
              textAlign: TextAlign.right,
              style: const TextStyle(
                fontFeatures: [FontFeature.tabularFigures()],
              ),
            ),
            if (gain != null)
              Text(
                formatAmount(gain, signed: true),
                textAlign: TextAlign.right,
                style: TextStyle(color: gainColor(context, gain), fontSize: 12),
              ),
          ],
        ),
      ),
    );
  }
}

class _ActivityTile extends StatelessWidget {
  const _ActivityTile({required this.entry, required this.session});

  final ActivityEntry entry;
  final Session session;

  @override
  Widget build(BuildContext context) {
    final security = session.client.security(entry.securityId);
    final where = [
      entry.accountName,
      entry.portfolioName,
    ].whereType<String>().join(' · ');
    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 8),
      title: Text(
        '${entry.title}${security == null ? '' : ' · ${security.label}'}',
      ),
      subtitle: Text(
        '${formatDate(entry.date)}${where.isEmpty ? '' : ' · $where'}${entry.shares == null ? '' : ' · ${formatShares(entry.shares!)} sh'}',
      ),
      trailing: Text(
        formatAmount(entry.amount, currency: entry.currency, signed: true),
        style: TextStyle(
          color: gainColor(context, entry.amount),
          fontFeatures: const [FontFeature.tabularFigures()],
        ),
      ),
    );
  }
}

class _AccountCard extends StatelessWidget {
  const _AccountCard({required this.account, required this.session});

  final Account account;
  final Session session;

  @override
  Widget build(BuildContext context) {
    final balance = accountBalance(account);
    final recent = [...account.transactions]
      ..sort((a, b) => b.date.compareTo(a.date));
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    account.name,
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                ),
                Text(
                  formatAmount(balance, currency: account.currency),
                  style: Theme.of(context).textTheme.titleLarge?.copyWith(
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ],
            ),
            Text(
              '${account.transactions.length} transactions${account.retired ? ' · retired' : ''}',
            ),
            const SizedBox(height: 8),
            for (final tx in recent.take(4))
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 2),
                child: Row(
                  children: [
                    SizedBox(
                      width: 96,
                      child: Text(
                        formatDate(tx.date),
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ),
                    Expanded(child: Text(tx.type.code.replaceAll('_', ' '))),
                    Text(
                      formatAmount(signedAccountAmount(tx), signed: true),
                      style: const TextStyle(
                        fontFeatures: [FontFeature.tabularFigures()],
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _SecurityTile extends StatelessWidget {
  const _SecurityTile({required this.security});

  final Security security;

  @override
  Widget build(BuildContext context) {
    final quote =
        security.latest ??
        (security.prices.isEmpty ? null : security.prices.last);
    final id = [
      security.isin,
      security.tickerSymbol,
      security.wkn,
    ].whereType<String>().where((s) => s.isNotEmpty).join(' · ');
    return ListTile(
      onTap: () => showSecurityDialog(context, security),
      title: Text(security.label),
      subtitle: Text(
        '${security.currency}${id.isEmpty ? '' : ' · $id'}${security.retired ? ' · retired' : ''}',
      ),
      trailing: quote == null
          ? const Text('No quote')
          : Text(
              '${formatQuote(quote.value)}\n${formatDate(quote.date)}',
              textAlign: TextAlign.right,
            ),
    );
  }
}

class _ClassificationTree extends StatelessWidget {
  const _ClassificationTree({
    required this.node,
    required this.client,
    required this.depth,
  });

  final ClassificationNode node;
  final Client client;
  final int depth;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.only(left: depth * 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '${node.name} · ${formatWeight(node.weight)}',
            style: Theme.of(context).textTheme.titleSmall,
          ),
          for (final assignment in node.assignments)
            Padding(
              padding: const EdgeInsets.only(left: 12, top: 2),
              child: Text(
                '${_vehicleName(client, assignment)} · ${formatWeight(assignment.weight)}',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
          for (final child in node.children)
            _ClassificationTree(node: child, client: client, depth: depth + 1),
        ],
      ),
    );
  }
}

String _vehicleName(Client client, Assignment assignment) {
  if (assignment.kind == 'account') {
    return client.account(assignment.investmentVehicleId)?.name ?? 'Account';
  }
  return client.security(assignment.investmentVehicleId)?.label ?? 'Security';
}

Future<void> showSecurityDialog(BuildContext context, Security security) {
  final prices = [...security.prices]..sort((a, b) => a.date.compareTo(b.date));
  final latest = security.latest ?? (prices.isEmpty ? null : prices.last);
  final id = [
    security.isin,
    security.tickerSymbol,
    security.wkn,
  ].whereType<String>().where((value) => value.isNotEmpty).join(' · ');
  return showDialog<void>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(security.label),
      content: SizedBox(
        width: 520,
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                '${security.currency}${id.isEmpty ? '' : ' · $id'}${security.retired ? ' · retired' : ''}',
              ),
              const SizedBox(height: 8),
              Text(
                latest == null
                    ? 'No quotes in this file.'
                    : 'Latest ${formatQuote(latest.value)} on ${formatDate(latest.date)} · ${prices.length} prices',
              ),
              if (prices.length >= 2) ...[
                const SizedBox(height: 12),
                QuoteChart(prices: prices),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Close'),
        ),
      ],
    ),
  );
}

class _Empty extends StatelessWidget {
  const _Empty({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) =>
      Padding(padding: const EdgeInsets.all(20), child: Text(text));
}

class _Note extends StatelessWidget {
  const _Note({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.primary.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Text(text),
    );
  }
}
