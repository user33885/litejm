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

  Uri? buildQueryUri(String host) {
    final encoded = Uri.encodeQueryComponent(host);
    return switch (this) {
      DohProvider.system => null,
      DohProvider.aliDns =>
        Uri.parse('https://223.5.5.5/resolve?name=$encoded&type=A'),
      DohProvider.dnsPod =>
        Uri.parse('https://1.12.12.12/resolve?name=$encoded&type=A'),
      DohProvider.cloudflare =>
        Uri.parse('https://1.1.1.1/dns-query?name=$encoded&type=A'),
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
    this.customQuery,
  });

  DohProvider _provider;
  final Duration ttl;
  final Future<List<InternetAddress>> Function(
    String host,
    DohProvider provider,
  )? customQuery;
  final Map<String, _DnsCacheEntry> _cache = {};
  final Map<String, Future<List<InternetAddress>>> _inFlight = {};
  int _consecutiveFailures = 0;
  int _backoffUntilMs = 0;

  DohProvider get provider => _provider;

  void setProvider(DohProvider next) {
    if (_provider != next) {
      _provider = next;
      _cache.clear();
      _consecutiveFailures = 0;
      _backoffUntilMs = 0;
    }
  }

  void clearCache() {
    _cache.clear();
    _consecutiveFailures = 0;
    _backoffUntilMs = 0;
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
    if (cached != null && cached.expiresAtMs > now && cached.addresses.isNotEmpty) {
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
          expiresAtMs: DateTime.now().millisecondsSinceEpoch + ttl.inMilliseconds,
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

    final uri = provider.buildQueryUri(host);
    if (uri == null) return const [];

    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 3);
    try {
      final req = await client.getUrl(uri).timeout(const Duration(seconds: 3));
      req.headers.set('Accept', 'application/dns-json');
      if (provider.tlsHost != null) {
        req.headers.set(HttpHeaders.hostHeader, provider.tlsHost!);
      }
      final resp = await req.close().timeout(const Duration(seconds: 3));
      if (resp.statusCode != 200) return const [];
      final body = await resp.transform(utf8.decoder).join();
      return parseDnsJsonResponse(body);
    } catch (_) {
      return const [];
    } finally {
      client.close(force: true);
    }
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
