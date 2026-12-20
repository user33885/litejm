import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';

import '../crypto/jm_crypto.dart';
import '../models/comic_models.dart';
import '../models/json_parsers.dart';
import '../models/user_models.dart';
import 'domain_manager.dart';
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

class JmApiClient {
  JmApiClient({
    required this.httpClient,
    required this.domainManager,
  });

  final JmHttpClient httpClient;
  final DomainManager domainManager;

  Completer<void>? _initCompleter;
  bool _initialized = false;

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
      await domainManager.discoverApiDomains();
      var handshakeOk = false;
      for (final domain in domainManager.allApiDomains) {
        try {
          await fetchSetting(overrideDomain: domain);
          domainManager.setActiveApiDomain(domain);
          handshakeOk = true;
          break;
        } catch (_) {
          continue;
        }
      }
      if (!handshakeOk) {
        throw const JmApiException(
          '无法连接到任何 JM API 节点，请在设置中测速切换线路或检查代理配置',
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

  Future<Map<String, dynamic>> fetchSetting({String? overrideDomain}) async {
    final domain = overrideDomain ?? domainManager.activeApiDomain;
    final ts = _unixTs();
    final auth = JmCrypto.buildTokenHeaders(
      ts,
      version: domainManager.appVersion,
    );
    final resp = await httpClient.getText(
      'https://$domain/setting',
      // Cache buster prevents CDN/ISP from serving stale jm3_version or img_host.
      queryParameters: {'t': ts},
      headers: {
        'token': auth.token,
        'tokenparam': auth.tokenParam,
      },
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
        .where((s) => s.content.isNotEmpty)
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
      hasMore: items.isNotEmpty && page * 20 < total,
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
      hasMore: items.isNotEmpty && page * 40 < total,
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
      hasMore: items.isNotEmpty && page * 20 < total,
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
      hasMore: items.isNotEmpty && page * 80 < total,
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

  /// Primary single-shot reader call via `/comic_read` (returns images + scramble_id),
  /// with automatic fallback to `/chapter` + `/chapter_view_template`.
  Future<ChapterRead> getChapterRead(String photoId) async {
    final cleanId = JmConfig.tryParseJmId(photoId) ?? photoId.trim();
    try {
      final decoded = await _requestEncrypted(
        '/comic_read',
        query: {'id': cleanId},
      );
      final map = JsonParsers.asMap(decoded);
      final chapter = ChapterRead.fromComicReadJson(map);
      if (chapter.images.isNotEmpty) {
        return chapter;
      }
    } catch (_) {
      // Fall through to legacy two-step endpoint.
    }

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

    return ChapterRead(
      id: JsonParsers.asString(map['id'], fallback: cleanId),
      name: JsonParsers.stripHtml(JsonParsers.asString(map['name'])),
      images: images,
      scrambleId: scrambleId,
      seriesId: JsonParsers.asString(map['series_id'], fallback: '0'),
      series: series,
    );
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
      // Clear local session regardless of server response.
    } finally {
      httpClient.clearCookies();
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

    // JM repeats the last page when out-of-bounds; stop when count < 20 or loaded >= total.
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

  /// Toggles favorite status and optionally enforces expected intent with automatic rollback.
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
      // Roll back unintended state flip.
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

  /// Manages favorite folders: `type` in `add` | `edit` | `move` | `del`.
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

  /// Downloads image bytes with automatic CDN domain failover.
  Future<Uint8List> downloadImageBytes({
    required String relativePath,
    CancelToken? cancelToken,
  }) async {
    final normalizedPath =
        relativePath.startsWith('/') ? relativePath : '/$relativePath';
    final domains = domainManager.allImageDomains;
    Object? lastError;

    for (final host in domains) {
      final url = 'https://$host$normalizedPath';
      try {
        final resp = await httpClient.getBytes(
          url,
          headers: {
            'Accept': 'image/avif,image/webp,image/apng,image/*,*/*;q=0.8',
            'X-Requested-With': 'com.JMComic3.app',
            'Referer': 'https://${domainManager.activeApiDomain}',
            'Accept-Language': 'zh-CN,zh;q=0.9,en-US;q=0.8,en;q=0.7',
          },
          cancelToken: cancelToken,
        );
        if (resp.statusCode == 200 &&
            resp.data != null &&
            resp.data!.length > 64) {
          domainManager.setActiveImageDomain(host);
          return resp.data!;
        }
        lastError = JmApiException(
          '图片加载失败 (HTTP ${resp.statusCode})',
          statusCode: resp.statusCode,
          endpoint: normalizedPath,
        );
        domainManager.demoteImageDomain(host);
      } catch (e) {
        if (e is DioException && e.type == DioExceptionType.cancel) {
          rethrow;
        }
        lastError = e;
        domainManager.demoteImageDomain(host);
      }
    }

    throw lastError ??
        JmApiException('所有图床节点加载失败', endpoint: normalizedPath);
  }

  Future<dynamic> _requestEncrypted(
    String path, {
    bool isPost = false,
    Map<String, dynamic>? query,
    Map<String, dynamic>? formData,
  }) async {
    await ensureInitialized();
    final domains = domainManager.allApiDomains;
    Object? lastError;

    for (var i = 0; i < domains.length; i++) {
      final domain = domains[i];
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
              )
            : await httpClient.getText(
                'https://$domain$path',
                queryParameters: query,
                headers: headers,
              );

        if (resp.statusCode == 401) {
          throw const JmApiException(
            '请先登录 JM 账号后再使用此功能',
            statusCode: 401,
          );
        }

        final decoded = _unwrapEncryptedResponse(resp, ts, path);
        domainManager.setActiveApiDomain(domain);
        return decoded;
      } on JmApiException catch (e) {
        if (e.statusCode == 401) rethrow;
        lastError = e;
        domainManager.demoteApiDomain(domain);
      } catch (e) {
        lastError = e;
        domainManager.demoteApiDomain(domain);
      }
    }

    if (lastError is JmApiException) throw lastError;
    throw JmApiException(
      '请求失败：$lastError',
      endpoint: path,
    );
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
