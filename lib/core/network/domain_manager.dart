import 'dart:async';
import 'dart:convert';

import '../crypto/jm_crypto.dart';
import '../models/json_parsers.dart';
import 'jm_config.dart';
import 'jm_http_client.dart';

class NodeHealth {
  const NodeHealth({
    this.emaLatencyMs = 0,
    this.consecutiveFailures = 0,
    this.cooldownUntilMs = 0,
    this.lastSuccessMs = 0,
  });

  final double emaLatencyMs;
  final int consecutiveFailures;
  final int cooldownUntilMs;
  final int lastSuccessMs;

  bool isInCooldown(int nowMs) => cooldownUntilMs > nowMs;

  NodeHealth copyWith({
    double? emaLatencyMs,
    int? consecutiveFailures,
    int? cooldownUntilMs,
    int? lastSuccessMs,
  }) {
    return NodeHealth(
      emaLatencyMs: emaLatencyMs ?? this.emaLatencyMs,
      consecutiveFailures: consecutiveFailures ?? this.consecutiveFailures,
      cooldownUntilMs: cooldownUntilMs ?? this.cooldownUntilMs,
      lastSuccessMs: lastSuccessMs ?? this.lastSuccessMs,
    );
  }

  Map<String, dynamic> toJson() => {
        'emaLatencyMs': emaLatencyMs.round(),
        'consecutiveFailures': consecutiveFailures,
        'cooldownUntilMs': cooldownUntilMs,
        'lastSuccessMs': lastSuccessMs,
      };

  factory NodeHealth.fromJson(Map<String, dynamic> json) {
    return NodeHealth(
      emaLatencyMs: JsonParsers.asInt(json['emaLatencyMs']).toDouble(),
      consecutiveFailures: JsonParsers.asInt(json['consecutiveFailures']),
      cooldownUntilMs: JsonParsers.asInt(json['cooldownUntilMs']),
      lastSuccessMs: JsonParsers.asInt(json['lastSuccessMs']),
    );
  }
}

class DomainProbeResult {
  const DomainProbeResult({
    required this.domain,
    required this.ok,
    required this.latencyMs,
    this.error,
    this.appVersion,
    this.discoveredImageHost,
  });

  final String domain;
  final bool ok;
  final int latencyMs;
  final String? error;
  final String? appVersion;
  final String? discoveredImageHost;
}

class DomainManager {
  DomainManager({
    required this.httpClient,
    List<String>? customApiDomains,
    List<String>? customImageDomains,
    String? preferredApiDomain,
    String? preferredImageDomain,
    String? customImageMirror,
    Map<String, dynamic>? initialHealth,
    this.onHealthChanged,
    int Function()? clockMs,
  }) : _clockMs = clockMs ?? (() => DateTime.now().millisecondsSinceEpoch) {
    if (customApiDomains != null) {
      _customApiDomains.addAll(
        customApiDomains
            .map(JmConfig.normalizeDomain)
            .where(JmConfig.isValidDomainHost),
      );
    }
    if (customImageDomains != null) {
      _customImageDomains.addAll(
        customImageDomains
            .map(JmConfig.normalizeDomain)
            .where(JmConfig.isValidDomainHost),
      );
    }
    if (customImageMirror != null) {
      final normalized = JmConfig.normalizeMirrorBaseUrl(customImageMirror);
      if (normalized != null) {
        _customImageMirror = normalized;
      }
    }
    if (initialHealth != null && initialHealth.isNotEmpty) {
      _loadHealthJson(initialHealth);
    }

    if (preferredApiDomain != null && preferredApiDomain.trim().isNotEmpty) {
      final clean = JmConfig.normalizeDomain(preferredApiDomain);
      if (JmConfig.isValidDomainHost(clean)) {
        _activeApiDomain = clean;
      }
    } else {
      final rankedApi = allApiDomains;
      if (rankedApi.isNotEmpty) {
        _activeApiDomain = rankedApi.first;
      }
    }

    if (preferredImageDomain != null &&
        preferredImageDomain.trim().isNotEmpty) {
      final clean = JmConfig.normalizeDomain(preferredImageDomain);
      if (JmConfig.isValidDomainHost(clean)) {
        _activeImageDomain = clean;
      }
    } else {
      final rankedImg = allImageDomains;
      if (rankedImg.isNotEmpty) {
        _activeImageDomain = rankedImg.first;
      }
    }
  }

  final JmHttpClient httpClient;
  final void Function(Map<String, dynamic> healthMap)? onHealthChanged;
  final int Function() _clockMs;

  final List<String> _discoveredApiDomains = [];
  final List<String> _discoveredImageDomains = [];
  final List<String> _hotApiDomains = [];
  final List<String> _hotImageDomains = [];
  final List<String> _customApiDomains = [];
  final List<String> _customImageDomains = [];
  final List<String> _demotedApiDomains = [];
  final List<String> _demotedImageDomains = [];

  final Map<String, Map<String, NodeHealth>> _apiHealthProfiles = {};
  final Map<String, Map<String, NodeHealth>> _imageHealthProfiles = {};
  String _currentProfile = 'default';

  Map<String, NodeHealth> get _apiHealth =>
      _apiHealthProfiles.putIfAbsent(_currentProfile, () => {});
  Map<String, NodeHealth> get _imageHealth =>
      _imageHealthProfiles.putIfAbsent(_currentProfile, () => {});

  String _activeApiDomain = JmConfig.defaultApiDomains.first;
  String _activeImageDomain = JmConfig.defaultImageDomains.first;
  String? _pinnedApiDomain;
  String? _pinnedImageDomain;
  String _appVersion = JmConfig.defaultAppVersion;
  String _customImageMirror = '';
  int _lastPersistEmitMs = 0;

  String get currentNetworkProfile => _currentProfile;
  String get activeApiDomain => _activeApiDomain;
  String get activeImageDomain => _activeImageDomain;
  String get appVersion => _appVersion;
  String get customImageMirror => _customImageMirror;

  void switchNetworkProfile(String profile) {
    final normalized = profile.trim().isEmpty ? 'default' : profile.trim();
    if (normalized == _currentProfile) return;
    _currentProfile = normalized;
    _demotedApiDomains.clear();
    _demotedImageDomains.clear();
    if (_pinnedApiDomain == null) {
      final rankedApi = allApiDomains;
      if (rankedApi.isNotEmpty) {
        _activeApiDomain = rankedApi.first;
      }
    }
    if (_pinnedImageDomain == null) {
      final rankedImg = allImageDomains;
      if (rankedImg.isNotEmpty) {
        _activeImageDomain = rankedImg.first;
      }
    }
  }

  List<String> get customApiDomains => List.unmodifiable(_customApiDomains);
  List<String> get customImageDomains => List.unmodifiable(_customImageDomains);

  NodeHealth? apiHealthFor(String domain) =>
      _apiHealth[JmConfig.normalizeDomain(domain)];

  NodeHealth? imageHealthFor(String domain) =>
      _imageHealth[JmConfig.normalizeDomain(domain)];

  List<String> get allApiDomains => _rankDomains(
        baseOrder: [
          _activeApiDomain,
          ..._customApiDomains,
          ..._hotApiDomains,
          ..._discoveredApiDomains,
          ...JmConfig.defaultApiDomains,
        ],
        demoted: _demotedApiDomains,
        healthMap: _apiHealth,
        pinned: _pinnedApiDomain,
      );

  List<String> get allImageDomains => _rankDomains(
        baseOrder: [
          _activeImageDomain,
          ..._customImageDomains,
          ..._hotImageDomains,
          ..._discoveredImageDomains,
          ...JmConfig.defaultImageDomains,
        ],
        demoted: _demotedImageDomains,
        healthMap: _imageHealth,
        pinned: _pinnedImageDomain,
      );

  List<String> _rankDomains({
    required List<String> baseOrder,
    required List<String> demoted,
    required Map<String, NodeHealth> healthMap,
    required String? pinned,
  }) {
    final now = _clockMs();
    final unique = <String>[];
    final seen = <String>{};
    for (final d in baseOrder) {
      if (d.isNotEmpty && seen.add(d)) {
        unique.add(d);
      }
    }
    for (final d in demoted) {
      if (d.isNotEmpty && seen.add(d)) {
        unique.add(d);
      }
    }

    final healthyMeasured = <String>[];
    final healthyUnmeasured = <String>[];
    final cooling = <String>[];

    bool isCooling(String d) {
      final h = healthMap[d];
      if (h != null && h.isInCooldown(now)) return true;
      if (h == null && demoted.contains(d)) return true;
      return false;
    }

    for (final d in unique) {
      if (isCooling(d)) {
        cooling.add(d);
      } else {
        final h = healthMap[d];
        if (h != null && h.emaLatencyMs > 0) {
          healthyMeasured.add(d);
        } else {
          healthyUnmeasured.add(d);
        }
      }
    }

    healthyMeasured.sort((a, b) {
      final la = healthMap[a]?.emaLatencyMs ?? 1e9;
      final lb = healthMap[b]?.emaLatencyMs ?? 1e9;
      return la.compareTo(lb);
    });

    // Preserve explicit demotion recency so the most recently failed host sits last.
    cooling.sort((a, b) {
      final ia = demoted.indexOf(a);
      final ib = demoted.indexOf(b);
      if (ia == -1 && ib == -1) {
        final ca = healthMap[a]?.cooldownUntilMs ?? 0;
        final cb = healthMap[b]?.cooldownUntilMs ?? 0;
        return ca.compareTo(cb);
      }
      if (ia == -1) return -1;
      if (ib == -1) return 1;
      return ia.compareTo(ib);
    });

    final result = <String>[
      ...healthyMeasured,
      ...healthyUnmeasured,
      ...cooling,
    ];

    if (pinned != null &&
        pinned.isNotEmpty &&
        !isCooling(pinned) &&
        result.remove(pinned)) {
      result.insert(0, pinned);
    }
    return result;
  }

  Map<String, dynamic> exportHealthJson() {
    final allBuckets = <String>{
      ..._apiHealthProfiles.keys,
      ..._imageHealthProfiles.keys,
    };
    return {
      'api': _apiHealth.map((k, v) => MapEntry(k, v.toJson())),
      'image': _imageHealth.map((k, v) => MapEntry(k, v.toJson())),
      'profiles': {
        for (final bucket in allBuckets)
          bucket: {
            'api': (_apiHealthProfiles[bucket] ?? const {})
                .map((k, v) => MapEntry(k, v.toJson())),
            'image': (_imageHealthProfiles[bucket] ?? const {})
                .map((k, v) => MapEntry(k, v.toJson())),
          },
      },
    };
  }

  void _loadHealthJson(Map<String, dynamic> raw) {
    final now = _clockMs();
    final maxStaleMs = const Duration(days: 7).inMilliseconds;

    void hydrate(Object? section, Map<String, NodeHealth> target) {
      final map = JsonParsers.asMap(section);
      for (final entry in map.entries) {
        final host = JmConfig.normalizeDomain(entry.key);
        if (!JmConfig.isValidDomainHost(host)) continue;
        final health = NodeHealth.fromJson(JsonParsers.asMap(entry.value));
        if (health.lastSuccessMs > 0 && now - health.lastSuccessMs > maxStaleMs) {
          continue;
        }
        // Clear stale cooldowns across app restarts; keep EMA latency rankings.
        target[host] = health.copyWith(
          consecutiveFailures: 0,
          cooldownUntilMs: 0,
        );
      }
    }

    final profilesRaw = JsonParsers.asMap(raw['profiles']);
    for (final entry in profilesRaw.entries) {
      final bucket = entry.key.trim();
      if (bucket.isEmpty) continue;
      final bucketMap = JsonParsers.asMap(entry.value);
      hydrate(
        bucketMap['api'],
        _apiHealthProfiles.putIfAbsent(bucket, () => {}),
      );
      hydrate(
        bucketMap['image'],
        _imageHealthProfiles.putIfAbsent(bucket, () => {}),
      );
    }

    if ((_apiHealthProfiles['default']?.isEmpty ?? true) && raw['api'] != null) {
      hydrate(
        raw['api'],
        _apiHealthProfiles.putIfAbsent('default', () => {}),
      );
    }
    if ((_imageHealthProfiles['default']?.isEmpty ?? true) &&
        raw['image'] != null) {
      hydrate(
        raw['image'],
        _imageHealthProfiles.putIfAbsent('default', () => {}),
      );
    }
  }

  void _emitHealthChanged({bool force = false}) {
    final cb = onHealthChanged;
    if (cb == null) return;
    final now = _clockMs();
    if (!force && now - _lastPersistEmitMs < 1500) return;
    _lastPersistEmitMs = now;
    cb(exportHealthJson());
  }

  static int _cooldownForFailures(int failures) {
    if (failures <= 1) return const Duration(seconds: 15).inMilliseconds;
    if (failures == 2) return const Duration(seconds: 60).inMilliseconds;
    return const Duration(seconds: 180).inMilliseconds;
  }

  void recordApiSuccess(String domain, int latencyMs) {
    final clean = JmConfig.normalizeDomain(domain);
    if (clean.isEmpty) return;
    final now = _clockMs();
    final clamped = latencyMs.clamp(1, 30000).toDouble();
    final prev = _apiHealth[clean];
    final nextEma = (prev == null || prev.emaLatencyMs <= 0)
        ? clamped
        : prev.emaLatencyMs * 0.65 + clamped * 0.35;
    _apiHealth[clean] = NodeHealth(
      emaLatencyMs: nextEma,
      consecutiveFailures: 0,
      cooldownUntilMs: 0,
      lastSuccessMs: now,
    );
    _demotedApiDomains.remove(clean);
    if (_pinnedApiDomain == null || _pinnedApiDomain == clean) {
      _activeApiDomain = clean;
    }
    _emitHealthChanged();
  }

  void recordApiFailure(String domain) {
    final clean = JmConfig.normalizeDomain(domain);
    if (clean.isEmpty) return;
    final now = _clockMs();
    final prev = _apiHealth[clean] ?? const NodeHealth();
    final nextFailures = prev.consecutiveFailures + 1;
    _apiHealth[clean] = prev.copyWith(
      consecutiveFailures: nextFailures,
      cooldownUntilMs: now + _cooldownForFailures(nextFailures),
    );
    _demotedApiDomains.remove(clean);
    _demotedApiDomains.add(clean);
    if (_activeApiDomain == clean) {
      final candidates = allApiDomains;
      if (candidates.isNotEmpty) {
        _activeApiDomain = candidates.first;
      }
    }
    _emitHealthChanged(force: true);
  }

  void recordImageSuccess(String domain, int latencyMs) {
    final clean = JmConfig.normalizeDomain(domain);
    if (clean.isEmpty) return;
    final now = _clockMs();
    final clamped = latencyMs.clamp(1, 30000).toDouble();
    final prev = _imageHealth[clean];
    final nextEma = (prev == null || prev.emaLatencyMs <= 0)
        ? clamped
        : prev.emaLatencyMs * 0.65 + clamped * 0.35;
    _imageHealth[clean] = NodeHealth(
      emaLatencyMs: nextEma,
      consecutiveFailures: 0,
      cooldownUntilMs: 0,
      lastSuccessMs: now,
    );
    _demotedImageDomains.remove(clean);
    if (_pinnedImageDomain == null || _pinnedImageDomain == clean) {
      _activeImageDomain = clean;
    }
    _emitHealthChanged();
  }

  void recordImageFailure(String domain) {
    final clean = JmConfig.normalizeDomain(domain);
    if (clean.isEmpty) return;
    final now = _clockMs();
    final prev = _imageHealth[clean] ?? const NodeHealth();
    final nextFailures = prev.consecutiveFailures + 1;
    _imageHealth[clean] = prev.copyWith(
      consecutiveFailures: nextFailures,
      cooldownUntilMs: now + _cooldownForFailures(nextFailures),
    );
    _demotedImageDomains.remove(clean);
    _demotedImageDomains.add(clean);
    if (_activeImageDomain == clean) {
      final candidates = allImageDomains;
      if (candidates.isNotEmpty) {
        _activeImageDomain = candidates.first;
      }
    }
    _emitHealthChanged(force: true);
  }

  bool setCustomImageMirror(String raw) {
    final normalized = JmConfig.normalizeMirrorBaseUrl(raw);
    if (normalized == null) return false;
    _customImageMirror = normalized;
    return true;
  }

  void applyHotConfig({
    List<String> extraApiDomains = const [],
    List<String> extraImageDomains = const [],
    String appVersionOverride = '',
  }) {
    _hotApiDomains
      ..clear()
      ..addAll(
        extraApiDomains
            .map(JmConfig.normalizeDomain)
            .where(JmConfig.isValidDomainHost),
      );
    _hotImageDomains
      ..clear()
      ..addAll(
        extraImageDomains
            .map(JmConfig.normalizeDomain)
            .where(JmConfig.isValidDomainHost),
      );
    if (appVersionOverride.trim().isNotEmpty) {
      setAppVersion(appVersionOverride.trim());
    }
  }

  void demoteApiDomain(String domain) => recordApiFailure(domain);

  void demoteImageDomain(String domain) => recordImageFailure(domain);

  void setActiveApiDomain(String domain, {bool manual = false}) {
    final clean = JmConfig.normalizeDomain(domain);
    if (clean.isEmpty) return;
    _demotedApiDomains.remove(clean);
    final prev = _apiHealth[clean];
    if (prev != null && prev.cooldownUntilMs > 0) {
      _apiHealth[clean] = prev.copyWith(
        consecutiveFailures: 0,
        cooldownUntilMs: 0,
      );
    }
    _activeApiDomain = clean;
    if (manual) {
      _pinnedApiDomain = clean;
    }
  }

  void setActiveImageDomain(String domain, {bool manual = false}) {
    final clean = JmConfig.normalizeDomain(domain);
    if (clean.isEmpty) return;
    _demotedImageDomains.remove(clean);
    final prev = _imageHealth[clean];
    if (prev != null && prev.cooldownUntilMs > 0) {
      _imageHealth[clean] = prev.copyWith(
        consecutiveFailures: 0,
        cooldownUntilMs: 0,
      );
    }
    _activeImageDomain = clean;
    if (manual) {
      _pinnedImageDomain = clean;
    }
  }

  void setAppVersion(String version) {
    final v = version.trim();
    if (v.isNotEmpty) {
      _appVersion = v;
    }
  }

  void registerDiscoveredImageHost(String? rawHost) {
    if (rawHost == null || rawHost.trim().isEmpty) return;
    final clean = JmConfig.normalizeDomain(rawHost);
    if (clean.isEmpty) return;
    if (!_discoveredImageDomains.contains(clean)) {
      _discoveredImageDomains.insert(0, clean);
    }
    if (_pinnedImageDomain == null &&
        _activeImageDomain == JmConfig.defaultImageDomains.first &&
        _imageHealth.isEmpty) {
      _activeImageDomain = clean;
    }
  }

  bool addCustomApiDomain(String rawDomain) {
    final clean = JmConfig.normalizeDomain(rawDomain);
    if (!JmConfig.isValidDomainHost(clean)) return false;
    if (!_customApiDomains.contains(clean)) {
      _customApiDomains.insert(0, clean);
    }
    return true;
  }

  void removeCustomApiDomain(String rawDomain) {
    final clean = JmConfig.normalizeDomain(rawDomain);
    _customApiDomains.remove(clean);
    _demotedApiDomains.remove(clean);
    _apiHealth.remove(clean);
    if (_pinnedApiDomain == clean) {
      _pinnedApiDomain = null;
    }
    if (_activeApiDomain == clean) {
      final remaining = allApiDomains.where((d) => d != clean).toList();
      _activeApiDomain = remaining.isNotEmpty
          ? remaining.first
          : JmConfig.defaultApiDomains.first;
    }
  }

  bool addCustomImageDomain(String rawDomain) {
    final clean = JmConfig.normalizeDomain(rawDomain);
    if (!JmConfig.isValidDomainHost(clean)) return false;
    if (!_customImageDomains.contains(clean)) {
      _customImageDomains.insert(0, clean);
    }
    return true;
  }

  void removeCustomImageDomain(String rawDomain) {
    final clean = JmConfig.normalizeDomain(rawDomain);
    _customImageDomains.remove(clean);
    _demotedImageDomains.remove(clean);
    _imageHealth.remove(clean);
    if (_pinnedImageDomain == clean) {
      _pinnedImageDomain = null;
    }
    if (_activeImageDomain == clean) {
      final remaining = allImageDomains.where((d) => d != clean).toList();
      _activeImageDomain = remaining.isNotEmpty
          ? remaining.first
          : JmConfig.defaultImageDomains.first;
    }
  }

  Future<List<String>> discoverApiDomains() async {
    for (final url in JmConfig.domainServerUrls) {
      try {
        final resp = await httpClient
            .getText(url, includeCookies: false)
            .timeout(const Duration(seconds: 5));
        if (resp.statusCode != 200 || resp.data == null || resp.data!.isEmpty) {
          continue;
        }
        final plain = JmCrypto.decodeRespData(
          resp.data!,
          '',
          secret: JmConfig.apiDomainServerSecret,
        );
        final decoded = jsonDecode(plain);
        if (decoded is! Map<String, dynamic>) continue;

        final collected = JmConfig.parseDiscoveredServerList(decoded);
        if (collected.isNotEmpty) {
          _discoveredApiDomains
            ..clear()
            ..addAll(collected);
          return collected;
        }
      } catch (_) {
        continue;
      }
    }
    return const [];
  }

  Future<List<DomainProbeResult>> probeApiDomains({
    bool autoSelectFastest = true,
  }) async {
    final targets = allApiDomains;
    final futures = targets.map(_probeSingleApiDomain).toList();
    final results = await Future.wait(futures);

    for (final r in results) {
      if (r.ok) {
        recordApiSuccess(r.domain, r.latencyMs);
      } else {
        recordApiFailure(r.domain);
      }
    }

    results.sort((a, b) {
      if (a.ok != b.ok) return a.ok ? -1 : 1;
      return a.latencyMs.compareTo(b.latencyMs);
    });

    if (autoSelectFastest) {
      final fastest = results.where((r) => r.ok).firstOrNull;
      if (fastest != null) {
        _pinnedApiDomain = null;
        setActiveApiDomain(fastest.domain);
        if (fastest.appVersion != null) {
          setAppVersion(fastest.appVersion!);
        }
        registerDiscoveredImageHost(fastest.discoveredImageHost);
      }
    }
    _emitHealthChanged(force: true);
    return results;
  }

  Future<DomainProbeResult> _probeSingleApiDomain(String domain) async {
    final sw = Stopwatch()..start();
    try {
      final ts = (DateTime.now().millisecondsSinceEpoch ~/ 1000).toString();
      final auth = JmCrypto.buildTokenHeaders(ts, version: _appVersion);
      final resp = await httpClient
          .getText(
            'https://$domain/setting',
            queryParameters: {'t': ts},
            headers: {
              'token': auth.token,
              'tokenparam': auth.tokenParam,
            },
            includeCookies: false,
          )
          .timeout(const Duration(seconds: 6));
      sw.stop();
      if (resp.statusCode != 200 || resp.data == null) {
        return DomainProbeResult(
          domain: domain,
          ok: false,
          latencyMs: sw.elapsedMilliseconds,
          error: 'HTTP ${resp.statusCode}',
        );
      }
      final wrapper = JmCrypto.extractJsonObject(resp.data!);
      if (wrapper['code'] != 200 || wrapper['data'] is! String) {
        return DomainProbeResult(
          domain: domain,
          ok: false,
          latencyMs: sw.elapsedMilliseconds,
          error: 'API code ${wrapper['code']}',
        );
      }
      final plain = JmCrypto.decodeRespData(wrapper['data'] as String, ts);
      final data = jsonDecode(plain);
      String? version;
      String? imgHost;
      if (data is Map<String, dynamic>) {
        version = data['jm3_version']?.toString();
        imgHost = data['img_host']?.toString();
      }
      return DomainProbeResult(
        domain: domain,
        ok: true,
        latencyMs: sw.elapsedMilliseconds,
        appVersion: version,
        discoveredImageHost: imgHost,
      );
    } catch (e) {
      sw.stop();
      return DomainProbeResult(
        domain: domain,
        ok: false,
        latencyMs: sw.elapsedMilliseconds,
        error: e.toString().split('\n').first,
      );
    }
  }

  Future<List<DomainProbeResult>> probeImageDomains({
    String sampleAlbumId = '287234',
    bool autoSelectFastest = true,
  }) async {
    final targets = allImageDomains;
    final futures = targets.map((d) => _probeSingleImageDomain(d, sampleAlbumId));
    final results = await Future.wait(futures);

    for (final r in results) {
      if (r.ok) {
        recordImageSuccess(r.domain, r.latencyMs);
      } else {
        recordImageFailure(r.domain);
      }
    }

    results.sort((a, b) {
      if (a.ok != b.ok) return a.ok ? -1 : 1;
      return a.latencyMs.compareTo(b.latencyMs);
    });

    if (autoSelectFastest) {
      final fastest = results.where((r) => r.ok).firstOrNull;
      if (fastest != null) {
        _pinnedImageDomain = null;
        setActiveImageDomain(fastest.domain);
      }
    }
    _emitHealthChanged(force: true);
    return results;
  }

  Future<DomainProbeResult> _probeSingleImageDomain(
    String domain,
    String sampleAlbumId,
  ) async {
    final sw = Stopwatch()..start();
    try {
      final url = JmConfig.buildCoverUrl(domain, sampleAlbumId);
      final resp = await httpClient
          .getBytes(
            url,
            headers: {
              'Accept': 'image/avif,image/webp,image/apng,image/*,*/*;q=0.8',
              'X-Requested-With': 'com.JMComic3.app',
              'Referer': 'https://$_activeApiDomain',
            },
          )
          .timeout(const Duration(seconds: 6));
      sw.stop();
      final bytes = resp.data?.length ?? 0;
      if (resp.statusCode == 200 && bytes > 500) {
        return DomainProbeResult(
          domain: domain,
          ok: true,
          latencyMs: sw.elapsedMilliseconds,
        );
      }
      return DomainProbeResult(
        domain: domain,
        ok: false,
        latencyMs: sw.elapsedMilliseconds,
        error: 'HTTP ${resp.statusCode} ($bytes B)',
      );
    } catch (e) {
      sw.stop();
      return DomainProbeResult(
        domain: domain,
        ok: false,
        latencyMs: sw.elapsedMilliseconds,
        error: e.toString().split('\n').first,
      );
    }
  }
}
