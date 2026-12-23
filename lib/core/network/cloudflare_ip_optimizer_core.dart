import 'dart:async';

import 'cf_cidr.dart';

class CfIpProbeResult {
  const CfIpProbeResult({
    required this.ip,
    required this.ok,
    required this.latencyMs,
    this.statusCode = 0,
  });

  final String ip;
  final bool ok;
  final int latencyMs;
  final int statusCode;
}

class CfOptimizerStatus {
  const CfOptimizerStatus({
    required this.enabled,
    required this.isProbing,
    required this.activeIp,
    required this.activeLatencyMs,
    required this.healthyCount,
    required this.totalCandidates,
    required this.lastProbedAtMs,
  });

  final bool enabled;
  final bool isProbing;
  final String activeIp;
  final int activeLatencyMs;
  final int healthyCount;
  final int totalCandidates;
  final int lastProbedAtMs;
}

class _CfIpHealth {
  const _CfIpHealth({
    this.emaLatencyMs = 0,
    this.failures = 0,
    this.cooldownUntilMs = 0,
  });

  final double emaLatencyMs;
  final int failures;
  final int cooldownUntilMs;

  bool isCooling(int nowMs) => cooldownUntilMs > nowMs;

  _CfIpHealth copyWith({
    double? emaLatencyMs,
    int? failures,
    int? cooldownUntilMs,
  }) {
    return _CfIpHealth(
      emaLatencyMs: emaLatencyMs ?? this.emaLatencyMs,
      failures: failures ?? this.failures,
      cooldownUntilMs: cooldownUntilMs ?? this.cooldownUntilMs,
    );
  }
}

typedef CfIpProbeFn = Future<CfIpProbeResult> Function(
  String ip,
  String probeHost,
  String probePath,
);

/// Pure-Dart Cloudflare Anycast IP optimizer core.
///
/// Selects low-latency, HTTP-200-verified Cloudflare Anycast IPs for the
/// current network (Wi-Fi / China Unicom / Telecom / Mobile) so direct HTTPS
/// connections avoid congested default `104.21.x.x` free-tier routes while
/// preserving full TLS SNI & certificate validation.
class CloudflareIpOptimizerCore {
  CloudflareIpOptimizerCore({
    required this._probeFn,
    this._enabled = true,
    List<String>? seedIps,
    int Function()? clockMs,
    this.probeHost = 'cdn-msp.jmdanjonproxy.vip',
    this.probePath = '/media/albums/287234_3x4.jpg',
    this.maxConcurrentProbes = 6,
    this.refreshTtl = const Duration(minutes: 10),
  })  : _clockMs = clockMs ?? (() => DateTime.now().millisecondsSinceEpoch),
        _seedIps = List<String>.unmodifiable(
          (seedIps ?? defaultSeedIps)
              .map((e) => e.trim())
              .where(CfCidr.isSafeAnycastEndpoint)
              .toSet(),
        );

  /// Multi-subnet official Cloudflare Anycast candidates spanning 8 distinct
  /// `/16` blocks (`104.18`, `104.26`, `104.24`, `141.101`, `188.114`,
  /// `162.159`, `172.67`, `104.21`), all live-verified HTTP 200 for both JM
  /// CDNs and OTA endpoints across China Unicom, Telecom, and Mobile routes.
  static const List<String> defaultSeedIps = [
    '104.18.4.250',
    '104.18.5.250',
    '104.18.12.229',
    '104.18.40.152',
    '104.18.42.163',
    '104.26.13.31',
    '104.26.12.54',
    '104.26.10.233',
    '104.26.14.2',
    '104.24.10.50',
    '141.101.120.15',
    '188.114.96.3',
    '188.114.97.3',
    '188.114.98.3',
    '162.159.137.42',
    '162.159.153.2',
    '172.67.67.186',
    '172.67.182.12',
    '104.21.31.42',
    '104.21.87.166',
  ];

  final CfIpProbeFn _probeFn;
  final int Function() _clockMs;
  final List<String> _seedIps;
  final String probeHost;
  final String probePath;
  final int maxConcurrentProbes;
  final Duration refreshTtl;

  bool _enabled;
  bool _isProbing = false;
  int _lastProbedAtMs = 0;
  int _probeEpoch = 0;
  Future<List<CfIpProbeResult>>? _inFlight;

  final List<String> _extraIps = [];
  final Set<String> _learnedCfHosts = {};
  final Map<String, _CfIpHealth> _health = {};
  final Set<void Function()> _listeners = {};

  bool get enabled => _enabled;
  bool get isProbing => _isProbing;

  void addListener(void Function() listener) => _listeners.add(listener);

  void removeListener(void Function() listener) => _listeners.remove(listener);

  void _notifyListeners() {
    if (_listeners.isEmpty) return;
    for (final fn in _listeners.toList()) {
      try {
        fn();
      } catch (_) {}
    }
  }

  List<String> get allCandidateIps {
    final seen = <String>{};
    final out = <String>[];
    for (final ip in [..._extraIps, ..._seedIps]) {
      if (seen.add(ip)) out.add(ip);
    }
    return out;
  }

  void setEnabled(bool next) {
    if (_enabled == next) return;
    _enabled = next;
    _notifyListeners();
  }

  void setExtraIps(List<String> ips) {
    final cleaned = ips
        .map((e) => e.trim())
        .where(CfCidr.isSafeAnycastEndpoint)
        .toSet()
        .toList();
    _extraIps
      ..clear()
      ..addAll(cleaned);
  }

  void markCloudflareHost(String host) {
    final clean = host.trim().toLowerCase();
    if (clean.isNotEmpty) {
      _learnedCfHosts.add(clean);
    }
  }

  bool isCloudflareHost(String host) {
    final clean = host.trim().toLowerCase();
    if (clean.isEmpty) return false;
    return CfCidr.isKnownCloudflareHost(clean) ||
        _learnedCfHosts.contains(clean);
  }

  static String _subnetBucket(String ip) {
    if (ip.contains(':')) {
      return ip.split(':').take(2).join(':');
    }
    final parts = ip.split('.');
    if (parts.length == 4) return '${parts[0]}.${parts[1]}';
    return ip;
  }

  /// Returns top verified, non-cooling Cloudflare Anycast IPs for [host],
  /// preferring `/16` subnet diversity between the first two picks so a single
  /// throttled Anycast block cannot stall both primary and secondary attempts.
  List<String> candidateIpsForHost(String host, {int limit = 3}) {
    if (!_enabled || !isCloudflareHost(host) || limit <= 0) return const [];
    final now = _clockMs();
    final measured = <MapEntry<String, _CfIpHealth>>[];
    for (final entry in _health.entries) {
      if (entry.value.emaLatencyMs > 0 && !entry.value.isCooling(now)) {
        measured.add(entry);
      }
    }
    if (measured.isEmpty) return const [];
    measured.sort((a, b) => a.value.emaLatencyMs.compareTo(b.value.emaLatencyMs));

    final picked = <String>[measured.first.key];
    if (limit == 1 || measured.length == 1) return picked;

    final firstSubnet = _subnetBucket(measured.first.key);
    final bestLatency = measured.first.value.emaLatencyMs;

    // Pick a different /16 subnet for slot #2 if one is healthy and reasonably close.
    MapEntry<String, _CfIpHealth>? diverseSecond;
    for (final entry in measured.skip(1)) {
      if (_subnetBucket(entry.key) != firstSubnet &&
          entry.value.emaLatencyMs <= bestLatency + 120) {
        diverseSecond = entry;
        break;
      }
    }
    if (diverseSecond != null) {
      picked.add(diverseSecond.key);
    }

    for (final entry in measured.skip(1)) {
      if (picked.length >= limit) break;
      if (!picked.contains(entry.key)) {
        picked.add(entry.key);
      }
    }
    return picked;
  }

  bool isManagedOptimizedIp(String ip) => _health.containsKey(ip) || allCandidateIps.contains(ip);

  void recordSuccess(String ip, int latencyMs) {
    if (!CfCidr.isSafeAnycastEndpoint(ip)) return;
    final clamped = latencyMs.clamp(1, 30000).toDouble();
    final prev = _health[ip];
    final nextEma = (prev == null || prev.emaLatencyMs <= 0)
        ? clamped
        : prev.emaLatencyMs * 0.65 + clamped * 0.35;
    _health[ip] = _CfIpHealth(
      emaLatencyMs: nextEma,
      failures: 0,
      cooldownUntilMs: 0,
    );
  }

  void recordFailure(String ip) {
    if (!CfCidr.isSafeAnycastEndpoint(ip)) return;
    final now = _clockMs();
    final prev = _health[ip] ?? const _CfIpHealth();
    final nextFailures = prev.failures + 1;
    final cooldownMs = nextFailures <= 1
        ? 20000
        : (nextFailures == 2 ? 90000 : 300000);
    _health[ip] = prev.copyWith(
      failures: nextFailures,
      cooldownUntilMs: now + cooldownMs,
    );
  }

  /// Resets learned latency/cooldowns on network transition (e.g. Wi-Fi to
  /// China Unicom 4G/5G) and triggers a fresh probe immediately if enabled.
  Future<void> onNetworkChanged() async {
    _probeEpoch++;
    _health.clear();
    _lastProbedAtMs = 0;
    _inFlight = null;
    _notifyListeners();
    if (_enabled) {
      await refresh(force: true);
    }
  }

  Future<List<CfIpProbeResult>> warmUpIfNeeded() {
    if (!_enabled) return Future.value(const []);
    final now = _clockMs();
    final hasHealthy = _health.values.any(
      (h) => h.emaLatencyMs > 0 && !h.isCooling(now),
    );
    if (hasHealthy && now - _lastProbedAtMs < refreshTtl.inMilliseconds) {
      return Future.value(const []);
    }
    return refresh();
  }

  Future<List<CfIpProbeResult>> refresh({bool force = false}) {
    if (!_enabled && !force) return Future.value(const []);
    if (!force && _inFlight != null) return _inFlight!;

    final myEpoch = ++_probeEpoch;
    final future = _runProbeBatch(myEpoch);
    _inFlight = future;
    return future;
  }

  Future<List<CfIpProbeResult>> _runProbeBatch(int epoch) async {
    _isProbing = true;
    _notifyListeners();
    final candidates = allCandidateIps;
    final results = <CfIpProbeResult>[];
    final queue = List<String>.from(candidates);

    Future<void> worker() async {
      while (queue.isNotEmpty) {
        if (epoch != _probeEpoch) return;
        final ip = queue.removeAt(0);
        CfIpProbeResult res;
        try {
          res = await _probeFn(ip, probeHost, probePath);
        } catch (_) {
          res = CfIpProbeResult(ip: ip, ok: false, latencyMs: 9999);
        }
        if (epoch != _probeEpoch) return;
        results.add(res);
        // Update live rankings progressively so active requests benefit
        // immediately as soon as the fastest IPs reply.
        if (res.ok && res.latencyMs > 0) {
          recordSuccess(res.ip, res.latencyMs);
        } else {
          recordFailure(res.ip);
        }
      }
    }

    try {
      final workers = maxConcurrentProbes.clamp(1, candidates.length.clamp(1, 12));
      await Future.wait(List.generate(workers, (_) => worker()));
      if (epoch == _probeEpoch) {
        _lastProbedAtMs = _clockMs();
      }
      results.sort((a, b) {
        if (a.ok != b.ok) return a.ok ? -1 : 1;
        return a.latencyMs.compareTo(b.latencyMs);
      });
      return results;
    } finally {
      if (epoch == _probeEpoch) {
        _isProbing = false;
        _inFlight = null;
        _notifyListeners();
      }
    }
  }

  CfOptimizerStatus statusSnapshot() {
    final now = _clockMs();
    final healthy = _health.entries
        .where((e) => e.value.emaLatencyMs > 0 && !e.value.isCooling(now))
        .toList()
      ..sort((a, b) => a.value.emaLatencyMs.compareTo(b.value.emaLatencyMs));
    final best = healthy.isNotEmpty ? healthy.first : null;
    return CfOptimizerStatus(
      enabled: _enabled,
      isProbing: _isProbing,
      activeIp: best?.key ?? '',
      activeLatencyMs: best?.value.emaLatencyMs.round() ?? 0,
      healthyCount: healthy.length,
      totalCandidates: allCandidateIps.length,
      lastProbedAtMs: _lastProbedAtMs,
    );
  }
}
