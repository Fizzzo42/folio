import 'package:flutter/material.dart';
import 'package:folio_core/folio_core.dart';

import 'format.dart';
import 'state.dart';

class AssetsView extends StatelessWidget {
  const AssetsView({super.key, required this.session});

  final Session session;

  @override
  Widget build(BuildContext context) {
    final statement = statementOfAssets(session.client, session.rates);
    final asOf = statement.asOf == null
        ? 'the latest date in the file'
        : formatDate(statement.asOf!);
    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 20, 20, 32),
      children: [
        Text(
          'Statement of assets',
          style: Theme.of(context).textTheme.headlineMedium,
        ),
        const SizedBox(height: 6),
        Text(
          'Market value on $asOf, in ${statement.currency}. The share is that value divided by the total.',
          style: Theme.of(context).textTheme.bodyMedium,
        ),
        if (statement.missing.isNotEmpty) ...[
          const SizedBox(height: 12),
          Text(
            'No exchange rate for ${statement.missing.join(', ')}. Those lines stay out of the total.',
          ),
        ],
        const SizedBox(height: 16),
        if (statement.lines.isEmpty)
          const _Empty(
            text:
                'Nothing is held. A security with shares, or an account with a balance, shows up here.',
          )
        else ...[
          _Table(
            headers: const ['Name', 'Holding', 'Value', 'Share'],
            rows: [
              for (final line in statement.lines)
                [
                  line.name,
                  line.kind == 'cash'
                      ? 'Cash · ${line.currency}'
                      : '${line.shares == null ? '' : formatShares(line.shares!)} · ${line.quote == null ? 'no quote' : formatQuote(line.quote!)}',
                  line.value == null
                      ? '${line.currency} ${formatAmount(line.nativeValue)}'
                      : formatAmount(line.value!, currency: statement.currency),
                  formatPercent(line.share, signed: false),
                ],
              [
                'Total',
                '',
                formatAmount(statement.total, currency: statement.currency),
                statement.total == 0 ? '—' : '100.00%',
              ],
            ],
          ),
        ],
      ],
    );
  }
}

class AllocationView extends StatefulWidget {
  const AllocationView({super.key, required this.session});

  final Session session;

  @override
  State<AllocationView> createState() => _AllocationViewState();
}

class _AllocationViewState extends State<AllocationView> {
  String? _taxonomyId;

  @override
  Widget build(BuildContext context) {
    final taxonomies = widget.session.client.taxonomies;
    final selected = taxonomies.cast<Taxonomy?>().firstWhere(
      (taxonomy) => taxonomy!.id == _taxonomyId,
      orElse: () => taxonomies.isEmpty ? null : taxonomies.first,
    );
    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 20, 20, 32),
      children: [
        Text('Allocation', style: Theme.of(context).textTheme.headlineMedium),
        const SizedBox(height: 6),
        Text(
          'Each slice is a top-level category. The target is that category’s weight of what is already classified. The difference is actual minus target.',
          style: Theme.of(context).textTheme.bodyMedium,
        ),
        const SizedBox(height: 16),
        if (taxonomies.isEmpty)
          const _Empty(
            text:
                'This file has no taxonomies. Open the Taxonomy cases sample to see an allocation.',
          )
        else ...[
          if (taxonomies.length > 1)
            DropdownButton<String>(
              value: selected!.id,
              items: [
                for (final taxonomy in taxonomies)
                  DropdownMenuItem(
                    value: taxonomy.id,
                    child: Text(taxonomy.name),
                  ),
              ],
              onChanged: (id) => setState(() => _taxonomyId = id),
            ),
          if (selected != null)
            _AllocationBody(session: widget.session, taxonomy: selected),
        ],
      ],
    );
  }
}

class _AllocationBody extends StatelessWidget {
  const _AllocationBody({required this.session, required this.taxonomy});

  final Session session;
  final Taxonomy taxonomy;

  @override
  Widget build(BuildContext context) {
    final report = taxonomyAllocation(session.client, taxonomy, session.rates);
    final slices = report.slices;
    final sliceTotal = slices.fold<int>(0, (sum, node) => sum + node.actual);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(report.name, style: Theme.of(context).textTheme.titleLarge),
        const SizedBox(height: 12),
        if (slices.isEmpty)
          const _Empty(text: 'Nothing in this taxonomy has a market value.')
        else
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final chart = _Pie(slices: slices);
                  final legend = Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      for (var i = 0; i < slices.length; i++)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: Row(
                            children: [
                              Container(
                                width: 12,
                                height: 12,
                                color: _sliceColor(slices[i], i),
                              ),
                              const SizedBox(width: 8),
                              Expanded(child: Text(slices[i].name)),
                              Text(
                                '${formatAmount(slices[i].actual)} · ${formatPercent(sliceTotal == 0 ? null : slices[i].actual / sliceTotal, signed: false)}',
                                style: const TextStyle(
                                  fontFeatures: [FontFeature.tabularFigures()],
                                ),
                              ),
                            ],
                          ),
                        ),
                    ],
                  );
                  if (constraints.maxWidth < 640) {
                    return Column(
                      children: [chart, const SizedBox(height: 12), legend],
                    );
                  }
                  return Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      chart,
                      const SizedBox(width: 24),
                      Expanded(child: legend),
                    ],
                  );
                },
              ),
            ),
          ),
        const SizedBox(height: 16),
        Text('Rebalancing', style: Theme.of(context).textTheme.titleLarge),
        const SizedBox(height: 8),
        _Table(
          headers: const ['Category', 'Actual', 'Target', 'Difference'],
          rows: [
            for (final row in _flatten(report.classification, 0))
              [
                '${'  ' * row.$1}${row.$2.name}',
                formatAmount(row.$2.actual),
                row.$2.target == null ? '—' : formatAmount(row.$2.target!),
                row.$2.delta == null
                    ? '—'
                    : formatAmount(row.$2.delta!, signed: true),
              ],
            if (report.unassigned.actual != 0) ...[
              [
                'Unassigned',
                formatAmount(report.unassigned.actual),
                formatAmount(0),
                formatAmount(report.unassigned.actual, signed: true),
              ],
              for (final child in report.unassigned.children)
                ['  ${child.name}', formatAmount(child.actual), '—', '—'],
            ],
          ],
        ),
        if (report.missing.isNotEmpty) ...[
          const SizedBox(height: 8),
          Text('No exchange rate for ${report.missing.join(', ')}.'),
        ],
      ],
    );
  }
}

class PaymentsView extends StatefulWidget {
  const PaymentsView({super.key, required this.session});

  final Session session;

  @override
  State<PaymentsView> createState() => _PaymentsViewState();
}

class _PaymentsViewState extends State<PaymentsView> {
  PaymentMode _mode = PaymentMode.earnings;
  int? _year;

  @override
  Widget build(BuildContext context) {
    final years = paymentYears(widget.session.client, mode: _mode);
    final year = years.contains(_year)
        ? _year!
        : (years.isEmpty ? DateTime.now().year : years.last);
    final calendar = paymentCalendar(
      widget.session.client,
      widget.session.rates,
      year: year,
      mode: _mode,
    );
    const labels = [
      'Jan',
      'Feb',
      'Mar',
      'Apr',
      'May',
      'Jun',
      'Jul',
      'Aug',
      'Sep',
      'Oct',
      'Nov',
      'Dec',
    ];
    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 20, 20, 32),
      children: [
        Text('Payments', style: Theme.of(context).textTheme.headlineMedium),
        const SizedBox(height: 6),
        Text(
          'Dividends and interest are gross. Taxes and fees are shown in their own columns, as negative amounts. Figures are in ${calendar.currency}.',
          style: Theme.of(context).textTheme.bodyMedium,
        ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            for (final mode in PaymentMode.values)
              ChoiceChip(
                label: Text(_modeLabel(mode)),
                selected: _mode == mode,
                onSelected: (_) => setState(() => _mode = mode),
              ),
            if (years.length > 1)
              DropdownButton<int>(
                value: year,
                items: [
                  for (final item in years)
                    DropdownMenuItem(value: item, child: Text('$item')),
                ],
                onChanged: (value) => setState(() => _year = value),
              )
            else
              Text('$year', style: Theme.of(context).textTheme.titleMedium),
          ],
        ),
        const SizedBox(height: 16),
        if (calendar.lines.isEmpty)
          _Empty(text: 'No ${_modeLabel(_mode).toLowerCase()} in $year.')
        else ...[
          SizedBox(
            height: 92,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: 12,
              separatorBuilder: (_, __) => const SizedBox(width: 8),
              itemBuilder: (context, index) {
                final amount = calendar.months[index];
                return SizedBox(
                  width: 88,
                  child: Card(
                    child: Padding(
                      padding: const EdgeInsets.all(10),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            labels[index],
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                          const Spacer(),
                          Text(
                            amount == 0
                                ? '—'
                                : formatAmount(amount, signed: true),
                            style: Theme.of(context).textTheme.bodyMedium
                                ?.copyWith(
                                  fontFeatures: const [
                                    FontFeature.tabularFigures(),
                                  ],
                                ),
                          ),
                        ],
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
          const SizedBox(height: 16),
          _Table(
            headers: ['Name', ...labels, 'Total'],
            rows: [
              for (final line in calendar.lines)
                [
                  line.name,
                  for (final amount in line.months)
                    amount == 0 ? '' : formatAmount(amount, signed: true),
                  formatAmount(line.total, signed: true),
                ],
              [
                'Total',
                for (final amount in calendar.months)
                  amount == 0 ? '' : formatAmount(amount, signed: true),
                formatAmount(calendar.total, signed: true),
              ],
            ],
          ),
        ],
        if (calendar.missing.isNotEmpty) ...[
          const SizedBox(height: 8),
          Text('No exchange rate for ${calendar.missing.join(', ')}.'),
        ],
      ],
    );
  }
}

class PricesView extends StatefulWidget {
  const PricesView({super.key, required this.session, required this.onChange});

  final Session session;
  final Future<String?> Function(void Function(Client client) change) onChange;

  @override
  State<PricesView> createState() => _PricesViewState();
}

class _PricesViewState extends State<PricesView> {
  String? _securityId;
  final _date = TextEditingController();
  final _quote = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _date.dispose();
    _quote.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final securities = [...widget.session.client.securities]
      ..sort((a, b) => a.label.compareTo(b.label));
    final selected = securities.cast<Security?>().firstWhere(
      (security) => security!.uuid == _securityId,
      orElse: () => securities.isEmpty ? null : securities.first,
    );
    final prices = [...?selected?.prices]
      ..sort((a, b) => b.date.compareTo(a.date));
    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 20, 20, 32),
      children: [
        Text(
          'Historical prices',
          style: Theme.of(context).textTheme.headlineMedium,
        ),
        const SizedBox(height: 6),
        Text(
          'A date that already has a price is replaced. The latest price is the one the holdings use.',
          style: Theme.of(context).textTheme.bodyMedium,
        ),
        const SizedBox(height: 16),
        if (securities.isEmpty)
          const _Empty(text: 'Add a security before editing prices.')
        else ...[
          DropdownButton<String>(
            value: selected!.uuid,
            isExpanded: true,
            items: [
              for (final security in securities)
                DropdownMenuItem(
                  value: security.uuid,
                  child: Text(security.label),
                ),
            ],
            onChanged: (id) => setState(() {
              _securityId = id;
              _error = null;
            }),
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 12,
            runSpacing: 12,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              SizedBox(
                width: 160,
                child: TextField(
                  controller: _date,
                  decoration: const InputDecoration(
                    labelText: 'Date',
                    hintText: '2015-01-02',
                  ),
                ),
              ),
              SizedBox(
                width: 160,
                child: TextField(
                  controller: _quote,
                  decoration: const InputDecoration(
                    labelText: 'Quote',
                    hintText: '77.48',
                  ),
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                ),
              ),
              FilledButton(
                onPressed: () => _save(selected),
                child: const Text('Save price'),
              ),
            ],
          ),
          if (_error != null) ...[
            const SizedBox(height: 8),
            Text(
              _error!,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ],
          const SizedBox(height: 16),
          if (prices.isEmpty)
            const _Empty(text: 'No historic prices yet.')
          else
            _Table(
              headers: const ['Date', 'Quote', ''],
              rows: [
                for (final price in prices)
                  [
                    formatDate(price.date),
                    formatQuote(price.value),
                    price.date.toIso8601String(),
                  ],
              ],
              trailing: (row) => IconButton(
                tooltip: 'Delete price',
                onPressed: () => _delete(selected, row[2]),
                icon: const Icon(Icons.delete_outline),
              ),
            ),
        ],
      ],
    );
  }

  Future<void> _save(Security security) async {
    final parsed = DateTime.tryParse(_date.text.trim());
    if (parsed == null) {
      setState(() => _error = 'Use a date like 2015-01-02.');
      return;
    }
    int quote;
    try {
      quote = parseScaled(_normalizeDecimal(_quote.text), quoteScale);
    } on FormatException {
      setState(
        () => _error = 'Enter the quote with a decimal point, such as 77.48.',
      );
      return;
    }
    final error = await widget.onChange((client) {
      final current = client.security(security.uuid);
      if (current == null) return;
      setQuote(client, current, date: parsed, quote: quote);
    });
    if (!mounted) return;
    setState(() => _error = error);
    if (error == null) {
      _date.clear();
      _quote.clear();
    }
  }

  Future<void> _delete(Security security, String iso) async {
    final parsed = DateTime.tryParse(iso);
    if (parsed == null) return;
    final error = await widget.onChange((client) {
      final current = client.security(security.uuid);
      if (current == null) return;
      removeQuote(client, current, parsed);
    });
    if (!mounted) return;
    setState(() => _error = error);
  }
}

String _normalizeDecimal(String raw) {
  var text = raw.trim().replaceAll(' ', '');
  if (text.contains(',')) {
    text = text.replaceAll('.', '').replaceAll(',', '.');
  }
  return text;
}

String _modeLabel(PaymentMode mode) {
  return switch (mode) {
    PaymentMode.dividends => 'Dividends',
    PaymentMode.interest => 'Interest',
    PaymentMode.earnings => 'Earnings',
    PaymentMode.taxes => 'Taxes',
    PaymentMode.fees => 'Fees',
  };
}

List<(int, AllocationNode)> _flatten(AllocationNode node, int depth) {
  final rows = <(int, AllocationNode)>[];
  if (depth > 0) rows.add((depth - 1, node));
  for (final child in node.children) {
    if (child.classification) {
      rows.addAll(_flatten(child, depth + 1));
    } else {
      rows.add((depth, child));
    }
  }
  return rows;
}

Color _sliceColor(AllocationNode node, int index) {
  const palette = [
    Color(0xFFC4A46A),
    Color(0xFF6E8B74),
    Color(0xFF8C4A3A),
    Color(0xFF3D5A80),
    Color(0xFFB56B45),
    Color(0xFF7A6A9A),
    Color(0xFF4F6F6A),
    Color(0xFFA33B3B),
  ];
  final parsed = _parseColor(node.color);
  return parsed ?? palette[index % palette.length];
}

Color? _parseColor(String? hex) {
  if (hex == null || hex.isEmpty) return null;
  var body = hex.trim();
  if (body.startsWith('#')) body = body.substring(1);
  if (body.length == 6) body = 'FF$body';
  final value = int.tryParse(body, radix: 16);
  if (value == null) return null;
  return Color(value);
}

class _Pie extends StatelessWidget {
  const _Pie({required this.slices});

  final List<AllocationNode> slices;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 220,
      height: 220,
      child: CustomPaint(painter: _PiePainter(slices: slices)),
    );
  }
}

class _PiePainter extends CustomPainter {
  _PiePainter({required this.slices});

  final List<AllocationNode> slices;

  @override
  void paint(Canvas canvas, Size size) {
    final total = slices.fold<int>(0, (sum, node) => sum + node.actual);
    if (total <= 0) return;
    final rect = Offset.zero & size;
    var start = -3.141592653589793 / 2;
    for (var i = 0; i < slices.length; i++) {
      final sweep = slices[i].actual / total * 3.141592653589793 * 2;
      canvas.drawArc(
        rect.deflate(4),
        start,
        sweep,
        true,
        Paint()..color = _sliceColor(slices[i], i),
      );
      start += sweep;
    }
  }

  @override
  bool shouldRepaint(covariant _PiePainter oldDelegate) =>
      oldDelegate.slices != slices;
}

class _Table extends StatelessWidget {
  const _Table({required this.headers, required this.rows, this.trailing});

  final List<String> headers;
  final List<List<String>> rows;
  final Widget Function(List<String> row)? trailing;

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: DataTable(
        columns: [
          for (final header in headers)
            if (header.isNotEmpty || trailing == null)
              DataColumn(label: Text(header)),
          if (trailing != null) const DataColumn(label: Text('')),
        ],
        rows: [
          for (final row in rows)
            DataRow(
              cells: [
                for (var i = 0; i < headers.length; i++)
                  if (headers[i].isNotEmpty || trailing == null)
                    DataCell(
                      Text(
                        i < row.length ? row[i] : '',
                        style: const TextStyle(
                          fontFeatures: [FontFeature.tabularFigures()],
                        ),
                      ),
                    ),
                if (trailing != null) DataCell(trailing!(row)),
              ],
            ),
        ],
      ),
    );
  }
}

class _Empty extends StatelessWidget {
  const _Empty({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(padding: const EdgeInsets.all(20), child: Text(text)),
    );
  }
}
