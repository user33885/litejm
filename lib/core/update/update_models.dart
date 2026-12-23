import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import '../models/json_parsers.dart';

class UpdateDownloadAsset {
  const UpdateDownloadAsset({
    required this.url,
    this.fallbackUrls = const [],
    this.sha256 = '',
    this.size = 0,
  });

  final String url;
  final List<String> fallbackUrls;
  final String sha256;
  final int size;

  List<String> get allUrls => [
        if (url.isNotEmpty) url,
        ...fallbackUrls.where((u) => u.isNotEmpty && u != url),
      ];

  factory UpdateDownloadAsset.fromJson(Map<String, dynamic> json) {
    return UpdateDownloadAsset(
      url: JsonParsers.asString(json['url']),
      fallbackUrls: JsonParsers.asStringList(json['fallbackUrls']),
      sha256: JsonParsers.asString(json['sha256']).toLowerCase(),
      size: JsonParsers.asInt(json['size']),
    );
  }

  Map<String, dynamic> toJson() => {
        'url': url,
        'fallbackUrls': fallbackUrls,
        'sha256': sha256,
        'size': size,
      };
}

class HotAssetEntry {
  const HotAssetEntry({
    required this.key,
    required this.url,
    this.sha256 = '',
  });

  final String key;
  final String url;
  final String sha256;

  factory HotAssetEntry.fromJson(String key, Map<String, dynamic> json) {
    return HotAssetEntry(
      key: key,
      url: JsonParsers.asString(json['url']),
      sha256: JsonParsers.asString(json['sha256']).toLowerCase(),
    );
  }

  Map<String, dynamic> toJson() => {
        'url': url,
        'sha256': sha256,
      };
}

class RemoteNotice {
  const RemoteNotice({
    this.id = '',
    this.title = '',
    this.message = '',
  });

  final String id;
  final String title;
  final String message;

  bool get isActive => id.isNotEmpty && message.isNotEmpty;

  factory RemoteNotice.fromJson(Map<String, dynamic> json) {
    return RemoteNotice(
      id: JsonParsers.asString(json['id']),
      title: JsonParsers.asString(json['title']),
      message: JsonParsers.asString(json['message']),
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'message': message,
      };
}

class UiHotOverrides {
  const UiHotOverrides({
    this.brandTitle = '',
    this.searchHint = '',
    this.accentColorHex = '',
  });

  final String brandTitle;
  final String searchHint;
  final String accentColorHex;

  Color? get parsedAccentColor => parseHexColor(accentColorHex);

  static Color? parseHexColor(String raw) {
    final clean = raw.trim().replaceFirst('#', '');
    if (clean.length != 6 && clean.length != 8) return null;
    final val = int.tryParse(clean, radix: 16);
    if (val == null) return null;
    return Color(clean.length == 6 ? (0xFF000000 | val) : val);
  }

  factory UiHotOverrides.fromJson(Map<String, dynamic> json) {
    return UiHotOverrides(
      brandTitle: JsonParsers.asString(json['brandTitle']),
      searchHint: JsonParsers.asString(json['searchHint']),
      accentColorHex: JsonParsers.asString(json['accentColorHex']),
    );
  }

  Map<String, dynamic> toJson() => {
        'brandTitle': brandTitle,
        'searchHint': searchHint,
        'accentColorHex': accentColorHex,
      };
}

class HotConfigData {
  const HotConfigData({
    this.configVersion = 0,
    this.appVersionOverride = '',
    this.extraApiDomains = const [],
    this.extraImageDomains = const [],
    this.extraCloudflareIps = const [],
    this.notice = const RemoteNotice(),
    this.uiOverrides = const UiHotOverrides(),
    this.assets = const {},
  });

  final int configVersion;
  final String appVersionOverride;
  final List<String> extraApiDomains;
  final List<String> extraImageDomains;
  final List<String> extraCloudflareIps;
  final RemoteNotice notice;
  final UiHotOverrides uiOverrides;
  final Map<String, HotAssetEntry> assets;

  factory HotConfigData.fromJson(Map<String, dynamic> json) {
    final rawAssets = JsonParsers.asMap(json['assets']);
    final parsedAssets = <String, HotAssetEntry>{};
    for (final entry in rawAssets.entries) {
      final item = HotAssetEntry.fromJson(
        entry.key,
        JsonParsers.asMap(entry.value),
      );
      if (item.url.isNotEmpty) {
        parsedAssets[entry.key] = item;
      }
    }

    return HotConfigData(
      configVersion: JsonParsers.asInt(json['configVersion']),
      appVersionOverride: JsonParsers.asString(json['appVersionOverride']),
      extraApiDomains: JsonParsers.asStringList(json['extraApiDomains']),
      extraImageDomains: JsonParsers.asStringList(json['extraImageDomains']),
      extraCloudflareIps: JsonParsers.asStringList(json['extraCloudflareIps']),
      notice: RemoteNotice.fromJson(JsonParsers.asMap(json['notice'])),
      uiOverrides:
          UiHotOverrides.fromJson(JsonParsers.asMap(json['uiOverrides'])),
      assets: parsedAssets,
    );
  }

  Map<String, dynamic> toJson() => {
        'configVersion': configVersion,
        'appVersionOverride': appVersionOverride,
        'extraApiDomains': extraApiDomains,
        'extraImageDomains': extraImageDomains,
        'extraCloudflareIps': extraCloudflareIps,
        'notice': notice.toJson(),
        'uiOverrides': uiOverrides.toJson(),
        'assets': assets.map((k, v) => MapEntry(k, v.toJson())),
      };
}

class UpdateManifest {
  const UpdateManifest({
    required this.schemaVersion,
    required this.latestVersion,
    required this.buildNumber,
    this.minSupportedBuild = 1,
    this.forceUpdate = false,
    this.publishedAt = '',
    this.title = '',
    this.changelog = const [],
    this.downloads = const {},
    this.hotConfig = const HotConfigData(),
  });

  final int schemaVersion;
  final String latestVersion;
  final int buildNumber;
  final int minSupportedBuild;
  final bool forceUpdate;
  final String publishedAt;
  final String title;
  final List<String> changelog;
  final Map<String, UpdateDownloadAsset> downloads;
  final HotConfigData hotConfig;

  factory UpdateManifest.fromJson(Map<String, dynamic> json) {
    final rawDownloads = JsonParsers.asMap(json['downloads']);
    final parsedDownloads = <String, UpdateDownloadAsset>{};
    for (final entry in rawDownloads.entries) {
      final asset = UpdateDownloadAsset.fromJson(
        JsonParsers.asMap(entry.value),
      );
      if (asset.allUrls.isNotEmpty) {
        parsedDownloads[entry.key] = asset;
      }
    }

    return UpdateManifest(
      schemaVersion: JsonParsers.asInt(json['schemaVersion'], fallback: 1),
      latestVersion: JsonParsers.asString(json['latestVersion']),
      buildNumber: JsonParsers.asInt(json['buildNumber']),
      minSupportedBuild:
          JsonParsers.asInt(json['minSupportedBuild'], fallback: 1),
      forceUpdate: JsonParsers.asBool(json['forceUpdate']),
      publishedAt: JsonParsers.asString(json['publishedAt']),
      title: JsonParsers.asString(json['title']),
      changelog: JsonParsers.asStringList(json['changelog']),
      downloads: parsedDownloads,
      hotConfig: HotConfigData.fromJson(JsonParsers.asMap(json['hotConfig'])),
    );
  }
}

enum UpdateStage {
  idle,
  checking,
  available,
  upToDate,
  downloading,
  verifying,
  installing,
  restarting,
  permissionRequired,
  error,
}

class UpdateState {
  const UpdateState({
    this.stage = UpdateStage.idle,
    this.manifest,
    this.selectedAssetKey = '',
    this.selectedAsset,
    this.hasUpdate = false,
    this.downloadProgress = 0,
    this.receivedBytes = 0,
    this.totalBytes = 0,
    this.downloadedFilePath,
    this.hotConfig = const HotConfigData(),
    this.hotAssetBytes = const {},
    this.sourceHost = '',
    this.lastCheckedAtMs = 0,
    this.errorMessage,
    this.statusMessage,
    this.pendingPopupNonce = 0,
  });

  final UpdateStage stage;
  final UpdateManifest? manifest;
  final String selectedAssetKey;
  final UpdateDownloadAsset? selectedAsset;
  final bool hasUpdate;
  final double downloadProgress;
  final int receivedBytes;
  final int totalBytes;
  final String? downloadedFilePath;
  final HotConfigData hotConfig;
  final Map<String, Uint8List> hotAssetBytes;
  final String sourceHost;
  final int lastCheckedAtMs;
  final String? errorMessage;
  final String? statusMessage;
  final int pendingPopupNonce;

  bool get isBusy =>
      stage == UpdateStage.checking ||
      stage == UpdateStage.downloading ||
      stage == UpdateStage.verifying ||
      stage == UpdateStage.installing ||
      stage == UpdateStage.restarting;

  UpdateState copyWith({
    UpdateStage? stage,
    UpdateManifest? manifest,
    String? selectedAssetKey,
    UpdateDownloadAsset? selectedAsset,
    bool? hasUpdate,
    double? downloadProgress,
    int? receivedBytes,
    int? totalBytes,
    String? downloadedFilePath,
    bool clearDownloadedFile = false,
    HotConfigData? hotConfig,
    Map<String, Uint8List>? hotAssetBytes,
    String? sourceHost,
    int? lastCheckedAtMs,
    String? errorMessage,
    bool clearError = false,
    String? statusMessage,
    bool clearStatus = false,
    int? pendingPopupNonce,
  }) {
    return UpdateState(
      stage: stage ?? this.stage,
      manifest: manifest ?? this.manifest,
      selectedAssetKey: selectedAssetKey ?? this.selectedAssetKey,
      selectedAsset: selectedAsset ?? this.selectedAsset,
      hasUpdate: hasUpdate ?? this.hasUpdate,
      downloadProgress: downloadProgress ?? this.downloadProgress,
      receivedBytes: receivedBytes ?? this.receivedBytes,
      totalBytes: totalBytes ?? this.totalBytes,
      downloadedFilePath: clearDownloadedFile
          ? null
          : (downloadedFilePath ?? this.downloadedFilePath),
      hotConfig: hotConfig ?? this.hotConfig,
      hotAssetBytes: hotAssetBytes ?? this.hotAssetBytes,
      sourceHost: sourceHost ?? this.sourceHost,
      lastCheckedAtMs: lastCheckedAtMs ?? this.lastCheckedAtMs,
      errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
      statusMessage: clearStatus ? null : (statusMessage ?? this.statusMessage),
      pendingPopupNonce: pendingPopupNonce ?? this.pendingPopupNonce,
    );
  }
}
