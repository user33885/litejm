enum NetworkKind {
  wifi,
  cellular,
  vpn,
  unknown;

  String get profileBucket => switch (this) {
        NetworkKind.wifi => 'wifi',
        NetworkKind.cellular => 'cellular',
        NetworkKind.vpn => 'vpn',
        NetworkKind.unknown => 'default',
      };

  String get label => switch (this) {
        NetworkKind.wifi => 'Wi-Fi / 有线',
        NetworkKind.cellular => '蜂窝流量',
        NetworkKind.vpn => 'VPN / 隧道',
        NetworkKind.unknown => '默认网络',
      };
}

class NetworkSnapshot {
  const NetworkSnapshot({
    required this.kind,
    required this.fingerprint,
  });

  final NetworkKind kind;
  final String fingerprint;

  static const empty = NetworkSnapshot(
    kind: NetworkKind.unknown,
    fingerprint: '',
  );
}

/// Pure-Dart network interface classifier & change detector.
class NetworkMonitor {
  NetworkMonitor({
    this._minCheckInterval = const Duration(seconds: 4),
    required this._snapshotProvider,
  });

  final Duration _minCheckInterval;
  final Future<NetworkSnapshot> Function() _snapshotProvider;

  NetworkSnapshot _current = NetworkSnapshot.empty;
  int _lastCheckedAtMs = 0;
  Future<bool>? _inFlight;

  NetworkSnapshot get current => _current;

  /// Checks active network interfaces and returns true if the network
  /// fingerprint changed since the previous check.
  Future<bool> checkChanged({bool force = false}) {
    final now = DateTime.now().millisecondsSinceEpoch;
    if (!force &&
        _current.fingerprint.isNotEmpty &&
        now - _lastCheckedAtMs < _minCheckInterval.inMilliseconds) {
      return Future.value(false);
    }
    if (_inFlight != null) return _inFlight!;

    final fut = _doCheck();
    _inFlight = fut;
    return fut;
  }

  Future<bool> _doCheck() async {
    try {
      final next = await _snapshotProvider();
      _lastCheckedAtMs = DateTime.now().millisecondsSinceEpoch;
      if (next.fingerprint.isEmpty) return false;
      if (_current.fingerprint.isEmpty) {
        _current = next;
        return false;
      }
      if (next.fingerprint != _current.fingerprint) {
        _current = next;
        return true;
      }
      return false;
    } catch (_) {
      return false;
    } finally {
      _inFlight = null;
    }
  }

  static NetworkSnapshot classifyInterfaces(
    List<({String name, List<String> addresses})> interfaces,
  ) {
    var hasWifi = false;
    var hasCellular = false;
    var hasVpn = false;
    final tokens = <String>[];

    for (final nic in interfaces) {
      final lower = nic.name.toLowerCase();
      if (lower.startsWith('lo') ||
          lower.startsWith('dummy') ||
          lower.startsWith('awdl') ||
          lower.startsWith('llw') ||
          lower.startsWith('anpi') ||
          lower.startsWith('p2p') ||
          lower.startsWith('docker') ||
          lower.startsWith('veth') ||
          lower.startsWith('br-') ||
          lower.startsWith('bridge') ||
          lower.startsWith('vmnet') ||
          lower.contains('vmware') ||
          lower.contains('virtualbox') ||
          lower.contains('wsl') ||
          lower.contains('hyper-v')) {
        continue;
      }

      final validAddrs = nic.addresses
          .map((a) => a.trim().split('%').first)
          .where((a) =>
              a.isNotEmpty &&
              !a.startsWith('127.') &&
              !a.startsWith('169.254.') &&
              !a.startsWith('fe80:'))
          .toList();
      if (validAddrs.isEmpty) continue;

      if (lower.startsWith('tun') ||
          lower.startsWith('utun') ||
          lower.startsWith('ppp') ||
          lower.startsWith('wg') ||
          lower.contains('clash') ||
          lower.contains('mihomo') ||
          lower.contains('singbox')) {
        hasVpn = true;
      } else if (lower.startsWith('rmnet') ||
          lower.startsWith('v4-rmnet') ||
          lower.startsWith('ccmni') ||
          lower.startsWith('pdp_ip') ||
          lower.startsWith('seth_lte') ||
          lower.startsWith('wwan') ||
          lower.contains('cellular') ||
          lower.contains('mobile')) {
        hasCellular = true;
      } else if (lower.startsWith('wlan') ||
          lower.startsWith('wl') ||
          lower.startsWith('en') ||
          lower.startsWith('eth') ||
          lower.contains('wi-fi') ||
          lower.contains('wifi') ||
          lower.contains('ethernet') ||
          lower.contains('以太网')) {
        hasWifi = true;
      }

      final prefixes = validAddrs.map(_subnetPrefix).toSet().toList()..sort();
      tokens.add('$lower:${prefixes.join(",")}');
    }

    tokens.sort();
    final kind = hasVpn
        ? NetworkKind.vpn
        : (hasWifi
            ? NetworkKind.wifi
            : (hasCellular ? NetworkKind.cellular : NetworkKind.unknown));

    return NetworkSnapshot(
      kind: kind,
      fingerprint: '${kind.profileBucket}|${tokens.join(";")}',
    );
  }

  static String _subnetPrefix(String addr) {
    if (addr.contains(':')) {
      final groups = addr.split(':');
      return groups.take(3).join(':');
    }
    final parts = addr.split('.');
    if (parts.length == 4) {
      return '${parts[0]}.${parts[1]}.${parts[2]}';
    }
    return addr;
  }
}
