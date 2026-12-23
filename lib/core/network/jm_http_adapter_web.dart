import 'package:dio/dio.dart';

void configureDioPlatformAdapter(
  Dio dio, {
  String? proxyAddress,
  String? dohProviderName,
  bool? cfOptimizeEnabled,
}) {}

void clearSharedDohCache({bool resetTransport = true}) {}

bool shouldUseWebLocalProxy() {
  final host = Uri.base.host.toLowerCase();
  return host == 'localhost' || host == '127.0.0.1' || host == '::1';
}

String getWebLocalProxyOrigin() {
  return Uri.base.origin;
}
