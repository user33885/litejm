import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:dio/io.dart';

import 'doh_resolver.dart';
import 'socks5_connector.dart';

final DohResolver _sharedDohResolver = DohResolver(provider: DohProvider.system);

DohProvider _parseDohProvider(String? raw) {
  final clean = (raw ?? '').trim();
  for (final p in DohProvider.values) {
    if (p.name == clean) return p;
  }
  return DohProvider.system;
}

void configureDioPlatformAdapter(
  Dio dio, {
  String? proxyAddress,
  String? dohProviderName,
}) {
  final trimmed = proxyAddress?.trim() ?? '';
  if (dohProviderName != null) {
    _sharedDohResolver.setProvider(_parseDohProvider(dohProviderName));
  }

  final socks5Config = Socks5ProxyConfig.tryParse(trimmed);
  Socks5LocalBridge? activeSocksBridge;
  Future<Socks5LocalBridge>? bridgeFuture;
  if (socks5Config != null) {
    bridgeFuture = Socks5LocalBridge.obtain(socks5Config).then((bridge) {
      activeSocksBridge = bridge;
      return bridge;
    });
  }

  dio.interceptors.removeWhere((i) => i is _Socks5ReadyInterceptor);
  if (bridgeFuture != null) {
    dio.interceptors.insert(0, _Socks5ReadyInterceptor(bridgeFuture));
  }

  final detectedWindowsProxy =
      trimmed.isEmpty && Platform.isWindows ? _detectWindowsSystemProxy() : '';

  try {
    dio.httpClientAdapter.close(force: false);
  } catch (_) {}

  dio.httpClientAdapter = IOHttpClientAdapter(
    createHttpClient: () {
      final client = HttpClient()
        ..maxConnectionsPerHost = 8
        ..idleTimeout = const Duration(seconds: 30)
        ..autoUncompress = true;

      if (socks5Config != null) {
        client.findProxy = (_) {
          final b = activeSocksBridge;
          return b != null ? 'PROXY ${b.localProxyAddress}; DIRECT' : 'DIRECT';
        };
      } else if (trimmed.isNotEmpty) {
        final cleaned = trimmed
            .replaceFirst(RegExp(r'^https?://', caseSensitive: false), '');
        client.findProxy = (_) => 'PROXY $cleaned; DIRECT';
      } else if (detectedWindowsProxy.isNotEmpty) {
        client.findProxy = (uri) {
          final envProxy = HttpClient.findProxyFromEnvironment(uri);
          if (envProxy != 'DIRECT') return envProxy;
          return detectedWindowsProxy;
        };
      } else {
        client.findProxy = HttpClient.findProxyFromEnvironment;
      }

      client.connectionFactory =
          (Uri uri, String? proxyHost, int? proxyPort) async {
        // When routed through an HTTP/SOCKS5-bridge proxy, connect plain TCP to
        // the proxy and let HttpClient issue CONNECT + TLS handshake itself.
        if (proxyHost != null && proxyPort != null) {
          return Socket.startConnect(proxyHost, proxyPort);
        }

        final targetPort =
            uri.hasPort ? uri.port : (uri.scheme == 'https' ? 443 : 80);

        final isLocal = uri.host == 'localhost' ||
            uri.host == '127.0.0.1' ||
            uri.host == '::1';
        if (!isLocal && _sharedDohResolver.provider != DohProvider.system) {
          final ips = await _sharedDohResolver.resolve(uri.host);
          if (ips.isNotEmpty) {
            return _startDohConnectTask(uri, ips, targetPort);
          }
        }

        if (uri.scheme == 'https') {
          return SecureSocket.startConnect(uri.host, targetPort);
        }
        return Socket.startConnect(uri.host, targetPort);
      };

      return client;
    },
  );
}

ConnectionTask<Socket> _startDohConnectTask(
  Uri uri,
  List<InternetAddress> ips,
  int port,
) {
  var cancelled = false;
  Socket? activeRaw;
  ConnectionTask<Socket>? activeTask;

  Future<Socket> connect() async {
    Object? lastErr;
    for (final ip in ips.take(2)) {
      if (cancelled) throw const SocketException('Connection cancelled');
      try {
        final task = await Socket.startConnect(ip, port);
        activeTask = task;
        final raw = await task.socket;
        if (cancelled) {
          raw.destroy();
          throw const SocketException('Connection cancelled');
        }
        if (uri.scheme == 'https') {
          activeRaw = raw;
          final secured = await SecureSocket.secure(raw, host: uri.host);
          activeRaw = null;
          if (cancelled) {
            secured.destroy();
            throw const SocketException('Connection cancelled');
          }
          return secured;
        }
        return raw;
      } catch (e) {
        activeRaw?.destroy();
        activeRaw = null;
        lastErr = e;
      }
    }

    if (cancelled) throw const SocketException('Connection cancelled');
    final fallbackTask = uri.scheme == 'https'
        ? await SecureSocket.startConnect(uri.host, port)
        : await Socket.startConnect(uri.host, port);
    activeTask = fallbackTask;
    try {
      return await fallbackTask.socket;
    } catch (_) {
      if (lastErr != null) throw lastErr;
      rethrow;
    }
  }

  return ConnectionTask.fromSocket(connect(), () {
    cancelled = true;
    activeTask?.cancel();
    activeRaw?.destroy();
  });
}

String _detectWindowsSystemProxy() {
  try {
    const regPath =
        r'HKCU\Software\Microsoft\Windows\CurrentVersion\Internet Settings';
    final enabledRes = Process.runSync(
      'reg',
      ['query', regPath, '/v', 'ProxyEnable'],
      runInShell: false,
    );
    if (enabledRes.exitCode != 0) return '';
    final enabledOut = enabledRes.stdout.toString();
    if (!RegExp(r'0x1\b', caseSensitive: false).hasMatch(enabledOut)) {
      return '';
    }

    final serverRes = Process.runSync(
      'reg',
      ['query', regPath, '/v', 'ProxyServer'],
      runInShell: false,
    );
    if (serverRes.exitCode != 0) return '';
    final match = RegExp(r'ProxyServer\s+REG_SZ\s+(.+)')
        .firstMatch(serverRes.stdout.toString());
    if (match == null) return '';

    final raw = match.group(1)!.trim();
    if (raw.isEmpty) return '';

    if (!raw.contains('=')) {
      final cleaned =
          raw.replaceFirst(RegExp(r'^https?://', caseSensitive: false), '');
      return 'PROXY $cleaned; DIRECT';
    }

    String? pick;
    for (final entry in raw.split(';')) {
      final parts = entry.split('=');
      if (parts.length != 2) continue;
      final scheme = parts[0].trim().toLowerCase();
      final addr = parts[1].trim();
      if (addr.isEmpty) continue;
      if (scheme == 'https') {
        return 'PROXY $addr; DIRECT';
      }
      if (scheme == 'http') {
        pick = 'PROXY $addr; DIRECT';
      }
    }
    return pick ?? '';
  } catch (_) {
    return '';
  }
}

bool shouldUseWebLocalProxy() => false;

String getWebLocalProxyOrigin() => '';

class _Socks5ReadyInterceptor extends Interceptor {
  _Socks5ReadyInterceptor(this._readyFuture);

  final Future<Socks5LocalBridge> _readyFuture;

  @override
  Future<void> onRequest(
    RequestOptions options,
    RequestInterceptorHandler handler,
  ) async {
    try {
      await _readyFuture.timeout(const Duration(seconds: 3));
    } catch (_) {}
    handler.next(options);
  }
}
