import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:pointycastle/export.dart';

import '../network/jm_config.dart';

class JmCrypto {
  const JmCrypto._();

  static String md5Hex(String input) {
    return md5.convert(utf8.encode(input)).toString();
  }

  static ({String token, String tokenParam}) buildTokenHeaders(
    String timestamp, {
    String? version,
    String? secret,
  }) {
    final ver = version ?? JmConfig.defaultAppVersion;
    final sec = secret ?? JmConfig.appTokenSecret;
    return (
      token: md5Hex('$timestamp$sec'),
      tokenParam: '$timestamp,$ver',
    );
  }

  /// Strips leading non-ASCII garbage (seen in BytePlus domain text payloads)
  /// and decrypts Base64 + AES-256-ECB + PKCS7 payload into UTF-8 text.
  static String decodeRespData(
    String rawBase64,
    String timestamp, {
    String? secret,
  }) {
    final sec = secret ?? JmConfig.appDataSecret;
    var text = rawBase64;
    while (text.isNotEmpty && text.codeUnitAt(0) > 127) {
      text = text.substring(1);
    }
    final cleanB64 = text.replaceAll(RegExp(r'\s+'), '');
    if (cleanB64.isEmpty) {
      throw const FormatException('Empty encrypted payload');
    }

    final cipherBytes = base64.decode(cleanB64);
    if (cipherBytes.isEmpty || cipherBytes.length % 16 != 0) {
      throw FormatException(
        'Invalid AES block size: ${cipherBytes.length} bytes',
      );
    }

    // MD5 hex string encoded as UTF-8 produces 32 bytes -> AES-256-ECB.
    final keyBytes = Uint8List.fromList(utf8.encode(md5Hex('$timestamp$sec')));
    final cipher = ECBBlockCipher(AESEngine())
      ..init(false, KeyParameter(keyBytes));

    final out = Uint8List(cipherBytes.length);
    var offset = 0;
    while (offset < cipherBytes.length) {
      offset += cipher.processBlock(cipherBytes, offset, out, offset);
    }

    final padLen = out.last;
    if (padLen <= 0 || padLen > 16 || padLen > out.length) {
      throw FormatException('Invalid PKCS7 padding length: $padLen');
    }
    for (var i = out.length - padLen; i < out.length; i++) {
      if (out[i] != padLen) {
        throw const FormatException('Corrupted PKCS7 padding bytes');
      }
    }

    return utf8.decode(out.sublist(0, out.length - padLen));
  }

  /// Helper used for round-trip unit tests.
  static String encodeRespData(
    String plainText,
    String timestamp, {
    String? secret,
  }) {
    final sec = secret ?? JmConfig.appDataSecret;
    final plainBytes = utf8.encode(plainText);
    final padLen = 16 - (plainBytes.length % 16);
    final padded = Uint8List(plainBytes.length + padLen)
      ..setRange(0, plainBytes.length, plainBytes)
      ..fillRange(plainBytes.length, plainBytes.length + padLen, padLen);

    final keyBytes = Uint8List.fromList(utf8.encode(md5Hex('$timestamp$sec')));
    final cipher = ECBBlockCipher(AESEngine())
      ..init(true, KeyParameter(keyBytes));

    final out = Uint8List(padded.length);
    var offset = 0;
    while (offset < padded.length) {
      offset += cipher.processBlock(padded, offset, out, offset);
    }
    return base64.encode(out);
  }

  /// Extracts a JSON object defensively even if PHP warnings prepend/append text.
  static Map<String, dynamic> extractJsonObject(String raw) {
    final trimmed = raw.trim().replaceFirst(RegExp(r'^\uFEFF'), '');
    if (trimmed.startsWith('{') && trimmed.endsWith('}')) {
      final parsed = jsonDecode(trimmed);
      if (parsed is Map<String, dynamic>) {
        return parsed;
      }
    }
    final firstBrace = trimmed.indexOf('{');
    final lastBrace = trimmed.lastIndexOf('}');
    if (firstBrace != -1 && lastBrace > firstBrace) {
      final sub = trimmed.substring(firstBrace, lastBrace + 1);
      final parsed = jsonDecode(sub);
      if (parsed is Map<String, dynamic>) {
        return parsed;
      }
    }
    final preview =
        trimmed.length > 120 ? '${trimmed.substring(0, 120)}...' : trimmed;
    throw FormatException('Response is not a JSON object: $preview');
  }
}
