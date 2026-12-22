import 'dart:io';

import 'package:flutter/services.dart';

const _channel = MethodChannel('com.litejm.litejm/updater');

Future<bool> openExternalUrlPlatform(String url) async {
  final uri = Uri.tryParse(url.trim());
  if (uri == null ||
      (uri.scheme != 'https' && uri.scheme != 'http') ||
      uri.host.isEmpty) {
    return false;
  }
  final normalized = uri.toString();

  try {
    if (Platform.isAndroid || Platform.isIOS) {
      final ok = await _channel.invokeMethod<bool>(
        'openUrl',
        {'url': normalized},
      );
      return ok ?? false;
    }
    if (Platform.isWindows) {
      await Process.start(
        'rundll32',
        ['url.dll,FileProtocolHandler', normalized],
        mode: ProcessStartMode.detached,
      );
      return true;
    }
    if (Platform.isMacOS) {
      await Process.start(
        'open',
        [normalized],
        mode: ProcessStartMode.detached,
      );
      return true;
    }
    if (Platform.isLinux) {
      await Process.start(
        'xdg-open',
        [normalized],
        mode: ProcessStartMode.detached,
      );
      return true;
    }
  } catch (_) {}
  return false;
}
