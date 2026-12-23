import 'comic_models.dart';
import 'json_parsers.dart';

class UserProfile {
  const UserProfile({
    required this.uid,
    required this.username,
    required this.email,
    required this.levelName,
    required this.level,
    required this.coin,
    required this.exp,
    required this.nextLevelExp,
    required this.expPercent,
    required this.albumFavorites,
    required this.albumFavoritesMax,
    required this.sessionCookieAvs,
  });

  final String uid;
  final String username;
  final String email;
  final String levelName;
  final int level;
  final int coin;
  final int exp;
  final int nextLevelExp;
  final int expPercent;
  final int albumFavorites;
  final int albumFavoritesMax;
  final String sessionCookieAvs;

  factory UserProfile.fromLoginJson(
    Map<String, dynamic> json, {
    String fallbackUsername = '',
  }) {
    return UserProfile(
      uid: JsonParsers.asString(json['uid']),
      username: JsonParsers.asString(
        json['username'],
        fallback: fallbackUsername,
      ),
      email: JsonParsers.asString(json['email']),
      levelName: JsonParsers.asString(json['level_name']),
      level: JsonParsers.asInt(json['level']),
      coin: JsonParsers.asInt(json['coin']),
      exp: JsonParsers.asInt(json['exp']),
      nextLevelExp: JsonParsers.asInt(json['nextLevelExp']),
      expPercent: JsonParsers.asInt(json['expPercent']),
      albumFavorites: JsonParsers.asInt(json['album_favorites']),
      albumFavoritesMax: JsonParsers.asInt(json['album_favorites_max']),
      sessionCookieAvs: JsonParsers.asString(json['s']),
    );
  }

  Map<String, dynamic> toJson() => {
        'uid': uid,
        'username': username,
        'email': email,
        'level_name': levelName,
        'level': level,
        'coin': coin,
        'exp': exp,
        'nextLevelExp': nextLevelExp,
        'expPercent': expPercent,
        'album_favorites': albumFavorites,
        'album_favorites_max': albumFavoritesMax,
        's': sessionCookieAvs,
      };
}

class FavoriteFolder {
  const FavoriteFolder({
    required this.id,
    required this.name,
  });

  final String id;
  final String name;

  factory FavoriteFolder.fromJson(Map<String, dynamic> json) {
    return FavoriteFolder(
      id: JsonParsers.asString(json['FID'] ?? json['fid'] ?? json['0']),
      name: JsonParsers.stripHtml(
        JsonParsers.asString(json['name'] ?? json['2']),
      ),
    );
  }
}

class FavoritePageResult {
  const FavoritePageResult({
    required this.items,
    required this.folders,
    required this.total,
    required this.count,
    required this.page,
    required this.hasMore,
  });

  final List<ComicSummary> items;
  final List<FavoriteFolder> folders;
  final int total;
  final int count;
  final int page;
  final bool hasMore;
}

class FavoriteToggleResult {
  const FavoriteToggleResult({
    required this.isFavorited,
    required this.message,
  });

  final bool isFavorited;
  final String message;
}

class DailyInfo {
  const DailyInfo({
    required this.dailyId,
    required this.threeDaysCoin,
    required this.sevenDaysCoin,
    required this.checkedInToday,
    required this.message,
  });

  final String dailyId;
  final String threeDaysCoin;
  final String sevenDaysCoin;
  final bool checkedInToday;
  final String message;
}

class DailyCheckResult {
  const DailyCheckResult({
    required this.alreadyCheckedIn,
    required this.message,
  });

  final bool alreadyCheckedIn;
  final String message;
}

class ApiActionResult {
  const ApiActionResult({
    required this.ok,
    required this.message,
  });

  final bool ok;
  final String message;
}

class ReadingHistoryItem {
  const ReadingHistoryItem({
    required this.albumId,
    required this.title,
    required this.author,
    required this.chapterId,
    required this.chapterName,
    required this.pageIndex,
    required this.totalPages,
    required this.updatedAtMs,
  });

  final String albumId;
  final String title;
  final String author;
  final String chapterId;
  final String chapterName;
  final int pageIndex;
  final int totalPages;
  final int updatedAtMs;

  double get progress =>
      totalPages > 0 ? ((pageIndex + 1) / totalPages).clamp(0.0, 1.0) : 0.0;

  factory ReadingHistoryItem.fromJson(Map<String, dynamic> json) {
    return ReadingHistoryItem(
      albumId: JsonParsers.asString(json['albumId']),
      title: JsonParsers.asString(json['title']),
      author: JsonParsers.asString(json['author']),
      chapterId: JsonParsers.asString(json['chapterId']),
      chapterName: JsonParsers.asString(json['chapterName']),
      pageIndex: JsonParsers.asInt(json['pageIndex']),
      totalPages: JsonParsers.asInt(json['totalPages']),
      updatedAtMs: JsonParsers.asInt(json['updatedAtMs']),
    );
  }

  Map<String, dynamic> toJson() => {
        'albumId': albumId,
        'title': title,
        'author': author,
        'chapterId': chapterId,
        'chapterName': chapterName,
        'pageIndex': pageIndex,
        'totalPages': totalPages,
        'updatedAtMs': updatedAtMs,
      };
}

class CachedChapterMeta {
  const CachedChapterMeta({
    required this.albumId,
    required this.albumTitle,
    required this.chapterId,
    required this.chapterName,
    required this.scrambleId,
    required this.images,
    required this.cachedCount,
    required this.totalBytes,
    required this.savedAtMs,
  });

  final String albumId;
  final String albumTitle;
  final String chapterId;
  final String chapterName;
  final int scrambleId;
  final List<String> images;
  final int cachedCount;
  final int totalBytes;
  final int savedAtMs;

  bool get isComplete => images.isNotEmpty && cachedCount >= images.length;

  factory CachedChapterMeta.fromJson(Map<String, dynamic> json) {
    return CachedChapterMeta(
      albumId: JsonParsers.asString(json['albumId']),
      albumTitle: JsonParsers.asString(json['albumTitle']),
      chapterId: JsonParsers.asString(json['chapterId']),
      chapterName: JsonParsers.asString(json['chapterName']),
      scrambleId: JsonParsers.asInt(json['scrambleId']),
      images: JsonParsers.asStringList(json['images']),
      cachedCount: JsonParsers.asInt(json['cachedCount']),
      totalBytes: JsonParsers.asInt(json['totalBytes']),
      savedAtMs: JsonParsers.asInt(json['savedAtMs']),
    );
  }

  Map<String, dynamic> toJson() => {
        'albumId': albumId,
        'albumTitle': albumTitle,
        'chapterId': chapterId,
        'chapterName': chapterName,
        'scrambleId': scrambleId,
        'images': images,
        'cachedCount': cachedCount,
        'totalBytes': totalBytes,
        'savedAtMs': savedAtMs,
      };
}

enum AppThemePreference { system, dark, light }

enum ReaderMode { webtoon, singlePage }

class AppSettingsData {
  const AppSettingsData({
    this.themePreference = AppThemePreference.dark,
    this.privacyBlur = false,
    this.readerMode = ReaderMode.webtoon,
    this.preloadCount = 4,
    this.proxyAddress = '',
    this.dohProvider = 'aliDns',
    this.cfOptimizeEnabled = true,
    this.customImageMirror = '',
    this.preferredApiDomain = '',
    this.preferredImageDomain = '',
    this.customApiDomains = const [],
    this.customImageDomains = const [],
    this.autoCheckUpdate = true,
    this.ignoredUpdateVersion = '',
  });

  final AppThemePreference themePreference;
  final bool privacyBlur;
  final ReaderMode readerMode;
  final int preloadCount;
  final String proxyAddress;
  final String dohProvider;
  final bool cfOptimizeEnabled;
  final String customImageMirror;
  final String preferredApiDomain;
  final String preferredImageDomain;
  final List<String> customApiDomains;
  final List<String> customImageDomains;
  final bool autoCheckUpdate;
  final String ignoredUpdateVersion;

  AppSettingsData copyWith({
    AppThemePreference? themePreference,
    bool? privacyBlur,
    ReaderMode? readerMode,
    int? preloadCount,
    String? proxyAddress,
    String? dohProvider,
    bool? cfOptimizeEnabled,
    String? customImageMirror,
    String? preferredApiDomain,
    String? preferredImageDomain,
    List<String>? customApiDomains,
    List<String>? customImageDomains,
    bool? autoCheckUpdate,
    String? ignoredUpdateVersion,
  }) {
    return AppSettingsData(
      themePreference: themePreference ?? this.themePreference,
      privacyBlur: privacyBlur ?? this.privacyBlur,
      readerMode: readerMode ?? this.readerMode,
      preloadCount: preloadCount ?? this.preloadCount,
      proxyAddress: proxyAddress ?? this.proxyAddress,
      dohProvider: dohProvider ?? this.dohProvider,
      cfOptimizeEnabled: cfOptimizeEnabled ?? this.cfOptimizeEnabled,
      customImageMirror: customImageMirror ?? this.customImageMirror,
      preferredApiDomain: preferredApiDomain ?? this.preferredApiDomain,
      preferredImageDomain: preferredImageDomain ?? this.preferredImageDomain,
      customApiDomains: customApiDomains ?? this.customApiDomains,
      customImageDomains: customImageDomains ?? this.customImageDomains,
      autoCheckUpdate: autoCheckUpdate ?? this.autoCheckUpdate,
      ignoredUpdateVersion: ignoredUpdateVersion ?? this.ignoredUpdateVersion,
    );
  }

  factory AppSettingsData.fromJson(Map<String, dynamic> json) {
    final themeStr = JsonParsers.asString(json['themePreference'], fallback: 'dark');
    final modeStr = JsonParsers.asString(json['readerMode'], fallback: 'webtoon');
    final rawDoh = JsonParsers.asString(json['dohProvider']).trim();
    final validDoh = const {'system', 'aliDns', 'dnsPod', 'cloudflare'}
            .contains(rawDoh)
        ? rawDoh
        : 'aliDns';
    return AppSettingsData(
      themePreference: AppThemePreference.values.firstWhere(
        (e) => e.name == themeStr,
        orElse: () => AppThemePreference.dark,
      ),
      privacyBlur: JsonParsers.asBool(json['privacyBlur'], fallback: false),
      readerMode: ReaderMode.values.firstWhere(
        (e) => e.name == modeStr,
        orElse: () => ReaderMode.webtoon,
      ),
      preloadCount: JsonParsers.asInt(json['preloadCount'], fallback: 4).clamp(1, 8),
      proxyAddress: JsonParsers.asString(json['proxyAddress']),
      dohProvider: validDoh,
      cfOptimizeEnabled:
          JsonParsers.asBool(json['cfOptimizeEnabled'], fallback: true),
      customImageMirror: JsonParsers.asString(json['customImageMirror']),
      preferredApiDomain: JsonParsers.asString(json['preferredApiDomain']),
      preferredImageDomain: JsonParsers.asString(json['preferredImageDomain']),
      customApiDomains: JsonParsers.asStringList(json['customApiDomains']),
      customImageDomains: JsonParsers.asStringList(json['customImageDomains']),
      autoCheckUpdate:
          JsonParsers.asBool(json['autoCheckUpdate'], fallback: true),
      ignoredUpdateVersion: JsonParsers.asString(json['ignoredUpdateVersion']),
    );
  }

  Map<String, dynamic> toJson() => {
        'themePreference': themePreference.name,
        'privacyBlur': privacyBlur,
        'readerMode': readerMode.name,
        'preloadCount': preloadCount,
        'proxyAddress': proxyAddress,
        'dohProvider': dohProvider,
        'cfOptimizeEnabled': cfOptimizeEnabled,
        'customImageMirror': customImageMirror,
        'preferredApiDomain': preferredApiDomain,
        'preferredImageDomain': preferredImageDomain,
        'customApiDomains': customApiDomains,
        'customImageDomains': customImageDomains,
        'autoCheckUpdate': autoCheckUpdate,
        'ignoredUpdateVersion': ignoredUpdateVersion,
      };
}
