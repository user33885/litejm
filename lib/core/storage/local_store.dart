import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../models/json_parsers.dart';
import '../models/user_models.dart';

class LocalStore {
  LocalStore(this._prefs);

  final SharedPreferences _prefs;

  static const _kSettings = 'litejm_settings_v1';
  static const _kHistory = 'litejm_reading_history_v1';
  static const _kSearchHistory = 'litejm_search_history_v1';
  static const _kUserProfile = 'litejm_user_profile_v1';
  static const _kCookies = 'litejm_session_cookies_v1';
  static const _kCachedChapters = 'litejm_cached_chapters_v1';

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
}
