import 'package:dio/dio.dart';

import 'jm_http_adapter_web.dart'
    if (dart.library.io) 'jm_http_adapter_io.dart' as impl;

void configureDioPlatformAdapter(
  Dio dio, {
  String? proxyAddress,
  String? dohProviderName,
  bool? cfOptimizeEnabled,
}) {
  impl.configureDioPlatformAdapter(
    dio,
    proxyAddress: proxyAddress,
    dohProviderName: dohProviderName,
    cfOptimizeEnabled: cfOptimizeEnabled,
  );
}

void clearSharedDohCache({bool resetTransport = true}) {
  impl.clearSharedDohCache(resetTransport: resetTransport);
}

bool shouldUseWebLocalProxy() => impl.shouldUseWebLocalProxy();

String getWebLocalProxyOrigin() => impl.getWebLocalProxyOrigin();
