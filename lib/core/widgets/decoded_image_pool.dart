import 'dart:collection';
import 'dart:typed_data';
import 'dart:ui' as ui;

import '../crypto/jm_scramble.dart';

class DecodedPageEntry {
  const DecodedPageEntry({
    required this.image,
    required this.slices,
  });

  final ui.Image image;
  final List<SliceMapping> slices;
}

/// Bounded LRU pool of pre-decoded [ui.Image] textures and descramble slice maps.
/// Callers always receive an independent [ui.Image.clone] handle so widget
/// disposal and LRU eviction never interfere with each other.
class DecodedImagePool {
  DecodedImagePool({this.maxEntries = 6});

  final int maxEntries;
  final LinkedHashMap<String, DecodedPageEntry> _entries = LinkedHashMap();
  final Map<String, Future<DecodedPageEntry?>> _inFlight = {};
  int _generation = 0;
  bool _disposed = false;

  int get length => _entries.length;

  static String buildKey(String photoId, String imageName, int scrambleId) =>
      'photo_${photoId}_${imageName}_$scrambleId';

  DecodedPageEntry? acquireClone(String key) {
    if (_disposed) return null;
    final entry = _entries.remove(key);
    if (entry == null) return null;
    // Refresh recency in LRU order.
    _entries[key] = entry;
    return DecodedPageEntry(
      image: entry.image.clone(),
      slices: entry.slices,
    );
  }

  Future<void> warmDecode({
    required String photoId,
    required String imageName,
    required int scrambleId,
    required Uint8List bytes,
  }) async {
    if (_disposed) return;
    final key = buildKey(photoId, imageName, scrambleId);
    if (_entries.containsKey(key)) return;
    await _decodeIntoPool(
      key: key,
      photoId: photoId,
      imageName: imageName,
      scrambleId: scrambleId,
      bytes: bytes,
    );
  }

  Future<DecodedPageEntry?> decodeAndAcquireClone({
    required String photoId,
    required String imageName,
    required int scrambleId,
    required Uint8List bytes,
  }) async {
    if (_disposed) return null;
    final key = buildKey(photoId, imageName, scrambleId);
    final hit = acquireClone(key);
    if (hit != null) return hit;

    final stored = await _decodeIntoPool(
      key: key,
      photoId: photoId,
      imageName: imageName,
      scrambleId: scrambleId,
      bytes: bytes,
    );
    if (_disposed || stored == null) return null;
    return acquireClone(key);
  }

  Future<DecodedPageEntry?> _decodeIntoPool({
    required String key,
    required String photoId,
    required String imageName,
    required int scrambleId,
    required Uint8List bytes,
  }) {
    final existing = _inFlight[key];
    if (existing != null) return existing;

    final gen = _generation;
    final future = () async {
      ui.Codec? codec;
      ui.Image? image;
      try {
        codec = await ui.instantiateImageCodec(bytes);
        final frame = await codec.getNextFrame();
        image = frame.image;
        codec.dispose();
        codec = null;

        if (_disposed || gen != _generation) {
          image.dispose();
          return null;
        }

        final photoInt = int.tryParse(photoId) ?? 0;
        final stem = JmScramble.extractFilenameStem(imageName);
        final numSlices = JmScramble.getScrambleNum(
          scrambleId: scrambleId,
          photoId: photoInt,
          filenameWithoutExt: stem,
        );
        final slices = JmScramble.computeSliceMappings(
          imageHeight: image.height,
          numSlices: numSlices,
        );

        final entry = DecodedPageEntry(image: image, slices: slices);
        final previous = _entries.remove(key);
        previous?.image.dispose();
        _entries[key] = entry;
        image = null;

        while (_entries.length > maxEntries) {
          final oldestKey = _entries.keys.first;
          final evicted = _entries.remove(oldestKey);
          evicted?.image.dispose();
        }
        return entry;
      } catch (_) {
        codec?.dispose();
        image?.dispose();
        return null;
      } finally {
        _inFlight.remove(key);
      }
    }();

    _inFlight[key] = future;
    return future;
  }

  void clear() {
    _generation++;
    for (final entry in _entries.values) {
      entry.image.dispose();
    }
    _entries.clear();
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    clear();
  }
}
