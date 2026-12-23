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
import 'package:litejm/core/network/cloudflare_ip_optimizer_core.dart';
import 'package:litejm/core/network/domain_manager.dart';
import 'package:litejm/core/network/image_scheduler.dart';
import 'package:litejm/core/network/jm_api_client.dart';
import 'package:litejm/core/network/jm_http_client.dart';
import 'package:litejm/core/network/network_monitor.dart';
import 'package:litejm/core/storage/cache_service.dart';
import 'package:litejm/core/storage/local_store.dart';
import 'package:litejm/core/update/app_version.dart';
import 'package:litejm/core/update/update_installer.dart';
import 'package:litejm/core/update/update_models.dart';
import 'package:litejm/core/update/update_service.dart';
import 'package:litejm/core/utils/external_link.dart';
import 'package:litejm/core/widgets/hot_asset_image.dart';
import 'package:litejm/features/account/account_page.dart';
import 'package:litejm/features/detail/detail_page.dart';
import 'package:litejm/features/reader/reader_page.dart';
import 'package:litejm/features/settings/settings_page.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _StubUpdateService extends UpdateService {
  _StubUpdateService({this.manifest});

  UpdateManifest? manifest;
  int fetchCalls = 0;

  @override
  Future<ManifestFetchResult> fetchManifest() async {
    fetchCalls++;
    return ManifestFetchResult(
      manifest: manifest ??
          const UpdateManifest(
            schemaVersion: 1,
            latestVersion: '1.0.0',
            buildNumber: 1,
          ),
      sourceHost: 'litejm.liteserver0721.top',
    );
  }

  @override
  Future<String> downloadAndVerifyPackage({
    required UpdateDownloadAsset asset,
    required String savePath,
    required PlatformUpdateInstaller installer,
    required void Function(int received, int total) onProgress,
    CancelToken? cancelToken,
  }) async {
    onProgress(1024, 1024);
    return savePath;
  }

  @override
  Future<Uint8List?> fetchVerifiedHotAsset(HotAssetEntry entry) async => null;
}

class _StubUpdateInstaller implements PlatformUpdateInstaller {
  int installCalls = 0;

  @override
  bool get supportsInAppInstall => true;

  @override
  Future<List<String>> preferredDownloadKeys() async =>
      const ['android_universal'];

  @override
  Future<String> prepareUpdateFilePath(String fileName) async => fileName;

  @override
  Future<void> deleteFileIfExists(String path) async {}

  @override
  Future<InstallOutcome> installPackage({
    required String filePath,
    required String assetKey,
  }) async {
    installCalls++;
    return const InstallOutcome(
      type: InstallOutcomeType.launched,
      message: '已调起系统安装程序',
    );
  }

  @override
  Future<Uint8List?> readHotAsset(String key) async => null;

  @override
  Future<void> writeHotAsset(String key, Uint8List bytes) async {}

  @override
  Future<void> exitForRestart() async {}
}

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

  final List<String> categoryFilterCalls = [];
  final List<String> promoteListCalls = [];
  bool failLikeAndComment = false;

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
      PromoteSection(
        id: '999',
        title: '韓漫更新',
        slug: 'hanman',
        type: 'category_id',
        filterVal: '',
        content: [
          ComicSummary(
            id: '100009',
            name: '韩漫专区示例漫画',
            author: '韩漫作者',
            categoryTitle: '韩漫',
          ),
        ],
      ),
    ];
  }

  @override
  Future<PagedComics> getPromoteList({required String id, int page = 1}) async {
    promoteListCalls.add('$id:$page');
    return const PagedComics(
      items: [
        ComicSummary(id: '100010', name: '专题列表作品', author: '作者P'),
      ],
      total: 1,
      page: 1,
    );
  }

  @override
  Future<PagedComics> getCategoriesFilter({
    String category = '0',
    String orderBy = 'mv',
    String time = 'a',
    int page = 1,
  }) async {
    categoryFilterCalls.add('$category:$orderBy:$time:$page');
    if (category == 'meiman' && time == 'w') {
      return const PagedComics(items: [], total: 0, page: 1);
    }
    return PagedComics(
      items: [
        ComicSummary(
          id: '100002',
          name: '分类_${category}_${time}_作品',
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
        CategoryItem(id: '', name: '最新A漫', slug: '', totalAlbums: '0'),
        CategoryItem(id: '1', name: '同人', slug: 'doujin', totalAlbums: '100'),
        CategoryItem(id: '2', name: '韓漫', slug: 'hanman', totalAlbums: '2324'),
        CategoryItem(
          id: '3',
          name: 'Cosplay',
          slug: 'another_cosplay',
          totalAlbums: '0',
          type: 'search',
        ),
      ],
      blocks: [
        CategoryBlock(title: '热门分类', tags: ['全彩', '单本', '短篇']),
      ],
    );
  }

  @override
  Future<ApiActionResult> likeAlbum(String albumId) async {
    if (failLikeAndComment) {
      return const ApiActionResult(ok: false, message: '操作频繁，请稍后重试');
    }
    return const ApiActionResult(ok: true, message: '点赞成功');
  }

  @override
  Future<ApiActionResult> postComment({
    required String albumId,
    required String comment,
    String? parentCommentId,
  }) async {
    if (failLikeAndComment) {
      return const ApiActionResult(ok: false, message: '评论太短或发送过快');
    }
    return const ApiActionResult(ok: true, message: '评论已提交');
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
  Future<ChapterRead> getChapterRead(
    String photoId, {
    bool forceRefresh = false,
  }) async {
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
    ImageLoadPriority priority = ImageLoadPriority.normal,
  }) async {
    return _tinyPng;
  }

  @override
  Future<ConnectivityTestResult> testConnectivity() async {
    return const ConnectivityTestResult(
      ok: true,
      latencyMs: 128,
      host: 'www.cdnutc.club',
    );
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

  test('openExternalUrl rejects non-http/https schemes and invalid URLs', () async {
    expect(await openExternalUrl(''), isFalse);
    expect(await openExternalUrl('javascript:alert(1)'), isFalse);
    expect(await openExternalUrl('file:///etc/passwd'), isFalse);
    expect(await openExternalUrl('not a url'), isFalse);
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
          updateServiceProvider.overrideWithValue(_StubUpdateService()),
          updateInstallerProvider.overrideWithValue(_StubUpdateInstaller()),
        ],
        child: const LiteJmApp(),
      ),
    );
    await tester.pump(const Duration(milliseconds: 200));

    expect(find.text('LiteJM'), findsOneWidget);
    expect(find.text('编辑精选'), findsOneWidget);

    await tester.tap(find.byTooltip('设置').first);
    await tester.pump(const Duration(milliseconds: 250));
    expect(find.text('设置'), findsWidgets);

    await tester.tap(find.text('浅色'));
    await tester.pumpAndSettle();
    final settingsCtx = tester.element(find.text('主题'));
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
      final openedUrls = <String>[];

      tester.view.physicalSize = const Size(360, 780);
      tester.view.devicePixelRatio = 1.0;
      tester.platformDispatcher.textScaleFactorTestValue = 1.15;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

      final fakeCfOpt = CloudflareIpOptimizerCore(
        seedIps: const ['104.18.4.250', '141.101.120.15'],
        probeFn: (ip, host, path) async => CfIpProbeResult(
          ip: ip,
          ok: true,
          latencyMs: ip == '104.18.4.250' ? 82 : 135,
          statusCode: 200,
        ),
      );
      final fakeNetMonitor = NetworkMonitor(
        snapshotProvider: () async => const NetworkSnapshot(
          kind: NetworkKind.wifi,
          fingerprint: 'wifi|wlan0:192.168.1',
        ),
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            localStoreProvider.overrideWithValue(store),
            jmApiClientProvider.overrideWithValue(fakeApi),
            cloudflareOptimizerProvider.overrideWithValue(fakeCfOpt),
            networkMonitorProvider.overrideWithValue(fakeNetMonitor),
            imageByteCacheProvider.overrideWithValue(_MemoryImageByteCache()),
            updateServiceProvider.overrideWithValue(_StubUpdateService()),
            updateInstallerProvider.overrideWithValue(_StubUpdateInstaller()),
            externalLinkOpenerProvider.overrideWithValue((url) async {
              openedUrls.add(url);
              return true;
            }),
          ],
          child: const LiteJmApp(),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      expect(find.text('LiteJM'), findsOneWidget);
      expect(find.text('发现'), findsOneWidget);
      expect(find.text('分类'), findsOneWidget);
      expect(find.text('书架'), findsOneWidget);
      expect(find.text('我的'), findsOneWidget);

      await tester.tap(find.byTooltip('设置'));
      await tester.pumpAndSettle();
      expect(find.text('主题'), findsOneWidget);
      final settingsScroll = find
          .descendant(
            of: find.byType(SettingsPage),
            matching: find.byType(Scrollable),
          )
          .first;
      await tester.scrollUntilVisible(
        find.text('测试连接'),
        220,
        scrollable: settingsScroll,
      );
      expect(find.text('网络加速'), findsOneWidget);
      expect(find.text('Cloudflare 优选直连'), findsOneWidget);
      expect(find.text('重新优选'), findsOneWidget);
      expect(find.text('当前网络：Wi-Fi / 有线'), findsOneWidget);
      await tester.ensureVisible(find.text('重新优选'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('重新优选'));
      await tester.pumpAndSettle();
      expect(find.text('104.18.4.250 · 82 ms（2 可用）'), findsOneWidget);
      expect(find.text('优选完成：104.18.4.250 · 82 ms（2 可用）'), findsOneWidget);
      await tester.ensureVisible(find.text('Cloudflare 优选直连'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Cloudflare 优选直连'));
      await tester.pumpAndSettle();
      expect(store.loadSettings().cfOptimizeEnabled, isFalse);
      await tester.tap(find.text('Cloudflare 优选直连'));
      await tester.pumpAndSettle();
      expect(store.loadSettings().cfOptimizeEnabled, isTrue);
      expect(find.text('阿里 DNS'), findsOneWidget);
      expect(find.text('测试连接'), findsOneWidget);
      await tester.ensureVisible(find.text('腾讯 DNS'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('腾讯 DNS'));
      await tester.pumpAndSettle();
      expect(store.loadSettings().dohProvider, 'dnsPod');
      await tester.scrollUntilVisible(
        find.text('自定义图床反代（留空直连）'),
        220,
        scrollable: settingsScroll,
      );
      expect(find.text('自定义图床反代（留空直连）'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pageBack();
      await tester.pumpAndSettle();

      await tester.tap(find.text('分类'));
      await tester.pumpAndSettle();
      expect(find.text('排行筛选'), findsOneWidget);
      expect(tester.takeException(), isNull);

      await tester.tap(find.text('书架'));
      await tester.pumpAndSettle();
      expect(find.text('阅读历史'), findsOneWidget);
      await tester.tap(find.text('云端收藏'));
      await tester.pumpAndSettle();
      expect(find.text('未登录'), findsOneWidget);
      expect(tester.takeException(), isNull);

      await tester.tap(find.text('我的'));
      await tester.pumpAndSettle();
      expect(find.widgetWithText(FilledButton, '登录'), findsOneWidget);
      await tester.enterText(
        find.byType(TextField).first,
        'long_mobile_test_username_123456',
      );
      await tester.enterText(find.byType(TextField).last, 'secret123');
      await tester.tap(find.widgetWithText(FilledButton, '登录'));
      await tester.pumpAndSettle();
      expect(find.text('退出登录'), findsOneWidget);
      final portraitAccountScroll = find
          .descendant(
            of: find.byType(AccountPage),
            matching: find.byType(Scrollable),
          )
          .first;
      await tester.scrollUntilVisible(
        find.text('加入群聊'),
        160,
        scrollable: portraitAccountScroll,
      );
      await tester.tap(find.text('加入群聊'));
      await tester.pumpAndSettle();
      expect(find.byType(Dialog), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(Dialog),
          matching: find.byType(HotAssetImage),
        ),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
      await tester.tap(find.byTooltip('关闭'));
      await tester.pumpAndSettle();
      expect(find.byType(Dialog), findsNothing);
      expect(tester.takeException(), isNull);

      await tester.scrollUntilVisible(
        find.text('开源地址'),
        160,
        scrollable: portraitAccountScroll,
      );
      await tester.ensureVisible(find.text('开源地址'));
      await tester.pumpAndSettle();
      expect(find.text(AppVersionInfo.repoDisplayHost), findsOneWidget);
      await tester.tap(find.text('开源地址'));
      await tester.pumpAndSettle();
      expect(openedUrls, [AppVersionInfo.repoUrl]);
      await tester.tap(find.byTooltip('复制开源地址'));
      await tester.pumpAndSettle();
      expect(find.text('已复制开源地址'), findsOneWidget);
      expect(tester.takeException(), isNull);

      await tester.tap(find.text('书架'));
      await tester.pumpAndSettle();
      expect(find.text('云端收藏同步验证作品'), findsOneWidget);
      expect(tester.takeException(), isNull);

      await tester.tap(find.text('发现'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('搜索'));
      await tester.pumpAndSettle();
      expect(find.text('热门搜索'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pageBack();
      await tester.pumpAndSettle();

      await tester.tap(find.textContaining('这是一个很长的测试漫画'));
      await tester.pumpAndSettle();
      expect(find.text('开始阅读'), findsOneWidget);
      expect(find.text('章节'), findsOneWidget);
      expect(tester.takeException(), isNull);

      await tester.tap(find.text('开始阅读'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.text('条漫'), findsOneWidget);
      expect(find.text('目录 (2)'), findsOneWidget);
      expect(tester.takeException(), isNull);

      await tester.tap(find.text('条漫'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      expect(find.text('单页'), findsOneWidget);
      expect(tester.takeException(), isNull);

      await tester.tap(find.byIcon(Icons.arrow_back_rounded));
      await tester.pumpAndSettle();
      expect(find.text('章节'), findsOneWidget);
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
            updateServiceProvider.overrideWithValue(_StubUpdateService()),
            updateInstallerProvider.overrideWithValue(_StubUpdateInstaller()),
          ],
          child: const LiteJmApp(),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(NavigationRail), findsOneWidget);
      expect(tester.takeException(), isNull);

      await tester.tap(find.text('书架'));
      await tester.pumpAndSettle();
      expect(find.text('暂无阅读记录'), findsOneWidget);
      expect(tester.takeException(), isNull);

      await tester.tap(find.text('我的'));
      await tester.pumpAndSettle();
      expect(find.widgetWithText(FilledButton, '登录'), findsOneWidget);
      final accountScroll = find
          .descendant(
            of: find.byType(AccountPage),
            matching: find.byType(Scrollable),
          )
          .first;
      await tester.scrollUntilVisible(
        find.text('加入群聊'),
        160,
        scrollable: accountScroll,
      );
      await tester.ensureVisible(find.text('加入群聊'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('加入群聊'));
      await tester.pumpAndSettle();
      expect(find.byType(Dialog), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.tap(find.byTooltip('关闭'));
      await tester.pumpAndSettle();
      expect(find.byType(Dialog), findsNothing);

      await tester.scrollUntilVisible(
        find.text('自动检查更新'),
        160,
        scrollable: accountScroll,
      );
      expect(find.text('更新'), findsOneWidget);
      expect(find.text('自动检查更新'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Startup auto-update popup & Account update card on 360px mobile',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final store = await LocalStore.create();
      final fakeApi = _FakeJmApiClient(JmHttpClient());
      final stubService = _StubUpdateService(
        manifest: const UpdateManifest(
          schemaVersion: 1,
          latestVersion: '9.9.0',
          buildNumber: 99,
          title: 'LiteJM v9.9.0',
          changelog: [
            '新增热更新与远程资源同步',
            '优化手机端阅读与缓存稳定性',
          ],
          downloads: {
            'android_universal': UpdateDownloadAsset(
              url: 'https://litejm.liteserver0721.top/releases/v9.9.0/app.apk',
              sha256: '',
              size: 20 * 1024 * 1024,
            ),
          },
        ),
      );
      final stubInstaller = _StubUpdateInstaller();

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
            updateServiceProvider.overrideWithValue(stubService),
            updateInstallerProvider.overrideWithValue(stubInstaller),
          ],
          child: const LiteJmApp(),
        ),
      );
      await tester.pumpAndSettle();

      // Startup auto-check triggers open-source update popup automatically.
      expect(stubService.fetchCalls, 1);
      expect(find.text('LiteJM v9.9.0'), findsOneWidget);
      expect(
        find.text('v${AppVersionInfo.currentVersion} → v9.9.0'),
        findsOneWidget,
      );
      expect(find.text('新增热更新与远程资源同步'), findsOneWidget);
      expect(tester.takeException(), isNull);

      // Clicking 立即更新 downloads and invokes platform installer cleanly.
      await tester.tap(find.text('立即更新'));
      await tester.pumpAndSettle();
      expect(stubInstaller.installCalls, 1);
      expect(tester.takeException(), isNull);

      // Dismiss dialog and verify Account -> 更新 card + auto-check toggle.
      await tester.tap(find.text('稍后'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('我的'));
      await tester.pumpAndSettle();
      final accountScroll = find
          .descendant(
            of: find.byType(AccountPage),
            matching: find.byType(Scrollable),
          )
          .first;
      await tester.scrollUntilVisible(
        find.text('自动检查更新'),
        200,
        scrollable: accountScroll,
      );
      expect(find.text('发现新版本 v9.9.0'), findsOneWidget);
      expect(find.text('立即更新'), findsOneWidget);

      await tester.tap(find.text('自动检查更新'));
      await tester.pumpAndSettle();
      expect(store.loadSettings().autoCheckUpdate, isFalse);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Disabled auto-check skips startup fetch; manual check in Account works',
    (tester) async {
      SharedPreferences.setMockInitialValues({
        'litejm_settings_v1': jsonEncode({'autoCheckUpdate': false}),
      });
      final store = await LocalStore.create();
      final fakeApi = _FakeJmApiClient(JmHttpClient());
      final stubService = _StubUpdateService();
      final stubInstaller = _StubUpdateInstaller();

      tester.view.physicalSize = const Size(360, 780);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            localStoreProvider.overrideWithValue(store),
            jmApiClientProvider.overrideWithValue(fakeApi),
            imageByteCacheProvider.overrideWithValue(_MemoryImageByteCache()),
            updateServiceProvider.overrideWithValue(stubService),
            updateInstallerProvider.overrideWithValue(stubInstaller),
          ],
          child: const LiteJmApp(),
        ),
      );
      await tester.pumpAndSettle();
      expect(stubService.fetchCalls, 0);

      await tester.tap(find.text('我的'));
      await tester.pumpAndSettle();
      final accountScroll = find
          .descendant(
            of: find.byType(AccountPage),
            matching: find.byType(Scrollable),
          )
          .first;
      await tester.scrollUntilVisible(
        find.text('检查更新'),
        200,
        scrollable: accountScroll,
      );
      await tester.ensureVisible(find.text('检查更新'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('检查更新'));
      await tester.pumpAndSettle();

      expect(stubService.fetchCalls, 1);
      expect(find.text('已是最新版本'), findsWidgets);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'v1.2.2 regression: stale library/novels snapshot hidden, category promote_list routes to filter, Category empty recovery & Reader Webtoon resume',
    (tester) async {
      SharedPreferences.setMockInitialValues({
        'litejm_snap_v1_promote_p0': jsonEncode({
          'savedAtMs': DateTime.now().millisecondsSinceEpoch,
          'payload': [
            {
              'id': '1001',
              'title': '禁漫書庫',
              'slug': 'creator',
              'type': 'library',
              'filter_val': '',
              'content': [
                {'id': '3500925', 'name': '书库条目'},
              ],
            },
            {
              'id': '1002',
              'title': '禁漫小說',
              'slug': 'novels',
              'type': 'novels',
              'filter_val': '',
              'content': [
                {'id': '17', 'name': '轻小说条目'},
              ],
            },
          ],
        }),
      });
      final store = await LocalStore.create();
      final fakeApi = _FakeJmApiClient(JmHttpClient());

      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            localStoreProvider.overrideWithValue(store),
            jmApiClientProvider.overrideWithValue(fakeApi),
            imageByteCacheProvider.overrideWithValue(_MemoryImageByteCache()),
            updateServiceProvider.overrideWithValue(_StubUpdateService()),
            updateInstallerProvider.overrideWithValue(_StubUpdateInstaller()),
          ],
          child: const LiteJmApp(),
        ),
      );
      await tester.pumpAndSettle();

      // 1. Stale library & novels sections must NEVER render!
      expect(find.text('禁漫書庫'), findsNothing);
      expect(find.text('禁漫小說'), findsNothing);
      expect(find.text('韓漫更新'), findsOneWidget);

      // 2. Tapping 查看全部 on category_id section (韓漫更新) uses getCategoriesFilter(hanman), NOT getPromoteList!
      await tester.tap(find.text('查看全部').at(1));
      await tester.pumpAndSettle();
      expect(fakeApi.promoteListCalls, isEmpty);
      expect(fakeApi.categoryFilterCalls, contains('hanman:mr:a:1'));
      expect(find.text('分类_hanman_a_作品'), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();

      // 3. Category -> 排行筛选: meiman + 本周 shows EmptyStateView with 查看全部时间 recovery!
      await tester.tap(find.text('分类'));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.text('美漫/英文'),
        120,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.tap(find.text('美漫/英文'));
      await tester.pumpAndSettle();
      expect(find.text('当前筛选暂无内容'), findsOneWidget);
      expect(find.text('查看全部时间'), findsOneWidget);
      await tester.tap(find.text('查看全部时间'));
      await tester.pumpAndSettle();
      expect(find.text('分类_meiman_a_作品'), findsOneWidget);

      // 4. Category -> 标签索引: hides (0) and tapping 韓漫 switches to 排行筛选 with hanman!
      await tester.tap(find.text('标签索引'));
      await tester.pumpAndSettle();
      expect(find.text('最新A漫 (0)'), findsNothing);
      expect(find.text('最新A漫'), findsOneWidget);
      expect(find.text('Cosplay (0)'), findsNothing);
      expect(find.text('Cosplay'), findsOneWidget);
      await tester.tap(find.text('韓漫 (2324)'));
      await tester.pumpAndSettle();
      expect(fakeApi.categoryFilterCalls, contains('hanman:mv:a:1'));
      expect(find.text('分类_hanman_a_作品'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'v1.2.2 regression: ReaderPage Webtoon resume, mode switch & offline TOC; DetailPage failed like/comment',
    (tester) async {
      SharedPreferences.setMockInitialValues({
        'litejm_cached_chapters_v1': jsonEncode([
          {
            'albumId': '500001',
            'albumTitle': '离线漫画',
            'chapterId': '500001',
            'chapterName': '第1话',
            'scrambleId': 220980,
            'images': [
              '00001.webp',
              '00002.webp',
              '00003.webp',
              '00004.webp',
              '00005.webp',
            ],
            'cachedCount': 5,
            'totalBytes': 5120,
            'savedAtMs': 1000,
          },
          {
            'albumId': '500001',
            'albumTitle': '离线漫画',
            'chapterId': '500002',
            'chapterName': '第2话',
            'scrambleId': 220980,
            'images': ['00001.webp', '00002.webp'],
            'cachedCount': 2,
            'totalBytes': 2048,
            'savedAtMs': 2000,
          },
        ]),
      });
      final store = await LocalStore.create();
      final fakeApi = _FakeJmApiClient(JmHttpClient())..failLikeAndComment = true;

      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      // 1. Offline ReaderPage in default Webtoon mode with initialPage = 3 (page 4 of 5)
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            localStoreProvider.overrideWithValue(store),
            jmApiClientProvider.overrideWithValue(fakeApi),
            imageByteCacheProvider.overrideWithValue(_MemoryImageByteCache()),
            updateServiceProvider.overrideWithValue(_StubUpdateService()),
            updateInstallerProvider.overrideWithValue(_StubUpdateInstaller()),
          ],
          child: const MaterialApp(
            home: ReaderPage(
              chapterId: '500001',
              albumId: '500001',
              albumTitle: '离线漫画',
              author: '离线作者',
              chapterName: '第1话',
              initialPage: 3,
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      await tester.pump(const Duration(milliseconds: 200));

      // Resumed page stays at 4 / 5 (not wiped back to 1 / 5) and offline TOC shows 2 chapters!
      expect(find.text('4 / 5 · 离线'), findsOneWidget);
      expect(find.text('目录 (2)'), findsOneWidget);

      // Switch 条漫 -> 单页 -> 条漫 preserves page 4 / 5 cleanly
      await tester.tap(find.text('条漫'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.text('单页'), findsOneWidget);
      expect(find.text('4 / 5 · 离线'), findsOneWidget);

      await tester.tap(find.text('单页'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.text('条漫'), findsOneWidget);
      expect(find.text('4 / 5 · 离线'), findsOneWidget);
      expect(tester.takeException(), isNull);

      // 2. DetailPage: failed like does NOT flip to 已赞, failed comment keeps user text
      await store.saveUserProfile(
        const UserProfile(
          uid: '1',
          username: 'tester',
          email: 't@e.com',
          levelName: 'Lv1',
          level: 1,
          coin: 0,
          exp: 0,
          nextLevelExp: 100,
          expPercent: 0,
          albumFavorites: 0,
          albumFavoritesMax: 100,
          sessionCookieAvs: 'tok',
        ),
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            localStoreProvider.overrideWithValue(store),
            jmApiClientProvider.overrideWithValue(fakeApi),
            imageByteCacheProvider.overrideWithValue(_MemoryImageByteCache()),
            updateServiceProvider.overrideWithValue(_StubUpdateService()),
            updateInstallerProvider.overrideWithValue(_StubUpdateInstaller()),
          ],
          child: const MaterialApp(
            home: DetailPage(albumId: '100001'),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('点赞'));
      await tester.pumpAndSettle();
      expect(find.text('点赞'), findsOneWidget);
      expect(find.text('已赞'), findsNothing);

      final detailScroll = find
          .descendant(
            of: find.byType(DetailPage),
            matching: find.byType(Scrollable),
          )
          .first;
      await tester.scrollUntilVisible(
        find.text('发送'),
        200,
        scrollable: detailScroll,
      );
      await tester.enterText(find.byType(TextField), '保留草稿测试评论');
      await tester.tap(find.text('发送'));
      await tester.pumpAndSettle();
      expect(find.text('保留草稿测试评论'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}
