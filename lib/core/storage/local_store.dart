import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../models/json_parsers.dart';
import '../models/user_models.dart';
import '../update/update_models.dart';

class LocalStore {
  LocalStore(this._prefs);

  final SharedPreferences _prefs;

  static const _kSettings = 'litejm_settings_v1';
  static const _kHistory = 'litejm_reading_history_v1';
  static const _kSearchHistory = 'litejm_search_history_v1';
  static const _kUserProfile = 'litejm_user_profile_v1';
  static const _kCookies = 'litejm_session_cookies_v1';
  static const _kCachedChapters = 'litejm_cached_chapters_v1';
  static const _kHotConfig = 'litejm_hot_config_v1';
  static const _kHotAssetHashes = 'litejm_hot_asset_hashes_v1';
  static const _kDismissedNoticeId = 'litejm_dismissed_notice_v1';
  static const _kNodeHealth = 'litejm_node_health_v1';
  static const _kApiSnapshotPrefix = 'litejm_snap_v1_';

  static Future<LocalStore> create() async {
    final prefs = await SharedPreferences.getInstance();
    return LocalStore(prefs);
  }

  AppSettingsData loadSettings() {
    final raw = _prefs.getString(_kSettings);
    if (raw == null || raw.isEmpty) return const AppSettingsData();
    try {
      return AppSettingsData.fromJson(
        JsonParsers.asMap(jsonDecode(raw)),
      );
    } catch (_) {
      return const AppSettingsData();
    }
  }

  Future<void> saveSettings(AppSettingsData settings) async {
    await _prefs.setString(_kSettings, jsonEncode(settings.toJson()));
  }

  List<ReadingHistoryItem> loadHistory() {
    final raw = _prefs.getString(_kHistory);
    if (raw == null || raw.isEmpty) return const [];
    try {
      final list = JsonParsers.asList(jsonDecode(raw));
      final items = list
          .map((e) => ReadingHistoryItem.fromJson(JsonParsers.asMap(e)))
          .where((e) => e.albumId.isNotEmpty)
          .toList();
      items.sort((a, b) => b.updatedAtMs.compareTo(a.updatedAtMs));
      return items;
    } catch (_) {
      return const [];
    }
  }

  Future<void> saveHistory(List<ReadingHistoryItem> items) async {
    final capped = items.take(200).map((e) => e.toJson()).toList();
    await _prefs.setString(_kHistory, jsonEncode(capped));
  }

  List<String> loadSearchHistory() {
    return _prefs.getStringList(_kSearchHistory) ?? const [];
  }

  Future<void> saveSearchHistory(List<String> terms) async {
    await _prefs.setStringList(_kSearchHistory, terms.take(24).toList());
  }

  UserProfile? loadUserProfile() {
    final raw = _prefs.getString(_kUserProfile);
    if (raw == null || raw.isEmpty) return null;
    try {
      final profile = UserProfile.fromLoginJson(
        JsonParsers.asMap(jsonDecode(raw)),
      );
      return profile.username.isNotEmpty ? profile : null;
    } catch (_) {
      return null;
    }
  }

  Future<void> saveUserProfile(UserProfile? profile) async {
    if (profile == null) {
      await _prefs.remove(_kUserProfile);
    } else {
      await _prefs.setString(_kUserProfile, jsonEncode(profile.toJson()));
    }
  }

  Map<String, String> loadSessionCookies() {
    final raw = _prefs.getString(_kCookies);
    if (raw == null || raw.isEmpty) return const {};
    try {
      final map = JsonParsers.asMap(jsonDecode(raw));
      return map.map((k, v) => MapEntry(k, v.toString()));
    } catch (_) {
      return const {};
    }
  }

  Future<void> saveSessionCookies(Map<String, String> cookies) async {
    if (cookies.isEmpty) {
      await _prefs.remove(_kCookies);
    } else {
      await _prefs.setString(_kCookies, jsonEncode(cookies));
    }
  }

  List<CachedChapterMeta> loadCachedChapters() {
    final raw = _prefs.getString(_kCachedChapters);
    if (raw == null || raw.isEmpty) return const [];
    try {
      return JsonParsers.asList(jsonDecode(raw))
          .map((e) => CachedChapterMeta.fromJson(JsonParsers.asMap(e)))
          .where((e) => e.chapterId.isNotEmpty)
          .toList();
    } catch (_) {
      return const [];
    }
  }

  Future<void> saveCachedChapters(List<CachedChapterMeta> items) async {
    await _prefs.setString(
      _kCachedChapters,
      jsonEncode(items.map((e) => e.toJson()).toList()),
    );
  }

  HotConfigData loadHotConfig() {
    final raw = _prefs.getString(_kHotConfig);
    if (raw == null || raw.isEmpty) return const HotConfigData();
    try {
      return HotConfigData.fromJson(JsonParsers.asMap(jsonDecode(raw)));
    } catch (_) {
      return const HotConfigData();
    }
  }

  Future<void> saveHotConfig(HotConfigData config) async {
    await _prefs.setString(_kHotConfig, jsonEncode(config.toJson()));
  }

  Map<String, String> loadHotAssetHashes() {
    final raw = _prefs.getString(_kHotAssetHashes);
    if (raw == null || raw.isEmpty) return const {};
    try {
      final map = JsonParsers.asMap(jsonDecode(raw));
      return map.map((k, v) => MapEntry(k, v.toString()));
    } catch (_) {
      return const {};
    }
  }

  Future<void> saveHotAssetHashes(Map<String, String> hashes) async {
    await _prefs.setString(_kHotAssetHashes, jsonEncode(hashes));
  }

  String loadDismissedNoticeId() {
    return _prefs.getString(_kDismissedNoticeId) ?? '';
  }

  Future<void> saveDismissedNoticeId(String noticeId) async {
    await _prefs.setString(_kDismissedNoticeId, noticeId);
  }

  Map<String, dynamic> loadNodeHealth() {
    final raw = _prefs.getString(_kNodeHealth);
    if (raw == null || raw.isEmpty) return const {};
    try {
      return JsonParsers.asMap(jsonDecode(raw));
    } catch (_) {
      return const {};
    }
  }

  Future<void> saveNodeHealth(Map<String, dynamic> healthMap) async {
    await _prefs.setString(_kNodeHealth, jsonEncode(healthMap));
  }

  Map<String, dynamic>? loadApiSnapshot(
    String key, {
    Duration maxAge = const Duration(hours: 12),
  }) {
    final raw = _prefs.getString('$_kApiSnapshotPrefix$key');
    if (raw == null || raw.isEmpty) return null;
    try {
      final decoded = JsonParsers.asMap(jsonDecode(raw));
      final savedAtMs = JsonParsers.asInt(decoded['savedAtMs']);
      if (savedAtMs > 0 &&
          DateTime.now().millisecondsSinceEpoch - savedAtMs >
              maxAge.inMilliseconds) {
        return null;
      }
      return decoded;
    } catch (_) {
      return null;
    }
  }

  static const _maxApiSnapshots = 40;

  Future<void> saveApiSnapshot(String key, Object payload) async {
    try {
      await _prefs.setString(
        '$_kApiSnapshotPrefix$key',
        jsonEncode({
          'savedAtMs': DateTime.now().millisecondsSinceEpoch,
          'payload': payload,
        }),
      );
      await _pruneOldSnapshots();
    } catch (_) {}
  }

  Future<void> _pruneOldSnapshots() async {
    final snapKeys = _prefs
        .getKeys()
        .where((k) => k.startsWith(_kApiSnapshotPrefix))
        .toList();
    if (snapKeys.length <= _maxApiSnapshots) return;

    final entries = <({String key, int savedAtMs})>[];
    for (final k in snapKeys) {
      var ts = 0;
      try {
        final raw = _prefs.getString(k);
        if (raw != null && raw.isNotEmpty) {
          ts = JsonParsers.asInt(JsonParsers.asMap(jsonDecode(raw))['savedAtMs']);
        }
      } catch (_) {}
      entries.add((key: k, savedAtMs: ts));
    }
    entries.sort((a, b) => a.savedAtMs.compareTo(b.savedAtMs));
    final toRemove = entries.length - _maxApiSnapshots;
    for (var i = 0; i < toRemove; i++) {
      await _prefs.remove(entries[i].key);
    }
  }

  Future<void> clearApiSnapshots() async {
    final snapKeys = _prefs
        .getKeys()
        .where((k) => k.startsWith(_kApiSnapshotPrefix))
        .toList();
    for (final k in snapKeys) {
      await _prefs.remove(k);
    }
  }
}
