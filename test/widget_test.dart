import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:litejm/app/app.dart';
import 'package:litejm/app/providers.dart';
import 'package:litejm/core/models/comic_models.dart';
import 'package:litejm/core/models/user_models.dart';
import 'package:litejm/core/network/domain_manager.dart';
import 'package:litejm/core/network/jm_api_client.dart';
import 'package:litejm/core/network/jm_http_client.dart';
import 'package:litejm/core/storage/cache_service.dart';
import 'package:litejm/core/storage/local_store.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _MemoryImageByteCache implements ImageByteCache {
  final Map<String, Uint8List> _map = {};

  @override
  bool get isPersistentDisk => false;

  @override
  Future<Uint8List?> read(String key) async => _map[key];

  @override
  Future<void> write(String key, Uint8List bytes) async {
    _map[key] = bytes;
  }

  @override
  Future<void> removeByPrefix(String prefix) async {
    _map.removeWhere((k, _) => k.startsWith(prefix));
  }

  @override
  Future<int> totalBytes() async =>
      _map.values.fold<int>(0, (sum, b) => sum + b.length);

  @override
  Future<void> clearAll() async => _map.clear();
}

class _FakeJmApiClient extends JmApiClient {
  _FakeJmApiClient(JmHttpClient http)
      : super(
          httpClient: http,
          domainManager: DomainManager(httpClient: http),
        );

  @override
  Future<void> ensureInitialized({bool forceRefresh = false}) async {}

  @override
  Future<List<PromoteSection>> getPromote({int page = 0}) async {
    return const [
      PromoteSection(
        id: '10',
        title: '编辑精选',
        slug: 'featured',
        type: 'promote',
        filterVal: '',
        content: [
          ComicSummary(
            id: '100001',
            name: '这是一个很长的测试漫画作品标题用来验证小屏截断与排版稳定性',
            author: '测试作者名称',
            categoryTitle: '同人',
          ),
        ],
      ),
    ];
  }

  @override
  Future<PagedComics> getCategoriesFilter({
    String category = '0',
    String orderBy = 'mv',
    String time = 'a',
    int page = 1,
  }) async {
    return const PagedComics(
      items: [
        ComicSummary(
          id: '100002',
          name: '排行榜示例作品',
          author: '作者B',
          categoryTitle: '单本',
        ),
      ],
      total: 1,
      page: 1,
    );
  }

  @override
  Future<CategoryOverview> getCategories() async {
    return const CategoryOverview(
      categories: [
        CategoryItem(id: '1', name: '同人', slug: 'doujin', totalAlbums: '100'),
      ],
      blocks: [
        CategoryBlock(title: '热门分类', tags: ['全彩', '单本', '短篇']),
      ],
    );
  }

  @override
  Future<List<String>> getHotTags() async => const ['全彩', '单本', '短篇'];

  @override
  Future<AlbumDetail> getAlbumDetail(
    String albumId, {
    bool allowRedirect = true,
  }) async {
    return const AlbumDetail(
      id: '100001',
      name: '超长详情测试标题用于验证 360px 窄屏下的完整按钮换行与零溢出',
      authors: ['测试作者A', '测试作者B'],
      description: '一段简洁的测试简介文本。',
      views: '12345',
      likes: '678',
      totalPhotos: 35,
      commentTotal: 2,
      tags: ['全彩', '单本', '中文'],
      works: ['原创'],
      actors: [],
      seriesId: '0',
      episodes: [
        AlbumEpisode(
          id: '100001',
          sort: '1',
          name: '第1话 这是一个非常非常长用于测试窄屏单行截断不溢出的章节标题文本内容',
        ),
        AlbumEpisode(id: '100002', sort: '2', name: '第2话'),
      ],
      relatedList: [
        ComicSummary(id: '200001', name: '相关推荐作品', author: '作者C'),
      ],
      pubDate: '2026-12-16',
      liked: false,
      isFavorite: false,
    );
  }

  @override
  Future<PagedComments> getComments({String? albumId, int page = 1}) async {
    return const PagedComments(
      items: [
        CommentItem(
          cid: '1',
          uid: '10',
          username: 'very_long_username_reader_for_360px_mobile_overflow_test',
          nickname: '超级长的昵称用来验证三百六十像素手机端评论头部绝不溢出',
          content: '测试评论内容',
          addTime: '2026-12-20',
          likes: 3,
          isSpoiler: false,
          replies: [],
        ),
      ],
      total: 1,
      page: 1,
    );
  }

  @override
  Future<UserProfile> login({
    required String username,
    required String password,
  }) async {
    return UserProfile(
      uid: '998877',
      username: username,
      email: 'test@example.com',
      levelName: '资深漫迷',
      level: 12,
      coin: 99999,
      exp: 123456,
      nextLevelExp: 200000,
      expPercent: 60,
      albumFavorites: 128,
      albumFavoritesMax: 500,
      sessionCookieAvs: 'fake_avs_token',
    );
  }

  @override
  Future<FavoritePageResult> getFavorites({
    int page = 1,
    String folderId = '0',
    String orderBy = 'mr',
  }) async {
    return const FavoritePageResult(
      items: [
        ComicSummary(
          id: '300001',
          name: '云端收藏同步验证作品',
          author: '作者D',
          categoryTitle: '单本',
        ),
      ],
      folders: [FavoriteFolder(id: '5', name: '精选收藏夹')],
      total: 1,
      count: 1,
      page: 1,
      hasMore: false,
    );
  }

  @override
  Future<ChapterRead> getChapterRead(String photoId) async {
    return ChapterRead(
      id: photoId,
      name: '第1话',
      images: const ['00001.webp', '00002.webp'],
      scrambleId: 220980,
      seriesId: '100001',
      series: const [
        AlbumEpisode(id: '100001', sort: '1', name: '第1话'),
        AlbumEpisode(id: '100002', sort: '2', name: '第2话'),
      ],
    );
  }

  static final Uint8List _tinyPng = base64Decode(
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==',
  );

  @override
  Future<Uint8List> downloadImageBytes({
    required String relativePath,
    CancelToken? cancelToken,
  }) async {
    return _tinyPng;
  }
}

void main() {
  test('Zero-Emoji guardrail: no emoji characters anywhere in lib/', () {
    final emojiRegex = RegExp(
      r'[\u{1F300}-\u{1FAFF}\u{2600}-\u{27BF}\u{FE0F}]',
      unicode: true,
    );
    final libDir = Directory('lib');
    expect(libDir.existsSync(), isTrue);

    final offenders = <String>[];
    for (final entity in libDir.listSync(recursive: true)) {
      if (entity is File && entity.path.endsWith('.dart')) {
        final content = entity.readAsStringSync();
        final match = emojiRegex.firstMatch(content);
        if (match != null) {
          offenders.add('${entity.path}: found ${match.group(0)}');
        }
      }
    }
    expect(offenders, isEmpty, reason: 'UI must contain zero emojis');
  });

  testWidgets('Wide viewport (1280x800): navigation and Light theme switch', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final store = await LocalStore.create();
    final fakeApi = _FakeJmApiClient(JmHttpClient());

    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          localStoreProvider.overrideWithValue(store),
          jmApiClientProvider.overrideWithValue(fakeApi),
          imageByteCacheProvider.overrideWithValue(_MemoryImageByteCache()),
        ],
        child: const LiteJmApp(),
      ),
    );
    await tester.pump(const Duration(milliseconds: 200));

    expect(find.text('LiteJM'), findsOneWidget);
    expect(find.text('编辑精选'), findsOneWidget);

    await tester.tap(find.byTooltip('设置与线路'));
    await tester.pump(const Duration(milliseconds: 250));
    expect(find.text('设置与网络线路'), findsOneWidget);

    await tester.tap(find.text('浅色'));
    await tester.pumpAndSettle();
    final settingsCtx = tester.element(find.text('设置与网络线路'));
    expect(Theme.of(settingsCtx).brightness, Brightness.light);
    expect(
      Theme.of(settingsCtx).scaffoldBackgroundColor,
      const Color(0xFFF6F5F0),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'Narrow mobile viewport (360x780, 1.15x text): all screens + Detail + Reader dispose zero overflow/crash',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final store = await LocalStore.create();
      final fakeApi = _FakeJmApiClient(JmHttpClient());

      tester.view.physicalSize = const Size(360, 780);
      tester.view.devicePixelRatio = 1.0;
      tester.platformDispatcher.textScaleFactorTestValue = 1.15;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            localStoreProvider.overrideWithValue(store),
            jmApiClientProvider.overrideWithValue(fakeApi),
            imageByteCacheProvider.overrideWithValue(_MemoryImageByteCache()),
          ],
          child: const LiteJmApp(),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      // 1. Discover mobile compact AppBar + bottom NavigationBar
      expect(find.text('LiteJM'), findsOneWidget);
      expect(find.text('发现'), findsOneWidget);
      expect(find.text('分类'), findsOneWidget);
      expect(find.text('书架'), findsOneWidget);
      expect(find.text('我的'), findsOneWidget);

      // 2. Open Settings on 360px phone -> verify stacked SegmentedButton & Slider cause ZERO overflow
      await tester.tap(find.byTooltip('线路测速与设置'));
      await tester.pumpAndSettle();
      expect(find.text('设置与网络线路'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pageBack();
      await tester.pumpAndSettle();

      // 3. Switch across Category, Shelf, Account tabs on 360px phone
      await tester.tap(find.text('分类'));
      await tester.pumpAndSettle();
      expect(find.text('排行筛选'), findsOneWidget);
      expect(tester.takeException(), isNull);

      await tester.tap(find.text('书架'));
      await tester.pumpAndSettle();
      expect(find.text('阅读历史'), findsOneWidget);
      await tester.tap(find.text('云端收藏'));
      await tester.pumpAndSettle();
      expect(find.text('未登录 JM 账号'), findsOneWidget);
      expect(tester.takeException(), isNull);

      // Login on Account tab -> verify Profile card + Cloud Favorites auto-load!
      await tester.tap(find.text('我的'));
      await tester.pumpAndSettle();
      expect(find.text('登录 JM 账号（可选）'), findsOneWidget);
      await tester.enterText(
        find.byType(TextField).first,
        'long_mobile_test_username_123456',
      );
      await tester.enterText(find.byType(TextField).last, 'secret123');
      await tester.tap(find.widgetWithText(FilledButton, '登录'));
      await tester.pumpAndSettle();
      expect(find.text('退出登录'), findsOneWidget);
      expect(tester.takeException(), isNull);

      await tester.tap(find.text('书架'));
      await tester.pumpAndSettle();
      expect(find.text('云端收藏同步验证作品'), findsOneWidget);
      expect(tester.takeException(), isNull);

      // 4. Go back to Discover -> open Search
      await tester.tap(find.text('发现'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('搜索'));
      await tester.pumpAndSettle();
      expect(find.text('热门搜索'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pageBack();
      await tester.pumpAndSettle();

      // 5. Open Detail page on 360px phone -> verify full-width action buttons & long episode/comment zero overflow
      await tester.tap(find.textContaining('这是一个很长的测试漫画'));
      await tester.pumpAndSettle();
      expect(find.text('开始阅读'), findsOneWidget);
      expect(find.text('章节列表'), findsOneWidget);
      expect(tester.takeException(), isNull);

      // 6. Open Reader -> toggle single-page mode -> pop back -> verify dispose() causes ZERO Riverpod errors!
      await tester.tap(find.text('开始阅读'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.text('条漫模式'), findsOneWidget);
      expect(find.text('目录 (2)'), findsOneWidget);
      expect(tester.takeException(), isNull);

      await tester.tap(find.text('条漫模式'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      expect(find.text('单页翻页'), findsOneWidget);
      expect(tester.takeException(), isNull);

      await tester.tap(find.byIcon(Icons.arrow_back_rounded));
      await tester.pumpAndSettle();
      expect(find.text('章节列表'), findsOneWidget);
      expect(find.textContaining('继续阅读'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Landscape mobile viewport (780x360, 1.1x text): scrollable NavigationRail & all tabs zero overflow',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final store = await LocalStore.create();
      final fakeApi = _FakeJmApiClient(JmHttpClient());

      tester.view.physicalSize = const Size(780, 360);
      tester.view.devicePixelRatio = 1.0;
      tester.platformDispatcher.textScaleFactorTestValue = 1.1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            localStoreProvider.overrideWithValue(store),
            jmApiClientProvider.overrideWithValue(fakeApi),
            imageByteCacheProvider.overrideWithValue(_MemoryImageByteCache()),
          ],
          child: const LiteJmApp(),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(NavigationRail), findsOneWidget);
      expect(tester.takeException(), isNull);

      await tester.tap(find.text('书架'));
      await tester.pumpAndSettle();
      expect(find.text('暂无本地阅读记录'), findsOneWidget);
      expect(tester.takeException(), isNull);

      await tester.tap(find.text('我的'));
      await tester.pumpAndSettle();
      expect(find.text('登录 JM 账号（可选）'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}
