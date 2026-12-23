/// Pure-Dart Cloudflare IP CIDR matcher and host classifier.
///
/// Works on both IO and Web targets without importing `dart:io`.
class CfCidr {
  const CfCidr._();

  /// Official Cloudflare IPv4 CIDRs (https://www.cloudflare.com/ips-v4).
  static const List<(int network, int maskBits)> _cfV4Cidrs = [
    (0xADF53000, 20), // 173.245.48.0/20
    (0x6715F400, 22), // 103.21.244.0/22
    (0x6716C800, 22), // 103.22.200.0/22
    (0x671F0400, 22), // 103.31.4.0/22
    (0x8D654000, 18), // 141.101.64.0/18
    (0x6CA2C000, 18), // 108.162.192.0/18
    (0xBE5DF000, 20), // 190.93.240.0/20
    (0xBC726000, 20), // 188.114.96.0/20
    (0xC5EAF000, 22), // 197.234.240.0/22
    (0xC6298000, 17), // 198.41.128.0/17
    (0xA29E0000, 15), // 162.158.0.0/15
    (0x68100000, 13), // 104.16.0.0/13
    (0x68180000, 14), // 104.24.0.0/14
    (0xAC400000, 13), // 172.64.0.0/13
    (0x83004800, 22), // 131.0.72.0/22
  ];

  /// Cloudflare Argo Tunnel / edge-ingress range that returns HTTP 403 for
  /// regular third-party Cloudflare zones and must never be used as an
  /// optimized Anycast endpoint.
  static const (int network, int maskBits) _tunnelOnlyV4Cidr = (0xC629C000, 20); // 198.41.192.0/20

  static const List<String> _cfV6Prefixes = [
    '2606:4700:',
    '2400:cb00:',
    '2803:f800:',
    '2405:b500:',
    '2405:8100:',
    '2a06:98c0:',
    '2a06:98c1:',
    '2a06:98c2:',
    '2a06:98c3:',
    '2a06:98c4:',
    '2a06:98c5:',
    '2a06:98c6:',
    '2a06:98c7:',
    '2c0f:f248:',
  ];

  static const List<String> _knownCloudflareSuffixes = [
    'jmdanjonproxy.vip',
    'jmdanjonproxy.xyz',
    'jmapiproxy1.cc',
    'jmapiproxy2.cc',
    'jmapiproxy3.cc',
    'jmapinodeudzn.net',
    'cdnutc.club',
    'cdnutc.cc',
    'cdngwc.net',
    'cdngwc.club',
    'cdngwc.cc',
    'cdnhjk.net',
    'litejm.top',
    'liteserver0721.top',
  ];

  static int? parseIpv4(String raw) {
    final parts = raw.trim().split('.');
    if (parts.length != 4) return null;
    var acc = 0;
    for (final p in parts) {
      if (p.isEmpty || p.length > 3) return null;
      final n = int.tryParse(p);
      if (n == null || n < 0 || n > 255) return null;
      acc = (acc << 8) | n;
    }
    return acc;
  }

  static bool _matchesV4Cidr(int ip, int network, int maskBits) {
    final shift = 32 - maskBits;
    final mask = maskBits == 0 ? 0 : (0xFFFFFFFF << shift) & 0xFFFFFFFF;
    return (ip & mask) == (network & mask);
  }

  static bool isCloudflareIp(String rawIp) {
    final ip = rawIp.trim().toLowerCase();
    if (ip.isEmpty) return false;
    final v4 = parseIpv4(ip);
    if (v4 != null) {
      for (final (net, bits) in _cfV4Cidrs) {
        if (_matchesV4Cidr(v4, net, bits)) return true;
      }
      return false;
    }
    if (ip.contains(':')) {
      for (final pfx in _cfV6Prefixes) {
        if (ip.startsWith(pfx)) return true;
      }
    }
    return false;
  }

  /// Returns true when [rawIp] is an official Cloudflare Anycast IP suitable
  /// for direct SNI-preserving HTTPS connections (excludes tunnel-only 198.41.192/20).
  static bool isSafeAnycastEndpoint(String rawIp) {
    final ip = rawIp.trim().toLowerCase();
    if (!isCloudflareIp(ip)) return false;
    final v4 = parseIpv4(ip);
    if (v4 != null &&
        _matchesV4Cidr(v4, _tunnelOnlyV4Cidr.$1, _tunnelOnlyV4Cidr.$2)) {
      return false;
    }
    return true;
  }

  static bool isKnownCloudflareHost(String rawHost) {
    final host = rawHost.trim().toLowerCase();
    if (host.isEmpty) return false;
    for (final suffix in _knownCloudflareSuffixes) {
      if (host == suffix || host.endsWith('.$suffix')) {
        return true;
      }
    }
    return false;
  }
}
