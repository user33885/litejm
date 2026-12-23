import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/providers.dart';
import '../../core/models/comic_models.dart';
import '../../core/models/json_parsers.dart';
import '../../core/network/jm_config.dart';
import '../../core/widgets/comic_card.dart';
import '../../core/widgets/state_views.dart';

class CategoryPage extends ConsumerStatefulWidget {
  const CategoryPage({super.key});

  @override
  ConsumerState<CategoryPage> createState() => _CategoryPageState();
}

class _CategoryPageState extends ConsumerState<CategoryPage>
    with SingleTickerProviderStateMixin {
  late final TabController _tabController;
  final GlobalKey<_RankingFilterTabState> _rankingKey =
      GlobalKey<_RankingFilterTabState>();

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 2, vsync: this);
  }

  @override
  void dispose() {
    _tabController.dispose();
    super.dispose();
  }

  void _openCategoryFromIndex(CategoryItem item) {
    final slug = item.effectiveFilterSlug;
    final hasChip = JmConfig.categoryOptions.any((c) => c.id == slug);
    if (hasChip) {
      _tabController.animateTo(0);
      _rankingKey.currentState?.selectCategory(slug, time: 'a');
      return;
    }
    final query = Uri(
      queryParameters: {
        'title': item.name,
        'type': 'category_id',
        'slug': slug,
      },
    ).query;
    context.push('/promote/category?$query');
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('分类'),
        actions: [
          IconButton(
            onPressed: () => context.push('/search'),
            icon: const Icon(Icons.search_rounded, size: 21),
            tooltip: '搜索',
          ),
        ],
        bottom: TabBar(
          controller: _tabController,
          isScrollable: true,
          tabAlignment: TabAlignment.start,
          dividerColor: Colors.transparent,
          indicatorSize: TabBarIndicatorSize.label,
          indicatorWeight: 2,
          tabs: const [
            Tab(text: '排行筛选'),
            Tab(text: '标签索引'),
          ],
        ),
      ),
      body: TabBarView(
        controller: _tabController,
        children: [
          _RankingFilterTab(key: _rankingKey),
          _TagBlocksTab(onSelectCategory: _openCategoryFromIndex),
        ],
      ),
    );
  }
}

class _RankingFilterTab extends ConsumerStatefulWidget {
  const _RankingFilterTab({super.key});

  @override
  ConsumerState<_RankingFilterTab> createState() => _RankingFilterTabState();
}

class _RankingFilterTabState extends ConsumerState<_RankingFilterTab>
    with AutomaticKeepAliveClientMixin {
  String _category = '0';
  String _orderBy = 'mv';
  String _time = 'w';
  List<ComicSummary> _items = const [];
  int _total = 0;
  int _page = 1;
  bool _hasMore = true;
  bool _loading = true;
  bool _loadingMore = false;
  String? _error;
  int _requestSeq = 0;

  @override
  bool get wantKeepAlive => true;

  String get _snapshotKey => 'cat_${_category}_${_orderBy}_${_time}_p1';

  void selectCategory(String categoryId, {String? time}) {
    final nextTime = time ?? _time;
    if (_category == categoryId && _time == nextTime) return;
    setState(() {
      _category = categoryId;
      _time = nextTime;
      _items = const [];
      _total = 0;
      _error = null;
    });
    _hydrateSnapshot();
    _load(refresh: true);
  }

  @override
  void initState() {
    super.initState();
    _hydrateSnapshot();
    _load(refresh: true);
  }

  void _hydrateSnapshot() {
    final snap = ref.read(localStoreProvider).loadApiSnapshot(_snapshotKey);
    if (snap == null) return;
    final payload = JsonParsers.asMap(snap['payload']);
    final list = JsonParsers.asList(payload['items'])
        .map((e) => ComicSummary.fromJson(JsonParsers.asMap(e)))
        .where((e) => e.id.isNotEmpty)
        .toList();
    if (list.isNotEmpty) {
      _items = list;
      _total = JsonParsers.asInt(payload['total'], fallback: list.length);
      _hasMore = JsonParsers.asBool(payload['hasMore']);
      _loading = false;
    }
  }

  Future<void> _load({bool refresh = false}) async {
    final reqCategory = _category;
    final reqOrderBy = _orderBy;
    final reqTime = _time;
    final snapKey = 'cat_${reqCategory}_${reqOrderBy}_${reqTime}_p1';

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

    final reqSeq = ++_requestSeq;
    final targetPage = refresh ? 1 : _page + 1;
    try {
      final res = await ref.read(jmApiClientProvider).getCategoriesFilter(
            category: reqCategory,
            orderBy: reqOrderBy,
            time: reqTime,
            page: targetPage,
          );
      if (!mounted || reqSeq != _requestSeq) return;
      if (reqCategory != _category ||
          reqOrderBy != _orderBy ||
          reqTime != _time) {
        return;
      }
      if (refresh && res.items.isNotEmpty) {
        unawaited(
          ref.read(localStoreProvider).saveApiSnapshot(snapKey, {
            'items': res.items.map((e) => e.toJson()).toList(),
            'total': res.total,
            'hasMore': res.hasMore,
          }),
        );
      }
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
        _total = res.total;
        _page = targetPage;
        _hasMore = hasMore;
        _loading = false;
        _loadingMore = false;
        _error = null;
      });
    } catch (e) {
      if (!mounted || reqSeq != _requestSeq) return;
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
    final theme = Theme.of(context);

    return Column(
      children: [
        Container(
          width: double.infinity,
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
          decoration: BoxDecoration(
            border: Border(bottom: BorderSide(color: theme.colorScheme.outline)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: JmConfig.categoryOptions.map((c) {
                    return Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: ChoiceChip(
                        label: Text(c.label),
                        selected: _category == c.id,
                        onSelected: (_) {
                          if (_category != c.id) {
                            setState(() {
                              _category = c.id;
                              _items = const [];
                            });
                            _hydrateSnapshot();
                            _load(refresh: true);
                          }
                        },
                      ),
                    );
                  }).toList(),
                ),
              ),
              const SizedBox(height: 8),
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    ...JmConfig.sortOptions.map((s) {
                      return Padding(
                        padding: const EdgeInsets.only(right: 6),
                        child: ChoiceChip(
                          label: Text(s.label),
                          selected: _orderBy == s.id,
                          onSelected: (_) {
                            if (_orderBy != s.id) {
                              setState(() {
                                _orderBy = s.id;
                                _items = const [];
                              });
                              _hydrateSnapshot();
                              _load(refresh: true);
                            }
                          },
                        ),
                      );
                    }),
                    const SizedBox(width: 8),
                    Container(
                      width: 1,
                      height: 18,
                      color: theme.colorScheme.outline,
                    ),
                    const SizedBox(width: 8),
                    ...JmConfig.timeOptions.map((t) {
                      return Padding(
                        padding: const EdgeInsets.only(right: 6),
                        child: ChoiceChip(
                          label: Text(t.label),
                          selected: _time == t.id,
                          onSelected: (_) {
                            if (_time != t.id) {
                              setState(() {
                                _time = t.id;
                                _items = const [];
                              });
                              _hydrateSnapshot();
                              _load(refresh: true);
                            }
                          },
                        ),
                      );
                    }),
                    if (_total > 0) ...[
                      const SizedBox(width: 10),
                      Text(
                        '共 $_total 部',
                        style: TextStyle(
                          fontSize: 12,
                          color: theme.colorScheme.onSurfaceVariant,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ],
                  ],
                ),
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
                          icon: Icons.filter_list_off_rounded,
                          title: '当前筛选暂无内容',
                          subtitle: _time != 'a' ? '可切换为“全部时间”查看该分区作品' : null,
                          actionLabel: _time != 'a' ? '查看全部时间' : '刷新',
                          onAction: () {
                            if (_time != 'a') {
                              setState(() {
                                _time = 'a';
                                _items = const [];
                              });
                              _hydrateSnapshot();
                            }
                            _load(refresh: true);
                          },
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
                                        badgeText: '#${i + 1}',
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
                                              child: CircularProgressIndicator(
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

class _TagBlocksTab extends ConsumerStatefulWidget {
  const _TagBlocksTab({required this.onSelectCategory});

  final ValueChanged<CategoryItem> onSelectCategory;

  @override
  ConsumerState<_TagBlocksTab> createState() => _TagBlocksTabState();
}

class _TagBlocksTabState extends ConsumerState<_TagBlocksTab>
    with AutomaticKeepAliveClientMixin {
  CategoryOverview? _overview;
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
      final res = await ref.read(jmApiClientProvider).getCategories();
      if (!mounted) return;
      setState(() {
        _overview = res;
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
    if (_loading) {
      return const Center(child: CircularProgressIndicator(strokeWidth: 2));
    }
    if (_error != null || _overview == null) {
      return ErrorStateView(message: _error ?? '加载失败', onRetry: _load);
    }

    final theme = Theme.of(context);
    final overview = _overview!;

    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          if (overview.categories.isNotEmpty) ...[
            Text(
              '分区',
              style: TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w600,
                color: theme.colorScheme.onSurface,
              ),
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: overview.categories.map((c) {
                return ActionChip(
                  label: Text(
                    c.totalAlbumsCount > 0
                        ? '${c.name} (${c.totalAlbums})'
                        : c.name,
                  ),
                  onPressed: () => widget.onSelectCategory(c),
                );
              }).toList(),
            ),
            const SizedBox(height: 24),
          ],
          ...overview.blocks.map((block) {
            return Padding(
              padding: const EdgeInsets.only(bottom: 20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Container(
                        width: 3,
                        height: 14,
                        decoration: BoxDecoration(
                          color: theme.colorScheme.primary,
                          borderRadius: BorderRadius.circular(2),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        block.title,
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                          color: theme.colorScheme.onSurface,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: block.tags.map((tag) {
                      return ActionChip(
                        label: Text(tag),
                        onPressed: () => context.push(
                          '/search?q=${Uri.encodeQueryComponent(tag)}',
                        ),
                      );
                    }).toList(),
                  ),
                ],
              ),
            );
          }),
        ],
      ),
    );
  }
}
