import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:litejm/core/crypto/jm_crypto.dart';
import 'package:litejm/core/models/user_models.dart';
import 'package:litejm/core/network/doh_resolver.dart';
import 'package:litejm/core/network/domain_manager.dart';
import 'package:litejm/core/network/image_scheduler.dart';
import 'package:litejm/core/network/jm_api_client.dart';
import 'package:litejm/core/network/jm_config.dart';
import 'package:litejm/core/network/jm_http_client.dart';
import 'package:litejm/core/network/socks5_connector.dart';
import 'package:litejm/core/storage/local_store.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _ScriptedHttpClient extends JmHttpClient {
  _ScriptedHttpClient({
    this.onGetText,
    this.onPostForm,
    this.onGetBytes,
  }) : super(dohProviderName: 'system');

  final Future<JmHttpResponse<String>> Function(
    String url,
    Map<String, dynamic>? queryParameters,
    Map<String, String>? headers,
    CancelToken? cancelToken,
  )? onGetText;

  final Future<JmHttpResponse<String>> Function(
    String url,
    Map<String, dynamic>? formData,
    Map<String, String>? headers,
    CancelToken? cancelToken,
  )? onPostForm;

  final Future<JmHttpResponse<Uint8List>> Function(
    String url,
    Map<String, String>? headers,
    CancelToken? cancelToken,
  )? onGetBytes;

  @override
  Future<JmHttpResponse<String>> getText(
    String url, {
    Map<String, dynamic>? queryParameters,
    Map<String, String>? headers,
    bool includeCookies = true,
    CancelToken? cancelToken,
  }) async {
    if (onGetText != null) {
      return onGetText!(url, queryParameters, headers, cancelToken);
    }
    throw UnimplementedError('onGetText not provided for $url');
  }

  @override
  Future<JmHttpResponse<String>> postForm(
    String url, {
    Map<String, dynamic>? formData,
    Map<String, String>? headers,
    bool includeCookies = true,
    CancelToken? cancelToken,
  }) async {
    if (onPostForm != null) {
      return onPostForm!(url, formData, headers, cancelToken);
    }
    throw UnimplementedError('onPostForm not provided for $url');
  }

  @override
  Future<JmHttpResponse<Uint8List>> getBytes(
    String url, {
    Map<String, String>? headers,
    bool includeCookies = false,
    CancelToken? cancelToken,
  }) async {
    if (onGetBytes != null) {
      return onGetBytes!(url, headers, cancelToken);
    }
    throw UnimplementedError('onGetBytes not provided for $url');
  }
}

JmHttpResponse<String> _encryptedOk(
  Map<String, dynamic> payload,
  Map<String, String>? headers,
) {
  final tokenParam = headers?['tokenparam'] ?? '1700000000,2.1.15';
  final ts = tokenParam.split(',').first;
  final enc = JmCrypto.encodeRespData(jsonEncode(payload), ts);
  return JmHttpResponse<String>(
    statusCode: 200,
    data: jsonEncode({'code': 200, 'data': enc}),
    setCookies: const [],
  );
}

Future<T> _cancellableDelay<T>(
  Duration delay,
  CancelToken? token,
  T Function() produce,
) {
  final completer = Completer<T>();
  final timer = Timer(delay, () {
    if (!completer.isCompleted) {
      completer.complete(produce());
    }
  });
  token?.whenCancel.then((err) {
    timer.cancel();
    if (!completer.isCompleted) {
      completer.completeError(err);
    }
  });
  return completer.future;
}

void main() {
  group('DohResolver', () {
    test('parses valid A/AAAA answers and ignores loopback/CNAME/invalid JSON', () {
      const sample = '''
      {
        "Status": 0,
        "Answer": [
          {"name": "example.com", "type": 5, "data": "alias.example.com."},
          {"name": "example.com", "type": 1, "data": "127.0.0.1"},
          {"name": "example.com", "type": 1, "data": "104.21.10.20"},
          {"name": "example.com", "type": 1, "data": "104.21.10.20"},
          {"name": "example.com", "type": 28, "data": "2606:4700::6815:a14"}
        ]
      }
      ''';
      final ips = DohResolver.parseDnsJsonResponse(sample);
      expect(ips.map((e) => e.address).toList(), [
        '104.21.10.20',
        '2606:4700::6815:a14',
      ]);
      expect(DohResolver.parseDnsJsonResponse('{bad json'), isEmpty);
    });

    test('caches resolved IPs, deduplicates concurrent lookups, and clears on provider switch', () async {
      var calls = 0;
      final resolver = DohResolver(
        provider: DohProvider.aliDns,
        customQuery: (host, provider) async {
          calls++;
          await Future<void>.delayed(const Duration(milliseconds: 20));
          return [InternetAddress('104.21.1.2')];
        },
      );

      final concurrent = await Future.wait([
        resolver.resolve('www.cdnutc.club'),
        resolver.resolve('www.cdnutc.club'),
        resolver.resolve('WWW.CDNUTC.CLUB'),
      ]);
      expect(calls, 1);
      expect(concurrent.every((list) => list.first.address == '104.21.1.2'), isTrue);

      // Cached hit does not re-query.
      final cached = await resolver.resolve('www.cdnutc.club');
      expect(cached.first.address, '104.21.1.2');
      expect(calls, 1);

      // Switching provider clears cache.
      resolver.setProvider(DohProvider.dnsPod);
      await resolver.resolve('www.cdnutc.club');
      expect(calls, 2);

      // System provider returns empty so native OS resolver is used.
      resolver.setProvider(DohProvider.system);
      expect(await resolver.resolve('www.cdnutc.club'), isEmpty);
    });

    test('backs off temporarily after repeated DoH failures and resets on provider switch', () async {
      var calls = 0;
      final resolver = DohResolver(
        provider: DohProvider.cloudflare,
        customQuery: (host, provider) async {
          calls++;
          return const [];
        },
      );

      expect(await resolver.resolve('a.example.com'), isEmpty);
      expect(await resolver.resolve('b.example.com'), isEmpty);
      expect(calls, 2);

      // 3rd call enters 60s backoff without hitting unreachable DoH server.
      expect(await resolver.resolve('c.example.com'), isEmpty);
      expect(calls, 2);

      // Switching provider clears backoff immediately.
      resolver.setProvider(DohProvider.aliDns);
      expect(await resolver.resolve('c.example.com'), isEmpty);
      expect(calls, 3);
    });
  });

  group('Socks5ProxyConfig & Socks5LocalBridge', () {
    test('parses valid socks5 URLs with optional auth and rejects invalid values', () {
      final noAuth = Socks5ProxyConfig.tryParse('socks5://127.0.0.1:1080');
      expect(noAuth, isNotNull);
      expect(noAuth!.host, '127.0.0.1');
      expect(noAuth.port, 1080);
      expect(noAuth.username, isNull);

      final withAuth = Socks5ProxyConfig.tryParse('socks5h://alice:p%40ss@proxy.local:7891');
      expect(withAuth, isNotNull);
      expect(withAuth!.host, 'proxy.local');
      expect(withAuth.port, 7891);
      expect(withAuth.username, 'alice');
      expect(withAuth.password, 'p@ss');

      expect(Socks5ProxyConfig.tryParse('http://127.0.0.1:7897'), isNull);
      expect(Socks5ProxyConfig.tryParse('127.0.0.1:7897'), isNull);
      expect(Socks5ProxyConfig.tryParse('socks5://no-port'), isNull);
      expect(Socks5ProxyConfig.tryParse(''), isNull);
    });

    test('relays HTTP requests through real loopback SOCKS5 server with ATYP=0x03 domain', () async {
      // 1. Target local HTTP server.
      final targetServer = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(targetServer.close);
      targetServer.listen((HttpRequest req) async {
        req.response.statusCode = 200;
        req.response.write('hello-via-socks5');
        await req.response.close();
      });

      // 2. Mock RFC 1928 SOCKS5 server with username/password auth.
      String? capturedTargetHost;
      int? capturedTargetPort;
      final socksServer = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(socksServer.close);

      socksServer.listen((Socket client) async {
        final buf = <int>[];
        final it = StreamIterator(client);
        Future<List<int>> readBytes(int n) async {
          while (buf.length < n) {
            if (!await it.moveNext()) throw const SocketException('EOF');
            buf.addAll(it.current);
          }
          final out = buf.sublist(0, n);
          buf.removeRange(0, n);
          return out;
        }

        try {
          // Greeting: VER, NMETHODS, METHODS...
          final gHead = await readBytes(2);
          final methods = await readBytes(gHead[1]);
          expect(gHead[0], 0x05);
          expect(methods, contains(0x02));
          client.add(const [0x05, 0x02]);
          await client.flush();

          // Auth: VER=1, ULEN, UNAME, PLEN, PASSWD
          final aHead = await readBytes(2);
          final uname = utf8.decode(await readBytes(aHead[1]));
          final pLen = (await readBytes(1)).first;
          final passwd = utf8.decode(await readBytes(pLen));
          expect(uname, 'user1');
          expect(passwd, 'pass1');
          client.add(const [0x01, 0x00]);
          await client.flush();

          // CONNECT request: VER, CMD, RSV, ATYP
          final reqHead = await readBytes(4);
          expect(reqHead[0], 0x05);
          expect(reqHead[1], 0x01);
          expect(reqHead[3], 0x03); // Remote domain resolution (no DNS leak!)
          final dLen = (await readBytes(1)).first;
          capturedTargetHost = utf8.decode(await readBytes(dLen));
          final portBytes = await readBytes(2);
          capturedTargetPort = (portBytes[0] << 8) | portBytes[1];

          final upstream = await Socket.connect(
            InternetAddress.loopbackIPv4,
            targetServer.port,
          );
          client.add(const [0x05, 0x00, 0x00, 0x01, 127, 0, 0, 1, 0, 0]);
          await client.flush();

          if (buf.isNotEmpty) {
            upstream.add(Uint8List.fromList(buf));
            buf.clear();
          }

          final c2u = () async {
            try {
              while (await it.moveNext()) {
                upstream.add(it.current);
              }
              await upstream.close();
            } catch (_) {
              upstream.destroy();
            }
          }();
          final u2c = () async {
            try {
              await for (final chunk in upstream) {
                client.add(chunk);
              }
              await client.close();
            } catch (_) {
              client.destroy();
            }
          }();
          await Future.wait([c2u, u2c]);
        } catch (_) {
          client.destroy();
        }
      });

      final cfg = Socks5ProxyConfig(
        host: '127.0.0.1',
        port: socksServer.port,
        username: 'user1',
        password: 'pass1',
      );
      final bridge = await Socks5LocalBridge.obtain(cfg);
      addTearDown(bridge.close);

      final httpClient = HttpClient()
        ..findProxy = (_) => 'PROXY ${bridge.localProxyAddress}';
      addTearDown(() => httpClient.close(force: true));

      final req = await httpClient.getUrl(
        Uri.parse('http://comic-host.test:${targetServer.port}/ping'),
      );
      final resp = await req.close();
      final body = await resp.transform(utf8.decoder).join();

      expect(resp.statusCode, 200);
      expect(body, 'hello-via-socks5');
      expect(capturedTargetHost, 'comic-host.test');
      expect(capturedTargetPort, targetServer.port);
    });
  });

  group('ImageLoadScheduler', () {
    test('respects concurrency cap, prioritizes high over low, and promotes queued duplicates', () async {
      final scheduler = ImageLoadScheduler(maxConcurrent: 1);
      final gate = Completer<void>();
      final order = <String>[];

      final blocker = scheduler.schedule<String>(
        dedupeKey: 'blocker',
        priority: ImageLoadPriority.normal,
        work: (_) async {
          order.add('blocker');
          await gate.future;
          return 'blocker';
        },
      );

      final lowA = scheduler.schedule<String>(
        dedupeKey: 'lowA',
        priority: ImageLoadPriority.low,
        work: (_) async {
          order.add('lowA');
          return 'lowA';
        },
      );

      final lowPromoted = scheduler.schedule<String>(
        dedupeKey: 'promoted',
        priority: ImageLoadPriority.low,
        work: (_) async {
          order.add('promoted');
          return 'promoted';
        },
      );

      // Re-request 'promoted' at high priority -> must jump ahead of 'lowA' & share 1 execution.
      final highPromo = scheduler.schedule<String>(
        dedupeKey: 'promoted',
        priority: ImageLoadPriority.high,
        work: (_) async {
          order.add('promoted_duplicate_should_not_run');
          return 'dup';
        },
      );

      gate.complete();
      final results = await Future.wait([blocker, lowA, lowPromoted, highPromo]);
      expect(results, ['blocker', 'lowA', 'promoted', 'promoted']);
      expect(order, ['blocker', 'promoted', 'lowA']);
    });

    test('ref-counts cancellation so cancelling one waiter preserves shared download', () async {
      final scheduler = ImageLoadScheduler(maxConcurrent: 2);
      final gate = Completer<void>();
      var sharedCancelled = false;

      final tokenA = CancelToken();
      final tokenB = CancelToken();

      final futA = scheduler.schedule<String>(
        dedupeKey: 'shared_page',
        cancelToken: tokenA,
        work: (sharedToken) async {
          sharedToken.whenCancel.then((_) => sharedCancelled = true);
          await gate.future;
          return 'page_bytes';
        },
      );

      final futB = scheduler.schedule<String>(
        dedupeKey: 'shared_page',
        cancelToken: tokenB,
        work: (_) async => 'unused',
      );

      tokenA.cancel('caller_a_left');
      await expectLater(futA, throwsA(isA<DioException>()));
      expect(sharedCancelled, isFalse);

      gate.complete();
      expect(await futB, 'page_bytes');
    });
  });

  group('DomainManager NodeHealth & Mirror', () {
    test('ranks by EMA latency, applies cooldown on failures, and persists across restart', () async {
      SharedPreferences.setMockInitialValues({});
      final store = await LocalStore.create();
      var fakeNow = 1000000;

      final dm = DomainManager(
        httpClient: JmHttpClient(dohProviderName: 'system'),
        clockMs: () => fakeNow,
        onHealthChanged: (map) => store.saveNodeHealth(map),
      );

      final hostA = JmConfig.defaultApiDomains[0];
      final hostB = JmConfig.defaultApiDomains[1];
      final hostC = JmConfig.defaultApiDomains[2];

      dm.recordApiSuccess(hostA, 900);
      dm.recordApiSuccess(hostB, 140);
      dm.recordApiSuccess(hostC, 420);

      expect(dm.allApiDomains.take(3).toList(), [hostB, hostC, hostA]);

      // Failure puts hostB in 15s cooldown -> pushed to tail.
      dm.recordApiFailure(hostB);
      expect(dm.allApiDomains.first, hostC);
      expect(dm.allApiDomains.last, hostB);

      // Advance past 15s cooldown -> hostB becomes eligible again.
      fakeNow += 16000;
      expect(dm.allApiDomains.first, hostB);

      // Force persistence and hydrate a brand-new DomainManager.
      await store.saveNodeHealth(dm.exportHealthJson());
      final dmRestored = DomainManager(
        httpClient: JmHttpClient(dohProviderName: 'system'),
        initialHealth: store.loadNodeHealth(),
        clockMs: () => fakeNow,
      );
      expect(dmRestored.activeApiDomain, hostB);
      expect(dmRestored.allApiDomains.take(3).toList(), [hostB, hostC, hostA]);
    });

    test('normalizes and validates custom image mirror prefix', () {
      expect(JmConfig.normalizeMirrorBaseUrl(''), '');
      expect(
        JmConfig.normalizeMirrorBaseUrl('img.example.com/proxy///'),
        'https://img.example.com/proxy',
      );
      expect(
        JmConfig.normalizeMirrorBaseUrl('https://cdn.example.com:8443/'),
        'https://cdn.example.com:8443',
      );
      expect(JmConfig.normalizeMirrorBaseUrl('ftp://invalid.com'), isNull);
    });
  });

  group('JmApiClient Hedged Racing & Caching', () {
    test('startup races top 3 concurrently and fast node wins immediately', () async {
      final cancelledHosts = <String>[];
      final http = _ScriptedHttpClient(
        onGetText: (url, query, headers, cancelToken) async {
          final host = Uri.parse(url).host;
          if (url.contains('newsvr-2025.txt')) {
            return _cancellableDelay(
              const Duration(seconds: 5),
              cancelToken,
              () => const JmHttpResponse(statusCode: 500, data: '', setCookies: []),
            );
          }
          if (host == JmConfig.defaultApiDomains[2]) {
            return _encryptedOk({'jm3_version': '2.1.16'}, headers);
          }
          cancelToken?.whenCancel.then((_) => cancelledHosts.add(host));
          return _cancellableDelay(
            const Duration(seconds: 4),
            cancelToken,
            () => _encryptedOk({'jm3_version': '2.1.15'}, headers),
          );
        },
      );
      final dm = DomainManager(httpClient: http);
      final api = JmApiClient(httpClient: http, domainManager: dm);

      final sw = Stopwatch()..start();
      await api.ensureInitialized();
      sw.stop();

      expect(sw.elapsedMilliseconds, lessThan(1000));
      expect(dm.activeApiDomain, JmConfig.defaultApiDomains[2]);
      expect(dm.appVersion, '2.1.16');
      expect(cancelledHosts, contains(JmConfig.defaultApiDomains[0]));
    });

    test('stalled GET triggers secondary hedge which wins and cancels primary', () async {
      var primaryCancelled = false;
      final primaryHost = JmConfig.defaultApiDomains[0];
      final secondaryHost = JmConfig.defaultApiDomains[1];

      final http = _ScriptedHttpClient(
        onGetText: (url, query, headers, cancelToken) async {
          final host = Uri.parse(url).host;
          if (url.contains('/setting')) {
            return _encryptedOk({'jm3_version': '2.1.15'}, headers);
          }
          if (host == primaryHost) {
            cancelToken?.whenCancel.then((_) => primaryCancelled = true);
            return _cancellableDelay(
              const Duration(seconds: 3),
              cancelToken,
              () => _encryptedOk({'list': []}, headers),
            );
          }
          if (host == secondaryHost) {
            return _cancellableDelay(
              const Duration(milliseconds: 15),
              cancelToken,
              () => _encryptedOk({
                'id': '100',
                'name': 'Hedged Comic',
                'author': ['Auth'],
              }, headers),
            );
          }
          throw StateError('Unexpected host $host');
        },
      );

      final dm = DomainManager(httpClient: http);
      dm.setActiveApiDomain(primaryHost, manual: true);
      final api = JmApiClient(
        httpClient: http,
        domainManager: dm,
        hedgeDelay: const Duration(milliseconds: 60),
      );
      await api.ensureInitialized();

      // Re-pin primaryHost so it starts first in the GET race.
      dm.setActiveApiDomain(primaryHost, manual: true);
      final detail = await api.getAlbumDetail('100');

      expect(detail.name, 'Hedged Comic');
      expect(primaryCancelled, isTrue);
    });

    test('POST requests NEVER hedge even when slower than hedgeDelay', () async {
      var postAttempts = 0;
      final http = _ScriptedHttpClient(
        onGetText: (url, query, headers, cancelToken) async {
          return _encryptedOk({'jm3_version': '2.1.15'}, headers);
        },
        onPostForm: (url, formData, headers, cancelToken) async {
          postAttempts++;
          await Future<void>.delayed(const Duration(milliseconds: 140));
          return _encryptedOk({'status': 'ok', 'msg': '评论已提交'}, headers);
        },
      );

      final dm = DomainManager(httpClient: http);
      final api = JmApiClient(
        httpClient: http,
        domainManager: dm,
        hedgeDelay: const Duration(milliseconds: 30),
      );
      await api.ensureInitialized();

      final res = await api.postComment(albumId: '100', comment: 'hello');
      expect(res.ok, isTrue);
      expect(postAttempts, 1);
    });

    test('custom image mirror falls back to official CDN on error & ChapterRead caches hits', () async {
      final hitUrls = <String>[];
      final validBytes = Uint8List.fromList(List<int>.filled(128, 7));
      var chapterCalls = 0;

      final http = _ScriptedHttpClient(
        onGetText: (url, query, headers, cancelToken) async {
          if (url.contains('/comic_read')) {
            chapterCalls++;
            return _encryptedOk({
              'id': '555',
              'name': 'Ch 1',
              'images': ['00001.webp', '00002.webp'],
              'scramble_id': 220980,
            }, headers);
          }
          return _encryptedOk({'jm3_version': '2.1.15'}, headers);
        },
        onGetBytes: (url, headers, cancelToken) async {
          hitUrls.add(url);
          if (url.startsWith('https://broken-mirror.example.com')) {
            return const JmHttpResponse(statusCode: 502, data: null, setCookies: []);
          }
          return JmHttpResponse(statusCode: 200, data: validBytes, setCookies: const []);
        },
      );

      final dm = DomainManager(
        httpClient: http,
        customImageMirror: 'https://broken-mirror.example.com/',
      );
      final api = JmApiClient(
        httpClient: http,
        domainManager: dm,
        hedgeDelay: const Duration(milliseconds: 200),
      );
      await api.ensureInitialized();

      final bytes = await api.downloadImageBytes(
        relativePath: '/media/photos/555/00001.webp',
      );
      expect(bytes.length, 128);
      expect(hitUrls.first, 'https://broken-mirror.example.com/media/photos/555/00001.webp');
      expect(hitUrls.length, 2);

      // ChapterRead in-memory cache avoids duplicate network request.
      final ch1 = await api.getChapterRead('555');
      final ch2 = await api.getChapterRead('555');
      expect(ch1.images.length, 2);
      expect(ch2.images.length, 2);
      expect(chapterCalls, 1);

      api.clearMemoryCaches();
      await api.getChapterRead('555');
      expect(chapterCalls, 2);
    });

    test('LocalStore SWR API snapshot persists and respects maxAge', () async {
      SharedPreferences.setMockInitialValues({});
      final store = await LocalStore.create();

      await store.saveApiSnapshot('promote_p0', [
        {'id': '1', 'title': '精选'},
      ]);

      final fresh = store.loadApiSnapshot('promote_p0');
      expect(fresh, isNotNull);
      expect((fresh!['payload'] as List).length, 1);

      final expired = store.loadApiSnapshot(
        'promote_p0',
        maxAge: const Duration(milliseconds: -1),
      );
      expect(expired, isNull);

      await store.clearApiSnapshots();
      expect(store.loadApiSnapshot('promote_p0'), isNull);

      // Verify snapshot cap prunes oldest entries cleanly.
      for (var i = 0; i < 45; i++) {
        await store.saveApiSnapshot('album_$i', {'id': '$i'});
      }
      var remaining = 0;
      for (var i = 0; i < 45; i++) {
        if (store.loadApiSnapshot('album_$i') != null) remaining++;
      }
      expect(remaining, lessThanOrEqualTo(40));

      // Verify empty/invalid dohProvider safely falls back to aliDns.
      expect(AppSettingsData.fromJson({'dohProvider': ''}).dohProvider, 'aliDns');
      expect(
        AppSettingsData.fromJson({'dohProvider': 'unknown'}).dohProvider,
        'aliDns',
      );
      expect(
        AppSettingsData.fromJson({'dohProvider': 'dnsPod'}).dohProvider,
        'dnsPod',
      );
    });
  });
}
