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
void importBrokerStatement(Client client, String text) {
  final body = text.replaceAll('\r\n', '\n').replaceAll('\r', '\n');
  _book(client, _parseStatement(body));
}

void _book(Client client, _Booking booking) {
  if (booking.amount <= 0) {
    throw StatementImportException('The statement amount is missing.');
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
        currency: booking.currency,
        isin: isin,
        wkn: booking.wkn,
      );
  final account = _account(client, booking.currency);
  if (booking.kind == _StatementKind.dividend) {
    addCashTransaction(
      client,
      account: account,
      type: AccountTransactionType.dividends,
      date: booking.date,
      amount: booking.amount,
      security: security,
      tax: booking.tax,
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
    this.fees = 0,
    this.tax = 0,
  });

  final _StatementKind kind;
  final DateTime date;
  final String name;
  final int shares;
  final int amount;
  final String currency;
  final String? isin;
  final String? wkn;
  final int fees;
  final int tax;
}

_Booking _parseStatement(String text) {
  if (text.contains('TRADE REPUBLIC')) return _tradeRepublic(text);
  if (text.contains('Scalable Capital')) return _scalable(text);
  if (text.contains('ING-DiBa') || text.contains('ING DiBa')) return _ing(text);
  if (text.contains('Consorsbank')) return _consors(text);
  if (text.contains('flatex')) return _flatex(text);
  if (text.contains('Wertpapier Abrechnung')) return _dkb(text);
  return _comdirect(text);
}

_Booking _tradeRepublic(String text) {
  final trade = RegExp(
    r'(Kauf|Verkauf) am (\d{2})\.(\d{2})\.(\d{4})',
  ).firstMatch(text);
  final position = RegExp(
    r'^(.+?)\s+(\d+(?:,\d+)?)\s+Stk\.',
    multiLine: true,
  ).firstMatch(text);
  final total = RegExp(
    r'GESAMT\s+(-?[\d.]+,\d{2})\s+EUR',
  ).allMatches(text).lastOrNull;
  if (trade == null || position == null || total == null) {
    throw StatementImportException(
      'This Trade Republic statement is missing the trade, the shares, or the total.',
    );
  }
  final isin = _isin(text);
  final nameLine = position.group(1)!.trim();
  final after = text
      .split('\n')
      .skipWhile((line) => !line.contains('Stk.'))
      .skip(1);
  final extra = after.isEmpty ? '' : after.first.trim();
  final name = extra.isEmpty || _isin(extra) != null
      ? nameLine
      : '$nameLine $extra';
  final fee = RegExp(
    r'Fremdkostenzuschlag\s+-?([\d.]+,\d{2})\s+EUR',
  ).firstMatch(text);
  return _Booking(
    kind: trade.group(1) == 'Verkauf'
        ? _StatementKind.sell
        : _StatementKind.buy,
    date: _dmy(trade.group(2)!, trade.group(3)!, trade.group(4)!),
    name: name,
    isin: isin,
    shares: _scaled(position.group(2)!, shareScale),
    amount: _money(total.group(1)!).abs(),
    currency: 'EUR',
    fees: fee == null ? 0 : _money(fee.group(1)!).abs(),
  );
}

_Booking _scalable(String text) {
  final trade = RegExp(
    r'^(Kauf|Verkauf)\s+(.+?)\s+([\d.]+,\d+)\s+Stk\.',
    multiLine: true,
  ).firstMatch(text);
  final when = RegExp(
    r'Ausführung\s+(\d{2})\.(\d{2})\.(\d{4})',
  ).firstMatch(text);
  final total = RegExp(r'Total\s+([\d.]+,\d{2})\s+EUR').firstMatch(text);
  if (trade == null || when == null || total == null) {
    throw StatementImportException(
      'This Scalable Capital statement is missing the trade or the total.',
    );
  }
  final fee = RegExp(
    r'Ordergebühren\s+\+?([\d.]+,\d{2})\s+EUR',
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

_Booking _ing(String text) {
  final isin = RegExp(
    r'ISIN \(WKN\)\s+([A-Z]{2}[A-Z0-9]{9}\d)\s+\(([A-Z0-9]+)\)',
  ).firstMatch(text);
  final title = RegExp(r'Wertpapierbezeichnung\s+(.+)').firstMatch(text);
  final shares = RegExp(r'Nominale\s+Stück\s+([\d.]+,\d+)').firstMatch(text);
  final when = RegExp(
    r'Ausführungstag[^\n]*?(\d{2})\.(\d{2})\.(\d{4})',
  ).firstMatch(text);
  final total = RegExp(
    r'Endbetrag zu Ihren Lasten\s+EUR\s+([\d.]+,\d{2})',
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
  );
}

_Booking _dkb(String text) {
  final row = RegExp(
    r'^EUR\s+([\d.]+,\d{2})\s+(.+?)\s+([A-Z]{2}[A-Z0-9]{9}\d)\s+\(([A-Z0-9]+)\)',
    multiLine: true,
  ).firstMatch(text);
  final when = RegExp(
    r'Schlusstag[^\n]*?(\d{2})\.(\d{2})\.(\d{4})',
  ).firstMatch(text);
  final total = RegExp(
    r'Ausmachender Betrag\s+([\d.]+,\d{2})-?\s+EUR',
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
  );
}

_Booking _consors(String text) {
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
  );
}

_Booking _flatex(String text) {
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

enum _StatementKind { buy, sell, dividend }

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
