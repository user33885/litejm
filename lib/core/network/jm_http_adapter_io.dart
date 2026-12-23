import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:dio/io.dart';

import 'cf_cidr.dart';
import 'cloudflare_ip_optimizer_io.dart';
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

void clearSharedDohCache({bool resetTransport = true}) {
  _sharedDohResolver.clearCache(resetTransport: resetTransport);
}

void configureDioPlatformAdapter(
  Dio dio, {
  String? proxyAddress,
  String? dohProviderName,
  bool? cfOptimizeEnabled,
}) {
  final trimmed = proxyAddress?.trim() ?? '';
  if (dohProviderName != null) {
    _sharedDohResolver.setProvider(_parseDohProvider(dohProviderName));
  }
  if (cfOptimizeEnabled != null) {
    sharedCloudflareOptimizer.setEnabled(cfOptimizeEnabled);
  }

  final socks5Config = Socks5ProxyConfig.tryParse(trimmed);
  Socks5LocalBridge? activeSocksBridge;
  Future<Socks5LocalBridge>? bridgeFuture;
  if (socks5Config != null) {
    bridgeFuture = Socks5LocalBridge.obtain(socks5Config).then((bridge) {
      activeSocksBridge = bridge;
      return bridge;
    });
    unawaited(bridgeFuture.then((_) {}, onError: (_) {}));
  }

  dio.interceptors.removeWhere((i) => i is _Socks5ReadyInterceptor);
  if (bridgeFuture != null) {
    dio.interceptors.insert(0, _Socks5ReadyInterceptor(bridgeFuture));
  }

  final detectedWindowsProxy =
      trimmed.isEmpty && Platform.isWindows ? _detectWindowsSystemProxy() : '';

  final previousAdapter = dio.httpClientAdapter;

  dio.httpClientAdapter = IOHttpClientAdapter(
    createHttpClient: () {
      final client = HttpClient()
        ..maxConnectionsPerHost = 8
        ..idleTimeout = const Duration(seconds: 25)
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
        if (isLocal) {
          if (uri.scheme == 'https') {
            return SecureSocket.startConnect(uri.host, targetPort);
          }
          return Socket.startConnect(uri.host, targetPort);
        }

        final candidates = <InternetAddress>[];
        final seen = <String>{};
        final optimizedSet = <String>{};

        void addCandidate(InternetAddress addr, {bool isOptimized = false}) {
          if (seen.add(addr.address)) {
            candidates.add(addr);
            if (isOptimized) optimizedSet.add(addr.address);
          }
        }

        if (uri.scheme == 'https' &&
            sharedCloudflareOptimizer.enabled &&
            sharedCloudflareOptimizer.isCloudflareHost(uri.host)) {
          final optIps = sharedCloudflareOptimizer.candidateIpsForHost(
            uri.host,
            limit: 2,
          );
          if (optIps.isEmpty) {
            unawaited(sharedCloudflareOptimizer.warmUpIfNeeded());
          } else {
            for (final raw in optIps) {
              final parsed = InternetAddress.tryParse(raw);
              if (parsed != null) addCandidate(parsed, isOptimized: true);
            }
          }
        }

        // 2. Resolve via DoH (dual-stack A + AAAA) when enabled.
        if (_sharedDohResolver.provider != DohProvider.system) {
          final dohIps = await _sharedDohResolver.resolve(uri.host);
          if (dohIps.isNotEmpty) {
            // Learn newly discovered custom/JM domains hosted behind Cloudflare.
            if (uri.scheme == 'https' &&
                !sharedCloudflareOptimizer.isCloudflareHost(uri.host) &&
                dohIps.any((a) => CfCidr.isCloudflareIp(a.address))) {
              sharedCloudflareOptimizer.markCloudflareHost(uri.host);
              if (sharedCloudflareOptimizer.enabled) {
                final optIps = sharedCloudflareOptimizer.candidateIpsForHost(
                  uri.host,
                  limit: 2,
                );
                if (optIps.isEmpty) {
                  unawaited(sharedCloudflareOptimizer.warmUpIfNeeded());
                } else {
                  for (final raw in optIps.reversed) {
                    final parsed = InternetAddress.tryParse(raw);
                    if (parsed != null && seen.add(parsed.address)) {
                      candidates.insert(0, parsed);
                      optimizedSet.add(parsed.address);
                    }
                  }
                }
              }
            }
            if (optimizedSet.isNotEmpty) {
              // Prioritize native IPv6 ahead of default IPv4 fallback when
              // optimized IPv4 Cloudflare Anycast IPs already lead the race.
              for (final ip in dohIps) {
                if (ip.type == InternetAddressType.IPv6) addCandidate(ip);
              }
              for (final ip in dohIps) {
                if (ip.type != InternetAddressType.IPv6) addCandidate(ip);
              }
            } else {
              for (final ip in dohIps) {
                addCandidate(ip);
              }
            }
          }
        }

        if (candidates.isNotEmpty) {
          return raceHappyEyeballsConnect(
            uri: uri,
            candidates: candidates.take(4).toList(),
            port: targetPort,
            onCandidateSuccess: (ip, ms) {
              if (optimizedSet.contains(ip.address)) {
                sharedCloudflareOptimizer.recordSuccess(ip.address, ms);
              }
            },
            onCandidateFailure: (ip) {
              if (optimizedSet.contains(ip.address)) {
                sharedCloudflareOptimizer.recordFailure(ip.address);
              }
            },
          );
        }

        if (uri.scheme == 'https') {
          return SecureSocket.startConnect(uri.host, targetPort);
        }
        return Socket.startConnect(uri.host, targetPort);
      };

      return client;
    },
  );

  try {
    previousAdapter.close(force: false);
  } catch (_) {}
}

/// RFC 8305-style staggered Happy Eyeballs connector with per-IP timeout and
/// strict socket cleanup. Prevents a single congested or blackholed cellular IP
/// from blocking the entire 6-second request timeout.
ConnectionTask<Socket> raceHappyEyeballsConnect({
  required Uri uri,
  required List<InternetAddress> candidates,
  required int port,
  Duration staggerDelay = const Duration(milliseconds: 280),
  Duration perAttemptTimeout = const Duration(milliseconds: 3500),
  bool allowSystemFallback = true,
  Future<ConnectionTask<Socket>> Function(InternetAddress ip, int port)?
      connectFn,
  void Function(InternetAddress ip, int latencyMs)? onCandidateSuccess,
  void Function(InternetAddress ip)? onCandidateFailure,
}) {
  final startTcpConnect = connectFn ?? Socket.startConnect;
  var cancelled = false;
  var won = false;
  Completer<Socket>? activeCompleter;
  final activeTasks = <ConnectionTask<Socket>>{};
  final activeRawSockets = <Socket>{};
  Timer? staggerTimer;

  void cancelTaskSafely(ConnectionTask<Socket> task) {
    try {
      task.cancel();
    } catch (_) {}
    unawaited(
      task.socket.then(
        (s) {
          try {
            s.destroy();
          } catch (_) {}
        },
        onError: (_) {},
      ),
    );
  }

  void cleanupAllExcept(Socket? winner) {
    staggerTimer?.cancel();
    staggerTimer = null;
    for (final task in activeTasks.toList()) {
      cancelTaskSafely(task);
    }
    activeTasks.clear();
    for (final s in activeRawSockets.toList()) {
      if (!identical(s, winner)) {
        try {
          s.destroy();
        } catch (_) {}
      }
    }
    activeRawSockets.clear();
  }

  Future<Socket> connect() async {
    if (candidates.isEmpty) {
      if (!allowSystemFallback) {
        throw const SocketException('No connection candidates');
      }
      final fallback = uri.scheme == 'https'
          ? await SecureSocket.startConnect(
              uri.host,
              port,
              supportedProtocols: const ['http/1.1'],
            )
          : await Socket.startConnect(uri.host, port);
      if (cancelled) {
        cancelTaskSafely(fallback);
        throw const SocketException('Connection attempt cancelled');
      }
      activeTasks.add(fallback);
      try {
        final sock = await fallback.socket;
        activeTasks.remove(fallback);
        if (cancelled) {
          sock.destroy();
          throw const SocketException('Connection attempt cancelled');
        }
        return sock;
      } catch (_) {
        activeTasks.remove(fallback);
        rethrow;
      }
    }

    final completer = Completer<Socket>();
    activeCompleter = completer;
    var nextIndex = 0;
    var failedCount = 0;
    Object? lastErr;

    late void Function() scheduleNext;

    void finishWithFallbackIfAllFailed() {
      if (won || cancelled || completer.isCompleted) return;
      if (failedCount < candidates.length) return;

      if (!allowSystemFallback) {
        completer.completeError(
          lastErr ?? const SocketException('All connection candidates failed'),
        );
        return;
      }

      () async {
        ConnectionTask<Socket>? fallbackTask;
        try {
          fallbackTask = uri.scheme == 'https'
              ? await SecureSocket.startConnect(
                  uri.host,
                  port,
                  supportedProtocols: const ['http/1.1'],
                )
              : await Socket.startConnect(uri.host, port);
          if (cancelled || won) {
            cancelTaskSafely(fallbackTask);
            return;
          }
          activeTasks.add(fallbackTask);
          final sock = await fallbackTask.socket.timeout(
            const Duration(seconds: 5),
            onTimeout: () {
              final t = fallbackTask;
              if (t != null) {
                activeTasks.remove(t);
                cancelTaskSafely(t);
              }
              throw TimeoutException(
                'Fallback connect timed out',
                const Duration(seconds: 5),
              );
            },
          );
          activeTasks.remove(fallbackTask);
          fallbackTask = null;
          if (cancelled || won) {
            sock.destroy();
            return;
          }
          won = true;
          cleanupAllExcept(sock);
          if (!completer.isCompleted) completer.complete(sock);
        } catch (e) {
          if (fallbackTask != null) {
            activeTasks.remove(fallbackTask);
            cancelTaskSafely(fallbackTask);
          }
          if (!completer.isCompleted) {
            completer.completeError(lastErr ?? e);
          }
        }
      }();
    }

    void launchAttempt(InternetAddress ip) {
      if (won || cancelled || completer.isCompleted) return;
      final sw = Stopwatch()..start();
      ConnectionTask<Socket>? myTask;
      Socket? myRaw;

      () async {
        try {
          final task = await startTcpConnect(ip, port);
          myTask = task;
          if (cancelled || won) {
            cancelTaskSafely(task);
            return;
          }
          activeTasks.add(task);
          final raw = await task.socket.timeout(
            perAttemptTimeout,
            onTimeout: () {
              activeTasks.remove(task);
              myTask = null;
              cancelTaskSafely(task);
              throw TimeoutException(
                'TCP connect timed out',
                perAttemptTimeout,
              );
            },
          );
          activeTasks.remove(task);
          myTask = null;

          if (cancelled || won) {
            raw.destroy();
            return;
          }

          Socket finalSocket = raw;
          if (uri.scheme == 'https') {
            myRaw = raw;
            activeRawSockets.add(raw);
            final remainingMs = (perAttemptTimeout.inMilliseconds -
                    sw.elapsedMilliseconds)
                .clamp(900, perAttemptTimeout.inMilliseconds);
            final tlsTimeout = Duration(milliseconds: remainingMs);
            final secureFuture = SecureSocket.secure(
              raw,
              host: uri.host,
              supportedProtocols: const ['http/1.1'],
            );
            final secured = await secureFuture.timeout(
              tlsTimeout,
              onTimeout: () {
                unawaited(
                  secureFuture.then(
                    (s) {
                      try {
                        s.destroy();
                      } catch (_) {}
                    },
                    onError: (_) {},
                  ),
                );
                activeRawSockets.remove(raw);
                myRaw = null;
                try {
                  raw.destroy();
                } catch (_) {}
                throw TimeoutException('TLS handshake timed out', tlsTimeout);
              },
            );
            activeRawSockets.remove(raw);
            myRaw = null;
            finalSocket = secured;
          }

          sw.stop();
          if (cancelled || won) {
            finalSocket.destroy();
            return;
          }

          won = true;
          onCandidateSuccess?.call(ip, sw.elapsedMilliseconds.clamp(1, 30000));
          cleanupAllExcept(finalSocket);
          if (!completer.isCompleted) {
            completer.complete(finalSocket);
          }
        } catch (e) {
          sw.stop();
          if (myTask != null) {
            activeTasks.remove(myTask);
            cancelTaskSafely(myTask!);
            myTask = null;
          }
          if (myRaw != null) {
            activeRawSockets.remove(myRaw);
            try {
              myRaw!.destroy();
            } catch (_) {}
            myRaw = null;
          }
          if (!won && !cancelled) {
            lastErr = e;
            onCandidateFailure?.call(ip);
            failedCount++;
            // Launch next queued candidate immediately on failure without
            // waiting for the stagger timer.
            scheduleNext();
            finishWithFallbackIfAllFailed();
          }
        }
      }();
    }

    scheduleNext = () {
      staggerTimer?.cancel();
      staggerTimer = null;
      if (won || cancelled || completer.isCompleted) return;
      if (nextIndex >= candidates.length) return;
      final ip = candidates[nextIndex++];
      launchAttempt(ip);
      if (nextIndex < candidates.length) {
        staggerTimer = Timer(staggerDelay, scheduleNext);
      }
    };

    scheduleNext();
    return completer.future;
  }

  return ConnectionTask.fromSocket(connect(), () {
    cancelled = true;
    cleanupAllExcept(null);
    if (activeCompleter != null && !activeCompleter!.isCompleted) {
      activeCompleter!.completeError(
        const SocketException('Connection attempt cancelled'),
      );
    }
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
