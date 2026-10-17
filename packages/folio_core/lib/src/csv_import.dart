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
///
/// Dates are `yyyy-mm-dd` or `dd.mm.yyyy`. Amounts are the cash that moved.
/// A leading minus is the sign Portfolio Performance writes for a debit; the
/// booked amount is the absolute value. Fees and taxes are recorded on the
/// transaction and are not added on top of the amount. Securities are matched
/// by ISIN, then ticker. A sale is booked even when the shares are not held yet.
void importBrokerCsv(Client client, String csv, {String? name}) {
  final body = csv.startsWith('\uFEFF') ? csv.substring(1) : csv;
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
