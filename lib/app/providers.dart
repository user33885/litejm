import 'dart:async';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/models/user_models.dart';
import '../core/network/cloudflare_ip_optimizer.dart';
import '../core/network/domain_manager.dart';
import '../core/network/image_scheduler.dart';
import '../core/network/jm_api_client.dart';
import '../core/network/jm_http_adapter.dart';
import '../core/network/jm_http_client.dart';
import '../core/network/network_monitor.dart';
import '../core/storage/cache_service.dart';
import '../core/storage/local_store.dart';
import '../core/update/app_version.dart';
import '../core/update/update_installer.dart';
import '../core/update/update_models.dart';
import '../core/update/update_service.dart';
import '../core/utils/external_link.dart';
import '../core/widgets/decoded_image_pool.dart';

final localStoreProvider = Provider<LocalStore>((ref) {
  throw UnimplementedError('localStoreProvider must be overridden at startup');
});

final imageByteCacheProvider = Provider<ImageByteCache>((ref) {
  return createImageByteCache();
});

final decodedImagePoolProvider = Provider<DecodedImagePool>((ref) {
  final pool = DecodedImagePool(maxEntries: 6);
  ref.onDispose(pool.dispose);
  return pool;
});

final cloudflareOptimizerProvider = Provider<CloudflareIpOptimizerCore>((ref) {
  return sharedCloudflareOptimizer;
});

final networkMonitorProvider = Provider<NetworkMonitor>((ref) {
  return createPlatformNetworkMonitor();
});

final imageSchedulerProvider = Provider<ImageLoadScheduler>((ref) {
  return ImageLoadScheduler(maxConcurrent: 6);
});

final jmHttpClientProvider = Provider<JmHttpClient>((ref) {
  final store = ref.watch(localStoreProvider);
  final settings = store.loadSettings();
  final client = JmHttpClient(
    proxyAddress: settings.proxyAddress,
    dohProviderName: settings.dohProvider,
    cfOptimizeEnabled: settings.cfOptimizeEnabled,
  );
  final savedCookies = store.loadSessionCookies();
  if (savedCookies.isNotEmpty) {
    client.setCookies(savedCookies);
  }
  return client;
});

final domainManagerProvider = Provider<DomainManager>((ref) {
  final store = ref.watch(localStoreProvider);
  final settings = store.loadSettings();
  final httpClient = ref.watch(jmHttpClientProvider);
  return DomainManager(
    httpClient: httpClient,
    customApiDomains: settings.customApiDomains,
    customImageDomains: settings.customImageDomains,
    preferredApiDomain: settings.preferredApiDomain,
    preferredImageDomain: settings.preferredImageDomain,
    customImageMirror: settings.customImageMirror,
    initialHealth: store.loadNodeHealth(),
    onHealthChanged: (healthMap) {
      unawaited(store.saveNodeHealth(healthMap));
    },
  );
});

final updateInstallerProvider = Provider<PlatformUpdateInstaller>((ref) {
  return createPlatformUpdateInstaller();
});

typedef ExternalUrlOpener = Future<bool> Function(String url);

final externalLinkOpenerProvider = Provider<ExternalUrlOpener>((ref) {
  return openExternalUrl;
});

final updateServiceProvider = Provider<UpdateService>((ref) {
  final store = ref.watch(localStoreProvider);
  final settings = store.loadSettings();
  return UpdateService(
    proxyAddress: settings.proxyAddress,
    dohProviderName: settings.dohProvider,
    cfOptimizeEnabled: settings.cfOptimizeEnabled,
  );
});

class NetworkCoordinator {
  NetworkCoordinator({
    required this.monitor,
    required this.httpClient,
    required this.updateService,
    required this.domainManager,
    required this.imageScheduler,
    required this.cfOptimizer,
  });

  final NetworkMonitor monitor;
  final JmHttpClient httpClient;
  final UpdateService updateService;
  final DomainManager domainManager;
  final ImageLoadScheduler imageScheduler;
  final CloudflareIpOptimizerCore cfOptimizer;

  bool _bootstrapped = false;

  NetworkSnapshot get currentNetwork => monitor.current;

  Future<bool> checkAndApply({bool force = false}) async {
    final changed = await monitor.checkChanged(force: force);
    final snap = monitor.current;
    if (!_bootstrapped && snap.fingerprint.isNotEmpty) {
      _bootstrapped = true;
      _applyProfileTuning(snap.kind);
    }
    if (changed) {
      _applyProfileTuning(snap.kind);
      clearSharedDohCache(resetTransport: true);
      httpClient.resetConnectionPool();
      updateService.resetConnectionPool();
      unawaited(cfOptimizer.onNetworkChanged());
    }
    return changed;
  }

  void _applyProfileTuning(NetworkKind kind) {
    domainManager.switchNetworkProfile(kind.profileBucket);
    imageScheduler.setMaxConcurrent(
      kind == NetworkKind.cellular ? 4 : 6,
    );
  }
}

final networkCoordinatorProvider = Provider<NetworkCoordinator>((ref) {
  return NetworkCoordinator(
    monitor: ref.watch(networkMonitorProvider),
    httpClient: ref.watch(jmHttpClientProvider),
    updateService: ref.watch(updateServiceProvider),
    domainManager: ref.watch(domainManagerProvider),
    imageScheduler: ref.watch(imageSchedulerProvider),
    cfOptimizer: ref.watch(cloudflareOptimizerProvider),
  );
});

final jmApiClientProvider = Provider<JmApiClient>((ref) {
  final coordinator = ref.watch(networkCoordinatorProvider);
  return JmApiClient(
    httpClient: ref.watch(jmHttpClientProvider),
    domainManager: ref.watch(domainManagerProvider),
    imageScheduler: ref.watch(imageSchedulerProvider),
    cfOptimizer: ref.watch(cloudflareOptimizerProvider),
    onBeforeRequest: () => coordinator.checkAndApply(),
  );
});

class SettingsNotifier extends StateNotifier<AppSettingsData> {
  SettingsNotifier(
    this._store,
    this._httpClient,
    this._domainManager,
    this._updateService, [
    CloudflareIpOptimizerCore? cfOptimizer,
  ])  : _cfOptimizer = cfOptimizer ?? sharedCloudflareOptimizer,
        super(_store.loadSettings());

  final LocalStore _store;
  final JmHttpClient _httpClient;
  final DomainManager _domainManager;
  final UpdateService _updateService;
  final CloudflareIpOptimizerCore _cfOptimizer;

  Future<void> update(AppSettingsData next) async {
    if (!mounted) return;
    state = next;
    await _store.saveSettings(next);
  }

  Future<void> setTheme(AppThemePreference pref) =>
      update(state.copyWith(themePreference: pref));

  Future<void> togglePrivacyBlur() =>
      update(state.copyWith(privacyBlur: !state.privacyBlur));

  Future<void> setReaderMode(ReaderMode mode) =>
      update(state.copyWith(readerMode: mode));

  Future<void> setPreloadCount(int count) =>
      update(state.copyWith(preloadCount: count.clamp(1, 8)));

  Future<void> setProxyAddress(String proxy) async {
    final trimmed = proxy.trim();
    _httpClient.updateProxy(trimmed);
    _updateService.updateProxy(trimmed);
    await update(state.copyWith(proxyAddress: trimmed));
  }

  Future<void> setDohProvider(String provider) async {
    final clean = provider.trim();
    _httpClient.updateDohProvider(clean);
    _updateService.updateDohProvider(clean);
    await update(state.copyWith(dohProvider: clean));
  }

  Future<void> setCfOptimizeEnabled(bool enabled) async {
    _cfOptimizer.setEnabled(enabled);
    _httpClient.updateCfOptimizeEnabled(enabled);
    _updateService.updateCfOptimizeEnabled(enabled);
    if (enabled) {
      unawaited(_cfOptimizer.warmUpIfNeeded());
    }
    await update(state.copyWith(cfOptimizeEnabled: enabled));
  }

  Future<bool> setCustomImageMirror(String rawMirror) async {
    final ok = _domainManager.setCustomImageMirror(rawMirror);
    if (!ok) return false;
    await update(
      state.copyWith(customImageMirror: _domainManager.customImageMirror),
    );
    return true;
  }

  Future<void> setAutoCheckUpdate(bool enabled) =>
      update(state.copyWith(autoCheckUpdate: enabled));

  Future<void> setIgnoredUpdateVersion(String version) =>
      update(state.copyWith(ignoredUpdateVersion: version.trim()));

  Future<void> selectApiDomain(String domain) async {
    _domainManager.setActiveApiDomain(domain, manual: true);
    await update(state.copyWith(preferredApiDomain: domain));
  }

  Future<void> selectImageDomain(String domain) async {
    _domainManager.setActiveImageDomain(domain, manual: true);
    await update(state.copyWith(preferredImageDomain: domain));
  }

  Future<bool> addCustomApiDomain(String domain) async {
    final ok = _domainManager.addCustomApiDomain(domain);
    if (!ok) return false;
    await update(
      state.copyWith(customApiDomains: _domainManager.customApiDomains),
    );
    return true;
  }

  Future<void> removeCustomApiDomain(String domain) async {
    _domainManager.removeCustomApiDomain(domain);
    await update(
      state.copyWith(
        customApiDomains: _domainManager.customApiDomains,
        preferredApiDomain: _domainManager.activeApiDomain,
      ),
    );
  }

  Future<bool> addCustomImageDomain(String domain) async {
    final ok = _domainManager.addCustomImageDomain(domain);
    if (!ok) return false;
    await update(
      state.copyWith(customImageDomains: _domainManager.customImageDomains),
    );
    return true;
  }

  Future<void> removeCustomImageDomain(String domain) async {
    _domainManager.removeCustomImageDomain(domain);
    await update(
      state.copyWith(
        customImageDomains: _domainManager.customImageDomains,
        preferredImageDomain: _domainManager.activeImageDomain,
      ),
    );
  }
}

final settingsProvider =
    StateNotifierProvider<SettingsNotifier, AppSettingsData>((ref) {
  return SettingsNotifier(
    ref.watch(localStoreProvider),
    ref.watch(jmHttpClientProvider),
    ref.watch(domainManagerProvider),
    ref.watch(updateServiceProvider),
    ref.watch(cloudflareOptimizerProvider),
  );
});

class AuthNotifier extends StateNotifier<UserProfile?> {
  AuthNotifier(this._store, this._api, this._http)
      : super(_store.loadUserProfile());

  final LocalStore _store;
  final JmApiClient _api;
  final JmHttpClient _http;

  Future<UserProfile> login({
    required String username,
    required String password,
  }) async {
    final profile = await _api.login(username: username, password: password);
    if (!mounted) return profile;
    state = profile;
    await _store.saveUserProfile(profile);
    await _store.saveSessionCookies(_http.cookies);
    return profile;
  }

  Future<void> logout() async {
    await _api.logout();
    if (!mounted) return;
    state = null;
    await _store.saveUserProfile(null);
    await _store.saveSessionCookies(const {});
  }
}

final authProvider = StateNotifierProvider<AuthNotifier, UserProfile?>((ref) {
  return AuthNotifier(
    ref.watch(localStoreProvider),
    ref.watch(jmApiClientProvider),
    ref.watch(jmHttpClientProvider),
  );
});

class ReadingHistoryNotifier extends StateNotifier<List<ReadingHistoryItem>> {
  ReadingHistoryNotifier(this._store) : super(_store.loadHistory());

  final LocalStore _store;

  Future<void> record(ReadingHistoryItem item) async {
    if (!mounted) return;
    final next = [
      item,
      ...state.where((e) => e.albumId != item.albumId),
    ];
    state = next;
    await _store.saveHistory(next);
  }

  Future<void> remove(String albumId) async {
    if (!mounted) return;
    final next = state.where((e) => e.albumId != albumId).toList();
    state = next;
    await _store.saveHistory(next);
  }

  Future<void> clearAll() async {
    if (!mounted) return;
    state = const [];
    await _store.saveHistory(const []);
  }

  ReadingHistoryItem? findByAlbum(String albumId) {
    for (final item in state) {
      if (item.albumId == albumId) return item;
    }
    return null;
  }
}

final readingHistoryProvider =
    StateNotifierProvider<ReadingHistoryNotifier, List<ReadingHistoryItem>>(
        (ref) {
  return ReadingHistoryNotifier(ref.watch(localStoreProvider));
});

class SearchHistoryNotifier extends StateNotifier<List<String>> {
  SearchHistoryNotifier(this._store) : super(_store.loadSearchHistory());

  final LocalStore _store;

  Future<void> add(String query) async {
    if (!mounted) return;
    final clean = query.trim();
    if (clean.isEmpty) return;
    final next = [clean, ...state.where((e) => e != clean)].take(20).toList();
    state = next;
    await _store.saveSearchHistory(next);
  }

  Future<void> remove(String query) async {
    if (!mounted) return;
    final next = state.where((e) => e != query).toList();
    state = next;
    await _store.saveSearchHistory(next);
  }

  Future<void> clear() async {
    if (!mounted) return;
    state = const [];
    await _store.saveSearchHistory(const []);
  }
}

final searchHistoryProvider =
    StateNotifierProvider<SearchHistoryNotifier, List<String>>((ref) {
  return SearchHistoryNotifier(ref.watch(localStoreProvider));
});

class DownloadProgress {
  const DownloadProgress({
    required this.chapterId,
    required this.completed,
    required this.total,
    this.error,
  });

  final String chapterId;
  final int completed;
  final int total;
  final String? error;

  double get ratio => total > 0 ? (completed / total).clamp(0.0, 1.0) : 0.0;
}

class OfflineCacheState {
  const OfflineCacheState({
    required this.chapters,
    this.activeDownloads = const {},
  });

  final List<CachedChapterMeta> chapters;
  final Map<String, DownloadProgress> activeDownloads;

  OfflineCacheState copyWith({
    List<CachedChapterMeta>? chapters,
    Map<String, DownloadProgress>? activeDownloads,
  }) {
    return OfflineCacheState(
      chapters: chapters ?? this.chapters,
      activeDownloads: activeDownloads ?? this.activeDownloads,
    );
  }
}

class OfflineCacheNotifier extends StateNotifier<OfflineCacheState> {
  OfflineCacheNotifier(
    this._store,
    this._api,
    this._byteCache,
    this._decodedPool,
  ) : super(OfflineCacheState(chapters: _store.loadCachedChapters()));

  final LocalStore _store;
  final JmApiClient _api;
  final ImageByteCache _byteCache;
  final DecodedImagePool _decodedPool;

  bool isChapterCached(String chapterId) {
    return state.chapters.any((c) => c.chapterId == chapterId && c.isComplete);
  }

  CachedChapterMeta? getCachedChapter(String chapterId) {
    for (final c in state.chapters) {
      if (c.chapterId == chapterId) return c;
    }
    return null;
  }

  Future<void> downloadChapter({
    required String albumId,
    required String albumTitle,
    required String chapterId,
    required String chapterName,
  }) async {
    if (state.activeDownloads.containsKey(chapterId)) return;

    state = state.copyWith(
      activeDownloads: {
        ...state.activeDownloads,
        chapterId: DownloadProgress(
          chapterId: chapterId,
          completed: 0,
          total: 1,
        ),
      },
    );

    try {
      final chapter = await _api.getChapterRead(chapterId);
      final total = chapter.images.length;
      if (total == 0) {
        throw const JmApiException('该章节没有可缓存的图片');
      }

      var completed = 0;
      var totalBytes = 0;
      const concurrency = 4;
      final queue = List<String>.from(chapter.images);

      Future<void> worker() async {
        while (queue.isNotEmpty) {
          final imgName = queue.removeAt(0);
          final key = 'photo_${chapter.id}_$imgName';
          var bytes = await _byteCache.read(key);
          if (bytes == null) {
            bytes = await _api.downloadImageBytes(
              relativePath: '/media/photos/${chapter.id}/$imgName',
              priority: ImageLoadPriority.low,
            );
            await _byteCache.write(key, bytes);
          }
          totalBytes += bytes.length;
          completed++;
          if (!mounted) return;
          final updated = Map<String, DownloadProgress>.from(
            state.activeDownloads,
          );
          updated[chapterId] = DownloadProgress(
            chapterId: chapterId,
            completed: completed,
            total: total,
          );
          state = state.copyWith(activeDownloads: updated);
        }
      }

      await Future.wait(List.generate(concurrency, (_) => worker()));
      if (!mounted) return;

      final meta = CachedChapterMeta(
        albumId: albumId,
        albumTitle: albumTitle,
        chapterId: chapter.id,
        chapterName: chapterName.isNotEmpty ? chapterName : chapter.name,
        scrambleId: chapter.scrambleId,
        images: chapter.images,
        cachedCount: completed,
        totalBytes: totalBytes,
        savedAtMs: DateTime.now().millisecondsSinceEpoch,
      );

      final nextChapters = [
        meta,
        ...state.chapters.where((c) => c.chapterId != chapter.id),
      ];
      final nextActive =
          Map<String, DownloadProgress>.from(state.activeDownloads)
            ..remove(chapterId);
      state = state.copyWith(
        chapters: nextChapters,
        activeDownloads: nextActive,
      );
      await _store.saveCachedChapters(nextChapters);
    } catch (e) {
      if (mounted) {
        final nextActive =
            Map<String, DownloadProgress>.from(state.activeDownloads)
              ..remove(chapterId);
        state = state.copyWith(activeDownloads: nextActive);
      }
      rethrow;
    }
  }

  Future<void> removeChapter(String chapterId) async {
    await _byteCache.removeByPrefix('photo_${chapterId}_');
    if (!mounted) return;
    final next = state.chapters.where((c) => c.chapterId != chapterId).toList();
    state = state.copyWith(chapters: next);
    await _store.saveCachedChapters(next);
  }

  Future<void> clearAll() async {
    await _byteCache.clearAll();
    _decodedPool.clear();
    _api.clearMemoryCaches();
    await _store.clearApiSnapshots();
    if (!mounted) return;
    state = state.copyWith(chapters: const []);
    await _store.saveCachedChapters(const []);
  }
}

final offlineCacheProvider =
    StateNotifierProvider<OfflineCacheNotifier, OfflineCacheState>((ref) {
  return OfflineCacheNotifier(
    ref.watch(localStoreProvider),
    ref.watch(jmApiClientProvider),
    ref.watch(imageByteCacheProvider),
    ref.watch(decodedImagePoolProvider),
  );
});

class UpdateNotifier extends StateNotifier<UpdateState> {
  UpdateNotifier(
    this._store,
    this._service,
    this._installer,
    this._domainManager,
    this._settingsNotifier, [
    CloudflareIpOptimizerCore? cfOptimizer,
  ])  : _cfOptimizer = cfOptimizer ?? sharedCloudflareOptimizer,
        super(UpdateState(hotConfig: _store.loadHotConfig())) {
    _hydratePersistedHotConfig();
  }

  final LocalStore _store;
  final UpdateService _service;
  final PlatformUpdateInstaller _installer;
  final DomainManager _domainManager;
  final SettingsNotifier _settingsNotifier;
  final CloudflareIpOptimizerCore _cfOptimizer;

  CancelToken? _downloadCancelToken;
  Future<void>? _activeCheckFuture;
  Future<void>? _hotAssetSyncFuture;
  int _lastProgressUiEmitMs = 0;

  Future<void> get pendingHotAssetSync => _hotAssetSyncFuture ?? Future.value();

  void _hydratePersistedHotConfig() {
    final cfg = state.hotConfig;
    if (cfg.configVersion > 0) {
      _domainManager.applyHotConfig(
        extraApiDomains: cfg.extraApiDomains,
        extraImageDomains: cfg.extraImageDomains,
        appVersionOverride: cfg.appVersionOverride,
      );
      _cfOptimizer.setExtraIps(cfg.extraCloudflareIps);
      _loadCachedHotAssets(cfg);
    }
  }

  Future<void> _loadCachedHotAssets(HotConfigData cfg) async {
    if (cfg.assets.isEmpty) return;
    final loaded = <String, Uint8List>{...state.hotAssetBytes};
    var changed = false;
    for (final key in cfg.assets.keys) {
      final bytes = await _installer.readHotAsset(key);
      if (bytes != null && bytes.isNotEmpty) {
        loaded[key] = bytes;
        changed = true;
      }
    }
    if (changed && mounted) {
      state = state.copyWith(hotAssetBytes: loaded);
    }
  }

  Future<void> checkForUpdates({bool silent = false}) {
    if (!mounted) return Future.value();
    if (_activeCheckFuture != null) {
      return _activeCheckFuture!;
    }
    if (state.isBusy) return Future.value();
    final future = _runCheckForUpdates(silent: silent);
    _activeCheckFuture = future;
    future.whenComplete(() {
      if (_activeCheckFuture == future) {
        _activeCheckFuture = null;
      }
    });
    return future;
  }

  Future<void> _runCheckForUpdates({required bool silent}) async {
    state = state.copyWith(
      stage: UpdateStage.checking,
      clearError: true,
      clearStatus: true,
    );

    try {
      final result = await _service.fetchManifest();
      if (!mounted) return;
      final manifest = result.manifest;

      await _applyHotConfigImmediate(manifest.hotConfig);
      if (!mounted) return;
      // Sync binary hot assets in the background so update checks return
      // immediately instead of blocking on image downloads over slow cellular.
      final assetSync = _syncHotAssets(manifest.hotConfig);
      _hotAssetSyncFuture = assetSync;
      unawaited(
        assetSync.whenComplete(() {
          if (_hotAssetSyncFuture == assetSync) {
            _hotAssetSyncFuture = null;
          }
        }),
      );

      final isForced = manifest.forceUpdate ||
          manifest.minSupportedBuild > AppVersionInfo.currentBuildNumber;
      final hasNewer = AppVersionInfo.isRemoteNewer(
        remoteVersion: manifest.latestVersion,
        remoteBuildNumber: manifest.buildNumber,
      );

      String selectedKey = '';
      UpdateDownloadAsset? selectedAsset;
      final preferredKeys = await _installer.preferredDownloadKeys();
      for (final k in preferredKeys) {
        final candidate = manifest.downloads[k];
        if (candidate != null) {
          selectedKey = k;
          selectedAsset = candidate;
          break;
        }
      }
      if (selectedAsset == null &&
          preferredKeys.isNotEmpty &&
          manifest.downloads.isNotEmpty) {
        final first = manifest.downloads.entries.first;
        selectedKey = first.key;
        selectedAsset = first.value;
      }

      if (!mounted) return;
      final nowMs = DateTime.now().millisecondsSinceEpoch;
      final ignored = _settingsNotifier.state.ignoredUpdateVersion;
      final shouldAutoPopup = silent &&
          hasNewer &&
          (isForced || manifest.latestVersion != ignored);

      state = state.copyWith(
        stage: hasNewer ? UpdateStage.available : UpdateStage.upToDate,
        manifest: manifest,
        selectedAssetKey: selectedKey,
        selectedAsset: selectedAsset,
        hasUpdate: hasNewer,
        sourceHost: result.sourceHost,
        lastCheckedAtMs: nowMs,
        statusMessage: hasNewer ? null : '已是最新版本',
        pendingPopupNonce: shouldAutoPopup
            ? state.pendingPopupNonce + 1
            : state.pendingPopupNonce,
        clearDownloadedFile: !hasNewer,
      );
    } catch (e) {
      if (!mounted) return;
      state = state.copyWith(
        stage: silent ? UpdateStage.idle : UpdateStage.error,
        errorMessage: silent ? null : e.toString(),
        lastCheckedAtMs: DateTime.now().millisecondsSinceEpoch,
      );
    }
  }

  Future<void> _applyHotConfigImmediate(HotConfigData cfg) async {
    _domainManager.applyHotConfig(
      extraApiDomains: cfg.extraApiDomains,
      extraImageDomains: cfg.extraImageDomains,
      appVersionOverride: cfg.appVersionOverride,
    );
    _cfOptimizer.setExtraIps(cfg.extraCloudflareIps);
    await _store.saveHotConfig(cfg);
    if (!mounted) return;
    state = state.copyWith(hotConfig: cfg);
  }

  Future<void> _syncHotAssets(HotConfigData cfg) async {
    if (cfg.assets.isEmpty) return;
    final storedHashes = Map<String, String>.from(_store.loadHotAssetHashes());
    final updatedBytes = <String, Uint8List>{...state.hotAssetBytes};
    var hashesChanged = false;
    var bytesChanged = false;

    for (final entry in cfg.assets.entries) {
      if (!mounted) return;
      final key = entry.key;
      final item = entry.value;
      final localHash = storedHashes[key] ?? '';
      if (item.sha256.isNotEmpty && localHash == item.sha256) {
        if (!updatedBytes.containsKey(key)) {
          final cached = await _installer.readHotAsset(key);
          if (cached != null) {
            updatedBytes[key] = cached;
            bytesChanged = true;
            continue;
          }
        } else {
          continue;
        }
      }

      final bytes = await _service.fetchVerifiedHotAsset(item);
      if (bytes != null && bytes.isNotEmpty) {
        await _installer.writeHotAsset(key, bytes);
        updatedBytes[key] = bytes;
        bytesChanged = true;
        if (item.sha256.isNotEmpty) {
          storedHashes[key] = item.sha256;
          hashesChanged = true;
        }
      }
    }

    if (hashesChanged) {
      await _store.saveHotAssetHashes(storedHashes);
    }
    if (bytesChanged && mounted) {
      state = state.copyWith(hotAssetBytes: updatedBytes);
    }
  }

  Future<void> downloadAndInstallUpdate() async {
    if (!mounted) return;
    final manifest = state.manifest;
    final asset = state.selectedAsset;
    if (manifest == null || asset == null) {
      state = state.copyWith(
        stage: UpdateStage.error,
        errorMessage: '未找到适合当前设备的安装包',
      );
      return;
    }

    if (!_installer.supportsInAppInstall) {
      state = state.copyWith(
        stage: UpdateStage.error,
        errorMessage: '当前预览环境不支持直接安装，请前往发行版页面下载',
      );
      return;
    }

    if (state.stage == UpdateStage.permissionRequired &&
        state.downloadedFilePath != null) {
      await _installDownloadedFile(state.downloadedFilePath!);
      return;
    }

    if (state.stage == UpdateStage.downloading ||
        state.stage == UpdateStage.verifying ||
        state.stage == UpdateStage.installing ||
        state.stage == UpdateStage.restarting) {
      return;
    }

    final fileName = _deriveFileName(asset, manifest.latestVersion);
    final savePath = await _installer.prepareUpdateFilePath(fileName);
    if (!mounted) return;

    final token = CancelToken();
    _downloadCancelToken = token;
    _lastProgressUiEmitMs = 0;

    state = state.copyWith(
      stage: UpdateStage.downloading,
      downloadProgress: 0,
      receivedBytes: 0,
      totalBytes: asset.size,
      clearError: true,
      statusMessage: '正在下载...',
    );

    try {
      final verifiedPath = await _service.downloadAndVerifyPackage(
        asset: asset,
        savePath: savePath,
        installer: _installer,
        cancelToken: token,
        onProgress: (received, total) {
          if (!mounted) return;
          final effectiveTotal = total > 0 ? total : asset.size;
          final now = DateTime.now().millisecondsSinceEpoch;
          if (now - _lastProgressUiEmitMs < 80 &&
              (effectiveTotal <= 0 || received < effectiveTotal)) {
            return;
          }
          _lastProgressUiEmitMs = now;
          final ratio = effectiveTotal > 0
              ? (received / effectiveTotal).clamp(0.0, 1.0)
              : 0.0;
          state = state.copyWith(
            stage: UpdateStage.downloading,
            downloadProgress: ratio,
            receivedBytes: received,
            totalBytes: effectiveTotal,
          );
        },
      );

      if (!mounted) return;
      state = state.copyWith(
        stage: UpdateStage.verifying,
        downloadProgress: 1.0,
        downloadedFilePath: verifiedPath,
        statusMessage: '校验通过，正在准备安装...',
      );

      await _installDownloadedFile(verifiedPath);
    } on DioException catch (e) {
      if (!mounted) return;
      if (e.type == DioExceptionType.cancel) {
        state = state.copyWith(
          stage: UpdateStage.available,
          downloadProgress: 0,
          receivedBytes: 0,
          statusMessage: '已取消下载',
          clearError: true,
        );
      } else {
        state = state.copyWith(
          stage: UpdateStage.error,
          errorMessage: '下载失败：${e.message ?? e.toString()}',
        );
      }
    } catch (e) {
      if (!mounted) return;
      state = state.copyWith(
        stage: UpdateStage.error,
        errorMessage: e.toString(),
      );
    } finally {
      _downloadCancelToken = null;
    }
  }

  Future<void> _installDownloadedFile(String filePath) async {
    if (!mounted) return;
    state = state.copyWith(
      stage: UpdateStage.installing,
      statusMessage: '正在启动安装...',
      clearError: true,
    );

    try {
      final outcome = await _installer.installPackage(
        filePath: filePath,
        assetKey: state.selectedAssetKey,
      );
      if (!mounted) return;

      switch (outcome.type) {
        case InstallOutcomeType.permissionRequired:
          state = state.copyWith(
            stage: UpdateStage.permissionRequired,
            statusMessage: outcome.message,
          );
        case InstallOutcomeType.restarting:
          state = state.copyWith(
            stage: UpdateStage.restarting,
            statusMessage: outcome.message,
          );
          await _installer.exitForRestart();
        case InstallOutcomeType.launched:
          state = state.copyWith(
            stage: UpdateStage.available,
            statusMessage: outcome.message,
          );
        case InstallOutcomeType.unsupported:
          state = state.copyWith(
            stage: UpdateStage.error,
            errorMessage: outcome.message,
          );
      }
    } catch (e) {
      if (!mounted) return;
      state = state.copyWith(
        stage: UpdateStage.error,
        errorMessage: '安装失败：$e',
      );
    }
  }

  void cancelDownload() {
    _downloadCancelToken?.cancel('user_cancelled');
  }

  Future<void> ignoreCurrentUpdate() async {
    final version = state.manifest?.latestVersion ?? '';
    if (version.isNotEmpty) {
      await _settingsNotifier.setIgnoredUpdateVersion(version);
    }
  }

  bool hasUnreadRemoteNotice() {
    final notice = state.hotConfig.notice;
    if (!notice.isActive) return false;
    return _store.loadDismissedNoticeId() != notice.id;
  }

  Future<void> dismissRemoteNotice(String noticeId) async {
    if (noticeId.isNotEmpty) {
      await _store.saveDismissedNoticeId(noticeId);
    }
  }

  String _deriveFileName(UpdateDownloadAsset asset, String version) {
    final uri = Uri.tryParse(asset.url);
    final seg = uri != null && uri.pathSegments.isNotEmpty
        ? uri.pathSegments.last
        : '';
    if (seg.isNotEmpty && seg.contains('.')) {
      return seg;
    }
    return 'LiteJM-v$version-${state.selectedAssetKey}';
  }

  @override
  void dispose() {
    _downloadCancelToken?.cancel();
    super.dispose();
  }
}

final updateProvider = StateNotifierProvider<UpdateNotifier, UpdateState>((ref) {
  return UpdateNotifier(
    ref.watch(localStoreProvider),
    ref.watch(updateServiceProvider),
    ref.watch(updateInstallerProvider),
    ref.watch(domainManagerProvider),
    ref.watch(settingsProvider.notifier),
    ref.watch(cloudflareOptimizerProvider),
  );
});
