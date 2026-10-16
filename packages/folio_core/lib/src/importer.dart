import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:xml/xml.dart';

import 'model.dart';
import 'proto_import.dart';
import 'xml_import.dart';

enum PortfolioFileKind { xml, xmlZip, protobuf, protobufZip }

class PortfolioFormatException implements Exception {
  PortfolioFormatException(this.message);
  final String message;

  @override
  String toString() => message;
}

class ImportResult {
  ImportResult({required this.client, required this.kind, required this.warnings});

  final Client client;
  final PortfolioFileKind kind;
  final List<String> warnings;
}

const _encryptedSignature = [80, 79, 82, 84, 70, 79, 76, 73, 79]; // PORTFOLIO

ImportResult importPortfolioBytes(List<int> input, {String? name}) {
  final bytes = _stripBom(Uint8List.fromList(input));
  if (bytes.isEmpty) {
    throw PortfolioFormatException('The file is empty.');
  }
  if (_startsWith(bytes, _encryptedSignature)) {
    throw PortfolioFormatException(
      'This file is encrypted. Folio cannot open password-protected Portfolio Performance files yet.',
    );
  }
  if (bytes.length >= 4 && bytes[0] == 0x50 && bytes[1] == 0x4B && bytes[2] == 0x03 && bytes[3] == 0x04) {
    return _importZip(bytes);
  }
  if (_looksLikeXml(bytes)) {
    return _importXml(utf8.decode(bytes));
  }
  if (bytes.length >= protobufSignature.length && utf8.decode(bytes.sublist(0, protobufSignature.length), allowMalformed: true) == protobufSignature) {
    final client = importProtobuf(bytes);
    return ImportResult(client: client, kind: PortfolioFileKind.protobuf, warnings: const []);
  }
  final label = name == null ? 'This file' : '"$name"';
  throw PortfolioFormatException('$label is not a Portfolio Performance XML or protobuf file.');
}

ImportResult _importZip(Uint8List bytes) {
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
    if (_startsWith(payload, _encryptedSignature)) {
      throw PortfolioFormatException(
        'This file is encrypted. Folio cannot open password-protected Portfolio Performance files yet.',
      );
    }
    final client = importProtobuf(payload);
    return ImportResult(client: client, kind: PortfolioFileKind.protobufZip, warnings: const []);
  }
  if (xml != null) {
    final result = _importXml(utf8.decode(xml.content));
    return ImportResult(client: result.client, kind: PortfolioFileKind.xmlZip, warnings: result.warnings);
  }
  throw PortfolioFormatException('The archive does not contain data.xml or data.portfolio.');
}

ImportResult _importXml(String xml) {
  try {
    final importer = XmlPortfolioImporter();
    final client = importer.import(xml);
    return ImportResult(client: client, kind: PortfolioFileKind.xml, warnings: importer.warnings);
  } on XmlException catch (error) {
    throw PortfolioFormatException('The XML could not be parsed. ${error.message}');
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

bool _startsWith(Uint8List bytes, List<int> prefix) {
  if (bytes.length < prefix.length) return false;
  for (var i = 0; i < prefix.length; i++) {
    if (bytes[i] != prefix[i]) return false;
  }
  return true;
}

Uint8List _stripBom(Uint8List bytes) {
  if (bytes.length >= 3 && bytes[0] == 0xEF && bytes[1] == 0xBB && bytes[2] == 0xBF) {
    return Uint8List.sublistView(bytes, 3);
  }
  return bytes;
}
