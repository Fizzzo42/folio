import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:pointycastle/export.dart';

/// Portfolio Performance's encrypted-file signature. Nine bytes, not eight.
const portfolioCipherSignature = [80, 79, 82, 84, 70, 79, 76, 73, 79];

/// Salt from Portfolio Performance's client factory. The negative Java bytes
/// are the same values unsigned.
final Uint8List _salt = Uint8List.fromList([
  112, 67, 103, 107, 164, 131, 144, 161, //
  159, 142, 117, 200, 203, 187, 231, 228,
]);

const _iterations = 65536;
const _ivLength = 16;

class DecryptedPortfolio {
  DecryptedPortfolio({
    required this.contentType,
    required this.version,
    required this.body,
  });

  /// 1 is XML, 2 is protobuf.
  final int contentType;
  final int version;
  final Uint8List body;
}

bool portfolioBytesAreEncrypted(List<int> bytes) {
  if (bytes.length < portfolioCipherSignature.length) return false;
  for (var i = 0; i < portfolioCipherSignature.length; i++) {
    if (bytes[i] != portfolioCipherSignature[i]) return false;
  }
  return true;
}

/// Decrypt a Portfolio Performance file.
///
/// The key is PBKDF2-HMAC-SHA1, 65536 rounds, over the password as UTF-8.
/// The cipher is AES-CBC with PKCS7 padding. Method byte 0 is AES-128 and 1
/// is AES-256. A wrong password fails the padding check or the content-type
/// check that follows it.
DecryptedPortfolio decryptPortfolio(Uint8List bytes, String password) {
  const header = 9 + 1 + _ivLength;
  if (bytes.length < header + 16 || !portfolioBytesAreEncrypted(bytes)) {
    throw FormatException('This file is not an encrypted portfolio.');
  }
  final method = bytes[9];
  final keyLength = method == 1 ? 32 : 16;
  final iv = Uint8List.sublistView(bytes, 10, 10 + _ivLength);
  final ciphertext = Uint8List.sublistView(bytes, header);
  Uint8List plain;
  try {
    plain = _aes(
      ciphertext,
      _deriveKey(password, keyLength),
      iv,
      encrypt: false,
    );
  } on ArgumentError {
    throw const FormatException('The password does not open this file.');
  }
  if (plain.length < 8) {
    throw const FormatException('The password does not open this file.');
  }
  final view = ByteData.sublistView(plain);
  final contentType = view.getInt32(0, Endian.big);
  final version = view.getInt32(4, Endian.big);
  if (contentType < 1 || contentType > 2 || version < 1 || version > 90) {
    throw const FormatException('The password does not open this file.');
  }
  final Archive archive;
  try {
    archive = ZipDecoder().decodeBytes(Uint8List.sublistView(plain, 8));
  } catch (_) {
    throw const FormatException('The password does not open this file.');
  }
  ArchiveFile? entry;
  for (final file in archive.files) {
    if (!file.isFile) continue;
    entry = file;
    if (file.name.split('/').last == 'data') break;
  }
  if (entry == null) {
    throw const FormatException('The encrypted portfolio has no data entry.');
  }
  return DecryptedPortfolio(
    contentType: contentType,
    version: version,
    body: Uint8List.fromList(entry.content),
  );
}

/// Encrypt [body] the way Portfolio Performance writes a password-protected file.
///
/// [contentType] is 1 for XML and 2 for protobuf. AES-256 is the default.
Uint8List encryptPortfolio(
  Uint8List body,
  String password, {
  int contentType = 1,
  int version = 70,
  bool aes256 = true,
}) {
  final archive = Archive()..addFile(ArchiveFile('data', body.length, body));
  final zipped = ZipEncoder().encode(archive);
  final plain = Uint8List(8 + zipped.length);
  final header = ByteData.sublistView(plain);
  header.setInt32(0, contentType, Endian.big);
  header.setInt32(4, version, Endian.big);
  plain.setRange(8, plain.length, zipped);

  final key = _deriveKey(password, aes256 ? 32 : 16);
  final iv = Uint8List(_ivLength);
  final random = Random.secure();
  for (var i = 0; i < iv.length; i++) {
    iv[i] = random.nextInt(256);
  }
  final ciphertext = _aes(plain, key, iv, encrypt: true);

  final out = BytesBuilder(copy: false);
  out.add(portfolioCipherSignature);
  out.addByte(aes256 ? 1 : 0);
  out.add(iv);
  out.add(ciphertext);
  return out.toBytes();
}

Uint8List _deriveKey(String password, int length) {
  final derivator = PBKDF2KeyDerivator(HMac(SHA1Digest(), 64));
  derivator.init(Pbkdf2Parameters(_salt, _iterations, length));
  return derivator.process(utf8.encode(password));
}

Uint8List _aes(
  Uint8List input,
  Uint8List key,
  Uint8List iv, {
  required bool encrypt,
}) {
  final cipher = PaddedBlockCipherImpl(
    PKCS7Padding(),
    CBCBlockCipher(AESEngine()),
  );
  cipher.init(
    encrypt,
    PaddedBlockCipherParameters<ParametersWithIV<KeyParameter>, Null>(
      ParametersWithIV<KeyParameter>(KeyParameter(key), iv),
      null,
    ),
  );
  return cipher.process(input);
}
