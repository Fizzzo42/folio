import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:xml/xml.dart';

import 'crypto.dart';
import 'model.dart';
import 'proto_import.dart';
import 'xml_import.dart';

enum PortfolioFileKind { xml, xmlZip, protobuf, protobufZip }

class PortfolioFormatException implements Exception {
  PortfolioFormatException(this.message, {this.needsPassword = false});
  final String message;

  /// The bytes are an encrypted portfolio and no password was supplied.
  final bool needsPassword;

  @override
  String toString() => message;
}

class ImportResult {
  ImportResult({
    required this.client,
    required this.kind,
    required this.warnings,
  });

  final Client client;
  final PortfolioFileKind kind;
  final List<String> warnings;
}

ImportResult importPortfolioBytes(
  List<int> input, {
  String? name,
  String? password,
}) {
  final bytes = _stripBom(Uint8List.fromList(input));
  if (bytes.isEmpty) {
    throw PortfolioFormatException('The file is empty.');
  }
  if (portfolioBytesAreEncrypted(bytes)) {
    return _importEncrypted(bytes, password);
  }
  if (bytes.length >= 4 &&
      bytes[0] == 0x50 &&
      bytes[1] == 0x4B &&
      bytes[2] == 0x03 &&
      bytes[3] == 0x04) {
    return _importZip(bytes, password);
  }
  if (_looksLikeXml(bytes)) {
    return _importXml(utf8.decode(bytes));
  }
  if (bytes.length >= protobufSignature.length &&
      utf8.decode(
            bytes.sublist(0, protobufSignature.length),
            allowMalformed: true,
          ) ==
          protobufSignature) {
    final client = importProtobuf(bytes);
    return ImportResult(
      client: client,
      kind: PortfolioFileKind.protobuf,
      warnings: const [],
    );
  }
  final label = name == null ? 'This file' : '"$name"';
  throw PortfolioFormatException(
    '$label is not a Portfolio Performance XML or protobuf file.',
  );
}

ImportResult _importEncrypted(Uint8List bytes, String? password) {
  if (password == null) {
    throw PortfolioFormatException(
      'This file is password-protected.',
      needsPassword: true,
    );
  }
  final DecryptedPortfolio decrypted;
  try {
    decrypted = decryptPortfolio(bytes, password);
  } on FormatException catch (error) {
    throw PortfolioFormatException(error.message);
  }
  if (decrypted.contentType == 2) {
    final client = importProtobuf(decrypted.body);
    return ImportResult(
      client: client,
      kind: PortfolioFileKind.protobuf,
      warnings: const [],
    );
  }
  return _importXml(utf8.decode(decrypted.body));
}

ImportResult _importZip(Uint8List bytes, String? password) {
  final Archive archive;
  try {
    archive = ZipDecoder().decodeBytes(bytes);
  } catch (error) {
    throw PortfolioFormatException('The zip archive could not be read.');
  }
  ArchiveFile? portfolio;
  ArchiveFile? xml;
  for (final file in archive.files) {
    if (!file.isFile) continue;
    final path = file.name.replaceAll('\\', '/');
    final base = path.split('/').last.toLowerCase();
    if (base == 'data.portfolio') portfolio = file;
    if (base == 'data.xml' || base.endsWith('.xml')) xml ??= file;
  }
  if (portfolio != null) {
    final payload = Uint8List.fromList(portfolio.content);
    if (portfolioBytesAreEncrypted(payload)) {
      return _importEncrypted(payload, password);
    }
    final client = importProtobuf(payload);
    return ImportResult(
      client: client,
      kind: PortfolioFileKind.protobufZip,
      warnings: const [],
    );
  }
  if (xml != null) {
    final result = _importXml(utf8.decode(xml.content));
    return ImportResult(
      client: result.client,
      kind: PortfolioFileKind.xmlZip,
      warnings: result.warnings,
    );
  }
  throw PortfolioFormatException(
    'The archive does not contain data.xml or data.portfolio.',
  );
}

ImportResult _importXml(String xml) {
  try {
    final importer = XmlPortfolioImporter();
    final client = importer.import(xml);
    return ImportResult(
      client: client,
      kind: PortfolioFileKind.xml,
      warnings: importer.warnings,
    );
  } on XmlException catch (error) {
    throw PortfolioFormatException(
      'The XML could not be parsed. ${error.message}',
    );
  } on FormatException catch (error) {
    throw PortfolioFormatException(error.message);
  }
}

bool _looksLikeXml(Uint8List bytes) {
  var index = 0;
  while (index < bytes.length && index < 64) {
    final byte = bytes[index];
    if (byte == 0x20 || byte == 0x09 || byte == 0x0A || byte == 0x0D) {
      index++;
      continue;
    }
    return byte == 0x3C;
  }
  return false;
}

Uint8List _stripBom(Uint8List bytes) {
  if (bytes.length >= 3 &&
      bytes[0] == 0xEF &&
      bytes[1] == 0xBB &&
      bytes[2] == 0xBF) {
    return Uint8List.sublistView(bytes, 3);
  }
  return bytes;
}
