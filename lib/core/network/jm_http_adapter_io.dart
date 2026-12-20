import 'dart:io';

import 'package:dio/dio.dart';
import 'package:dio/io.dart';

void configureDioPlatformAdapter(
  Dio dio, {
  String? proxyAddress,
}) {
  final trimmed = proxyAddress?.trim() ?? '';
  dio.httpClientAdapter = IOHttpClientAdapter(
    createHttpClient: () {
      final client = HttpClient();
      if (trimmed.isNotEmpty) {
        final cleaned = trimmed
            .replaceFirst(RegExp(r'^https?://', caseSensitive: false), '')
            .replaceFirst(RegExp(r'^socks5?://', caseSensitive: false), '');
        client.findProxy = (_) => 'PROXY $cleaned; DIRECT';
      } else {
        client.findProxy = HttpClient.findProxyFromEnvironment;
      }
      return client;
    },
  );
}

bool shouldUseWebLocalProxy() => false;

String getWebLocalProxyOrigin() => '';
