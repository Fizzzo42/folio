import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:folio_core/folio_core.dart';

import 'record.dart';
import 'state.dart';
import 'views.dart';

class FolioShell extends ConsumerStatefulWidget {
  const FolioShell({super.key});

  @override
  ConsumerState<FolioShell> createState() => _FolioShellState();
}

class _FolioShellState extends ConsumerState<FolioShell> {
  String _section = 'overview';

  static const _sections = [
    ('overview', 'Overview', Icons.insights_outlined),
    ('holdings', 'Holdings', Icons.pie_chart_outline),
    ('activity', 'Activity', Icons.receipt_long_outlined),
    ('accounts', 'Accounts', Icons.account_balance_wallet_outlined),
    ('securities', 'Securities', Icons.candlestick_chart_outlined),
    ('structure', 'Structure', Icons.account_tree_outlined),
  ];

  @override
  Widget build(BuildContext context) {
    final async = ref.watch(sessionProvider);
    final wide = MediaQuery.sizeOf(context).width >= 980;
    return Scaffold(
      body: async.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (error, _) => _Failure(message: error.toString(), onRetry: () => ref.invalidate(sessionProvider)),
        data: (session) {
          final body = switch (_section) {
            'holdings' => HoldingsView(session: session),
            'activity' => ActivityView(session: session),
            'accounts' => AccountsView(session: session),
            'securities' => SecuritiesView(session: session),
            'structure' => StructureView(session: session),
            _ => OverviewView(session: session, onOpen: (section) => setState(() => _section = section)),
          };
          if (!wide) {
            return Column(
              children: [
                _TopBar(session: session, onOpen: _openFile, onRecord: () => showRecordSheet(context, ref), onSample: _openSample),
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
                  child: Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final item in _sections)
                        ChoiceChip(
                          avatar: Icon(item.$3, size: 18),
                          label: Text(item.$2),
                          selected: _section == item.$1,
                          onSelected: (_) => setState(() => _section = item.$1),
                        ),
                    ],
                  ),
                ),
                Expanded(child: body),
              ],
            );
          }
          return Row(
            children: [
              NavigationRail(
                extended: MediaQuery.sizeOf(context).width >= 1180,
                selectedIndex: _sections.indexWhere((item) => item.$1 == _section),
                onDestinationSelected: (index) => setState(() => _section = _sections[index].$1),
                leading: Padding(
                  padding: const EdgeInsets.fromLTRB(12, 16, 12, 8),
                  child: Text('Folio', style: Theme.of(context).textTheme.headlineSmall?.copyWith(color: const Color(0xFFF3E6C8))),
                ),
                destinations: [
                  for (final item in _sections) NavigationRailDestination(icon: Icon(item.$3), label: Text(item.$2)),
                ],
              ),
              const VerticalDivider(width: 1),
              Expanded(
                child: Column(
                  children: [
                    _TopBar(session: session, onOpen: _openFile, onRecord: () => showRecordSheet(context, ref), onSample: _openSample),
                    Expanded(child: body),
                  ],
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  Future<void> _openFile() async {
    try {
      final picked = await FilePicker.platform.pickFiles(withData: true, type: FileType.custom, allowedExtensions: ['xml', 'portfolio', 'zip']);
      if (picked == null || picked.files.isEmpty) return;
      final file = picked.files.single;
      final bytes = file.bytes;
      if (bytes == null) {
        _toast('That file could not be read.');
        return;
      }
      await ref.read(sessionProvider.notifier).openBytes(bytes, label: file.name);
    } on PortfolioFormatException catch (error) {
      _toast(error.message);
    } catch (error) {
      _toast('Could not open the file. $error');
    }
  }

  Future<void> _openSample(String asset, String label) {
    return ref.read(sessionProvider.notifier).openAsset(asset, label);
  }

  void _toast(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
  }
}

class _TopBar extends StatelessWidget {
  const _TopBar({required this.session, required this.onOpen, required this.onRecord, required this.onSample});

  final Session session;
  final VoidCallback onOpen;
  final VoidCallback onRecord;
  final void Function(String asset, String label) onSample;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Theme.of(context).colorScheme.surface,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        child: Row(
          children: [
            Expanded(
              child: Text(
                session.sample ? '${session.label} · not your data' : session.label,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            PopupMenuButton<String>(
              tooltip: 'Samples',
              onSelected: (value) {
                const samples = {
                  'performance': ('assets/samples/client_performance_snapshot.xml', 'Sample · performance snapshot'),
                  'basf': ('assets/samples/account_performance_tax_refund.xml', 'Sample · BASF cash account'),
                  'taxonomy': ('assets/samples/classification_test_case.xml', 'Sample · taxonomy cases'),
                  'dividend': ('assets/samples/client69.xml', 'Sample · dividend ex-date'),
                  'protobuf': ('assets/samples/client69.binary.portfolio', 'Sample · protobuf dividend'),
                };
                final sample = samples[value];
                if (sample != null) onSample(sample.$1, sample.$2);
              },
              itemBuilder: (context) => const [
                PopupMenuItem(value: 'performance', child: Text('Performance snapshot')),
                PopupMenuItem(value: 'basf', child: Text('BASF cash account')),
                PopupMenuItem(value: 'taxonomy', child: Text('Taxonomy cases')),
                PopupMenuItem(value: 'dividend', child: Text('Dividend ex-date XML')),
                PopupMenuItem(value: 'protobuf', child: Text('Protobuf dividend')),
              ],
              child: const Padding(padding: EdgeInsets.symmetric(horizontal: 8), child: Text('Samples')),
            ),
            TextButton(onPressed: onOpen, child: const Text('Open')),
            const SizedBox(width: 8),
            FilledButton(onPressed: onRecord, child: const Text('Record')),
          ],
        ),
      ),
    );
  }
}

class _Failure extends StatelessWidget {
  const _Failure({required this.message, required this.onRetry});

  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text('The portfolio could not be opened', style: Theme.of(context).textTheme.headlineSmall, textAlign: TextAlign.center),
              const SizedBox(height: 8),
              Text(message, textAlign: TextAlign.center),
              const SizedBox(height: 16),
              FilledButton(onPressed: onRetry, child: const Text('Try again')),
            ],
          ),
        ),
      ),
    );
  }
}
