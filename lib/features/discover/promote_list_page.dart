import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/providers.dart';
import '../../core/models/comic_models.dart';
import '../../core/widgets/comic_card.dart';
import '../../core/widgets/state_views.dart';

class PromoteListPage extends ConsumerStatefulWidget {
  const PromoteListPage({
    super.key,
    required this.promoteId,
    required this.title,
    this.sectionType = '',
    this.slug = '',
  });

  final String promoteId;
  final String title;
  final String sectionType;
  final String slug;

  @override
  ConsumerState<PromoteListPage> createState() => _PromoteListPageState();
}

class _PromoteListPageState extends ConsumerState<PromoteListPage> {
  List<ComicSummary> _items = const [];
  bool _loading = true;
  bool _loadingMore = false;
  int _page = 1;
  bool _hasMore = true;
  String? _error;
  int _requestSeq = 0;

  bool get _usesCategoryFilter {
    final t = widget.sectionType.trim().toLowerCase();
    return (t == 'category_id' || t == 'not_in_category_id') &&
        widget.slug.trim().isNotEmpty;
  }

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

    final reqSeq = ++_requestSeq;
    final targetPage = refresh ? 1 : _page + 1;
    try {
      final api = ref.read(jmApiClientProvider);
      final res = _usesCategoryFilter
          ? await api.getCategoriesFilter(
              category: widget.slug.trim(),
              orderBy: 'mr',
              time: 'a',
              page: targetPage,
            )
          : await api.getPromoteList(
              id: widget.promoteId,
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
        _loading = false;
        _loadingMore = false;
      });
    } catch (e) {
      if (!mounted || reqSeq != _requestSeq) return;
      setState(() {
        if (refresh) _error = e.toString();
        _loading = false;
        _loadingMore = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.title.isNotEmpty ? widget.title : '推荐专题'),
      ),
      body: _loading && _items.isEmpty
          ? const SingleChildScrollView(child: ComicGridSkeleton())
          : _error != null && _items.isEmpty
              ? ErrorStateView(
                  message: _error!,
                  onRetry: () => _load(refresh: true),
                )
              : _items.isEmpty
                  ? EmptyStateView(
                      icon: Icons.auto_stories_outlined,
                      title: '暂无内容',
                      actionLabel: '刷新',
                      onAction: () => _load(refresh: true),
                    )
                  : LayoutBuilder(
                  builder: (context, constraints) {
                    final cols = responsiveComicColumns(constraints.maxWidth);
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
                                    onTap: () =>
                                        context.push('/album/${comic.id}'),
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
    );
  }
}
