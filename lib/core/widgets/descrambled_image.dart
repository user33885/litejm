import 'dart:ui' as ui;

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/providers.dart';
import '../crypto/jm_scramble.dart';
import '../network/image_scheduler.dart';
import 'decoded_image_pool.dart';

class DescrambledPageView extends ConsumerStatefulWidget {
  const DescrambledPageView({
    super.key,
    required this.photoId,
    required this.imageName,
    required this.scrambleId,
    required this.pageIndex,
    this.fitWidth = true,
  });

  final String photoId;
  final String imageName;
  final int scrambleId;
  final int pageIndex;
  final bool fitWidth;

  @override
  ConsumerState<DescrambledPageView> createState() =>
      _DescrambledPageViewState();
}

class _DescrambledPageViewState extends ConsumerState<DescrambledPageView> {
  ui.Image? _decodedImage;
  List<SliceMapping> _slices = const [];
  bool _loading = true;
  String? _error;
  CancelToken? _cancelToken;
  int _loadGen = 0;

  @override
  void initState() {
    super.initState();
    if (!_tryHydrateFromPool()) {
      _loadAndDecode();
    }
  }

  @override
  void didUpdateWidget(covariant DescrambledPageView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.photoId != widget.photoId ||
        oldWidget.imageName != widget.imageName ||
        oldWidget.scrambleId != widget.scrambleId) {
      _loadGen++;
      _cancelToken?.cancel();
      _disposeImage();
      if (_tryHydrateFromPool()) {
        setState(() {});
      } else {
        _loadAndDecode();
      }
    }
  }

  @override
  void dispose() {
    _loadGen++;
    _cancelToken?.cancel();
    _disposeImage();
    super.dispose();
  }

  void _disposeImage() {
    _decodedImage?.dispose();
    _decodedImage = null;
  }

  bool _tryHydrateFromPool() {
    final pool = ref.read(decodedImagePoolProvider);
    final key = DecodedImagePool.buildKey(
      widget.photoId,
      widget.imageName,
      widget.scrambleId,
    );
    final hit = pool.acquireClone(key);
    if (hit == null) return false;
    _disposeImage();
    _decodedImage = hit.image;
    _slices = hit.slices;
    _loading = false;
    _error = null;
    return true;
  }

  Future<void> _loadAndDecode() async {
    final gen = ++_loadGen;
    _cancelToken?.cancel();
    if (_tryHydrateFromPool()) {
      if (mounted) setState(() {});
      return;
    }

    setState(() {
      _loading = true;
      _error = null;
    });

    final cache = ref.read(imageByteCacheProvider);
    final api = ref.read(jmApiClientProvider);
    final pool = ref.read(decodedImagePoolProvider);
    final photoId = widget.photoId;
    final imageName = widget.imageName;
    final scrambleId = widget.scrambleId;
    final pageIndex = widget.pageIndex;
    final cacheKey = 'photo_${photoId}_$imageName';
    final token = CancelToken();
    _cancelToken = token;

    try {
      var bytes = await cache.read(cacheKey);
      if (!mounted || gen != _loadGen || token.isCancelled) return;
      if (bytes == null) {
        bytes = await api.downloadImageBytes(
          relativePath: '/media/photos/$photoId/$imageName',
          cancelToken: token,
          priority: ImageLoadPriority.high,
        );
        await cache.write(cacheKey, bytes);
      }
      if (!mounted || gen != _loadGen || token.isCancelled) return;

      final entry = await pool.decodeAndAcquireClone(
        photoId: photoId,
        imageName: imageName,
        scrambleId: scrambleId,
        bytes: bytes,
      );

      if (!mounted || gen != _loadGen || token.isCancelled) {
        entry?.image.dispose();
        return;
      }

      if (entry == null) {
        setState(() {
          _loading = false;
          _error = '第 ${pageIndex + 1} 页解码失败';
        });
        return;
      }

      _disposeImage();
      setState(() {
        _decodedImage = entry.image;
        _slices = entry.slices;
        _loading = false;
      });
    } catch (_) {
      if (!mounted || gen != _loadGen || token.isCancelled) return;
      setState(() {
        _loading = false;
        _error = '第 ${pageIndex + 1} 页加载失败';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    if (_decodedImage != null) {
      final img = _decodedImage!;
      final aspect = img.width > 0 && img.height > 0
          ? img.width / img.height
          : 0.7;

      final canvasWidget = AspectRatio(
        aspectRatio: aspect,
        child: RepaintBoundary(
          child: CustomPaint(
            painter: _DescrambledImagePainter(
              image: img,
              slices: _slices,
            ),
            isComplex: true,
            willChange: false,
          ),
        ),
      );

      if (widget.fitWidth) {
        return SizedBox(width: double.infinity, child: canvasWidget);
      }
      return Center(child: canvasWidget);
    }

    return Container(
      width: double.infinity,
      height: widget.fitWidth ? 460 : double.infinity,
      color: const Color(0xFF111216),
      alignment: Alignment.center,
      child: _loading
          ? Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  '${widget.pageIndex + 1}',
                  style: TextStyle(
                    fontSize: 28,
                    fontWeight: FontWeight.w300,
                    color: theme.colorScheme.onSurfaceVariant
                        .withValues(alpha: 0.45),
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
                const SizedBox(height: 12),
                SizedBox(
                  width: 22,
                  height: 22,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: theme.colorScheme.primary,
                  ),
                ),
              ],
            )
          : Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.broken_image_outlined,
                  size: 28,
                  color: theme.colorScheme.onSurfaceVariant,
                ),
                const SizedBox(height: 8),
                Text(
                  _error ?? '图片加载失败',
                  style: TextStyle(
                    fontSize: 13,
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 10),
                OutlinedButton.icon(
                  onPressed: _loadAndDecode,
                  icon: const Icon(Icons.refresh_rounded, size: 16),
                  label: const Text('重试加载'),
                ),
              ],
            ),
    );
  }
}

class _DescrambledImagePainter extends CustomPainter {
  const _DescrambledImagePainter({
    required this.image,
    required this.slices,
  });

  final ui.Image image;
  final List<SliceMapping> slices;

  @override
  void paint(Canvas canvas, Size size) {
    if (image.width <= 0 || image.height <= 0 || size.isEmpty) return;

    final paint = Paint()
      ..isAntiAlias = false
      ..filterQuality = FilterQuality.medium;

    final scaleY = size.height / image.height;
    final imgW = image.width.toDouble();

    if (slices.length <= 1) {
      canvas.drawImageRect(
        image,
        Rect.fromLTWH(0, 0, imgW, image.height.toDouble()),
        Rect.fromLTWH(0, 0, size.width, size.height),
        paint,
      );
      return;
    }

    for (final s in slices) {
      final srcRect = Rect.fromLTWH(
        0,
        s.srcTop.toDouble(),
        imgW,
        s.height.toDouble(),
      );
      final dstTop = s.dstTop * scaleY;
      final isLastSlice = s.dstTop + s.height >= image.height;
      final dstBottom =
          (s.dstTop + s.height) * scaleY + (isLastSlice ? 0.0 : 0.5);
      final dstRect = Rect.fromLTRB(
        0,
        dstTop,
        size.width,
        dstBottom.clamp(dstTop, size.height),
      );
      canvas.drawImageRect(image, srcRect, dstRect, paint);
    }
  }

  @override
  bool shouldRepaint(covariant _DescrambledImagePainter oldDelegate) {
    return oldDelegate.image != image || oldDelegate.slices != slices;
  }
}
