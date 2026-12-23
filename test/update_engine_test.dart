import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:litejm/app/providers.dart';
import 'package:litejm/core/models/user_models.dart';
import 'package:litejm/core/network/cloudflare_ip_optimizer_core.dart';
import 'package:litejm/core/network/domain_manager.dart';
import 'package:litejm/core/network/jm_http_client.dart';
import 'package:litejm/core/storage/local_store.dart';
import 'package:litejm/core/update/app_version.dart';
import 'package:litejm/core/update/file_hash.dart';
import 'package:litejm/core/update/update_installer.dart';
import 'package:litejm/core/update/update_models.dart';
import 'package:litejm/core/update/update_service.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeHttpAdapter implements HttpClientAdapter {
  _FakeHttpAdapter(this.handler);

  final Future<ResponseBody> Function(RequestOptions options) handler;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) =>
      handler(options);

  @override
  void close({bool force = false}) {}
}

class _FakeInstaller implements PlatformUpdateInstaller {
  _FakeInstaller(this.tempDir, {this.outcomeType = InstallOutcomeType.launched});

  final Directory tempDir;
  InstallOutcomeType outcomeType;
  int installCalls = 0;
  int exitCalls = 0;
  final Map<String, Uint8List> hotAssets = {};

  @override
  bool get supportsInAppInstall => true;

  @override
  Future<List<String>> preferredDownloadKeys() async =>
      const ['android_arm64', 'android_universal'];

  @override
  Future<String> prepareUpdateFilePath(String fileName) async =>
      '${tempDir.path}${Platform.pathSeparator}$fileName';

  @override
  Future<void> deleteFileIfExists(String path) async {
    final f = File(path);
    if (await f.exists()) await f.delete();
  }

  @override
  Future<InstallOutcome> installPackage({
    required String filePath,
    required String assetKey,
  }) async {
    installCalls++;
    return InstallOutcome(
      type: outcomeType,
      message: outcomeType == InstallOutcomeType.permissionRequired
          ? '请先授权安装未知应用'
          : 'ok',
    );
  }

  @override
  Future<Uint8List?> readHotAsset(String key) async => hotAssets[key];

  @override
  Future<void> writeHotAsset(String key, Uint8List bytes) async {
    hotAssets[key] = bytes;
  }

  @override
  Future<void> exitForRestart() async {
    exitCalls++;
  }
}

void main() {
  group('AppVersionInfo & UpdateModels', () {
    test('compares semver and buildNumber accurately', () {
      expect(
        AppVersionInfo.isRemoteNewer(
          remoteVersion: '1.0.1',
          remoteBuildNumber: 1,
          localVersion: '1.0.0',
          localBuildNumber: 1,
        ),
        isTrue,
      );
      expect(
        AppVersionInfo.isRemoteNewer(
          remoteVersion: '1.0.0',
          remoteBuildNumber: 2,
          localVersion: '1.0.0',
          localBuildNumber: 1,
        ),
        isTrue,
      );
      expect(
        AppVersionInfo.isRemoteNewer(
          remoteVersion: 'v1.10.0',
          remoteBuildNumber: 10,
          localVersion: '1.2.9',
          localBuildNumber: 9,
        ),
        isTrue,
      );
      expect(
        AppVersionInfo.isRemoteNewer(
          remoteVersion: '1.0.0',
          remoteBuildNumber: 1,
          localVersion: '1.0.0',
          localBuildNumber: 1,
        ),
        isFalse,
      );
      expect(
        AppVersionInfo.isRemoteNewer(
          remoteVersion: '0.9.9',
          remoteBuildNumber: 99,
          localVersion: '1.0.0',
          localBuildNumber: 1,
        ),
        isFalse,
      );
    });

    test('parses accent color hex defensively', () {
      expect(UiHotOverrides.parseHexColor('#E05A47'), const Color(0xFFE05A47));
      expect(UiHotOverrides.parseHexColor('80FF0000'), const Color(0x80FF0000));
      expect(UiHotOverrides.parseHexColor('not-a-color'), isNull);
      expect(UiHotOverrides.parseHexColor(''), isNull);
    });
  });

  group('UpdateService failover & SHA-256 verification', () {
    test('falls back to secondary manifest mirror when primary fails', () async {
      final dio = Dio();
      dio.httpClientAdapter = _FakeHttpAdapter((opts) async {
        if (opts.uri.host == 'primary.example.com') {
          return ResponseBody.fromString('502 bad gateway', 502);
        }
        return ResponseBody.fromString(
          jsonEncode({
            'schemaVersion': 1,
            'latestVersion': '1.2.0',
            'buildNumber': 5,
            'changelog': ['新增热更新'],
            'downloads': {},
          }),
          200,
        );
      });

      final service = UpdateService(
        dio: dio,
        manifestUrls: const [
          'https://primary.example.com/manifest.json',
          'https://backup.example.com/manifest.json',
        ],
      );

      final res = await service.fetchManifest();
      expect(res.sourceHost, 'backup.example.com');
      expect(res.manifest.latestVersion, '1.2.0');
      expect(res.manifest.buildNumber, 5);
    });

    test('rejects tampered primary binary and succeeds via fallback mirror', () async {
      final tmp = await Directory.systemTemp.createTemp('litejm_upd_test_');
      addTearDown(() => tmp.delete(recursive: true));

      final goodBytes = Uint8List.fromList(utf8.encode('VALID_RELEASE_BINARY_PAYLOAD'));
      final badBytes = Uint8List.fromList(utf8.encode('TAMPERED_PAYLOAD'));
      final expectedSha = sha256HexOfBytes(goodBytes);

      final dio = Dio();
      dio.httpClientAdapter = _FakeHttpAdapter((opts) async {
        final payload = opts.uri.host == 'bad.example.com' ? badBytes : goodBytes;
        return ResponseBody.fromBytes(
          payload,
          200,
          headers: {
            Headers.contentLengthHeader: [payload.length.toString()],
          },
        );
      });

      final service = UpdateService(dio: dio);
      final installer = _FakeInstaller(tmp);
      final asset = UpdateDownloadAsset(
        url: 'https://bad.example.com/app.apk',
        fallbackUrls: const ['https://good.example.com/app.apk'],
        sha256: expectedSha,
        size: goodBytes.length,
      );

      final savePath = await installer.prepareUpdateFilePath('app.apk');
      final verifiedPath = await service.downloadAndVerifyPackage(
        asset: asset,
        savePath: savePath,
        installer: installer,
        onProgress: (_, _) {},
      );

      expect(await File(verifiedPath).readAsBytes(), goodBytes);
      expect(await sha256HexOfFileIfExists(verifiedPath), expectedSha);
    });
  });

  group('UpdateNotifier hot-config, hot-assets & data preservation', () {
    test('applies hot domains, caches verified hot assets, handles permission retry & preserves user data', () async {
      SharedPreferences.setMockInitialValues({});
      final store = await LocalStore.create();

      // Seed existing user data to verify updates NEVER wipe local data.
      await store.saveHistory(const [
        ReadingHistoryItem(
          albumId: '287234',
          title: '保留测试漫画',
          author: '作者A',
          chapterId: '287234',
          chapterName: '第1话',
          pageIndex: 12,
          totalPages: 35,
          updatedAtMs: 1700000000000,
        ),
      ]);

      final tmp = await Directory.systemTemp.createTemp('litejm_notifier_test_');
      addTearDown(() => tmp.delete(recursive: true));

      final hotIconBytes = Uint8List.fromList([137, 80, 78, 71, 1, 2, 3, 4]);
      final hotIconSha = sha256HexOfBytes(hotIconBytes);
      final pkgBytes = Uint8List.fromList(utf8.encode('APK_CONTENT_V1_1_0'));
      final pkgSha = sha256HexOfBytes(pkgBytes);

      var pkgDownloads = 0;
      final dio = Dio();
      dio.httpClientAdapter = _FakeHttpAdapter((opts) async {
        if (opts.uri.path.endsWith('/manifest.json')) {
          return ResponseBody.fromString(
            jsonEncode({
              'schemaVersion': 1,
              'latestVersion': '9.9.0',
              'buildNumber': 99,
              'title': 'LiteJM v9.9.0',
              'changelog': ['修复若干已知问题', '优化热更新体验'],
              'downloads': {
                'android_arm64': {
                  'url': 'https://litejm.liteserver0721.top/releases/v9.9.0/app.apk',
                  'sha256': pkgSha,
                  'size': pkgBytes.length,
                },
              },
              'hotConfig': {
                'configVersion': 3,
                'appVersionOverride': '2.1.20',
                'extraApiDomains': ['hot-api.example.com'],
                'extraImageDomains': ['hot-cdn.example.com'],
                'extraCloudflareIps': ['104.18.4.250', '198.41.200.13'],
                'uiOverrides': {
                  'brandTitle': 'LiteJM+',
                  'accentColorHex': '#3B82F6',
                },
                'assets': {
                  'app_icon': {
                    'url': 'https://litejm.liteserver0721.top/assets/app_icon.png',
                    'sha256': hotIconSha,
                  },
                },
              },
            }),
            200,
          );
        }
        if (opts.uri.path.endsWith('/app_icon.png')) {
          return ResponseBody.fromBytes(hotIconBytes, 200);
        }
        pkgDownloads++;
        return ResponseBody.fromBytes(
          pkgBytes,
          200,
          headers: {
            Headers.contentLengthHeader: [pkgBytes.length.toString()],
          },
        );
      });

      final httpClient = JmHttpClient();
      final dm = DomainManager(httpClient: httpClient);
      final service = UpdateService(
        dio: dio,
        manifestUrls: const ['https://litejm.liteserver0721.top/manifest.json'],
      );
      final installer = _FakeInstaller(
        tmp,
        outcomeType: InstallOutcomeType.permissionRequired,
      );
      final cfOpt = CloudflareIpOptimizerCore(
        seedIps: const ['141.101.120.15'],
        probeFn: (ip, host, path) async =>
            CfIpProbeResult(ip: ip, ok: true, latencyMs: 88, statusCode: 200),
      );
      final settingsNotifier = SettingsNotifier(
        store,
        httpClient,
        dm,
        service,
        cfOpt,
      );
      final notifier = UpdateNotifier(
        store,
        service,
        installer,
        dm,
        settingsNotifier,
        cfOpt,
      );

      // 1. Silent startup check applies hot-config & increments popup nonce immediately
      await notifier.checkForUpdates(silent: true);
      expect(notifier.state.hasUpdate, isTrue);
      expect(notifier.state.pendingPopupNonce, 1);
      expect(dm.allApiDomains, contains('hot-api.example.com'));
      expect(dm.allImageDomains, contains('hot-cdn.example.com'));
      expect(cfOpt.allCandidateIps, contains('104.18.4.250'));
      expect(cfOpt.allCandidateIps, isNot(contains('198.41.200.13')));
      expect(dm.appVersion, '2.1.20');
      expect(notifier.state.hotConfig.uiOverrides.brandTitle, 'LiteJM+');
      await notifier.pendingHotAssetSync;
      expect(notifier.state.hotAssetBytes['app_icon'], hotIconBytes);

      // 2. Ignoring this version prevents silent startup re-popup
      await notifier.ignoreCurrentUpdate();
      await notifier.checkForUpdates(silent: true);
      expect(notifier.state.pendingPopupNonce, 1);

      // 3. Download -> Android permission required -> Retry installs WITHOUT re-downloading!
      await notifier.downloadAndInstallUpdate();
      expect(pkgDownloads, 1);
      expect(installer.installCalls, 1);
      expect(notifier.state.stage, UpdateStage.permissionRequired);

      installer.outcomeType = InstallOutcomeType.restarting;
      await notifier.downloadAndInstallUpdate();
      expect(pkgDownloads, 1); // Reused verified file!
      expect(installer.installCalls, 2);
      expect(installer.exitCalls, 1);
      expect(notifier.state.stage, UpdateStage.restarting);

      // 4. Verify user reading history is completely preserved!
      final preserved = store.loadHistory();
      expect(preserved.length, 1);
      expect(preserved.first.albumId, '287234');
      expect(preserved.first.pageIndex, 12);
    });

    test('concurrent checkForUpdates calls coalesce and slow hot assets never block check', () async {
      SharedPreferences.setMockInitialValues({});
      final store = await LocalStore.create();
      final tmp = await Directory.systemTemp.createTemp('litejm_upd_coalesce_');
      addTearDown(() => tmp.delete(recursive: true));

      final hotAssetGate = Completer<void>();
      var manifestCalls = 0;

      final manifestJson = jsonEncode({
        'schemaVersion': 1,
        'latestVersion': '9.2.0',
        'buildNumber': 92,
        'downloads': {
          'android_arm64': {
            'url': 'https://litejm.top/releases/v9.2.0/app.apk',
            'sha256': '',
            'size': 1024,
          },
        },
        'hotConfig': {
          'configVersion': 6,
          'assets': {
            'app_icon': {
              'url': 'https://litejm.top/site/icon-192.png',
              'sha256': '',
            },
          },
        },
      });

      final dio = Dio();
      dio.httpClientAdapter = _FakeHttpAdapter((opts) async {
        if (opts.uri.path.endsWith('/manifest.json')) {
          manifestCalls++;
          await Future<void>.delayed(const Duration(milliseconds: 40));
          return ResponseBody.fromString(manifestJson, 200);
        }
        // Stall hot asset until released after checkForUpdates already returned.
        await hotAssetGate.future;
        return ResponseBody.fromBytes(Uint8List.fromList([1, 2, 3, 4]), 200);
      });

      final httpClient = JmHttpClient();
      final dm = DomainManager(httpClient: httpClient);
      final service = UpdateService(
        dio: dio,
        manifestUrls: const ['https://litejm.top/manifest.json'],
      );
      final installer = _FakeInstaller(tmp);
      final cfOpt = CloudflareIpOptimizerCore(
        seedIps: const ['141.101.120.15'],
        probeFn: (ip, host, path) async =>
            CfIpProbeResult(ip: ip, ok: true, latencyMs: 80, statusCode: 200),
      );
      final settingsNotifier = SettingsNotifier(store, httpClient, dm, service, cfOpt);
      final notifier = UpdateNotifier(store, service, installer, dm, settingsNotifier, cfOpt);

      // Fire two concurrent checks: both must await the same request and return
      // immediately even though hotAssetGate is still blocked.
      await Future.wait([
        notifier.checkForUpdates(silent: true),
        notifier.checkForUpdates(silent: false),
      ]).timeout(const Duration(seconds: 2));

      expect(manifestCalls, 1);
      expect(notifier.state.stage, UpdateStage.available);
      expect(notifier.state.hasUpdate, isTrue);

      hotAssetGate.complete();
      await notifier.pendingHotAssetSync;
      expect(notifier.state.hotAssetBytes['app_icon'], Uint8List.fromList([1, 2, 3, 4]));
    });
  });
}
