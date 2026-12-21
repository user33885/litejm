import 'dart:async';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';

Future<String> downloadUrlToFileAndHash({
  required Dio dio,
  required String url,
  required String savePath,
  required void Function(int received, int total) onProgress,
  CancelToken? cancelToken,
}) async {
  final partPath = '$savePath.part';
  final partFile = File(partPath);
  if (await partFile.exists()) {
    await partFile.delete();
  }

  final resp = await dio.get<ResponseBody>(
    url,
    cancelToken: cancelToken,
    options: Options(
      responseType: ResponseType.stream,
      followRedirects: true,
      maxRedirects: 6,
      receiveTimeout: const Duration(minutes: 10),
    ),
  );

  if (resp.statusCode != 200 || resp.data == null) {
    throw DioException(
      requestOptions: resp.requestOptions,
      response: resp,
      message: 'HTTP ${resp.statusCode}',
    );
  }

  final totalHeader =
      int.tryParse(resp.headers.value(Headers.contentLengthHeader) ?? '') ?? 0;
  final sink = partFile.openWrite();
  final digestCollector = _SingleDigestSink();
  final hasher = sha256.startChunkedConversion(digestCollector);

  var received = 0;
  try {
    await for (final chunk in resp.data!.stream) {
      if (cancelToken?.isCancelled ?? false) {
        throw DioException(
          requestOptions: resp.requestOptions,
          type: DioExceptionType.cancel,
          message: '下载已取消',
        );
      }
      sink.add(chunk);
      hasher.add(chunk);
      received += chunk.length;
      onProgress(received, totalHeader);
    }
    await sink.flush();
    await sink.close();
    hasher.close();
  } catch (e) {
    await sink.close();
    if (await partFile.exists()) {
      try {
        await partFile.delete();
      } catch (_) {}
    }
    rethrow;
  }

  final targetFile = File(savePath);
  if (await targetFile.exists()) {
    await targetFile.delete();
  }
  await partFile.rename(savePath);
  return digestCollector.value.toString().toLowerCase();
}

Future<String?> sha256HexOfFileIfExists(String path) async {
  final file = File(path);
  if (!await file.exists()) return null;
  final digestCollector = _SingleDigestSink();
  final hasher = sha256.startChunkedConversion(digestCollector);
  await for (final chunk in file.openRead()) {
    hasher.add(chunk);
  }
  hasher.close();
  return digestCollector.value.toString().toLowerCase();
}

class _SingleDigestSink implements Sink<Digest> {
  Digest? _value;

  Digest get value => _value!;

  @override
  void add(Digest data) {
    _value = data;
  }

  @override
  void close() {}
}
