import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/providers.dart';
import '../../core/models/comic_models.dart';
import '../../core/models/json_parsers.dart';
import '../../core/models/user_models.dart';
import '../../core/widgets/comic_card.dart';
import '../../core/widgets/state_views.dart';

class DiscoverPage extends ConsumerStatefulWidget {
  const DiscoverPage({super.key});

  @override
  ConsumerState<DiscoverPage> createState() => _DiscoverPageState();
}

class _DiscoverPageState extends ConsumerState<DiscoverPage>
    with SingleTickerProviderStateMixin {
  late final TabController _tabController;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 5, vsync: this);
  }

  @override
  void dispose() {
    _tabController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final settings = ref.watch(settingsProvider);
    final uiOverrides = ref.watch(
      updateProvider.select((s) => s.hotConfig.uiOverrides),
    );
    final brandTitle = uiOverrides.brandTitle.trim().isNotEmpty
        ? uiOverrides.brandTitle.trim()
        : 'LiteJM';
    final searchHint = uiOverrides.searchHint.trim().isNotEmpty
        ? uiOverrides.searchHint.trim()
        : '搜索漫画、作者或 JM 编号';
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final screenWidth = MediaQuery.sizeOf(context).width;
    final compactAppBar = screenWidth < 520;

    return Scaffold(
      appBar: AppBar(
        titleSpacing: 16,
        title: compactAppBar
            ? Text(brandTitle)
            : Row(
                children: [
                  const Text('发现'),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 340),
                        child: InkWell(
                          onTap: () => context.push('/search'),
                          borderRadius: BorderRadius.circular(8),
                          child: Container(
                            height: 36,
                            padding: const EdgeInsets.symmetric(horizontal: 12),
                            decoration: BoxDecoration(
                              color: theme.colorScheme.surfaceContainerHighest,
                              borderRadius: BorderRadius.circular(8),
                              border:
                                  Border.all(color: theme.colorScheme.outline),
                            ),
                            child: Row(
                              children: [
                                Icon(
                                  Icons.search_rounded,
                                  size: 17,
                                  color: theme.colorScheme.onSurfaceVariant,
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Text(
                                    searchHint,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 13,
                                      color: theme.colorScheme.onSurfaceVariant,
                                      fontWeight: FontWeight.w400,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
        actions: [
          if (compactAppBar)
            IconButton(
              onPressed: () => context.push('/search'),
              icon: const Icon(Icons.search_rounded, size: 21),
              tooltip: '搜索',
            ),
          IconButton(
            onPressed: () =>
                ref.read(settingsProvider.notifier).togglePrivacyBlur(),
            icon: Icon(
              settings.privacyBlur
                  ? Icons.visibility_off_rounded
                  : Icons.visibility_outlined,
              size: 20,
              color: settings.privacyBlur ? theme.colorScheme.primary : null,
            ),
            tooltip: '封面模糊',
          ),
          IconButton(
            onPressed: () => ref.read(settingsProvider.notifier).setTheme(
                  isDark ? AppThemePreference.light : AppThemePreference.dark,
                ),
            icon: Icon(
              isDark ? Icons.light_mode_outlined : Icons.dark_mode_outlined,
              size: 20,
            ),
            tooltip: '切换主题',
          ),
          IconButton(
            onPressed: () => context.push('/settings'),
            icon: const Icon(Icons.tune_rounded, size: 20),
            tooltip: '设置',
          ),
          const SizedBox(width: 4),
        ],
        bottom: TabBar(
          controller: _tabController,
          isScrollable: true,
          tabAlignment: TabAlignment.start,
          dividerColor: Colors.transparent,
          indicatorSize: TabBarIndicatorSize.label,
          indicatorWeight: 2,
          labelStyle: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
          unselectedLabelStyle: const TextStyle(
            fontSize: 14,
            fontWeight: FontWeight.w400,
          ),
          tabs: const [
            Tab(text: '推荐'),
            Tab(text: '最新'),
            Tab(text: '连载'),
            Tab(text: '每周必看'),
            Tab(text: '随机'),
          ],
        ),
      ),
      body: TabBarView(
        controller: _tabController,
        children: const [
          _PromoteTab(),
          _LatestTab(),
          _SerializationTab(),
          _WeeklyTab(),
          _RandomTab(),
        ],
      ),
    );
  }
}

class _PromoteTab extends ConsumerStatefulWidget {
  const _PromoteTab();

  @override
  ConsumerState<_PromoteTab> createState() => _PromoteTabState();
}

class _PromoteTabState extends ConsumerState<_PromoteTab>
    with AutomaticKeepAliveClientMixin {
  List<PromoteSection>? _sections;
  String? _error;
  bool _loading = true;

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    _hydrateSnapshot();
    _load();
  }

  void _hydrateSnapshot() {
    final snap = ref.read(localStoreProvider).loadApiSnapshot('promote_p0');
    if (snap == null) return;
    final list = JsonParsers.asList(snap['payload'])
        .map((e) => PromoteSection.fromJson(JsonParsers.asMap(e)))
        .where((s) => s.isSupportedComicSection)
        .toList();
    if (list.isNotEmpty) {
      _sections = list;
      _loading = false;
    }
  }

  Future<void> _load({bool userInitiated = false}) async {
    if (_sections == null) {
      setState(() {
        _loading = true;
        _error = null;
      });
    }
    try {
      final sections = await ref.read(jmApiClientProvider).getPromote(page: 0);
      if (!mounted) return;
      if (sections.isNotEmpty) {
        unawaited(
          ref.read(localStoreProvider).saveApiSnapshot(
                'promote_p0',
                sections.map((s) => s.toJson()).toList(),
              ),
        );
      }
      setState(() {
        _sections = sections;
        _loading = false;
        _error = null;
      });
    } catch (e) {
      if (!mounted) return;
      if (userInitiated && _sections != null) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('刷新失败，请检查网络或切换线路')),
        );
      }
      setState(() {
        if (_sections == null) _error = e.toString();
        _loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    if (_loading && _sections == null) {
      return const SingleChildScrollView(child: ComicGridSkeleton(itemCount: 8));
    }
    if (_error != null && _sections == null) {
      return ErrorStateView(
        message: _error!,
        onRetry: _load,
        secondaryLabel: '网络测速',
        onSecondary: () => context.push('/settings'),
      );
    }

    final sections = _sections ?? const [];
    if (sections.isEmpty) {
      return EmptyStateView(
        icon: Icons.inbox_outlined,
        title: '暂无内容',
        actionLabel: '重试',
        onAction: _load,
      );
    }

    final theme = Theme.of(context);
    return RefreshIndicator(
      onRefresh: () => _load(userInitiated: true),
      child: ListView.separated(
        padding: const EdgeInsets.symmetric(vertical: 16),
        itemCount: sections.length,
        separatorBuilder: (_, _) => const SizedBox(height: 24),
        itemBuilder: (context, idx) {
          final section = sections[idx];
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Row(
                  children: [
                    Container(
                      width: 3,
                      height: 16,
                      decoration: BoxDecoration(
                        color: theme.colorScheme.primary,
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        section.title.isNotEmpty ? section.title : '精选推荐',
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w600,
                          color: theme.colorScheme.onSurface,
                        ),
                      ),
                    ),
                    if (section.id.isNotEmpty || section.usesCategoryFilter)
                      TextButton(
                        onPressed: () {
                          final query = Uri(
                            queryParameters: {
                              'title': section.title,
                              if (section.type.isNotEmpty) 'type': section.type,
                              if (section.slug.isNotEmpty) 'slug': section.slug,
                            },
                          ).query;
                          final routeId =
                              section.id.isNotEmpty ? section.id : 'category';
                          context.push('/promote/$routeId?$query');
                        },
                        child: const Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text('查看全部', style: TextStyle(fontSize: 13)),
                            SizedBox(width: 2),
                            Icon(Icons.chevron_right_rounded, size: 17),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(height: 10),
              SizedBox(
                height: 256,
                child: ListView.separated(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  scrollDirection: Axis.horizontal,
                  itemCount: section.content.length,
                  separatorBuilder: (_, _) => const SizedBox(width: 12),
                  itemBuilder: (context, i) {
                    final comic = section.content[i];
                    return SizedBox(
                      width: 146,
                      child: ComicCard(
                        comic: comic,
                        onTap: () => context.push('/album/${comic.id}'),
                      ),
                    );
                  },
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _LatestTab extends ConsumerStatefulWidget {
  const _LatestTab();

  @override
  ConsumerState<_LatestTab> createState() => _LatestTabState();
}

class _LatestTabState extends ConsumerState<_LatestTab>
    with AutomaticKeepAliveClientMixin {
  List<ComicSummary> _items = const [];
  bool _loading = true;
  bool _loadingMore = false;
  int _page = 1;
  bool _hasMore = true;
  String? _error;

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    _hydrateSnapshot();
    _load(refresh: true);
  }

  void _hydrateSnapshot() {
    final snap = ref.read(localStoreProvider).loadApiSnapshot('latest_p1');
    if (snap == null) return;
    final list = JsonParsers.asList(snap['payload'])
        .map((e) => ComicSummary.fromJson(JsonParsers.asMap(e)))
        .where((e) => e.id.isNotEmpty)
        .toList();
    if (list.isNotEmpty) {
      _items = list;
      _loading = false;
    }
  }

  Future<void> _load({bool refresh = false, bool userInitiated = false}) async {
    if (refresh) {
      if (_items.isEmpty) {
        setState(() {
          _loading = true;
          _error = null;
          _page = 1;
          _hasMore = true;
        });
      } else {
        _page = 1;
        _hasMore = true;
      }
    } else {
      if (_loadingMore || !_hasMore) return;
      setState(() => _loadingMore = true);
    }

    final targetPage = refresh ? 1 : _page + 1;
    try {
      final list = await ref.read(jmApiClientProvider).getLatest(page: targetPage);
      if (!mounted) return;
      if (refresh && list.isNotEmpty) {
        unawaited(
          ref.read(localStoreProvider).saveApiSnapshot(
                'latest_p1',
                list.map((e) => e.toJson()).toList(),
              ),
        );
      }
      setState(() {
        if (refresh) {
          _items = list;
        } else {
          final existing = _items.map((e) => e.id).toSet();
          final fresh = list.where((e) => !existing.contains(e.id)).toList();
          _items = [..._items, ...fresh];
          if (fresh.isEmpty) _hasMore = false;
        }
        _page = targetPage;
        if (list.length < 20) _hasMore = false;
        _loading = false;
        _loadingMore = false;
        _error = null;
      });
    } catch (e) {
      if (!mounted) return;
      if (userInitiated && _items.isNotEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('刷新失败，请检查网络或切换线路')),
        );
      }
      setState(() {
        if (refresh && _items.isEmpty) _error = e.toString();
        _loading = false;
        _loadingMore = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    if (_loading && _items.isEmpty) {
      return const SingleChildScrollView(child: ComicGridSkeleton());
    }
    if (_error != null && _items.isEmpty) {
      return ErrorStateView(
        message: _error!,
        onRetry: () => _load(refresh: true),
        secondaryLabel: '网络测速',
        onSecondary: () => context.push('/settings'),
      );
    }

    return _PagedComicGrid(
      items: _items,
      hasMore: _hasMore,
      loadingMore: _loadingMore,
      onRefresh: () => _load(refresh: true, userInitiated: true),
      onLoadMore: () => _load(refresh: false),
    );
  }
}

class _SerializationTab extends ConsumerStatefulWidget {
  const _SerializationTab();

  @override
  ConsumerState<_SerializationTab> createState() => _SerializationTabState();
}

class _SerializationTabState extends ConsumerState<_SerializationTab>
    with AutomaticKeepAliveClientMixin {
  List<ComicSummary> _items = const [];
  bool _loading = true;
  bool _loadingMore = false;
  int _page = 1;
  bool _hasMore = true;
  String? _error;

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    _load(refresh: true);
  }

  Future<void> _load({bool refresh = false}) async {
    if (refresh) {
      setState(() {
        _loading = true;
        _error = null;
        _page = 1;
        _hasMore = true;
      });
    } else {
      if (_loadingMore || !_hasMore) return;
      setState(() => _loadingMore = true);
    }

    final targetPage = refresh ? 1 : _page + 1;
    try {
      final res = await ref
          .read(jmApiClientProvider)
          .getSerialization(page: targetPage);
      if (!mounted) return;
      setState(() {
        var hasMore = res.hasMore;
        if (refresh) {
          _items = res.items;
        } else {
          final existing = _items.map((e) => e.id).toSet();
          final fresh =
              res.items.where((e) => !existing.contains(e.id)).toList();
          _items = [..._items, ...fresh];
          if (fresh.isEmpty) hasMore = false;
        }
        _page = targetPage;
        _hasMore = hasMore;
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

  @override
  Widget build(BuildContext context) {
    super.build(context);
    if (_loading && _items.isEmpty) {
      return const SingleChildScrollView(child: ComicGridSkeleton());
    }
    if (_error != null && _items.isEmpty) {
      return ErrorStateView(
        message: _error!,
        onRetry: () => _load(refresh: true),
      );
    }
    return _PagedComicGrid(
      items: _items,
      hasMore: _hasMore,
      loadingMore: _loadingMore,
      onRefresh: () => _load(refresh: true),
      onLoadMore: () => _load(refresh: false),
    );
  }
}

class _WeeklyTab extends ConsumerStatefulWidget {
  const _WeeklyTab();

  @override
  ConsumerState<_WeeklyTab> createState() => _WeeklyTabState();
}

class _WeeklyTabState extends ConsumerState<_WeeklyTab>
    with AutomaticKeepAliveClientMixin {
  WeekMeta? _meta;
  String? _selectedIssueId;
  String? _selectedTypeId;
  List<ComicSummary> _items = const [];
  bool _loading = true;
  bool _loadingList = false;
  bool _loadingMore = false;
  int _page = 1;
  bool _hasMore = false;
  String? _error;
  int _requestSeq = 0;

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    _init();
  }

  Future<void> _init() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final meta = await ref.read(jmApiClientProvider).getWeekMeta();
      if (!mounted) return;
      final firstIssue =
          meta.categories.isNotEmpty ? meta.categories.first.id : null;
      final firstType = meta.types.isNotEmpty ? meta.types.first.id : 'manga';
      setState(() {
        _meta = meta;
        _selectedIssueId = firstIssue;
        _selectedTypeId = firstType;
        _loading = false;
      });
      if (firstIssue != null) {
        await _loadWeekItems(refresh: true);
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString();
        _loading = false;
      });
    }
  }

  Future<void> _loadWeekItems({bool refresh = false}) async {
    final issueId = _selectedIssueId;
    final typeId = _selectedTypeId;
    if (issueId == null || typeId == null) return;

    if (refresh) {
      setState(() {
        _loadingList = true;
        _error = null;
        _page = 1;
        _hasMore = false;
      });
    } else {
      if (_loadingMore || !_hasMore) return;
      setState(() => _loadingMore = true);
    }

    final reqSeq = ++_requestSeq;
    final targetPage = refresh ? 1 : _page + 1;
    try {
      final res = await ref.read(jmApiClientProvider).getWeekFilter(
            id: issueId,
            type: typeId,
            page: targetPage,
          );
      if (!mounted || reqSeq != _requestSeq) return;
      setState(() {
        var hasMore = res.hasMore;
        if (refresh) {
          _items = res.items;
        } else {
          final existing = _items.map((e) => e.id).toSet();
          final fresh =
              res.items.where((e) => !existing.contains(e.id)).toList();
          _items = [..._items, ...fresh];
          if (fresh.isEmpty) hasMore = false;
        }
        _page = targetPage;
        _hasMore = hasMore;
        _loadingList = false;
        _loadingMore = false;
      });
    } catch (e) {
      if (!mounted || reqSeq != _requestSeq) return;
      setState(() {
        if (refresh) _error = e.toString();
        _loadingList = false;
        _loadingMore = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    if (_loading) {
      return const SingleChildScrollView(child: ComicGridSkeleton());
    }
    if (_error != null && _meta == null) {
      return ErrorStateView(message: _error!, onRetry: _init);
    }

    final meta = _meta;
    if (meta == null || meta.categories.isEmpty) {
      return EmptyStateView(
        icon: Icons.calendar_today_outlined,
        title: '暂无数据',
        actionLabel: '刷新',
        onAction: _init,
      );
    }

    final theme = Theme.of(context);
    final recentIssues = meta.categories.take(60).toList();

    return Column(
      children: [
        Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          decoration: BoxDecoration(
            border: Border(bottom: BorderSide(color: theme.colorScheme.outline)),
          ),
          child: Wrap(
            spacing: 10,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 256, minWidth: 190),
                child: DropdownButtonFormField<String>(
                  key: ValueKey(_selectedIssueId),
                  initialValue: _selectedIssueId,
                  isExpanded: true,
                  decoration: const InputDecoration(
                    prefixIcon: Icon(Icons.calendar_today_outlined, size: 15),
                    prefixIconConstraints: BoxConstraints(
                      minWidth: 34,
                      minHeight: 34,
                    ),
                    contentPadding: EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 8,
                    ),
                  ),
                  items: recentIssues
                      .map(
                        (c) => DropdownMenuItem(
                          value: c.id,
                          child: Text(
                            c.displayLabel,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 13),
                          ),
                        ),
                      )
                      .toList(),
                  onChanged: (v) {
                    if (v != null && v != _selectedIssueId) {
                      setState(() => _selectedIssueId = v);
                      _loadWeekItems(refresh: true);
                    }
                  },
                ),
              ),
              ...meta.types.map(
                (t) => ChoiceChip(
                  label: Text(t.title),
                  selected: _selectedTypeId == t.id,
                  onSelected: (_) {
                    if (_selectedTypeId != t.id) {
                      setState(() => _selectedTypeId = t.id);
                      _loadWeekItems(refresh: true);
                    }
                  },
                ),
              ),
            ],
          ),
        ),
        Expanded(
          child: _loadingList
              ? const SingleChildScrollView(child: ComicGridSkeleton())
              : _error != null && _items.isEmpty
                  ? ErrorStateView(
                      message: _error!,
                      onRetry: () => _loadWeekItems(refresh: true),
                    )
                  : _PagedComicGrid(
                      items: _items,
                      hasMore: _hasMore,
                      loadingMore: _loadingMore,
                      onRefresh: () => _loadWeekItems(refresh: true),
                      onLoadMore: () => _loadWeekItems(refresh: false),
                    ),
        ),
      ],
    );
  }
}

class _RandomTab extends ConsumerStatefulWidget {
  const _RandomTab();

  @override
  ConsumerState<_RandomTab> createState() => _RandomTabState();
}

class _RandomTabState extends ConsumerState<_RandomTab>
    with AutomaticKeepAliveClientMixin {
  List<ComicSummary> _items = const [];
  bool _loading = true;
  String? _error;

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final list = await ref.read(jmApiClientProvider).getRandomRecommend();
      if (!mounted) return;
      setState(() {
        _items = list;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString();
        _loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    if (_loading && _items.isEmpty) {
      return const SingleChildScrollView(child: ComicGridSkeleton());
    }
    if (_error != null && _items.isEmpty) {
      return ErrorStateView(message: _error!, onRetry: _load);
    }

    final theme = Theme.of(context);
    return Column(
      children: [
        Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          decoration: BoxDecoration(
            border: Border(bottom: BorderSide(color: theme.colorScheme.outline)),
          ),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  '共 ${_items.length} 部',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 13,
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              OutlinedButton.icon(
                onPressed: _loading ? null : _load,
                icon: const Icon(Icons.shuffle_rounded, size: 16),
                label: const Text('换一批'),
              ),
            ],
          ),
        ),
        Expanded(
          child: _PagedComicGrid(
            items: _items,
            hasMore: false,
            loadingMore: false,
            onRefresh: _load,
            onLoadMore: () {},
          ),
        ),
      ],
    );
  }
}

class _PagedComicGrid extends StatelessWidget {
  const _PagedComicGrid({
    required this.items,
    required this.hasMore,
    required this.loadingMore,
    required this.onRefresh,
    required this.onLoadMore,
  });

  final List<ComicSummary> items;
  final bool hasMore;
  final bool loadingMore;
  final Future<void> Function() onRefresh;
  final VoidCallback onLoadMore;

  @override
  Widget build(BuildContext context) {
    if (items.isEmpty) {
      return EmptyStateView(
        icon: Icons.auto_stories_outlined,
        title: '暂无内容',
        actionLabel: '刷新',
        onAction: onRefresh,
      );
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final cols = responsiveComicColumns(constraints.maxWidth);
        return RefreshIndicator(
          onRefresh: onRefresh,
          child: CustomScrollView(
            slivers: [
              SliverPadding(
                padding: const EdgeInsets.all(16),
                sliver: SliverGrid(
                  gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: cols,
                    mainAxisSpacing: 16,
                    crossAxisSpacing: 12,
                    childAspectRatio: 0.60,
                  ),
                  delegate: SliverChildBuilderDelegate(
                    (context, index) {
                      final comic = items[index];
                      return ComicCard(
                        comic: comic,
                        onTap: () => context.push('/album/${comic.id}'),
                      );
                    },
                    childCount: items.length,
                  ),
                ),
              ),
              if (hasMore)
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 4, 16, 28),
                    child: Center(
                      child: loadingMore
                          ? const SizedBox(
                              width: 24,
                              height: 24,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : OutlinedButton(
                              onPressed: onLoadMore,
                              child: const Text('加载更多'),
                            ),
                    ),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}
