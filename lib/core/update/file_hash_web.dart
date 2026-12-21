import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';

Future<String> downloadUrlToFileAndHash({
  required Dio dio,
  required String url,
  required String savePath,
  required void Function(int received, int total) onProgress,
  CancelToken? cancelToken,
}) async {
  final resp = await dio.get<List<int>>(
    url,
    cancelToken: cancelToken,
    onReceiveProgress: onProgress,
    options: Options(responseType: ResponseType.bytes),
  );
  if (resp.statusCode != 200 || resp.data == null) {
    throw DioException(
      requestOptions: resp.requestOptions,
      response: resp,
      message: 'HTTP ${resp.statusCode}',
    );
  }
  return sha256.convert(Uint8List.fromList(resp.data!)).toString().toLowerCase();
}

Future<String?> sha256HexOfFileIfExists(String path) async => null;
