import 'dart:io';

import 'network_monitor_core.dart';

export 'network_monitor_core.dart';

Future<NetworkSnapshot> captureSystemNetworkSnapshot() async {
  try {
    final interfaces = await NetworkInterface.list(
      includeLoopback: false,
      includeLinkLocal: false,
    );
    return NetworkMonitor.classifyInterfaces([
      for (final nic in interfaces)
        (
          name: nic.name,
          addresses: [for (final a in nic.addresses) a.address],
        ),
    ]);
  } catch (_) {
    return NetworkSnapshot.empty;
  }
}

NetworkMonitor createPlatformNetworkMonitor({
  Duration minCheckInterval = const Duration(seconds: 4),
}) {
  return NetworkMonitor(
    minCheckInterval: minCheckInterval,
    snapshotProvider: captureSystemNetworkSnapshot,
  );
}
