import 'dart:async';
import 'dart:convert';
import 'dart:io';

enum DohProvider {
  system,
  aliDns,
  dnsPod,
  cloudflare;

  String get label => switch (this) {
        DohProvider.system => '系统默认',
        DohProvider.aliDns => '阿里 DNS',
        DohProvider.dnsPod => '腾讯 DNS',
        DohProvider.cloudflare => 'Cloudflare',
      };

  Uri? buildQueryUri(String host, {String type = 'A'}) {
    final encoded = Uri.encodeQueryComponent(host);
    final cleanType = type.trim().toUpperCase() == 'AAAA' ? 'AAAA' : 'A';
    return switch (this) {
      DohProvider.system => null,
      DohProvider.aliDns =>
        Uri.parse('https://223.5.5.5/resolve?name=$encoded&type=$cleanType'),
      DohProvider.dnsPod =>
        Uri.parse('https://1.12.12.12/resolve?name=$encoded&type=$cleanType'),
      DohProvider.cloudflare =>
        Uri.parse('https://1.1.1.1/dns-query?name=$encoded&type=$cleanType'),
    };
  }

  String? get tlsHost => switch (this) {
        DohProvider.system => null,
        DohProvider.aliDns => 'dns.alidns.com',
        DohProvider.dnsPod => 'doh.pub',
        DohProvider.cloudflare => 'cloudflare-dns.com',
      };
}

class _DnsCacheEntry {
  const _DnsCacheEntry({required this.addresses, required this.expiresAtMs});

  final List<InternetAddress> addresses;
  final int expiresAtMs;
}

class DohResolver {
  DohResolver({
    this._provider = DohProvider.aliDns,
    this.ttl = const Duration(minutes: 5),
    this.includeIpv6 = true,
    this.customQuery,
  });

  DohProvider _provider;
  final Duration ttl;
  final bool includeIpv6;
  final Future<List<InternetAddress>> Function(
    String host,
    DohProvider provider,
  )? customQuery;
  final Map<String, _DnsCacheEntry> _cache = {};
  final Map<String, Future<List<InternetAddress>>> _inFlight = {};
  HttpClient? _sharedClient;
  int _consecutiveFailures = 0;
  int _backoffUntilMs = 0;

  DohProvider get provider => _provider;

  HttpClient _obtainClient() {
    return _sharedClient ??= (HttpClient()
      ..connectionTimeout = const Duration(milliseconds: 2600)
      ..idleTimeout = const Duration(seconds: 20)
      ..maxConnectionsPerHost = 4);
  }

  void _resetClient() {
    try {
      _sharedClient?.close(force: true);
    } catch (_) {}
    _sharedClient = null;
  }

  void setProvider(DohProvider next) {
    if (_provider != next) {
      _provider = next;
      _cache.clear();
      _consecutiveFailures = 0;
      _backoffUntilMs = 0;
      _resetClient();
    }
  }

  void clearCache({bool resetTransport = false}) {
    _cache.clear();
    _consecutiveFailures = 0;
    _backoffUntilMs = 0;
    if (resetTransport) {
      _resetClient();
    }
  }

  void dispose() {
    _cache.clear();
    _resetClient();
  }

  Future<List<InternetAddress>> resolve(String host) async {
    final clean = host.trim().toLowerCase();
    if (clean.isEmpty) return const [];

    final literal = InternetAddress.tryParse(clean);
    if (literal != null) return [literal];

    if (_provider == DohProvider.system) {
      return const [];
    }

    final now = DateTime.now().millisecondsSinceEpoch;
    final cached = _cache[clean];
    if (cached != null &&
        cached.expiresAtMs > now &&
        cached.addresses.isNotEmpty) {
      return cached.addresses;
    }

    if (_backoffUntilMs > now) {
      return const [];
    }

    final pending = _inFlight[clean];
    if (pending != null) return pending;

    final future = _resolveFresh(clean, _provider);
    _inFlight[clean] = future;
    try {
      final result = await future;
      if (result.isNotEmpty) {
        _consecutiveFailures = 0;
        _backoffUntilMs = 0;
        _cache[clean] = _DnsCacheEntry(
          addresses: result,
          expiresAtMs:
              DateTime.now().millisecondsSinceEpoch + ttl.inMilliseconds,
        );
      } else {
        _consecutiveFailures++;
        if (_consecutiveFailures >= 2) {
          _backoffUntilMs = DateTime.now().millisecondsSinceEpoch +
              const Duration(seconds: 60).inMilliseconds;
        }
      }
      return result;
    } finally {
      _inFlight.remove(clean);
    }
  }

  Future<List<InternetAddress>> _resolveFresh(
    String host,
    DohProvider provider,
  ) async {
    if (customQuery != null) {
      try {
        return await customQuery!(host, provider);
      } catch (_) {
        return const [];
      }
    }

    if (!includeIpv6) {
      return _queryRecordType(host, provider, 'A');
    }

    // Query A (IPv4) and AAAA (IPv6) concurrently over the persistent DoH
    // client and interleave results so Happy Eyeballs can race both stacks
    // (crucial on China Unicom 4G/5G IPv6 networks).
    final results = await Future.wait([
      _queryRecordType(host, provider, 'A'),
      _queryRecordType(host, provider, 'AAAA'),
    ]);
    return interleaveDualStack(results[0], results[1]);
  }

  Future<List<InternetAddress>> _queryRecordType(
    String host,
    DohProvider provider,
    String recordType,
  ) async {
    final uri = provider.buildQueryUri(host, type: recordType);
    if (uri == null) return const [];

    try {
      final client = _obtainClient();
      final req = await client
          .getUrl(uri)
          .timeout(const Duration(milliseconds: 2600));
      req.headers.set('Accept', 'application/dns-json');
      if (provider.tlsHost != null) {
        req.headers.set(HttpHeaders.hostHeader, provider.tlsHost!);
      }
      final resp = await req.close().timeout(const Duration(milliseconds: 2600));
      if (resp.statusCode != 200) {
        await resp.drain<void>();
        return const [];
      }
      final body = await resp
          .transform(utf8.decoder)
          .join()
          .timeout(const Duration(milliseconds: 2600));
      return parseDnsJsonResponse(body);
    } catch (_) {
      return const [];
    }
  }

  /// Interleaves IPv4 and IPv6 addresses (`[v4_0, v6_0, v4_1, v6_1, ...]`)
  /// while deduplicating addresses.
  static List<InternetAddress> interleaveDualStack(
    List<InternetAddress> ipv4,
    List<InternetAddress> ipv6,
  ) {
    final out = <InternetAddress>[];
    final seen = <String>{};
    final maxLen = ipv4.length > ipv6.length ? ipv4.length : ipv6.length;
    for (var i = 0; i < maxLen; i++) {
      if (i < ipv4.length && seen.add(ipv4[i].address)) {
        out.add(ipv4[i]);
      }
      if (i < ipv6.length && seen.add(ipv6[i].address)) {
        out.add(ipv6[i]);
      }
    }
    return out;
  }

  static List<InternetAddress> parseDnsJsonResponse(String rawJson) {
    try {
      final decoded = jsonDecode(rawJson);
      if (decoded is! Map<String, dynamic>) return const [];
      final answers = decoded['Answer'];
      if (answers is! List) return const [];
      final out = <InternetAddress>[];
      for (final item in answers) {
        if (item is! Map) continue;
        final type = item['type'];
        final data = item['data']?.toString().trim() ?? '';
        if ((type == 1 || type == 28) && data.isNotEmpty) {
          final addr = InternetAddress.tryParse(data);
          if (addr != null &&
              !addr.isLoopback &&
              !addr.isLinkLocal &&
              !out.contains(addr)) {
            out.add(addr);
          }
        }
      }
      return out;
    } catch (_) {
      return const [];
    }
  }
}
