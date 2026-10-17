import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';

import 'ledger.dart';
import 'model.dart';
import 'money.dart';

class StatementImportException implements Exception {
  StatementImportException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Reads a broker purchase, sale, or dividend from statement text.
///
/// The text is the kind PDFBox writes out: one line per visual row. A PDF
/// is accepted by [importBrokerPdf], which pulls those strings out of the
/// page content first. Comdirect, Trade Republic, Scalable Capital, ING,
/// DKB, Consorsbank, and flatex each have a reader. Scanned pages with no
/// text are left unread.
/// Statement text may be UTF-8 or the Latin-1 used by older PDFBox dumps.
String decodeStatementText(List<int> bytes) {
  try {
    return utf8.decode(bytes);
  } on FormatException {
    return latin1.decode(bytes);
  }
}

void importBrokerStatement(Client client, String text) {
  final body = text.replaceAll('\r\n', '\n').replaceAll('\r', '\n');
  _book(client, _parseStatement(body));
}

void _book(Client client, _Booking booking) {
  if (booking.amount <= 0) {
    throw StatementImportException('The statement amount is missing.');
  }
  final account = _account(client, booking.currency);
  if (booking.kind == _StatementKind.interest ||
      booking.kind == _StatementKind.fee) {
    addCashTransaction(
      client,
      account: account,
      type: booking.kind == _StatementKind.fee
          ? AccountTransactionType.fees
          : AccountTransactionType.interest,
      date: booking.date,
      amount: booking.amount,
      tax: booking.tax,
      fee: booking.fees,
      note: 'Imported statement',
    );
    return;
  }
  final isin = booking.isin;
  final existing = isin == null
      ? null
      : client.securities.cast<Security?>().firstWhere(
          (security) => security!.isin == isin,
          orElse: () => null,
        );
  final security =
      existing ??
      addSecurity(
        client,
        name: booking.name,
        currency: booking.securityCurrencyOrSettlement,
        isin: isin,
        wkn: booking.wkn,
      );
  if (booking.kind == _StatementKind.dividend) {
    addCashTransaction(
      client,
      account: account,
      type: AccountTransactionType.dividends,
      date: booking.date,
      amount: booking.amount,
      security: security,
      shares: booking.shares,
      exDate: booking.exDate,
      tax: booking.tax,
      fee: booking.fees,
      note: 'Imported statement',
    );
    return;
  }
  if (security.currency != account.currency) {
    throw StatementImportException(
      '${security.label} is in ${security.currency}, and this statement settles in ${account.currency}.',
    );
  }
  if (booking.shares <= 0) {
    throw StatementImportException(
      'The statement does not say how many shares were traded.',
    );
  }
  addTrade(
    client,
    portfolio: _portfolio(client, account),
    account: account,
    security: security,
    type: booking.kind == _StatementKind.buy
        ? PortfolioTransactionType.buy
        : PortfolioTransactionType.sell,
    date: booking.date,
    shares: booking.shares,
    amount: booking.amount,
    fees: booking.fees,
    taxes: booking.tax,
    note: 'Imported statement',
    enforceHoldings: false,
  );
}

class _Booking {
  _Booking({
    required this.kind,
    required this.date,
    required this.name,
    required this.shares,
    required this.amount,
    required this.currency,
    this.isin,
    this.wkn,
    this.securityCurrency,
    this.exDate,
    this.fees = 0,
    this.tax = 0,
  });

  final _StatementKind kind;
  final DateTime date;
  final String name;
  final int shares;
  final int amount;
  final String currency;
  final String? securityCurrency;
  final String? isin;
  final String? wkn;
  final DateTime? exDate;
  final int fees;
  final int tax;

  String get securityCurrencyOrSettlement => securityCurrency ?? currency;
}

_Booking _parseStatement(String text) {
  if (text.contains('TRADE REPUBLIC')) return _tradeRepublic(text);
  if (text.contains('Scalable Capital')) return _scalable(text);
  if (text.contains('ING-DiBa') || text.contains('ING DiBa')) return _ing(text);
  if (text.contains('Consorsbank')) return _consors(text);
  if (text.contains('flatex')) return _flatex(text);
  if (text.contains('Wertpapier Abrechnung') ||
      text.contains('Zinsgutschrift') ||
      text.startsWith('10919 Berlin') ||
      text.contains('\n10919 Berlin')) {
    return _dkb(text);
  }
  return _comdirect(text);
}

_Booking _tradeRepublic(String text) {
  final trade = RegExp(
    r'(Kauf|Verkauf) am (\d{2})\.(\d{2})\.(\d{4})',
  ).firstMatch(text);
  final position = RegExp(
    r'^(.+?)\s+(\d+(?:,\d+)?)\s+Stk\.\s+[\d.,]+\s+([A-Z]{3})',
    multiLine: true,
  ).firstMatch(text);
  if (trade == null) return _tradeRepublicIncome(text, position);
  final total = RegExp(
    r'GESAMT\s+(-?[\d.]+,\d{2})\s+([A-Z]{3})',
  ).allMatches(text).lastOrNull;
  if (position == null || total == null) {
    throw StatementImportException(
      'This Trade Republic statement is missing the trade, the shares, or the total.',
    );
  }
  return _Booking(
    kind: trade.group(1) == 'Verkauf'
        ? _StatementKind.sell
        : _StatementKind.buy,
    date: _dmy(trade.group(2)!, trade.group(3)!, trade.group(4)!),
    name: _lineName(text, position.group(1)!.trim(), 'Stk.'),
    isin: _isin(text),
    securityCurrency: position.group(3),
    shares: _scaled(position.group(2)!, shareScale),
    amount: _money(total.group(1)!).abs(),
    currency: total.group(2)!,
    fees: _labeledMoney(text, 'Fremdkostenzuschlag'),
    tax: _sumLabeled(text, const [
      'Kapitalertragssteuer',
      'Solidaritätszuschlag',
      'Kirchensteuer',
    ]),
  );
}

_Booking _tradeRepublicIncome(String text, RegExpMatch? position) {
  final valuta = RegExp(
    r'(\d{2})\.(\d{2})\.(\d{4})\s+(-?[\d.]+,\d{2})\s+EUR',
  ).firstMatch(text);
  final total = RegExp(
    r'GESAMT\s+(-?[\d.]+,\d{2})\s+EUR',
  ).allMatches(text).lastOrNull;
  final ex = RegExp(r'Ex-Tag\s+(\d{2})\.(\d{2})\.(\d{4})').firstMatch(text);
  if (position == null || valuta == null || total == null) {
    throw StatementImportException(
      'This Trade Republic statement is missing the distribution or the total.',
    );
  }
  return _Booking(
    kind: _StatementKind.dividend,
    date: _dmy(valuta.group(1)!, valuta.group(2)!, valuta.group(3)!),
    exDate: ex == null ? null : _dmy(ex.group(1)!, ex.group(2)!, ex.group(3)!),
    name: _lineName(text, position.group(1)!.trim(), 'Stk.'),
    isin: _isin(text),
    securityCurrency: position.group(3),
    shares: _scaled(position.group(2)!, shareScale),
    amount: _money(total.group(1)!).abs(),
    currency: 'EUR',
    tax: _sumLabeled(text, const [
      'Kapitalertragssteuer',
      'Solidaritätszuschlag',
      'Kirchensteuer',
    ]),
  );
}

_Booking _scalable(String text) {
  if (text.contains('Rechnungsabschluss')) return _scalableInterest(text);
  if (text.contains('\nDividende') &&
      !text.contains('\nKauf ') &&
      !RegExp(r'^Kauf ', multiLine: true).hasMatch(text)) {
    return _scalableDividend(text);
  }
  final trade = RegExp(
    r'^(Kauf|Verkauf)\s+(.+?)\s+([\d.]+,\d+)\s+Stk\.',
    multiLine: true,
  ).firstMatch(text);
  final when = RegExp(
    r'Ausführung\s+(\d{2})\.(\d{2})\.(\d{4})',
  ).firstMatch(text);
  final total = RegExp(r'Total\s+([\d.]+,\d{2})\s+EUR').firstMatch(text);
  if (trade == null || when == null || total == null) {
    if (text.contains('Dividende')) return _scalableDividend(text);
    throw StatementImportException(
      'This Scalable Capital statement is missing the trade or the total.',
    );
  }
  final fee = RegExp(
    r'Ordergebühren\s+[+-]?([\d.]+,\d{2})\s+EUR',
  ).firstMatch(text);
  return _Booking(
    kind: trade.group(1) == 'Verkauf'
        ? _StatementKind.sell
        : _StatementKind.buy,
    date: _dmy(when.group(1)!, when.group(2)!, when.group(3)!),
    name: trade.group(2)!.trim(),
    isin: _isin(text),
    shares: _scaled(trade.group(3)!, shareScale),
    amount: _money(total.group(1)!).abs(),
    currency: 'EUR',
    fees: fee == null ? 0 : _money(fee.group(1)!).abs(),
  );
}

_Booking _scalableDividend(String text) {
  final name = RegExp(r'Berechtigtes Wertpapier\s+(.+)').firstMatch(text);
  final shares = RegExp(r'Berechtigte Anzahl\s+([\d.]+,\d+)').firstMatch(text);
  final when = RegExp(r'Datum\s+(\d{2})\.(\d{2})\.(\d{4})').firstMatch(text);
  final total = RegExp(r'Gesamtbetrag\s+([\d.]+,\d{2})\s+EUR').firstMatch(text);
  final ex = RegExp(r'Ex Tag\s+(\d{2})\.(\d{2})\.(\d{4})').firstMatch(text);
  final quoted = RegExp(r'Gutschrift\s+[\d.,]+\s+([A-Z]{3})').firstMatch(text);
  if (name == null || shares == null || when == null || total == null) {
    throw StatementImportException(
      'This Scalable Capital dividend is missing the security or the amount.',
    );
  }
  return _Booking(
    kind: _StatementKind.dividend,
    date: _dmy(when.group(1)!, when.group(2)!, when.group(3)!),
    exDate: ex == null ? null : _dmy(ex.group(1)!, ex.group(2)!, ex.group(3)!),
    name: name.group(1)!.trim(),
    isin: _isin(text),
    securityCurrency: quoted?.group(1) ?? 'EUR',
    shares: _scaled(shares.group(1)!, shareScale),
    amount: _money(total.group(1)!).abs(),
    currency: 'EUR',
    tax: _labeledMoney(text, 'Ausländische Quellensteuer'),
  );
}

_Booking _scalableInterest(String text) {
  final when = RegExp(
    r'Kontostand am (\d{2})\.(\d{2})\.(\d{4})',
  ).firstMatch(text);
  final credit = RegExp(r'Habenzinsen\s+([\d.]+,\d{2})\s+EUR').firstMatch(text);
  if (when == null || credit == null) {
    throw StatementImportException(
      'This Scalable Capital statement has no interest credit.',
    );
  }
  return _Booking(
    kind: _StatementKind.interest,
    date: _dmy(when.group(1)!, when.group(2)!, when.group(3)!),
    name: 'Interest',
    shares: 0,
    amount: _money(credit.group(1)!).abs(),
    currency: 'EUR',
  );
}

_Booking _ing(String text) {
  if (text.contains('Dividendengutschrift')) return _ingDividend(text);
  final isin = RegExp(
    r'ISIN \(WKN\)\s+([A-Z]{2}[A-Z0-9]{9}\d)\s+\(([A-Z0-9]+)\)',
  ).firstMatch(text);
  final title = RegExp(r'Wertpapierbezeichnung\s+(.+)').firstMatch(text);
  final shares = RegExp(r'Nominale\s+Stück\s+([\d.]+,\d+)').firstMatch(text);
  final when = RegExp(
    r'Ausführungstag[^\n]*?(\d{2})\.(\d{2})\.(\d{4})',
  ).firstMatch(text);
  final total = RegExp(
    r'Endbetrag zu Ihren (?:Lasten|Gunsten)\s+EUR\s+([\d.]+,\d{2})',
  ).firstMatch(text);
  if (isin == null ||
      title == null ||
      shares == null ||
      when == null ||
      total == null) {
    throw StatementImportException(
      'This ING statement is missing the security, the shares, or the amount.',
    );
  }
  final lines = text.split('\n');
  final index = lines.indexWhere(
    (line) => line.contains('Wertpapierbezeichnung'),
  );
  final next = index >= 0 && index + 1 < lines.length
      ? lines[index + 1].trim()
      : '';
  final name = next.startsWith('Nominale') || next.isEmpty
      ? title.group(1)!.trim()
      : '${title.group(1)!.trim()} $next';
  final sale = text.contains('Wertpapierabrechnung Verkauf');
  return _Booking(
    kind: sale ? _StatementKind.sell : _StatementKind.buy,
    date: _dmy(when.group(1)!, when.group(2)!, when.group(3)!),
    name: name,
    isin: isin.group(1),
    wkn: isin.group(2),
    shares: _scaled(shares.group(1)!, shareScale),
    amount: _money(total.group(1)!).abs(),
    currency: 'EUR',
    fees: _labeledMoney(text, 'Provision'),
  );
}

_Booking _ingDividend(String text) {
  final isin = RegExp(
    r'ISIN \(WKN\)\s+([A-Z]{2}[A-Z0-9]{9}\d)\s+\(([A-Z0-9]+)\)',
  ).firstMatch(text);
  final title = RegExp(r'Wertpapierbezeichnung\s+(.+)').firstMatch(text);
  final shares = RegExp(r'Nominale\s+([\d.]+,\d+)\s+Stück').firstMatch(text);
  final when = RegExp(r'Zahltag\s+(\d{2})\.(\d{2})\.(\d{4})').firstMatch(text);
  final ex = RegExp(r'Ex-Tag\s+(\d{2})\.(\d{2})\.(\d{4})').firstMatch(text);
  final total = RegExp(
    r'Gesamtbetrag zu Ihren Gunsten\s+EUR\s+([\d.]+,\d{2})',
  ).firstMatch(text);
  if (isin == null ||
      title == null ||
      shares == null ||
      when == null ||
      total == null) {
    throw StatementImportException(
      'This ING dividend is missing the security or the amount.',
    );
  }
  final lines = text.split('\n');
  final index = lines.indexWhere(
    (line) => line.contains('Wertpapierbezeichnung'),
  );
  final next = index >= 0 && index + 1 < lines.length
      ? lines[index + 1].trim()
      : '';
  final name = next.isEmpty || next.startsWith('Nominale')
      ? title.group(1)!.trim()
      : '${title.group(1)!.trim()} $next';
  final foreign = RegExp(r'\(EUR\s+([\d.]+,\d{2})\)').firstMatch(text);
  final tax =
      (foreign == null ? 0 : _money(foreign.group(1)!).abs()) +
      _amountAfter(text, 'Kapitalertragsteuer') +
      _amountAfter(text, 'Solidaritätszuschlag');
  final quoted = RegExp(r'Brutto\s+([A-Z]{3})').firstMatch(text);
  return _Booking(
    kind: _StatementKind.dividend,
    date: _dmy(when.group(1)!, when.group(2)!, when.group(3)!),
    exDate: ex == null ? null : _dmy(ex.group(1)!, ex.group(2)!, ex.group(3)!),
    name: name,
    isin: isin.group(1),
    wkn: isin.group(2),
    securityCurrency: quoted?.group(1) ?? 'EUR',
    shares: _scaled(shares.group(1)!, shareScale),
    amount: _money(total.group(1)!).abs(),
    currency: 'EUR',
    tax: tax,
  );
}

_Booking _dkb(String text) {
  if (text.contains('Zinsgutschrift') ||
      text.contains('Dividendengutschrift')) {
    return _dkbIncome(text);
  }
  final row = RegExp(
    r'^EUR\s+([\d.]+,\d{2})\s+(.+?)\s+([A-Z]{2}[A-Z0-9]{9}\d)\s+\(([A-Z0-9]+)\)',
    multiLine: true,
  ).firstMatch(text);
  final when = RegExp(
    r'Schlusstag[^\n]*?(\d{2})\.(\d{2})\.(\d{4})',
  ).firstMatch(text);
  final total = RegExp(
    r'Ausmachender Betrag\s+([\d.]+,\d{2})[+-]?\s+EUR',
  ).firstMatch(text);
  if (row == null || when == null || total == null) {
    throw StatementImportException(
      'This DKB statement is missing the security or the amount.',
    );
  }
  final lines = text.split('\n');
  final index = lines.indexWhere((line) => line.contains(row.group(3)!));
  final next = index >= 0 && index + 1 < lines.length
      ? lines[index + 1].trim()
      : '';
  final name = next.startsWith('Börse') || next.isEmpty
      ? row.group(2)!.trim()
      : '${row.group(2)!.trim()} $next';
  final percent = RegExp(r'Ausführungskurs\s+[\d.,]+\s+%').hasMatch(text);
  final face = _money(row.group(1)!).abs();
  final shares = percent
      ? face * (shareFactor ~/ (moneyFactor * 100))
      : face * (shareFactor ~/ moneyFactor);
  final fee = RegExp(r'Provision\s+([\d.]+,\d{2})-?').firstMatch(text);
  final sale = text.contains('Abrechnung Verkauf');
  return _Booking(
    kind: sale ? _StatementKind.sell : _StatementKind.buy,
    date: _dmy(when.group(1)!, when.group(2)!, when.group(3)!),
    name: name,
    isin: row.group(3),
    wkn: row.group(4),
    shares: shares,
    amount: _money(total.group(1)!).abs(),
    currency: 'EUR',
    fees: fee == null ? 0 : _money(fee.group(1)!).abs(),
    tax: _sumPattern(
      text,
      RegExp(
        r'(?:Kapitalertragsteuer|Solidaritätszuschlag|Kirchensteuer)\s+[^\n]*?([\d.]+,\d{2})-\s+EUR',
      ),
    ),
  );
}

_Booking _dkbIncome(String text) {
  final row = RegExp(
    r'^EUR\s+([\d.]+,\d{2})\s+(.+?)\s+([A-Z]{2}[A-Z0-9]{9}\d)\s+\(([A-Z0-9]+)\)',
    multiLine: true,
  ).firstMatch(text);
  final when = RegExp(
    r'Zahlbarkeitstag\s+(\d{2})\.(\d{2})\.(\d{4})',
  ).firstMatch(text);
  final total = RegExp(
    r'Ausmachender Betrag\s+([\d.]+,\d{2})[+-]?\s+EUR',
  ).firstMatch(text);
  if (row == null || when == null || total == null) {
    throw StatementImportException(
      'This DKB credit is missing the security or the amount.',
    );
  }
  final lines = text.split('\n');
  final index = lines.indexWhere((line) => line.contains(row.group(3)!));
  final next = index >= 0 && index + 1 < lines.length
      ? lines[index + 1].trim()
      : '';
  final name = next.isEmpty || next.startsWith('Zahlbarkeitstag')
      ? row.group(2)!.trim()
      : '${row.group(2)!.trim()} $next';
  final face = _money(row.group(1)!).abs();
  return _Booking(
    kind: _StatementKind.dividend,
    date: _dmy(when.group(1)!, when.group(2)!, when.group(3)!),
    name: name,
    isin: row.group(3),
    wkn: row.group(4),
    shares: face * (shareFactor ~/ (moneyFactor * 100)),
    amount: _money(total.group(1)!).abs(),
    currency: 'EUR',
    tax: _sumPattern(
      text,
      RegExp(
        r'(?:Kapitalertragsteuer|Solidaritätszuschlag|Kirchensteuer)\s+[^\n]*?([\d.]+,\d{2})-\s+EUR',
      ),
    ),
  );
}

_Booking _consors(String text) {
  if (text.contains('DIVIDENDENGUTSCHRIFT')) return _consorsDividend(text);
  final when = RegExp(
    r'(KAUF|VERKAUF) AM (\d{2})\.(\d{2})\.(\d{4})',
  ).firstMatch(text);
  final security = RegExp(
    r'^(.+?)\s+([A-Z0-9]{6})\s+([A-Z]{2}[A-Z0-9]{9}\d)\s*$',
    multiLine: true,
  ).firstMatch(text);
  final shares = RegExp(
    r'^ST\s+([\d.]+,\d+)',
    multiLine: true,
  ).firstMatch(text);
  final total = RegExp(
    r'Wert\s+\d{2}\.\d{2}\.\d{4}\s+EUR\s+([\d.]+,\d{2})',
    caseSensitive: false,
  ).firstMatch(text);
  if (when == null || security == null || shares == null || total == null) {
    throw StatementImportException(
      'This Consorsbank statement is missing the trade, the shares, or the amount.',
    );
  }
  return _Booking(
    kind: when.group(1) == 'VERKAUF' ? _StatementKind.sell : _StatementKind.buy,
    date: _dmy(when.group(2)!, when.group(3)!, when.group(4)!),
    name: security.group(1)!.trim(),
    wkn: security.group(2),
    isin: security.group(3),
    shares: _scaled(shares.group(1)!, shareScale),
    amount: _money(total.group(1)!).abs(),
    currency: 'EUR',
    fees: _sumPattern(
      text,
      RegExp(
        r'(?:Börsenplatzgebühr|Handelsentgelt|Provision|Grundgebühr)\s+EUR\s+([\d.]+,\d{2})',
      ),
    ),
    tax: _sumPattern(
      text,
      RegExp(r'(?:KAPST|KIST|SOLZ)\s+[\d.,]+\s*%\s+EUR\s+([\d.]+,\d{2})'),
    ),
  );
}

_Booking _consorsDividend(String text) {
  final when = RegExp(r'(\d{2})\.(\d{2})\.(\d{4})').firstMatch(text);
  final shares = RegExp(r'ST\s+([\d.]+,\d+)').firstMatch(text);
  final wkn = RegExp(r'WKN:\s*([A-Z0-9]+)').firstMatch(text);
  final total = RegExp(
    r'WERT\s+\d{2}\.\d{2}\.\d{4}\s+EUR\s+([\d.]+,\d{2})',
  ).firstMatch(text);
  if (when == null || shares == null || total == null) {
    throw StatementImportException(
      'This Consorsbank dividend is missing the shares or the amount.',
    );
  }
  final names = RegExp(r'^\s{2,}([A-Z][^\n]+)$', multiLine: true)
      .allMatches(text)
      .map((match) => match.group(1)!.trim())
      .where((line) => line.length > 3)
      .take(2)
      .toList();
  return _Booking(
    kind: _StatementKind.dividend,
    date: _dmy(when.group(1)!, when.group(2)!, when.group(3)!),
    exDate: _dmy(when.group(1)!, when.group(2)!, when.group(3)!),
    name: names.isEmpty ? (wkn?.group(1) ?? 'Dividend') : names.join(' '),
    wkn: wkn?.group(1),
    shares: _scaled(shares.group(1)!, shareScale),
    amount: _money(total.group(1)!).abs(),
    currency: 'EUR',
    tax: _sumPattern(
      text,
      RegExp(r'(?:KAPST|SOLZ|KIST)\s+[\d.,]+\s*%\s+EUR\s+([\d.]+,\d{2})'),
    ),
  );
}

_Booking _flatex(String text) {
  if (text.contains('Ertragsmitteilung')) return _flatexDividend(text);
  final security = RegExp(
    r'(Kauf|Verkauf)\s+(.+?)\s+\(([A-Z]{2}[A-Z0-9]{9}\d)/([A-Z0-9]+)\)',
  ).firstMatch(text);
  final shares = RegExp(r'(\d+(?:,\d+)?)\s+St\.').firstMatch(text);
  final when = RegExp(
    r'Handelstag\s+(\d{2})\.(\d{2})\.(\d{4})',
  ).firstMatch(text);
  final total = RegExp(
    r'Endbetrag\s*:\s*(-?[\d.]+,\d{2})\s+EUR',
  ).firstMatch(text);
  if (security == null || shares == null || when == null || total == null) {
    throw StatementImportException(
      'This flatex statement is missing the trade or the amount.',
    );
  }
  final provision = RegExp(
    r'Provision\s*:\s*([\d.]+,\d{2})\s+EUR',
  ).firstMatch(text);
  final foreign = RegExp(
    r'Fremde Spesen\s*:\s*([\d.]+,\d{2})\s+EUR',
  ).firstMatch(text);
  final fees =
      (provision == null ? 0 : _money(provision.group(1)!).abs()) +
      (foreign == null ? 0 : _money(foreign.group(1)!).abs());
  return _Booking(
    kind: security.group(1) == 'Verkauf'
        ? _StatementKind.sell
        : _StatementKind.buy,
    date: _dmy(when.group(1)!, when.group(2)!, when.group(3)!),
    name: security.group(2)!.trim(),
    isin: security.group(3),
    wkn: security.group(4),
    shares: _scaled(shares.group(1)!, shareScale),
    amount: _money(total.group(1)!).abs(),
    currency: 'EUR',
    fees: fees,
  );
}

_Booking _flatexDividend(String text) {
  final security = RegExp(
    r'([A-Z][A-Z0-9 .]+?)\s*\(([A-Z]{2}[A-Z0-9]{9}\d)/([A-Z0-9]+)\)',
  ).firstMatch(text);
  final shares = RegExp(r'St\.\s*:\s*([\d.]+,\d+)').firstMatch(text);
  final when = RegExp(
    r'Valuta\s*:\s*(\d{2})\.(\d{2})\.(\d{4})',
  ).firstMatch(text);
  final ex = RegExp(r'Extag\s*:\s*(\d{2})\.(\d{2})\.(\d{4})').firstMatch(text);
  final total = RegExp(
    r'Endbetrag\s*:\s*(-?[\d.]+,\d{2})\s+EUR',
  ).firstMatch(text);
  if (security == null || shares == null || when == null || total == null) {
    throw StatementImportException(
      'This flatex distribution is missing the security or the amount.',
    );
  }
  return _Booking(
    kind: _StatementKind.dividend,
    date: _dmy(when.group(1)!, when.group(2)!, when.group(3)!),
    exDate: ex == null ? null : _dmy(ex.group(1)!, ex.group(2)!, ex.group(3)!),
    name: security.group(1)!.trim(),
    isin: security.group(2),
    wkn: security.group(3),
    shares: _scaled(shares.group(1)!, shareScale),
    amount: _money(total.group(1)!).abs(),
    currency: 'EUR',
  );
}

_Booking _comdirect(String text) {
  final kind = _kind(text);
  final settlement = _settlement(text, kind);
  return _Booking(
    kind: kind,
    date: _statementDate(text),
    name: _securityName(text, _isin(text)),
    isin: _isin(text),
    shares: _shares(text),
    amount: settlement.amount,
    currency: settlement.currency,
    tax: settlement.tax,
  );
}

DateTime _dmy(String day, String month, String year) {
  return DateTime.utc(int.parse(year), int.parse(month), int.parse(day));
}

String _lineName(String text, String first, String marker) {
  final after = text
      .split('\n')
      .skipWhile((line) => !line.contains(marker))
      .skip(1);
  final extra = after.isEmpty ? '' : after.first.trim();
  if (extra.isEmpty || _isin(extra) != null) return first;
  return '$first $extra';
}

int _sumPattern(String text, RegExp pattern) {
  var total = 0;
  for (final match in pattern.allMatches(text)) {
    total += _money(match.group(1)!).abs();
  }
  return total;
}

int _sumLabeled(String text, List<String> labels) {
  var total = 0;
  for (final label in labels) {
    total += _sumPattern(
      text,
      RegExp('${RegExp.escape(label)}\\s+[+-]?([\\d.]+,\\d+)\\s+EUR'),
    );
  }
  return total;
}

int _labeledMoney(String text, String label) {
  final match = RegExp(
    '${RegExp.escape(label)}\\s+(?:EUR\\s+)?[+-]?([\\d.]+,\\d{2})',
  ).firstMatch(text);
  if (match == null) return 0;
  return _money(match.group(1)!).abs();
}

int _amountAfter(String text, String label) {
  final match = RegExp(
    '${RegExp.escape(label)}[^\\n]*?EUR\\s+([\\d.]+,\\d{2})',
  ).firstMatch(text);
  if (match == null) return 0;
  return _money(match.group(1)!).abs();
}

/// Extracts text from a PDF and books the statement into [client].
void importBrokerPdf(Client client, List<int> bytes) {
  importBrokerStatement(client, extractPdfText(bytes));
}

/// Text drawn by PDF text operators, inflating FlateDecode streams.
String extractPdfText(List<int> bytes) {
  if (bytes.length < 5 || latin1.decode(bytes.sublist(0, 5)) != '%PDF-') {
    throw StatementImportException('That file is not a PDF.');
  }
  final buffer = StringBuffer();
  final mark = latin1.encode('stream');
  var cursor = 0;
  while (cursor < bytes.length) {
    final at = _indexOf(bytes, mark, cursor);
    if (at < 0) break;
    var contentStart = at + mark.length;
    if (contentStart < bytes.length && bytes[contentStart] == 0x0d) {
      contentStart++;
    }
    if (contentStart < bytes.length && bytes[contentStart] == 0x0a) {
      contentStart++;
    }
    final length = _lengthBefore(bytes, at);
    final end = _indexOf(bytes, latin1.encode('endstream'), contentStart);
    if (end < 0) break;
    var data = length != null && contentStart + length <= end
        ? bytes.sublist(contentStart, contentStart + length)
        : bytes.sublist(contentStart, end);
    if (_flateBefore(bytes, at)) {
      try {
        data = const ZLibDecoder().decodeBytes(data);
      } on Object {
        // Keep the raw bytes when the stream is not a zlib payload.
      }
    }
    final piece = _operators(data);
    if (piece.isNotEmpty) buffer.writeln(piece);
    cursor = end + 'endstream'.length;
  }
  final text = buffer.toString().trim();
  if (text.isEmpty) {
    throw StatementImportException(
      'No text could be read from that PDF. A scanned statement needs a text layer.',
    );
  }
  return text;
}

/// A one-page PDF whose text operators contain [text]. Used to test extraction.
Uint8List statementPdf(String text, {bool compress = true}) {
  final commands = StringBuffer('BT /F1 9 Tf 40 800 Td\n');
  for (final line in text.split('\n')) {
    commands.writeln('(${_pdfEscape(line)}) Tj');
    commands.writeln('0 -12 Td');
  }
  commands.write('ET');
  final plain = latin1.encode(commands.toString());
  final payload = compress ? const ZLibEncoder().encode(plain) : plain;
  final filter = compress ? ' /Filter /FlateDecode' : '';
  final body = latin1.encode(
    '%PDF-1.4\n'
    '1 0 obj\n'
    '<< /Length ${payload.length}$filter >>\n'
    'stream\n',
  );
  final tail = latin1.encode('\nendstream\nendobj\n%%EOF\n');
  return Uint8List.fromList([...body, ...payload, ...tail]);
}

enum _StatementKind { buy, sell, dividend, interest, fee }

_StatementKind _kind(String text) {
  if (text.contains('Wertpapierkauf') || text.contains('Wertpapier-Kauf')) {
    return _StatementKind.buy;
  }
  if (text.contains('Wertpapierverkauf') ||
      text.contains('Wertpapier-Verkauf')) {
    return _StatementKind.sell;
  }
  if (text.contains('Dividendengutschrift') ||
      RegExp(r'\bDividende\b').hasMatch(text)) {
    return _StatementKind.dividend;
  }
  throw StatementImportException(
    'This statement is not a purchase, sale, or dividend Folio can read.',
  );
}

String? _isin(String text) {
  final match = RegExp(r'\b([A-Z]{2}[A-Z0-9]{9}\d)\b').firstMatch(text);
  return match?.group(1);
}

String _securityName(String text, String? isin) {
  final marked = RegExp(
    r'Wertpapier-Bezeichnung[^\n]*\n+\s*([^\n]+)',
  ).firstMatch(text);
  if (marked != null) {
    final line = marked.group(1)!.trim();
    final name = line.split(RegExp(r'\s{2,}')).first.trim();
    if (name.isNotEmpty && name != isin) return name;
  }
  return isin ?? 'Statement security';
}

DateTime _statementDate(String text) {
  final tradeDay = RegExp(
    r'Geschäftstag\s*:\s*(\d{2})\.(\d{2})\.(\d{4})',
  ).firstMatch(text);
  if (tradeDay != null) {
    return _dmy(tradeDay.group(1)!, tradeDay.group(2)!, tradeDay.group(3)!);
  }
  final valuta = RegExp(
    r'Valuta[\s\S]{0,240}?(\d{2})\.(\d{2})\.(\d{4})',
  ).firstMatch(text);
  final any = RegExp(r'(\d{2})\.(\d{2})\.(\d{4})').firstMatch(text);
  final match = valuta ?? any;
  if (match == null) {
    throw StatementImportException('The statement has no date.');
  }
  return DateTime.utc(
    int.parse(match.group(3)!),
    int.parse(match.group(2)!),
    int.parse(match.group(1)!),
  );
}

int _shares(String text) {
  final summary = RegExp(
    r'Zusammenfassung[\s\S]{0,500}?St\.\s+([\d.,]+)',
  ).firstMatch(text);
  final explicit =
      summary ??
      RegExp(r'\bSt\.\s+([\d.,]+)').firstMatch(text) ??
      RegExp(r'\bSTK\s+([\d.,]+)').firstMatch(text);
  if (explicit == null) return 0;
  return _scaled(explicit.group(1)!, shareScale);
}

({int amount, String currency, int tax}) _settlement(
  String text,
  _StatementKind kind,
) {
  final gunsten = RegExp(
    r'Zu Ihren Gunsten[\s\S]{0,240}?([A-Z]{3})\s+([\d.]+,\d{2})',
  ).firstMatch(text);
  final lasten = RegExp(
    r'Zu Ihren Lasten[\s\S]{0,240}?([A-Z]{3})\s+([\d.]+,\d{2})',
  ).firstMatch(text);
  final match = kind == _StatementKind.buy
      ? (lasten ?? gunsten)
      : (gunsten ?? lasten);
  if (match == null) {
    throw StatementImportException('The statement has no settlement amount.');
  }
  final currency = match.group(1)!;
  final amount = _scaled(match.group(2)!, moneyScale);
  var tax = 0;
  if (kind == _StatementKind.dividend) {
    final gross = RegExp(
      r'Bruttobetrag:[\s\S]{0,80}?([A-Z]{3})\s+([\d.]+,\d{2})',
    ).firstMatch(text);
    final net = RegExp(
      r'Ausmachender Betrag[\s\S]{0,80}?([A-Z]{3})\s+([\d.]+,\d{2})',
    ).firstMatch(text);
    if (gross != null &&
        net != null &&
        gross.group(1) == net.group(1) &&
        gross.group(1) == currency) {
      final gap =
          _scaled(gross.group(2)!, moneyScale) -
          _scaled(net.group(2)!, moneyScale);
      if (gap > 0) tax = gap;
    }
  }
  return (amount: amount, currency: currency, tax: tax);
}

int _money(String raw) {
  var text = raw.trim();
  var negative = text.startsWith('-');
  if (negative) text = text.substring(1);
  if (text.endsWith('-')) {
    negative = true;
    text = text.substring(0, text.length - 1);
  }
  final value = _scaled(text, moneyScale);
  return negative ? -value : value;
}

int _scaled(String raw, int scale) {
  var text = raw.trim().replaceAll(' ', '');
  if (text.contains(',') && text.contains('.')) {
    text = text.replaceAll('.', '').replaceAll(',', '.');
  } else if (text.contains(',')) {
    text = text.replaceAll(',', '.');
  }
  return parseScaled(text, scale);
}

Account _account(Client client, String currency) {
  for (final account in client.accounts) {
    if (account.currency == currency) return account;
  }
  return addAccount(client, name: 'Statement cash', currency: currency);
}

Portfolio _portfolio(Client client, Account account) {
  for (final portfolio in client.portfolios) {
    if (portfolio.referenceAccountId == account.uuid) return portfolio;
  }
  if (client.portfolios.isNotEmpty) return client.portfolios.first;
  return addPortfolio(
    client,
    name: 'Statement portfolio',
    referenceAccountId: account.uuid,
  );
}

String _operators(List<int> data) {
  final source = latin1.decode(data, allowInvalid: true);
  final lines = <String>[];
  final pattern = RegExp(r'\((?:\\.|[^\\)])*\)\s*Tj');
  for (final match in pattern.allMatches(source)) {
    final raw = match.group(0)!;
    final open = raw.indexOf('(');
    final close = raw.lastIndexOf(')');
    if (open < 0 || close <= open) continue;
    lines.add(_unescape(raw.substring(open + 1, close)));
  }
  return lines.join('\n');
}

String _unescape(String value) {
  final out = StringBuffer();
  for (var i = 0; i < value.length; i++) {
    final char = value[i];
    if (char != '\\' || i + 1 >= value.length) {
      out.write(char);
      continue;
    }
    final next = value[++i];
    switch (next) {
      case 'n':
        out.write('\n');
      case 'r':
        out.write('\r');
      case 't':
        out.write('\t');
      case '(':
      case ')':
      case '\\':
        out.write(next);
      default:
        out.write(next);
    }
  }
  return out.toString();
}

String _pdfEscape(String value) =>
    value.replaceAll('\\', r'\\').replaceAll('(', r'\(').replaceAll(')', r'\)');

int? _lengthBefore(List<int> bytes, int streamAt) {
  final from = streamAt > 400 ? streamAt - 400 : 0;
  final dict = latin1.decode(bytes.sublist(from, streamAt));
  final match = RegExp(r'/Length\s+(\d+)').allMatches(dict).lastOrNull;
  if (match == null) return null;
  return int.tryParse(match.group(1)!);
}

bool _flateBefore(List<int> bytes, int streamAt) {
  final from = streamAt > 400 ? streamAt - 400 : 0;
  final dict = latin1.decode(bytes.sublist(from, streamAt));
  return dict.contains('FlateDecode');
}

int _indexOf(List<int> bytes, List<int> needle, int start) {
  if (needle.isEmpty || start >= bytes.length) return -1;
  for (var i = start; i <= bytes.length - needle.length; i++) {
    var found = true;
    for (var j = 0; j < needle.length; j++) {
      if (bytes[i + j] != needle[j]) {
        found = false;
        break;
      }
    }
    if (found) return i;
  }
  return -1;
}
