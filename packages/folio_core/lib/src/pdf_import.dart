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
/// DKB, Consorsbank, flatex, Commerzbank, Deutsche Bank, Postbank, onvista,
/// Baader Bank, DAB, GENO Broker, Tradegate, Revolut, and Swissquote
/// (including Yuh), PostFinance, UBS, neon, DEGIRO, and Saxo each have a reader. A statement can
/// book more than one trade. Scanned pages with no text are left unread.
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
  final bookings = _parseStatement(body);
  if (bookings.isEmpty) {
    throw StatementImportException(
      'This statement is not a purchase, sale, or dividend Folio can read.',
    );
  }
  for (final booking in bookings) {
    _book(client, booking);
  }
}

void _book(Client client, _Booking booking) {
  final delivery =
      booking.kind == _StatementKind.deliveryIn ||
      booking.kind == _StatementKind.deliveryOut;
  final cash =
      booking.kind == _StatementKind.interest ||
      booking.kind == _StatementKind.fee ||
      booking.kind == _StatementKind.tax ||
      booking.kind == _StatementKind.taxRefund ||
      booking.kind == _StatementKind.deposit ||
      booking.kind == _StatementKind.removal;
  if (booking.amount < 0 || (booking.amount == 0 && !delivery)) {
    throw StatementImportException('The statement amount is missing.');
  }
  final identified = booking.isin != null || booking.wkn != null;
  final security = delivery || !cash || identified
      ? _statementSecurity(client, booking)
      : null;
  if (delivery) {
    addDelivery(
      client,
      portfolio: _portfolio(client, _account(client, booking.currency)),
      security: security!,
      type: booking.kind == _StatementKind.deliveryIn
          ? PortfolioTransactionType.deliveryInbound
          : PortfolioTransactionType.deliveryOutbound,
      date: booking.date,
      shares: booking.shares,
      amount: booking.amount,
      currency: booking.currency,
      taxes: booking.tax,
      fees: booking.fees,
      note: 'Imported statement',
    );
    return;
  }
  final account = _account(client, booking.currency);
  if (cash) {
    addCashTransaction(
      client,
      account: account,
      type: switch (booking.kind) {
        _StatementKind.fee => AccountTransactionType.fees,
        _StatementKind.tax => AccountTransactionType.taxes,
        _StatementKind.taxRefund => AccountTransactionType.taxRefund,
        _StatementKind.deposit => AccountTransactionType.deposit,
        _StatementKind.removal => AccountTransactionType.removal,
        _ => AccountTransactionType.interest,
      },
      date: booking.date,
      amount: booking.amount,
      security: security,
      shares: security == null ? 0 : booking.shares,
      tax: booking.tax,
      fee: booking.fees,
      note: booking.note ?? 'Imported statement',
      gross: booking.gross,
    );
    return;
  }
  final held = security!;
  if (booking.kind == _StatementKind.dividend) {
    addCashTransaction(
      client,
      account: account,
      type: AccountTransactionType.dividends,
      date: booking.date,
      amount: booking.amount,
      security: held,
      shares: booking.shares,
      exDate: booking.exDate,
      tax: booking.tax,
      fee: booking.fees,
      note: booking.note ?? 'Imported statement',
      gross: booking.gross,
    );
    return;
  }
  if (booking.shares <= 0) {
    throw StatementImportException(
      'The statement does not say how many shares were traded.',
    );
  }
  if (held.currency != account.currency && booking.gross == null) {
    throw StatementImportException(
      '${held.label} is in ${held.currency}, and this statement settles in ${account.currency}.',
    );
  }
  addTrade(
    client,
    portfolio: _portfolio(client, account),
    account: account,
    security: held,
    type: booking.kind == _StatementKind.buy
        ? PortfolioTransactionType.buy
        : PortfolioTransactionType.sell,
    date: booking.date,
    shares: booking.shares,
    amount: booking.amount,
    fees: booking.fees,
    taxes: booking.tax,
    note: booking.note ?? 'Imported statement',
    gross: booking.gross,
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
    this.ticker,
    this.securityCurrency,
    this.exDate,
    this.fees = 0,
    this.tax = 0,
    this.note,
    this.gross,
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
  final String? ticker;
  final DateTime? exDate;
  final int fees;
  final int tax;
  final String? note;
  final TransactionUnit? gross;

  String get securityCurrencyOrSettlement => securityCurrency ?? currency;
}

List<_Booking> _parseStatement(String text) {
  if (text.contains('TRADE REPUBLIC')) {
    if (text.contains('KONTOAUSZUG')) return _tradeRepublicStatement(text);
    return [_tradeRepublic(text)];
  }
  if (text.contains('www.degiro.de') || text.contains('flatexDEGIRO')) {
    return _degiro(text);
  }
  if (text.contains('Saxo Bank')) {
    if (text.contains('Cash Transfer Detail Report')) {
      return [_saxoCashTransfer(text)];
    }
    if (text.contains('Trade details')) return [_saxoTrade(text)];
  }
  if (text.contains('neon Switzerland AG')) return _neon(text);
  if (text.contains('UBS Switzerland AG')) return _ubs(text);
  if (text.contains('PostFinance AG') || text.contains('hat PostFinance')) {
    return _swissquote(text);
  }
  if (text.contains('Swissquote Bank')) return _swissquote(text);
  if (text.contains('tradegate.direct')) {
    return _tradegate(text);
  }
  if (text.contains('Revolut Trading Ltd') ||
      text.contains('Revolut Securities Europe')) {
    return [_revolutTrade(text)];
  }
  if (text.contains('Baader Bank')) return [_baader(text)];
  if (text.contains('Scalable Capital')) return [_scalable(text)];
  if (text.contains('ING-DiBa') || text.contains('ING DiBa'))
    return [_ing(text)];
  if (text.contains('Consorsbank')) return [_consors(text)];
  if (text.contains('flatex')) return [_flatex(text)];
  if (_isCommerzbank(text)) return _commerzbank(text);
  if (text.contains('Deutsche Bank')) return [_deutscheBank(text)];
  if (text.contains('Postbank') || text.contains('GENO Broker')) {
    return _depotAbrechnung(text);
  }
  if (text.contains('onvista bank') ||
      text.contains('DAB Bank') ||
      text.contains('Gattungsbezeichnung ISIN')) {
    return _gattung(text);
  }
  if (text.contains('Wertpapier Abrechnung') ||
      text.contains('Zinsgutschrift') ||
      text.startsWith('10919 Berlin') ||
      text.contains('\n10919 Berlin')) {
    return [_dkb(text)];
  }
  return [_comdirect(text)];
}

_Booking _tradeRepublic(String text) {
  if (text.contains('STEUERABRECHNUNG')) return _tradeRepublicTax(text);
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
  final tax = _sumLabeled(text, const [
    'Kapitalertragssteuer',
    'Solidaritätszuschlag',
    'Kirchensteuer',
  ]);
  final amount = _money(total.group(1)!).abs();
  return _Booking(
    kind: _StatementKind.dividend,
    date: _dmy(valuta.group(1)!, valuta.group(2)!, valuta.group(3)!),
    exDate: ex == null ? null : _dmy(ex.group(1)!, ex.group(2)!, ex.group(3)!),
    name: _lineName(text, position.group(1)!.trim(), 'Stk.'),
    isin: _isin(text),
    securityCurrency: position.group(3),
    shares: _scaled(position.group(2)!, shareScale),
    amount: amount,
    currency: 'EUR',
    tax: tax,
    gross: _tradeRepublicDividendGross(text, amount + tax),
  );
}

TransactionUnit? _tradeRepublicDividendGross(String text, int expected) {
  final foreign = RegExp(
    r'^(?:Zwischensumme|GESAMT|TOTALE|TOTAL|Sub Total) ([\d.,]+) ([A-Z]{3})$',
    multiLine: true,
  ).firstMatch(text);
  final rate = RegExp(
    r'^(?:Zwischensumme|Subtotale|Subtotal|Sous-total|Sub Total) ([\d.,]+) ([A-Z]{3})/([A-Z]{3}) ([\d.,]+) ([A-Z]{3})$',
    multiLine: true,
  ).firstMatch(text);
  if (foreign == null || rate == null) return null;
  final base = rate.group(2)!;
  final term = rate.group(3)!;
  if (foreign.group(2) != term || rate.group(5) != base || base == term) {
    return null;
  }
  return TransactionUnit(
    type: UnitType.grossValue,
    currency: base,
    amount: expected,
    forexCurrency: term,
    forexAmount: _money(foreign.group(1)!),
    exchangeRate: rate.group(1)!.replaceAll('.', '').replaceAll(',', '.'),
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
  if (text.contains('UEBERTRAG EINGANG') ||
      text.contains('UEBERTRAG AUSGANG')) {
    return _consorsTransfer(text);
  }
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

bool _isCommerzbank(String text) {
  final compact = text.replaceAll(RegExp(r'\s+'), '');
  return compact.contains('COMMERZBANK') ||
      (compact.contains('Commerzbank') &&
          text.contains('Steuerliche Behandlung'));
}

/// Puts a space back before an uppercase letter that follows a lowercase one.
String _breakSpacedWords(String token) {
  final out = StringBuffer();
  for (var i = 0; i < token.length; i++) {
    final char = token[i];
    final previous = i == 0 ? '' : token[i - 1];
    if (i > 0 && _isUpper(char) && _isLower(previous) && previous != 'ß') {
      out.write(' ');
    }
    out.write(char);
  }
  return out.toString();
}

bool _isUpper(String char) {
  final upper = char.toUpperCase();
  final lower = char.toLowerCase();
  return upper != lower && char == upper;
}

bool _isLower(String char) {
  final upper = char.toUpperCase();
  final lower = char.toLowerCase();
  return upper != lower && char == lower;
}

/// Joins runs of three or more single-character tokens. Commerzbank PDFBox
/// dumps letter-space most of the settlement.
String _collapseLetterSpacing(String text) {
  return text
      .split('\n')
      .map((line) {
        final tokens = line
            .split(RegExp(r'\s+'))
            .where((token) => token.isNotEmpty)
            .toList();
        if (tokens.length < 4) return line.trim();
        final out = StringBuffer();
        final run = StringBuffer();
        void flush() {
          if (run.isEmpty) return;
          if (out.isNotEmpty) out.write(' ');
          out.write(_breakSpacedWords(run.toString()));
          run.clear();
        }

        for (final token in tokens) {
          if (token.length == 1) {
            run.write(token);
            continue;
          }
          if (run.length >= 3) {
            flush();
          } else if (run.isNotEmpty) {
            if (out.isNotEmpty) out.write(' ');
            out.write(run.toString().split('').join(' '));
            run.clear();
          }
          if (out.isNotEmpty) out.write(' ');
          out.write(token);
        }
        if (run.length >= 3) {
          flush();
        } else if (run.isNotEmpty) {
          if (out.isNotEmpty) out.write(' ');
          out.write(run.toString().split('').join(' '));
        }
        return out.toString().trim();
      })
      .join('\n');
}

List<_Booking> _commerzbank(String text) {
  final body = _collapseLetterSpacing(text);
  if (body.contains('Steuerliche Behandlung')) {
    return [_commerzbankTax(body)];
  }
  if (body.contains('Ertragsgutschrift') ||
      body.contains('Gutschrift fälliger')) {
    return [_commerzbankDividend(body)];
  }
  final sell = body.contains('Wertpapierverkauf');
  final shares = RegExp(r'St\.\s*([\d.,]+)').firstMatch(body);
  final amount = RegExp(
    r'EUR\s+\d{2}\.\d{2}\.\d{4}\s+EUR\s+([\d.]+,\d{2})',
  ).firstMatch(body);
  final when = RegExp(
    r'Geschäftstag:?\s*(\d{2})\.(\d{2})\.(\d{4})',
  ).firstMatch(body);
  if (shares == null || amount == null || when == null) {
    throw StatementImportException(
      'This Commerzbank statement is missing the trade, the shares, or the total.',
    );
  }
  final named = _labeledName(body, 'Wertpapierkennnummer');
  return [
    _Booking(
      kind: sell ? _StatementKind.sell : _StatementKind.buy,
      date: _dmy(when.group(1)!, when.group(2)!, when.group(3)!),
      name: named.$1,
      wkn: named.$2,
      isin: named.$3 ?? _isin(body),
      shares: _scaled(shares.group(1)!, shareScale),
      amount: _money(amount.group(1)!).abs(),
      currency: 'EUR',
      fees: _sumPrefixed(body, const ['Provision']),
      tax: _sumPrefixed(body, const [
        'Kapitalertragsteuer',
        'Solidaritätszuschlag',
        'Kirchensteuer',
      ]),
    ),
  ];
}

_Booking _commerzbankDividend(String body) {
  final shares = RegExp(r'STK\s*([\d.,]+)').firstMatch(body);
  final amount = RegExp(
    r'EUR\s+\d{2}\.\d{2}\.\d{4}\s+EUR\s+([\d.]+,\d{2})',
  ).firstMatch(body);
  final when =
      RegExp(r'zahlbar ab\s*(\d{2})\.(\d{2})\.(\d{4})').firstMatch(body) ??
      RegExp(r'(\d{2})\.(\d{2})\.(\d{4})').firstMatch(body);
  final gross = RegExp(r'Bruttobetrag:\s*([A-Z]{3})').firstMatch(body);
  if (shares == null || amount == null || when == null) {
    throw StatementImportException(
      'This Commerzbank statement is missing the distribution or the total.',
    );
  }
  final named = _commerzbankDividendName(body);
  return _Booking(
    kind: _StatementKind.dividend,
    date: _dmy(when.group(1)!, when.group(2)!, when.group(3)!),
    name: named.$1,
    wkn: named.$2,
    isin: named.$3 ?? _isin(body),
    securityCurrency: gross?.group(1),
    shares: _scaled(shares.group(1)!, shareScale),
    amount: _money(amount.group(1)!).abs(),
    currency: 'EUR',
  );
}

(String, String?, String?) _commerzbankDividendName(String body) {
  final lines = body.split('\n');
  for (var i = 0; i < lines.length; i++) {
    if (!lines[i].contains('WKN/ISIN')) continue;
    String? title;
    String? tail;
    for (var j = i + 1; j < lines.length; j++) {
      final line = lines[j].trim();
      if (line.isEmpty) continue;
      final stk = RegExp(
        r'^STK\s*[\d.,]+\s+(.+?)(?:\s+[A-Z]{2}[A-Z0-9]{9}\d)?\s*$',
      ).firstMatch(line);
      if (stk != null) {
        tail = stk.group(1)!.trim();
        break;
      }
      title ??= line;
    }
    var name = [title, tail].whereType<String>().join(' ');
    String? wkn;
    final wknMatch = RegExp(r'\b([A-Z0-9]{6})\b').allMatches(name).lastOrNull;
    if (wknMatch != null) {
      wkn = wknMatch.group(1);
      name = name.replaceRange(wknMatch.start, wknMatch.end, '');
    }
    name = name
        .replaceFirst(RegExp(r'^per\d{2}\.\d{2}\.\d{4}\s*'), '')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    return (name, wkn, _isin(body));
  }
  return ('Commerzbank security', null, _isin(body));
}

/// Name, WKN, and ISIN from the lines under a designation heading.
(String, String?, String?) _labeledName(String body, String heading) {
  final lines = body.split('\n');
  for (var i = 0; i < lines.length; i++) {
    if (!lines[i].contains(heading)) continue;
    final parts = <String>[];
    for (var j = i + 1; j < lines.length && parts.length < 3; j++) {
      final line = lines[j].trim();
      if (line.isEmpty) continue;
      if (line.startsWith('Nennwert') ||
          line.startsWith('STK') ||
          line.startsWith('St.') ||
          line.startsWith('Emissionsland')) {
        break;
      }
      parts.add(line);
    }
    if (parts.isEmpty) break;
    var name = parts.join(' ');
    String? wkn;
    String? isin;
    final isinMatch = RegExp(r'\b([A-Z]{2}[A-Z0-9]{9}\d)\b').firstMatch(name);
    if (isinMatch != null) {
      isin = isinMatch.group(1);
      name = name.replaceAll(isin!, '');
    }
    final wknMatch = RegExp(r'\b([A-Z0-9]{6})\b').allMatches(name).lastOrNull;
    if (wknMatch != null) {
      wkn = wknMatch.group(1);
      name = name.replaceRange(wknMatch.start, wknMatch.end, '');
    }
    name = name.replaceAll(RegExp(r'\s+'), ' ').trim();
    return (name.isEmpty ? (isin ?? 'Commerzbank security') : name, wkn, isin);
  }
  return ('Commerzbank security', null, _isin(body));
}

_Booking _deutscheBank(String text) {
  if (text.contains('Dividendengutschrift')) return _deutscheDividend(text);
  final sell = text.contains('Verkauf von Wertpapieren');
  final header = RegExp(
    r'Wertpapierbezeichnung Seite\n(?:\d+\s+){2}\d+\s+(.+)',
  ).firstMatch(text);
  final wkn = RegExp(r'WKN\s+([A-Z0-9]{6})').firstMatch(text);
  final shares = RegExp(r'Nominal\s+ST\s+([\d.,]+)').firstMatch(text);
  final when = RegExp(
    r'Schlusstag[^\n]*?(\d{2})\.(\d{2})\.(\d{4})',
  ).firstMatch(text);
  final amount = RegExp(
    r'Buchung auf Kontonummer[^\n]*EUR\s+([\d.]+,\d{2})',
  ).firstMatch(text);
  if (header == null || shares == null || when == null || amount == null) {
    throw StatementImportException(
      'This Deutsche Bank statement is missing the trade, the shares, or the total.',
    );
  }
  return _Booking(
    kind: sell ? _StatementKind.sell : _StatementKind.buy,
    date: _dmy(when.group(1)!, when.group(2)!, when.group(3)!),
    name: header.group(1)!.trim(),
    isin: _isin(text),
    wkn: wkn?.group(1),
    shares: _scaled(shares.group(1)!, shareScale),
    amount: _money(amount.group(1)!).abs(),
    currency: 'EUR',
    fees: _sumPrefixed(text, const [
      'Provision',
      'Weitere Provision',
      'XETRA-Kosten',
    ]),
    tax: _sumPrefixed(text, const [
      'Kapitalertragsteuer',
      'Solidaritätszuschlag',
      'Kirchensteuer',
    ]),
  );
}

_Booking _deutscheDividend(String text) {
  final ids = RegExp(
    r'([\d.,]+)\s+([A-Z0-9]{6})\s+([A-Z]{2}[A-Z0-9]{9}\d)\n(.+)',
  ).firstMatch(text);
  final when = RegExp(
    r'(?:Gutschrift mit Wert|Zahlbar)\s+(\d{2})\.(\d{2})\.(\d{4})',
  ).firstMatch(text);
  final ex = RegExp(r'Ex-Tag\s+(\d{2})\.(\d{2})\.(\d{4})').firstMatch(text);
  final amount = RegExp(
    r'Gutschrift mit Wert\s+\d{2}\.\d{2}\.\d{4}\s+([\d.]+,\d{2})\s+EUR',
  ).firstMatch(text);
  final currency = RegExp(
    r'(?:Dividende|Ausschüttung) pro Stück\s+[\d.,]+\s+([A-Z]{3})',
  ).firstMatch(text);
  if (ids == null || when == null || amount == null) {
    throw StatementImportException(
      'This Deutsche Bank statement is missing the distribution or the total.',
    );
  }
  return _Booking(
    kind: _StatementKind.dividend,
    date: _dmy(when.group(1)!, when.group(2)!, when.group(3)!),
    exDate: ex == null ? null : _dmy(ex.group(1)!, ex.group(2)!, ex.group(3)!),
    name: ids.group(4)!.trim(),
    wkn: ids.group(2),
    isin: ids.group(3),
    securityCurrency: currency?.group(1),
    shares: _scaled(ids.group(1)!, shareScale),
    amount: _money(amount.group(1)!).abs(),
    currency: 'EUR',
    tax: _sumPrefixed(text, const [
      'Kapitalertragsteuer',
      'Solidaritätszuschlag',
      'Anrechenbare ausländische Quellensteuer',
    ]),
  );
}

List<_Booking> _depotAbrechnung(String text) {
  final starts = <int>[];
  for (final match in RegExp(r'^.*$', multiLine: true).allMatches(text)) {
    final line = match.group(0)!.trim();
    if (line.startsWith('Wertpapier Abrechnung') ||
        line == 'Dividendengutschrift') {
      starts.add(match.start);
    }
  }
  final bookings = <_Booking>[];
  for (var i = 0; i < starts.length; i++) {
    final end = i + 1 < starts.length ? starts[i + 1] : text.length;
    final block = text.substring(starts[i], end);
    if (!block.contains('Stück')) continue;
    bookings.add(_depotBlock(block));
  }
  if (bookings.isEmpty) {
    throw StatementImportException(
      'This depot statement has no trade or dividend Folio can read.',
    );
  }
  return bookings;
}

_Booking _depotBlock(String block) {
  final kind = block.contains('Verkauf')
      ? _StatementKind.sell
      : block.contains('Kauf')
      ? _StatementKind.buy
      : _StatementKind.dividend;
  final share = RegExp(
    r'^Stück\s+([\d.,]+)\s+(.+)$',
    multiLine: true,
  ).firstMatch(block);
  final amount = RegExp(
    r'Ausmachender Betrag\s+([\d.]+,\d{2})',
  ).firstMatch(block);
  final when = kind == _StatementKind.dividend
      ? RegExp(r'Zahlbarkeitstag\s+(\d{2})\.(\d{2})\.(\d{4})').firstMatch(block)
      : RegExp(
          r'Schlusstag/-Zeit\s+(\d{2})\.(\d{2})\.(\d{4})',
        ).firstMatch(block);
  if (share == null || amount == null || when == null) {
    throw StatementImportException(
      'This depot statement is missing the position, the shares, or the total.',
    );
  }
  final lines = block.split('\n');
  final shareAt = lines.indexWhere(
    (line) => line.trimLeft().startsWith('Stück '),
  );
  var rest = share.group(2)!.trim();
  String? isin;
  String? wkn;
  final inline = RegExp(
    r'([A-Z]{2}[A-Z0-9]{9}\d)\s+\(([A-Z0-9]{6})\)\s*$',
  ).firstMatch(rest);
  if (inline != null) {
    isin = inline.group(1);
    wkn = inline.group(2);
    rest = rest.substring(0, inline.start).trim();
  }
  final name = <String>[rest];
  for (var i = shareAt + 1; i < lines.length; i++) {
    final line = lines[i].trim();
    if (line.isEmpty) continue;
    final alone = RegExp(
      r'^([A-Z]{2}[A-Z0-9]{9}\d)\s+\(([A-Z0-9]{6})\)$',
    ).firstMatch(line);
    if (alone != null) {
      isin = alone.group(1);
      wkn = alone.group(2);
      break;
    }
    if (_stopsName(line)) break;
    name.add(line);
  }
  final ex = RegExp(r'Ex-Tag\s+(\d{2})\.(\d{2})\.(\d{4})').firstMatch(block);
  final quoted = RegExp(
    r'(?:Dividende|Ausschüttung|Ertrag) pro (?:Stück|St\.)\s+[\d.,]+\s+([A-Z]{3})',
  ).firstMatch(block);
  return _Booking(
    kind: kind,
    date: _dmy(when.group(1)!, when.group(2)!, when.group(3)!),
    exDate: kind == _StatementKind.dividend && ex != null
        ? _dmy(ex.group(1)!, ex.group(2)!, ex.group(3)!)
        : null,
    name: name.join(' ').replaceAll(RegExp(r'\s+'), ' ').trim(),
    isin: isin,
    wkn: wkn,
    securityCurrency: quoted?.group(1),
    shares: _scaled(share.group(1)!, shareScale),
    amount: _money(amount.group(1)!).abs(),
    currency: 'EUR',
    fees: _sumPrefixed(block, const [
      'Provision',
      'Abwicklungskosten',
      'Transaktionsentgelt',
      'Übertragungs-/Liefergebühr',
      'Handelsentgelt',
    ]),
    tax: _sumPrefixed(block, const [
      'Kapitalertragsteuer',
      'Solidaritätszuschlag',
      'Kirchensteuer',
      'Quellensteuer',
      'Einbehaltene Quellensteuer',
      'Verrechnete anrechenbare',
    ]),
  );
}

bool _stopsName(String line) {
  const heads = [
    'Handels-',
    'Zahlbarkeitstag',
    'Bestandsstichtag',
    'Ex-Tag',
    'Geschäftsjahr',
    'Dividende pro',
    'Market-Order',
    'Limit',
    'Schlusstag',
    'Girosammel',
    'Wertpapier',
    'Kurswert',
    'Ausführungskurs',
  ];
  return heads.any(line.startsWith);
}

List<_Booking> _gattung(String text) {
  if (text.contains('Registrierungsgebühr')) return [_onvistaFee(text)];
  final anchors = RegExp(
    'Gattungsbezeichnung ISIN',
  ).allMatches(text).map((match) => match.start).toList();
  if (anchors.isEmpty) {
    throw StatementImportException(
      'This statement is missing the security designation.',
    );
  }
  final bookings = <_Booking>[];
  for (var i = 0; i < anchors.length; i++) {
    final start = anchors[i];
    final end = i + 1 < anchors.length ? anchors[i + 1] : text.length;
    final before = text.substring(start > 500 ? start - 500 : 0, start);
    final block = text.substring(start, end);
    final kind = before.contains('verkauft')
        ? _StatementKind.sell
        : before.contains('gekauft')
        ? _StatementKind.buy
        : _StatementKind.dividend;
    bookings.add(_gattungBlock(block, kind));
  }
  return bookings;
}

_Booking _gattungBlock(String block, _StatementKind kind) {
  final lines = block.split('\n');
  String? nameLine;
  for (final line in lines.skip(1)) {
    final trimmed = line.trim();
    if (trimmed.isEmpty || trimmed.startsWith('Nominal')) continue;
    nameLine = trimmed;
    break;
  }
  if (nameLine == null) {
    throw StatementImportException(
      'This statement is missing the security name.',
    );
  }
  final isin = RegExp(r'\b([A-Z]{2}[A-Z0-9]{9}\d)\b').firstMatch(nameLine);
  final name =
      (isin == null ? nameLine : nameLine.replaceAll(isin.group(1)!, ''))
          .replaceAll(RegExp(r'\s+'), ' ')
          .trim();
  final shares = RegExp(r'STK\s+([\d.,]+)').firstMatch(block);
  final amount = RegExp(
    r'Betrag zu Ihren [^\n]*\n[^\n]*?EUR\s+([\d.]+,\d{2})',
  ).firstMatch(block);
  final tradeDay = RegExp(
    r'Handelstag\s+(\d{2})\.(\d{2})\.(\d{4})',
  ).firstMatch(block);
  final payDay = RegExp(
    r'STK\s+[\d.,]+\s+(\d{2})\.(\d{2})\.(\d{4})\s+(\d{2})\.(\d{2})\.(\d{4})',
  ).firstMatch(block);
  if (shares == null ||
      amount == null ||
      (tradeDay == null && payDay == null)) {
    throw StatementImportException(
      'This statement is missing the shares, the date, or the total.',
    );
  }
  final currency = RegExp(r'STK\s+[\d.,]+\s+([A-Z]{3})').firstMatch(block);
  final taxScope = block.split('Hinweise zur steuerlichen').first;
  final date = tradeDay != null
      ? _dmy(tradeDay.group(1)!, tradeDay.group(2)!, tradeDay.group(3)!)
      : _dmy(payDay!.group(4)!, payDay.group(5)!, payDay.group(6)!);
  return _Booking(
    kind: kind,
    date: date,
    exDate: kind == _StatementKind.dividend && payDay != null
        ? _dmy(payDay.group(1)!, payDay.group(2)!, payDay.group(3)!)
        : null,
    name: name,
    isin: isin?.group(1),
    securityCurrency: currency?.group(1),
    shares: _scaled(shares.group(1)!, shareScale),
    amount: _money(amount.group(1)!).abs(),
    currency: 'EUR',
    fees: _sumContaining(taxScope, const [
      'Orderprovision',
      'Provision',
      'Handelsplatzgebühr',
    ]),
    tax: _sumContaining(taxScope, const [
      'Kapitalertragsteuer',
      'Solidaritätszuschlag',
      'Kirchensteuer',
    ]),
  );
}

_Booking _baader(String text) {
  final head = text.split('Fortsetzung').first;
  final dividend =
      head.contains('Dividende') ||
      head.contains('Ausschüttung') ||
      head.contains('Ertrag');
  final sell = !dividend && head.contains('Verkauf');
  final isin = RegExp(r'ISIN:\s*([A-Z0-9]{12})').firstMatch(head);
  final wkn = RegExp(r'WKN:\s*([A-Z0-9]{6})').firstMatch(head);
  final nominal = RegExp(r'STK\s+([\d.,]+)\s+(.+?)\s+EUR\b').firstMatch(head);
  final trade = RegExp(
    r'Handelsdatum[^\n]*\n\s*(\d{2})\.(\d{2})\.(\d{4})',
  ).firstMatch(head);
  final pay = RegExp(r'Zahltag:\s*(\d{2})\.(\d{2})\.(\d{4})').firstMatch(head);
  final ex = RegExp(r'Ex-Tag:\s*(\d{2})\.(\d{2})\.(\d{4})').firstMatch(head);
  final amount = RegExp(
    r'Zu (?:Lasten|Gunsten)[^\n]*EUR\s+([\d.]+,\d{2})',
  ).firstMatch(head);
  final when = trade ?? pay;
  if (nominal == null || amount == null || when == null || isin == null) {
    throw StatementImportException(
      'This Baader Bank statement is missing the position, the shares, or the total.',
    );
  }
  final lines = head.split('\n');
  final at = lines.indexWhere((line) => line.contains('STK '));
  final name = <String>[nominal.group(2)!.trim()];
  if (at >= 0) {
    for (var i = at + 1; i < lines.length; i++) {
      final line = lines[i].trim();
      if (line.isEmpty) continue;
      if (_stopsName(line) ||
          line.startsWith('Auftrag') ||
          line.startsWith('Art ') ||
          line.startsWith('Brutto') ||
          line.startsWith('Zahlungszeitraum')) {
        break;
      }
      name.add(line);
      break;
    }
  }
  return _Booking(
    kind: dividend
        ? _StatementKind.dividend
        : sell
        ? _StatementKind.sell
        : _StatementKind.buy,
    date: _dmy(when.group(1)!, when.group(2)!, when.group(3)!),
    exDate: dividend && ex != null
        ? _dmy(ex.group(1)!, ex.group(2)!, ex.group(3)!)
        : null,
    name: name.join(' ').replaceAll(RegExp(r'\s+'), ' ').trim(),
    isin: isin.group(1),
    wkn: wkn?.group(1),
    shares: _scaled(nominal.group(1)!, shareScale),
    amount: _money(amount.group(1)!).abs(),
    currency: 'EUR',
    fees: dividend ? 0 : _sumPrefixed(head, const ['Provision']),
    tax: _sumPrefixed(head, const [
      'Kapitalertragsteuer',
      'Kirchensteuer',
      'Solidaritätszuschlag',
      'Quellensteuer',
    ]),
  );
}

int _sumContaining(String text, List<String> labels) {
  var total = 0;
  for (final raw in text.split('\n')) {
    final line = raw.trim();
    if (line.contains('pflichtige') ||
        line.startsWith('Berechnungsgrundlage') ||
        line.startsWith('Bemessungsgrundlage') ||
        line.startsWith('im laufenden Jahr')) {
      continue;
    }
    if (!labels.any(line.contains)) continue;
    total += _lastMoney(line);
  }
  return total;
}

int _sumPrefixed(String text, List<String> prefixes) {
  final lines = text.split('\n').map((line) => line.trim()).toList();
  var total = 0;
  for (var i = 0; i < lines.length; i++) {
    final line = lines[i];
    if (line.contains('pflichtige') ||
        line.startsWith('Berechnungsgrundlage') ||
        line.startsWith('Bemessungsgrundlage')) {
      continue;
    }
    if (!prefixes.any(line.startsWith)) continue;
    if (RegExp(r'[\d.]+,\d{2}(?!\d)').hasMatch(line)) {
      total += _lastMoney(line);
    } else if (i + 1 < lines.length) {
      total += _lastMoney(lines[i + 1]);
    }
  }
  return total;
}

int _lastMoney(String line) {
  final matches = RegExp(r'([\d.]+,\d{2})(?!\d)').allMatches(line).toList();
  if (matches.isEmpty) return 0;
  return _money(matches.last.group(1)!).abs();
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

enum _StatementKind {
  buy,
  sell,
  dividend,
  interest,
  fee,
  tax,
  taxRefund,
  deposit,
  removal,
  deliveryIn,
  deliveryOut,
}

Security _statementSecurity(Client client, _Booking booking) {
  final isin = booking.isin;
  final wkn = booking.wkn;
  for (final security in client.securities) {
    if (isin != null && security.isin == isin) return security;
    if (isin == null && wkn != null && security.wkn == wkn) return security;
  }
  return addSecurity(
    client,
    name: booking.name,
    currency: booking.securityCurrencyOrSettlement,
    isin: isin,
    wkn: wkn,
    tickerSymbol: booking.ticker,
  );
}

List<_Booking> _degiro(String text) {
  if (text.contains('Dividend note')) return [_degiroDividend(text)];
  if (text.contains('Transaktionsübersicht') ||
      text.contains('Transaktionsuebersicht')) {
    return _degiroOverview(text);
  }
  if (text.contains('Kontoauszug')) return _degiroDeposits(text);
  throw StatementImportException(
    'This DEGIRO statement is not a dividend note, a transaction overview, or an account statement.',
  );
}

List<_Booking> _degiroOverview(String text) {
  final rows = RegExp(
    r'^(\d{2})-(\d{2})-(\d{4}) (\d{2}):(\d{2}) (.+?) ([A-Z]{2}[A-Z0-9]{9}[0-9]) [A-Z0-9]{3,4} (-?[\d.,]+)((?: [A-Z]{3} -?[\d.,]+)+)$',
    multiLine: true,
  ).allMatches(text);
  if (rows.isEmpty) {
    throw StatementImportException(
      'This DEGIRO transaction overview has no trades.',
    );
  }
  return [for (final row in rows) _degiroOverviewRow(row)];
}

_Booking _degiroOverviewRow(RegExpMatch row) {
  final pairs = RegExp(
    r'([A-Z]{3}) (-?[\d.,]+)',
  ).allMatches(row.group(9)!).toList();
  if (pairs.length < 4) {
    throw StatementImportException('This DEGIRO trade is missing the amount.');
  }
  final total = pairs.last;
  final amount = _scaled(total.group(2)!, moneyScale).abs();
  final sell = row.group(8)!.startsWith('-');
  final fee = pairs.length >= 5
      ? _scaled(pairs[pairs.length - 2].group(2)!, moneyScale).abs()
      : 0;
  return _Booking(
    kind: amount == 0
        ? (sell ? _StatementKind.deliveryOut : _StatementKind.deliveryIn)
        : (sell ? _StatementKind.sell : _StatementKind.buy),
    date: DateTime.utc(
      int.parse(row.group(3)!),
      int.parse(row.group(2)!),
      int.parse(row.group(1)!),
      int.parse(row.group(4)!),
      int.parse(row.group(5)!),
    ),
    name: row.group(6)!.trim(),
    shares: _degiroShares(row.group(8)!, total.group(2)!),
    amount: amount,
    currency: total.group(1)!,
    securityCurrency: pairs.first.group(1),
    isin: row.group(7),
    fees: fee,
  );
}

int _degiroShares(String raw, String amount) {
  var body = raw.replaceAll('-', '').replaceAll("'", '').replaceAll('’', '');
  if (amount.contains(',')) {
    body = body.replaceAll('.', '').replaceAll(',', '.');
  } else {
    body = body.replaceAll(',', '');
  }
  return parseScaled(body, shareScale);
}

List<_Booking> _degiroDeposits(String text) {
  final rows = RegExp(
    r'^(\d{2})-(\d{2})-(\d{4}) \d{2}:\d{2} Einzahlung ([A-Z]{3}) ([\d.,]+)',
    multiLine: true,
  ).allMatches(text);
  if (rows.isEmpty) {
    throw StatementImportException(
      'This DEGIRO account statement has no deposit.',
    );
  }
  return [
    for (final row in rows)
      _Booking(
        kind: _StatementKind.deposit,
        date: _dmy(row.group(1)!, row.group(2)!, row.group(3)!),
        name: '',
        shares: 0,
        amount: _scaled(row.group(5)!, moneyScale),
        currency: row.group(4)!,
      ),
  ];
}

_Booking _degiroDividend(String text) {
  final name = RegExp(
    r'^Security name: (.+)$',
    multiLine: true,
  ).firstMatch(text);
  final isin = RegExp(
    r'^Security ISIN: ([A-Z]{2}[A-Z0-9]{9}[0-9])$',
    multiLine: true,
  ).firstMatch(text);
  final paid = RegExp(
    r'^Dividend date \(Pay date\): (\d{4})-(\d{2})-(\d{2})$',
    multiLine: true,
  ).firstMatch(text);
  final ex = RegExp(
    r'^Ex date: (\d{4})-(\d{2})-(\d{2})$',
    multiLine: true,
  ).firstMatch(text);
  final figures = RegExp(
    r'^([\d.,]+) [\d.,]+ ([\d.,]+) (-?[\d.,]+) ([\d.,]+) ([A-Z]{3})$',
    multiLine: true,
  ).firstMatch(text);
  if (name == null || isin == null || paid == null || figures == null) {
    throw StatementImportException(
      'This DEGIRO dividend is missing the security, the shares, or the amount.',
    );
  }
  return _Booking(
    kind: _StatementKind.dividend,
    date: DateTime.utc(
      int.parse(paid.group(1)!),
      int.parse(paid.group(2)!),
      int.parse(paid.group(3)!),
    ),
    name: name.group(1)!.trim(),
    shares: _scaled(figures.group(1)!, shareScale),
    amount: _scaled(figures.group(4)!, moneyScale),
    currency: figures.group(5)!,
    securityCurrency: figures.group(5),
    isin: isin.group(1),
    exDate: ex == null
        ? null
        : DateTime.utc(
            int.parse(ex.group(1)!),
            int.parse(ex.group(2)!),
            int.parse(ex.group(3)!),
          ),
    tax: _scaled(figures.group(3)!.replaceAll('-', ''), moneyScale),
  );
}

_Booking _saxoTrade(String text) {
  final body = text.replaceAll("'", '').replaceAll('’', '');
  final instrument = RegExp(
    r'^Instrument (.+?) (?:Handelszeit|Trade time) (\d{2})-(\w+)-(\d{4}) (\d{2}):(\d{2}):(\d{2})$',
    multiLine: true,
  ).firstMatch(body);
  final isin = RegExp(
    r'^ISIN ([A-Z]{2}[A-Z0-9]{9}[0-9])\b',
    multiLine: true,
  ).firstMatch(body);
  final ticker = RegExp(
    r'^Symbol ([A-Z0-9._-]+):',
    multiLine: true,
  ).firstMatch(body);
  final traded = RegExp(
    r'(?:Gehandelter Wert|Traded Value) -?[\d.,]+ ([A-Z]{3})',
  ).firstMatch(body);
  final ordered = RegExp(
    r'^Ordertyp .* -?[\d.,]+ ([A-Z]{3})$',
    multiLine: true,
  ).firstMatch(body);
  final shares = RegExp(r'Menge (-)?([\d.,]+)').firstMatch(body);
  final account = RegExp(
    r'(?:W.hrung|Currency): ([A-Z]{3})',
  ).firstMatch(body);
  final net = RegExp(
    r'^(?:Nettobetrag|Net Amount) .*?(-?[\d.,]+)$',
    multiLine: true,
  ).allMatches(body).lastOrNull;
  if (instrument == null ||
      isin == null ||
      shares == null ||
      account == null ||
      net == null ||
      (traded == null && ordered == null)) {
    throw StatementImportException(
      'This Saxo trade is missing the security, the shares, or the amount.',
    );
  }
  final securityCurrency = (traded ?? ordered)!.group(1)!;
  final accountCurrency = account.group(1)!;
  final sell = body.contains('K/V Verkauf') || shares.group(1) != null;
  var fees = 0;
  var tax = 0;
  String? rate;
  // The booked amount is the last figure. Stamp duty keeps it as tax and
  // moves the conversion cost into the fee. A commission adds both figures.
  final detailed = RegExp(
    r'^(Aktienbetrag|Share Amount|Provision|Commission|Stempelgebühr) \d+ \d{2}-\S+-\d{4} \d{2}-\S+-\d{4} -?[\d.,]+ ([\d.,]+) (-?[\d.,]+) (-?[\d.,]+)$',
    multiLine: true,
  ).allMatches(body);
  if (detailed.isEmpty) {
    throw StatementImportException(
      'This Saxo trade is missing the booking lines.',
    );
  }
  for (final row in detailed) {
    final label = row.group(1)!;
    final conversion = _scaled(row.group(3)!, moneyScale).abs();
    final booked = _scaled(row.group(4)!, moneyScale).abs();
    if (label == 'Aktienbetrag' || label == 'Share Amount') {
      rate ??= row.group(2);
      fees += conversion;
    } else if (label == 'Stempelgebühr') {
      fees += conversion;
      tax += booked - conversion;
    } else {
      fees += booked + conversion;
    }
  }
  if (tax < 0) {
    throw StatementImportException(
      'This Saxo trade has a stamp duty smaller than its conversion cost.',
    );
  }
  final amount = _scaled(net.group(1)!, moneyScale).abs();
  final gross = securityCurrency == accountCurrency
      ? null
      : _saxoGross(
          amount: amount,
          fees: fees,
          tax: tax,
          buy: !sell,
          currency: accountCurrency,
          forexCurrency: securityCurrency,
          rate: rate,
        );
  final order = RegExp(r'Order-ID (\d+)').firstMatch(body);
  final trade = RegExp(r'Trade-ID (\d+)').firstMatch(body);
  final note = [
    if (order != null) 'Order-ID ${order.group(1)}',
    if (trade != null) 'Trade-ID ${trade.group(1)}',
  ].join(' | ');
  return _Booking(
    kind: sell ? _StatementKind.sell : _StatementKind.buy,
    date: DateTime.utc(
      int.parse(instrument.group(4)!),
      _saxoMonth(instrument.group(3)!),
      int.parse(instrument.group(2)!),
      int.parse(instrument.group(5)!),
      int.parse(instrument.group(6)!),
      int.parse(instrument.group(7)!),
    ),
    name: instrument.group(1)!.trim(),
    shares: _scaled(shares.group(2)!, shareScale),
    amount: amount,
    currency: accountCurrency,
    securityCurrency: securityCurrency,
    isin: isin.group(1),
    ticker: ticker?.group(1),
    fees: fees,
    tax: tax,
    note: note.isEmpty ? null : note,
    gross: gross,
  );
}

TransactionUnit _saxoGross({
  required int amount,
  required int fees,
  required int tax,
  required bool buy,
  required String currency,
  required String forexCurrency,
  required String? rate,
}) {
  if (rate == null) {
    throw StatementImportException(
      'This Saxo trade settles in $currency and does not give an exchange rate.',
    );
  }
  final expected = buy ? amount - fees - tax : amount + fees + tax;
  return TransactionUnit(
    type: UnitType.grossValue,
    currency: currency,
    amount: expected,
    forexCurrency: forexCurrency,
    forexAmount: _saxoForex(expected, rate),
    exchangeRate: rate.replaceAll(',', '.'),
  );
}

int _saxoForex(int cents, String rate) {
  var text = rate.trim();
  if (text.contains(',')) {
    text = text.replaceAll('.', '').replaceAll(',', '.');
  }
  final parts = text.split('.');
  if (parts.length > 2 || parts.any((part) => !RegExp(r'^\d+$').hasMatch(part))) {
    throw StatementImportException('This Saxo exchange rate cannot be read.');
  }
  final scale = parts.length == 2 ? parts[1].length : 0;
  final unscaled = BigInt.parse(parts.join());
  if (unscaled == BigInt.zero) {
    throw StatementImportException('This Saxo exchange rate is zero.');
  }
  return divideHalfEvenBig(
    BigInt.from(cents) * BigInt.from(10).pow(scale),
    unscaled,
  ).toInt();
}

_Booking _saxoCashTransfer(String text) {
  final row = RegExp(
    r"^(Einlage|Deposit|Withdrawal) (\d+) \d{2}-[A-Za-z]+-\d{4} (\d{2})-([A-Za-z]+)-(\d{4}) .* -?([\d.,']+)$",
    multiLine: true,
  ).firstMatch(text);
  if (row == null) {
    throw StatementImportException(
      'This Saxo cash transfer is missing the amount.',
    );
  }
  final currency = RegExp(
    r'(?:Währung|Currency): ([A-Z]{3})',
  ).firstMatch(text.substring(row.end));
  if (currency == null) {
    throw StatementImportException(
      'This Saxo cash transfer is missing the currency.',
    );
  }
  return _Booking(
    kind: row.group(1) == 'Withdrawal'
        ? _StatementKind.removal
        : _StatementKind.deposit,
    date: DateTime.utc(
      int.parse(row.group(5)!),
      _saxoMonth(row.group(4)!),
      int.parse(row.group(3)!),
    ),
    name: '',
    shares: 0,
    amount: _scaled(row.group(6)!, moneyScale),
    currency: currency.group(1)!,
    note: row.group(2),
  );
}

int _saxoMonth(String raw) {
  const months = {
    'jan': 1,
    'feb': 2,
    'mar': 3,
    'mär': 3,
    'mrz': 3,
    'apr': 4,
    'may': 5,
    'mai': 5,
    'jun': 6,
    'jul': 7,
    'aug': 8,
    'sep': 9,
    'oct': 10,
    'okt': 10,
    'nov': 11,
    'dec': 12,
    'dez': 12,
  };
  final month = months[raw.toLowerCase()];
  if (month == null) {
    throw StatementImportException('This Saxo trade date cannot be read.');
  }
  return month;
}

List<_Booking> _neon(String text) {
  final rows = RegExp(
    r'^(\d{2})\.(\d{2})\.(\d{4}) Fund (buy|sell) \d{2}\.\d{2}\.\d{4}\s+([\d.]+).*\n(.+)\nSecur\.Nr\. \d/([\d,]+) Secur\. Cur ([A-Z]{3})\nUnit ([\d.]+)',
    multiLine: true,
  ).allMatches(text);
  if (rows.isEmpty) {
    throw StatementImportException(
      'This neon statement has no fund buy or sell.',
    );
  }
  return [
    for (final row in rows)
      _Booking(
        kind: row.group(4) == 'sell' ? _StatementKind.sell : _StatementKind.buy,
        date: _dmy(row.group(1)!, row.group(2)!, row.group(3)!),
        name: row.group(6)!.trim(),
        shares: parseScaled(row.group(9)!, shareScale),
        amount: _swiss(row.group(5)!, moneyScale).abs(),
        currency: row.group(8)!,
        securityCurrency: row.group(8),
        wkn: _neonWkn(row.group(7)!),
      ),
  ];
}

String _neonWkn(String raw) {
  final digits = raw.replaceAll(',', '').replaceFirst(RegExp(r'^0+'), '');
  return digits.isEmpty ? '0' : digits;
}

List<_Booking> _ubs(String text) {
  if (text.contains('DIVIDENDENZAHLUNG')) return [_ubsDividend(text)];
  if (text.contains('Börse Kauf') || text.contains('Börse Verkauf')) {
    return [_ubsTrade(text)];
  }
  throw StatementImportException(
    'This UBS statement is not a trade or a dividend.',
  );
}

_Booking _ubsTrade(String text) {
  final header = RegExp(
    r"^([A-Z]{3}) [\d'.]+ (.+) ([A-Z0-9]{5,9})$",
    multiLine: true,
  ).firstMatch(text);
  final continued = RegExp(
    r'^(.+) ([A-Z]{2}[A-Z0-9]{9}[0-9])$',
    multiLine: true,
  ).firstMatch(text);
  final trade = RegExp(
    r"Börse (Kauf|Verkauf) Komptant (-?[\d'.]+) ([A-Z]{3})",
  ).firstMatch(text);
  final when = RegExp(
    r'^Abschluss (\d{2})\.(\d{2})\.(\d{4})',
    multiLine: true,
  ).firstMatch(text);
  final settled = RegExp(
    r"^Abrechnungsbetrag ([A-Z]{3}) (-?[\d'.]+)$",
    multiLine: true,
  ).firstMatch(text);
  if (header == null ||
      continued == null ||
      trade == null ||
      when == null ||
      settled == null) {
    throw StatementImportException(
      'This UBS trade is missing the security, the shares, or the amount.',
    );
  }
  return _Booking(
    kind: trade.group(1) == 'Verkauf'
        ? _StatementKind.sell
        : _StatementKind.buy,
    date: _dmy(when.group(1)!, when.group(2)!, when.group(3)!),
    name: '${header.group(2)!.trim()} ${continued.group(1)!.trim()}',
    shares: _swiss(trade.group(2)!, shareScale).abs(),
    amount: _swiss(settled.group(2)!, moneyScale).abs(),
    currency: settled.group(1)!,
    securityCurrency: header.group(1),
    isin: continued.group(2),
    wkn: header.group(3),
    fees: _swissLines(text, r'^(?:Diverse|Courtage) [A-Z]{3} -?'),
  );
}

_Booking _ubsDividend(String text) {
  final ids = RegExp(
    r'^STUECKZAHL VALOR ([A-Z0-9]{5,9}) ISIN ([A-Z]{2}[A-Z0-9]{9}[0-9])',
    multiLine: true,
  ).firstMatch(text);
  final holding = RegExp(
    r"^([\d'.]+) (.+) \(([A-Z0-9]{1,6})\) BRUTTO$",
    multiLine: true,
  ).firstMatch(text);
  final plain = RegExp(
    r"^([\d'.]+) (.+) BRUTTO$",
    multiLine: true,
  ).firstMatch(text);
  final gross = RegExp(
    r"^BRUTTO ([A-Z]{3}) ([\d'.]+)$",
    multiLine: true,
  ).firstMatch(text);
  final credit = RegExp(
    r"VALUTA (\d{2})\.(\d{2})\.(\d{4}) ([A-Z]{3}) ([\d'.]+)",
  ).firstMatch(text);
  final ex = RegExp(r'EX-TAG (\d{2})\.(\d{2})\.(\d{4})').firstMatch(text);
  final taxable = RegExp(
    r"STEUERBARER ERTRAG \(USD/CHF [\d.]+ \) ([A-Z]{3}) ([\d'.]+)",
  ).firstMatch(text);
  final rate = RegExp(
    r'^UMRECHNUNGSKURS ([A-Z]{3})/([A-Z]{3}) ([\d.]+)$',
    multiLine: true,
  ).firstMatch(text);
  if (ids == null ||
      (holding == null && plain == null) ||
      gross == null ||
      credit == null) {
    throw StatementImportException(
      'This UBS dividend is missing the security, the shares, or the amount.',
    );
  }
  final named = holding ?? plain!;
  final tickerLine = RegExp(
    r'^\(([A-Z0-9]{1,6})\)$',
    multiLine: true,
  ).firstMatch(text);
  final amount = _swiss(credit.group(5)!, moneyScale);
  final taxableAmount = taxable == null
      ? null
      : _swiss(taxable.group(2)!, moneyScale);
  final securityCurrency = gross.group(1)!;
  final accountCurrency = credit.group(4)!;
  final order = RegExp(
    r'^(Auftrags-Nr\. .+)$',
    multiLine: true,
  ).firstMatch(text);
  final marge = RegExp(
    r'^FX-Marge von ([A-Z]{3}) ([\d.]+) inbegriffen',
    multiLine: true,
  ).firstMatch(text);
  final note = [
    if (order != null) order.group(1)!.trim(),
    if (marge != null) 'FX-Marge: ${marge.group(2)} ${marge.group(1)}',
  ].join(' | ');
  return _Booking(
    kind: _StatementKind.dividend,
    date: _dmy(credit.group(1)!, credit.group(2)!, credit.group(3)!),
    name: named.group(2)!.trim(),
    shares: _swiss(named.group(1)!, shareScale),
    amount: amount,
    currency: accountCurrency,
    securityCurrency: securityCurrency,
    isin: ids.group(2),
    wkn: ids.group(1),
    ticker: holding?.group(3) ?? tickerLine?.group(1),
    exDate: ex == null ? null : _dmy(ex.group(1)!, ex.group(2)!, ex.group(3)!),
    tax: taxableAmount == null ? 0 : taxableAmount - amount,
    note: note.isEmpty ? null : note,
    gross: rate == null || securityCurrency == accountCurrency
        ? null
        : TransactionUnit(
            type: UnitType.grossValue,
            currency: rate.group(2)!,
            amount: _multiplyRateHalfEven(
              _swiss(gross.group(2)!, moneyScale),
              rate.group(3)!,
            ),
            forexCurrency: rate.group(1),
            forexAmount: _swiss(gross.group(2)!, moneyScale),
            exchangeRate: rate.group(3),
          ),
  );
}

int _multiplyRateHalfEven(int cents, String rate) {
  final parsed = _exchangeRate(rate);
  return divideHalfEvenBig(
    BigInt.from(cents) * parsed.$1,
    BigInt.from(10).pow(parsed.$2),
  ).toInt();
}

/// `round(cents * rate)` half-up, matching a conversion into the term currency.
int _multiplyRateHalfUp(int cents, String rate) {
  final parsed = _exchangeRate(rate);
  return divideHalfUpBig(
    BigInt.from(cents) * parsed.$1,
    BigInt.from(10).pow(parsed.$2),
  ).toInt();
}

/// `round(cents / rate)` half-up, matching a conversion into the base currency.
int _divideRateHalfUp(int cents, String rate) {
  final parsed = _exchangeRate(rate);
  return divideHalfUpBig(
    BigInt.from(cents) * BigInt.from(10).pow(parsed.$2),
    parsed.$1,
  ).toInt();
}

(BigInt, int) _exchangeRate(String rate) {
  var text = rate.trim();
  if (text.contains(',')) {
    text = text.replaceAll('.', '').replaceAll(',', '.');
  }
  final parts = text.split('.');
  if (parts.length > 2 ||
      parts.any((part) => !RegExp(r'^\d+$').hasMatch(part))) {
    throw StatementImportException('This exchange rate cannot be read.');
  }
  final scale = parts.length == 2 ? parts[1].length : 0;
  final unscaled = BigInt.parse(parts.join());
  if (unscaled == BigInt.zero) {
    throw StatementImportException('This exchange rate is zero.');
  }
  return (unscaled, scale);
}

List<_Booking> _swissquote(String text) {
  if (RegExp(r'^Zahlungsverkehr - ', multiLine: true).hasMatch(text)) {
    return [_swissquoteCash(text)];
  }
  if (RegExp(r'^Dividende\b', multiLine: true).hasMatch(text) &&
      !text.contains('Börsentransaktion')) {
    return [_swissquoteDividend(text)];
  }
  if (text.contains('Börsentransaktion') ||
      text.contains('Stock-Exchange Transaction')) {
    return [_swissquoteTrade(text)];
  }
  throw StatementImportException(
    'This Swissquote statement is not a trade, a dividend, or a payment.',
  );
}

_Booking _swissquoteTrade(String text) {
  final order = RegExp(
    r'^(?:Börsentransaktion|Stock-Exchange Transaction): (Kauf|Verkauf|Buy|Sell)\b',
    multiLine: true,
  ).firstMatch(text);
  final named = RegExp(
    r'^(.+?) ISIN: ([A-Z]{2}[A-Z0-9]{9}[0-9])',
    multiLine: true,
  ).firstMatch(text);
  final row = RegExp(
    r"^([\d'.]+) [\d'.]+ ([A-Z]{3}) [\d'.]+$",
    multiLine: true,
  ).firstMatch(text);
  final when = RegExp(
    r'(?:Kaufauftrag|Verkaufsauftrag|buy order|sell order) vom (\d{2})\.(\d{2})\.(\d{4})',
  ).firstMatch(text);
  final settled = RegExp(
    r"^(?:Zu Ihren (?:Lasten|Gunsten)|To your (?:debit|credit)) ([A-Z]{3}) ([\d'.]+)$",
    multiLine: true,
  ).firstMatch(text);
  if (order == null ||
      named == null ||
      row == null ||
      when == null ||
      settled == null) {
    throw StatementImportException(
      'This Swissquote trade is missing the order, the security, or the amount.',
    );
  }
  final side = order.group(1)!;
  return _Booking(
    kind: side == 'Verkauf' || side == 'Sell'
        ? _StatementKind.sell
        : _StatementKind.buy,
    date: _dmy(when.group(1)!, when.group(2)!, when.group(3)!),
    name: named.group(1)!.trim(),
    shares: _swiss(row.group(1)!, shareScale),
    amount: _swiss(settled.group(2)!, moneyScale),
    currency: settled.group(1)!,
    securityCurrency: row.group(2),
    isin: named.group(2),
    fees:
        _swissLines(text, r'^Kommission(?: Swissquote Bank AG)? [A-Z]{3} ') +
        _swissLines(text, r'^Börsengebühren [A-Z]{3} '),
    tax: _swissLines(text, r'^Abgabe \(Eidg\. Stempelsteuer\) [A-Z]{3} '),
  );
}

_Booking _swissquoteDividend(String text) {
  final inline = RegExp(
    r'^(.+?) ISIN: ([A-Z]{2}[A-Z0-9]{9}[0-9])',
    multiLine: true,
  ).firstMatch(text);
  final alone = RegExp(
    r'^ISIN: ([A-Z]{2}[A-Z0-9]{9}[0-9])$',
    multiLine: true,
  ).firstMatch(text);
  final titled = RegExp(r'^(.+?) NKN:', multiLine: true).firstMatch(text);
  final name = inline?.group(1)?.trim() ?? titled?.group(1)?.trim();
  final isin = inline?.group(2) ?? alone?.group(1);
  final shares = RegExp(
    r"^Anzahl ([\d'.]+)$",
    multiLine: true,
  ).firstMatch(text);
  final perShare =
      RegExp(
        r"^Dividende [\d'.]+ ([A-Z]{3})$",
        multiLine: true,
      ).firstMatch(text) ??
      RegExp(
        r'^Dividende pro Aktie ([A-Z]{3}) ',
        multiLine: true,
      ).firstMatch(text);
  final wkn = RegExp(
    r'^NKN: ([A-Z0-9]{5,9})$',
    multiLine: true,
  ).firstMatch(text);
  final when = RegExp(
    r'^Valutadatum (\d{2})\.(\d{2})\.(\d{4})',
    multiLine: true,
  ).firstMatch(text);
  final total = RegExp(
    r"^Total ([A-Z]{3}) ([\d'.]+)",
    multiLine: true,
  ).firstMatch(text);
  if (name == null ||
      isin == null ||
      shares == null ||
      when == null ||
      total == null) {
    throw StatementImportException(
      'This Swissquote dividend is missing the security, the shares, or the amount.',
    );
  }
  final settlement = total.group(1)!;
  final credit = _swiss(total.group(2)!, moneyScale);
  final tax = _swissquoteDividendTax(text, settlement);
  return _Booking(
    kind: _StatementKind.dividend,
    date: _dmy(when.group(1)!, when.group(2)!, when.group(3)!),
    name: name,
    shares: _swiss(shares.group(1)!, shareScale),
    amount: credit,
    currency: settlement,
    securityCurrency: perShare?.group(1),
    isin: isin,
    wkn: wkn?.group(1),
    tax: tax,
    gross: _swissquoteDividendGross(
      text,
      settlement: settlement,
      securityCurrency: perShare?.group(1),
      expected: credit + tax,
    ),
    note: RegExp(
      r'(Referenz: \S+)',
    ).firstMatch(text)?.group(1),
  );
}

int _swissquoteDividendTax(String text, String settlement) {
  final rate = RegExp(
    r'^Wechselkurs ([\d.,]+)$',
    multiLine: true,
  ).firstMatch(text);
  final foreign = RegExp(
    r'^Betrag ([A-Z]{3}) ',
    multiLine: true,
  ).firstMatch(text)?.group(1);
  int take(String currency, int cents) {
    if (currency == settlement || rate == null || foreign != currency) {
      return cents;
    }
    return _multiplyRateHalfUp(cents, rate.group(1)!);
  }

  var total = 0;
  void add(RegExp pattern) {
    for (final line in pattern.allMatches(text)) {
      total += take(line.group(1)!, _swiss(line.group(2)!, moneyScale));
    }
  }

  add(
    RegExp(
      r"^Quellensteuer [\d'.]+% \([^)]*\) ([A-Z]{3}) ([\d'.]+)",
      multiLine: true,
    ),
  );
  add(
    RegExp(
      r"^Zusätzlicher Steuerrückbehalt [\d'.]+% ([A-Z]{3}) ([\d'.]+)",
      multiLine: true,
    ),
  );
  add(
    RegExp(
      r"^Verrechnungssteuer [\d'.]+% \([^)]*\) ([A-Z]{3}) ([\d'.]+)",
      multiLine: true,
    ),
  );
  return total;
}

TransactionUnit? _swissquoteDividendGross(
  String text, {
  required String settlement,
  required String? securityCurrency,
  required int expected,
}) {
  final betrag = RegExp(
    r"^Betrag ([A-Z]{3}) ([\d'.]+)$",
    multiLine: true,
  ).firstMatch(text);
  final rate = RegExp(
    r'^Wechselkurs ([\d.,]+)$',
    multiLine: true,
  ).firstMatch(text);
  if (betrag == null ||
      rate == null ||
      securityCurrency == null ||
      securityCurrency == settlement ||
      betrag.group(1) != securityCurrency) {
    return null;
  }
  return TransactionUnit(
    type: UnitType.grossValue,
    currency: settlement,
    amount: expected,
    forexCurrency: securityCurrency,
    forexAmount: _swiss(betrag.group(2)!, moneyScale),
    exchangeRate: rate.group(1)!.replaceAll(',', '.'),
  );
}

_Booking _swissquoteCash(String text) {
  final kind = RegExp(
    r'^Zahlungsverkehr - (Gutschrift|Belastung)',
    multiLine: true,
  ).firstMatch(text);
  final when = RegExp(
    r'^Valutadatum (\d{2})\.(\d{2})\.(\d{4})$',
    multiLine: true,
  ).firstMatch(text);
  final total = RegExp(
    r"^Total ([A-Z]{3}) ([\d'.]+)$",
    multiLine: true,
  ).firstMatch(text);
  if (kind == null || when == null || total == null) {
    throw StatementImportException(
      'This Swissquote payment is missing the date or the amount.',
    );
  }
  return _Booking(
    kind: kind.group(1) == 'Belastung'
        ? _StatementKind.removal
        : _StatementKind.deposit,
    date: _dmy(when.group(1)!, when.group(2)!, when.group(3)!),
    name: '',
    shares: 0,
    amount: _swiss(total.group(2)!, moneyScale),
    currency: total.group(1)!,
  );
}

int _swissLines(String text, String prefix) {
  var total = 0;
  final pattern = RegExp(
    '$prefix'
    r"([\d'.]+)",
    multiLine: true,
  );
  for (final line in pattern.allMatches(text)) {
    total += _swiss(line.group(1)!, moneyScale);
  }
  return total;
}

int _swiss(String raw, int scale) {
  return parseScaled(raw.replaceAll("'", '').replaceAll('’', ''), scale);
}

_Booking _revolutTrade(String text) {
  if (!RegExp(r'^Order details$', multiLine: true).hasMatch(text)) {
    throw StatementImportException(
      'This Revolut account statement is not read yet.',
    );
  }
  final row = RegExp(
    r'^([A-Z0-9]{1,6}(?:\.[A-Z]{1,4})?) (.+) ([A-Z]{2}[A-Z0-9]{9}[0-9]) (Buy|Sell) ([\d.,]+) ([€$£])([\d.,]+)(?: ([€$£])([\d.,]+))? (\d{2}) ([A-Za-z]{3}) (\d{4})$',
    multiLine: true,
  ).firstMatch(text);
  if (row == null) {
    throw StatementImportException(
      'This Revolut confirmation is missing the order line.',
    );
  }
  final secondAmount = row.group(9);
  final amount = secondAmount ?? row.group(7)!;
  final symbol = secondAmount == null ? row.group(6)! : row.group(8)!;
  final fee = RegExp(
    r'^Total Fee charged ([€$£])([\d.,]+)$',
    multiLine: true,
  ).firstMatch(text);
  return _Booking(
    kind: row.group(4) == 'Sell' ? _StatementKind.sell : _StatementKind.buy,
    date: _englishDate(row.group(10)!, row.group(11)!, row.group(12)!),
    name: row.group(2)!.trim(),
    shares: _scaled(row.group(5)!, shareScale),
    amount: _symbolMoney(amount),
    currency: _currencySymbol(symbol),
    securityCurrency: _currencySymbol(symbol),
    isin: row.group(3),
    ticker: row.group(1),
    fees: fee == null ? 0 : _symbolMoney(fee.group(2)!),
  );
}

DateTime _englishDate(String day, String month, String year) {
  const months = {
    'jan': 1,
    'feb': 2,
    'mar': 3,
    'apr': 4,
    'may': 5,
    'jun': 6,
    'jul': 7,
    'aug': 8,
    'sep': 9,
    'oct': 10,
    'nov': 11,
    'dec': 12,
  };
  final number = months[month.toLowerCase()];
  if (number == null) {
    throw StatementImportException('The statement date is not a month name.');
  }
  return DateTime.utc(int.parse(year), number, int.parse(day));
}

String _currencySymbol(String symbol) {
  return switch (symbol) {
    '€' => 'EUR',
    '\$' => 'USD',
    '£' => 'GBP',
    _ => throw StatementImportException(
      'The statement currency $symbol is not read.',
    ),
  };
}

int _symbolMoney(String raw) {
  var text = raw.trim();
  final lastComma = text.lastIndexOf(',');
  final lastDot = text.lastIndexOf('.');
  if (lastComma >= 0 && lastDot >= 0) {
    text = lastComma > lastDot
        ? text.replaceAll('.', '').replaceAll(',', '.')
        : text.replaceAll(',', '');
  } else if (RegExp(r'^\d{1,3}(,\d{3})+$').hasMatch(text)) {
    text = text.replaceAll(',', '');
  } else if (lastComma >= 0) {
    text = text.replaceAll(',', '.');
  }
  return parseScaled(text, moneyScale);
}

List<_Booking> _tradegate(String text) {
  if (RegExp(
    r'(Einzahlung|Auszahlung) \d{2}\.\d{2}\.\d{4}',
  ).hasMatch(text)) {
    return _tradegateCash(text);
  }
  final body = text.split('Steuerliche Informationen').first;
  if (RegExp(
    r'^(Ertragsgutschrift|Bardividende)( Netto)?$',
    multiLine: true,
  ).hasMatch(body)) {
    return [_tradegateDividend(body)];
  }
  if (body.contains('Wertpapierabrechnung') ||
      body.contains('Wertpapierteilabrechnung')) {
    return [_tradegateTrade(body)];
  }
  throw StatementImportException(
    'This Tradegate statement is not a trade, a dividend, or an account statement.',
  );
}

List<_Booking> _tradegateCash(String text) {
  final currency =
      RegExp(
        r'^Alter Kontostand per .* ([A-Z]{3})$',
        multiLine: true,
      ).firstMatch(text)?.group(1) ??
      'EUR';
  final rows = RegExp(
    r'^(.*) (Einzahlung|Auszahlung) (\d{2})\.(\d{2})\.(\d{4}) -?([\d.,]+)$',
    multiLine: true,
  ).allMatches(text);
  if (rows.isEmpty) {
    throw StatementImportException(
      'This Tradegate account statement has no deposit or withdrawal.',
    );
  }
  return [
    for (final row in rows)
      _Booking(
        kind: row.group(2) == 'Auszahlung'
            ? _StatementKind.removal
            : _StatementKind.deposit,
        date: _dmy(row.group(3)!, row.group(4)!, row.group(5)!),
        name: '',
        shares: 0,
        amount: _scaled(row.group(6)!, moneyScale),
        currency: currency,
        note: 'Ref.nr. ${row.group(1)!.trim()}',
      ),
  ];
}

_Booking _tradegateTrade(String text) {
  final order = RegExp(
    r'^Orderart (Kauf|Verkauf)\b',
    multiLine: true,
  ).firstMatch(text);
  final isin = RegExp(
    r'^ISIN ([A-Z]{2}[A-Z0-9]{9}[0-9])',
    multiLine: true,
  ).firstMatch(text);
  final wkn = RegExp(r'^WKN ([A-Z0-9]{6})$', multiLine: true).firstMatch(text);
  final name = RegExp(
    r'^Wertpapier (?!art\b)(.+)$',
    multiLine: true,
  ).firstMatch(text);
  final mixed = RegExp(r'für insgesamt ([\d.,]+) Stück').firstMatch(text);
  final shares =
      mixed ??
      RegExp(r'^Stück .* ([\d.,]+)$', multiLine: true).firstMatch(text);
  final quote = RegExp(
    r'^Ausführungskurs [\d.,]+ ([A-Z]{3})$',
    multiLine: true,
  ).firstMatch(text);
  final when = RegExp(
    r'^Handelstag/-zeit (\d{2})\.(\d{2})\.(\d{4})',
    multiLine: true,
  ).firstMatch(text);
  final amount = RegExp(
    r'^Ausmachender Betrag ([\d.,]+) ([A-Z]{3})$',
    multiLine: true,
  ).firstMatch(text);
  if (order == null ||
      name == null ||
      shares == null ||
      when == null ||
      amount == null) {
    throw StatementImportException(
      'This Tradegate trade is missing the order, the security, or the amount.',
    );
  }
  return _Booking(
    kind: order.group(1) == 'Verkauf'
        ? _StatementKind.sell
        : _StatementKind.buy,
    date: _dmy(when.group(1)!, when.group(2)!, when.group(3)!),
    name: name.group(1)!.trim(),
    shares: _scaled(shares.group(1)!, shareScale),
    amount: _money(amount.group(1)!),
    currency: amount.group(2)!,
    securityCurrency: quote?.group(1),
    isin: isin?.group(1),
    wkn: wkn?.group(1),
    fees: _tradegateSum(
      text,
      r'^(?:Orderprovision|Fremde Gebühren und Spesen) ([\d.,]+) [A-Z]{3}$',
    ),
    tax: _tradegateSum(text, r'^Abgeführt(?:e|er) .+ (-?[\d.,]+) [A-Z]{3}$'),
  );
}

_Booking _tradegateDividend(String text) {
  final name = RegExp(r'^Wertpapier (.+)$', multiLine: true).firstMatch(text);
  final isin = RegExp(
    r'^ISIN ([A-Z]{2}[A-Z0-9]{9}[0-9])$',
    multiLine: true,
  ).firstMatch(text);
  final wkn = RegExp(r'^WKN ([A-Z0-9]{6})$', multiLine: true).firstMatch(text);
  final perShare = RegExp(
    r'^(?:Ausschüttung|Dividende) [\d.,]+ ([A-Z]{3}) pro Stück$',
    multiLine: true,
  ).firstMatch(text);
  final shares = RegExp(
    r'^Nominal/Stück ([\d.,]+) Stück$',
    multiLine: true,
  ).firstMatch(text);
  final ex = RegExp(
    r'^Ex-Datum (\d{2})\.(\d{2})\.(\d{4})$',
    multiLine: true,
  ).firstMatch(text);
  final valuta = RegExp(
    r'Verrechnungskonto mit Valuta (\d{2})\.(\d{2})\.(\d{4}) gutgeschrieben',
  ).firstMatch(text);
  final amount = RegExp(
    r'^Ausmachender Betrag ([\d.,]+) ([A-Z]{3})$',
    multiLine: true,
  ).firstMatch(text);
  if (name == null || shares == null || valuta == null || amount == null) {
    throw StatementImportException(
      'This Tradegate dividend is missing the security, the shares, or the amount.',
    );
  }
  final settlement = amount.group(2)!;
  final credit = _money(amount.group(1)!);
  final rate = RegExp(
    r'^Devisenkurs ([\d.,]+) ([A-Z]{3})/([A-Z]{3})$',
    multiLine: true,
  ).firstMatch(text);
  final tax = _tradegateDividendTax(
    text,
    settlement: settlement,
    rate: rate?.group(1),
    base: rate?.group(2),
    term: rate?.group(3),
  );
  final fxGross = RegExp(
    r'^Bruttobetrag ([\d.,]+) ([A-Z]{3})$',
    multiLine: true,
  ).firstMatch(text);
  final securityCurrency = perShare?.group(1);
  TransactionUnit? gross;
  if (rate != null &&
      fxGross != null &&
      securityCurrency != null &&
      securityCurrency != settlement &&
      fxGross.group(2) == securityCurrency) {
    gross = TransactionUnit(
      type: UnitType.grossValue,
      currency: settlement,
      amount: credit + tax,
      forexCurrency: securityCurrency,
      forexAmount: _money(fxGross.group(1)!),
      exchangeRate: rate.group(1)!.replaceAll('.', '').replaceAll(',', '.'),
    );
  }
  return _Booking(
    kind: _StatementKind.dividend,
    date: _dmy(valuta.group(1)!, valuta.group(2)!, valuta.group(3)!),
    name: name.group(1)!.trim(),
    shares: _scaled(shares.group(1)!, shareScale),
    amount: credit,
    currency: settlement,
    securityCurrency: securityCurrency,
    isin: isin?.group(1),
    wkn: wkn?.group(1),
    exDate: ex == null ? null : _dmy(ex.group(1)!, ex.group(2)!, ex.group(3)!),
    tax: tax,
    gross: gross,
    note: RegExp(r'(Order-/Ref\.nr\. \S+)').firstMatch(text)?.group(1),
  );
}

int _tradegateDividendTax(
  String text, {
  required String settlement,
  required String? rate,
  required String? base,
  required String? term,
}) {
  var total = 0;
  final lines = RegExp(
    r'^Abgeführt(?:e|er) .+ (-?[\d.,]+) ([A-Z]{3})$',
    multiLine: true,
  );
  for (final line in lines.allMatches(text)) {
    final cents = _money(line.group(1)!).abs();
    final currency = line.group(2)!;
    if (currency == settlement || rate == null) {
      total += cents;
    } else if (base == settlement && term == currency) {
      total += _divideRateHalfUp(cents, rate);
    } else if (term == settlement && base == currency) {
      total += _multiplyRateHalfUp(cents, rate);
    } else {
      total += cents;
    }
  }
  return total;
}

int _tradegateSum(String text, String pattern) {
  var total = 0;
  for (final line in RegExp(pattern, multiLine: true).allMatches(text)) {
    total += _money(line.group(1)!).abs();
  }
  return total;
}

List<_Booking> _tradeRepublicStatement(String text) {
  final currency =
      RegExp(r'BETRAG IN ([A-Z]{3})').firstMatch(text)?.group(1) ?? 'EUR';
  final rows = RegExp(
    r'^(\d{2}\.\d{2}\.\d{4}|\d{4}-\d{2}-\d{2}) (Accepted PayIn|Einzahlung akzeptiert|Customer .+ inpayed net|Auszahlung an Referenzkonto|Steueroptimierung|Your interest payment).* (-?[\d.]+,\d+)\s*$',
    multiLine: true,
  );
  final bookings = <_Booking>[];
  for (final row in rows.allMatches(text)) {
    final parts = row.group(1)!.split(RegExp(r'[.\-]'));
    final iso = row.group(1)!.contains('-');
    final label = row.group(2)!;
    final kind = label.startsWith('Auszahlung')
        ? _StatementKind.removal
        : label == 'Steueroptimierung'
        ? _StatementKind.taxRefund
        : label == 'Your interest payment'
        ? _StatementKind.interest
        : _StatementKind.deposit;
    bookings.add(
      _Booking(
        kind: kind,
        date: iso
            ? DateTime.utc(
                int.parse(parts[0]),
                int.parse(parts[1]),
                int.parse(parts[2]),
              )
            : _dmy(parts[0], parts[1], parts[2]),
        name: '',
        shares: 0,
        amount: _money(row.group(3)!).abs(),
        currency: currency,
      ),
    );
  }
  if (bookings.isEmpty) {
    throw StatementImportException(
      'This Trade Republic account statement has no cash booking Folio can read.',
    );
  }
  return bookings;
}

_Booking _tradeRepublicTax(String text) {
  final booked = RegExp(
    r'(\d{2})\.(\d{2})\.(\d{4})\s+([\d.]+,\d{2})(?:\s+EUR)?\s*$',
    multiLine: true,
  ).allMatches(text).lastOrNull;
  if (booked == null) {
    throw StatementImportException(
      'This Trade Republic tax statement is missing the settlement.',
    );
  }
  final holding = RegExp(
    r'^(.+?)\s+(\d+(?:,\d+)?)\s+Stk\.',
    multiLine: true,
  ).firstMatch(text);
  var name = holding?.group(1)?.trim() ?? '';
  if (holding != null) {
    final lines = text.split('\n');
    final index = lines.indexWhere((line) => line.contains('Stk.'));
    if (index >= 0 && index + 1 < lines.length) {
      final extra = lines[index + 1].trim();
      if (extra.isNotEmpty && !extra.startsWith('ISIN')) {
        name = '$name $extra'.trim();
      }
    }
  }
  return _Booking(
    kind: _StatementKind.taxRefund,
    date: _dmy(booked.group(1)!, booked.group(2)!, booked.group(3)!),
    name: name,
    isin: _isin(text),
    shares: holding == null ? 0 : _scaled(holding.group(2)!, shareScale),
    amount: _money(booked.group(4)!).abs(),
    currency: 'EUR',
  );
}

_Booking _commerzbankTax(String body) {
  final security = RegExp(
    r'Stk\.\s*-?([\d.,]+)\s+(.+?)\s*,\s*WKN\s*/\s*ISIN:\s*([A-Z0-9]+)\s*/\s*([A-Z]{2}[A-Z0-9]{9}\d)',
  ).firstMatch(body);
  final tax = RegExp(
    r'abgeführte Steuern\s+EUR\s+(-?[\d.]+,\d{2})',
  ).firstMatch(body);
  final when = RegExp(r'vom\s+(\d{2})\.(\d{2})\.(\d{4})').firstMatch(body);
  if (security == null || tax == null || when == null) {
    throw StatementImportException(
      'This Commerzbank tax statement is missing the security or the tax.',
    );
  }
  return _Booking(
    kind: _StatementKind.tax,
    date: _dmy(when.group(1)!, when.group(2)!, when.group(3)!),
    name: security.group(2)!.trim(),
    wkn: security.group(3),
    isin: security.group(4),
    shares: _scaled(security.group(1)!, shareScale).abs(),
    amount: _money(tax.group(1)!).abs(),
    currency: 'EUR',
  );
}

_Booking _consorsTransfer(String text) {
  final inbound = text.contains('UEBERTRAG EINGANG');
  final when = RegExp(
    r'UEBERTRAG (?:EINGANG|AUSGANG)\s+(\d{2})\.(\d{2})\.(\d{4})',
  ).firstMatch(text);
  final security = RegExp(r'^(.+)\s+([A-Z0-9]{6})\s*$', multiLine: true)
      .allMatches(text)
      .where((match) {
        final line = match.group(0)!;
        return !line.startsWith('Bezeichnung') &&
            !line.startsWith('Belegnummer');
      })
      .lastOrNull;
  final shares = RegExp(r'^ST\s+([\d.,]+)', multiLine: true).firstMatch(text);
  if (when == null || security == null || shares == null) {
    throw StatementImportException(
      'This Consorsbank transfer is missing the security or the shares.',
    );
  }
  return _Booking(
    kind: inbound ? _StatementKind.deliveryIn : _StatementKind.deliveryOut,
    date: _dmy(when.group(1)!, when.group(2)!, when.group(3)!),
    name: security.group(1)!.trim(),
    wkn: security.group(2),
    shares: _scaled(shares.group(1)!, shareScale).abs(),
    amount: 0,
    currency: 'EUR',
  );
}

_Booking _onvistaFee(String text) {
  final named = RegExp(
    r'Gattungsbezeichnung ISIN\s*\n(.+?)\s+([A-Z]{2}[A-Z0-9]{9}\d)',
  ).firstMatch(text);
  final shares = RegExp(r'STK\s+([\d.,]+)').firstMatch(text);
  final charge = RegExp(
    r'(\d{2})\.(\d{2})\.(\d{4})\s+\d+\s+EUR\s+([\d.]+,\d{2})',
  ).firstMatch(text);
  if (named == null || shares == null || charge == null) {
    throw StatementImportException(
      'This onvista fee is missing the security or the amount.',
    );
  }
  return _Booking(
    kind: _StatementKind.fee,
    date: _dmy(charge.group(1)!, charge.group(2)!, charge.group(3)!),
    name: named.group(1)!.trim(),
    isin: named.group(2),
    shares: _scaled(shares.group(1)!, shareScale).abs(),
    amount: _money(charge.group(4)!).abs(),
    currency: 'EUR',
  );
}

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
  if (RegExp(r'^\d{1,3}(\.\d{3})+$').hasMatch(text)) {
    text = text.replaceAll('.', '');
  } else if (text.contains(',') && text.contains('.')) {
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
