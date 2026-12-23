import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';

import 'jm_config.dart';
import 'jm_http_adapter.dart';

class JmHttpResponse<T> {
  const JmHttpResponse({
    required this.statusCode,
    required this.data,
    required this.setCookies,
    this.contentType,
  });

  final int statusCode;
  final T? data;
  final List<String> setCookies;
  final String? contentType;
}

class JmHttpClient {
  JmHttpClient({
    String? proxyAddress,
    String? dohProviderName,
    bool cfOptimizeEnabled = true,
    Duration connectTimeout = const Duration(seconds: 6),
    Duration receiveTimeout = const Duration(seconds: 14),
  }) : _dio = Dio(
          BaseOptions(
            connectTimeout: connectTimeout,
            receiveTimeout: receiveTimeout,
            sendTimeout: connectTimeout,
            validateStatus: (_) => true,
          ),
        ) {
    _proxyAddress = proxyAddress ?? '';
    _dohProviderName = dohProviderName ?? 'system';
    _cfOptimizeEnabled = cfOptimizeEnabled;
    configureDioPlatformAdapter(
      _dio,
      proxyAddress: _proxyAddress,
      dohProviderName: _dohProviderName,
      cfOptimizeEnabled: _cfOptimizeEnabled,
    );
  }

  final Dio _dio;
  String _proxyAddress = '';
  String _dohProviderName = 'system';
  bool _cfOptimizeEnabled = true;
  final Map<String, String> _cookieJar = {};

  String get proxyAddress => _proxyAddress;
  String get dohProviderName => _dohProviderName;
  bool get cfOptimizeEnabled => _cfOptimizeEnabled;
  Map<String, String> get cookies => Map.unmodifiable(_cookieJar);

  String get cookieHeader =>
      _cookieJar.entries.map((e) => '${e.key}=${e.value}').join('; ');

  void updateProxy(String proxyAddress) {
    _proxyAddress = proxyAddress.trim();
    configureDioPlatformAdapter(
      _dio,
      proxyAddress: _proxyAddress,
      dohProviderName: _dohProviderName,
      cfOptimizeEnabled: _cfOptimizeEnabled,
    );
  }

  void updateDohProvider(String dohProviderName) {
    _dohProviderName = dohProviderName.trim();
    configureDioPlatformAdapter(
      _dio,
      proxyAddress: _proxyAddress,
      dohProviderName: _dohProviderName,
      cfOptimizeEnabled: _cfOptimizeEnabled,
    );
  }

  void updateCfOptimizeEnabled(bool enabled) {
    _cfOptimizeEnabled = enabled;
    configureDioPlatformAdapter(
      _dio,
      proxyAddress: _proxyAddress,
      dohProviderName: _dohProviderName,
      cfOptimizeEnabled: _cfOptimizeEnabled,
    );
  }

  void resetConnectionPool() {
    configureDioPlatformAdapter(
      _dio,
      proxyAddress: _proxyAddress,
      dohProviderName: _dohProviderName,
      cfOptimizeEnabled: _cfOptimizeEnabled,
    );
  }

  void setCookies(Map<String, String> newCookies) {
    _cookieJar.addAll(newCookies);
  }

  void clearCookies() {
    _cookieJar.clear();
  }

  void ingestSetCookieHeaders(List<String> rawHeaders) {
    for (final header in rawHeaders) {
      final pair = header.split(';').first.trim();
      final eqIdx = pair.indexOf('=');
      if (eqIdx > 0) {
        final k = pair.substring(0, eqIdx).trim();
        final v = pair.substring(eqIdx + 1).trim();
        if (k.isEmpty) continue;
        // Guard against guest /setting responses clearing an active AVS login cookie.
        if (k == 'AVS' &&
            (v.isEmpty || v == 'deleted') &&
            (_cookieJar['AVS']?.isNotEmpty ?? false)) {
          continue;
        }
        _cookieJar[k] = v;
      }
    }
  }

  List<String> _decodeProxiedSetCookies(List<String> encodedHeaders) {
    final out = <String>[];
    for (final raw in encodedHeaders) {
      try {
        final decoded = utf8.decode(base64.decode(raw.trim()));
        final list = jsonDecode(decoded);
        if (list is List) {
          for (final item in list) {
            if (item != null) out.add(item.toString());
          }
          continue;
        }
      } catch (_) {}
      out.add(raw);
    }
    return out;
  }

  Future<JmHttpResponse<String>> getText(
    String url, {
    Map<String, dynamic>? queryParameters,
    Map<String, String>? headers,
    bool includeCookies = true,
    CancelToken? cancelToken,
  }) async {
    return _request<String>(
      method: 'GET',
      url: url,
      queryParameters: queryParameters,
      headers: headers,
      includeCookies: includeCookies,
      responseType: ResponseType.plain,
      cancelToken: cancelToken,
    );
  }

  Future<JmHttpResponse<String>> postForm(
    String url, {
    Map<String, dynamic>? formData,
    Map<String, String>? headers,
    bool includeCookies = true,
    CancelToken? cancelToken,
  }) async {
    return _request<String>(
      method: 'POST',
      url: url,
      body: formData,
      headers: headers,
      includeCookies: includeCookies,
      contentType: Headers.formUrlEncodedContentType,
      responseType: ResponseType.plain,
      cancelToken: cancelToken,
    );
  }

  Future<JmHttpResponse<Uint8List>> getBytes(
    String url, {
    Map<String, String>? headers,
    bool includeCookies = false,
    CancelToken? cancelToken,
  }) async {
    final resp = await _request<List<int>>(
      method: 'GET',
      url: url,
      headers: headers,
      includeCookies: includeCookies,
      responseType: ResponseType.bytes,
      cancelToken: cancelToken,
    );
    final raw = resp.data;
    final bytes = raw == null
        ? null
        : (raw is Uint8List ? raw : Uint8List.fromList(raw));
    return JmHttpResponse<Uint8List>(
      statusCode: resp.statusCode,
      data: bytes,
      setCookies: resp.setCookies,
      contentType: resp.contentType,
    );
  }

  Future<JmHttpResponse<T>> _request<T>({
    required String method,
    required String url,
    Map<String, dynamic>? queryParameters,
    Object? body,
    Map<String, String>? headers,
    String? contentType,
    required bool includeCookies,
    required ResponseType responseType,
    CancelToken? cancelToken,
  }) async {
    final targetUri = _mergeQuery(Uri.parse(url), queryParameters);
    final useWebProxy = kIsWeb && shouldUseWebLocalProxy();

    final finalHeaders = <String, String>{};
    if (headers != null) {
      finalHeaders.addAll(headers);
    }

    final cookieStr = includeCookies ? cookieHeader : '';

    String actualUrl;
    Map<String, String> wireHeaders;

    if (useWebProxy) {
      final origin = getWebLocalProxyOrigin();
      actualUrl =
          '$origin/__jm_proxy__?url=${Uri.encodeQueryComponent(targetUri.toString())}';
      wireHeaders = {};
      for (final entry in finalHeaders.entries) {
        final lower = entry.key.toLowerCase();
        if (lower == 'user-agent') {
          wireHeaders['X-JM-UA'] = entry.value;
        } else if (lower == 'referer') {
          wireHeaders['X-JM-Referer'] = entry.value;
        } else if (lower == 'cookie') {
          wireHeaders['X-JM-Cookie'] = entry.value;
        } else if (lower == 'x-requested-with') {
          wireHeaders['X-JM-XRW'] = entry.value;
        } else if (lower == 'accept-encoding') {
        } else {
          wireHeaders[entry.key] = entry.value;
        }
      }
      wireHeaders.putIfAbsent('X-JM-UA', () => JmConfig.defaultUserAgent);
      if (cookieStr.isNotEmpty) {
        wireHeaders.putIfAbsent('X-JM-Cookie', () => cookieStr);
      }
    } else {
      actualUrl = targetUri.toString();
      wireHeaders = Map<String, String>.from(finalHeaders);
      wireHeaders.putIfAbsent('user-agent', () => JmConfig.defaultUserAgent);
      wireHeaders.putIfAbsent('Accept-Encoding', () => 'gzip, deflate');
      if (cookieStr.isNotEmpty) {
        wireHeaders.putIfAbsent('cookie', () => cookieStr);
      }
    }

    final response = await _dio.request<T>(
      actualUrl,
      data: body,
      cancelToken: cancelToken,
      options: Options(
        method: method,
        headers: wireHeaders,
        contentType: contentType,
        responseType: responseType,
      ),
    );

    final setCookies = <String>[
      ...?response.headers['set-cookie'],
      ..._decodeProxiedSetCookies(response.headers['x-jm-set-cookie'] ?? const []),
    ];
    if (setCookies.isNotEmpty) {
      ingestSetCookieHeaders(setCookies);
    }

    return JmHttpResponse<T>(
      statusCode: response.statusCode ?? 0,
      data: response.data,
      setCookies: setCookies,
      contentType: response.headers.value('content-type'),
    );
  }

  Uri _mergeQuery(Uri uri, Map<String, dynamic>? query) {
    if (query == null || query.isEmpty) {
      return uri;
    }
    final merged = <String, String>{...uri.queryParameters};
    for (final entry in query.entries) {
      if (entry.value != null) {
        merged[entry.key] = entry.value.toString();
      }
    }
    return uri.replace(queryParameters: merged);
  }
}
