import 'dart:js_interop';

@JS('window.open')
external JSAny? _windowOpen(JSString url, JSString target, JSString features);

Future<bool> openExternalUrlPlatform(String url) async {
  final uri = Uri.tryParse(url.trim());
  if (uri == null ||
      (uri.scheme != 'https' && uri.scheme != 'http') ||
      uri.host.isEmpty) {
    return false;
  }
  try {
    _windowOpen(
      uri.toString().toJS,
      '_blank'.toJS,
      'noopener,noreferrer'.toJS,
    );
    return true;
  } catch (_) {
    return false;
  }
}
