import 'dart:convert';

import 'calculations.dart';
import 'csv_presets.dart';
import 'ledger.dart';
import 'model.dart';
import 'money.dart';

class CsvImportException implements Exception {
  CsvImportException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Reads a broker CSV into [client].
///
/// The Folio header is `Date,Type,Ticker,ISIN,Shares,Amount,Currency,Fees,Taxes,Note`.
/// German aliases (`Datum`, `Typ`, `Stück`, `Betrag`, `Währung`, `Gebühren`, `Steuern`)
/// are accepted, as is Portfolio Performance’s account-transaction export
/// (`Date,Type,Value,…` or `Datum;Typ;Wert;…`). A semicolon is used when the
/// header has more semicolons than commas. Trade Republic’s transaction export
/// (`datetime;date;type;symbol;…`) is read as well. An XTB cash-operations
/// export (`Account number` / `Cash Operations`, 8 or 10 columns) is read
/// too. Its currency is the `EUR_` prefix of [name], or the ledger currency.
/// Portfolio Performance’s securities, portfolio-transaction, and historical
/// quote files are read from their English or German headers. A file with no
/// header uses [format] and the column order of those extractors. A headed
/// file whose columns match one of Portfolio Performance’s bundled CSV presets
/// (`csv-config.json`) is read as a portfolio snapshot, a portfolio
/// transaction list, or an account transaction list. On a securities file, a
/// column named for a security attribute, or `attribute:` plus the attribute
/// id, is stored on the security. An image attribute is skipped. A blank cell
/// does not clear a value. The built-in note column stays separate from an
/// attribute whose id is `note`.
///
/// Dates are `yyyy-mm-dd` or `dd.mm.yyyy`. Amounts are the cash that moved.
/// A leading minus is the sign Portfolio Performance writes for a debit; the
/// booked amount is the absolute value. Fees and taxes are recorded on the
/// transaction and are not added on top of the amount. Securities are matched
/// by ISIN, then ticker. A sale is booked even when the shares are not held yet.
/// Portfolio Performance CSV import that has no header row.
enum PpCsvFormat { securities, portfolioTransactions, prices }

void importBrokerCsv(
  Client client,
  String csv, {
  String? name,
  PpCsvFormat? format,
}) {
  final body = csv.startsWith('\uFEFF') ? csv.substring(1) : csv;
  if (format != null) {
    _importPortfolioPerformance(client, body, format);
    return;
  }
  if (_isXtb(body)) {
    _importXtb(client, body, name: name);
    return;
  }
  final rows = _rows(body, _delimiter(body));
  if (rows.length < 2) {
    throw CsvImportException('The CSV needs a header and at least one row.');
  }
  final header = rows.first.map((cell) => cell.trim().toLowerCase()).toList();
  if (header.contains('datetime') && header.contains('asset_class')) {
    _importTradeRepublic(client, rows, header);
    return;
  }
  if (_isPpSecurityHeader(header)) {
    _importPortfolioPerformance(client, body, PpCsvFormat.securities);
    return;
  }
  if (_isPpPriceHeader(header)) {
    _importPortfolioPerformance(client, body, PpCsvFormat.prices);
    return;
  }
  if (_isPpPortfolioHeader(header)) {
    _importPortfolioPerformance(
      client,
      body,
      PpCsvFormat.portfolioTransactions,
    );
    return;
  }
  final preset = _matchPreset(body) ?? _matchHeaderless(body);
  if (preset != null) {
    _importPreset(client, body, preset);
    return;
  }
  int column(List<String> names) {
    for (final name in names) {
      final index = header.indexOf(name);
      if (index >= 0) return index;
    }
    return -1;
  }

  final dateCol = column(['date', 'datum']);
  final typeCol = column(['type', 'typ', 'action']);
  final amountCol = column(['amount', 'betrag', 'value', 'wert']);
  if (dateCol < 0 || typeCol < 0 || amountCol < 0) {
    throw CsvImportException('The CSV needs Date, Type, and Amount columns.');
  }
  final tickerCol = column(['ticker', 'ticker-symbol', 'symbol']);
  final isinCol = column(['isin']);
  final sharesCol = column([
    'shares',
    'share',
    'stück',
    'stueck',
    'qty',
    'quantity',
  ]);
  final currencyCol = column([
    'currency',
    'währung',
    'waehrung',
    'buchungswährung',
    'ccy',
  ]);
  final feesCol = column(['fees', 'fee', 'gebühren', 'gebuehren']);
  final taxesCol = column(['taxes', 'tax', 'steuern']);
  final nameCol = column(['security name', 'wertpapiername', 'name']);
  final noteCol = column(['note', 'notiz', 'description']);
  final accountCol = column(['account', 'konto']);
  final portfolioCol = column(['portfolio', 'depot']);

  String cell(List<String> row, int index) =>
      index < 0 || index >= row.length ? '' : row[index].trim();

  for (var i = 1; i < rows.length; i++) {
    final row = rows[i];
    if (row.every((value) => value.trim().isEmpty)) continue;
    final date = _date(cell(row, dateCol));
    final kind = _kind(cell(row, typeCol));
    final currency =
        (cell(row, currencyCol).isEmpty
                ? client.baseCurrency
                : cell(row, currencyCol))
            .toUpperCase();
    final amount = _scaled(cell(row, amountCol), moneyScale).abs();
    final shares = _scaled(cell(row, sharesCol), shareScale);
    final fees = _scaled(cell(row, feesCol), moneyScale);
    final taxes = _scaled(cell(row, taxesCol), moneyScale);
    final note = cell(row, noteCol);
    final account = _account(client, cell(row, accountCol), currency);
    final portfolioName = cell(row, portfolioCol);
    if (kind == _CsvKind.buy || kind == _CsvKind.sell) {
      final named = cell(row, nameCol);
      final security = _security(
        client,
        ticker: cell(row, tickerCol),
        isin: cell(row, isinCol),
        currency: currency,
        name: named,
      );
      final portfolio = _portfolio(
        client,
        portfolioName.isEmpty ? 'CSV portfolio' : portfolioName,
        account,
      );
      addTrade(
        client,
        portfolio: portfolio,
        account: account,
        security: security,
        type: kind == _CsvKind.buy
            ? PortfolioTransactionType.buy
            : PortfolioTransactionType.sell,
        date: date,
        shares: shares,
        amount: amount,
        fees: fees,
        taxes: taxes,
        note: note,
        enforceHoldings: false,
      );
      continue;
    }
    addCashTransaction(
      client,
      account: account,
      type: _cashType(kind),
      date: date,
      amount: amount,
      security: kind == _CsvKind.dividend
          ? _security(
              client,
              ticker: cell(row, tickerCol),
              isin: cell(row, isinCol),
              currency: currency,
              name: cell(row, nameCol),
            )
          : null,
      tax: taxes,
      fee: fees,
      note: note,
    );
  }
}

enum _CsvKind {
  buy,
  sell,
  dividend,
  deposit,
  withdrawal,
  fee,
  tax,
  taxRefund,
  interest,
}

_CsvKind _kind(String raw) {
  switch (raw.trim().toLowerCase()) {
    case 'buy':
    case 'kauf':
    case 'purchase':
      return _CsvKind.buy;
    case 'sell':
    case 'verkauf':
    case 'sale':
      return _CsvKind.sell;
    case 'dividend':
    case 'dividends':
    case 'dividende':
      return _CsvKind.dividend;
    case 'withdrawal':
    case 'removal':
    case 'entnahme':
      return _CsvKind.withdrawal;
    case 'fee':
    case 'fees':
    case 'gebühr':
    case 'gebuehr':
      return _CsvKind.fee;
    case 'tax':
    case 'taxes':
    case 'steuer':
      return _CsvKind.tax;
    case 'interest':
    case 'zinsen':
      return _CsvKind.interest;
    case 'deposit':
    case 'einlage':
    case '':
      return _CsvKind.deposit;
    default:
      throw CsvImportException('Unknown CSV type "$raw".');
  }
}

DateTime _date(String raw) {
  final text = raw.trim();
  final iso = DateTime.tryParse(text);
  if (iso != null && text.contains('-'))
    return DateTime.utc(iso.year, iso.month, iso.day);
  final match = RegExp(r'^(\d{1,2})[./](\d{1,2})[./](\d{4})$').firstMatch(text);
  if (match != null) {
    return DateTime.utc(
      int.parse(match.group(3)!),
      int.parse(match.group(2)!),
      int.parse(match.group(1)!),
    );
  }
  throw CsvImportException('Could not read the date "$raw".');
}

Account _account(Client client, String name, String currency) {
  final wanted = name.trim();
  for (final account in client.accounts) {
    if (wanted.isNotEmpty && account.name == wanted) return account;
    if (wanted.isEmpty &&
        account.name == 'CSV $currency' &&
        account.currency == currency)
      return account;
  }
  return addAccount(
    client,
    name: wanted.isEmpty ? 'CSV $currency' : wanted,
    currency: currency,
  );
}

Portfolio _namedPortfolio(Client client, String name) {
  for (final portfolio in client.portfolios) {
    if (portfolio.name == name) return portfolio;
  }
  return addPortfolio(client, name: name);
}

Portfolio _portfolio(Client client, String name, Account account) {
  for (final portfolio in client.portfolios) {
    if (portfolio.name == name) return portfolio;
  }
  return addPortfolio(client, name: name, referenceAccountId: account.uuid);
}

Security _security(
  Client client, {
  required String ticker,
  required String isin,
  required String currency,
  String name = '',
}) {
  for (final security in client.securities) {
    if (isin.isNotEmpty && security.isin == isin) return security;
  }
  for (final security in client.securities) {
    if (ticker.isNotEmpty &&
        security.tickerSymbol?.toLowerCase() == ticker.toLowerCase())
      return security;
  }
  if (ticker.isEmpty && isin.isEmpty) {
    throw CsvImportException(
      'A buy, sell, or dividend needs a ticker or an ISIN.',
    );
  }
  final label = name.isNotEmpty
      ? name
      : ticker.isEmpty
      ? isin
      : ticker;
  return addSecurity(
    client,
    name: label,
    currency: currency,
    isin: isin,
    tickerSymbol: ticker,
  );
}

String _delimiter(String csv) {
  final line = csv
      .split(RegExp(r'\r?\n'))
      .firstWhere((row) => row.trim().isNotEmpty, orElse: () => '');
  final commas = ','.allMatches(line).length;
  final semicolons = ';'.allMatches(line).length;
  return semicolons > commas ? ';' : ',';
}

void _importTradeRepublic(
  Client client,
  List<List<String>> rows,
  List<String> header,
) {
  int column(String name) => header.indexOf(name);
  String cell(List<String> row, int index) =>
      index < 0 || index >= row.length ? '' : row[index].trim();
  final dateCol = column('date');
  final typeCol = column('type');
  final nameCol = column('name');
  final symbolCol = column('symbol');
  final sharesCol = column('shares');
  final amountCol = column('amount');
  final feeCol = column('fee');
  final taxCol = column('tax');
  final currencyCol = column('currency');
  final noteCol = column('description');
  if (dateCol < 0 || typeCol < 0 || amountCol < 0) {
    throw CsvImportException(
      'The Trade Republic export needs date, type, and amount.',
    );
  }
  for (var i = 1; i < rows.length; i++) {
    final row = rows[i];
    if (row.every((value) => value.trim().isEmpty)) continue;
    final type = cell(row, typeCol).toUpperCase();
    if (type.isEmpty) continue;
    final currency =
        (cell(row, currencyCol).isEmpty
                ? client.baseCurrency
                : cell(row, currencyCol))
            .toUpperCase();
    final amount = _absMoney(cell(row, amountCol));
    final fee = _absMoney(cell(row, feeCol));
    final tax = _absMoney(cell(row, taxCol));
    final shares = _absShares(cell(row, sharesCol));
    final note = cell(row, noteCol);
    final symbol = cell(row, symbolCol);
    final isin = RegExp(r'^[A-Z]{2}[A-Z0-9]{9}\d$').hasMatch(symbol)
        ? symbol
        : '';
    final ticker = isin.isEmpty ? symbol : '';
    final date = _date(cell(row, dateCol));
    final account = _account(client, '', currency);
    if (type == 'BUY' || type == 'SELL') {
      final cash = type == 'BUY' ? amount + fee : amount - fee;
      if (cash <= 0) {
        throw CsvImportException(
          'Trade Republic row ${i + 1} has no cash amount.',
        );
      }
      final security = _security(
        client,
        ticker: ticker,
        isin: isin,
        currency: currency,
        name: cell(row, nameCol),
      );
      addTrade(
        client,
        portfolio: _portfolio(client, 'Trade Republic', account),
        account: account,
        security: security,
        type: type == 'BUY'
            ? PortfolioTransactionType.buy
            : PortfolioTransactionType.sell,
        date: date,
        shares: shares,
        amount: cash,
        fees: fee,
        taxes: tax,
        note: note,
        enforceHoldings: false,
      );
      continue;
    }
    final cashKind = switch (type) {
      'DIVIDEND' || 'DISTRIBUTION' => _CsvKind.dividend,
      'INTEREST' => _CsvKind.interest,
      'FEES' => _CsvKind.fee,
      'TAXES' => _CsvKind.tax,
      'TAX_REFUND' => _CsvKind.taxRefund,
      'CUSTOMER_INPAYMENT' ||
      'CUSTOMER_INBOUND' ||
      'TRANSFER_INBOUND' ||
      'TRANSFER_INSTANT_INBOUND' ||
      'GIFT' => _CsvKind.deposit,
      'TRANSFER_OUTBOUND' ||
      'TRANSFER_INSTANT_OUTBOUND' ||
      'CARD_TRANSACTION' => _CsvKind.withdrawal,
      _ => null,
    };
    if (cashKind == null) continue;
    if (amount > 0) {
      addCashTransaction(
        client,
        account: account,
        type: _cashType(cashKind),
        date: date,
        amount: amount,
        security: cashKind == _CsvKind.dividend
            ? _security(
                client,
                ticker: ticker,
                isin: isin,
                currency: currency,
                name: cell(row, nameCol),
              )
            : null,
        shares: cashKind == _CsvKind.dividend ? shares : 0,
        tax: tax,
        note: note,
      );
    }
    if (type == 'CUSTOMER_INPAYMENT' && fee > 0) {
      addCashTransaction(
        client,
        account: account,
        type: AccountTransactionType.fees,
        date: date,
        amount: fee,
        note: note,
      );
    }
  }
}

AccountTransactionType _cashType(_CsvKind kind) {
  return switch (kind) {
    _CsvKind.dividend => AccountTransactionType.dividends,
    _CsvKind.withdrawal => AccountTransactionType.removal,
    _CsvKind.fee => AccountTransactionType.fees,
    _CsvKind.tax => AccountTransactionType.taxes,
    _CsvKind.taxRefund => AccountTransactionType.taxRefund,
    _CsvKind.interest => AccountTransactionType.interest,
    _ => AccountTransactionType.deposit,
  };
}

int _absMoney(String raw) => _scaled(raw, moneyScale).abs();

int _absShares(String raw) => _scaled(raw, shareScale).abs();

/// Accepts `100.50` and `100,50`, and `1.004,33` or `1,004.33`.
int _scaled(String raw, int scale) {
  final text = raw.trim();
  if (text.isEmpty) return 0;
  final lastComma = text.lastIndexOf(',');
  final lastDot = text.lastIndexOf('.');
  var normalized = text.replaceAll(' ', '');
  if (lastComma >= 0 && lastDot >= 0) {
    normalized = lastComma > lastDot
        ? normalized.replaceAll('.', '').replaceAll(',', '.')
        : normalized.replaceAll(',', '');
  } else if (lastComma >= 0) {
    normalized = normalized.replaceAll(',', '.');
  }
  return parseScaled(normalized, scale);
}

List<List<String>> _rows(String csv, String delimiter) {
  final rows = <List<String>>[];
  final row = <String>[];
  final cell = StringBuffer();
  var quoted = false;
  for (var i = 0; i < csv.length; i++) {
    final char = csv[i];
    if (quoted) {
      if (char == '"') {
        if (i + 1 < csv.length && csv[i + 1] == '"') {
          cell.write('"');
          i++;
        } else {
          quoted = false;
        }
      } else {
        cell.write(char);
      }
      continue;
    }
    if (char == '"') {
      quoted = true;
    } else if (char == delimiter) {
      row.add(cell.toString());
      cell.clear();
    } else if (char == '\n') {
      row.add(cell.toString());
      cell.clear();
      rows.add(List.of(row));
      row.clear();
    } else if (char != '\r') {
      cell.write(char);
    }
  }
  if (cell.isNotEmpty || row.isNotEmpty) {
    row.add(cell.toString());
    rows.add(List.of(row));
  }
  return rows;
}

bool _isXtb(String csv) {
  final lines = csv
      .split(RegExp(r'\r?\n'))
      .where((line) => line.trim().isNotEmpty)
      .take(2)
      .toList();
  return lines.length == 2 &&
      lines[0].startsWith('Account number') &&
      lines[1].startsWith('Cash Operations');
}

void _importXtb(Client client, String csv, {String? name}) {
  final rows = _rows(csv, ';');
  if (rows.length < 6 ||
      rows[0].first.trim() != 'Account number' ||
      rows[1].first.trim() != 'Cash Operations') {
    throw CsvImportException(
      'That file is not an XTB cash-operations CSV export.',
    );
  }
  final header = rows[4].map((cell) => cell.trim()).toList();
  final columns = _xtbColumns(header);
  if (columns == null) {
    throw CsvImportException(
      'That file is not an XTB cash-operations CSV export.',
    );
  }
  final currency = _xtbCurrency(client, name);
  final account = _account(client, 'XTB', currency);
  final portfolio = _portfolio(client, 'XTB', account);
  final taxes = _xtbInterestTaxes(rows, columns);
  final transfers = _xtbTransfers(rows, columns);
  for (var i = 5; i < rows.length; i++) {
    final type = _xtbCell(rows[i], 0);
    if (type.isEmpty ||
        type == 'Total' ||
        taxes.containsKey(i) && taxes[i] == -1) {
      continue;
    }
    if (taxes[i] == -1 || transfers.contains(i)) continue;
    _xtbRow(
      client,
      rows: rows,
      index: i,
      taxIndex: taxes[i],
      columns: columns,
      account: account,
      portfolio: portfolio,
      currency: currency,
    );
  }
}

/// Interest row index to the paired tax row. A tax row maps to -1 so it is skipped.
Map<int, int> _xtbInterestTaxes(List<List<String>> rows, _XtbColumns columns) {
  final matches = <int, int>{};
  final used = <int>{};
  for (var i = 5; i < rows.length; i++) {
    if (_xtbCell(rows[i], 0) != 'Free funds interest') continue;
    final wanted = _xtbCell(
      rows[i],
      columns.comment,
    ).replaceAll('Interest ', 'Interest Tax ');
    final day = _xtbTime(_xtbCell(rows[i], columns.time));
    for (var j = 5; j < rows.length; j++) {
      if (used.contains(j) ||
          _xtbCell(rows[j], 0) != 'Free funds interest tax') {
        continue;
      }
      if (_xtbCell(rows[j], columns.comment) != wanted) continue;
      final taxDay = _xtbTime(_xtbCell(rows[j], columns.time));
      if (taxDay.year != day.year ||
          taxDay.month != day.month ||
          taxDay.day != day.day) {
        continue;
      }
      matches[i] = j;
      matches[j] = -1;
      used.add(j);
      break;
    }
  }
  return matches;
}

Set<int> _xtbTransfers(List<List<String>> rows, _XtbColumns columns) {
  final paired = <int>{};
  for (var i = 5; i < rows.length; i++) {
    final type = _xtbCell(rows[i], 0);
    if (type != 'Transfer' && type != 'Subaccount transfer') continue;
    if (paired.contains(i)) continue;
    final amount = _scaled(_xtbCell(rows[i], columns.amount), moneyScale);
    if (amount >= 0) continue;
    for (var j = 5; j < rows.length; j++) {
      if (i == j || paired.contains(j) || _xtbCell(rows[j], 0) != type)
        continue;
      if (_xtbCell(rows[j], columns.time) != _xtbCell(rows[i], columns.time)) {
        continue;
      }
      if (_xtbCell(rows[j], columns.comment) !=
          _xtbCell(rows[i], columns.comment)) {
        continue;
      }
      final incoming = _scaled(_xtbCell(rows[j], columns.amount), moneyScale);
      if (incoming == -amount) {
        paired.add(i);
        paired.add(j);
        break;
      }
    }
  }
  return paired;
}

void _xtbRow(
  Client client, {
  required List<List<String>> rows,
  required int index,
  required int? taxIndex,
  required _XtbColumns columns,
  required Account account,
  required Portfolio portfolio,
  required String currency,
}) {
  final row = rows[index];
  final type = _xtbCell(row, 0);
  final when = _xtbTime(_xtbCell(row, columns.time));
  final signed = _scaled(_xtbCell(row, columns.amount), moneyScale);
  var amount = signed.abs();
  final comment = _xtbCell(row, columns.comment);
  var note = '$comment (XTB ID: ${_xtbCell(row, columns.id)})';
  final ticker = _xtbCell(row, columns.ticker);
  final instrument = _xtbCell(row, columns.instrument);
  switch (type) {
    case 'Stock purchase':
    case 'Stock sale':
    case 'Stock sell':
      final shares = RegExp(
        r'^(?:OPEN BUY|CLOSE (?:BUY|SELL)) (\d+(?:\.\d+)?)(?:/\d+(?:\.\d+)?)? @ .*$',
      ).firstMatch(comment);
      if (shares == null) {
        throw CsvImportException(
          'XTB row ${index + 1} does not say how many shares were traded.',
        );
      }
      addTrade(
        client,
        portfolio: portfolio,
        account: account,
        security: _security(
          client,
          ticker: ticker,
          isin: '',
          currency: currency,
          name: instrument,
        ),
        type: type == 'Stock purchase'
            ? PortfolioTransactionType.buy
            : PortfolioTransactionType.sell,
        date: when,
        shares: _scaled(shares.group(1)!, shareScale),
        amount: amount,
        note: note,
        enforceHoldings: false,
      );
    case 'Deposit':
    case 'Withdrawal':
    case 'Dividend':
    case 'Spinoff':
    case 'Withholding tax':
    case 'Tax IFTT':
    case 'Swap':
    case 'Close trade':
    case 'Free funds interest':
    case 'Free funds interest tax':
      final cash = switch (type) {
        'Deposit' => AccountTransactionType.deposit,
        'Withdrawal' => AccountTransactionType.removal,
        'Dividend' || 'Spinoff' => AccountTransactionType.dividends,
        'Free funds interest' => AccountTransactionType.interest,
        'Swap' || 'Close trade' =>
          signed > 0
              ? AccountTransactionType.interest
              : AccountTransactionType.interestCharge,
        _ => AccountTransactionType.taxes,
      };
      final withSecurity =
          type == 'Dividend' ||
          type == 'Spinoff' ||
          type == 'Withholding tax' ||
          type == 'Tax IFTT';
      if (type == 'Swap' || type == 'Close trade') {
        note = '$instrument: $note';
      }
      var tax = 0;
      if (taxIndex != null && taxIndex >= 0) {
        tax = _scaled(
          _xtbCell(rows[taxIndex], columns.amount),
          moneyScale,
        ).abs();
        if (tax > amount) {
          throw CsvImportException(
            'XTB row ${index + 1} has more interest tax than interest.',
          );
        }
        amount -= tax;
      }
      if (amount <= 0) return;
      addCashTransaction(
        client,
        account: account,
        type: cash,
        date: when,
        amount: amount,
        security: withSecurity
            ? _security(
                client,
                ticker: ticker,
                isin: '',
                currency: currency,
                name: instrument,
              )
            : null,
        tax: tax,
        note: note,
      );
    default:
      throw CsvImportException(
        'XTB row ${index + 1} has an unsupported type "$type".',
      );
  }
}

class _XtbColumns {
  const _XtbColumns({
    required this.instrument,
    required this.ticker,
    required this.time,
    required this.amount,
    required this.id,
    required this.comment,
  });

  final int instrument;
  final int ticker;
  final int time;
  final int amount;
  final int id;
  final int comment;
}

_XtbColumns? _xtbColumns(List<String> header) {
  const ten = [
    'Type',
    'Instrument',
    'Ticker',
    'Category',
    'Time',
    'Amount',
    'ID',
    'Comment',
    'Product',
    'Position ID',
  ];
  const eight = [
    'Type',
    'Ticker',
    'Instrument',
    'Time',
    'Amount',
    'ID',
    'Comment',
    'Product',
  ];
  if (_sameHeader(header, ten)) {
    return const _XtbColumns(
      instrument: 1,
      ticker: 2,
      time: 4,
      amount: 5,
      id: 6,
      comment: 7,
    );
  }
  if (_sameHeader(header, eight)) {
    return const _XtbColumns(
      instrument: 2,
      ticker: 1,
      time: 3,
      amount: 4,
      id: 5,
      comment: 6,
    );
  }
  return null;
}

bool _sameHeader(List<String> header, List<String> expected) {
  if (header.length < expected.length) return false;
  for (var i = 0; i < expected.length; i++) {
    if (header[i] != expected[i]) return false;
  }
  return header.length == expected.length ||
      header.skip(expected.length).every((cell) => cell.isEmpty);
}

String _xtbCell(List<String> row, int index) =>
    index < 0 || index >= row.length ? '' : row[index].trim();

String _xtbCurrency(Client client, String? name) {
  final file = name?.split(RegExp(r'[/\\]')).last;
  final match = file == null
      ? null
      : RegExp(
          r'^([A-Za-z]{3})_.*\.csv$',
          caseSensitive: false,
        ).firstMatch(file);
  if (match != null) return match.group(1)!.toUpperCase();
  return client.baseCurrency;
}

bool _headerHas(List<String> header, List<String> names) {
  for (final name in names) {
    if (header.contains(name)) return true;
  }
  return false;
}

int _headerAt(List<String> header, List<String> names) {
  var at = -1;
  for (final name in names) {
    final index = header.indexOf(name);
    if (index >= 0 && (at < 0 || index < at)) at = index;
  }
  return at;
}

bool _isPpSecurityHeader(List<String> header) {
  if (!_looksLikeHeader(header, _securityLabels)) return false;
  final identity = _headerHas(header, const [
    'isin',
    'wkn',
    'ticker symbol',
    'ticker-symbol',
    'security name',
    'wertpapiername',
  ]);
  final shares = _headerHas(header, const ['shares', 'stück', 'stueck']);
  final value = _headerHas(header, const ['value', 'wert', 'amount', 'betrag']);
  final type = _headerHas(header, const ['type', 'typ']);
  return identity && !shares && !value && !type;
}

bool _isPpPriceHeader(List<String> header) {
  final date = _headerHas(header, const [
    'date',
    'datum',
    'date of quote',
    'kursdatum',
  ]);
  final quote = _headerHas(header, const [
    'quote',
    'kurs',
    'schluss',
    'schlusskurs',
    'close',
  ]);
  final other = _headerHas(header, const [
    'isin',
    'type',
    'typ',
    'shares',
    'stück',
    'value',
    'wert',
  ]);
  return date && quote && !other;
}

bool _isPpPortfolioHeader(List<String> header) {
  final shares = _headerHas(header, const ['shares', 'stück', 'stueck']);
  final value = _headerHas(header, const ['value', 'wert']);
  final date = _headerHas(header, const ['date', 'datum']);
  if (!shares || !value || !date) return false;
  if (_headerHas(header, const [
    'time',
    'uhrzeit',
    'securities account',
    'offset securities account',
    'gegendepot',
    'cash account',
  ])) {
    return true;
  }
  final typeAt = _headerAt(header, const ['type', 'typ']);
  if (typeAt < 0) return true;
  final identityAt = _headerAt(header, const [
    'isin',
    'ticker symbol',
    'ticker-symbol',
    'security name',
    'wertpapiername',
    'wkn',
  ]);
  return identityAt >= 0 && identityAt < typeAt;
}

void _importPortfolioPerformance(
  Client client,
  String csv,
  PpCsvFormat format,
) {
  final parsed = _rows(
    csv,
    _delimiter(csv),
  ).where((row) => row.any((cell) => cell.trim().isNotEmpty)).toList();
  if (parsed.isEmpty) {
    throw CsvImportException('The CSV has no rows.');
  }
  final columns = _ppColumns(parsed.first, format);
  final rows = columns == null ? parsed : parsed.skip(1).toList();
  final fields = columns ?? _ppPositions(format);
  switch (format) {
    case PpCsvFormat.securities:
      final attributes = columns == null
          ? const <String, int>{}
          : _attributeColumns(client, parsed.first);
      _importPpSecurities(client, rows, fields, attributes);
    case PpCsvFormat.portfolioTransactions:
      _importPpPortfolio(client, rows, fields);
    case PpCsvFormat.prices:
      _importPpPrices(client, rows, fields);
  }
}

bool _looksLikeHeader(List<String> header, Map<String, String> known) {
  final labels = header.where(known.containsKey).length;
  if (labels == 0) return false;
  final isin = RegExp(r'^[A-Z]{2}[A-Z0-9]{9}\d$');
  final date = RegExp(r'^\d{4}-\d{2}-\d{2}|^\d{2}\.\d{2}\.\d{4}');
  if (header.any(
    (cell) => isin.hasMatch(cell.toUpperCase()) || date.hasMatch(cell.trim()),
  )) {
    return false;
  }
  return labels >= 2 || (header.isNotEmpty && known.containsKey(header.first));
}

Map<String, int>? _ppColumns(List<String> row, PpCsvFormat format) {
  final header = row.map((cell) => cell.trim().toLowerCase()).toList();
  final known = switch (format) {
    PpCsvFormat.securities => _securityLabels,
    PpCsvFormat.portfolioTransactions => _portfolioLabels,
    PpCsvFormat.prices => _priceLabels,
  };
  if (!_looksLikeHeader(header, known)) return null;
  final columns = <String, int>{};
  for (var i = 0; i < header.length; i++) {
    final field = known[header[i]];
    if (field != null) columns[field] = i;
  }
  return columns;
}

Map<String, int> _ppPositions(PpCsvFormat format) {
  final names = switch (format) {
    PpCsvFormat.securities => const [
      'isin',
      'wkn',
      'ticker',
      'name',
      'currency',
      'note',
      'date',
      'quote',
    ],
    PpCsvFormat.portfolioTransactions => const [
      'date',
      'time',
      'isin',
      'ticker',
      'wkn',
      'name',
      'value',
      'currency',
      'fees',
      'taxes',
      'gross',
      'grossCurrency',
      'rate',
      'shares',
      'type',
      'note',
      'account',
      'portfolio',
      'portfolio2',
    ],
    PpCsvFormat.prices => const ['date', 'quote'],
  };
  return {for (var i = 0; i < names.length; i++) names[i]: i};
}

const _securityLabels = {
  'isin': 'isin',
  'wkn': 'wkn',
  'ticker symbol': 'ticker',
  'ticker-symbol': 'ticker',
  'security name': 'name',
  'wertpapiername': 'name',
  'currency': 'currency',
  'währung': 'currency',
  'waehrung': 'currency',
  'note': 'note',
  'notiz': 'note',
  'date of quote': 'date',
  'kursdatum': 'date',
  'quote': 'quote',
  'kurs': 'quote',
  'schluss': 'quote',
  'schlusskurs': 'quote',
  'close': 'quote',
};

const _portfolioLabels = {
  'date': 'date',
  'datum': 'date',
  'time': 'time',
  'uhrzeit': 'time',
  'isin': 'isin',
  'ticker symbol': 'ticker',
  'ticker-symbol': 'ticker',
  'wkn': 'wkn',
  'security name': 'name',
  'wertpapiername': 'name',
  'value': 'value',
  'wert': 'value',
  'transaction currency': 'currency',
  'buchungswährung': 'currency',
  'buchungswaehrung': 'currency',
  'fees': 'fees',
  'gebühren': 'fees',
  'gebuehren': 'fees',
  'taxes': 'taxes',
  'steuern': 'taxes',
  'gross amount': 'gross',
  'bruttobetrag': 'gross',
  'currency gross amount': 'grossCurrency',
  'währung bruttobetrag': 'grossCurrency',
  'waehrung bruttobetrag': 'grossCurrency',
  'exchange rate': 'rate',
  'wechselkurs': 'rate',
  'shares': 'shares',
  'stück': 'shares',
  'stueck': 'shares',
  'type': 'type',
  'typ': 'type',
  'note': 'note',
  'notiz': 'note',
  'cash account': 'account',
  'konto': 'account',
  'securities account': 'portfolio',
  'depot': 'portfolio',
  'offset securities account': 'portfolio2',
  'gegendepot': 'portfolio2',
};

const _priceLabels = {
  'date': 'date',
  'datum': 'date',
  'date of quote': 'date',
  'kursdatum': 'date',
  'quote': 'quote',
  'kurs': 'quote',
  'schluss': 'quote',
  'schlusskurs': 'quote',
  'close': 'quote',
};

String _field(List<String> row, Map<String, int> columns, String name) {
  final index = columns[name];
  if (index == null || index < 0 || index >= row.length) return '';
  return row[index].trim();
}

String? _text(List<String> row, Map<String, int> columns, String name) {
  final value = _field(row, columns, name);
  return value.isEmpty ? null : value;
}

void _importPpSecurities(
  Client client,
  List<List<String>> rows,
  Map<String, int> columns,
  Map<String, int> attributes,
) {
  final created = <String>{};
  for (final row in rows) {
    final isin = _text(row, columns, 'isin')?.toUpperCase();
    final wkn = _text(row, columns, 'wkn');
    final ticker = _text(row, columns, 'ticker');
    final name = _text(row, columns, 'name');
    if (isin == null && wkn == null && ticker == null && name == null) {
      throw CsvImportException(
        'A security needs an ISIN, a ticker, a WKN, or a name.',
      );
    }
    final parsedAttributes = _parseAttributes(client, row, attributes);
    final note = _text(row, columns, 'note');
    final currency = _currencyOrBase(client, _text(row, columns, 'currency'));
    final existing = _lookupSecurity(
      client,
      isin: isin,
      ticker: ticker,
      wkn: wkn,
      name: name,
    );
    final Security security;
    if (existing != null) {
      security = existing;
      if (!created.contains(security.uuid) &&
          note != null &&
          note != security.note) {
        security.note = note;
      }
    } else {
      final key = isin ?? ticker ?? wkn;
      security = addSecurity(
        client,
        name: name ?? 'Imported security: $key',
        currency: currency,
        isin: isin,
        tickerSymbol: ticker,
        wkn: wkn,
        note: note,
      );
      if (ticker != null) security.feed = 'YAHOO';
      created.add(security.uuid);
    }
    _applyAttributes(security, parsedAttributes);
    final quote = _text(row, columns, 'quote');
    if (quote != null) {
      final dated = _text(row, columns, 'date');
      _putPrice(
        security,
        dated == null ? DateTime.now().toUtc() : _ppDate(dated, ''),
        _scaled(quote, quoteScale).abs(),
      );
    }
  }
}

void _importPpPortfolio(
  Client client,
  List<List<String>> rows,
  Map<String, int> columns,
) {
  final planned = <_PpPortfolioRow>[];
  for (final row in rows) {
    final amountText = _text(row, columns, 'value');
    if (amountText == null) {
      throw CsvImportException('A portfolio transaction needs a value.');
    }
    final dateText = _text(row, columns, 'date');
    if (dateText == null) {
      throw CsvImportException('A portfolio transaction needs a date.');
    }
    final shareText = _text(row, columns, 'shares');
    if (shareText == null) {
      throw CsvImportException('A portfolio transaction needs a share count.');
    }
    final signed = _scaled(amountText, moneyScale);
    final typeText = _text(row, columns, 'type');
    final type = typeText == null
        ? (signed < 0
              ? PortfolioTransactionType.buy
              : PortfolioTransactionType.sell)
        : _portfolioType(typeText);
    planned.add(
      _PpPortfolioRow(
        date: _ppDate(dateText, _field(row, columns, 'time')),
        isin: _text(row, columns, 'isin')?.toUpperCase(),
        ticker: _text(row, columns, 'ticker'),
        wkn: _text(row, columns, 'wkn'),
        name: _text(row, columns, 'name'),
        amount: signed.abs(),
        currency: _currencyOrBase(client, _text(row, columns, 'currency')),
        fees: _optionalMoney(row, columns, 'fees'),
        taxes: _optionalMoney(row, columns, 'taxes'),
        gross: _text(row, columns, 'gross'),
        grossCurrency: _text(row, columns, 'grossCurrency')?.toUpperCase(),
        rate: _text(row, columns, 'rate'),
        shares: _scaled(shareText, shareScale).abs(),
        type: type,
        note: _text(row, columns, 'note'),
        account: _text(row, columns, 'account'),
        portfolio: _text(row, columns, 'portfolio'),
        portfolio2: _text(row, columns, 'portfolio2'),
      ),
    );
  }
  for (final row in planned) {
    if (row.shares <= 0) {
      throw CsvImportException('Shares must be greater than zero.');
    }
    final grossCurrency = row.grossCurrency;
    final securityCurrency = grossCurrency == null || grossCurrency.isEmpty
        ? row.currency
        : _currencyOrBase(client, grossCurrency);
    final security = _portfolioSecurity(
      client,
      isin: row.isin,
      ticker: row.ticker,
      wkn: row.wkn,
      name: row.name,
      currency: securityCurrency,
    );
    final gross = _portfolioGross(
      amount: row.amount,
      fees: row.fees,
      taxes: row.taxes,
      purchase: row.type.isPurchase,
      currency: row.currency,
      grossRaw: row.gross,
      grossCurrency: grossCurrency,
      rateRaw: row.rate,
      securityCurrency: security.currency,
      baseCurrency: client.baseCurrency,
    );
    final portfolio = _namedPortfolio(client, row.portfolio ?? 'CSV portfolio');
    if (row.type == PortfolioTransactionType.buy ||
        row.type == PortfolioTransactionType.sell) {
      final account = _account(client, row.account ?? '', row.currency);
      portfolio.referenceAccountId ??= account.uuid;
      addTrade(
        client,
        portfolio: portfolio,
        account: account,
        security: security,
        type: row.type,
        date: row.date,
        shares: row.shares,
        amount: row.amount,
        fees: row.fees,
        taxes: row.taxes,
        note: row.note,
        enforceHoldings: false,
        gross: gross,
      );
      continue;
    }
    if (row.type == PortfolioTransactionType.transferIn ||
        row.type == PortfolioTransactionType.transferOut) {
      addPortfolioTransfer(
        client,
        source: portfolio,
        target: _namedPortfolio(
          client,
          row.portfolio2 ?? 'CSV offset portfolio',
        ),
        security: security,
        date: row.date,
        shares: row.shares,
        amount: row.amount,
        currency: row.currency,
        note: row.note,
      );
      continue;
    }
    addDelivery(
      client,
      portfolio: portfolio,
      security: security,
      type: row.type,
      date: row.date,
      shares: row.shares,
      amount: row.amount,
      currency: row.currency,
      taxes: row.taxes,
      fees: row.fees,
      note: row.note,
      gross: gross,
    );
  }
}

class _PpPortfolioRow {
  _PpPortfolioRow({
    required this.date,
    required this.isin,
    required this.ticker,
    required this.wkn,
    required this.name,
    required this.amount,
    required this.currency,
    required this.fees,
    required this.taxes,
    required this.gross,
    required this.grossCurrency,
    required this.rate,
    required this.shares,
    required this.type,
    required this.note,
    required this.account,
    required this.portfolio,
    required this.portfolio2,
  });

  final DateTime date;
  final String? isin;
  final String? ticker;
  final String? wkn;
  final String? name;
  final int amount;
  final String currency;
  final int fees;
  final int taxes;
  final String? gross;
  final String? grossCurrency;
  final String? rate;
  final int shares;
  final PortfolioTransactionType type;
  final String? note;
  final String? account;
  final String? portfolio;
  final String? portfolio2;
}

void _importPpPrices(
  Client client,
  List<List<String>> rows,
  Map<String, int> columns,
) {
  final prices = <(DateTime, int)>[];
  for (final row in rows) {
    final date = _text(row, columns, 'date');
    if (date == null) {
      throw CsvImportException('A historical quote needs a date.');
    }
    final quote = _text(row, columns, 'quote');
    if (quote == null) {
      throw CsvImportException('A historical quote needs a quote.');
    }
    prices.add((_ppDate(date, ''), _scaled(quote, quoteScale).abs()));
  }
  if (prices.isEmpty) return;
  Security? security;
  for (final candidate in client.securities) {
    if (candidate.name == 'Historical Quotes') {
      security = candidate;
      break;
    }
  }
  final target =
      security ??
      addSecurity(
        client,
        name: 'Historical Quotes',
        currency: client.baseCurrency,
      );
  for (final (date, quote) in prices) {
    _putPrice(target, date, quote);
  }
}

Security _portfolioSecurity(
  Client client, {
  required String? isin,
  required String? ticker,
  required String? wkn,
  required String? name,
  required String currency,
}) {
  if (isin == null && ticker == null && wkn == null && name == null) {
    throw CsvImportException(
      'A portfolio transaction needs an ISIN, a ticker, a WKN, or a name.',
    );
  }
  final existing = _lookupSecurity(
    client,
    isin: isin,
    ticker: ticker,
    wkn: wkn,
    name: name,
  );
  if (existing != null) return existing;
  final key = isin ?? ticker ?? wkn;
  return addSecurity(
    client,
    name: name ?? 'Imported security: $key',
    currency: currency,
    isin: isin,
    tickerSymbol: ticker,
    wkn: wkn,
  );
}

Security? _lookupSecurity(
  Client client, {
  required String? isin,
  required String? ticker,
  required String? wkn,
  required String? name,
}) {
  Security? unique(bool Function(Security security) test) {
    final hits = client.securities.where((s) => !s.retired && test(s)).toList();
    if (hits.length > 1) {
      throw CsvImportException('More than one security matches this row.');
    }
    return hits.isEmpty ? null : hits.single;
  }

  if (isin != null) {
    final hit = unique((security) => security.isin == isin);
    if (hit != null) return hit;
  }
  final prefix = _tickerPrefix(ticker);
  if (prefix != null) {
    final hit = unique(
      (security) => _tickerPrefix(security.tickerSymbol) == prefix,
    );
    if (hit != null) return hit;
  }
  if (wkn != null) {
    final hit = unique(
      (security) => security.wkn?.toLowerCase() == wkn.toLowerCase(),
    );
    if (hit != null) return hit;
  }
  if (name != null) {
    final hit = unique((security) => security.name == name);
    if (hit == null) return null;
    if (_conflicts(isin, hit.isin) ||
        _conflicts(ticker, hit.tickerSymbol) ||
        _conflicts(prefix, _tickerPrefix(hit.tickerSymbol)) ||
        _conflicts(wkn, hit.wkn)) {
      return null;
    }
    return hit;
  }
  return null;
}

String? _tickerPrefix(String? ticker) {
  if (ticker == null || ticker.isEmpty) return null;
  final dot = ticker.indexOf('.');
  final prefix = dot >= 0 ? ticker.substring(0, dot) : ticker;
  return prefix.toLowerCase();
}

bool _conflicts(String? left, String? right) =>
    left != null && right != null && left.toLowerCase() != right.toLowerCase();

String _currencyOrBase(Client client, String? raw) {
  final code = raw?.trim().toUpperCase() ?? '';
  if (RegExp(r'^[A-Z]{3}$').hasMatch(code)) return code;
  return client.baseCurrency;
}

PortfolioTransactionType _portfolioType(String raw) {
  switch (raw.trim().toUpperCase()) {
    case 'BUY':
    case 'PURCHASE':
      return PortfolioTransactionType.buy;
    case 'SELL':
    case 'SALE':
      return PortfolioTransactionType.sell;
    case 'TRANSFER_IN':
      return PortfolioTransactionType.transferIn;
    case 'TRANSFER_OUT':
      return PortfolioTransactionType.transferOut;
    case 'DELIVERY_INBOUND':
    case 'INBOUND_DELIVERY':
      return PortfolioTransactionType.deliveryInbound;
    case 'DELIVERY_OUTBOUND':
    case 'OUTBOUND_DELIVERY':
      return PortfolioTransactionType.deliveryOutbound;
    default:
      throw CsvImportException('Unknown portfolio transaction type "$raw".');
  }
}

int _optionalMoney(List<String> row, Map<String, int> columns, String name) {
  final text = _text(row, columns, name);
  if (text == null) return 0;
  return _scaled(text, moneyScale).abs();
}

DateTime _ppDate(String raw, String time) {
  final text = raw.trim();
  final iso = RegExp(
    r'^(\d{4})-(\d{2})-(\d{2})(?:[T ](\d{2}):(\d{2}))?',
  ).firstMatch(text);
  final DateTime date;
  if (iso != null) {
    date = DateTime.utc(
      int.parse(iso.group(1)!),
      int.parse(iso.group(2)!),
      int.parse(iso.group(3)!),
      iso.group(4) == null ? 0 : int.parse(iso.group(4)!),
      iso.group(5) == null ? 0 : int.parse(iso.group(5)!),
    );
  } else {
    date = _date(text);
  }
  final clock = RegExp(r'^(\d{1,2}):(\d{2})').firstMatch(time.trim());
  if (clock == null) return date;
  final hour = int.tryParse(clock.group(1)!);
  final minute = int.tryParse(clock.group(2)!);
  if (hour == null || minute == null || hour > 23 || minute > 59) return date;
  return DateTime.utc(date.year, date.month, date.day, hour, minute);
}

void _putPrice(Security security, DateTime date, int quote) {
  final day = dateOnly(date);
  final price = Price(date: day, value: quote);
  final index = security.prices.indexWhere((p) => dateOnly(p.date) == day);
  if (index >= 0) {
    security.prices[index] = price;
  } else {
    security.prices.add(price);
    security.prices.sort((a, b) => a.date.compareTo(b.date));
  }
  final latest = security.latest;
  if (latest == null || !dateOnly(latest.date).isAfter(day)) {
    security.latest = price;
  }
}

TransactionUnit? _portfolioGross({
  required int amount,
  required int fees,
  required int taxes,
  required bool purchase,
  required String currency,
  required String? grossRaw,
  required String? grossCurrency,
  required String? rateRaw,
  required String securityCurrency,
  required String baseCurrency,
}) {
  final expected = purchase ? amount - fees - taxes : amount + fees + taxes;
  final quoted = grossCurrency == null || grossCurrency.isEmpty
      ? baseCurrency
      : grossCurrency;
  final grossCents = grossRaw == null
      ? null
      : _scaled(grossRaw, moneyScale).abs();
  if (quoted != currency && grossCents != null && grossCents != 0) {
    return _grossFromColumns(
      expected: expected,
      currency: currency,
      forex: grossCents,
      forexCurrency: quoted,
      rateRaw: rateRaw,
      signedAmount: amount,
    );
  }
  if (securityCurrency != currency &&
      rateRaw != null &&
      !_decimalIsZero(rateRaw)) {
    return _grossFromRate(
      expected: expected,
      currency: currency,
      securityCurrency: securityCurrency,
      rateRaw: rateRaw,
    );
  }
  return null;
}

TransactionUnit _grossFromColumns({
  required int expected,
  required String currency,
  required int forex,
  required String forexCurrency,
  required String? rateRaw,
  required int signedAmount,
}) {
  final rate = rateRaw == null || _decimalIsZero(rateRaw)
      ? _divideDecimal(BigInt.from(signedAmount), BigInt.from(forex), 10)
      : _normalizeDecimal(rateRaw);
  if (_withinForexTolerance(expected, forex, rate)) {
    return TransactionUnit(
      type: UnitType.grossValue,
      currency: currency,
      amount: expected,
      forexCurrency: forexCurrency,
      forexAmount: forex,
      exchangeRate: rate,
    );
  }
  return TransactionUnit(
    type: UnitType.grossValue,
    currency: currency,
    amount: expected,
    forexCurrency: forexCurrency,
    forexAmount: _divideByDecimal(BigInt.from(expected), rate),
    exchangeRate: rate,
  );
}

TransactionUnit _grossFromRate({
  required int expected,
  required String currency,
  required String securityCurrency,
  required String rateRaw,
}) {
  final rate = _normalizeDecimal(rateRaw);
  return TransactionUnit(
    type: UnitType.grossValue,
    currency: currency,
    amount: expected,
    forexCurrency: securityCurrency,
    forexAmount: _multiplyDecimal(BigInt.from(expected), rate),
    exchangeRate: _invertDecimal(rate, 10),
  );
}

bool _decimalIsZero(String raw) {
  final parsed = _decimal(raw);
  return parsed.unscaled == BigInt.zero;
}

String _normalizeDecimal(String raw) {
  final parsed = _decimal(raw);
  return _formatDecimal(parsed.unscaled, parsed.scale, parsed.negative);
}

({BigInt unscaled, int scale, bool negative}) _decimal(String raw) {
  var text = raw.trim().replaceAll(' ', '');
  if (text.isEmpty) return (unscaled: BigInt.zero, scale: 0, negative: false);
  final lastComma = text.lastIndexOf(',');
  final lastDot = text.lastIndexOf('.');
  if (lastComma >= 0 && lastDot >= 0) {
    text = lastComma > lastDot
        ? text.replaceAll('.', '').replaceAll(',', '.')
        : text.replaceAll(',', '');
  } else if (lastComma >= 0) {
    text = text.replaceAll(',', '.');
  }
  var negative = false;
  if (text.startsWith('+')) {
    text = text.substring(1);
  } else if (text.startsWith('-')) {
    negative = true;
    text = text.substring(1);
  }
  final parts = text.split('.');
  if (parts.length > 2 ||
      parts.any((part) => !RegExp(r'^\d*$').hasMatch(part))) {
    throw CsvImportException('Could not read the number "$raw".');
  }
  final whole = parts[0].isEmpty ? '0' : parts[0];
  final frac = parts.length == 2 ? parts[1] : '';
  return (
    unscaled: BigInt.parse('$whole$frac'),
    scale: frac.length,
    negative: negative,
  );
}

String _formatDecimal(BigInt unscaled, int scale, bool negative) {
  var digits = unscaled.abs().toString();
  if (scale > 0) {
    if (digits.length <= scale) digits = digits.padLeft(scale + 1, '0');
    final cut = digits.length - scale;
    var body = '${digits.substring(0, cut)}.${digits.substring(cut)}';
    body = body
        .replaceFirst(RegExp(r'0+$'), '')
        .replaceFirst(RegExp(r'\.$'), '');
    digits = body;
  }
  if (digits.isEmpty) digits = '0';
  return negative && digits != '0' ? '-$digits' : digits;
}

int _multiplyDecimal(BigInt cents, String rate) {
  final parsed = _decimal(rate);
  final product = cents * parsed.unscaled;
  final divisor = BigInt.from(10).pow(parsed.scale);
  return _divideRound(product, divisor, half: _Half.up).toInt() *
      (parsed.negative ? -1 : 1);
}

int _divideByDecimal(BigInt cents, String rate) {
  final parsed = _decimal(rate);
  if (parsed.unscaled == BigInt.zero) {
    throw CsvImportException('The exchange rate cannot be zero.');
  }
  final numerator = cents * BigInt.from(10).pow(parsed.scale);
  return _divideRound(numerator, parsed.unscaled, half: _Half.even).toInt();
}

String _invertDecimal(String rate, int places) {
  final parsed = _decimal(rate);
  if (parsed.unscaled == BigInt.zero) {
    throw CsvImportException('The exchange rate cannot be zero.');
  }
  final numerator = BigInt.from(10).pow(parsed.scale + places);
  final digits = _divideRound(numerator, parsed.unscaled, half: _Half.down);
  return _formatDecimal(digits, places, parsed.negative);
}

String _divideDecimal(BigInt numerator, BigInt denominator, int places) {
  final scaled = numerator * BigInt.from(10).pow(places);
  final digits = _divideRound(scaled, denominator, half: _Half.halfUpDouble);
  return _formatDecimal(digits, places, false);
}

enum _Half { up, even, down, halfUpDouble }

BigInt _divideRound(
  BigInt numerator,
  BigInt denominator, {
  required _Half half,
}) {
  if (denominator == BigInt.zero) {
    throw CsvImportException('The exchange rate cannot be zero.');
  }
  var negative = false;
  var left = numerator;
  var right = denominator;
  if (left.isNegative) {
    negative = !negative;
    left = -left;
  }
  if (right.isNegative) {
    negative = !negative;
    right = -right;
  }
  final quotient = left ~/ right;
  final remainder = left % right;
  final twice = remainder * BigInt.two;
  var roundAway = false;
  switch (half) {
    case _Half.up:
    case _Half.halfUpDouble:
      roundAway = twice >= right;
    case _Half.down:
      roundAway = twice > right;
    case _Half.even:
      if (twice > right) {
        roundAway = true;
      } else if (twice == right) {
        roundAway = quotient.isOdd;
      }
  }
  final rounded = roundAway ? quotient + BigInt.one : quotient;
  return negative ? -rounded : rounded;
}

bool _withinForexTolerance(int amount, int forex, String rate) {
  final upper = _multiplyDecimal(
    BigInt.from(forex),
    _addDecimal(rate, '0.003'),
  );
  final lower = _multiplyDecimal(
    BigInt.from(forex),
    _addDecimal(rate, '-0.003'),
  );
  final low = upper < lower ? upper : lower;
  final high = upper < lower ? lower : upper;
  return amount >= low && amount <= high;
}

String _addDecimal(String left, String right) {
  final a = _decimal(left);
  final b = _decimal(right);
  final scale = a.scale > b.scale ? a.scale : b.scale;
  final av =
      (a.negative ? -a.unscaled : a.unscaled) *
      BigInt.from(10).pow(scale - a.scale);
  final bv =
      (b.negative ? -b.unscaled : b.unscaled) *
      BigInt.from(10).pow(scale - b.scale);
  final sum = av + bv;
  return _formatDecimal(sum.abs(), scale, sum.isNegative);
}

DateTime _xtbTime(String raw) {
  final match = RegExp(
    r'^(\d{4})-(\d{2})-(\d{2}) (\d{2}):(\d{2}):(\d{2})$',
  ).firstMatch(raw.trim());
  if (match == null) {
    throw CsvImportException('Could not read the XTB time "$raw".');
  }
  return DateTime.utc(
    int.parse(match.group(1)!),
    int.parse(match.group(2)!),
    int.parse(match.group(3)!),
    int.parse(match.group(4)!),
    int.parse(match.group(5)!),
    int.parse(match.group(6)!),
  );
}

bool _targetsSecurity(AttributeType type) {
  final target = type.target;
  return target == 'Security' || target.endsWith('.Security');
}

bool _isImageAttribute(AttributeType type) {
  return (type.converterClass ?? '').endsWith('ImageConverter');
}

Map<String, int> _attributeColumns(Client client, List<String> header) {
  final normalized = header.map((cell) => cell.trim().toLowerCase()).toList();
  final used = <int>{};
  for (var i = 0; i < normalized.length; i++) {
    if (_securityLabels.containsKey(normalized[i])) used.add(i);
  }
  final columns = <String, int>{};
  for (final type in client.attributeTypes) {
    if (!_targetsSecurity(type) || _isImageAttribute(type)) continue;
    final names = <String>[];
    if (type.name.trim().isNotEmpty) names.add(type.name.trim().toLowerCase());
    final label = type.columnLabel?.trim() ?? '';
    if (label.isNotEmpty) names.add(label.toLowerCase());
    names.add('attribute:${type.id}'.toLowerCase());
    if (names.length == 1) names.add(type.id.toLowerCase());
    for (final name in names) {
      final index = normalized.indexOf(name);
      if (index >= 0 && !used.contains(index)) {
        columns[type.id] = index;
        used.add(index);
        break;
      }
    }
  }
  return columns;
}

Map<String, String> _parseAttributes(
  Client client,
  List<String> row,
  Map<String, int> columns,
) {
  final values = <String, String>{};
  for (final type in client.attributeTypes) {
    final index = columns[type.id];
    if (index == null || index >= row.length) continue;
    final raw = row[index].trim();
    if (raw.isEmpty) continue;
    values[type.id] = _storeAttribute(type, raw);
  }
  return values;
}

void _applyAttributes(Security security, Map<String, String> values) {
  for (final entry in values.entries) {
    if (security.attributes[entry.key] == entry.value) continue;
    security.attributes[entry.key] = entry.value;
  }
}

String _storeAttribute(AttributeType type, String raw) {
  final converter = (type.converterClass ?? '').split(r'$').last;
  switch (converter) {
    case 'PercentConverter':
      final number = _plainNumber(raw.replaceAll('%', ''));
      if (number == null) {
        throw CsvImportException('Could not read ${type.name} "$raw".');
      }
      return 'double:${_doubleText(number / 100)}';
    case 'PercentPlainConverter':
      final number = _plainNumber(raw.replaceAll('%', ''));
      if (number == null) {
        throw CsvImportException('Could not read ${type.name} "$raw".');
      }
      return 'double:${_doubleText(number)}';
    case 'BooleanConverter':
      switch (raw.trim().toLowerCase()) {
        case 'true':
        case 'yes':
        case 'ja':
          return 'boolean:true';
        case 'false':
        case 'no':
        case 'nein':
          return 'boolean:false';
        default:
          throw CsvImportException('Could not read ${type.name} "$raw".');
      }
    case 'AmountConverter':
    case 'AmountPlainConverter':
      return 'long:${_scaled(raw, moneyScale)}';
    case 'QuoteConverter':
    case 'ShareConverter':
      return 'long:${_scaled(raw, quoteScale)}';
    case 'DateConverter':
      final date = _date(raw);
      final month = date.month.toString().padLeft(2, '0');
      final day = date.day.toString().padLeft(2, '0');
      return 'date:${date.year}-$month-$day';
    default:
      return raw.trim();
  }
}

double? _plainNumber(String raw) {
  try {
    return _scaled(raw, quoteScale) / quoteFactor;
  } on FormatException {
    return null;
  }
}

String _doubleText(double value) {
  var text = value.toStringAsFixed(10);
  text = text.replaceFirst(RegExp(r'0+$'), '');
  text = text.replaceFirst(RegExp(r'\.$'), '');
  return text;
}

class _CsvPreset {
  _CsvPreset({
    required this.label,
    required this.target,
    required this.delimiter,
    required this.skipLines,
    required this.header,
    required this.columns,
  });

  final String label;
  final String target;
  final String delimiter;
  final int skipLines;
  final bool header;
  final List<_PresetColumn> columns;
}

class _PresetColumn {
  _PresetColumn({this.label, this.field, this.format});

  final String? label;
  final String? field;
  final String? format;
}

List<_CsvPreset>? _cachedPresets;

List<_CsvPreset> _presets() {
  return _cachedPresets ??= [
    for (final item in jsonDecode(portfolioPerformanceCsvPresets) as List)
      _CsvPreset(
        label: (item as Map)['label'] as String? ?? '',
        target: item['target'] as String? ?? '',
        delimiter: item['delimiter'] as String? ?? ',',
        skipLines: item['skipLines'] as int? ?? 0,
        header: item['isFirstLineHeader'] as bool? ?? true,
        columns: [
          for (final column in item['columns'] as List)
            _PresetColumn(
              label: (column as Map)['label'] as String?,
              field: column['field'] as String?,
              format: column['format'] as String?,
            ),
        ],
      ),
  ];
}

_CsvPreset? _matchPreset(String csv) {
  _CsvPreset? best;
  var score = 0;
  for (final preset in _presets()) {
    if (!preset.header || preset.delimiter.isEmpty) continue;
    final rows = _rows(csv, preset.delimiter);
    if (rows.length <= preset.skipLines) continue;
    final header = rows[preset.skipLines];
    if (header.length < preset.columns.length) continue;
    var matches = 0;
    var ok = true;
    for (var i = 0; i < preset.columns.length; i++) {
      final label = preset.columns[i].label?.trim();
      if (label == null || label.isEmpty) continue;
      final cell = header[i].trim().replaceAll('\uFEFF', '');
      if (cell != label) {
        ok = false;
        break;
      }
      matches++;
    }
    if (ok && matches > score) {
      best = preset;
      score = matches;
    }
  }
  return score >= 3 ? best : null;
}

/// A headerless preset matches only after every headed preset has been
/// rejected. Every data row must have exactly that many columns, and every
/// date cell must parse. Two fitting presets match nothing.
_CsvPreset? _matchHeaderless(String csv) {
  _CsvPreset? found;
  for (final preset in _presets()) {
    if (preset.header || preset.delimiter.isEmpty) continue;
    if (!_headerlessFits(csv, preset)) continue;
    if (found != null) return null;
    found = preset;
  }
  return found;
}

bool _headerlessFits(String csv, _CsvPreset preset) {
  final rows = _rows(csv, preset.delimiter);
  if (rows.length <= preset.skipLines) return false;
  final fields = <String, int>{};
  for (var i = 0; i < preset.columns.length; i++) {
    final field = preset.columns[i].field;
    if (field != null && !fields.containsKey(field)) fields[field] = i;
  }
  final dateIndex = fields['date'];
  if (dateIndex == null) return false;
  var data = 0;
  for (final row in rows.skip(preset.skipLines)) {
    if (row.every((cell) => cell.trim().isEmpty)) continue;
    data++;
    if (row.length != preset.columns.length) return false;
    if (!_presetDateFits(
      row[dateIndex],
      preset.columns[dateIndex].format,
    )) {
      return false;
    }
    final quoteIndex = fields['date-quote'];
    if (quoteIndex != null &&
        quoteIndex < row.length &&
        row[quoteIndex].trim().isNotEmpty &&
        !_presetDateFits(row[quoteIndex], preset.columns[quoteIndex].format)) {
      return false;
    }
  }
  return data > 0;
}

bool _presetDateFits(String raw, String? format) {
  try {
    _presetDate(raw, format);
    return true;
  } on CsvImportException {
    return false;
  }
}

void _importPreset(Client client, String csv, _CsvPreset preset) {
  final rows = _rows(csv, preset.delimiter);
  final start = preset.skipLines + (preset.header ? 1 : 0);
  if (start >= rows.length) {
    throw CsvImportException('The CSV has no rows.');
  }
  final fields = <String, int>{};
  for (var i = 0; i < preset.columns.length; i++) {
    final field = preset.columns[i].field;
    if (field != null && !fields.containsKey(field)) fields[field] = i;
  }
  for (final row in rows.skip(start)) {
    if (row.every((cell) => cell.trim().isEmpty)) continue;
    final type = _presetType(preset, row, fields);
    if (type == 'TRANSFER_IN' || type == 'TRANSFER_OUT') continue;
    final currency =
        (_presetCell(row, fields, 'currency').isEmpty
                ? client.baseCurrency
                : _presetCell(row, fields, 'currency'))
            .toUpperCase();
    final amount = _scaled(_presetCell(row, fields, 'value'), moneyScale).abs();
    final shares = _scaled(
      _presetCell(row, fields, 'shares'),
      shareScale,
    ).abs();
    final fees = _scaled(_presetCell(row, fields, 'fees'), moneyScale).abs();
    final taxes = _scaled(_presetCell(row, fields, 'taxes'), moneyScale).abs();
    final note = _presetCell(row, fields, 'note');
    final date = _presetTradeDate(preset, row, fields);
    final account = _account(
      client,
      _presetCell(row, fields, 'account'),
      currency,
    );
    final portfolioName = _presetCell(row, fields, 'portfolio');
    final security = _presetSecurity(client, row, fields, currency);
    if (type == 'BUY' || type == 'SELL' || preset.target == 'portfolio') {
      if (security == null) {
        throw CsvImportException(
          'A portfolio row needs an ISIN, a ticker, a WKN, or a name.',
        );
      }
      if (shares == 0) {
        throw CsvImportException('A portfolio row needs a number of shares.');
      }
      final portfolio = _portfolio(
        client,
        portfolioName.isEmpty ? 'CSV portfolio' : portfolioName,
        account,
      );
      addTrade(
        client,
        portfolio: portfolio,
        account: account,
        security: security,
        type: type == 'SELL'
            ? PortfolioTransactionType.sell
            : PortfolioTransactionType.buy,
        date: date,
        shares: shares,
        amount: amount,
        fees: fees,
        taxes: taxes,
        note: note.isEmpty ? null : note,
        enforceHoldings: false,
      );
    } else {
      if (amount == 0) {
        throw CsvImportException('A transaction needs an amount.');
      }
      addCashTransaction(
        client,
        account: account,
        type: _presetCash(type),
        date: date,
        amount: amount,
        security: type == 'DIVIDENDS' ? security : null,
        tax: taxes,
        fee: fees,
        note: note.isEmpty ? null : note,
      );
    }
    _presetQuote(security, preset, row, fields);
  }
}

String _presetType(
  _CsvPreset preset,
  List<String> row,
  Map<String, int> fields,
) {
  if (preset.target == 'portfolio') return 'BUY';
  final index = fields['type'];
  if (index == null) {
    if (preset.target == 'account-transaction') {
      final value = _presetCell(row, fields, 'value').trim();
      return value.startsWith('-') ? 'REMOVAL' : 'DEPOSIT';
    }
    throw CsvImportException('This preset has no transaction type.');
  }
  final raw = index < row.length ? row[index].trim() : '';
  final mapped = _mapPresetType(raw, preset.columns[index].format);
  if (mapped == null) {
    throw CsvImportException('Could not read the transaction type "$raw".');
  }
  return mapped;
}

String? _mapPresetType(String raw, String? format) {
  if (raw.isEmpty || format == null) return null;
  for (final part in format.split(';')) {
    final eq = part.indexOf('=');
    if (eq <= 0) continue;
    final code = part.substring(0, eq);
    final pattern = part.substring(eq + 1);
    final expression = pattern.startsWith('^') ? pattern : '^(?:$pattern)\$';
    if (RegExp(expression).hasMatch(raw)) return code;
  }
  return null;
}

String _presetCell(List<String> row, Map<String, int> fields, String field) {
  final index = fields[field];
  if (index == null || index >= row.length) return '';
  return row[index].trim();
}

DateTime _presetTradeDate(
  _CsvPreset preset,
  List<String> row,
  Map<String, int> fields,
) {
  final date = _presetCell(row, fields, 'date');
  if (date.isNotEmpty) {
    return _presetDate(date, _fieldFormat(preset, fields, 'date'));
  }
  final quoteDate = _presetCell(row, fields, 'date-quote');
  if (quoteDate.isNotEmpty) {
    return _presetDate(quoteDate, _fieldFormat(preset, fields, 'date-quote'));
  }
  throw CsvImportException('A transaction needs a date.');
}

String? _fieldFormat(_CsvPreset preset, Map<String, int> fields, String field) {
  final index = fields[field];
  if (index == null) return null;
  return preset.columns[index].format;
}

DateTime _presetDate(String raw, String? format) {
  final twoDigit =
      format != null && format.contains('yy') && !format.contains('yyyy');
  if (twoDigit) {
    final match = RegExp(
      r'^(\d{1,2})[./](\d{1,2})[./](\d{2})$',
    ).firstMatch(raw.trim());
    if (match != null) {
      final yy = int.parse(match.group(3)!);
      final year = yy >= 70 ? 1900 + yy : 2000 + yy;
      return DateTime.utc(
        year,
        int.parse(match.group(2)!),
        int.parse(match.group(1)!),
      );
    }
  }
  return _date(raw);
}

Security? _presetSecurity(
  Client client,
  List<String> row,
  Map<String, int> fields,
  String currency,
) {
  final isin = _presetCell(row, fields, 'isin').toUpperCase();
  final ticker = _presetCell(row, fields, 'ticker');
  final wkn = _presetCell(row, fields, 'wkn');
  final name = _presetCell(row, fields, 'name');
  if (isin.isEmpty && ticker.isEmpty && wkn.isEmpty && name.isEmpty) {
    return null;
  }
  final existing = _lookupSecurity(
    client,
    isin: isin.isEmpty ? null : isin,
    ticker: ticker.isEmpty ? null : ticker,
    wkn: wkn.isEmpty ? null : wkn,
    name: name.isEmpty ? null : name,
  );
  if (existing != null) return existing;
  final key = isin.isNotEmpty
      ? isin
      : ticker.isNotEmpty
      ? ticker
      : wkn.isNotEmpty
      ? wkn
      : name;
  return addSecurity(
    client,
    name: name.isEmpty ? 'Imported security: $key' : name,
    currency: currency,
    isin: isin.isEmpty ? null : isin,
    tickerSymbol: ticker.isEmpty ? null : ticker,
    wkn: wkn.isEmpty ? null : wkn,
  );
}

AccountTransactionType _presetCash(String type) {
  return switch (type) {
    'DEPOSIT' => AccountTransactionType.deposit,
    'REMOVAL' => AccountTransactionType.removal,
    'INTEREST' => AccountTransactionType.interest,
    'INTEREST_CHARGE' => AccountTransactionType.interestCharge,
    'DIVIDENDS' => AccountTransactionType.dividends,
    'FEES' => AccountTransactionType.fees,
    'FEES_REFUND' => AccountTransactionType.feesRefund,
    'TAXES' => AccountTransactionType.taxes,
    'TAX_REFUND' => AccountTransactionType.taxRefund,
    _ => throw CsvImportException(
      'Could not read the transaction type "$type".',
    ),
  };
}

void _presetQuote(
  Security? security,
  _CsvPreset preset,
  List<String> row,
  Map<String, int> fields,
) {
  if (security == null) return;
  final quote = _presetCell(row, fields, 'quote');
  if (quote.isEmpty) return;
  final dated = _presetCell(row, fields, 'date-quote');
  final date = dated.isEmpty
      ? _presetTradeDate(preset, row, fields)
      : _presetDate(dated, _fieldFormat(preset, fields, 'date-quote'));
  _putPrice(security, date, _scaled(quote, quoteScale).abs());
}
