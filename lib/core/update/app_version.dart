class AppVersionInfo {
  const AppVersionInfo._();

  static const String currentVersion = '1.1.0';
  static const int currentBuildNumber = 2;
  static const String repoUrl = 'https://github.com/user33885/litejm';
  static const String repoDisplayHost = 'github.com/user33885/litejm';

  static const List<String> manifestUrls = [
    'https://ota.litejm.top/manifest.json',
    'https://litejm.top/manifest.json',
    'https://litejm.liteserver0721.top/manifest.json',
    'https://fastly.jsdelivr.net/gh/user33885/litejm@main/ota/manifest.json',
    'https://raw.githubusercontent.com/user33885/litejm/main/ota/manifest.json',
  ];

  static bool isRemoteNewer({
    required String remoteVersion,
    required int remoteBuildNumber,
    String localVersion = currentVersion,
    int localBuildNumber = currentBuildNumber,
  }) {
    final cmp = compareSemver(remoteVersion, localVersion);
    if (cmp != 0) return cmp > 0;
    return remoteBuildNumber > localBuildNumber;
  }

  static int compareSemver(String a, String b) {
    final pa = _parseVersionParts(a);
    final pb = _parseVersionParts(b);
    final len = pa.length > pb.length ? pa.length : pb.length;
    for (var i = 0; i < len; i++) {
      final va = i < pa.length ? pa[i] : 0;
      final vb = i < pb.length ? pb[i] : 0;
      if (va != vb) return va.compareTo(vb);
    }
    return 0;
  }

  static List<int> _parseVersionParts(String raw) {
    final cleaned = raw.trim().replaceFirst(RegExp(r'^[vV]'), '').split('+').first.split('-').first;
    if (cleaned.isEmpty) return const [0];
    return cleaned.split('.').map((e) => int.tryParse(e.trim()) ?? 0).toList();
  }
}
