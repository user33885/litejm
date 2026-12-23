import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'cloudflare_ip_optimizer_core.dart';
import 'jm_config.dart';

export 'cloudflare_ip_optimizer_core.dart';

Future<CfIpProbeResult> probeCloudflareIpIo(
  String ip,
  String probeHost,
  String probePath, {
  Duration timeout = const Duration(milliseconds: 3000),
}) async {
  final sw = Stopwatch()..start();
  Socket? raw;
  SecureSocket? tls;
  try {
    final addr = InternetAddress.tryParse(ip);
    if (addr == null) {
      return CfIpProbeResult(ip: ip, ok: false, latencyMs: 9999);
    }
    raw = await Socket.connect(addr, 443, timeout: timeout);
    final rawSock = raw;
    final secureFuture = SecureSocket.secure(
      rawSock,
      host: probeHost,
      supportedProtocols: const ['http/1.1'],
    );
    tls = await secureFuture.timeout(
      timeout,
      onTimeout: () {
        unawaited(
          secureFuture.then(
            (s) {
              try {
                s.destroy();
              } catch (_) {}
            },
            onError: (_) {},
          ),
        );
        try {
          rawSock.destroy();
        } catch (_) {}
        throw TimeoutException('CF probe TLS timed out', timeout);
      },
    );
    raw = null;

    final req = 'HEAD $probePath HTTP/1.1\r\n'
        'Host: $probeHost\r\n'
        'User-Agent: ${JmConfig.defaultUserAgent}\r\n'
        'X-Requested-With: com.JMComic3.app\r\n'
        'Connection: close\r\n\r\n';
    tls.add(ascii.encode(req));
    await tls.flush().timeout(timeout);

    final firstChunk = await tls.first.timeout(timeout);
    sw.stop();
    final headerText = latin1.decode(firstChunk, allowInvalid: true);
    final firstLine = headerText.split('\r\n').first;
    final codeMatch = RegExp(r'^HTTP/\S+\s+(\d{3})').firstMatch(firstLine);
    final code = codeMatch != null ? int.tryParse(codeMatch.group(1)!) ?? 0 : 0;
    final ok = code == 200 || code == 204 || code == 304;
    return CfIpProbeResult(
      ip: ip,
      ok: ok,
      latencyMs: sw.elapsedMilliseconds.clamp(1, 30000),
      statusCode: code,
    );
  } catch (_) {
    sw.stop();
    return CfIpProbeResult(
      ip: ip,
      ok: false,
      latencyMs: sw.elapsedMilliseconds.clamp(1, 30000),
    );
  } finally {
    try {
      tls?.destroy();
    } catch (_) {}
    try {
      raw?.destroy();
    } catch (_) {}
  }
}

final CloudflareIpOptimizerCore sharedCloudflareOptimizer =
    CloudflareIpOptimizerCore(probeFn: probeCloudflareIpIo);
