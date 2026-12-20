import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/models/user_models.dart';
import '../core/network/domain_manager.dart';
import '../core/network/jm_api_client.dart';
import '../core/network/jm_http_client.dart';
import '../core/storage/cache_service.dart';
import '../core/storage/local_store.dart';

/// Overridden in `main.dart` after SharedPreferences initializes.
final localStoreProvider = Provider<LocalStore>((ref) {
  throw UnimplementedError('localStoreProvider must be overridden at startup');
});

final imageByteCacheProvider = Provider<ImageByteCache>((ref) {
  return createImageByteCache();
});

final jmHttpClientProvider = Provider<JmHttpClient>((ref) {
  final store = ref.watch(localStoreProvider);
  final settings = store.loadSettings();
  final client = JmHttpClient(proxyAddress: settings.proxyAddress);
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
  );
});

final jmApiClientProvider = Provider<JmApiClient>((ref) {
  return JmApiClient(
    httpClient: ref.watch(jmHttpClientProvider),
    domainManager: ref.watch(domainManagerProvider),
  );
});

// -----------------------------------------------------------------------------
// Settings Controller
// -----------------------------------------------------------------------------

class SettingsNotifier extends StateNotifier<AppSettingsData> {
  SettingsNotifier(this._store, this._httpClient, this._domainManager)
      : super(_store.loadSettings());

  final LocalStore _store;
  final JmHttpClient _httpClient;
  final DomainManager _domainManager;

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
    await update(state.copyWith(proxyAddress: trimmed));
  }

  Future<void> selectApiDomain(String domain) async {
    _domainManager.setActiveApiDomain(domain);
    await update(state.copyWith(preferredApiDomain: domain));
  }

  Future<void> selectImageDomain(String domain) async {
    _domainManager.setActiveImageDomain(domain);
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
  );
});

// -----------------------------------------------------------------------------
// Auth / Account Controller
// -----------------------------------------------------------------------------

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

// -----------------------------------------------------------------------------
// Reading History Controller (Local precise chapter & page tracking)
// -----------------------------------------------------------------------------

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

// -----------------------------------------------------------------------------
// Search History Controller
// -----------------------------------------------------------------------------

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

// -----------------------------------------------------------------------------
// Offline Chapter Download & Cache Controller
// -----------------------------------------------------------------------------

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
  OfflineCacheNotifier(this._store, this._api, this._byteCache)
      : super(OfflineCacheState(chapters: _store.loadCachedChapters()));

  final LocalStore _store;
  final JmApiClient _api;
  final ImageByteCache _byteCache;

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
  );
});
