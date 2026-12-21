import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'cache_service.dart';

ImageByteCache createPlatformCache() => _IoImageByteCache();

class _IoImageByteCache implements ImageByteCache {
  Directory? _cacheDir;
  final Map<String, Uint8List> _memCache = {};
  static const int _maxMemEntries = 60;

  @override
  bool get isPersistentDisk => true;

  Future<Directory> _ensureDir() async {
    if (_cacheDir != null) return _cacheDir!;
    final base = await getApplicationCacheDirectory();
    final dir = Directory(p.join(base.path, 'litejm_img_cache'));
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    _cacheDir = dir;
    return dir;
  }

  String _safeFileName(String key) {
    return key.replaceAll(RegExp(r'[^a-zA-Z0-9._-]'), '_');
  }

  void _rememberInMem(String key, Uint8List bytes) {
    _memCache.remove(key);
    if (_memCache.length >= _maxMemEntries) {
      _memCache.remove(_memCache.keys.first);
    }
    _memCache[key] = bytes;
  }

  @override
  Future<Uint8List?> read(String key) async {
    final mem = _memCache.remove(key);
    if (mem != null) {
      _memCache[key] = mem;
      return mem;
    }
    try {
      final dir = await _ensureDir();
      final file = File(p.join(dir.path, _safeFileName(key)));
      if (await file.exists()) {
        final bytes = await file.readAsBytes();
        if (bytes.isNotEmpty) {
          _rememberInMem(key, bytes);
          return bytes;
        }
      }
    } catch (_) {}
    return null;
  }

  @override
  Future<void> write(String key, Uint8List bytes) async {
    _rememberInMem(key, bytes);
    try {
      final dir = await _ensureDir();
      final file = File(p.join(dir.path, _safeFileName(key)));
      await file.writeAsBytes(bytes, flush: false);
    } catch (_) {}
  }

  @override
  Future<void> removeByPrefix(String prefix) async {
    final safePrefix = _safeFileName(prefix);
    _memCache.removeWhere((k, _) => k.startsWith(prefix));
    try {
      final dir = await _ensureDir();
      await for (final entity in dir.list()) {
        if (entity is File && p.basename(entity.path).startsWith(safePrefix)) {
          await entity.delete();
        }
      }
    } catch (_) {}
  }

  @override
  Future<int> totalBytes() async {
    try {
      final dir = await _ensureDir();
      var sum = 0;
      await for (final entity in dir.list()) {
        if (entity is File) {
          sum += await entity.length();
        }
      }
      return sum;
    } catch (_) {
      return 0;
    }
  }

  @override
  Future<void> clearAll() async {
    _memCache.clear();
    try {
      final dir = await _ensureDir();
      if (await dir.exists()) {
        await dir.delete(recursive: true);
        await dir.create(recursive: true);
      }
    } catch (_) {}
  }
}
