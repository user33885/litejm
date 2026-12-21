import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/providers.dart';

class HotAssetImage extends ConsumerWidget {
  const HotAssetImage({
    super.key,
    required this.assetKey,
    required this.fallbackAssetPath,
    this.width,
    this.height,
    this.fit = BoxFit.cover,
    this.errorBuilder,
  });

  final String assetKey;
  final String fallbackAssetPath;
  final double? width;
  final double? height;
  final BoxFit fit;
  final ImageErrorWidgetBuilder? errorBuilder;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final hotBytes = ref.watch(
      updateProvider.select((s) => s.hotAssetBytes[assetKey]),
    );
    if (hotBytes != null && hotBytes.isNotEmpty) {
      return Image.memory(
        hotBytes,
        width: width,
        height: height,
        fit: fit,
        gaplessPlayback: true,
        errorBuilder: (_, _, _) => Image.asset(
          fallbackAssetPath,
          width: width,
          height: height,
          fit: fit,
          errorBuilder: errorBuilder,
        ),
      );
    }
    return Image.asset(
      fallbackAssetPath,
      width: width,
      height: height,
      fit: fit,
      errorBuilder: errorBuilder,
    );
  }
}
