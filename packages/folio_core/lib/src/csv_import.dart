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
/// (`datetime;date;type;symbol;…`) is read as well.
///
/// Dates are `yyyy-mm-dd` or `dd.mm.yyyy`. Amounts are the cash that moved.
/// A leading minus is the sign Portfolio Performance writes for a debit; the
/// booked amount is the absolute value. Fees and taxes are recorded on the
/// transaction and are not added on top of the amount. Securities are matched
/// by ISIN, then ticker. A sale is booked even when the shares are not held yet.
void importBrokerCsv(Client client, String csv) {
  final rows = _rows(csv, _delimiter(csv));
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
