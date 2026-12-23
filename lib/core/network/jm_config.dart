class JmConfig {
  const JmConfig._();

  static const String appTokenSecret = '185Hcomic3PAPP7R';
  static const String appTokenSecret2 = '18comicAPPContent';
  static const String appDataSecret = '185Hcomic3PAPP7R';
  static const String apiDomainServerSecret = 'diosfjckwpqpdfjkvnqQjsik';

  static const String defaultAppVersion = '2.1.15';
  static const int defaultScrambleId = 220980;

  static const String defaultUserAgent =
      'Mozilla/5.0 (Linux; Android 9; V1938CT Build/PQ3A.190705.11211812; wv) '
      'AppleWebKit/537.36 (KHTML, like Gecko) Version/4.0 '
      'Chrome/91.0.4472.114 Safari/537.36';

  static const List<String> domainServerUrls = [
    'https://rup4a04-c01.tos-ap-southeast-1.bytepluses.com/newsvr-2025.txt',
    'https://rup4a04-c02.tos-cn-hongkong.bytepluses.com/newsvr-2025.txt',
    'https://rup4a04-c03.tos-cn-beijing.bytepluses.com.cn/newsvr-2025.txt',
  ];

  static const List<String> defaultApiDomains = [
    'www.cdnutc.club',
    'www.cdnutc.cc',
    'www.cdngwc.net',
    'www.cdngwc.club',
    'www.cdnhjk.net',
    'www.cdngwc.cc',
  ];

  /// Ordered so adjacent entries belong to distinct IP pools, preventing
  /// hedged image racing from hitting two aliases backed by the same IPs.
  static const List<String> defaultImageDomains = [
    'cdn-msp.jmdanjonproxy.vip',
    'cdn-msp2.jmapiproxy3.cc',
    'cdn-msp.jmapiproxy1.cc',
    'cdn-msp.jmapiproxy2.cc',
    'cdn-msp.jmapinodeudzn.net',
    'cdn-msp3.jmdanjonproxy.vip',
    'cdn-msp3.jmapiproxy3.cc',
    'cdn-msp2.jmapiproxy2.cc',
    'cdn-msp3.jmapiproxy2.cc',
  ];

  static const List<({String id, String label})> categoryOptions = [
    (id: '0', label: '全部'),
    (id: 'doujin', label: '同人'),
    (id: 'single', label: '单本'),
    (id: 'short', label: '短篇'),
    (id: 'another', label: '其他'),
    (id: 'hanman', label: '韩漫'),
    (id: 'meiman', label: '美漫'),
    (id: 'doujin_cosplay', label: 'Cosplay'),
    (id: '3D', label: '3D'),
    (id: 'english_site', label: '英文站'),
  ];

  static const List<({String id, String label})> sortOptions = [
    (id: 'mr', label: '最新'),
    (id: 'mv', label: '最多观看'),
    (id: 'mp', label: '最多图片'),
    (id: 'tf', label: '最多喜欢'),
  ];

  static const List<({String id, String label})> timeOptions = [
    (id: 'a', label: '全部时间'),
    (id: 't', label: '今日'),
    (id: 'w', label: '本周'),
    (id: 'm', label: '本月'),
  ];

  static const List<({String id, String label})> favoriteSortOptions = [
    (id: 'mr', label: '按收藏时间'),
    (id: 'mp', label: '按更新时间'),
  ];

  static const List<({String id, String label})> dohProviderOptions = [
    (id: 'system', label: '系统默认'),
    (id: 'aliDns', label: '阿里 DNS'),
    (id: 'dnsPod', label: '腾讯 DNS'),
    (id: 'cloudflare', label: 'Cloudflare'),
  ];

  static String normalizeDomain(String raw) {
    var d = raw.trim();
    d = d.replaceFirst(RegExp(r'^https?://', caseSensitive: false), '');
    final slash = d.indexOf('/');
    if (slash != -1) {
      d = d.substring(0, slash);
    }
    return d.trim();
  }

  static bool isValidDomainHost(String domain) {
    if (domain.isEmpty || domain.length > 253) return false;
    return RegExp(r'^[a-zA-Z0-9]([a-zA-Z0-9-]*[a-zA-Z0-9])?(\.[a-zA-Z0-9]([a-zA-Z0-9-]*[a-zA-Z0-9])?)+$')
        .hasMatch(domain);
  }

  /// Validates and normalizes an optional custom image mirror prefix (e.g.
  /// `https://img-proxy.example.com` or `https://img-proxy.example.com/jm`).
  /// Returns `''` for empty input, normalized URL without trailing slash if
  /// valid, or `null` if invalid.
  static String? normalizeMirrorBaseUrl(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return '';
    final candidate =
        trimmed.contains('://') ? trimmed : 'https://$trimmed';
    final uri = Uri.tryParse(candidate);
    if (uri == null ||
        (uri.scheme != 'https' && uri.scheme != 'http') ||
        uri.host.isEmpty) {
      return null;
    }
    var path = uri.path;
    while (path.endsWith('/')) {
      path = path.substring(0, path.length - 1);
    }
    final portPart = uri.hasPort ? ':${uri.port}' : '';
    return '${uri.scheme}://${uri.host}$portPart$path';
  }

  static List<String> parseDiscoveredServerList(Map<String, dynamic> decoded) {
    final collected = <String>[];
    void addCandidate(Object? raw) {
      if (raw is String) {
        final clean = normalizeDomain(raw);
        if (isValidDomainHost(clean) && !collected.contains(clean)) {
          collected.add(clean);
        }
      } else if (raw is List && raw.isNotEmpty) {
        addCandidate(raw.first);
      } else if (raw is Map) {
        addCandidate(raw['host'] ?? raw['domain'] ?? raw['url']);
      }
    }

    for (final key in ['Server', 'jm3_Server']) {
      final list = decoded[key];
      if (list is List) {
        for (final item in list) {
          addCandidate(item);
        }
      }
    }
    return collected;
  }

  static String? tryParseJmId(String input) {
    final trimmed = input.trim();
    if (trimmed.isEmpty) return null;
    if (RegExp(r'^\d+$').hasMatch(trimmed)) {
      return trimmed;
    }
    final jmPrefix = RegExp(r'^jm(\d+)$', caseSensitive: false).firstMatch(trimmed);
    if (jmPrefix != null) {
      return jmPrefix.group(1);
    }
    final pathMatch = RegExp(r'(?:photos?|albums?)/(\d+)').firstMatch(trimmed);
    if (pathMatch != null) {
      return pathMatch.group(1);
    }
    final queryMatch = RegExp(r'[?&]id=(\d+)').firstMatch(trimmed);
    if (queryMatch != null) {
      return queryMatch.group(1);
    }
    return null;
  }

  static String buildCoverUrl(
    String imageDomain,
    String albumId, {
    String size = '_3x4',
  }) {
    final host = normalizeDomain(imageDomain);
    return 'https://$host/media/albums/$albumId$size.jpg';
  }

  static String buildPhotoUrl(
    String imageDomain,
    String photoId,
    String imageName,
  ) {
    final host = normalizeDomain(imageDomain);
    return 'https://$host/media/photos/$photoId/$imageName';
  }
}
