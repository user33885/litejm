import 'dart:typed_data';
import 'dart:ui';

import 'package:dio/dio.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers.dart';
import '../network/image_scheduler.dart';

class JmCoverImage extends ConsumerStatefulWidget {
  const JmCoverImage({
    super.key,
    required this.albumId,
    this.sizeSuffix = '_3x4',
    this.fit = BoxFit.cover,
    this.borderRadius = const BorderRadius.all(Radius.circular(8)),
  });

  final String albumId;
  final String sizeSuffix;
  final BoxFit fit;
  final BorderRadius borderRadius;

  @override
  ConsumerState<JmCoverImage> createState() => _JmCoverImageState();
}

class _JmCoverImageState extends ConsumerState<JmCoverImage> {
  Uint8List? _bytes;
  bool _failed = false;
  CancelToken? _cancelToken;
  int _loadGen = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(covariant JmCoverImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.albumId != widget.albumId ||
        oldWidget.sizeSuffix != widget.sizeSuffix) {
      _loadGen++;
      _cancelToken?.cancel();
      _load();
    }
  }

  @override
  void dispose() {
    _loadGen++;
    _cancelToken?.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    final gen = ++_loadGen;
    _cancelToken?.cancel();
    if (widget.albumId.isEmpty) {
      if (mounted) {
        setState(() {
          _bytes = null;
          _failed = true;
        });
      }
      return;
    }

    setState(() {
      _bytes = null;
      _failed = false;
    });

    final cache = ref.read(imageByteCacheProvider);
    final api = ref.read(jmApiClientProvider);
    final albumId = widget.albumId;
    final sizeSuffix = widget.sizeSuffix;
    final cacheKey = 'cover_$albumId$sizeSuffix.jpg';

    final cached = await cache.read(cacheKey);
    if (!mounted || gen != _loadGen) return;
    if (cached != null) {
      setState(() {
        _bytes = cached;
      });
      return;
    }

    final token = CancelToken();
    _cancelToken = token;

    try {
      final bytes = await api.downloadImageBytes(
        relativePath: '/media/albums/$albumId$sizeSuffix.jpg',
        cancelToken: token,
        priority: ImageLoadPriority.normal,
      );
      await cache.write(cacheKey, bytes);
      if (!mounted || gen != _loadGen || token.isCancelled) return;
      setState(() {
        _bytes = bytes;
      });
    } catch (_) {
      if (!mounted || gen != _loadGen || token.isCancelled) return;
      setState(() {
        _failed = true;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final privacyBlur = ref.watch(
      settingsProvider.select((s) => s.privacyBlur),
    );
    final theme = Theme.of(context);

    Widget child;
    if (_bytes != null) {
      child = Image.memory(
        _bytes!,
        fit: widget.fit,
        gaplessPlayback: true,
        filterQuality: FilterQuality.medium,
        errorBuilder: (_, _, _) => _placeholder(theme, failed: true),
      );
      if (privacyBlur) {
        child = ImageFiltered(
          imageFilter: ImageFilter.blur(sigmaX: 14, sigmaY: 14),
          child: child,
        );
      }
    } else if (_failed) {
      child = _placeholder(theme, failed: true);
    } else {
      child = _placeholder(theme, failed: false);
    }

    return ClipRRect(
      borderRadius: widget.borderRadius,
      child: child,
    );
  }

  Widget _placeholder(ThemeData theme, {required bool failed}) {
    return Container(
      color: theme.colorScheme.surfaceContainerHighest,
      alignment: Alignment.center,
      child: failed
          ? IconButton(
              onPressed: _load,
              icon: Icon(
                Icons.refresh_rounded,
                size: 20,
                color: theme.colorScheme.onSurfaceVariant,
              ),
              tooltip: '重新加载封面',
            )
          : SizedBox(
              width: 18,
              height: 18,
              child: CircularProgressIndicator(
                strokeWidth: 1.8,
                color: theme.colorScheme.onSurfaceVariant.withValues(alpha: 0.5),
              ),
            ),
    );
  }
}
