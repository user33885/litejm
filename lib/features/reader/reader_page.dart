import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/providers.dart';
import '../../core/models/comic_models.dart';
import '../../core/models/json_parsers.dart';
import '../../core/models/user_models.dart';
import '../../core/network/image_scheduler.dart';
import '../../core/widgets/descrambled_image.dart';
import '../../core/widgets/state_views.dart';

class ReaderPage extends ConsumerStatefulWidget {
  const ReaderPage({
    super.key,
    required this.chapterId,
    required this.albumId,
    required this.albumTitle,
    required this.author,
    required this.chapterName,
    this.initialPage = 0,
  });

  final String chapterId;
  final String albumId;
  final String albumTitle;
  final String author;
  final String chapterName;
  final int initialPage;

  @override
  ConsumerState<ReaderPage> createState() => _ReaderPageState();
}

class _ReaderPageState extends ConsumerState<ReaderPage> {
  ChapterRead? _chapter;
  bool _loading = true;
  String? _error;

  late int _currentPage;
  bool _showOverlay = true;
  bool _isFromOfflineCache = false;

  late final PageController _pageController;
  final ScrollController _scrollController = ScrollController();
  final TransformationController _webtoonTransform = TransformationController();
  final FocusNode _focusNode = FocusNode();
  final Set<String> _prefetchingKeys = {};
  late final ReadingHistoryNotifier _historyNotifier;
  bool _isWebtoonZoomed = false;
  bool _isSinglePageZoomed = false;
  bool _suppressScrollSync = false;
  Timer? _saveDebounce;

  @override
  void initState() {
    super.initState();
    _historyNotifier = ref.read(readingHistoryProvider.notifier);
    _currentPage = widget.initialPage.clamp(0, 99999);
    _pageController = PageController(initialPage: _currentPage);
    _scrollController.addListener(_onWebtoonScroll);
    _webtoonTransform.addListener(_onWebtoonTransformChanged);
    _loadChapter();
  }

  @override
  void didUpdateWidget(covariant ReaderPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.chapterId != widget.chapterId) {
      _saveDebounce?.cancel();
      _persistHistoryNow();
      _webtoonTransform.value = Matrix4.identity();
      _isWebtoonZoomed = false;
      _isSinglePageZoomed = false;
      _suppressScrollSync = false;
      _currentPage = widget.initialPage.clamp(0, 99999);
      _loadChapter();
    }
  }

  @override
  void dispose() {
    _saveDebounce?.cancel();
    final item = _buildHistorySnapshot();
    if (item != null) {
      Future.microtask(() {
        if (_historyNotifier.mounted) {
          _historyNotifier.record(item);
        }
      });
    }
    _scrollController.removeListener(_onWebtoonScroll);
    _webtoonTransform.removeListener(_onWebtoonTransformChanged);
    _scrollController.dispose();
    _webtoonTransform.dispose();
    _pageController.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  void _onWebtoonTransformChanged() {
    final scale = _webtoonTransform.value.getMaxScaleOnAxis();
    final zoomed = scale > 1.02;
    if (zoomed != _isWebtoonZoomed && mounted) {
      setState(() => _isWebtoonZoomed = zoomed);
    }
  }

  void _toggleWebtoonDoubleTapZoom() {
    if (_isWebtoonZoomed) {
      _webtoonTransform.value = Matrix4.identity();
    } else {
      _webtoonTransform.value = Matrix4.diagonal3Values(2.0, 2.0, 1.0);
    }
  }

  Future<void> _loadChapter() async {
    setState(() {
      _loading = true;
      _error = null;
    });

    final cached = ref
        .read(offlineCacheProvider.notifier)
        .getCachedChapter(widget.chapterId);
    if (cached != null && cached.isComplete) {
      final offlineSeries = _resolveOfflineSeries(cached);
      final offlineChapter = ChapterRead(
        id: cached.chapterId,
        name: cached.chapterName,
        images: cached.images,
        scrambleId: cached.scrambleId,
        seriesId: cached.albumId,
        series: offlineSeries,
      );
      if (!mounted) return;
      setState(() {
        _chapter = offlineChapter;
        _isFromOfflineCache = true;
        _currentPage = _currentPage.clamp(
          0,
          offlineChapter.images.isEmpty ? 0 : offlineChapter.images.length - 1,
        );
        _loading = false;
      });
      _prefetchAhead(_currentPage);
      _scheduleSaveHistory();
      _syncReaderPosition(
        mode: ref.read(settingsProvider).readerMode,
        targetPage: _currentPage,
      );
      return;
    }

    try {
      final chapter =
          await ref.read(jmApiClientProvider).getChapterRead(widget.chapterId);
      if (!mounted) return;
      setState(() {
        _chapter = chapter;
        _isFromOfflineCache = false;
        _currentPage = _currentPage.clamp(
          0,
          chapter.images.isEmpty ? 0 : chapter.images.length - 1,
        );
        _loading = false;
      });
      _prefetchAhead(_currentPage);
      _scheduleSaveHistory();
      _syncReaderPosition(
        mode: ref.read(settingsProvider).readerMode,
        targetPage: _currentPage,
      );
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString();
        _loading = false;
      });
    }
  }

  List<AlbumEpisode> _resolveOfflineSeries(CachedChapterMeta cached) {
    final albumId =
        widget.albumId.isNotEmpty ? widget.albumId : cached.albumId;
    final snap =
        ref.read(localStoreProvider).loadApiSnapshot('album_$albumId');
    if (snap != null) {
      final detail = AlbumDetail.fromJson(JsonParsers.asMap(snap['payload']));
      if (detail.episodes.isNotEmpty) {
        return detail.episodes;
      }
    }

    final siblings = ref
        .read(offlineCacheProvider)
        .chapters
        .where((c) => c.albumId == cached.albumId && c.isComplete)
        .toList()
      ..sort((a, b) => a.savedAtMs.compareTo(b.savedAtMs));
    if (siblings.length <= 1) return const [];
    return AlbumEpisode.dedupeById([
      for (var i = 0; i < siblings.length; i++)
        AlbumEpisode(
          id: siblings[i].chapterId,
          sort: '${i + 1}',
          name: siblings[i].chapterName,
        ),
    ]);
  }

  void _syncReaderPosition({
    required ReaderMode mode,
    required int targetPage,
    int attempt = 0,
  }) {
    final chapter = _chapter;
    if (chapter == null || chapter.images.isEmpty) return;
    final clamped = targetPage.clamp(0, chapter.images.length - 1);

    if (mode == ReaderMode.singlePage) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted ||
            ref.read(settingsProvider).readerMode != ReaderMode.singlePage) {
          return;
        }
        if (_pageController.hasClients) {
          _pageController.jumpToPage(clamped);
        } else if (attempt < 3) {
          _syncReaderPosition(
            mode: mode,
            targetPage: clamped,
            attempt: attempt + 1,
          );
        }
      });
      return;
    }

    if (chapter.images.length <= 1) return;
    _suppressScrollSync = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted ||
          ref.read(settingsProvider).readerMode != ReaderMode.webtoon) {
        _suppressScrollSync = false;
        return;
      }
      if (!_scrollController.hasClients) {
        if (attempt < 3) {
          _syncReaderPosition(
            mode: mode,
            targetPage: clamped,
            attempt: attempt + 1,
          );
        } else {
          _suppressScrollSync = false;
        }
        return;
      }
      final maxExtent = _scrollController.position.maxScrollExtent;
      if (maxExtent <= 0 && clamped > 0 && attempt < 3) {
        _syncReaderPosition(
          mode: mode,
          targetPage: clamped,
          attempt: attempt + 1,
        );
        return;
      }
      final offset = maxExtent > 0
          ? (clamped / (chapter.images.length - 1)) * maxExtent
          : 0.0;
      _scrollController.jumpTo(offset.clamp(0.0, maxExtent));
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _suppressScrollSync = false;
      });
    });
  }

  void _onWebtoonScroll() {
    if (_suppressScrollSync) return;
    final chapter = _chapter;
    if (chapter == null || chapter.images.isEmpty) return;
    if (!_scrollController.hasClients) return;
    final maxExtent = _scrollController.position.maxScrollExtent;
    if (maxExtent <= 0) return;
    final ratio = (_scrollController.offset / maxExtent).clamp(0.0, 1.0);
    final estPage = (ratio * (chapter.images.length - 1)).round();
    if (estPage != _currentPage) {
      setState(() => _currentPage = estPage);
      _prefetchAhead(estPage);
      _scheduleSaveHistory();
    }
  }

  void _prefetchAhead(int fromPage) {
    final chapter = _chapter;
    if (chapter == null || chapter.images.isEmpty) return;
    final preloadCount = ref.read(settingsProvider).preloadCount;
    final cache = ref.read(imageByteCacheProvider);
    final api = ref.read(jmApiClientProvider);
    final pool = ref.read(decodedImagePoolProvider);

    final end = (fromPage + preloadCount).clamp(0, chapter.images.length - 1);
    for (var idx = fromPage + 1; idx <= end; idx++) {
      final name = chapter.images[idx];
      final key = 'photo_${chapter.id}_$name';
      final shouldWarmDecode = idx <= fromPage + 2;
      if (_prefetchingKeys.contains(key)) continue;
      _prefetchingKeys.add(key);

      () async {
        try {
          var bytes = await cache.read(key);
          if (bytes == null) {
            bytes = await api.downloadImageBytes(
              relativePath: '/media/photos/${chapter.id}/$name',
              priority: ImageLoadPriority.low,
            );
            await cache.write(key, bytes);
          }
          if (shouldWarmDecode && mounted) {
            await pool.warmDecode(
              photoId: chapter.id,
              imageName: name,
              scrambleId: chapter.scrambleId,
              bytes: bytes,
            );
          }
        } catch (_) {
        } finally {
          _prefetchingKeys.remove(key);
        }
      }();
    }
  }

  void _scheduleSaveHistory() {
    _saveDebounce?.cancel();
    _saveDebounce = Timer(const Duration(milliseconds: 500), _persistHistoryNow);
  }

  ReadingHistoryItem? _buildHistorySnapshot() {
    final chapter = _chapter;
    if (chapter == null || chapter.images.isEmpty) return null;
    final albumId = widget.albumId.isNotEmpty ? widget.albumId : chapter.id;
    final title = widget.albumTitle.isNotEmpty ? widget.albumTitle : chapter.name;
    final chapterName =
        widget.chapterName.isNotEmpty ? widget.chapterName : chapter.name;

    return ReadingHistoryItem(
      albumId: albumId,
      title: title,
      author: widget.author,
      chapterId: chapter.id,
      chapterName: chapterName,
      pageIndex: _currentPage,
      totalPages: chapter.images.length,
      updatedAtMs: DateTime.now().millisecondsSinceEpoch,
    );
  }

  void _persistHistoryNow() {
    final item = _buildHistorySnapshot();
    if (item != null) {
      _historyNotifier.record(item);
    }
  }

  void _jumpToPage(int target) {
    final chapter = _chapter;
    if (chapter == null || chapter.images.isEmpty) return;
    final clamped = target.clamp(0, chapter.images.length - 1);
    setState(() => _currentPage = clamped);
    _prefetchAhead(clamped);
    _scheduleSaveHistory();

    final mode = ref.read(settingsProvider).readerMode;
    if (mode == ReaderMode.singlePage) {
      if (_pageController.hasClients) {
        _pageController.jumpToPage(clamped);
      }
    } else {
      if (_scrollController.hasClients && chapter.images.length > 1) {
        _suppressScrollSync = true;
        final maxExtent = _scrollController.position.maxScrollExtent;
        final offset = (clamped / (chapter.images.length - 1)) * maxExtent;
        _scrollController.jumpTo(offset.clamp(0.0, maxExtent));
        WidgetsBinding.instance.addPostFrameCallback((_) {
          _suppressScrollSync = false;
        });
      }
    }
  }

  void _switchChapter(AlbumEpisode ep) {
    final query = Uri(
      queryParameters: {
        'albumId': widget.albumId,
        'albumTitle': widget.albumTitle,
        'author': widget.author,
        'chapterName': ep.displayTitle,
        'page': '0',
      },
    ).query;
    context.pushReplacement('/reader/${ep.id}?$query');
  }

  KeyEventResult _handleKeyEvent(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    final mode = ref.read(settingsProvider).readerMode;
    if (event.logicalKey == LogicalKeyboardKey.arrowRight) {
      _jumpToPage(_currentPage + 1);
      return KeyEventResult.handled;
    }
    if (event.logicalKey == LogicalKeyboardKey.arrowLeft) {
      _jumpToPage(_currentPage - 1);
      return KeyEventResult.handled;
    }
    if (mode == ReaderMode.webtoon && _scrollController.hasClients) {
      if (event.logicalKey == LogicalKeyboardKey.arrowDown ||
          event.logicalKey == LogicalKeyboardKey.space) {
        final next = (_scrollController.offset + 520)
            .clamp(0.0, _scrollController.position.maxScrollExtent);
        _scrollController.animateTo(
          next,
          duration: const Duration(milliseconds: 180),
          curve: Curves.easeOut,
        );
        return KeyEventResult.handled;
      }
      if (event.logicalKey == LogicalKeyboardKey.arrowUp) {
        final prev = (_scrollController.offset - 520)
            .clamp(0.0, _scrollController.position.maxScrollExtent);
        _scrollController.animateTo(
          prev,
          duration: const Duration(milliseconds: 180),
          curve: Curves.easeOut,
        );
        return KeyEventResult.handled;
      }
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    final settings = ref.watch(settingsProvider);
    final mode = settings.readerMode;
    final chapter = _chapter;

    final episodes = chapter?.series ?? const <AlbumEpisode>[];
    final currentEpIndex = episodes.indexWhere((e) => e.id == widget.chapterId);
    final prevEp = currentEpIndex > 0 ? episodes[currentEpIndex - 1] : null;
    final nextEp = (currentEpIndex >= 0 && currentEpIndex + 1 < episodes.length)
        ? episodes[currentEpIndex + 1]
        : null;

    return Focus(
      focusNode: _focusNode,
      autofocus: true,
      onKeyEvent: _handleKeyEvent,
      child: Scaffold(
        backgroundColor: const Color(0xFF0A0B0D),
        body: _loading
            ? const Center(child: CircularProgressIndicator(strokeWidth: 2))
            : _error != null || chapter == null
                ? ErrorStateView(
                    message: _error ?? '章节加载失败',
                    onRetry: _loadChapter,
                    secondaryLabel: '返回',
                    onSecondary: () => context.pop(),
                  )
                : chapter.images.isEmpty
                    ? EmptyStateView(
                        icon: Icons.image_not_supported_outlined,
                        title: '暂无图片',
                        actionLabel: '返回',
                        onAction: () => context.pop(),
                      )
                    : Stack(
                        children: [
                          GestureDetector(
                            behavior: HitTestBehavior.translucent,
                            onDoubleTap: mode == ReaderMode.webtoon
                                ? _toggleWebtoonDoubleTapZoom
                                : null,
                            onTapUp: (details) {
                              if (mode == ReaderMode.singlePage) {
                                final w = MediaQuery.sizeOf(context).width;
                                final dx = details.localPosition.dx;
                                if (dx < w * 0.28) {
                                  _jumpToPage(_currentPage - 1);
                                  return;
                                }
                                if (dx > w * 0.72) {
                                  _jumpToPage(_currentPage + 1);
                                  return;
                                }
                              }
                              setState(() => _showOverlay = !_showOverlay);
                            },
                            child: mode == ReaderMode.webtoon
                                ? _buildWebtoonReader(chapter)
                                : _buildSinglePageReader(chapter),
                          ),
                          if (!_showOverlay)
                            Positioned(
                              right: 12,
                              bottom: 12,
                              child: IgnorePointer(
                                child: Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 10,
                                    vertical: 4,
                                  ),
                                  decoration: BoxDecoration(
                                    color: Colors.black.withValues(alpha: 0.65),
                                    borderRadius: BorderRadius.circular(6),
                                  ),
                                  child: Text(
                                    '${_currentPage + 1} / ${chapter.images.length}',
                                    style: const TextStyle(
                                      color: Colors.white70,
                                      fontSize: 11.5,
                                      fontFeatures: [
                                        FontFeature.tabularFigures(),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          AnimatedPositioned(
                            duration: const Duration(milliseconds: 180),
                            top: _showOverlay ? 0 : -110,
                            left: 0,
                            right: 0,
                            child: _buildTopBar(context, chapter, mode),
                          ),
                          AnimatedPositioned(
                            duration: const Duration(milliseconds: 180),
                            bottom: _showOverlay ? 0 : -140,
                            left: 0,
                            right: 0,
                            child: _buildBottomBar(
                              context,
                              chapter,
                              mode,
                              prevEp: prevEp,
                              nextEp: nextEp,
                              episodes: episodes,
                            ),
                          ),
                        ],
                      ),
      ),
    );
  }

  Widget _buildWebtoonReader(ChapterRead chapter) {
    return InteractiveViewer(
      transformationController: _webtoonTransform,
      minScale: 1.0,
      maxScale: 3.0,
      panEnabled: _isWebtoonZoomed,
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 880),
          child: ListView.builder(
            controller: _scrollController,
            physics: _isWebtoonZoomed
                ? const NeverScrollableScrollPhysics()
                : const BouncingScrollPhysics(),
            padding: const EdgeInsets.symmetric(vertical: 4),
            scrollCacheExtent: const ScrollCacheExtent.pixels(1800),
            itemCount: chapter.images.length,
            itemBuilder: (context, index) {
              return DescrambledPageView(
                key: ValueKey('${chapter.id}_${chapter.images[index]}'),
                photoId: chapter.id,
                imageName: chapter.images[index],
                scrambleId: chapter.scrambleId,
                pageIndex: index,
                fitWidth: true,
              );
            },
          ),
        ),
      ),
    );
  }

  Widget _buildSinglePageReader(ChapterRead chapter) {
    return PageView.builder(
      controller: _pageController,
      physics: _isSinglePageZoomed
          ? const NeverScrollableScrollPhysics()
          : const PageScrollPhysics(),
      itemCount: chapter.images.length,
      onPageChanged: (index) {
        setState(() {
          _currentPage = index;
          _isSinglePageZoomed = false;
        });
        _prefetchAhead(index);
        _scheduleSaveHistory();
      },
      itemBuilder: (context, index) {
        return _ZoomableSinglePage(
          key: ValueKey('sp_zoom_${chapter.id}_${chapter.images[index]}'),
          onZoomChanged: (zoomed) {
            if (_isSinglePageZoomed != zoomed && mounted) {
              setState(() => _isSinglePageZoomed = zoomed);
            }
          },
          child: DescrambledPageView(
            key: ValueKey('sp_${chapter.id}_${chapter.images[index]}'),
            photoId: chapter.id,
            imageName: chapter.images[index],
            scrambleId: chapter.scrambleId,
            pageIndex: index,
            fitWidth: false,
          ),
        );
      },
    );
  }

  Widget _buildTopBar(
    BuildContext context,
    ChapterRead chapter,
    ReaderMode mode,
  ) {
    final title = widget.chapterName.isNotEmpty
        ? widget.chapterName
        : (chapter.name.isNotEmpty ? chapter.name : 'JM${chapter.id}');

    return Container(
      color: const Color(0xE6111318),
      child: SafeArea(
        bottom: false,
        child: SizedBox(
          height: 54,
          child: Row(
            children: [
              IconButton(
                onPressed: () => context.pop(),
                icon: const Icon(Icons.arrow_back_rounded, color: Colors.white),
              ),
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 14.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    Text(
                      '${_currentPage + 1} / ${chapter.images.length}${_isFromOfflineCache ? " · 离线" : ""}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Colors.white60,
                        fontSize: 11,
                        fontFeatures: [FontFeature.tabularFigures()],
                      ),
                    ),
                  ],
                ),
              ),
              TextButton.icon(
                onPressed: () {
                  final nextMode = mode == ReaderMode.webtoon
                      ? ReaderMode.singlePage
                      : ReaderMode.webtoon;
                  _webtoonTransform.value = Matrix4.identity();
                  setState(() {
                    _isWebtoonZoomed = false;
                    _isSinglePageZoomed = false;
                  });
                  ref.read(settingsProvider.notifier).setReaderMode(nextMode);
                  _syncReaderPosition(
                    mode: nextMode,
                    targetPage: _currentPage,
                  );
                },
                icon: Icon(
                  mode == ReaderMode.webtoon
                      ? Icons.view_day_outlined
                      : Icons.auto_stories_outlined,
                  size: 17,
                  color: Colors.white,
                ),
                label: Text(
                  mode == ReaderMode.webtoon ? '条漫' : '单页',
                  style: const TextStyle(color: Colors.white, fontSize: 12.5),
                ),
              ),
              const SizedBox(width: 6),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildBottomBar(
    BuildContext context,
    ChapterRead chapter,
    ReaderMode mode, {
    required AlbumEpisode? prevEp,
    required AlbumEpisode? nextEp,
    required List<AlbumEpisode> episodes,
  }) {
    final total = chapter.images.length;
    final sliderMax = (total - 1).clamp(1, 99999).toDouble();

    return Container(
      color: const Color(0xE6111318),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 6, 14, 10),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  Text(
                    '${_currentPage + 1}',
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 12.5,
                      fontFeatures: [FontFeature.tabularFigures()],
                    ),
                  ),
                  Expanded(
                    child: Slider(
                      value: _currentPage.toDouble().clamp(0, sliderMax),
                      min: 0,
                      max: sliderMax,
                      divisions: total > 1 ? total - 1 : 1,
                      onChanged:
                          total > 1 ? (v) => _jumpToPage(v.round()) : null,
                    ),
                  ),
                  Text(
                    '$total',
                    style: const TextStyle(
                      color: Colors.white70,
                      fontSize: 12.5,
                      fontFeatures: [FontFeature.tabularFigures()],
                    ),
                  ),
                ],
              ),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Flexible(
                    child: TextButton.icon(
                      onPressed:
                          prevEp == null ? null : () => _switchChapter(prevEp),
                      style: TextButton.styleFrom(
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                      ),
                      icon: const Icon(Icons.chevron_left_rounded, size: 18),
                      label: const Text(
                        '上一话',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 12.5),
                      ),
                    ),
                  ),
                  if (episodes.isNotEmpty)
                    Flexible(
                      child: TextButton.icon(
                        onPressed: () => _showChaptersSheet(context, episodes),
                        style: TextButton.styleFrom(
                          padding: const EdgeInsets.symmetric(horizontal: 8),
                        ),
                        icon: const Icon(Icons.list_rounded, size: 18),
                        label: Text(
                          '目录 (${episodes.length})',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 12.5),
                        ),
                      ),
                    ),
                  Flexible(
                    child: TextButton.icon(
                      onPressed:
                          nextEp == null ? null : () => _switchChapter(nextEp),
                      style: TextButton.styleFrom(
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                      ),
                      icon: const Icon(Icons.chevron_right_rounded, size: 18),
                      label: const Text(
                        '下一话',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 12.5),
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _showChaptersSheet(BuildContext context, List<AlbumEpisode> episodes) {
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (ctx) {
        return SafeArea(
          child: ListView.builder(
            itemCount: episodes.length,
            itemBuilder: (_, i) {
              final ep = episodes[i];
              final isCurrent = ep.id == widget.chapterId;
              return ListTile(
                dense: true,
                selected: isCurrent,
                title: Text(ep.displayTitle),
                trailing: isCurrent
                    ? const Icon(Icons.check_rounded, size: 18)
                    : null,
                onTap: () {
                  Navigator.of(ctx).pop();
                  if (!isCurrent) _switchChapter(ep);
                },
              );
            },
          ),
        );
      },
    );
  }
}

class _ZoomableSinglePage extends StatefulWidget {
  const _ZoomableSinglePage({
    super.key,
    required this.child,
    required this.onZoomChanged,
  });

  final Widget child;
  final ValueChanged<bool> onZoomChanged;

  @override
  State<_ZoomableSinglePage> createState() => _ZoomableSinglePageState();
}

class _ZoomableSinglePageState extends State<_ZoomableSinglePage> {
  final TransformationController _controller = TransformationController();
  bool _zoomed = false;

  @override
  void initState() {
    super.initState();
    _controller.addListener(_onChanged);
  }

  @override
  void dispose() {
    _controller.removeListener(_onChanged);
    _controller.dispose();
    super.dispose();
  }

  void _onChanged() {
    final nextZoomed = _controller.value.getMaxScaleOnAxis() > 1.02;
    if (nextZoomed != _zoomed) {
      setState(() => _zoomed = nextZoomed);
      widget.onZoomChanged(nextZoomed);
    }
  }

  void _toggleDoubleTapZoom() {
    if (_zoomed) {
      _controller.value = Matrix4.identity();
    } else {
      _controller.value = Matrix4.diagonal3Values(2.2, 2.2, 1.0);
    }
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onDoubleTap: _toggleDoubleTapZoom,
      child: InteractiveViewer(
        transformationController: _controller,
        minScale: 1.0,
        maxScale: 3.5,
        panEnabled: _zoomed,
        child: widget.child,
      ),
    );
  }
}
