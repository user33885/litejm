import 'dart:collection';
import 'dart:typed_data';

import 'cache_service.dart';

ImageByteCache createPlatformCache() => _WebMemoryByteCache();

class _WebMemoryByteCache implements ImageByteCache {
  final LinkedHashMap<String, Uint8List> _lru = LinkedHashMap();
  int _totalBytes = 0;
  static const int _maxBytes = 120 * 1024 * 1024; // 120 MB in-memory cap on Web.

  @override
  bool get isPersistentDisk => false;

  @override
  Future<Uint8List?> read(String key) async {
    final hit = _lru.remove(key);
    if (hit != null) {
      _lru[key] = hit;
    }
    return hit;
  }

  @override
  Future<void> write(String key, Uint8List bytes) async {
    final existing = _lru.remove(key);
    if (existing != null) {
      _totalBytes -= existing.length;
    }
    _lru[key] = bytes;
    _totalBytes += bytes.length;
    while (_totalBytes > _maxBytes && _lru.isNotEmpty) {
      final oldestKey = _lru.keys.first;
      final removed = _lru.remove(oldestKey);
      if (removed != null) {
        _totalBytes -= removed.length;
      }
    }
  }

  @override
  Future<void> removeByPrefix(String prefix) async {
    final keys = _lru.keys.where((k) => k.startsWith(prefix)).toList();
    for (final k in keys) {
      final removed = _lru.remove(k);
      if (removed != null) {
        _totalBytes -= removed.length;
      }
    }
  }

  @override
  Future<int> totalBytes() async => _totalBytes;

  @override
  Future<void> clearAll() async {
    _lru.clear();
    _totalBytes = 0;
  }
}
