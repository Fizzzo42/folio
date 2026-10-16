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
/// are accepted. Dates are `yyyy-mm-dd` or `dd.mm.yyyy`.
///
/// Amounts are the cash that moved. Fees and taxes are recorded on the transaction
/// and are not added on top of the amount. Securities are matched by ISIN, then ticker.
void importBrokerCsv(Client client, String csv) {
  final rows = _rows(csv);
  if (rows.length < 2) {
    throw CsvImportException('The CSV needs a header and at least one row.');
  }
  final header = rows.first.map((cell) => cell.trim().toLowerCase()).toList();
  int column(List<String> names) {
    for (final name in names) {
      final index = header.indexOf(name);
      if (index >= 0) return index;
    }
    return -1;
  }

  final dateCol = column(['date', 'datum']);
  final typeCol = column(['type', 'typ', 'action']);
  final amountCol = column(['amount', 'betrag', 'value']);
  if (dateCol < 0 || typeCol < 0 || amountCol < 0) {
    throw CsvImportException('The CSV needs Date, Type, and Amount columns.');
  }
  final tickerCol = column(['ticker', 'symbol']);
  final isinCol = column(['isin']);
  final sharesCol = column(['shares', 'share', 'stück', 'stueck', 'qty', 'quantity']);
  final currencyCol = column(['currency', 'währung', 'waehrung', 'ccy']);
  final feesCol = column(['fees', 'fee', 'gebühren', 'gebuehren']);
  final taxesCol = column(['taxes', 'tax', 'steuern']);
  final noteCol = column(['note', 'notiz', 'description']);
  final accountCol = column(['account', 'konto']);
  final portfolioCol = column(['portfolio', 'depot']);

  String cell(List<String> row, int index) => index < 0 || index >= row.length ? '' : row[index].trim();

  for (var i = 1; i < rows.length; i++) {
    final row = rows[i];
    if (row.every((value) => value.trim().isEmpty)) continue;
    final date = _date(cell(row, dateCol));
    final kind = _kind(cell(row, typeCol));
    final currency = (cell(row, currencyCol).isEmpty ? client.baseCurrency : cell(row, currencyCol)).toUpperCase();
    final amount = parseScaled(cell(row, amountCol).isEmpty ? '0' : cell(row, amountCol), moneyScale);
    final sharesRaw = cell(row, sharesCol);
    final shares = sharesRaw.isEmpty ? 0 : parseScaled(sharesRaw, shareScale);
    final fees = cell(row, feesCol).isEmpty ? 0 : parseScaled(cell(row, feesCol), moneyScale);
    final taxes = cell(row, taxesCol).isEmpty ? 0 : parseScaled(cell(row, taxesCol), moneyScale);
    final note = cell(row, noteCol);
    final account = _account(client, cell(row, accountCol), currency);
    final portfolioName = cell(row, portfolioCol);
    if (kind == _CsvKind.buy || kind == _CsvKind.sell) {
      final security = _security(client, ticker: cell(row, tickerCol), isin: cell(row, isinCol), currency: currency);
      final portfolio = _portfolio(client, portfolioName.isEmpty ? 'CSV portfolio' : portfolioName, account);
      addTrade(
        client,
        portfolio: portfolio,
        account: account,
        security: security,
        type: kind == _CsvKind.buy ? PortfolioTransactionType.buy : PortfolioTransactionType.sell,
        date: date,
        shares: shares,
        amount: amount,
        fees: fees,
        taxes: taxes,
        note: note,
      );
      continue;
    }
    addCashTransaction(
      client,
      account: account,
      type: switch (kind) {
        _CsvKind.dividend => AccountTransactionType.dividends,
        _CsvKind.withdrawal => AccountTransactionType.removal,
        _CsvKind.fee => AccountTransactionType.fees,
        _CsvKind.tax => AccountTransactionType.taxes,
        _CsvKind.interest => AccountTransactionType.interest,
        _ => AccountTransactionType.deposit,
      },
      date: date,
      amount: amount,
      security: kind == _CsvKind.dividend ? _security(client, ticker: cell(row, tickerCol), isin: cell(row, isinCol), currency: currency) : null,
      tax: taxes,
      fee: fees,
      note: note,
    );
  }
}

enum _CsvKind { buy, sell, dividend, deposit, withdrawal, fee, tax, interest }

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
    case 'dividende':
      return _CsvKind.dividend;
    case 'withdrawal':
    case 'removal':
    case 'entnahme':
      return _CsvKind.withdrawal;
    case 'fee':
    case 'gebühr':
    case 'gebuehr':
      return _CsvKind.fee;
    case 'tax':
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
  if (iso != null && text.contains('-')) return DateTime.utc(iso.year, iso.month, iso.day);
  final match = RegExp(r'^(\d{1,2})[./](\d{1,2})[./](\d{4})$').firstMatch(text);
  if (match != null) {
    return DateTime.utc(int.parse(match.group(3)!), int.parse(match.group(2)!), int.parse(match.group(1)!));
  }
  throw CsvImportException('Could not read the date "$raw".');
}

Account _account(Client client, String name, String currency) {
  final wanted = name.trim();
  for (final account in client.accounts) {
    if (wanted.isNotEmpty && account.name == wanted) return account;
    if (wanted.isEmpty && account.name == 'CSV $currency' && account.currency == currency) return account;
  }
  return addAccount(client, name: wanted.isEmpty ? 'CSV $currency' : wanted, currency: currency);
}

Portfolio _portfolio(Client client, String name, Account account) {
  for (final portfolio in client.portfolios) {
    if (portfolio.name == name) return portfolio;
  }
  return addPortfolio(client, name: name, referenceAccountId: account.uuid);
}

Security _security(Client client, {required String ticker, required String isin, required String currency}) {
  for (final security in client.securities) {
    if (isin.isNotEmpty && security.isin == isin) return security;
  }
  for (final security in client.securities) {
    if (ticker.isNotEmpty && security.tickerSymbol?.toLowerCase() == ticker.toLowerCase()) return security;
  }
  if (ticker.isEmpty && isin.isEmpty) {
    throw CsvImportException('A buy, sell, or dividend needs a ticker or an ISIN.');
  }
  return addSecurity(
    client,
    name: ticker.isEmpty ? isin : ticker,
    currency: currency,
    isin: isin,
    tickerSymbol: ticker,
  );
}

List<List<String>> _rows(String csv) {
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
    } else if (char == ',') {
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
