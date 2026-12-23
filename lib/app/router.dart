import 'package:material_ui/material_ui.dart';
import 'package:go_router/go_router.dart';

import '../core/widgets/adaptive_scaffold.dart';
import '../features/account/account_page.dart';
import '../features/category/category_page.dart';
import '../features/detail/detail_page.dart';
import '../features/discover/discover_page.dart';
import '../features/discover/promote_list_page.dart';
import '../features/reader/reader_page.dart';
import '../features/search/search_page.dart';
import '../features/settings/settings_page.dart';
import '../features/shelf/shelf_page.dart';

final _rootNavigatorKey = GlobalKey<NavigatorState>();

GoRouter createAppRouter() {
  return GoRouter(
    navigatorKey: _rootNavigatorKey,
    initialLocation: '/discover',
    routes: [
      StatefulShellRoute.indexedStack(
        builder: (context, state, navigationShell) {
          return AdaptiveShellScaffold(navigationShell: navigationShell);
        },
        branches: [
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/discover',
                builder: (context, state) => const DiscoverPage(),
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/category',
                builder: (context, state) => const CategoryPage(),
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/shelf',
                builder: (context, state) => const ShelfPage(),
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/account',
                builder: (context, state) => const AccountPage(),
              ),
            ],
          ),
        ],
      ),
      GoRoute(
        path: '/search',
        parentNavigatorKey: _rootNavigatorKey,
        builder: (context, state) {
          final q = state.uri.queryParameters['q'];
          return SearchPage(initialQuery: q);
        },
      ),
      GoRoute(
        path: '/promote/:id',
        parentNavigatorKey: _rootNavigatorKey,
        builder: (context, state) {
          final id = state.pathParameters['id'] ?? '';
          final qp = state.uri.queryParameters;
          return PromoteListPage(
            promoteId: id,
            title: qp['title'] ?? '',
            sectionType: qp['type'] ?? '',
            slug: qp['slug'] ?? '',
          );
        },
      ),
      GoRoute(
        path: '/album/:id',
        parentNavigatorKey: _rootNavigatorKey,
        builder: (context, state) {
          final id = state.pathParameters['id'] ?? '';
          return DetailPage(key: ValueKey('album_$id'), albumId: id);
        },
      ),
      GoRoute(
        path: '/reader/:chapterId',
        parentNavigatorKey: _rootNavigatorKey,
        builder: (context, state) {
          final chapterId = state.pathParameters['chapterId'] ?? '';
          final qp = state.uri.queryParameters;
          return ReaderPage(
            key: ValueKey('reader_$chapterId'),
            chapterId: chapterId,
            albumId: qp['albumId'] ?? chapterId,
            albumTitle: qp['albumTitle'] ?? '',
            author: qp['author'] ?? '',
            chapterName: qp['chapterName'] ?? '',
            initialPage: int.tryParse(qp['page'] ?? '0') ?? 0,
          );
        },
      ),
      GoRoute(
        path: '/settings',
        parentNavigatorKey: _rootNavigatorKey,
        builder: (context, state) => const SettingsPage(),
      ),
    ],
  );
}
