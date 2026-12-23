import 'network_monitor_core.dart';

export 'network_monitor_core.dart';

Future<NetworkSnapshot> captureSystemNetworkSnapshot() async =>
    const NetworkSnapshot(kind: NetworkKind.unknown, fingerprint: 'web');

NetworkMonitor createPlatformNetworkMonitor({
  Duration minCheckInterval = const Duration(seconds: 4),
}) {
  return NetworkMonitor(
    minCheckInterval: minCheckInterval,
    snapshotProvider: captureSystemNetworkSnapshot,
  );
}
