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

/// Reads a comdirect purchase, sale, or dividend from statement text.
///
/// The text is the kind PDFBox writes out: one line per visual row. A PDF
/// is accepted by [importBrokerPdf], which pulls those strings out of the
/// page content first. Other brokers, and scanned pages with no text, are
/// left unread.
void importBrokerStatement(Client client, String text) {
  final body = text.replaceAll('\r\n', '\n').replaceAll('\r', '\n');
  final kind = _kind(body);
  final isin = _isin(body);
  final name = _securityName(body, isin);
  final date = _statementDate(body);
  final shares = _shares(body);
  final settlement = _settlement(body, kind);
  if (settlement.amount <= 0) {
    throw StatementImportException('The statement amount is missing.');
  }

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
        name: name,
        currency: settlement.currency,
        isin: isin,
      );
  final account = _account(client, settlement.currency);
  final note = 'Imported statement';

  if (kind == _StatementKind.dividend) {
    addCashTransaction(
      client,
      account: account,
      type: AccountTransactionType.dividends,
      date: date,
      amount: settlement.amount,
      security: security,
      tax: settlement.tax,
      note: note,
    );
    return;
  }

  if (security.currency != account.currency) {
    throw StatementImportException(
      '${security.label} is in ${security.currency}, and this statement settles in ${account.currency}.',
    );
  }
  if (shares <= 0) {
    throw StatementImportException(
      'The statement does not say how many shares were traded.',
    );
  }
  final portfolio = _portfolio(client, account);
  addTrade(
    client,
    portfolio: portfolio,
    account: account,
    security: security,
    type: kind == _StatementKind.buy
        ? PortfolioTransactionType.buy
        : PortfolioTransactionType.sell,
    date: date,
    shares: shares,
    amount: settlement.amount,
    note: note,
  );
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
    'This statement is not a comdirect purchase, sale, or dividend.',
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
