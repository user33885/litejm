import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/providers.dart';
import '../../core/models/comic_models.dart';
import '../../core/network/jm_config.dart';
import '../../core/widgets/comic_card.dart';
import '../../core/widgets/state_views.dart';

class SearchPage extends ConsumerStatefulWidget {
  const SearchPage({super.key, this.initialQuery});

  final String? initialQuery;

  @override
  ConsumerState<SearchPage> createState() => _SearchPageState();
}

class _SearchPageState extends ConsumerState<SearchPage> {
  late final TextEditingController _controller;
  List<String> _hotTags = const [];
  bool _hotTagsLoading = true;
  bool _hotTagsFailed = false;
  List<ComicSummary> _results = const [];
  int _total = 0;
  int _page = 1;
  bool _hasMore = false;
  bool _hasSearched = false;
  bool _loading = false;
  bool _loadingMore = false;
  String? _error;
  String _orderBy = 'mr';
  String _time = 'a';

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.initialQuery ?? '');
    _loadHotTags();
    if (widget.initialQuery != null && widget.initialQuery!.trim().isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _submitSearch(widget.initialQuery!);
      });
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _loadHotTags() async {
    setState(() {
      _hotTagsLoading = true;
      _hotTagsFailed = false;
    });
    try {
      final tags = await ref.read(jmApiClientProvider).getHotTags();
      if (!mounted) return;
      setState(() {
        _hotTags = tags;
        _hotTagsLoading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _hotTagsLoading = false;
        _hotTagsFailed = true;
      });
    }
  }

  Future<void> _submitSearch(String rawQuery, {bool refresh = true}) async {
    final query = rawQuery.trim();
    if (query.isEmpty) return;

    if (refresh) {
      _controller.text = query;
      ref.read(searchHistoryProvider.notifier).add(query);
      final directId = JmConfig.tryParseJmId(query);
      final looksLikeExplicitJmId = directId != null &&
          (query.toLowerCase().startsWith('jm') ||
              query.contains('http') ||
              RegExp(r'^\d{5,}$').hasMatch(query));
      if (looksLikeExplicitJmId) {
        if (mounted) {
          context.push('/album/$directId');
        }
        return;
      }

      setState(() {
        _hasSearched = true;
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
      final res = await ref.read(jmApiClientProvider).search(
            query: query,
            page: targetPage,
            orderBy: _orderBy,
            time: _time,
          );
      if (!mounted) return;
      if (res.redirectAlbumId != null) {
        setState(() {
          _loading = false;
          _loadingMore = false;
        });
        context.push('/album/${res.redirectAlbumId}');
        return;
      }
      setState(() {
        if (refresh) {
          _results = res.items;
        } else {
          final existing = _results.map((e) => e.id).toSet();
          _results = [
            ..._results,
            ...res.items.where((e) => !existing.contains(e.id)),
          ];
        }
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

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final history = ref.watch(searchHistoryProvider);
    final parsedDirectId = JmConfig.tryParseJmId(_controller.text);

    return Scaffold(
      appBar: AppBar(
        titleSpacing: 0,
        title: Padding(
          padding: const EdgeInsets.only(right: 12),
          child: TextField(
            controller: _controller,
            autofocus: widget.initialQuery == null,
            textInputAction: TextInputAction.search,
            onChanged: (_) => setState(() {}),
            onSubmitted: _submitSearch,
            decoration: InputDecoration(
              hintText: '关键词、作者、标签或 JM 编号',
              prefixIcon: const Icon(Icons.search_rounded, size: 19),
              suffixIcon: _controller.text.isNotEmpty
                  ? IconButton(
                      onPressed: () {
                        _controller.clear();
                        setState(() {
                          _hasSearched = false;
                          _results = const [];
                          _error = null;
                        });
                      },
                      icon: const Icon(Icons.close_rounded, size: 18),
                    )
                  : null,
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => _submitSearch(_controller.text),
            child: const Text('搜索'),
          ),
          const SizedBox(width: 4),
        ],
      ),
      body: Column(
        children: [
          if (parsedDirectId != null && _controller.text.trim().length >= 4)
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              decoration: BoxDecoration(
                color: theme.colorScheme.primary.withValues(alpha: 0.10),
                border: Border(
                  bottom: BorderSide(color: theme.colorScheme.outline),
                ),
              ),
              child: Row(
                children: [
                  Icon(
                    Icons.arrow_forward_rounded,
                    size: 16,
                    color: theme.colorScheme.primary,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      '检测到漫画编号 JM$parsedDirectId',
                      style: TextStyle(
                        fontSize: 13,
                        color: theme.colorScheme.onSurface,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
                  FilledButton(
                    onPressed: () => context.push('/album/$parsedDirectId'),
                    style: FilledButton.styleFrom(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 6,
                      ),
                    ),
                    child: const Text('直接打开', style: TextStyle(fontSize: 12.5)),
                  ),
                ],
              ),
            ),
          if (_hasSearched)
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              decoration: BoxDecoration(
                border: Border(
                  bottom: BorderSide(color: theme.colorScheme.outline),
                ),
              ),
              child: SingleChildScrollView(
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
                              setState(() => _orderBy = s.id);
                              _submitSearch(_controller.text);
                            }
                          },
                        ),
                      );
                    }),
                    const SizedBox(width: 6),
                    ...JmConfig.timeOptions.map((t) {
                      return Padding(
                        padding: const EdgeInsets.only(right: 6),
                        child: ChoiceChip(
                          label: Text(t.label),
                          selected: _time == t.id,
                          onSelected: (_) {
                            if (_time != t.id) {
                              setState(() => _time = t.id);
                              _submitSearch(_controller.text);
                            }
                          },
                        ),
                      );
                    }),
                    if (!_loading && _error == null) ...[
                      const SizedBox(width: 8),
                      Text(
                        '共 $_total 条结果',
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
            ),
          Expanded(
            child: !_hasSearched
                ? _buildLandingView(theme, history)
                : _loading && _results.isEmpty
                    ? const SingleChildScrollView(child: ComicGridSkeleton())
                    : _error != null && _results.isEmpty
                        ? ErrorStateView(
                            message: _error!,
                            onRetry: () => _submitSearch(_controller.text),
                          )
                        : _results.isEmpty
                            ? const EmptyStateView(
                                icon: Icons.search_off_rounded,
                                title: '没有找到匹配结果',
                                subtitle: '可以换个关键词，或直接输入数字编号跳转',
                              )
                            : LayoutBuilder(
                                builder: (context, constraints) {
                                  final cols = responsiveComicColumns(
                                    constraints.maxWidth,
                                  );
                                  return CustomScrollView(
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
                                              final comic = _results[i];
                                              return ComicCard(
                                                comic: comic,
                                                onTap: () => context.push(
                                                  '/album/${comic.id}',
                                                ),
                                              );
                                            },
                                            childCount: _results.length,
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
                                                          _submitSearch(
                                                        _controller.text,
                                                        refresh: false,
                                                      ),
                                                      child: const Text('加载更多'),
                                                    ),
                                            ),
                                          ),
                                        ),
                                    ],
                                  );
                                },
                              ),
          ),
        ],
      ),
    );
  }

  Widget _buildLandingView(ThemeData theme, List<String> history) {
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: theme.colorScheme.surface,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: theme.colorScheme.outline),
          ),
          child: Row(
            children: [
              Icon(
                Icons.info_outline_rounded,
                size: 18,
                color: theme.colorScheme.onSurfaceVariant,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  '支持搜索作品名、作者名、标签，或直接输入 JM 编号（如 JM287234）跳转详情',
                  style: TextStyle(
                    fontSize: 12.5,
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 18),
        Row(
          children: [
            Text(
              '热门搜索',
              style: TextStyle(
                fontSize: 14.5,
                fontWeight: FontWeight.w600,
                color: theme.colorScheme.onSurface,
              ),
            ),
            const Spacer(),
            if (_hotTagsFailed)
              TextButton.icon(
                onPressed: _loadHotTags,
                icon: const Icon(Icons.refresh_rounded, size: 16),
                label: const Text('重试'),
              ),
          ],
        ),
        const SizedBox(height: 10),
        if (_hotTagsLoading)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 12),
            child: LinearProgressIndicator(minHeight: 2),
          )
        else if (_hotTags.isNotEmpty)
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: _hotTags
                .map(
                  (tag) => ActionChip(
                    label: Text(tag),
                    onPressed: () => _submitSearch(tag),
                  ),
                )
                .toList(),
          )
        else
          Text(
            _hotTagsFailed ? '热搜词加载失败，可直接输入关键词搜索或点击重试' : '暂无热搜标签',
            style: TextStyle(
              fontSize: 13,
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        const SizedBox(height: 24),
        if (history.isNotEmpty) ...[
          Row(
            children: [
              Text(
                '搜索历史',
                style: TextStyle(
                  fontSize: 14.5,
                  fontWeight: FontWeight.w600,
                  color: theme.colorScheme.onSurface,
                ),
              ),
              const Spacer(),
              TextButton(
                onPressed: () =>
                    ref.read(searchHistoryProvider.notifier).clear(),
                child: const Text('清空'),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: history
                .map(
                  (term) => InputChip(
                    label: Text(term),
                    onPressed: () => _submitSearch(term),
                    onDeleted: () => ref
                        .read(searchHistoryProvider.notifier)
                        .remove(term),
                  ),
                )
                .toList(),
          ),
        ],
      ],
    );
  }
}
