import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:folio_core/folio_core.dart';

import 'state.dart';

Future<void> showRecordSheet(BuildContext context, WidgetRef ref) async {
  final session = ref.read(sessionProvider).value;
  if (session == null) return;
  await showDialog<void>(
    context: context,
    builder: (context) => _RecordDialog(session: session),
  );
}

class _RecordDialog extends ConsumerStatefulWidget {
  const _RecordDialog({required this.session});

  final Session session;

  @override
  ConsumerState<_RecordDialog> createState() => _RecordDialogState();
}

class _RecordDialogState extends ConsumerState<_RecordDialog> {
  final _kinds = const [
    'Deposit',
    'Withdrawal',
    'Transfer',
    'Dividend',
    'Buy',
    'Sell',
    'Security',
    'Account',
  ];
  String _kind = 'Deposit';
  String? _accountId;
  String? _counterAccountId;
  String? _portfolioId;
  String? _securityId;
  DateTime _date = DateTime.now();
  final _name = TextEditingController();
  final _currency = TextEditingController(text: 'EUR');
  final _isin = TextEditingController();
  final _ticker = TextEditingController();
  final _amount = TextEditingController();
  final _shares = TextEditingController();
  final _fees = TextEditingController();
  final _taxes = TextEditingController();
  final _quote = TextEditingController();
  final _note = TextEditingController();
  String? _error;

  @override
  void initState() {
    super.initState();
    _currency.text = widget.session.client.baseCurrency;
    _accountId = widget.session.client.accounts.isEmpty
        ? null
        : widget.session.client.accounts.first.uuid;
    _counterAccountId = widget.session.client.accounts.length < 2
        ? null
        : widget.session.client.accounts[1].uuid;
    _portfolioId = widget.session.client.portfolios.isEmpty
        ? null
        : widget.session.client.portfolios.first.uuid;
    _securityId = widget.session.client.securities.isEmpty
        ? null
        : widget.session.client.securities.first.uuid;
  }

  @override
  void dispose() {
    for (final controller in [
      _name,
      _currency,
      _isin,
      _ticker,
      _amount,
      _shares,
      _fees,
      _taxes,
      _quote,
      _note,
    ]) {
      controller.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final client = widget.session.client;
    return AlertDialog(
      title: const Text('Record'),
      content: SizedBox(
        width: 440,
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              DropdownButtonFormField<String>(
                initialValue: _kind,
                decoration: const InputDecoration(labelText: 'What happened'),
                items: [
                  for (final kind in _kinds)
                    DropdownMenuItem(value: kind, child: Text(kind)),
                ],
                onChanged: (value) => setState(() => _kind = value ?? _kind),
              ),
              const SizedBox(height: 12),
              if (_kind == 'Security' || _kind == 'Account') ...[
                TextField(
                  controller: _name,
                  decoration: const InputDecoration(labelText: 'Name'),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _currency,
                  decoration: const InputDecoration(labelText: 'Currency'),
                ),
              ],
              if (_kind == 'Security') ...[
                const SizedBox(height: 12),
                TextField(
                  controller: _isin,
                  decoration: const InputDecoration(labelText: 'ISIN'),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _ticker,
                  decoration: const InputDecoration(labelText: 'Ticker'),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _quote,
                  decoration: const InputDecoration(
                    labelText: 'Quote, optional',
                  ),
                ),
              ],
              if (_kind != 'Security' && _kind != 'Account') ...[
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Date'),
                  subtitle: Text(
                    '${_date.year}-${_date.month.toString().padLeft(2, '0')}-${_date.day.toString().padLeft(2, '0')}',
                  ),
                  trailing: IconButton(
                    onPressed: () async {
                      final picked = await showDatePicker(
                        context: context,
                        initialDate: _date,
                        firstDate: DateTime(1970),
                        lastDate: DateTime(2100),
                      );
                      if (picked != null) setState(() => _date = picked);
                    },
                    icon: const Icon(Icons.calendar_today_outlined),
                  ),
                ),
                if (client.accounts.isNotEmpty)
                  DropdownButtonFormField<String>(
                    initialValue: _accountId,
                    decoration: InputDecoration(
                      labelText: _kind == 'Transfer'
                          ? 'From account'
                          : 'Account',
                    ),
                    items: [
                      for (final account in client.accounts)
                        DropdownMenuItem(
                          value: account.uuid,
                          child: Text('${account.name} · ${account.currency}'),
                        ),
                    ],
                    onChanged: (value) => setState(() => _accountId = value),
                  ),
                if (_kind == 'Transfer') ...[
                  const SizedBox(height: 12),
                  DropdownButtonFormField<String>(
                    initialValue: _counterAccountId,
                    decoration: const InputDecoration(labelText: 'To account'),
                    items: [
                      for (final account in client.accounts)
                        DropdownMenuItem(
                          value: account.uuid,
                          child: Text('${account.name} · ${account.currency}'),
                        ),
                    ],
                    onChanged: (value) =>
                        setState(() => _counterAccountId = value),
                  ),
                ],
                if (_kind == 'Buy' || _kind == 'Sell') ...[
                  const SizedBox(height: 12),
                  DropdownButtonFormField<String>(
                    initialValue: _portfolioId,
                    decoration: const InputDecoration(labelText: 'Portfolio'),
                    items: [
                      for (final portfolio in client.portfolios)
                        DropdownMenuItem(
                          value: portfolio.uuid,
                          child: Text(portfolio.name),
                        ),
                    ],
                    onChanged: (value) => setState(() => _portfolioId = value),
                  ),
                ],
                if (_kind == 'Buy' ||
                    _kind == 'Sell' ||
                    _kind == 'Dividend') ...[
                  const SizedBox(height: 12),
                  DropdownButtonFormField<String>(
                    initialValue: _securityId,
                    decoration: const InputDecoration(labelText: 'Security'),
                    items: [
                      for (final security in client.securities)
                        DropdownMenuItem(
                          value: security.uuid,
                          child: Text(security.label),
                        ),
                    ],
                    onChanged: (value) => setState(() => _securityId = value),
                  ),
                ],
                const SizedBox(height: 12),
                TextField(
                  controller: _amount,
                  decoration: InputDecoration(
                    labelText: _kind == 'Buy' || _kind == 'Sell'
                        ? 'Cash amount'
                        : 'Amount',
                  ),
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                ),
                if (_kind == 'Buy' || _kind == 'Sell') ...[
                  const SizedBox(height: 12),
                  TextField(
                    controller: _shares,
                    decoration: const InputDecoration(labelText: 'Shares'),
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: _fees,
                    decoration: const InputDecoration(labelText: 'Fees'),
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: _taxes,
                    decoration: const InputDecoration(labelText: 'Taxes'),
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                  ),
                ],
                const SizedBox(height: 12),
                TextField(
                  controller: _note,
                  decoration: const InputDecoration(labelText: 'Note'),
                ),
              ],
              if (_error != null) ...[
                const SizedBox(height: 12),
                Text(
                  _error!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(onPressed: _save, child: const Text('Save')),
      ],
    );
  }

  Future<void> _save() async {
    final error = await ref.read(sessionProvider.notifier).mutate((live) {
      switch (_kind) {
        case 'Account':
          addAccount(live, name: _name.text, currency: _currency.text);
        case 'Security':
          final quote = _quote.text.trim().isEmpty
              ? null
              : parseScaled(_quote.text, quoteScale);
          addSecurity(
            live,
            name: _name.text,
            currency: _currency.text,
            isin: _isin.text,
            tickerSymbol: _ticker.text,
            quote: quote,
            quoteDate: DateTime.now(),
          );
        case 'Transfer':
          final source = live.account(_accountId);
          final target = live.account(_counterAccountId);
          if (source == null || target == null) {
            throw LedgerException('Choose the two accounts.');
          }
          addAccountTransfer(
            live,
            source: source,
            target: target,
            date: DateTime.utc(_date.year, _date.month, _date.day),
            amount: parseScaled(_amount.text, moneyScale),
            note: _note.text,
          );
        case 'Deposit':
        case 'Withdrawal':
        case 'Dividend':
          final account = live.account(_accountId);
          if (account == null) throw LedgerException('Choose an account.');
          final security = live.security(_securityId);
          addCashTransaction(
            live,
            account: account,
            type: switch (_kind) {
              'Withdrawal' => AccountTransactionType.removal,
              'Dividend' => AccountTransactionType.dividends,
              _ => AccountTransactionType.deposit,
            },
            date: DateTime.utc(_date.year, _date.month, _date.day),
            amount: parseScaled(_amount.text, moneyScale),
            security: _kind == 'Dividend' ? security : null,
            note: _note.text,
          );
        case 'Buy':
        case 'Sell':
          final account = live.account(_accountId);
          final portfolio = live.portfolio(_portfolioId);
          final security = live.security(_securityId);
          if (account == null || portfolio == null || security == null) {
            throw LedgerException(
              'Choose an account, portfolio, and security.',
            );
          }
          addTrade(
            live,
            portfolio: portfolio,
            account: account,
            security: security,
            type: _kind == 'Buy'
                ? PortfolioTransactionType.buy
                : PortfolioTransactionType.sell,
            date: DateTime.utc(_date.year, _date.month, _date.day),
            shares: parseScaled(_shares.text, shareScale),
            amount: parseScaled(_amount.text, moneyScale),
            fees: _fees.text.trim().isEmpty
                ? 0
                : parseScaled(_fees.text, moneyScale),
            taxes: _taxes.text.trim().isEmpty
                ? 0
                : parseScaled(_taxes.text, moneyScale),
            note: _note.text,
          );
      }
    });
    if (!mounted) return;
    if (error != null) {
      setState(() => _error = error);
      return;
    }
    Navigator.pop(context);
  }
}
