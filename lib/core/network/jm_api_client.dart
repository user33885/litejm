import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';

import '../crypto/jm_crypto.dart';
import '../models/comic_models.dart';
import '../models/json_parsers.dart';
import '../models/user_models.dart';
import '../storage/cache_service.dart';
import 'cloudflare_ip_optimizer.dart';
import 'domain_manager.dart';
import 'image_scheduler.dart';
import 'jm_config.dart';
import 'jm_http_client.dart';

class JmApiException implements Exception {
  const JmApiException(
    this.message, {
    this.statusCode,
    this.endpoint,
  });

  final String message;
  final int? statusCode;
  final String? endpoint;

  @override
  String toString() =>
      'JmApiException($message${statusCode != null ? ", status=$statusCode" : ""}${endpoint != null ? ", endpoint=$endpoint" : ""})';
}

class ConnectivityTestResult {
  const ConnectivityTestResult({
    required this.ok,
    required this.latencyMs,
    required this.host,
    this.error,
  });

  final bool ok;
  final int latencyMs;
  final String host;
  final String? error;
}

class _CachedChapterEntry {
  const _CachedChapterEntry({
    required this.chapter,
    required this.cachedAtMs,
  });

  final ChapterRead chapter;
  final int cachedAtMs;
}

class JmApiClient {
  JmApiClient({
    required this.httpClient,
    required this.domainManager,
    ImageLoadScheduler? imageScheduler,
    this._cfOptimizer,
    this.onBeforeRequest,
    this.hedgeDelay = const Duration(milliseconds: 2000),
    Duration? imageHedgeDelay,
  })  : imageScheduler = imageScheduler ?? ImageLoadScheduler(maxConcurrent: 6),
        imageHedgeDelay = imageHedgeDelay ?? const Duration(milliseconds: 1500);

  final JmHttpClient httpClient;
  final DomainManager domainManager;
  final ImageLoadScheduler imageScheduler;
  final CloudflareIpOptimizerCore? _cfOptimizer;
  final Future<void> Function()? onBeforeRequest;
  final Duration hedgeDelay;
  final Duration imageHedgeDelay;

  Completer<void>? _initCompleter;
  bool _initialized = false;

  final Map<String, _CachedChapterEntry> _chapterReadCache = {};
  final Set<String> _prefetchingChapterIds = {};

  static const _chapterCacheTtlMs = 10 * 60 * 1000;
  static const _chapterCacheMaxEntries = 30;

  static const _alreadyCheckedKeywords = [
    '今天已經簽到過了',
    '今天已经签到过了',
    '已完成打卡',
    '今天已经签到',
    '今日已完成',
    '已簽到',
    '已签到',
    '已打卡',
  ];

  bool get isInitialized => _initialized;

  void clearMemoryCaches() {
    _chapterReadCache.clear();
  }

  Future<void> ensureInitialized({bool forceRefresh = false}) {
    if (_initialized && !forceRefresh) return Future.value();
    if (_initCompleter != null && !forceRefresh) {
      return _initCompleter!.future;
    }

    final completer = Completer<void>();
    _initCompleter = completer;
    _runInitialization(completer);
    return completer.future;
  }

  Future<void> _runInitialization(Completer<void> completer) async {
    try {
      await onBeforeRequest?.call();
      final optimizer = _cfOptimizer;
      if (optimizer != null &&
          optimizer.enabled &&
          httpClient.proxyAddress.isEmpty) {
        unawaited(optimizer.warmUpIfNeeded());
      }

      // Refresh remote server list asynchronously without blocking cold start.
      final discoverFuture = domainManager
          .discoverApiDomains()
          .catchError((_) => const <String>[]);

      final initialDomains = domainManager.allApiDomains;
      final topCandidates = initialDomains.take(3).toList();
      final tried = <String>{...topCandidates};

      var handshakeOk = await _raceStartupHandshake(topCandidates);

      if (!handshakeOk) {
        await discoverFuture.timeout(
          const Duration(seconds: 4),
          onTimeout: () => const <String>[],
        );
        final remaining = domainManager.allApiDomains
            .where((d) => tried.add(d))
            .toList();
        if (remaining.isNotEmpty) {
          handshakeOk = await _raceStartupHandshake(remaining.take(3).toList());
          if (!handshakeOk) {
            for (final domain in remaining.skip(3)) {
              final sw = Stopwatch()..start();
              try {
                await fetchSetting(overrideDomain: domain);
                sw.stop();
                domainManager.recordApiSuccess(domain, sw.elapsedMilliseconds);
                domainManager.setActiveApiDomain(domain);
                handshakeOk = true;
                break;
              } catch (_) {
                sw.stop();
                domainManager.recordApiFailure(domain);
              }
            }
          }
        }
      }

      if (!handshakeOk) {
        throw const JmApiException(
          '无法连接接口，请检查网络或切换线路',
          endpoint: '/setting',
        );
      }

      _initialized = true;
      if (!completer.isCompleted) {
        completer.complete();
      }
    } catch (e, st) {
      _initCompleter = null;
      if (!completer.isCompleted) {
        completer.completeError(e, st);
      }
    }
  }

  Future<bool> _raceStartupHandshake(List<String> candidates) async {
    if (candidates.isEmpty) return false;
    final completer = Completer<bool>();
    final tokens = <String, CancelToken>{
      for (final d in candidates) d: CancelToken(),
    };
    var remaining = candidates.length;

    for (final domain in candidates) {
      final token = tokens[domain]!;
      () async {
        final sw = Stopwatch()..start();
        try {
          await fetchSetting(overrideDomain: domain, cancelToken: token);
          sw.stop();
          domainManager.recordApiSuccess(domain, sw.elapsedMilliseconds);
          domainManager.setActiveApiDomain(domain);
          for (final entry in tokens.entries) {
            if (entry.key != domain && !entry.value.isCancelled) {
              entry.value.cancel('startup_winner');
            }
          }
          if (!completer.isCompleted) {
            completer.complete(true);
          }
        } catch (e) {
          sw.stop();
          final cancelledByWinner =
              token.isCancelled || (e is DioException && e.type == DioExceptionType.cancel);
          if (!cancelledByWinner) {
            domainManager.recordApiFailure(domain);
          }
          remaining--;
          if (remaining == 0 && !completer.isCompleted) {
            completer.complete(false);
          }
        }
      }();
    }

    return completer.future;
  }

  Future<ConnectivityTestResult> testConnectivity() async {
    final candidates = domainManager.allApiDomains.take(2).toList();
    if (candidates.isEmpty) {
      return const ConnectivityTestResult(
        ok: false,
        latencyMs: 0,
        host: '',
        error: '无可用线路',
      );
    }

    Object? lastErr;
    for (final host in candidates) {
      final sw = Stopwatch()..start();
      try {
        await fetchSetting(overrideDomain: host)
            .timeout(const Duration(seconds: 7));
        sw.stop();
        domainManager.recordApiSuccess(host, sw.elapsedMilliseconds);
        return ConnectivityTestResult(
          ok: true,
          latencyMs: sw.elapsedMilliseconds,
          host: host,
        );
      } catch (e) {
        sw.stop();
        lastErr = e;
      }
    }

    return ConnectivityTestResult(
      ok: false,
      latencyMs: 0,
      host: candidates.first,
      error: lastErr?.toString().split('\n').first ?? '连接失败',
    );
  }

  Future<Map<String, dynamic>> fetchSetting({
    String? overrideDomain,
    CancelToken? cancelToken,
  }) async {
    final domain = overrideDomain ?? domainManager.activeApiDomain;
    final ts = _unixTs();
    final auth = JmCrypto.buildTokenHeaders(
      ts,
      version: domainManager.appVersion,
    );
    final resp = await httpClient.getText(
      'https://$domain/setting',
      queryParameters: {'t': ts},
      headers: {
        'token': auth.token,
        'tokenparam': auth.tokenParam,
      },
      cancelToken: cancelToken,
    );
    final decoded = _unwrapEncryptedResponse(resp, ts, '/setting');
    final map = JsonParsers.asMap(decoded);

    final serverVer = JsonParsers.asString(map['jm3_version']);
    if (serverVer.isNotEmpty) {
      domainManager.setAppVersion(serverVer);
    }
    final imgHost = JsonParsers.asString(map['img_host']);
    if (imgHost.isNotEmpty) {
      domainManager.registerDiscoveredImageHost(imgHost);
    }
    return map;
  }

  Future<List<PromoteSection>> getPromote({int page = 0}) async {
    final decoded = await _requestEncrypted(
      '/promote',
      query: {'page': page.toString()},
    );
    return JsonParsers.asList(decoded)
        .map((e) => PromoteSection.fromJson(JsonParsers.asMap(e)))
        .where((s) => s.isSupportedComicSection)
        .toList();
  }

  Future<PagedComics> getPromoteList({
    required String id,
    int page = 1,
  }) async {
    final decoded = await _requestEncrypted(
      '/promote_list',
      query: {'id': id, 'page': page.toString()},
    );
    final map = JsonParsers.asMap(decoded);
    final items = JsonParsers.asList(map['list'])
        .map((e) => ComicSummary.fromJson(JsonParsers.asMap(e)))
        .where((e) => e.id.isNotEmpty)
        .toList();
    final total = JsonParsers.asInt(map['total'], fallback: items.length);
    return PagedComics(
      items: items,
      total: total,
      page: page,
      hasMore: items.length >= 20 && page * items.length < total,
    );
  }

  Future<List<ComicSummary>> getLatest({int page = 1}) async {
    final decoded = await _requestEncrypted(
      '/latest',
      query: {'page': page.toString()},
    );
    final list = decoded is List
        ? decoded
        : JsonParsers.asList(JsonParsers.asMap(decoded)['content']);
    return list
        .map((e) => ComicSummary.fromJson(JsonParsers.asMap(e)))
        .where((e) => e.id.isNotEmpty)
        .toList();
  }

  Future<PagedComics> getSerialization({
    String type = 'all',
    String date = '1',
    int page = 1,
  }) async {
    final decoded = await _requestEncrypted(
      '/serialization',
      query: {
        'type': type,
        'date': date,
        'page': page.toString(),
      },
    );
    final map = JsonParsers.asMap(decoded);
    final items = JsonParsers.asList(map['list'])
        .map((e) => ComicSummary.fromJson(JsonParsers.asMap(e)))
        .where((e) => e.id.isNotEmpty)
        .toList();
    final total = JsonParsers.asInt(map['total'], fallback: items.length);
    return PagedComics(
      items: items,
      total: total,
      page: page,
      hasMore: items.length >= 40 && page * 40 < total,
    );
  }

  Future<WeekMeta> getWeekMeta() async {
    final decoded = await _requestEncrypted('/week');
    return WeekMeta.fromJson(JsonParsers.asMap(decoded));
  }

  Future<PagedComics> getWeekFilter({
    required String id,
    required String type,
    int page = 1,
  }) async {
    final decoded = await _requestEncrypted(
      '/week/filter',
      query: {
        'id': id,
        'type': type,
        'page': page.toString(),
      },
    );
    final map = JsonParsers.asMap(decoded);
    final items = JsonParsers.asList(map['list'])
        .map((e) => ComicSummary.fromJson(JsonParsers.asMap(e)))
        .where((e) => e.id.isNotEmpty)
        .toList();
    final total = JsonParsers.asInt(map['total'], fallback: items.length);
    return PagedComics(
      items: items,
      total: total,
      page: page,
      hasMore: items.length >= 20 && page * 20 < total,
    );
  }

  Future<CategoryOverview> getCategories() async {
    final decoded = await _requestEncrypted('/categories');
    return CategoryOverview.fromJson(JsonParsers.asMap(decoded));
  }

  Future<PagedComics> getCategoriesFilter({
    String category = '0',
    String orderBy = 'mv',
    String time = 'a',
    int page = 1,
  }) async {
    final o = time == 'a' ? orderBy : '${orderBy}_$time';
    final decoded = await _requestEncrypted(
      '/categories/filter',
      query: {
        'page': page.toString(),
        'order': '',
        'c': category,
        'o': o,
      },
    );
    final map = JsonParsers.asMap(decoded);
    final items = JsonParsers.asList(map['content'])
        .map((e) => ComicSummary.fromJson(JsonParsers.asMap(e)))
        .where((e) => e.id.isNotEmpty)
        .toList();
    final total = JsonParsers.asInt(map['total'], fallback: items.length);
    return PagedComics(
      items: items,
      total: total,
      page: page,
      hasMore: items.length >= 80 && page * 80 < total,
    );
  }

  Future<List<String>> getHotTags() async {
    final decoded = await _requestEncrypted('/hot_tags');
    return JsonParsers.asStringList(decoded);
  }

  Future<List<ComicSummary>> getRandomRecommend() async {
    final decoded = await _requestEncrypted('/random_recommend');
    return JsonParsers.asList(decoded)
        .map((e) => ComicSummary.fromJson(JsonParsers.asMap(e)))
        .where((e) => e.id.isNotEmpty)
        .toList();
  }

  Future<SearchResult> search({
    required String query,
    int page = 1,
    String orderBy = 'mr',
    String time = 'a',
    int mainTag = 0,
  }) async {
    final decoded = await _requestEncrypted(
      '/search',
      query: {
        'main_tag': mainTag.toString(),
        'search_query': query.trim(),
        'page': page.toString(),
        'o': orderBy,
        't': time,
      },
    );
    final map = JsonParsers.asMap(decoded);
    final redirectAid = JsonParsers.asString(map['redirect_aid']);
    if (redirectAid.isNotEmpty) {
      return SearchResult(
        items: const [],
        total: 1,
        page: page,
        redirectAlbumId: redirectAid,
      );
    }

    final items = JsonParsers.asList(map['content'])
        .map((e) => ComicSummary.fromJson(JsonParsers.asMap(e)))
        .where((e) => e.id.isNotEmpty)
        .toList();
    final total = JsonParsers.asInt(map['total'], fallback: items.length);
    return SearchResult(
      items: items,
      total: total,
      page: page,
    );
  }

  Future<AlbumDetail> getAlbumDetail(
    String albumId, {
    bool allowRedirect = true,
  }) async {
    final cleanId = JmConfig.tryParseJmId(albumId) ?? albumId.trim();
    final decoded = await _requestEncrypted(
      '/album',
      query: {'id': cleanId},
    );
    final map = JsonParsers.asMap(decoded);
    final name = JsonParsers.asString(map['name']);
    if (name.isEmpty) {
      throw JmApiException('未找到编号 JM$cleanId 对应的漫画', endpoint: '/album');
    }
    final detail = AlbumDetail.fromJson(map);
    if (allowRedirect &&
        detail.seriesId.isNotEmpty &&
        detail.seriesId != '0' &&
        detail.seriesId != detail.id) {
      return getAlbumDetail(detail.seriesId, allowRedirect: false);
    }
    return detail;
  }

  Future<ChapterRead> getChapterRead(
    String photoId, {
    bool forceRefresh = false,
  }) async {
    final cleanId = JmConfig.tryParseJmId(photoId) ?? photoId.trim();
    final now = DateTime.now().millisecondsSinceEpoch;
    if (!forceRefresh) {
      final hit = _chapterReadCache[cleanId];
      if (hit != null && now - hit.cachedAtMs < _chapterCacheTtlMs) {
        return hit.chapter;
      }
    }

    ChapterRead? chapter;
    try {
      final decoded = await _requestEncrypted(
        '/comic_read',
        query: {'id': cleanId},
      );
      final map = JsonParsers.asMap(decoded);
      final parsed = ChapterRead.fromComicReadJson(map);
      if (parsed.images.isNotEmpty) {
        chapter = parsed;
      }
    } catch (_) {}

    if (chapter == null) {
      final chapterDecoded = await _requestEncrypted(
        '/chapter',
        query: {'id': cleanId},
      );
      final map = JsonParsers.asMap(chapterDecoded);
      final images = JsonParsers.asStringList(map['images']);
      final scrambleId = await _fetchScrambleIdFallback(cleanId);
      final series = AlbumEpisode.dedupeById(
        JsonParsers.asList(map['series'])
            .map((e) => AlbumEpisode.fromJson(JsonParsers.asMap(e))),
      );

      chapter = ChapterRead(
        id: JsonParsers.asString(map['id'], fallback: cleanId),
        name: JsonParsers.stripHtml(JsonParsers.asString(map['name'])),
        images: images,
        scrambleId: scrambleId,
        seriesId: JsonParsers.asString(map['series_id'], fallback: '0'),
        series: series,
      );
    }

    if (chapter.images.isNotEmpty) {
      if (_chapterReadCache.length >= _chapterCacheMaxEntries) {
        _chapterReadCache.remove(_chapterReadCache.keys.first);
      }
      _chapterReadCache[cleanId] = _CachedChapterEntry(
        chapter: chapter,
        cachedAtMs: now,
      );
    }
    return chapter;
  }

  /// Warms chapter metadata and the first [pageCount] pages in the background
  /// so tapping "开始阅读" enters the reader without waiting for network I/O.
  Future<void> prefetchChapterHeadStart(
    String photoId, {
    required ImageByteCache byteCache,
    int startPage = 0,
    int pageCount = 3,
    Future<void> Function(
      Uint8List bytes,
      String photoId,
      String imageName,
      int scrambleId,
    )? onPageBytesReady,
  }) async {
    final cleanId = JmConfig.tryParseJmId(photoId) ?? photoId.trim();
    if (cleanId.isEmpty || !_prefetchingChapterIds.add(cleanId)) return;

    try {
      final chapter = await getChapterRead(cleanId);
      if (chapter.images.isEmpty) return;

      final begin = startPage.clamp(0, chapter.images.length - 1);
      final end = (begin + pageCount - 1).clamp(begin, chapter.images.length - 1);
      final tasks = <Future<void>>[];

      for (var idx = begin; idx <= end; idx++) {
        final imageName = chapter.images[idx];
        final isWarmDecodeTarget = idx < begin + 2;
        tasks.add(() async {
          try {
            final cacheKey = 'photo_${chapter.id}_$imageName';
            var bytes = await byteCache.read(cacheKey);
            if (bytes == null) {
              bytes = await downloadImageBytes(
                relativePath: '/media/photos/${chapter.id}/$imageName',
                priority: ImageLoadPriority.low,
              );
              await byteCache.write(cacheKey, bytes);
            }
            if (isWarmDecodeTarget && onPageBytesReady != null) {
              await onPageBytesReady(
                bytes,
                chapter.id,
                imageName,
                chapter.scrambleId,
              );
            }
          } catch (_) {}
        }());
      }

      await Future.wait(tasks);
    } catch (_) {
    } finally {
      _prefetchingChapterIds.remove(cleanId);
    }
  }

  Future<int> _fetchScrambleIdFallback(String photoId) async {
    await ensureInitialized();
    final ts = _unixTs();
    final auth = JmCrypto.buildTokenHeaders(
      ts,
      version: domainManager.appVersion,
      secret: JmConfig.appTokenSecret2,
    );
    try {
      final resp = await httpClient.getText(
        'https://${domainManager.activeApiDomain}/chapter_view_template',
        queryParameters: {
          'id': photoId,
          'mode': 'vertical',
          'page': '0',
          'app_img_shunt': '1',
          'express': 'off',
          'v': ts,
        },
        headers: {
          'token': auth.token,
          'tokenparam': auth.tokenParam,
        },
      );
      final match = RegExp(r'var\s+scramble_id\s*=\s*(\d+);')
          .firstMatch(resp.data ?? '');
      if (match != null) {
        return int.tryParse(match.group(1)!) ?? JmConfig.defaultScrambleId;
      }
    } catch (_) {}
    return JmConfig.defaultScrambleId;
  }

  Future<PagedComments> getComments({
    String? albumId,
    int page = 1,
  }) async {
    final decoded = await _requestEncrypted(
      '/forum',
      query: {
        'mode': 'all',
        'page': page.toString(),
        if (albumId != null && albumId.isNotEmpty) 'aid': albumId,
      },
    );
    final map = JsonParsers.asMap(decoded);
    final items = JsonParsers.asList(map['list'])
        .map((e) => CommentItem.fromJson(JsonParsers.asMap(e)))
        .where((e) => e.content.isNotEmpty)
        .toList();
    final total = JsonParsers.asInt(map['total'], fallback: items.length);
    return PagedComments(items: items, total: total, page: page);
  }

  Future<ApiActionResult> postComment({
    required String albumId,
    required String comment,
    String? parentCommentId,
  }) async {
    final decoded = await _requestEncrypted(
      '/comment',
      isPost: true,
      formData: {
        'aid': albumId,
        'comment': comment.trim(),
        if (parentCommentId != null && parentCommentId.isNotEmpty)
          'comment_id': parentCommentId,
      },
    );
    final map = JsonParsers.asMap(decoded);
    final status = JsonParsers.asString(map['status']).toLowerCase();
    final msg = JsonParsers.stripHtml(
      JsonParsers.asString(map['msg'], fallback: '评论已提交'),
    );
    final ok = status == 'ok' || status == '1' || status.isEmpty;
    return ApiActionResult(ok: ok, message: msg);
  }

  Future<ApiActionResult> likeAlbum(String albumId) async {
    final decoded = await _requestEncrypted(
      '/like',
      isPost: true,
      formData: {'id': albumId},
    );
    final map = JsonParsers.asMap(decoded);
    final status = JsonParsers.asString(map['status']).toLowerCase();
    final msg = JsonParsers.stripHtml(
      JsonParsers.asString(map['msg'], fallback: '操作已完成'),
    );
    return ApiActionResult(
      ok: status == 'ok' || status == 'success' || status == '1',
      message: msg,
    );
  }

  Future<UserProfile> login({
    required String username,
    required String password,
  }) async {
    final decoded = await _requestEncrypted(
      '/login',
      isPost: true,
      formData: {
        'username': username.trim(),
        'password': password,
      },
    );
    final map = JsonParsers.asMap(decoded);
    final profile = UserProfile.fromLoginJson(
      map,
      fallbackUsername: username.trim(),
    );
    if (profile.sessionCookieAvs.isNotEmpty) {
      httpClient.setCookies({'AVS': profile.sessionCookieAvs});
    }
    return profile;
  }

  Future<void> logout() async {
    try {
      await _requestEncrypted('/logout', isPost: true);
    } catch (_) {
    } finally {
      httpClient.clearCookies();
      clearMemoryCaches();
      _initialized = false;
      _initCompleter = null;
    }
  }

  Future<FavoritePageResult> getFavorites({
    int page = 1,
    String folderId = '0',
    String orderBy = 'mr',
  }) async {
    final decoded = await _requestEncrypted(
      '/favorite',
      query: {
        'page': page.toString(),
        'folder_id': folderId,
        'o': orderBy,
      },
    );
    final map = JsonParsers.asMap(decoded);
    final items = JsonParsers.asList(map['list'])
        .map((e) => ComicSummary.fromJson(JsonParsers.asMap(e)))
        .where((e) => e.id.isNotEmpty)
        .toList();
    final folders = JsonParsers.asList(map['folder_list'])
        .map((e) => FavoriteFolder.fromJson(JsonParsers.asMap(e)))
        .where((e) => e.id.isNotEmpty)
        .toList();
    final total = JsonParsers.asInt(map['total'], fallback: items.length);
    final count = JsonParsers.asInt(map['count'], fallback: items.length);

    final hasMore = count >= 20 && page * 20 < total;
    return FavoritePageResult(
      items: items,
      folders: folders,
      total: total,
      count: count,
      page: page,
      hasMore: hasMore,
    );
  }

  Future<FavoriteToggleResult> toggleFavorite(
    String albumId, {
    String? expectedType,
  }) async {
    final decoded = await _requestEncrypted(
      '/favorite',
      isPost: true,
      formData: {'aid': albumId},
    );
    final map = JsonParsers.asMap(decoded);
    final status = JsonParsers.asString(map['status']);
    final actualType = JsonParsers.asString(map['type']);
    final msg = JsonParsers.stripHtml(JsonParsers.asString(map['msg']));
    if (status != 'ok') {
      throw JmApiException(msg.isNotEmpty ? msg : '收藏操作失败', endpoint: '/favorite');
    }

    if (expectedType != null &&
        actualType.isNotEmpty &&
        actualType != expectedType &&
        (actualType == 'add' || actualType == 'remove')) {
      await _requestEncrypted(
        '/favorite',
        isPost: true,
        formData: {'aid': albumId},
      );
      throw JmApiException(
        '收藏状态不一致（已自动回滚），请刷新后重试',
        endpoint: '/favorite',
      );
    }

    return FavoriteToggleResult(
      isFavorited: actualType == 'add',
      message: msg.isNotEmpty ? msg : (actualType == 'add' ? '已加入收藏' : '已移除收藏'),
    );
  }

  Future<ApiActionResult> manageFavoriteFolder({
    required String type,
    String? folderId,
    String? folderName,
    String? albumId,
  }) async {
    final form = <String, dynamic>{'type': type};
    if (folderId != null && folderId.isNotEmpty) form['folder_id'] = folderId;
    if (folderName != null && folderName.isNotEmpty) {
      form['folder_name'] = folderName.trim();
    }
    if (albumId != null && albumId.isNotEmpty) form['aid'] = albumId;

    final decoded = await _requestEncrypted(
      '/favorite_folder',
      isPost: true,
      formData: form,
    );
    final map = JsonParsers.asMap(decoded);
    final status = JsonParsers.asString(map['status']).toLowerCase();
    final msg = JsonParsers.stripHtml(
      JsonParsers.asString(map['msg'], fallback: '收藏夹已更新'),
    );
    return ApiActionResult(
      ok: status == 'ok' || status == 'success' || status == '1',
      message: msg,
    );
  }

  Future<DailyInfo> getDaily({required String userId}) async {
    final decoded = await _requestEncrypted(
      '/daily',
      query: {'user_id': userId},
    );
    final map = JsonParsers.asMap(decoded);
    final dailyId = JsonParsers.asString(map['daily_id']);
    final msg = JsonParsers.asString(map['msg']);
    final checkedIn = _alreadyCheckedKeywords.any(msg.contains) ||
        JsonParsers.asString(map['error']) == 'finished';
    return DailyInfo(
      dailyId: dailyId,
      threeDaysCoin: JsonParsers.asString(map['three_days_coin']),
      sevenDaysCoin: JsonParsers.asString(map['seven_days_coin']),
      checkedInToday: checkedIn,
      message: msg,
    );
  }

  Future<DailyCheckResult> dailyCheckIn({
    required String userId,
    String? dailyId,
  }) async {
    var resolvedDailyId = dailyId ?? '';
    if (resolvedDailyId.isEmpty) {
      final info = await getDaily(userId: userId);
      resolvedDailyId = info.dailyId;
      if (resolvedDailyId.isEmpty) {
        throw const JmApiException('未获取到今日签到活动编号', endpoint: '/daily');
      }
    }

    final decoded = await _requestEncrypted(
      '/daily_chk',
      isPost: true,
      formData: {
        'user_id': userId,
        'daily_id': resolvedDailyId,
      },
    );
    final map = JsonParsers.asMap(decoded);
    final msg = JsonParsers.stripHtml(JsonParsers.asString(map['msg']));
    final already = _alreadyCheckedKeywords.any(msg.contains);
    return DailyCheckResult(
      alreadyCheckedIn: already,
      message: msg.isNotEmpty ? msg : (already ? '今日已完成签到' : '签到成功'),
    );
  }

  Future<Uint8List> downloadImageBytes({
    required String relativePath,
    CancelToken? cancelToken,
    ImageLoadPriority priority = ImageLoadPriority.normal,
  }) {
    final normalizedPath =
        relativePath.startsWith('/') ? relativePath : '/$relativePath';

    return imageScheduler.schedule<Uint8List>(
      dedupeKey: normalizedPath,
      priority: priority,
      cancelToken: cancelToken,
      work: (sharedToken) =>
          _downloadImageWithMirrorAndHedging(normalizedPath, sharedToken),
    );
  }

  Future<Uint8List> _downloadImageWithMirrorAndHedging(
    String normalizedPath,
    CancelToken cancelToken,
  ) async {
    await onBeforeRequest?.call();
    final headers = <String, String>{
      'Accept': 'image/avif,image/webp,image/apng,image/*,*/*;q=0.8',
      'X-Requested-With': 'com.JMComic3.app',
      'Referer': 'https://${domainManager.activeApiDomain}',
      'Accept-Language': 'zh-CN,zh;q=0.9,en-US;q=0.8,en;q=0.7',
    };

    final customMirror = domainManager.customImageMirror;
    if (customMirror.isNotEmpty) {
      try {
        final resp = await httpClient
            .getBytes(
              '$customMirror$normalizedPath',
              headers: headers,
              cancelToken: cancelToken,
            )
            .timeout(const Duration(seconds: 6));
        if (resp.statusCode == 200 &&
            resp.data != null &&
            resp.data!.length > 64) {
          return resp.data!;
        }
      } catch (e) {
        if (e is DioException && e.type == DioExceptionType.cancel) {
          rethrow;
        }
        // Automatically fall through to official CDNs if custom mirror fails.
      }
    }

    final domains = domainManager.allImageDomains;
    if (domains.isEmpty) {
      throw JmApiException('无可用图床节点', endpoint: normalizedPath);
    }

    return _executeHedgedCandidates<Uint8List>(
      candidates: domains,
      externalCancel: cancelToken,
      hedgeDelayOverride: imageHedgeDelay,
      attempt: (host, token) async {
        final sw = Stopwatch()..start();
        try {
          final resp = await httpClient.getBytes(
            'https://$host$normalizedPath',
            headers: headers,
            cancelToken: token,
          );
          sw.stop();
          if (resp.statusCode == 200 &&
              resp.data != null &&
              resp.data!.length > 64) {
            domainManager.recordImageSuccess(host, sw.elapsedMilliseconds);
            return resp.data!;
          }
          domainManager.recordImageFailure(host);
          throw JmApiException(
            '图片加载失败 (HTTP ${resp.statusCode})',
            statusCode: resp.statusCode,
            endpoint: normalizedPath,
          );
        } catch (e) {
          sw.stop();
          if (e is DioException && e.type == DioExceptionType.cancel) {
            rethrow;
          }
          if (e is! JmApiException) {
            domainManager.recordImageFailure(host);
          }
          rethrow;
        }
      },
      fallbackError: () =>
          JmApiException('所有图床节点加载失败', endpoint: normalizedPath),
    );
  }

  Future<dynamic> _requestEncrypted(
    String path, {
    bool isPost = false,
    Map<String, dynamic>? query,
    Map<String, dynamic>? formData,
    CancelToken? cancelToken,
  }) async {
    await ensureInitialized();
    await onBeforeRequest?.call();
    final domains = domainManager.allApiDomains;

    Future<dynamic> runSingleHost(String domain, CancelToken? token) async {
      final sw = Stopwatch()..start();
      final ts = _unixTs();
      final auth = JmCrypto.buildTokenHeaders(
        ts,
        version: domainManager.appVersion,
      );
      final headers = {
        'token': auth.token,
        'tokenparam': auth.tokenParam,
      };
      try {
        final resp = isPost
            ? await httpClient.postForm(
                'https://$domain$path',
                formData: formData,
                headers: headers,
                cancelToken: token,
              )
            : await httpClient.getText(
                'https://$domain$path',
                queryParameters: query,
                headers: headers,
                cancelToken: token,
              );
        sw.stop();

        if (resp.statusCode == 401) {
          throw const JmApiException('请先登录', statusCode: 401);
        }

        final decoded = _unwrapEncryptedResponse(resp, ts, path);
        domainManager.recordApiSuccess(domain, sw.elapsedMilliseconds);
        return decoded;
      } on JmApiException catch (e) {
        sw.stop();
        if (e.statusCode == 401) rethrow;
        domainManager.recordApiFailure(domain);
        rethrow;
      } catch (e) {
        sw.stop();
        if (e is DioException && e.type == DioExceptionType.cancel) {
          rethrow;
        }
        domainManager.recordApiFailure(domain);
        rethrow;
      }
    }

    // Never hedge non-idempotent POST requests (login, comment, favorite, like, check-in).
    if (isPost) {
      Object? lastError;
      for (final domain in domains) {
        try {
          return await runSingleHost(domain, cancelToken);
        } on JmApiException catch (e) {
          if (e.statusCode == 401) rethrow;
          lastError = e;
        } catch (e) {
          if (e is DioException && e.type == DioExceptionType.cancel) rethrow;
          lastError = e;
        }
      }
      if (lastError is JmApiException) throw lastError;
      throw JmApiException('请求失败：$lastError', endpoint: path);
    }

    try {
      return await _executeHedgedCandidates<dynamic>(
        candidates: domains,
        externalCancel: cancelToken,
        attempt: (domain, token) => runSingleHost(domain, token),
        fallbackError: () => JmApiException('请求失败', endpoint: path),
      );
    } on JmApiException {
      rethrow;
    } catch (e) {
      if (e is DioException && e.type == DioExceptionType.cancel) rethrow;
      throw JmApiException('请求失败：$e', endpoint: path);
    }
  }

  /// Races the top two candidates with a delayed hedge ([hedgeDelay]),
  /// canceling the losing request as soon as a valid result arrives, and falls
  /// back sequentially through any remaining tail candidates if both fail.
  Future<T> _executeHedgedCandidates<T>({
    required List<String> candidates,
    required Future<T> Function(String host, CancelToken token) attempt,
    required Exception Function() fallbackError,
    CancelToken? externalCancel,
    Duration? hedgeDelayOverride,
  }) async {
    if (candidates.isEmpty) throw fallbackError();
    if (externalCancel?.isCancelled ?? false) {
      throw DioException.requestCancelled(
        requestOptions: RequestOptions(path: candidates.first),
        reason: externalCancel?.cancelError?.error,
      );
    }

    Object? lastError;

    if (candidates.length >= 2) {
      try {
        return await _raceHedgedPair<T>(
          primary: candidates[0],
          secondary: candidates[1],
          attempt: attempt,
          externalCancel: externalCancel,
          delay: hedgeDelayOverride ?? hedgeDelay,
        );
      } on JmApiException catch (e) {
        if (e.statusCode == 401) rethrow;
        lastError = e;
      } catch (e) {
        if (e is DioException &&
            e.type == DioExceptionType.cancel &&
            (externalCancel?.isCancelled ?? false)) {
          rethrow;
        }
        lastError = e;
      }
    } else {
      final token = CancelToken();
      externalCancel?.whenCancel.then((err) {
        if (!token.isCancelled) token.cancel(err.error);
      });
      try {
        return await attempt(candidates[0], token);
      } catch (e) {
        rethrow;
      }
    }

    for (final host in candidates.skip(2)) {
      if (externalCancel?.isCancelled ?? false) {
        throw DioException.requestCancelled(
          requestOptions: RequestOptions(path: host),
          reason: externalCancel?.cancelError?.error,
        );
      }
      final token = CancelToken();
      externalCancel?.whenCancel.then((err) {
        if (!token.isCancelled) token.cancel(err.error);
      });
      try {
        return await attempt(host, token);
      } on JmApiException catch (e) {
        if (e.statusCode == 401) rethrow;
        lastError = e;
      } catch (e) {
        if (e is DioException &&
            e.type == DioExceptionType.cancel &&
            (externalCancel?.isCancelled ?? false)) {
          rethrow;
        }
        lastError = e;
      }
    }

    if (lastError != null) throw lastError;
    throw fallbackError();
  }

  Future<T> _raceHedgedPair<T>({
    required String primary,
    required String secondary,
    required Future<T> Function(String host, CancelToken token) attempt,
    required Duration delay,
    CancelToken? externalCancel,
  }) {
    final completer = Completer<T>();
    final primaryToken = CancelToken();
    final secondaryToken = CancelToken();
    Timer? hedgeTimer;
    var secondaryStarted = false;
    var finishedCount = 0;
    Object? lastErr;
    StackTrace? lastSt;

    if (externalCancel != null) {
      externalCancel.whenCancel.then((err) {
        hedgeTimer?.cancel();
        if (!primaryToken.isCancelled) primaryToken.cancel(err.error);
        if (!secondaryToken.isCancelled) secondaryToken.cancel(err.error);
        if (!completer.isCompleted) {
          completer.completeError(err);
        }
      });
    }

    late void Function() startSecondary;

    void launch(
      String host,
      CancelToken myToken,
      CancelToken otherToken, {
      required bool isPrimary,
    }) {
      () async {
        try {
          final value = await attempt(host, myToken);
          hedgeTimer?.cancel();
          if (!otherToken.isCancelled) {
            otherToken.cancel('hedged_winner');
          }
          if (!completer.isCompleted) {
            completer.complete(value);
          }
        } catch (e, st) {
          final externallyCancelled = externalCancel?.isCancelled ?? false;
          final cancelledInternally = myToken.isCancelled && !externallyCancelled;

          if (e is JmApiException && e.statusCode == 401) {
            hedgeTimer?.cancel();
            if (!otherToken.isCancelled) otherToken.cancel('auth_401');
            if (!completer.isCompleted) {
              completer.completeError(e, st);
            }
            return;
          }

          if (externallyCancelled) {
            if (!completer.isCompleted) {
              completer.completeError(e, st);
            }
            return;
          }

          if (!cancelledInternally) {
            lastErr = e;
            lastSt = st;
          }
          finishedCount++;

          if (isPrimary && !secondaryStarted && !completer.isCompleted) {
            hedgeTimer?.cancel();
            startSecondary();
          } else if (finishedCount >= (secondaryStarted ? 2 : 1) &&
              !completer.isCompleted) {
            hedgeTimer?.cancel();
            completer.completeError(lastErr ?? e, lastSt ?? st);
          }
        }
      }();
    }

    startSecondary = () {
      if (secondaryStarted ||
          completer.isCompleted ||
          secondaryToken.isCancelled ||
          (externalCancel?.isCancelled ?? false)) {
        return;
      }
      secondaryStarted = true;
      launch(secondary, secondaryToken, primaryToken, isPrimary: false);
    };

    hedgeTimer = Timer(delay, startSecondary);
    launch(primary, primaryToken, secondaryToken, isPrimary: true);

    return completer.future;
  }

  dynamic _unwrapEncryptedResponse(
    JmHttpResponse<String> resp,
    String ts,
    String path,
  ) {
    if (resp.statusCode != 200 || resp.data == null || resp.data!.isEmpty) {
      throw JmApiException(
        '接口返回异常状态码 ${resp.statusCode}',
        statusCode: resp.statusCode,
        endpoint: path,
      );
    }
    final wrapper = JmCrypto.extractJsonObject(resp.data!);
    final code = JsonParsers.asInt(wrapper['code']);
    if (code != 200) {
      final errMsg = JsonParsers.asString(
        wrapper['errorMsg'],
        fallback: '服务端返回错误码 $code',
      );
      throw JmApiException(errMsg, statusCode: code, endpoint: path);
    }
    final rawData = wrapper['data'];
    if (rawData is! String || rawData.isEmpty) {
      final errMsg = JsonParsers.asString(wrapper['errorMsg']);
      if (errMsg.isNotEmpty) {
        throw JmApiException(errMsg, statusCode: code, endpoint: path);
      }
      return const <String, dynamic>{};
    }
    final plain = JmCrypto.decodeRespData(rawData, ts);
    return jsonDecode(plain);
  }

  String _unixTs() => (DateTime.now().millisecondsSinceEpoch ~/ 1000).toString();
}
