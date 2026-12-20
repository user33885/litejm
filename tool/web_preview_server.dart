import 'dart:async';
import 'dart:convert';
import 'dart:io';

/// Local development preview server for Flutter Web (`build/web`).
///
/// Serves the compiled Flutter Web bundle AND provides a same-origin
/// `/__jm_proxy__?url=<https-url>` bridge solely to bypass browser CORS
/// restrictions and allow forwarding `Cookie` / `Referer` / `User-Agent`
/// headers during local browser testing.
///
/// Native builds (Android / iOS / HarmonyOS) connect directly without this tool.
Future<void> main(List<String> args) async {
  var port = 8788;
  var webRoot = 'build/web';

  for (final arg in args) {
    if (arg.startsWith('--port=')) {
      port = int.tryParse(arg.substring('--port='.length)) ?? port;
    } else if (arg.startsWith('--dir=')) {
      webRoot = arg.substring('--dir='.length);
    }
  }

  final rootDir = Directory(webRoot).absolute;
  if (!await rootDir.exists()) {
    stderr.writeln(
      'Web build directory not found: ${rootDir.path}\n'
      'Run `flutter build web --release` first.',
    );
    exit(1);
  }

  final upstreamClient = HttpClient()
    ..connectionTimeout = const Duration(seconds: 15)
    ..autoUncompress = true;

  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, port);
  stdout.writeln(
    'LiteJM Web preview server listening at http://127.0.0.1:$port '
    '(serving ${rootDir.path})',
  );

  await for (final request in server) {
    unawaited(_dispatchRequest(request, upstreamClient, rootDir));
  }
}

Future<void> _dispatchRequest(
  HttpRequest request,
  HttpClient upstreamClient,
  Directory rootDir,
) async {
  try {
    if (request.uri.path == '/__jm_proxy__') {
      await _handleProxy(request, upstreamClient);
    } else {
      await _handleStatic(request, rootDir);
    }
  } catch (e) {
    try {
      request.response
        ..statusCode = HttpStatus.badGateway
        ..headers.contentType = ContentType.text
        ..write('Preview server error: $e');
      await request.response.close();
    } catch (_) {}
  }
}

bool _isBlockedHost(String host) {
  final lower = host.toLowerCase();
  if (lower == 'localhost' ||
      lower == '127.0.0.1' ||
      lower == '::1' ||
      lower == '0.0.0.0' ||
      lower.endsWith('.local') ||
      lower.endsWith('.internal')) {
    return true;
  }
  final parsed = InternetAddress.tryParse(lower);
  if (parsed != null) {
    if (parsed.isLoopback || parsed.isLinkLocal || parsed.isMulticast) {
      return true;
    }
    if (parsed.type == InternetAddressType.IPv4) {
      final b = parsed.rawAddress;
      if (b[0] == 10 ||
          (b[0] == 172 && b[1] >= 16 && b[1] <= 31) ||
          (b[0] == 192 && b[1] == 168) ||
          (b[0] == 169 && b[1] == 254)) {
        return true;
      }
    }
  }
  return false;
}

Future<void> _handleProxy(HttpRequest request, HttpClient client) async {
  if (request.method == 'OPTIONS') {
    request.response
      ..statusCode = HttpStatus.noContent
      ..headers.set('Access-Control-Allow-Origin', '*')
      ..headers.set('Access-Control-Allow-Methods', 'GET, POST, OPTIONS')
      ..headers.set(
        'Access-Control-Allow-Headers',
        'Content-Type, token, tokenparam, X-JM-Cookie, X-JM-Referer, X-JM-UA, X-JM-XRW, Accept, Accept-Language',
      )
      ..headers.set('Access-Control-Expose-Headers', 'X-JM-Set-Cookie, Content-Type');
    await request.response.close();
    return;
  }

  final rawUrl = request.uri.queryParameters['url'];
  if (rawUrl == null || rawUrl.isEmpty) {
    request.response
      ..statusCode = HttpStatus.badRequest
      ..write('Missing url parameter');
    await request.response.close();
    return;
  }

  final targetUri = Uri.tryParse(rawUrl);
  if (targetUri == null ||
      targetUri.scheme != 'https' ||
      targetUri.host.isEmpty ||
      _isBlockedHost(targetUri.host)) {
    request.response
      ..statusCode = HttpStatus.forbidden
      ..write('Disallowed proxy target');
    await request.response.close();
    return;
  }

  final upstreamReq = await client.openUrl(request.method, targetUri);
  upstreamReq.followRedirects = true;
  upstreamReq.maxRedirects = 5;

  void copyHeader(String from, String to) {
    final val = request.headers.value(from);
    if (val != null && val.isNotEmpty) {
      upstreamReq.headers.set(to, val);
    }
  }

  copyHeader('token', 'token');
  copyHeader('tokenparam', 'tokenparam');
  copyHeader('x-jm-ua', HttpHeaders.userAgentHeader);
  copyHeader('x-jm-referer', HttpHeaders.refererHeader);
  copyHeader('x-jm-cookie', HttpHeaders.cookieHeader);
  copyHeader('x-jm-xrw', 'X-Requested-With');
  copyHeader('accept', HttpHeaders.acceptHeader);
  copyHeader('accept-language', HttpHeaders.acceptLanguageHeader);
  copyHeader('content-type', HttpHeaders.contentTypeHeader);

  if (request.method != 'GET' && request.method != 'HEAD') {
    await upstreamReq.addStream(request);
  }

  final upstreamResp = await upstreamReq.close();

  request.response.statusCode = upstreamResp.statusCode;
  request.response.headers.set('Access-Control-Allow-Origin', '*');
  request.response.headers.set(
    'Access-Control-Expose-Headers',
    'X-JM-Set-Cookie, Content-Type',
  );

  final ct = upstreamResp.headers.contentType;
  if (ct != null) {
    request.response.headers.contentType = ct;
  }

  final setCookies = upstreamResp.headers[HttpHeaders.setCookieHeader];
  if (setCookies != null && setCookies.isNotEmpty) {
    final encoded = base64.encode(utf8.encode(jsonEncode(setCookies)));
    request.response.headers.set('X-JM-Set-Cookie', encoded);
  }

  if (upstreamResp.statusCode == 200 &&
      ct != null &&
      ct.primaryType == 'image') {
    request.response.headers.set('Cache-Control', 'public, max-age=3600');
  }

  await upstreamResp.pipe(request.response);
}

Future<void> _handleStatic(HttpRequest request, Directory rootDir) async {
  var reqPath = request.uri.path;
  if (reqPath.isEmpty || reqPath == '/') {
    reqPath = '/index.html';
  }
  // Prevent directory traversal.
  final normalized = Uri(path: reqPath).normalizePath().path;
  final rel = normalized.startsWith('/') ? normalized.substring(1) : normalized;
  var file = File('${rootDir.path}${Platform.pathSeparator}$rel');

  if (!file.absolute.path.startsWith(rootDir.path)) {
    request.response.statusCode = HttpStatus.forbidden;
    await request.response.close();
    return;
  }

  if (!await file.exists()) {
    // SPA fallback for go_router paths.
    file = File('${rootDir.path}${Platform.pathSeparator}index.html');
  }

  if (!await file.exists()) {
    request.response.statusCode = HttpStatus.notFound;
    await request.response.close();
    return;
  }

  request.response.headers.set('Content-Type', _mimeType(file.path));
  request.response.headers.set('Cache-Control', 'no-cache');
  await file.openRead().pipe(request.response);
}

String _mimeType(String path) {
  final lower = path.toLowerCase();
  if (lower.endsWith('.html')) return 'text/html; charset=utf-8';
  if (lower.endsWith('.js') || lower.endsWith('.mjs')) {
    return 'application/javascript; charset=utf-8';
  }
  if (lower.endsWith('.wasm')) return 'application/wasm';
  if (lower.endsWith('.css')) return 'text/css; charset=utf-8';
  if (lower.endsWith('.json')) return 'application/json; charset=utf-8';
  if (lower.endsWith('.png')) return 'image/png';
  if (lower.endsWith('.jpg') || lower.endsWith('.jpeg')) return 'image/jpeg';
  if (lower.endsWith('.webp')) return 'image/webp';
  if (lower.endsWith('.svg')) return 'image/svg+xml';
  if (lower.endsWith('.ico')) return 'image/x-icon';
  if (lower.endsWith('.ttf')) return 'font/ttf';
  if (lower.endsWith('.otf')) return 'font/otf';
  if (lower.endsWith('.woff2')) return 'font/woff2';
  return 'application/octet-stream';
}
