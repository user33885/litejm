import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/providers.dart';
import '../../core/models/comic_models.dart';
import '../../core/models/json_parsers.dart';
import '../../core/models/user_models.dart';
import '../../core/widgets/comic_card.dart';
import '../../core/widgets/jm_image.dart';
import '../../core/widgets/state_views.dart';

class DetailPage extends ConsumerStatefulWidget {
  const DetailPage({super.key, required this.albumId});

  final String albumId;

  @override
  ConsumerState<DetailPage> createState() => _DetailPageState();
}

class _DetailPageState extends ConsumerState<DetailPage> {
  AlbumDetail? _album;
  bool _loading = true;
  String? _error;

  List<CommentItem> _comments = const [];
  int _commentTotal = 0;
  int _commentPage = 1;
  bool _commentsLoading = false;
  bool _hasMoreComments = false;

  bool _actionBusy = false;
  final TextEditingController _commentController = TextEditingController();
  CommentItem? _replyTarget;
  String? _prefetchedChapterId;
  int _albumLoadSeq = 0;
  int _commentsLoadSeq = 0;

  @override
  void initState() {
    super.initState();
    _hydrateSnapshot();
    _loadAlbum();
  }

  @override
  void didUpdateWidget(covariant DetailPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.albumId != widget.albumId) {
      _albumLoadSeq++;
      _commentsLoadSeq++;
      _replyTarget = null;
      _comments = const [];
      _commentTotal = 0;
      _commentPage = 1;
      _commentsLoading = false;
      _hasMoreComments = false;
      _album = null;
      _prefetchedChapterId = null;
      _hydrateSnapshot();
      _loadAlbum();
    }
  }

  @override
  void dispose() {
    _commentController.dispose();
    super.dispose();
  }

  void _hydrateSnapshot() {
    final snap = ref
        .read(localStoreProvider)
        .loadApiSnapshot('album_${widget.albumId}');
    if (snap == null) return;
    final map = JsonParsers.asMap(snap['payload']);
    if (map.isEmpty) return;
    final detail = AlbumDetail.fromJson(map);
    if (detail.id.isNotEmpty && detail.name.isNotEmpty) {
      _album = detail;
      _loading = false;
    }
  }

  void _triggerHeadStartPrefetch(AlbumDetail detail) {
    final episodes = detail.effectiveEpisodes;
    if (episodes.isEmpty) return;
    final history = ref.read(readingHistoryProvider.notifier).findByAlbum(detail.id);
    var targetEp = episodes.first;
    var resumePage = 0;
    if (history != null) {
      for (final ep in episodes) {
        if (ep.id == history.chapterId) {
          targetEp = ep;
          resumePage = history.pageIndex;
          break;
        }
      }
    }
    if (_prefetchedChapterId == targetEp.id) return;
    _prefetchedChapterId = targetEp.id;

    final api = ref.read(jmApiClientProvider);
    final byteCache = ref.read(imageByteCacheProvider);
    final pool = ref.read(decodedImagePoolProvider);

    unawaited(
      api.prefetchChapterHeadStart(
        targetEp.id,
        byteCache: byteCache,
        startPage: resumePage,
        pageCount: 3,
        onPageBytesReady: (bytes, photoId, imageName, scrambleId) {
          if (!mounted) return Future.value();
          return pool.warmDecode(
            photoId: photoId,
            imageName: imageName,
            scrambleId: scrambleId,
            bytes: bytes,
          );
        },
      ),
    );
  }

  Future<void> _loadAlbum({bool userInitiated = false}) async {
    final loadSeq = ++_albumLoadSeq;
    if (_album == null) {
      setState(() {
        _loading = true;
        _error = null;
      });
    } else {
      _triggerHeadStartPrefetch(_album!);
    }
    try {
      final detail =
          await ref.read(jmApiClientProvider).getAlbumDetail(widget.albumId);
      if (!mounted || loadSeq != _albumLoadSeq) return;
      unawaited(
        ref
            .read(localStoreProvider)
            .saveApiSnapshot('album_${widget.albumId}', detail.toJson()),
      );
      setState(() {
        _album = detail;
        _loading = false;
        _error = null;
      });
      _triggerHeadStartPrefetch(detail);
      _loadComments(refresh: true);
    } catch (e) {
      if (!mounted || loadSeq != _albumLoadSeq) return;
      if (_album == null) {
        setState(() {
          _error = e.toString();
          _loading = false;
        });
      } else {
        setState(() => _loading = false);
        if (userInitiated) {
          _showSnack('刷新失败，请检查网络或切换线路');
        }
      }
    }
  }

  Future<void> _loadComments({bool refresh = false}) async {
    final album = _album;
    if (album == null) return;
    if (!refresh && _commentsLoading) return;

    final seq = ++_commentsLoadSeq;
    setState(() => _commentsLoading = true);
    final albumId = album.id;
    final targetPage = refresh ? 1 : _commentPage + 1;
    try {
      final res = await ref.read(jmApiClientProvider).getComments(
            albumId: albumId,
            page: targetPage,
          );
      if (!mounted || seq != _commentsLoadSeq || _album?.id != albumId) return;
      setState(() {
        var hasMore = res.hasMore;
        if (refresh) {
          _comments = res.items;
        } else {
          final existing = _comments.map((e) => e.cid).toSet();
          final fresh = res.items
              .where((e) => e.cid.isEmpty || !existing.contains(e.cid))
              .toList();
          _comments = [..._comments, ...fresh];
          if (fresh.isEmpty) hasMore = false;
        }
        _commentTotal = res.total;
        _commentPage = targetPage;
        _hasMoreComments = hasMore;
        _commentsLoading = false;
      });
    } catch (_) {
      if (!mounted || seq != _commentsLoadSeq) return;
      setState(() => _commentsLoading = false);
    }
  }

  void _showSnack(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

  Future<void> _toggleFavorite() async {
    final album = _album;
    if (album == null || _actionBusy) return;
    final user = ref.read(authProvider);
    if (user == null) {
      _showSnack('请先登录');
      return;
    }

    setState(() => _actionBusy = true);
    try {
      final res = await ref.read(jmApiClientProvider).toggleFavorite(album.id);
      if (!mounted) return;
      setState(() {
        _album = album.copyWith(isFavorite: res.isFavorited);
        _actionBusy = false;
      });
      _showSnack(res.message);
    } catch (e) {
      if (!mounted) return;
      setState(() => _actionBusy = false);
      _showSnack(e.toString());
    }
  }

  Future<void> _likeAlbum() async {
    final album = _album;
    if (album == null || _actionBusy) return;
    final user = ref.read(authProvider);
    if (user == null) {
      _showSnack('请先登录');
      return;
    }

    setState(() => _actionBusy = true);
    try {
      final res = await ref.read(jmApiClientProvider).likeAlbum(album.id);
      if (!mounted) return;
      final alreadyLiked = res.message.contains('已') ||
          res.message.contains('過') ||
          res.message.contains('过');
      setState(() {
        if (res.ok || alreadyLiked) {
          _album = album.copyWith(liked: true);
        }
        _actionBusy = false;
      });
      _showSnack(res.message);
    } catch (e) {
      if (!mounted) return;
      setState(() => _actionBusy = false);
      _showSnack(e.toString());
    }
  }

  Future<void> _sendComment() async {
    final album = _album;
    final text = _commentController.text.trim();
    if (album == null || text.isEmpty) return;
    if (ref.read(authProvider) == null) {
      _showSnack('请先登录');
      return;
    }
    try {
      final res = await ref.read(jmApiClientProvider).postComment(
            albumId: album.id,
            comment: text,
            parentCommentId: _replyTarget?.cid,
          );
      if (!mounted) return;
      _showSnack(res.message);
      if (res.ok) {
        _commentController.clear();
        setState(() => _replyTarget = null);
        _loadComments(refresh: true);
      }
    } catch (e) {
      _showSnack(e.toString());
    }
  }

  Future<void> _downloadEpisode(AlbumDetail album, AlbumEpisode ep) async {
    try {
      await ref.read(offlineCacheProvider.notifier).downloadChapter(
            albumId: album.id,
            albumTitle: album.name,
            chapterId: ep.id,
            chapterName: ep.displayTitle,
          );
      _showSnack('已缓存：${ep.displayTitle}');
    } catch (e) {
      _showSnack('缓存失败：$e');
    }
  }

  void _openReader(AlbumDetail album, AlbumEpisode ep, {int initialPage = 0}) {
    final query = Uri(
      queryParameters: {
        'albumId': album.id,
        'albumTitle': album.name,
        'author': album.authors.join(' / '),
        'chapterName': ep.displayTitle,
        'page': initialPage.toString(),
      },
    ).query;
    context.push('/reader/${ep.id}?$query');
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final historyItem = ref.watch(
      readingHistoryProvider.select((list) {
        for (final item in list) {
          if (item.albumId == (_album?.id ?? widget.albumId)) return item;
        }
        return null;
      }),
    );
    final cacheState = ref.watch(offlineCacheProvider);

    return Scaffold(
      appBar: AppBar(
        title: Text(
          _album != null ? 'JM${_album!.id}' : '漫画详情',
          style: const TextStyle(
            fontFeatures: [FontFeature.tabularFigures()],
          ),
        ),
        actions: [
          if (_album != null)
            IconButton(
              onPressed: () {
                Clipboard.setData(ClipboardData(text: 'JM${_album!.id}'));
                _showSnack('已复制 JM${_album!.id}');
              },
              icon: const Icon(Icons.content_copy_rounded, size: 19),
              tooltip: '复制编号',
            ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator(strokeWidth: 2))
          : _error != null || _album == null
              ? ErrorStateView(
                  message: _error ?? '加载失败',
                  onRetry: _loadAlbum,
                )
              : _buildBody(context, theme, _album!, historyItem, cacheState),
    );
  }

  Widget _buildBody(
    BuildContext context,
    ThemeData theme,
    AlbumDetail album,
    ReadingHistoryItem? history,
    OfflineCacheState cacheState,
  ) {
    final episodes = album.effectiveEpisodes;
    AlbumEpisode primaryEp = episodes.first;
    var resumePage = 0;
    if (history != null) {
      for (final ep in episodes) {
        if (ep.id == history.chapterId) {
          primaryEp = ep;
          resumePage = history.pageIndex;
          break;
        }
      }
    }

    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 1080),
        child: RefreshIndicator(
          onRefresh: () => _loadAlbum(userInitiated: true),
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              LayoutBuilder(
                builder: (context, constraints) {
                  final wide = constraints.maxWidth >= 600;
                  final cover = SizedBox(
                    width: wide ? 190 : 124,
                    child: AspectRatio(
                      aspectRatio: 3 / 4,
                      child: Container(
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: theme.colorScheme.outline),
                        ),
                        clipBehavior: Clip.antiAlias,
                        child: JmCoverImage(
                          albumId: album.id,
                          borderRadius: BorderRadius.zero,
                        ),
                      ),
                    ),
                  );

                  final actionButtons = Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      FilledButton.icon(
                        onPressed: () => _openReader(
                          album,
                          primaryEp,
                          initialPage: resumePage,
                        ),
                        icon: const Icon(Icons.menu_book_rounded, size: 18),
                        label: Text(
                          history != null
                              ? '继续阅读 · ${primaryEp.displayTitle} P.${resumePage + 1}'
                              : '开始阅读',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      OutlinedButton.icon(
                        onPressed: _actionBusy ? null : _toggleFavorite,
                        icon: Icon(
                          album.isFavorite
                              ? Icons.bookmark_rounded
                              : Icons.bookmark_border_rounded,
                          size: 18,
                          color: album.isFavorite
                              ? theme.colorScheme.primary
                              : null,
                        ),
                        label: Text(album.isFavorite ? '已收藏' : '收藏'),
                      ),
                      OutlinedButton.icon(
                        onPressed: _actionBusy ? null : _likeAlbum,
                        icon: Icon(
                          album.liked
                              ? Icons.favorite_rounded
                              : Icons.favorite_border_rounded,
                          size: 18,
                          color: album.liked
                              ? theme.colorScheme.primary
                              : null,
                        ),
                        label: Text(album.liked ? '已赞' : '点赞'),
                      ),
                      if (episodes.length == 1)
                        _ChapterCacheButton(
                          chapterId: episodes.first.id,
                          cacheState: cacheState,
                          onDownload: () =>
                              _downloadEpisode(album, episodes.first),
                        ),
                    ],
                  );

                  final meta = Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        album.name,
                        style: TextStyle(
                          fontSize: wide ? 20 : 16.5,
                          fontWeight: FontWeight.w600,
                          height: 1.35,
                          color: theme.colorScheme.onSurface,
                        ),
                      ),
                      const SizedBox(height: 10),
                      Wrap(
                        spacing: 12,
                        runSpacing: 6,
                        children: [
                          _MetaPill(
                            icon: Icons.tag_rounded,
                            text: 'JM${album.id}',
                          ),
                          _MetaPill(
                            icon: Icons.visibility_outlined,
                            text: album.views,
                          ),
                          _MetaPill(
                            icon: Icons.favorite_border_rounded,
                            text: album.likes,
                          ),
                          if (album.totalPhotos > 0)
                            _MetaPill(
                              icon: Icons.photo_library_outlined,
                              text: '${album.totalPhotos} 页',
                            ),
                          if (album.pubDate.isNotEmpty)
                            _MetaPill(
                              icon: Icons.calendar_today_outlined,
                              text: album.pubDate,
                            ),
                        ],
                      ),
                      if (album.authors.isNotEmpty) ...[
                        const SizedBox(height: 10),
                        Wrap(
                          spacing: 6,
                          runSpacing: 6,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            Text(
                              '作者',
                              style: TextStyle(
                                fontSize: 12.5,
                                color: theme.colorScheme.onSurfaceVariant,
                              ),
                            ),
                            ...album.authors.map(
                              (a) => ActionChip(
                                label: Text(a),
                                visualDensity: VisualDensity.compact,
                                onPressed: () => context.push(
                                  '/search?q=${Uri.encodeQueryComponent(a)}',
                                ),
                              ),
                            ),
                          ],
                        ),
                      ],
                      if (wide) ...[
                        const SizedBox(height: 14),
                        actionButtons,
                      ],
                    ],
                  );

                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          cover,
                          const SizedBox(width: 14),
                          Expanded(child: meta),
                        ],
                      ),
                      if (!wide) ...[
                        const SizedBox(height: 14),
                        actionButtons,
                      ],
                    ],
                  );
                },
              ),
              if (album.description.isNotEmpty) ...[
                const SizedBox(height: 18),
                Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: theme.colorScheme.surface,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: theme.colorScheme.outline),
                  ),
                  child: Text(
                    album.description,
                    style: TextStyle(
                      fontSize: 13.5,
                      height: 1.55,
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
              ],
              if (album.tags.isNotEmpty ||
                  album.works.isNotEmpty ||
                  album.actors.isNotEmpty) ...[
                const SizedBox(height: 18),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    ...album.works.map(
                      (w) => ActionChip(
                        avatar: const Icon(Icons.layers_outlined, size: 15),
                        label: Text(w),
                        onPressed: () => context
                            .push('/search?q=${Uri.encodeQueryComponent(w)}'),
                      ),
                    ),
                    ...album.actors.map(
                      (c) => ActionChip(
                        avatar: const Icon(Icons.person_outline, size: 15),
                        label: Text(c),
                        onPressed: () => context
                            .push('/search?q=${Uri.encodeQueryComponent(c)}'),
                      ),
                    ),
                    ...album.tags.map(
                      (t) => ActionChip(
                        label: Text(t),
                        onPressed: () => context
                            .push('/search?q=${Uri.encodeQueryComponent(t)}'),
                      ),
                    ),
                  ],
                ),
              ],
              const SizedBox(height: 24),
              _SectionTitle(
                title: '章节',
                trailing: '${episodes.length} 话',
              ),
              const SizedBox(height: 10),
              LayoutBuilder(
                builder: (context, epConstraints) {
                  final maxLabelWidth =
                      (epConstraints.maxWidth - 72).clamp(120.0, 520.0);
                  return Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: episodes.map((ep) {
                      final isCurrent = history?.chapterId == ep.id;
                      final cached = cacheState.chapters
                          .any((c) => c.chapterId == ep.id && c.isComplete);
                      final progress = cacheState.activeDownloads[ep.id];

                      return Container(
                        decoration: BoxDecoration(
                          color: isCurrent
                              ? theme.colorScheme.primary
                                  .withValues(alpha: 0.14)
                              : theme.colorScheme.surface,
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(
                            color: isCurrent
                                ? theme.colorScheme.primary
                                : theme.colorScheme.outline,
                          ),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            InkWell(
                              onTap: () => _openReader(
                                album,
                                ep,
                                initialPage:
                                    isCurrent ? (history?.pageIndex ?? 0) : 0,
                              ),
                              borderRadius: const BorderRadius.horizontal(
                                left: Radius.circular(8),
                              ),
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 12,
                                  vertical: 9,
                                ),
                                child: ConstrainedBox(
                                  constraints: BoxConstraints(
                                    maxWidth: maxLabelWidth,
                                  ),
                                  child: Text(
                                    ep.displayTitle,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 13,
                                      fontWeight: isCurrent
                                          ? FontWeight.w600
                                          : FontWeight.w400,
                                      color: isCurrent
                                          ? theme.colorScheme.primary
                                          : theme.colorScheme.onSurface,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                            Container(
                              width: 1,
                              height: 20,
                              color: theme.colorScheme.outline,
                            ),
                            if (progress != null)
                              Padding(
                                padding:
                                    const EdgeInsets.symmetric(horizontal: 10),
                                child: Text(
                                  '${progress.completed}/${progress.total}',
                                  style: TextStyle(
                                    fontSize: 11,
                                    color: theme.colorScheme.primary,
                                    fontFeatures: const [
                                      FontFeature.tabularFigures(),
                                    ],
                                  ),
                                ),
                              )
                            else
                              IconButton(
                                onPressed: cached
                                    ? null
                                    : () => _downloadEpisode(album, ep),
                                visualDensity: VisualDensity.compact,
                                iconSize: 16,
                                tooltip: cached ? '已离线缓存' : '缓存该章节',
                                icon: Icon(
                                  cached
                                      ? Icons.download_done_rounded
                                      : Icons.download_outlined,
                                  color: cached
                                      ? theme.colorScheme.primary
                                      : theme.colorScheme.onSurfaceVariant,
                                ),
                              ),
                          ],
                        ),
                      );
                    }).toList(),
                  );
                },
              ),
              if (album.relatedList.isNotEmpty) ...[
                const SizedBox(height: 28),
                const _SectionTitle(title: '相关推荐'),
                const SizedBox(height: 10),
                SizedBox(
                  height: 248,
                  child: ListView.separated(
                    scrollDirection: Axis.horizontal,
                    itemCount: album.relatedList.length,
                    separatorBuilder: (_, _) => const SizedBox(width: 12),
                    itemBuilder: (context, i) {
                      final rel = album.relatedList[i];
                      return SizedBox(
                        width: 140,
                        child: ComicCard(
                          comic: rel,
                          onTap: () => context.push('/album/${rel.id}'),
                        ),
                      );
                    },
                  ),
                ),
              ],
              const SizedBox(height: 28),
              _SectionTitle(
                title: '评论区',
                trailing: '$_commentTotal 条',
              ),
              const SizedBox(height: 10),
              if (_replyTarget != null)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Row(
                    children: [
                      Flexible(
                        child: Text(
                          '回复 ${_replyTarget!.displayAuthor}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 12.5,
                            color: theme.colorScheme.primary,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      TextButton(
                        onPressed: () => setState(() => _replyTarget = null),
                        child: const Text('取消'),
                      ),
                    ],
                  ),
                ),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _commentController,
                      decoration: const InputDecoration(
                        hintText: '写评论...',
                      ),
                      onSubmitted: (_) => _sendComment(),
                    ),
                  ),
                  const SizedBox(width: 8),
                  FilledButton(
                    onPressed: _sendComment,
                    child: const Text('发送'),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              if (_comments.isEmpty && !_commentsLoading)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 20),
                  child: Center(
                    child: Text(
                      '暂无评论',
                      style: TextStyle(
                        fontSize: 13,
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                )
              else
                ..._comments.map(
                  (c) => _CommentTile(
                    item: c,
                    onReply: () => setState(() => _replyTarget = c),
                  ),
                ),
              if (_commentsLoading)
                const Padding(
                  padding: EdgeInsets.all(16),
                  child: Center(
                    child: SizedBox(
                      width: 22,
                      height: 22,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                  ),
                )
              else if (_hasMoreComments)
                Center(
                  child: OutlinedButton(
                    onPressed: () => _loadComments(refresh: false),
                    child: const Text('加载更多评论'),
                  ),
                ),
              const SizedBox(height: 28),
            ],
          ),
        ),
      ),
    );
  }
}

class _ChapterCacheButton extends StatelessWidget {
  const _ChapterCacheButton({
    required this.chapterId,
    required this.cacheState,
    required this.onDownload,
  });

  final String chapterId;
  final OfflineCacheState cacheState;
  final VoidCallback onDownload;

  @override
  Widget build(BuildContext context) {
    final progress = cacheState.activeDownloads[chapterId];
    final cached = cacheState.chapters
        .any((c) => c.chapterId == chapterId && c.isComplete);
    if (progress != null) {
      return OutlinedButton.icon(
        onPressed: null,
        icon: const SizedBox(
          width: 14,
          height: 14,
          child: CircularProgressIndicator(strokeWidth: 1.8),
        ),
        label: Text('缓存中 ${progress.completed}/${progress.total}'),
      );
    }
    return OutlinedButton.icon(
      onPressed: cached ? null : onDownload,
      icon: Icon(
        cached ? Icons.download_done_rounded : Icons.download_outlined,
        size: 18,
      ),
      label: Text(cached ? '已缓存' : '缓存'),
    );
  }
}

class _MetaPill extends StatelessWidget {
  const _MetaPill({required this.icon, required this.text});

  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    final color = Theme.of(context).colorScheme.onSurfaceVariant;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 14, color: color),
        const SizedBox(width: 4),
        Text(
          text,
          style: TextStyle(
            fontSize: 12.5,
            color: color,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
      ],
    );
  }
}

class _SectionTitle extends StatelessWidget {
  const _SectionTitle({required this.title, this.trailing});

  final String title;
  final String? trailing;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Row(
      children: [
        Container(
          width: 3,
          height: 15,
          decoration: BoxDecoration(
            color: theme.colorScheme.primary,
            borderRadius: BorderRadius.circular(2),
          ),
        ),
        const SizedBox(width: 8),
        Text(
          title,
          style: TextStyle(
            fontSize: 15.5,
            fontWeight: FontWeight.w600,
            color: theme.colorScheme.onSurface,
          ),
        ),
        if (trailing != null) ...[
          const SizedBox(width: 8),
          Text(
            trailing!,
            style: TextStyle(
              fontSize: 12.5,
              color: theme.colorScheme.onSurfaceVariant,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ],
      ],
    );
  }
}

class _CommentTile extends StatelessWidget {
  const _CommentTile({required this.item, required this.onReply});

  final CommentItem item;
  final VoidCallback onReply;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: theme.colorScheme.surface,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: theme.colorScheme.outline),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Row(
                  children: [
                    Flexible(
                      child: Text(
                        item.displayAuthor.isNotEmpty
                            ? item.displayAuthor
                            : '匿名读者',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                          color: theme.colorScheme.onSurface,
                        ),
                      ),
                    ),
                    if (item.addTime.isNotEmpty) ...[
                      const SizedBox(width: 8),
                      Text(
                        item.addTime,
                        style: TextStyle(
                          fontSize: 11.5,
                          color: theme.colorScheme.onSurfaceVariant,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              TextButton(
                onPressed: onReply,
                style: TextButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                ),
                child: const Text('回复', style: TextStyle(fontSize: 12)),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            item.content,
            style: TextStyle(
              fontSize: 13.5,
              height: 1.5,
              color: theme.colorScheme.onSurface,
            ),
          ),
          if (item.replies.isNotEmpty) ...[
            const SizedBox(height: 8),
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: theme.colorScheme.surfaceContainerHighest,
                borderRadius: BorderRadius.circular(6),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: item.replies.map((r) {
                  return Padding(
                    padding: const EdgeInsets.only(bottom: 6),
                    child: RichText(
                      text: TextSpan(
                        style: TextStyle(
                          fontSize: 12.5,
                          height: 1.45,
                          color: theme.colorScheme.onSurface,
                        ),
                        children: [
                          TextSpan(
                            text: '${r.displayAuthor}: ',
                            style: TextStyle(
                              fontWeight: FontWeight.w600,
                              color: theme.colorScheme.primary,
                            ),
                          ),
                          TextSpan(text: r.content),
                        ],
                      ),
                    ),
                  );
                }).toList(),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
