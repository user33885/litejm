import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:litejm/app/app.dart';
import 'package:litejm/app/providers.dart';
import 'package:litejm/core/models/comic_models.dart';
import 'package:litejm/core/network/domain_manager.dart';
import 'package:litejm/core/network/jm_api_client.dart';
import 'package:litejm/core/network/jm_http_client.dart';
import 'package:litejm/core/storage/local_store.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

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
            name: '示例作品标题',
            author: '测试作者',
            categoryTitle: '同人',
          ),
        ],
      ),
    ];
  }

  @override
  Future<List<String>> getHotTags() async => const ['全彩', '单本', '短篇'];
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

  testWidgets('LiteJmApp boots cleanly on wide viewport and navigates tabs', (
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
        ],
        child: const LiteJmApp(),
      ),
    );
    await tester.pump(const Duration(milliseconds: 200));

    expect(find.text('LiteJM'), findsOneWidget);
    expect(find.text('编辑精选'), findsOneWidget);
    expect(find.text('示例作品标题'), findsOneWidget);

    await tester.tap(find.byTooltip('设置与线路'));
    await tester.pump(const Duration(milliseconds: 250));
    expect(find.text('设置与网络线路'), findsOneWidget);
    expect(find.text('API 线路与防失联'), findsOneWidget);

    // Verify Light theme actually takes effect on the rendered Scaffold
    await tester.tap(find.text('浅色'));
    await tester.pumpAndSettle();
    final settingsCtx = tester.element(find.text('设置与网络线路'));
    expect(Theme.of(settingsCtx).brightness, Brightness.light);
    expect(Theme.of(settingsCtx).scaffoldBackgroundColor, const Color(0xFFF6F5F0));
  });

  testWidgets('LiteJmApp boots cleanly on mobile viewport without overflow', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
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
        ],
        child: const LiteJmApp(),
      ),
    );
    await tester.pump(const Duration(milliseconds: 200));

    expect(find.text('发现'), findsWidgets);
    expect(find.text('分类'), findsOneWidget);
    expect(find.text('书架'), findsOneWidget);
    expect(find.text('我的'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
