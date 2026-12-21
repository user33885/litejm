import 'package:dio/dio.dart';

import 'jm_http_adapter_web.dart'
    if (dart.library.io) 'jm_http_adapter_io.dart' as impl;

void configureDioPlatformAdapter(
  Dio dio, {
  String? proxyAddress,
  String? dohProviderName,
}) {
  impl.configureDioPlatformAdapter(
    dio,
    proxyAddress: proxyAddress,
    dohProviderName: dohProviderName,
  );
}

bool shouldUseWebLocalProxy() => impl.shouldUseWebLocalProxy();

String getWebLocalProxyOrigin() => impl.getWebLocalProxyOrigin();
