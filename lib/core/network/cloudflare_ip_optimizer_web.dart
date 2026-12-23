import 'cloudflare_ip_optimizer_core.dart';

export 'cloudflare_ip_optimizer_core.dart';

final CloudflareIpOptimizerCore sharedCloudflareOptimizer =
    CloudflareIpOptimizerCore(
  enabled: false,
  probeFn: (ip, host, path) async =>
      CfIpProbeResult(ip: ip, ok: false, latencyMs: 0),
);
