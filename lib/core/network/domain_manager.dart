import 'dart:async';
import 'dart:convert';

import '../crypto/jm_crypto.dart';
import 'jm_config.dart';
import 'jm_http_client.dart';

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
  }) {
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
    if (preferredApiDomain != null) {
      final clean = JmConfig.normalizeDomain(preferredApiDomain);
      if (JmConfig.isValidDomainHost(clean)) {
        _activeApiDomain = clean;
      }
    }
    if (preferredImageDomain != null) {
      final clean = JmConfig.normalizeDomain(preferredImageDomain);
      if (JmConfig.isValidDomainHost(clean)) {
        _activeImageDomain = clean;
      }
    }
  }

  final JmHttpClient httpClient;
  final List<String> _discoveredApiDomains = [];
  final List<String> _discoveredImageDomains = [];
  final List<String> _hotApiDomains = [];
  final List<String> _hotImageDomains = [];
  final List<String> _customApiDomains = [];
  final List<String> _customImageDomains = [];
  final List<String> _demotedApiDomains = [];
  final List<String> _demotedImageDomains = [];

  String _activeApiDomain = JmConfig.defaultApiDomains.first;
  String _activeImageDomain = JmConfig.defaultImageDomains.first;
  String _appVersion = JmConfig.defaultAppVersion;

  String get activeApiDomain => _activeApiDomain;
  String get activeImageDomain => _activeImageDomain;
  String get appVersion => _appVersion;

  List<String> get customApiDomains => List.unmodifiable(_customApiDomains);
  List<String> get customImageDomains => List.unmodifiable(_customImageDomains);

  List<String> get allApiDomains {
    final primary = <String>{
      _activeApiDomain,
      ..._customApiDomains,
      ..._hotApiDomains,
      ..._discoveredApiDomains,
      ...JmConfig.defaultApiDomains,
    }..removeWhere(_demotedApiDomains.contains);
    return [
      ...primary.where((d) => d.isNotEmpty),
      ..._demotedApiDomains.where((d) => d.isNotEmpty),
    ];
  }

  List<String> get allImageDomains {
    final primary = <String>{
      _activeImageDomain,
      ..._customImageDomains,
      ..._hotImageDomains,
      ..._discoveredImageDomains,
      ...JmConfig.defaultImageDomains,
    }..removeWhere(_demotedImageDomains.contains);
    return [
      ...primary.where((d) => d.isNotEmpty),
      ..._demotedImageDomains.where((d) => d.isNotEmpty),
    ];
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

  void demoteApiDomain(String domain) {
    final clean = JmConfig.normalizeDomain(domain);
    if (clean.isEmpty) return;
    _demotedApiDomains.remove(clean);
    _demotedApiDomains.add(clean);
    if (_activeApiDomain == clean) {
      final candidates = allApiDomains;
      if (candidates.isNotEmpty) {
        _activeApiDomain = candidates.first;
      }
    }
  }

  void demoteImageDomain(String domain) {
    final clean = JmConfig.normalizeDomain(domain);
    if (clean.isEmpty) return;
    _demotedImageDomains.remove(clean);
    _demotedImageDomains.add(clean);
    if (_activeImageDomain == clean) {
      final candidates = allImageDomains;
      if (candidates.isNotEmpty) {
        _activeImageDomain = candidates.first;
      }
    }
  }

  void setActiveApiDomain(String domain) {
    final clean = JmConfig.normalizeDomain(domain);
    if (clean.isNotEmpty) {
      _demotedApiDomains.remove(clean);
      _activeApiDomain = clean;
    }
  }

  void setActiveImageDomain(String domain) {
    final clean = JmConfig.normalizeDomain(domain);
    if (clean.isNotEmpty) {
      _demotedImageDomains.remove(clean);
      _activeImageDomain = clean;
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
    if (_activeImageDomain == JmConfig.defaultImageDomains.first) {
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
        final resp = await httpClient.getText(
          url,
          includeCookies: false,
        );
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

    results.sort((a, b) {
      if (a.ok != b.ok) return a.ok ? -1 : 1;
      return a.latencyMs.compareTo(b.latencyMs);
    });

    if (autoSelectFastest) {
      final fastest = results.where((r) => r.ok).firstOrNull;
      if (fastest != null) {
        setActiveApiDomain(fastest.domain);
        if (fastest.appVersion != null) {
          setAppVersion(fastest.appVersion!);
        }
        registerDiscoveredImageHost(fastest.discoveredImageHost);
      }
    }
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

    results.sort((a, b) {
      if (a.ok != b.ok) return a.ok ? -1 : 1;
      return a.latencyMs.compareTo(b.latencyMs);
    });

    if (autoSelectFastest) {
      final fastest = results.where((r) => r.ok).firstOrNull;
      if (fastest != null) {
        setActiveImageDomain(fastest.domain);
      }
    }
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
