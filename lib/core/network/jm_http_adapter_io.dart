import 'dart:io';

import 'package:dio/dio.dart';
import 'package:dio/io.dart';

void configureDioPlatformAdapter(
  Dio dio, {
  String? proxyAddress,
}) {
  final trimmed = proxyAddress?.trim() ?? '';
  final detectedWindowsProxy =
      trimmed.isEmpty && Platform.isWindows ? _detectWindowsSystemProxy() : '';

  dio.httpClientAdapter = IOHttpClientAdapter(
    createHttpClient: () {
      final client = HttpClient();
      if (trimmed.isNotEmpty) {
        final cleaned = trimmed
            .replaceFirst(RegExp(r'^https?://', caseSensitive: false), '')
            .replaceFirst(RegExp(r'^socks5?://', caseSensitive: false), '');
        client.findProxy = (_) => 'PROXY $cleaned; DIRECT';
      } else if (detectedWindowsProxy.isNotEmpty) {
        client.findProxy = (uri) {
          final envProxy = HttpClient.findProxyFromEnvironment(uri);
          if (envProxy != 'DIRECT') return envProxy;
          return detectedWindowsProxy;
        };
      } else {
        client.findProxy = HttpClient.findProxyFromEnvironment;
      }
      return client;
    },
  );
}

String _detectWindowsSystemProxy() {
  try {
    const regPath =
        r'HKCU\Software\Microsoft\Windows\CurrentVersion\Internet Settings';
    final enabledRes = Process.runSync(
      'reg',
      ['query', regPath, '/v', 'ProxyEnable'],
      runInShell: false,
    );
    if (enabledRes.exitCode != 0) return '';
    final enabledOut = enabledRes.stdout.toString();
    if (!RegExp(r'0x1\b', caseSensitive: false).hasMatch(enabledOut)) {
      return '';
    }

    final serverRes = Process.runSync(
      'reg',
      ['query', regPath, '/v', 'ProxyServer'],
      runInShell: false,
    );
    if (serverRes.exitCode != 0) return '';
    final match = RegExp(r'ProxyServer\s+REG_SZ\s+(.+)')
        .firstMatch(serverRes.stdout.toString());
    if (match == null) return '';

    final raw = match.group(1)!.trim();
    if (raw.isEmpty) return '';

    if (!raw.contains('=')) {
      final cleaned =
          raw.replaceFirst(RegExp(r'^https?://', caseSensitive: false), '');
      return 'PROXY $cleaned; DIRECT';
    }

    String? pick;
    for (final entry in raw.split(';')) {
      final parts = entry.split('=');
      if (parts.length != 2) continue;
      final scheme = parts[0].trim().toLowerCase();
      final addr = parts[1].trim();
      if (addr.isEmpty) continue;
      if (scheme == 'https') {
        return 'PROXY $addr; DIRECT';
      }
      if (scheme == 'http') {
        pick = 'PROXY $addr; DIRECT';
      } else if (scheme == 'socks' && pick == null) {
        pick = 'SOCKS5 $addr; DIRECT';
      }
    }
    return pick ?? '';
  } catch (_) {
    return '';
  }
}

bool shouldUseWebLocalProxy() => false;

String getWebLocalProxyOrigin() => '';
