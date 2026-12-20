import 'jm_crypto.dart';

class SliceMapping {
  const SliceMapping({
    required this.srcTop,
    required this.dstTop,
    required this.height,
  });

  final int srcTop;
  final int dstTop;
  final int height;

  @override
  bool operator ==(Object other) =>
      other is SliceMapping &&
      other.srcTop == srcTop &&
      other.dstTop == dstTop &&
      other.height == height;

  @override
  int get hashCode => Object.hash(srcTop, dstTop, height);

  @override
  String toString() =>
      'SliceMapping(srcTop: $srcTop, dstTop: $dstTop, height: $height)';
}

class JmScramble {
  const JmScramble._();

  static const int scramble220980 = 220980;
  static const int scramble268850 = 268850;
  static const int scramble421926 = 421926;

  /// Strips query params, path prefix, and file extension (e.g. `00001.webp` -> `00001`).
  static String extractFilenameStem(String imageNameOrUrl) {
    var clean = imageNameOrUrl.trim();
    final qIdx = clean.indexOf('?');
    if (qIdx != -1) {
      clean = clean.substring(0, qIdx);
    }
    final slashIdx = clean.lastIndexOf('/');
    if (slashIdx != -1) {
      clean = clean.substring(slashIdx + 1);
    }
    final dotIdx = clean.lastIndexOf('.');
    if (dotIdx > 0) {
      clean = clean.substring(0, dotIdx);
    }
    return clean;
  }

  /// Returns the number of vertical slices to unscramble. `0` means no descrambling needed.
  static int getScrambleNum({
    required int scrambleId,
    required int photoId,
    required String filenameWithoutExt,
  }) {
    if (photoId < scrambleId) {
      return 0;
    }
    if (photoId < scramble268850) {
      return 10;
    }
    final mod = photoId < scramble421926 ? 10 : 8;
    final digest = JmCrypto.md5Hex('$photoId$filenameWithoutExt');
    final lastCode = digest.codeUnitAt(digest.length - 1);
    return (lastCode % mod) * 2 + 2;
  }

  /// Computes exact non-overlapping source->destination vertical strip mappings
  /// for GPU Canvas rendering (`canvas.drawImageRect`) without re-encoding pixels.
  static List<SliceMapping> computeSliceMappings({
    required int imageHeight,
    required int numSlices,
  }) {
    if (imageHeight <= 0) {
      return const [];
    }
    if (numSlices <= 1 || imageHeight < numSlices) {
      return [SliceMapping(srcTop: 0, dstTop: 0, height: imageHeight)];
    }

    final over = imageHeight % numSlices;
    final baseMove = imageHeight ~/ numSlices;
    final mappings = <SliceMapping>[];

    for (var i = 0; i < numSlices; i++) {
      var move = baseMove;
      final srcTop = imageHeight - (baseMove * (i + 1)) - over;
      var dstTop = baseMove * i;

      if (i == 0) {
        move += over;
      } else {
        dstTop += over;
      }

      mappings.add(
        SliceMapping(
          srcTop: srcTop,
          dstTop: dstTop,
          height: move,
        ),
      );
    }
    return mappings;
  }
}
