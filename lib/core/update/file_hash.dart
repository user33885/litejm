import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';

import 'file_hash_web.dart'
    if (dart.library.io) 'file_hash_io.dart' as impl;

String sha256HexOfBytes(Uint8List bytes) {
  return sha256.convert(bytes).toString().toLowerCase();
}

Future<String> downloadUrlToFileAndHash({
  required Dio dio,
  required String url,
  required String savePath,
  required void Function(int received, int total) onProgress,
  CancelToken? cancelToken,
}) {
  return impl.downloadUrlToFileAndHash(
    dio: dio,
    url: url,
    savePath: savePath,
    onProgress: onProgress,
    cancelToken: cancelToken,
  );
}

Future<String?> sha256HexOfFileIfExists(String path) {
  return impl.sha256HexOfFileIfExists(path);
}
