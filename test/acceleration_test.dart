import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:litejm/app/providers.dart';
import 'package:litejm/core/crypto/jm_crypto.dart';
import 'package:litejm/core/models/user_models.dart';
import 'package:litejm/core/network/cf_cidr.dart';
import 'package:litejm/core/network/cloudflare_ip_optimizer_core.dart';
import 'package:litejm/core/network/doh_resolver.dart';
import 'package:litejm/core/network/domain_manager.dart';
import 'package:litejm/core/network/image_scheduler.dart';
import 'package:litejm/core/network/jm_api_client.dart';
import 'package:litejm/core/network/jm_config.dart';
import 'package:litejm/core/network/jm_http_adapter_io.dart';
import 'package:litejm/core/network/jm_http_client.dart';
import 'package:litejm/core/network/network_monitor.dart';
import 'package:litejm/core/network/socks5_connector.dart';
import 'package:litejm/core/storage/local_store.dart';
import 'package:litejm/core/update/update_service.dart';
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
      // Verify cfOptimizeEnabled defaults to true and deserializes accurately.
      expect(AppSettingsData.fromJson(const {}).cfOptimizeEnabled, isTrue);
      expect(
        AppSettingsData.fromJson({'cfOptimizeEnabled': false}).cfOptimizeEnabled,
        isFalse,
      );
    });

    test('image download uses independent faster imageHedgeDelay', () async {
      var primaryCancelled = false;
      final primaryHost = JmConfig.defaultImageDomains[0];
      final secondaryHost = JmConfig.defaultImageDomains[1];
      final fastBytes = Uint8List.fromList(List<int>.filled(128, 9));

      final http = _ScriptedHttpClient(
        onGetBytes: (url, headers, cancelToken) async {
          final host = Uri.parse(url).host;
          if (host == primaryHost) {
            cancelToken?.whenCancel.then((_) => primaryCancelled = true);
            return _cancellableDelay(
              const Duration(seconds: 3),
              cancelToken,
              () => JmHttpResponse(
                statusCode: 200,
                data: fastBytes,
                setCookies: const [],
              ),
            );
          }
          if (host == secondaryHost) {
            return JmHttpResponse(
              statusCode: 200,
              data: fastBytes,
              setCookies: const [],
            );
          }
          return const JmHttpResponse(
            statusCode: 502,
            data: null,
            setCookies: [],
          );
        },
      );

      final dm = DomainManager(httpClient: http);
      final api = JmApiClient(
        httpClient: http,
        domainManager: dm,
        hedgeDelay: const Duration(seconds: 5),
        imageHedgeDelay: const Duration(milliseconds: 50),
      );

      final sw = Stopwatch()..start();
      final bytes = await api.downloadImageBytes(
        relativePath: '/media/photos/100/00001.webp',
      );
      sw.stop();

      expect(bytes.length, 128);
      expect(sw.elapsedMilliseconds, lessThan(800));
      expect(primaryCancelled, isTrue);
    });
  });

  group('CfCidr & CloudflareIpOptimizerCore', () {
    test('matches official Cloudflare IPv4/IPv6 CIDRs and excludes tunnel-only 198.41.192/20', () {
      expect(CfCidr.isCloudflareIp('104.18.4.250'), isTrue);
      expect(CfCidr.isCloudflareIp('104.21.31.42'), isTrue);
      expect(CfCidr.isCloudflareIp('172.67.67.186'), isTrue);
      expect(CfCidr.isCloudflareIp('141.101.120.15'), isTrue);
      expect(CfCidr.isCloudflareIp('188.114.96.3'), isTrue);
      expect(CfCidr.isCloudflareIp('162.159.137.42'), isTrue);
      expect(CfCidr.isCloudflareIp('2606:4700::6815:1f2a'), isTrue);
      expect(CfCidr.isCloudflareIp('2a06:98c1:3120::1'), isTrue);

      // Non-Cloudflare and malformed inputs.
      expect(CfCidr.isCloudflareIp('1.1.1.1'), isFalse);
      expect(CfCidr.isCloudflareIp('8.8.8.8'), isFalse);
      expect(CfCidr.isCloudflareIp('192.168.1.1'), isFalse);
      expect(CfCidr.isCloudflareIp('not-an-ip'), isFalse);

      // Tunnel-only 198.41.192.0/20 is CF-owned but rejected as unsafe Anycast endpoint.
      expect(CfCidr.isCloudflareIp('198.41.200.13'), isTrue);
      expect(CfCidr.isSafeAnycastEndpoint('198.41.200.13'), isFalse);
      expect(CfCidr.isSafeAnycastEndpoint('198.41.192.1'), isFalse);
      expect(CfCidr.isSafeAnycastEndpoint('198.41.128.5'), isTrue);
      expect(CfCidr.isSafeAnycastEndpoint('104.18.4.250'), isTrue);

      // Known Cloudflare hosts.
      expect(CfCidr.isKnownCloudflareHost('cdn-msp.jmdanjonproxy.vip'), isTrue);
      expect(CfCidr.isKnownCloudflareHost('www.cdnutc.club'), isTrue);
      expect(CfCidr.isKnownCloudflareHost('ota.litejm.top'), isTrue);
      expect(CfCidr.isKnownCloudflareHost('evil-litejm.top'), isFalse);
      expect(CfCidr.isKnownCloudflareHost('example.com'), isFalse);
    });

    test('ranks by latency with /16 subnet diversity, applies failure cooldown, and resets on network switch', () async {
      var fakeNow = 1000000;
      var probeRound = 0;
      var listenerHits = 0;

      final optimizer = CloudflareIpOptimizerCore(
        clockMs: () => fakeNow,
        seedIps: const [
          '104.18.4.250',
          '104.18.5.250',
          '141.101.120.15',
          '104.26.13.31',
          '198.41.200.13', // Filtered out automatically!
        ],
        probeFn: (ip, host, path) async {
          if (probeRound == 0) {
            return switch (ip) {
              '104.18.4.250' => CfIpProbeResult(ip: ip, ok: true, latencyMs: 70, statusCode: 200),
              '104.18.5.250' => CfIpProbeResult(ip: ip, ok: true, latencyMs: 75, statusCode: 200),
              '141.101.120.15' => CfIpProbeResult(ip: ip, ok: true, latencyMs: 95, statusCode: 200),
              '104.26.13.31' => CfIpProbeResult(ip: ip, ok: false, latencyMs: 500, statusCode: 403),
              _ => CfIpProbeResult(ip: ip, ok: false, latencyMs: 9999),
            };
          }
          // Round 1 (after network switch to cellular): 104.26.13.31 becomes fastest!
          return switch (ip) {
            '104.26.13.31' => CfIpProbeResult(ip: ip, ok: true, latencyMs: 65, statusCode: 200),
            '141.101.120.15' => CfIpProbeResult(ip: ip, ok: true, latencyMs: 140, statusCode: 200),
            _ => CfIpProbeResult(ip: ip, ok: false, latencyMs: 2400),
          };
        },
      );
      optimizer.addListener(() => listenerHits++);

      expect(optimizer.allCandidateIps, isNot(contains('198.41.200.13')));

      // Extra IPs inject safe CF endpoints and ignore invalid/tunnel-only entries.
      optimizer.setExtraIps(const ['172.64.32.15', '198.41.200.13', '8.8.8.8']);
      expect(optimizer.allCandidateIps.first, '172.64.32.15');
      expect(optimizer.allCandidateIps, isNot(contains('8.8.8.8')));

      await optimizer.refresh(force: true);
      expect(listenerHits, greaterThanOrEqualTo(2));

      // Slot #1 is 104.18.4.250 (70ms), slot #2 prefers different /16 (141.101.120.15 @ 95ms)
      // over same-subnet 104.18.5.250 @ 75ms!
      expect(
        optimizer.candidateIpsForHost('cdn-msp.jmdanjonproxy.vip', limit: 2),
        ['104.18.4.250', '141.101.120.15'],
      );
      expect(optimizer.candidateIpsForHost('non-cf.example.com'), isEmpty);

      // Runtime failure puts 104.18.4.250 into 20s cooldown -> immediately rotates!
      optimizer.recordFailure('104.18.4.250');
      expect(
        optimizer.candidateIpsForHost('cdn-msp.jmdanjonproxy.vip', limit: 2),
        ['104.18.5.250', '141.101.120.15'],
      );

      // Cooldown expires after 21s -> 104.18.4.250 returns to #1.
      fakeNow += 21000;
      expect(
        optimizer.candidateIpsForHost('cdn-msp.jmdanjonproxy.vip', limit: 1),
        ['104.18.4.250'],
      );

      // Network transition clears Wi-Fi winners and re-probes immediately.
      probeRound = 1;
      await optimizer.onNetworkChanged();
      expect(
        optimizer.candidateIpsForHost('cdn-msp.jmdanjonproxy.vip', limit: 2),
        ['104.26.13.31', '141.101.120.15'],
      );

      // Disabling returns no candidates.
      optimizer.setEnabled(false);
      expect(optimizer.candidateIpsForHost('cdn-msp.jmdanjonproxy.vip'), isEmpty);
    });
  });

  group('Dual-stack DoH & Happy Eyeballs Connector', () {
    test('DohResolver builds A/AAAA URIs and interleaves dual-stack addresses', () {
      expect(
        DohProvider.aliDns.buildQueryUri('www.cdnutc.club', type: 'AAAA').toString(),
        contains('type=AAAA'),
      );
      expect(
        DohProvider.dnsPod.buildQueryUri('www.cdnutc.club', type: 'AAAA').toString(),
        contains('type=AAAA'),
      );
      expect(
        DohProvider.cloudflare.buildQueryUri('www.cdnutc.club', type: 'AAAA').toString(),
        contains('type=AAAA'),
      );

      final interleaved = DohResolver.interleaveDualStack(
        [InternetAddress('104.21.1.1'), InternetAddress('104.21.1.2')],
        [InternetAddress('2606:4700::1'), InternetAddress('2606:4700::2')],
      );
      expect(
        interleaved.map((e) => e.address).toList(),
        ['104.21.1.1', '2606:4700::1', '104.21.1.2', '2606:4700::2'],
      );
    });

    test('raceHappyEyeballsConnect returns live usable sockets across happy path, stagger failover, fallback, and cancel', () async {
      final httpServer = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(httpServer.close);
      httpServer.listen((HttpRequest req) async {
        req.response.statusCode = 200;
        req.response.write('LIVE_SOCKET_OK:${req.uri.path}');
        await req.response.close();
      });

      Future<String> readHttpResponse(Socket sock, String path) async {
        sock.write('GET $path HTTP/1.1\r\nHost: 127.0.0.1\r\nConnection: close\r\n\r\n');
        await sock.flush();
        final resp = await utf8.decoder.bind(sock).join();
        sock.destroy();
        return resp;
      }

      // 1. Happy path: direct candidate connects and transmits full HTTP 200 body.
      final directTask = raceHappyEyeballsConnect(
        uri: Uri.parse('http://127.0.0.1:${httpServer.port}/direct'),
        candidates: [InternetAddress.loopbackIPv4],
        port: httpServer.port,
        allowSystemFallback: false,
      );
      final directBody = await readHttpResponse(await directTask.socket, '/direct');
      expect(directBody, contains('200 OK'));
      expect(directBody, contains('LIVE_SOCKET_OK:/direct'));

      // 2. Stalled primary beaten by secondary after stagger delay, and winning socket is live & usable!
      final blackholeIp = InternetAddress('104.21.1.1');
      final fastIp = InternetAddress('104.18.4.250');
      var blackholeCancelled = false;

      Future<ConnectionTask<Socket>> scriptedConnect(
        InternetAddress ip,
        int port,
      ) async {
        if (ip.address == blackholeIp.address) {
          final pending = Completer<Socket>();
          return ConnectionTask.fromSocket(pending.future, () {
            blackholeCancelled = true;
            if (!pending.isCompleted) {
              pending.completeError(
                const SocketException('Cancelled stalled attempt'),
              );
            }
          });
        }
        return Socket.startConnect(InternetAddress.loopbackIPv4, port);
      }

      final winners = <String>[];
      final sw = Stopwatch()..start();
      final task = raceHappyEyeballsConnect(
        uri: Uri.parse('http://test.local:${httpServer.port}/stagger'),
        candidates: [blackholeIp, fastIp],
        port: httpServer.port,
        staggerDelay: const Duration(milliseconds: 80),
        perAttemptTimeout: const Duration(milliseconds: 1800),
        allowSystemFallback: false,
        connectFn: scriptedConnect,
        onCandidateSuccess: (ip, _) => winners.add(ip.address),
      );

      final staggerBody = await readHttpResponse(await task.socket, '/stagger');
      sw.stop();

      expect(staggerBody, contains('LIVE_SOCKET_OK:/stagger'));
      expect(winners, [fastIp.address]);
      expect(blackholeCancelled, isTrue);
      expect(sw.elapsedMilliseconds, lessThan(1200));

      // 3. All candidates fail -> system fallback connects to 127.0.0.1 and transfers live HTTP body!
      final fallbackTask = raceHappyEyeballsConnect(
        uri: Uri.parse('http://127.0.0.1:${httpServer.port}/fallback'),
        candidates: [blackholeIp],
        port: httpServer.port,
        staggerDelay: const Duration(milliseconds: 40),
        perAttemptTimeout: const Duration(milliseconds: 120),
        allowSystemFallback: true,
        connectFn: scriptedConnect,
      );
      final fallbackBody = await readHttpResponse(await fallbackTask.socket, '/fallback');
      expect(fallbackBody, contains('LIVE_SOCKET_OK:/fallback'));

      // 4. Real Dio HttpClient using raceHappyEyeballsConnect + JmHttpClient.resetConnectionPool().
      final realHttp = JmHttpClient(
        proxyAddress: '',
        dohProviderName: 'system',
        cfOptimizeEnabled: false,
      );
      final resp1 = await realHttp.getText('http://127.0.0.1:${httpServer.port}/dio1');
      expect(resp1.statusCode, 200);
      expect(resp1.data, 'LIVE_SOCKET_OK:/dio1');
      realHttp.resetConnectionPool();
      final resp2 = await realHttp.getText('http://127.0.0.1:${httpServer.port}/dio2');
      expect(resp2.statusCode, 200);
      expect(resp2.data, 'LIVE_SOCKET_OK:/dio2');

      // 5. Cancelling an in-flight connect task completes cleanly with SocketException
      // and cancels the stalled underlying attempt.
      blackholeCancelled = false;
      final cancelTask = raceHappyEyeballsConnect(
        uri: Uri.parse('http://test.local:443/'),
        candidates: [blackholeIp],
        port: 443,
        staggerDelay: const Duration(milliseconds: 200),
        perAttemptTimeout: const Duration(seconds: 5),
        allowSystemFallback: false,
        connectFn: scriptedConnect,
      );
      Timer(const Duration(milliseconds: 40), cancelTask.cancel);
      await expectLater(cancelTask.socket, throwsA(isA<SocketException>()));
      expect(blackholeCancelled, isTrue);
    });
  });

  group('NetworkMonitor, DomainManager Profiles & NetworkCoordinator', () {
    test('classifies Wi-Fi, Cellular, VPN interfaces and ignores loopback/virtual NICs', () {
      final wifi = NetworkMonitor.classifyInterfaces(const [
        (name: 'lo', addresses: ['127.0.0.1']),
        (name: 'docker0', addresses: ['172.17.0.1']),
        (name: 'wlan0', addresses: ['192.168.1.42']),
        (name: 'rmnet_data0', addresses: ['10.22.33.44']),
      ]);
      expect(wifi.kind, NetworkKind.wifi);

      final cellular = NetworkMonitor.classifyInterfaces(const [
        (name: 'rmnet_data0', addresses: ['10.22.33.44', '2408:8440:12::1']),
        (name: 'awdl0', addresses: ['fe80::1']),
      ]);
      expect(cellular.kind, NetworkKind.cellular);

      final iosCellular = NetworkMonitor.classifyInterfaces(const [
        (name: 'pdp_ip0', addresses: ['10.10.20.30']),
      ]);
      expect(iosCellular.kind, NetworkKind.cellular);

      final vpn = NetworkMonitor.classifyInterfaces(const [
        (name: 'wlan0', addresses: ['192.168.1.42']),
        (name: 'utun3', addresses: ['198.18.0.1']),
      ]);
      expect(vpn.kind, NetworkKind.vpn);

      final wifiOtherSubnet = NetworkMonitor.classifyInterfaces(const [
        (name: 'wlan0', addresses: ['172.16.8.15']),
        (name: 'rmnet_data0', addresses: ['10.22.33.44']),
      ]);
      expect(wifiOtherSubnet.kind, NetworkKind.wifi);
      expect(wifiOtherSubnet.fingerprint, isNot(wifi.fingerprint));
    });

    test('DomainManager isolates health rankings per network profile and persists them', () async {
      SharedPreferences.setMockInitialValues({});
      final store = await LocalStore.create();
      const fakeNow = 2000000;

      final dm = DomainManager(
        httpClient: JmHttpClient(dohProviderName: 'system'),
        clockMs: () => fakeNow,
      );

      final imgA = JmConfig.defaultImageDomains[0];
      final imgB = JmConfig.defaultImageDomains[1];

      dm.switchNetworkProfile('wifi');
      dm.recordImageSuccess(imgA, 110);
      dm.recordImageSuccess(imgB, 700);
      expect(dm.allImageDomains.first, imgA);

      dm.switchNetworkProfile('cellular');
      dm.recordImageSuccess(imgA, 1400);
      dm.recordImageSuccess(imgB, 180);
      expect(dm.allImageDomains.first, imgB);

      // Switching back to Wi-Fi restores Wi-Fi winner immediately.
      dm.switchNetworkProfile('wifi');
      expect(dm.allImageDomains.first, imgA);

      await store.saveNodeHealth(dm.exportHealthJson());
      final restored = DomainManager(
        httpClient: JmHttpClient(dohProviderName: 'system'),
        initialHealth: store.loadNodeHealth(),
        clockMs: () => fakeNow,
      );
      restored.switchNetworkProfile('cellular');
      expect(restored.allImageDomains.first, imgB);
      restored.switchNetworkProfile('wifi');
      expect(restored.allImageDomains.first, imgA);
    });

    test('NetworkCoordinator adapts profile, concurrency, and CF optimizer on Wi-Fi to Cellular switch', () async {
      var snap = const NetworkSnapshot(
        kind: NetworkKind.wifi,
        fingerprint: 'wifi|wlan0:192.168.1',
      );
      var cfProbeRuns = 0;

      final monitor = NetworkMonitor(
        minCheckInterval: Duration.zero,
        snapshotProvider: () async => snap,
      );
      final http = JmHttpClient(dohProviderName: 'system');
      final updateService = UpdateService(dio: Dio());
      final dm = DomainManager(httpClient: http);
      final scheduler = ImageLoadScheduler(maxConcurrent: 6);
      final cfOpt = CloudflareIpOptimizerCore(
        seedIps: const ['104.18.4.250'],
        probeFn: (ip, host, path) async {
          cfProbeRuns++;
          return CfIpProbeResult(ip: ip, ok: true, latencyMs: 80, statusCode: 200);
        },
      );

      final coordinator = NetworkCoordinator(
        monitor: monitor,
        httpClient: http,
        updateService: updateService,
        domainManager: dm,
        imageScheduler: scheduler,
        cfOptimizer: cfOpt,
      );

      // Initial capture applies Wi-Fi profile without triggering spurious reset.
      expect(await coordinator.checkAndApply(force: true), isFalse);
      expect(dm.currentNetworkProfile, 'wifi');
      expect(scheduler.maxConcurrent, 6);
      expect(cfProbeRuns, 0);

      // Switch to China Unicom cellular!
      snap = const NetworkSnapshot(
        kind: NetworkKind.cellular,
        fingerprint: 'cellular|rmnet_data0:10.88.12',
      );
      expect(await coordinator.checkAndApply(force: true), isTrue);
      await Future<void>.delayed(const Duration(milliseconds: 30));

      expect(dm.currentNetworkProfile, 'cellular');
      expect(scheduler.maxConcurrent, 4);
      expect(cfProbeRuns, 1);

      // Dynamic concurrency adjustment also works standalone and clamps safely.
      scheduler.setMaxConcurrent(99);
      expect(scheduler.maxConcurrent, 12);
      scheduler.setMaxConcurrent(0);
      expect(scheduler.maxConcurrent, 1);
    });
  });
}
