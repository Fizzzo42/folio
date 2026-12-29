import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:folio_core/folio_core.dart';
import 'package:http/http.dart' as http;

import 'appearance.dart';
import 'feeds.dart';
import 'record.dart';
import 'reports_view.dart';
import 'state.dart';
import 'store.dart';
import 'theme.dart';
import 'views.dart';
import 'welcome.dart';

class FolioShell extends ConsumerStatefulWidget {
  const FolioShell({super.key});

  @override
  ConsumerState<FolioShell> createState() => _FolioShellState();
}

class _FolioShellState extends ConsumerState<FolioShell> {
  String _section = 'overview';
  bool _busy = false;

  static const _primary = [
    ('overview', 'Home'),
    ('activity', 'Activity'),
    ('insights', 'Insights'),
    ('more', 'More'),
  ];

  @override
  Widget build(BuildContext context) {
    final async = ref.watch(sessionProvider);
    final wide = MediaQuery.sizeOf(context).width >= 980;
    return Scaffold(
      body: async.when(
        loading: () => const _LoadingLedger(),
        error: (error, _) => _Failure(
          message: error.toString(),
          onRetry: () => ref.invalidate(sessionProvider),
        ),
        data: (session) {
          final welcomed = ref.watch(welcomedProvider);
          void open(String section) {
            setState(() => _section = section);
          }
          if (!welcomed && session.sample) {
            return WelcomeFlow(
              onDemo: () => ref.read(welcomedProvider.notifier).complete(),
              onFresh: () async {
                await ref.read(welcomedProvider.notifier).complete();
                await ref.read(sessionProvider.notifier).startFresh();
              },
              onImport: () async {
                await ref.read(welcomedProvider.notifier).complete();
                await _openFile();
              },
            );
          }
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
            'insights' => LibraryView(onOpen: open, insights: true),
            'more' => LibraryView(onOpen: open),
            _ => OverviewView(session: session, onOpen: open),
          };
          final stage = AnimatedSwitcher(
            duration: folioMotion,
            switchInCurve: folioEase,
            switchOutCurve: Curves.easeInCubic,
            child: KeyedSubtree(key: ValueKey(_section), child: body),
          );
          final bar = _TopBar(
            session: session,
            busy: _busy,
            onAction: _more,
          );
          final shell = Column(
            children: [
              bar,
              Expanded(child: stage),
              if (!wide) _BottomNav(section: _section, onSelect: open),
            ],
          );
          if (!wide) {
            return Stack(
              children: [
                shell,
                Positioned(
                  right: 12,
                  bottom: 10,
                  child: FloatingActionButton(
                    tooltip: 'Record',
                    onPressed: _busy ? null : () => showRecordSheet(context, ref),
                    child: const Icon(Icons.add),
                  ),
                ),
              ],
            );
          }
          final dark = Theme.of(context).brightness == Brightness.dark;
          return DecoratedBox(
            decoration: BoxDecoration(
              gradient: RadialGradient(
                center: const Alignment(-0.4, -0.9),
                radius: 1.3,
                colors: dark
                    ? const [Color(0xFF4A2A22), folioNight]
                    : const [Color(0xFFFFD2BE), Color(0xFFE7D5C6)],
              ),
            ),
            child: Center(
              child: Padding(
                padding: const EdgeInsets.all(28),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 1180),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(36),
                    child: Material(
                      color: Theme.of(context).scaffoldBackgroundColor,
                      child: SizedBox(
                        height: MediaQuery.sizeOf(context).height - 56,
                        child: Row(
                          children: [
                            _SideNav(
                              section: _section,
                              onSelect: open,
                              onRecord: _busy
                                  ? null
                                  : () => showRecordSheet(context, ref),
                            ),
                            Expanded(child: shell),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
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
      case 'theme':
        await _editAppearance();
      case 'open':
        await _openFile();
      case 'samples':
        await _showSamples();
    }
  }

  Future<void> _showSamples() async {
    final choice = await showDialog<String>(
      context: context,
      builder: (context) => SimpleDialog(
        title: const Text('Samples'),
        children: [
          for (final item in const [
            ('performance', 'Performance snapshot'),
            ('basf', 'BASF cash account'),
            ('taxonomy', 'Taxonomy cases'),
            ('dividend', 'Dividend ex-date XML'),
            ('protobuf', 'Protobuf dividend'),
            ('csv', 'Broker CSV'),
          ])
            SimpleDialogOption(
              onPressed: () => Navigator.pop(context, item.$1),
              child: Text(item.$2),
            ),
        ],
      ),
    );
    if (choice == null) return;
    if (choice == 'csv') {
      await _importSampleCsv();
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
    final sample = samples[choice];
    if (sample != null) await _openSample(sample.$1, sample.$2);
  }

  Future<void> _editAppearance() async {
    final current = ref.read(themeModeProvider);
    final next = await showDialog<ThemeMode>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Appearance'),
        content: SizedBox(
          width: 360,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final mode in ThemeMode.values)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(switch (mode) {
                    ThemeMode.system => 'Match the system',
                    ThemeMode.light => 'Light',
                    ThemeMode.dark => 'Dark',
                  }),
                  trailing: current == mode ? const Icon(Icons.check) : null,
                  onTap: () => Navigator.pop(context, mode),
                ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
        ],
      ),
    );
    if (next == null) return;
    await ref.read(themeModeProvider.notifier).setMode(next);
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
    return _showDialogThenDispose<String>(
      controllers: [password, again],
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
    );
  }

  /// Disposes [controllers] only after the dialog's exit transition, while
  /// its text fields may still rebuild.
  Future<T?> _showDialogThenDispose<T>({
    required List<TextEditingController> controllers,
    required WidgetBuilder builder,
  }) {
    final navigator = Navigator.of(context, rootNavigator: true);
    final route = DialogRoute<T>(
      context: context,
      builder: builder,
      themes: InheritedTheme.capture(from: context, to: navigator.context),
    );
    route.completed.whenComplete(() {
      for (final controller in controllers) {
        controller.dispose();
      }
    });
    return navigator.push(route);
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
    final saved = await _showDialogThenDispose<bool>(
      controllers: [finnhub, alpha, twelve, eod, quandl, leeway],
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
    required this.onAction,
  });

  final Session session;
  final bool busy;
  final void Function(String action) onAction;

  @override
  Widget build(BuildContext context) {
    final tone = Theme.of(context).scaffoldBackgroundColor.withValues(alpha: 0.86);
    return ClipRect(
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 18, sigmaY: 18),
        child: Material(
      color: tone,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 14, 12, 14),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    session.label,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                ),
                PopupMenuButton<String>(
                  tooltip: 'More',
                  onSelected: onAction,
                  itemBuilder: (context) => const [
                    PopupMenuItem(value: 'open', child: Text('Open')),
                    PopupMenuItem(value: 'samples', child: Text('Samples')),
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
                    PopupMenuItem(value: 'theme', child: Text('Appearance')),
                  ],
                  icon: const Icon(Icons.more_horiz),
                ),
              ],
            ),
          ),
          if (busy) const LinearProgressIndicator(minHeight: 2),
        ],
      ),
        ),
      ),
    );
  }
}

class _Mark extends StatelessWidget {
  const _Mark();

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 36,
      height: 36,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(12),
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [folioApricot, folioGold],
        ),
      ),
      child: const Text(
        'F',
        style: TextStyle(
          fontFamily: 'Syne',
          fontWeight: FontWeight.w700,
          fontSize: 18,
          color: Colors.white,
          height: 1,
        ),
      ),
    );
  }
}

class _SideNav extends StatelessWidget {
  const _SideNav({
    required this.section,
    required this.onSelect,
    required this.onRecord,
  });

  final String section;
  final void Function(String section) onSelect;
  final VoidCallback? onRecord;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 220,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(22, 28, 12, 24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const _Mark(),
                const SizedBox(width: 10),
                Text('Folio', style: Theme.of(context).textTheme.headlineSmall),
              ],
            ),
            const SizedBox(height: 36),
            for (final item in _FolioShellState._primary)
              _NavButton(
                label: item.$2,
                selected: section == item.$1,
                onTap: () => onSelect(item.$1),
              ),
            const Spacer(),
            Tooltip(
              message: 'Record',
              child: FilledButton.icon(
                onPressed: onRecord,
                icon: const Icon(Icons.add, size: 18),
                label: const Text('Record'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _BottomNav extends StatelessWidget {
  const _BottomNav({required this.section, required this.onSelect});

  final String section;
  final void Function(String section) onSelect;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        border: Border(top: BorderSide(color: Theme.of(context).dividerColor)),
      ),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
          child: Row(
            children: [
              for (final item in _FolioShellState._primary)
                Expanded(
                  child: _NavButton(
                    label: item.$2,
                    selected: section == item.$1,
                    compact: true,
                    onTap: () => onSelect(item.$1),
                  ),
                ),
              const SizedBox(width: 64),
            ],
          ),
        ),
      ),
    );
  }
}

class _NavButton extends StatelessWidget {
  const _NavButton({
    required this.label,
    required this.selected,
    required this.onTap,
    this.compact = false,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final color = selected
        ? Theme.of(context).colorScheme.onSurface
        : Theme.of(context).textTheme.bodyMedium?.color;
    return Padding(
      padding: EdgeInsets.symmetric(vertical: compact ? 0 : 2),
      child: TextButton(
        onPressed: onTap,
        style: TextButton.styleFrom(
          alignment: compact ? Alignment.center : Alignment.centerLeft,
          backgroundColor: selected ? folioApricot : Colors.transparent,
          foregroundColor: selected ? folioInk : color,
          padding: EdgeInsets.symmetric(
            horizontal: compact ? 4 : 12,
            vertical: compact ? 10 : 12,
          ),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
            fontSize: compact ? 12 : 15,
          ),
        ),
      ),
    );
  }
}

class _LoadingLedger extends StatelessWidget {
  const _LoadingLedger();

  @override
  Widget build(BuildContext context) {
    final tone = Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.08);
    Widget bar(double width, double height) => Container(
      width: width,
      height: height,
      decoration: BoxDecoration(
        color: tone,
        borderRadius: BorderRadius.circular(999),
      ),
    );
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          bar(120, 12),
          const SizedBox(height: 18),
          bar(220, 36),
          const SizedBox(height: 28),
          bar(320, 160),
          const SizedBox(height: 16),
          Text(
            'Loading the ledger and exchange rates',
            style: Theme.of(context).textTheme.bodySmall,
          ),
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
