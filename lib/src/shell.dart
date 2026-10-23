import 'dart:convert';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:folio_core/folio_core.dart';
import 'package:http/http.dart' as http;

import 'feeds.dart';
import 'record.dart';
import 'reports_view.dart';
import 'state.dart';
import 'store.dart';
import 'views.dart';

class FolioShell extends ConsumerStatefulWidget {
  const FolioShell({super.key});

  @override
  ConsumerState<FolioShell> createState() => _FolioShellState();
}

class _FolioShellState extends ConsumerState<FolioShell> {
  String _section = 'overview';
  bool _busy = false;

  static const _sections = [
    ('overview', 'Overview', Icons.insights_outlined),
    ('holdings', 'Holdings', Icons.pie_chart_outline),
    ('assets', 'Assets', Icons.account_balance_outlined),
    ('allocation', 'Allocation', Icons.donut_large_outlined),
    ('payments', 'Payments', Icons.calendar_month_outlined),
    ('trades', 'Trades', Icons.swap_horiz_outlined),
    ('activity', 'Activity', Icons.receipt_long_outlined),
    ('accounts', 'Accounts', Icons.account_balance_wallet_outlined),
    ('securities', 'Securities', Icons.candlestick_chart_outlined),
    ('prices', 'Prices', Icons.edit_note_outlined),
    ('structure', 'Structure', Icons.account_tree_outlined),
  ];

  @override
  Widget build(BuildContext context) {
    final async = ref.watch(sessionProvider);
    final wide = MediaQuery.sizeOf(context).width >= 980;
    return Scaffold(
      body: async.when(
        loading: () => const Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              CircularProgressIndicator(),
              SizedBox(height: 16),
              Text('Loading the ledger and exchange rates'),
            ],
          ),
        ),
        error: (error, _) => _Failure(
          message: error.toString(),
          onRetry: () => ref.invalidate(sessionProvider),
        ),
        data: (session) {
          final body = switch (_section) {
            'holdings' => HoldingsView(session: session),
            'assets' => AssetsView(session: session),
            'allocation' => AllocationView(session: session),
            'payments' => PaymentsView(session: session),
            'trades' => TradesView(session: session),
            'activity' => ActivityView(session: session),
            'accounts' => AccountsView(session: session),
            'securities' => SecuritiesView(session: session),
            'prices' => PricesView(
              session: session,
              onChange: (change) =>
                  ref.read(sessionProvider.notifier).mutate(change),
            ),
            'structure' => StructureView(
              session: session,
              onBookPlans: _bookPlans,
            ),
            _ => OverviewView(
              session: session,
              onOpen: (section) => setState(() => _section = section),
            ),
          };
          if (!wide) {
            return Column(
              children: [
                _TopBar(
                  session: session,
                  busy: _busy,
                  onOpen: _openFile,
                  onRecord: () => showRecordSheet(context, ref),
                  onSample: _openSample,
                  onCsvSample: _importSampleCsv,
                  onAction: _more,
                ),
                SizedBox(
                  height: 48,
                  child: SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    child: Row(
                      children: [
                        for (final item in _sections)
                          Padding(
                            padding: const EdgeInsets.only(right: 8),
                            child: ChoiceChip(
                              avatar: Icon(item.$3, size: 18),
                              label: Text(item.$2),
                              selected: _section == item.$1,
                              onSelected: (_) =>
                                  setState(() => _section = item.$1),
                            ),
                          ),
                      ],
                    ),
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
                selectedIndex: _sections.indexWhere(
                  (item) => item.$1 == _section,
                ),
                onDestinationSelected: (index) =>
                    setState(() => _section = _sections[index].$1),
                leading: Padding(
                  padding: const EdgeInsets.fromLTRB(12, 16, 12, 8),
                  child: Text(
                    'Folio',
                    style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                      color: const Color(0xFFF3E6C8),
                    ),
                  ),
                ),
                destinations: [
                  for (final item in _sections)
                    NavigationRailDestination(
                      icon: Icon(item.$3),
                      label: Text(item.$2),
                    ),
                ],
              ),
              const VerticalDivider(width: 1),
              Expanded(
                child: Column(
                  children: [
                    _TopBar(
                      session: session,
                      busy: _busy,
                      onOpen: _openFile,
                      onRecord: () => showRecordSheet(context, ref),
                      onSample: _openSample,
                      onCsvSample: _importSampleCsv,
                      onAction: _more,
                    ),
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
      final picked = await FilePicker.platform.pickFiles(
        withData: true,
        type: FileType.custom,
        allowedExtensions: ['xml', 'portfolio', 'zip'],
      );
      if (picked == null || picked.files.isEmpty) return;
      final file = picked.files.single;
      final bytes = file.bytes;
      if (bytes == null) {
        _toast('That file could not be read.');
        return;
      }
      await _openBytes(bytes, file.name);
    } on PortfolioFormatException catch (error) {
      _toast(error.message);
    } catch (error) {
      _toast('Could not open the file. $error');
    }
  }

  Future<void> _openSample(String asset, String label) {
    return ref.read(sessionProvider.notifier).openAsset(asset, label);
  }

  Future<void> _more(String action) async {
    switch (action) {
      case 'csv':
        await _importCsv();
      case 'statement':
        await _importStatement();
      case 'xml':
        await _exportXml();
      case 'protobuf':
        await _exportProtobuf();
      case 'encrypted':
        await _exportEncrypted();
      case 'quotes':
        await _refreshQuotes();
      case 'quote-keys':
        await _editQuoteKeys();
      case 'rates':
        await _updateRates();
      case 'plans':
        await _bookPlans();
    }
  }

  Future<void> _importSampleCsv() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final error = await ref
          .read(sessionProvider.notifier)
          .importCsvAsset('assets/samples/broker.csv');
      _toast(error ?? 'Imported the sample broker CSV into this ledger.');
    } catch (error) {
      _toast('Could not import the sample CSV. $error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _importStatement() async {
    if (_busy) return;
    final proceed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Import statement'),
        content: const SizedBox(
          width: 480,
          child: Text(
            'Choose a PDF with a text layer, or the extracted text. '
            'Folio reads Comdirect, Trade Republic, Scalable Capital, ING, '
            'DKB, Consorsbank, flatex, Commerzbank, Deutsche Bank, Postbank, '
            'onvista, Baader Bank, DAB, GENO Broker, Tradegate, Revolut, '
            'Swissquote and Yuh, PostFinance, UBS, neon, DEGIRO, and Saxo. '
            'A scanned page with no text is left unread.',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Choose file'),
          ),
        ],
      ),
    );
    if (proceed != true || !mounted) return;
    try {
      final picked = await FilePicker.platform.pickFiles(
        withData: true,
        type: FileType.custom,
        allowedExtensions: ['pdf', 'txt'],
      );
      if (picked == null || picked.files.isEmpty) return;
      final bytes = picked.files.single.bytes;
      if (bytes == null) {
        _toast('That statement could not be read.');
        return;
      }
      setState(() => _busy = true);
      final error = await ref
          .read(sessionProvider.notifier)
          .importStatementBytes(bytes);
      _toast(error ?? 'Imported ${picked.files.single.name}.');
    } on StatementImportException catch (error) {
      _toast(error.message);
    } catch (error) {
      _toast('Could not import the statement. $error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _importCsv() async {
    if (_busy) return;
    try {
      final picked = await FilePicker.platform.pickFiles(
        withData: true,
        type: FileType.custom,
        allowedExtensions: ['csv', 'txt'],
      );
      if (picked == null || picked.files.isEmpty) return;
      final bytes = picked.files.single.bytes;
      if (bytes == null) {
        _toast('That CSV could not be read.');
        return;
      }
      setState(() => _busy = true);
      final error = await ref
          .read(sessionProvider.notifier)
          .importCsvText(
            utf8.decode(bytes, allowMalformed: true),
            name: picked.files.single.name,
          );
      _toast(error ?? 'Imported ${picked.files.single.name}.');
    } on CsvImportException catch (error) {
      _toast(error.message);
    } catch (error) {
      _toast('Could not import the CSV. $error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _exportXml() async {
    final session = ref.read(sessionProvider).value;
    if (session == null) return;
    final xml = exportPortfolioXml(session.client);
    await _save('folio.xml', Uint8List.fromList(utf8.encode(xml)), ['xml']);
  }

  Future<void> _exportProtobuf() async {
    final session = ref.read(sessionProvider).value;
    if (session == null) return;
    await _save('folio.portfolio', exportPortfolioZip(session.client), [
      'portfolio',
    ]);
  }

  Future<void> _exportEncrypted() async {
    final session = ref.read(sessionProvider).value;
    if (session == null) return;
    final password = await _askPassword(
      title: 'Encrypt this ledger',
      confirm: true,
    );
    if (password == null || !mounted) return;
    final xml = utf8.encode(exportPortfolioXml(session.client));
    final bytes = encryptPortfolio(
      xml,
      password,
      version: session.client.version < 1 ? 70 : session.client.version,
    );
    await _save('folio-encrypted.portfolio', bytes, ['portfolio']);
  }

  Future<void> _openBytes(Uint8List bytes, String label) async {
    try {
      await ref.read(sessionProvider.notifier).openBytes(bytes, label: label);
    } on PortfolioFormatException catch (error) {
      if (!error.needsPassword || !mounted) rethrow;
      final password = await _askPassword(title: 'Open encrypted file');
      if (password == null || !mounted) return;
      await ref
          .read(sessionProvider.notifier)
          .openBytes(bytes, label: label, password: password);
    }
  }

  Future<String?> _askPassword({required String title, bool confirm = false}) {
    final password = TextEditingController();
    final again = TextEditingController();
    var mismatch = false;
    return showDialog<String>(
      context: context,
      builder: (context) {
        return StatefulBuilder(
          builder: (context, setLocal) {
            return AlertDialog(
              title: Text(title),
              content: SizedBox(
                width: MediaQuery.sizeOf(context).width < 480
                    ? MediaQuery.sizeOf(context).width
                    : 420,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      confirm
                          ? 'AES-256, the same wrapping Portfolio Performance uses. The password stays on this machine for this save only.'
                          : 'Portfolio Performance encrypted this file. The password is used to open it and is not stored.',
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: password,
                      obscureText: true,
                      autofocus: true,
                      decoration: const InputDecoration(labelText: 'Password'),
                      onSubmitted: (_) => _submitPassword(
                        context,
                        password,
                        again,
                        confirm,
                        setLocal,
                        (value) => mismatch = value,
                      ),
                    ),
                    if (confirm) ...[
                      const SizedBox(height: 8),
                      TextField(
                        controller: again,
                        obscureText: true,
                        decoration: const InputDecoration(
                          labelText: 'Confirm password',
                        ),
                        onSubmitted: (_) => _submitPassword(
                          context,
                          password,
                          again,
                          confirm,
                          setLocal,
                          (value) => mismatch = value,
                        ),
                      ),
                    ],
                    if (mismatch)
                      const Padding(
                        padding: EdgeInsets.only(top: 8),
                        child: Text('The two passwords differ.'),
                      ),
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(context),
                  child: const Text('Cancel'),
                ),
                FilledButton(
                  onPressed: () => _submitPassword(
                    context,
                    password,
                    again,
                    confirm,
                    setLocal,
                    (value) => mismatch = value,
                  ),
                  child: Text(confirm ? 'Encrypt' : 'Open'),
                ),
              ],
            );
          },
        );
      },
    ).whenComplete(() {
      password.dispose();
      again.dispose();
    });
  }

  void _submitPassword(
    BuildContext context,
    TextEditingController password,
    TextEditingController again,
    bool confirm,
    void Function(void Function()) setLocal,
    void Function(bool mismatch) mark,
  ) {
    if (password.text.isEmpty) return;
    if (confirm && password.text != again.text) {
      setLocal(() => mark(true));
      return;
    }
    Navigator.pop(context, password.text);
  }

  Future<void> _save(
    String fileName,
    Uint8List bytes,
    List<String> extensions,
  ) async {
    try {
      final path = await FilePicker.platform.saveFile(
        dialogTitle: 'Export $fileName',
        fileName: fileName,
        type: FileType.custom,
        allowedExtensions: extensions,
        bytes: bytes,
      );
      if (!mounted) return;
      _toast(path == null ? 'Export cancelled.' : 'Saved $path');
    } catch (error) {
      _toast('Could not export the file. $error');
    }
  }

  Future<void> _editQuoteKeys() async {
    final current = await PortfolioStore().quoteKeys();
    if (!mounted) return;
    final finnhub = TextEditingController(text: current.finnhub);
    final alpha = TextEditingController(text: current.alphaVantage);
    final twelve = TextEditingController(text: current.twelveData);
    final eod = TextEditingController(text: current.eod);
    final quandl = TextEditingController(text: current.quandl);
    final leeway = TextEditingController(text: current.leeway);
    final saved = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Quote source keys'),
        content: SizedBox(
          width: 420,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  'Yahoo, Stooq, CoinGecko, Kraken, Binance, and Eurostat need no key. An HTML feed uses the address stored on the security. Twelve Data, EOD Historical Data, Finnhub, Alpha Vantage, Quandl, and Leeway are used only after a key is saved here. Quandl also needs a QUANDLCODE property on the security. The keys stay on this device.',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: finnhub,
                  decoration: const InputDecoration(
                    labelText: 'Finnhub API key',
                  ),
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: alpha,
                  decoration: const InputDecoration(
                    labelText: 'Alpha Vantage API key',
                  ),
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: twelve,
                  decoration: const InputDecoration(
                    labelText: 'Twelve Data API key',
                  ),
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: eod,
                  decoration: const InputDecoration(
                    labelText: 'EOD Historical Data API key',
                  ),
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: quandl,
                  decoration: const InputDecoration(labelText: 'Quandl API key'),
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: leeway,
                  decoration: const InputDecoration(labelText: 'Leeway API key'),
                ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Save'),
          ),
        ],
      ),
    );
    if (saved == true) {
      await PortfolioStore().saveQuoteKeys(
        QuoteKeys(
          finnhub: finnhub.text,
          alphaVantage: alpha.text,
          twelveData: twelve.text,
          eod: eod.text,
          quandl: quandl.text,
          leeway: leeway.text,
        ),
      );
      _toast('Saved the quote source keys on this device.');
    }
    finnhub.dispose();
    twelve.dispose();
    eod.dispose();
    alpha.dispose();
    quandl.dispose();
    leeway.dispose();
  }

  Future<void> _refreshQuotes() async {
    final session = ref.read(sessionProvider).value;
    if (session == null || _busy) return;
    setState(() => _busy = true);
    _toast('Refreshing quotes from Yahoo, Stooq, and CoinGecko.');
    final keys = await PortfolioStore().quoteKeys();
    final httpClient = http.Client();
    final updates = <Security, QuoteFetch>{};
    var missed = 0;
    try {
      for (final security in session.client.securities) {
        final ticker = security.tickerSymbol?.trim();
        if (ticker == null || ticker.isEmpty) {
          missed++;
          continue;
        }
        final fetched = await fetchQuotes(httpClient, security, keys: keys);
        if (fetched == null) {
          missed++;
        } else {
          updates[security] = fetched;
        }
      }
    } finally {
      httpClient.close();
    }
    if (!mounted) return;
    if (updates.isEmpty) {
      setState(() => _busy = false);
      _toast(
        'No quotes came back. $missed securities were skipped. These sources often refuse datacenter networks.',
      );
      return;
    }
    final error = await ref.read(sessionProvider.notifier).mutate((client) {
      for (final entry in updates.entries) {
        applyQuotes(entry.key, entry.value.prices, feed: entry.value.feed);
      }
    });
    if (mounted) setState(() => _busy = false);
    _toast(
      error ??
          'Updated ${updates.length} securities. $missed had no new quote.',
    );
  }

  Future<void> _updateRates() async {
    if (_busy) return;
    setState(() => _busy = true);
    final httpClient = http.Client();
    try {
      final daily = await fetchEcbDaily(httpClient);
      final current =
          ref.read(sessionProvider).value?.rates ?? ExchangeRates.empty();
      await ref
          .read(sessionProvider.notifier)
          .replaceRates(current.merge(daily));
      _toast('Merged the latest ECB reference rates.');
    } catch (error) {
      _toast('Exchange rates were not updated. $error');
    } finally {
      httpClient.close();
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _bookPlans() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final error = await ref.read(sessionProvider.notifier).mutate((client) {
        final due = duePlanBookings(
          client,
        ).where((booking) => booking.blocked == null).toList();
        if (due.isEmpty) {
          throw LedgerException(
            'No plan bookings are ready. A purchase needs a quote on the booking date.',
          );
        }
        for (final booking in due) {
          bookPlan(client, booking);
        }
      });
      _toast(error ?? 'Booked the due investment plans.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _toast(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(message)));
  }
}

class _TopBar extends StatelessWidget {
  const _TopBar({
    required this.session,
    required this.busy,
    required this.onOpen,
    required this.onRecord,
    required this.onSample,
    required this.onCsvSample,
    required this.onAction,
  });

  final Session session;
  final bool busy;
  final VoidCallback onOpen;
  final VoidCallback onRecord;
  final void Function(String asset, String label) onSample;
  final VoidCallback onCsvSample;
  final void Function(String action) onAction;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Theme.of(context).colorScheme.surface,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    session.sample
                        ? '${session.label} · not your data'
                        : session.label,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                PopupMenuButton<String>(
                  tooltip: 'Samples',
                  onSelected: (value) {
                    if (value == 'csv') {
                      onCsvSample();
                      return;
                    }
                    const samples = {
                      'performance': (
                        'assets/samples/client_performance_snapshot.xml',
                        'Sample · performance snapshot',
                      ),
                      'basf': (
                        'assets/samples/account_performance_tax_refund.xml',
                        'Sample · BASF cash account',
                      ),
                      'taxonomy': (
                        'assets/samples/classification_test_case.xml',
                        'Sample · taxonomy cases',
                      ),
                      'dividend': (
                        'assets/samples/client69.xml',
                        'Sample · dividend ex-date',
                      ),
                      'protobuf': (
                        'assets/samples/client69.binary.portfolio',
                        'Sample · protobuf dividend',
                      ),
                    };
                    final sample = samples[value];
                    if (sample != null) onSample(sample.$1, sample.$2);
                  },
                  itemBuilder: (context) => const [
                    PopupMenuItem(
                      value: 'performance',
                      child: Text('Performance snapshot'),
                    ),
                    PopupMenuItem(
                      value: 'basf',
                      child: Text('BASF cash account'),
                    ),
                    PopupMenuItem(
                      value: 'taxonomy',
                      child: Text('Taxonomy cases'),
                    ),
                    PopupMenuItem(
                      value: 'dividend',
                      child: Text('Dividend ex-date XML'),
                    ),
                    PopupMenuItem(
                      value: 'protobuf',
                      child: Text('Protobuf dividend'),
                    ),
                    PopupMenuItem(value: 'csv', child: Text('Broker CSV')),
                  ],
                  child: const Padding(
                    padding: EdgeInsets.symmetric(horizontal: 8),
                    child: Text('Samples'),
                  ),
                ),
                PopupMenuButton<String>(
                  tooltip: 'More',
                  onSelected: onAction,
                  itemBuilder: (context) => const [
                    PopupMenuItem(value: 'csv', child: Text('Import CSV')),
                    PopupMenuItem(
                      value: 'statement',
                      child: Text('Import statement'),
                    ),
                    PopupMenuItem(value: 'xml', child: Text('Export XML')),
                    PopupMenuItem(
                      value: 'protobuf',
                      child: Text('Export protobuf'),
                    ),
                    PopupMenuItem(
                      value: 'encrypted',
                      child: Text('Export encrypted'),
                    ),
                    PopupMenuItem(
                      value: 'quotes',
                      child: Text('Refresh quotes'),
                    ),
                    PopupMenuItem(
                      value: 'quote-keys',
                      child: Text('Quote source keys'),
                    ),
                    PopupMenuItem(
                      value: 'rates',
                      child: Text('Update exchange rates'),
                    ),
                    PopupMenuItem(
                      value: 'plans',
                      child: Text('Book due plans'),
                    ),
                  ],
                  icon: const Icon(Icons.more_vert),
                ),
                TextButton(
                  onPressed: busy ? null : onOpen,
                  child: const Text('Open'),
                ),
                const SizedBox(width: 8),
                FilledButton(
                  onPressed: busy ? null : onRecord,
                  child: const Text('Record'),
                ),
              ],
            ),
          ),
          if (busy) const LinearProgressIndicator(minHeight: 2),
        ],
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
              Text(
                'The portfolio could not be opened',
                style: Theme.of(context).textTheme.headlineSmall,
                textAlign: TextAlign.center,
              ),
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
