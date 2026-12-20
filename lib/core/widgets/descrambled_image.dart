import 'dart:ui' as ui;

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/providers.dart';
import '../crypto/jm_scramble.dart';

/// Zero-reencode GPU Canvas descrambling renderer.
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

  @override
  void initState() {
    super.initState();
    _loadAndDecode();
  }

  @override
  void didUpdateWidget(covariant DescrambledPageView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.photoId != widget.photoId ||
        oldWidget.imageName != widget.imageName ||
        oldWidget.scrambleId != widget.scrambleId) {
      _cancelToken?.cancel();
      _disposeImage();
      _loadAndDecode();
    }
  }

  @override
  void dispose() {
    _cancelToken?.cancel();
    _disposeImage();
    super.dispose();
  }

  void _disposeImage() {
    _decodedImage?.dispose();
    _decodedImage = null;
  }

  Future<void> _loadAndDecode() async {
    setState(() {
      _loading = true;
      _error = null;
    });

    final cache = ref.read(imageByteCacheProvider);
    final api = ref.read(jmApiClientProvider);
    final cacheKey = 'photo_${widget.photoId}_${widget.imageName}';
    final token = CancelToken();
    _cancelToken = token;

    try {
      var bytes = await cache.read(cacheKey);
      if (bytes == null) {
        bytes = await api.downloadImageBytes(
          relativePath: '/media/photos/${widget.photoId}/${widget.imageName}',
          cancelToken: token,
        );
        await cache.write(cacheKey, bytes);
      }
      if (!mounted || token.isCancelled) return;

      final codec = await ui.instantiateImageCodec(bytes);
      final frame = await codec.getNextFrame();
      codec.dispose();

      if (!mounted || token.isCancelled) {
        frame.image.dispose();
        return;
      }

      final photoInt = int.tryParse(widget.photoId) ?? 0;
      final stem = JmScramble.extractFilenameStem(widget.imageName);
      final numSlices = JmScramble.getScrambleNum(
        scrambleId: widget.scrambleId,
        photoId: photoInt,
        filenameWithoutExt: stem,
      );
      final slices = JmScramble.computeSliceMappings(
        imageHeight: frame.image.height,
        numSlices: numSlices,
      );

      _disposeImage();
      setState(() {
        _decodedImage = frame.image;
        _slices = slices;
        _loading = false;
      });
    } catch (_) {
      if (!mounted || token.isCancelled) return;
      setState(() {
        _loading = false;
        _error = '第 ${widget.pageIndex + 1} 页加载失败';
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
      final dstBottom = (s.dstTop + s.height) * scaleY;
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
