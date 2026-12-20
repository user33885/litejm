import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/providers.dart';
import '../../core/models/comic_models.dart';
import '../../core/models/user_models.dart';
import '../../core/network/jm_config.dart';
import '../../core/storage/cache_service.dart';
import '../../core/widgets/comic_card.dart';
import '../../core/widgets/jm_image.dart';
import '../../core/widgets/state_views.dart';

class ShelfPage extends ConsumerStatefulWidget {
  const ShelfPage({super.key});

  @override
  ConsumerState<ShelfPage> createState() => _ShelfPageState();
}

class _ShelfPageState extends ConsumerState<ShelfPage>
    with SingleTickerProviderStateMixin {
  late final TabController _tabController;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 3, vsync: this);
  }

  @override
  void dispose() {
    _tabController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('书架'),
        bottom: TabBar(
          controller: _tabController,
          isScrollable: true,
          tabAlignment: TabAlignment.start,
          dividerColor: Colors.transparent,
          indicatorSize: TabBarIndicatorSize.label,
          indicatorWeight: 2,
          tabs: const [
            Tab(text: '阅读历史'),
            Tab(text: '云端收藏'),
            Tab(text: '离线缓存'),
          ],
        ),
      ),
      body: TabBarView(
        controller: _tabController,
        children: const [
          _HistoryTab(),
          _CloudFavoritesTab(),
          _OfflineCacheTab(),
        ],
      ),
    );
  }
}

class _HistoryTab extends ConsumerWidget {
  const _HistoryTab();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final history = ref.watch(readingHistoryProvider);
    final theme = Theme.of(context);

    if (history.isEmpty) {
      return const EmptyStateView(
        icon: Icons.history_rounded,
        title: '暂无本地阅读记录',
        subtitle: '阅读任意漫画后会自动记录当前话数与页码，方便断点续读',
      );
    }

    return Column(
      children: [
        Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          decoration: BoxDecoration(
            border: Border(bottom: BorderSide(color: theme.colorScheme.outline)),
          ),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  '本地精确记录 ${history.length} 部',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12.5,
                    color: theme.colorScheme.onSurfaceVariant,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ),
              TextButton(
                onPressed: () =>
                    ref.read(readingHistoryProvider.notifier).clearAll(),
                child: const Text('清空历史'),
              ),
            ],
          ),
        ),
        Expanded(
          child: ListView.separated(
            padding: const EdgeInsets.all(16),
            itemCount: history.length,
            separatorBuilder: (_, _) => const SizedBox(height: 10),
            itemBuilder: (context, index) {
              final item = history[index];
              return Container(
                decoration: BoxDecoration(
                  color: theme.colorScheme.surface,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: theme.colorScheme.outline),
                ),
                child: InkWell(
                  borderRadius: BorderRadius.circular(8),
                  onTap: () => context.push('/album/${item.albumId}'),
                  child: Padding(
                    padding: const EdgeInsets.all(10),
                    child: Row(
                      children: [
                        SizedBox(
                          width: 62,
                          height: 82,
                          child: JmCoverImage(
                            albumId: item.albumId,
                            borderRadius: BorderRadius.circular(6),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                item.title,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 14,
                                  fontWeight: FontWeight.w600,
                                  color: theme.colorScheme.onSurface,
                                ),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                '${item.chapterName} · 第 ${item.pageIndex + 1} / ${item.totalPages} 页',
                                style: TextStyle(
                                  fontSize: 12,
                                  color: theme.colorScheme.onSurfaceVariant,
                                  fontFeatures: const [
                                    FontFeature.tabularFigures(),
                                  ],
                                ),
                              ),
                              const SizedBox(height: 8),
                              ClipRRect(
                                borderRadius: BorderRadius.circular(2),
                                child: LinearProgressIndicator(
                                  value: item.progress,
                                  minHeight: 3,
                                  backgroundColor:
                                      theme.colorScheme.surfaceContainerHighest,
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 8),
                        Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            FilledButton(
                              onPressed: () {
                                final q = Uri(
                                  queryParameters: {
                                    'albumId': item.albumId,
                                    'albumTitle': item.title,
                                    'author': item.author,
                                    'chapterName': item.chapterName,
                                    'page': item.pageIndex.toString(),
                                  },
                                ).query;
                                context.push('/reader/${item.chapterId}?$q');
                              },
                              style: FilledButton.styleFrom(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 12,
                                  vertical: 6,
                                ),
                              ),
                              child: const Text(
                                '续读',
                                style: TextStyle(fontSize: 12),
                              ),
                            ),
                            IconButton(
                              onPressed: () => ref
                                  .read(readingHistoryProvider.notifier)
                                  .remove(item.albumId),
                              iconSize: 17,
                              visualDensity: VisualDensity.compact,
                              tooltip: '删除记录',
                              icon: Icon(
                                Icons.delete_outline_rounded,
                                color: theme.colorScheme.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}

class _CloudFavoritesTab extends ConsumerStatefulWidget {
  const _CloudFavoritesTab();

  @override
  ConsumerState<_CloudFavoritesTab> createState() => _CloudFavoritesTabState();
}

class _CloudFavoritesTabState extends ConsumerState<_CloudFavoritesTab>
    with AutomaticKeepAliveClientMixin {
  List<ComicSummary> _items = const [];
  List<FavoriteFolder> _folders = const [];
  String _folderId = '0';
  String _orderBy = 'mr';
  int _total = 0;
  int _page = 1;
  bool _hasMore = false;
  bool _loading = false;
  bool _loadingMore = false;
  String? _error;

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (ref.read(authProvider) != null) {
        _load(refresh: true);
      }
    });
  }

  Future<void> _load({bool refresh = false}) async {
    if (ref.read(authProvider) == null) return;
    if (refresh) {
      setState(() {
        _loading = true;
        _error = null;
        _page = 1;
      });
    } else {
      if (_loadingMore || !_hasMore) return;
      setState(() => _loadingMore = true);
    }

    final targetPage = refresh ? 1 : _page + 1;
    try {
      final res = await ref.read(jmApiClientProvider).getFavorites(
            page: targetPage,
            folderId: _folderId,
            orderBy: _orderBy,
          );
      if (!mounted) return;
      setState(() {
        if (refresh) {
          _items = res.items;
        } else {
          final existing = _items.map((e) => e.id).toSet();
          _items = [
            ..._items,
            ...res.items.where((e) => !existing.contains(e.id)),
          ];
        }
        if (res.folders.isNotEmpty) _folders = res.folders;
        _total = res.total;
        _page = targetPage;
        _hasMore = res.hasMore;
        _loading = false;
        _loadingMore = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        if (refresh) _error = e.toString();
        _loading = false;
        _loadingMore = false;
      });
    }
  }

  Future<void> _createFolderDialog() async {
    final controller = TextEditingController();
    final name = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('新建收藏夹'),
        content: TextField(
          controller: controller,
          autofocus: true,
          decoration: const InputDecoration(hintText: '输入收藏夹名称'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(controller.text.trim()),
            child: const Text('创建'),
          ),
        ],
      ),
    );
    controller.dispose();
    if (name == null || name.isEmpty) return;

    try {
      final res = await ref.read(jmApiClientProvider).manageFavoriteFolder(
            type: 'add',
            folderName: name,
          );
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(res.message)));
      _load(refresh: true);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(e.toString())));
    }
  }

  Future<void> _deleteCurrentFolder(FavoriteFolder folder) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('删除收藏夹'),
        content: Text('确定删除收藏夹“${folder.name}”吗？'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    try {
      final res = await ref.read(jmApiClientProvider).manageFavoriteFolder(
            type: 'del',
            folderId: folder.id,
          );
      if (!mounted) return;
      setState(() => _folderId = '0');
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(res.message)));
      _load(refresh: true);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(e.toString())));
    }
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    ref.listen<UserProfile?>(authProvider, (prev, next) {
      if (prev == null && next != null) {
        _load(refresh: true);
      } else if (prev != null && next == null) {
        setState(() {
          _items = const [];
          _folders = const [];
          _total = 0;
          _error = null;
        });
      }
    });
    final user = ref.watch(authProvider);
    final theme = Theme.of(context);

    if (user == null) {
      return EmptyStateView(
        icon: Icons.cloud_outlined,
        title: '未登录 JM 账号',
        subtitle: '登录后可同步官方云端收藏夹，并支持新建、管理收藏分组',
        actionLabel: '前往登录',
        onAction: () => context.go('/account'),
      );
    }

    FavoriteFolder? activeCustomFolder;
    for (final f in _folders) {
      if (f.id == _folderId && f.id != '0') {
        activeCustomFolder = f;
      }
    }

    return Column(
      children: [
        Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          decoration: BoxDecoration(
            border: Border(bottom: BorderSide(color: theme.colorScheme.outline)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    ChoiceChip(
                      label: const Text('全部收藏'),
                      selected: _folderId == '0',
                      onSelected: (_) {
                        if (_folderId != '0') {
                          setState(() => _folderId = '0');
                          _load(refresh: true);
                        }
                      },
                    ),
                    const SizedBox(width: 6),
                    ..._folders.map(
                      (f) => Padding(
                        padding: const EdgeInsets.only(right: 6),
                        child: ChoiceChip(
                          label: Text(f.name),
                          selected: _folderId == f.id,
                          onSelected: (_) {
                            if (_folderId != f.id) {
                              setState(() => _folderId = f.id);
                              _load(refresh: true);
                            }
                          },
                        ),
                      ),
                    ),
                    ActionChip(
                      avatar: const Icon(
                        Icons.create_new_folder_outlined,
                        size: 16,
                      ),
                      label: const Text('新建分组'),
                      onPressed: _createFolderDialog,
                    ),
                    if (activeCustomFolder != null) ...[
                      const SizedBox(width: 6),
                      ActionChip(
                        avatar: const Icon(
                          Icons.delete_outline_rounded,
                          size: 16,
                        ),
                        label: const Text('删除当前分组'),
                        onPressed: () =>
                            _deleteCurrentFolder(activeCustomFolder!),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  ...JmConfig.favoriteSortOptions.map(
                    (s) => ChoiceChip(
                      label: Text(s.label),
                      selected: _orderBy == s.id,
                      onSelected: (_) {
                        if (_orderBy != s.id) {
                          setState(() => _orderBy = s.id);
                          _load(refresh: true);
                        }
                      },
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.only(left: 4),
                    child: Text(
                      '共 $_total 部',
                      style: TextStyle(
                        fontSize: 12,
                        color: theme.colorScheme.onSurfaceVariant,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
        Expanded(
          child: _loading && _items.isEmpty
              ? const SingleChildScrollView(child: ComicGridSkeleton())
              : _error != null && _items.isEmpty
                  ? ErrorStateView(
                      message: _error!,
                      onRetry: () => _load(refresh: true),
                    )
                  : _items.isEmpty
                      ? EmptyStateView(
                          icon: Icons.bookmark_border_rounded,
                          title: '该收藏夹暂无漫画',
                          actionLabel: '刷新',
                          onAction: () => _load(refresh: true),
                        )
                      : LayoutBuilder(
                          builder: (context, constraints) {
                            final cols =
                                responsiveComicColumns(constraints.maxWidth);
                            return RefreshIndicator(
                              onRefresh: () => _load(refresh: true),
                              child: CustomScrollView(
                                slivers: [
                                  SliverPadding(
                                    padding: const EdgeInsets.all(16),
                                    sliver: SliverGrid(
                                      gridDelegate:
                                          SliverGridDelegateWithFixedCrossAxisCount(
                                        crossAxisCount: cols,
                                        mainAxisSpacing: 16,
                                        crossAxisSpacing: 12,
                                        childAspectRatio: 0.60,
                                      ),
                                      delegate: SliverChildBuilderDelegate(
                                        (context, i) {
                                          final comic = _items[i];
                                          return ComicCard(
                                            comic: comic,
                                            onTap: () => context
                                                .push('/album/${comic.id}'),
                                          );
                                        },
                                        childCount: _items.length,
                                      ),
                                    ),
                                  ),
                                  if (_hasMore)
                                    SliverToBoxAdapter(
                                      child: Padding(
                                        padding: const EdgeInsets.fromLTRB(
                                          16,
                                          4,
                                          16,
                                          28,
                                        ),
                                        child: Center(
                                          child: _loadingMore
                                              ? const SizedBox(
                                                  width: 24,
                                                  height: 24,
                                                  child:
                                                      CircularProgressIndicator(
                                                    strokeWidth: 2,
                                                  ),
                                                )
                                              : OutlinedButton(
                                                  onPressed: () =>
                                                      _load(refresh: false),
                                                  child: const Text('加载更多'),
                                                ),
                                        ),
                                      ),
                                    ),
                                ],
                              ),
                            );
                          },
                        ),
        ),
      ],
    );
  }
}

class _OfflineCacheTab extends ConsumerWidget {
  const _OfflineCacheTab();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final cacheState = ref.watch(offlineCacheProvider);
    final byteCache = ref.watch(imageByteCacheProvider);
    final theme = Theme.of(context);

    if (cacheState.chapters.isEmpty && cacheState.activeDownloads.isEmpty) {
      return EmptyStateView(
        icon: Icons.download_for_offline_outlined,
        title: '暂无离线缓存章节',
        subtitle: byteCache.isPersistentDisk
            ? '在漫画详情页点击章节旁的下载图标即可缓存到本地离线阅读'
            : '浏览器预览模式使用内存缓存（关闭标签页后会释放），原生 App 端会持久化到本机磁盘',
      );
    }

    return Column(
      children: [
        Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          decoration: BoxDecoration(
            border: Border(bottom: BorderSide(color: theme.colorScheme.outline)),
          ),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  '已缓存 ${cacheState.chapters.length} 话',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12.5,
                    color: theme.colorScheme.onSurfaceVariant,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ),
              TextButton(
                onPressed: () =>
                    ref.read(offlineCacheProvider.notifier).clearAll(),
                child: const Text('全部清理'),
              ),
            ],
          ),
        ),
        Expanded(
          child: ListView.separated(
            padding: const EdgeInsets.all(16),
            itemCount: cacheState.chapters.length,
            separatorBuilder: (_, _) => const SizedBox(height: 10),
            itemBuilder: (context, index) {
              final meta = cacheState.chapters[index];
              return Container(
                decoration: BoxDecoration(
                  color: theme.colorScheme.surface,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: theme.colorScheme.outline),
                ),
                child: Padding(
                  padding: const EdgeInsets.all(10),
                  child: Row(
                    children: [
                      SizedBox(
                        width: 52,
                        height: 68,
                        child: JmCoverImage(
                          albumId: meta.albumId,
                          borderRadius: BorderRadius.circular(6),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              meta.albumTitle,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 13.5,
                                fontWeight: FontWeight.w600,
                                color: theme.colorScheme.onSurface,
                              ),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              '${meta.chapterName} · ${meta.cachedCount} 页 · ${formatBytes(meta.totalBytes)}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 12,
                                color: theme.colorScheme.onSurfaceVariant,
                                fontFeatures: const [
                                  FontFeature.tabularFigures(),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 8),
                      Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          OutlinedButton(
                            onPressed: () {
                              final q = Uri(
                                queryParameters: {
                                  'albumId': meta.albumId,
                                  'albumTitle': meta.albumTitle,
                                  'chapterName': meta.chapterName,
                                  'page': '0',
                                },
                              ).query;
                              context.push('/reader/${meta.chapterId}?$q');
                            },
                            style: OutlinedButton.styleFrom(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 6,
                              ),
                            ),
                            child: const Text(
                              '离线读',
                              style: TextStyle(fontSize: 12),
                            ),
                          ),
                          IconButton(
                            onPressed: () => ref
                                .read(offlineCacheProvider.notifier)
                                .removeChapter(meta.chapterId),
                            iconSize: 18,
                            visualDensity: VisualDensity.compact,
                            tooltip: '删除缓存',
                            icon: Icon(
                              Icons.delete_outline_rounded,
                              color: theme.colorScheme.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}
