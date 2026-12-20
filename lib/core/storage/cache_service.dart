import 'dart:typed_data';

import 'cache_service_web.dart'
    if (dart.library.io) 'cache_service_io.dart' as impl;

abstract class ImageByteCache {
  Future<Uint8List?> read(String key);
  Future<void> write(String key, Uint8List bytes);
  Future<void> removeByPrefix(String prefix);
  Future<int> totalBytes();
  Future<void> clearAll();
  bool get isPersistentDisk;
}

ImageByteCache createImageByteCache() => impl.createPlatformCache();

String formatBytes(int bytes) {
  if (bytes < 1024) return '$bytes B';
  if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
  if (bytes < 1024 * 1024 * 1024) {
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }
  return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(2)} GB';
}
