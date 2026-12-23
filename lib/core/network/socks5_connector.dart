import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

class Socks5ProxyConfig {
  const Socks5ProxyConfig({
    required this.host,
    required this.port,
    this.username,
    this.password,
  });

  final String host;
  final int port;
  final String? username;
  final String? password;

  String get key => '$host:$port:${username ?? ""}:${password ?? ""}';

  static Socks5ProxyConfig? tryParse(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return null;
    final lower = trimmed.toLowerCase();
    if (!lower.startsWith('socks5://') &&
        !lower.startsWith('socks5h://') &&
        !lower.startsWith('socks://')) {
      return null;
    }
    final uri = Uri.tryParse(trimmed);
    if (uri == null || uri.host.isEmpty || uri.port <= 0) return null;
    String? user;
    String? pass;
    if (uri.userInfo.isNotEmpty) {
      final idx = uri.userInfo.indexOf(':');
      if (idx >= 0) {
        user = Uri.decodeComponent(uri.userInfo.substring(0, idx));
        pass = Uri.decodeComponent(uri.userInfo.substring(idx + 1));
      } else {
        user = Uri.decodeComponent(uri.userInfo);
      }
    }
    return Socks5ProxyConfig(
      host: uri.host,
      port: uri.port,
      username: user,
      password: pass,
    );
  }
}

/// Localhost-only HTTP CONNECT -> SOCKS5 (RFC 1928) bridge so dart:io HttpClient
/// gets native TLS/SNI/Keep-Alive over any SOCKS5 proxy without extra packages.
class Socks5LocalBridge {
  Socks5LocalBridge._(this.config, this._server);

  final Socks5ProxyConfig config;
  final ServerSocket _server;

  int get localPort => _server.port;
  String get localProxyAddress => '127.0.0.1:$localPort';

  static final Map<String, Future<Socks5LocalBridge>> _instances = {};

  static Future<Socks5LocalBridge> obtain(Socks5ProxyConfig config) {
    final existing = _instances[config.key];
    if (existing != null) return existing;
    final future = () async {
      final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      final bridge = Socks5LocalBridge._(config, server);
      server.listen(
        bridge._handleClient,
        onError: (_) {},
      );
      return bridge;
    }();
    _instances[config.key] = future;
    unawaited(
      future.then(
        (_) {},
        onError: (Object _) {
          if (_instances[config.key] == future) {
            _instances.remove(config.key);
          }
        },
      ),
    );
    return future;
  }

  Future<void> close() async {
    _instances.remove(config.key);
    await _server.close();
  }

  Future<void> _handleClient(Socket client) async {
    Socket? upstream;
    try {
      final reader = _StreamReader(client);
      final headerBytes = await reader.readUntil(
        const [13, 10, 13, 10],
        timeout: const Duration(seconds: 10),
      );
      final headerText = latin1.decode(headerBytes);
      final firstLine = headerText.split('\r\n').first.trim();
      final parts = firstLine.split(' ');
      if (parts.length < 2) {
        client.destroy();
        return;
      }

      final method = parts[0].toUpperCase();
      String targetHost;
      int targetPort;
      bool isConnect = method == 'CONNECT';

      if (isConnect) {
        final target = parts[1];
        final colonIdx = target.lastIndexOf(':');
        if (colonIdx <= 0) {
          client.destroy();
          return;
        }
        targetHost = target.substring(0, colonIdx).replaceAll('[', '').replaceAll(']', '');
        targetPort = int.tryParse(target.substring(colonIdx + 1)) ?? 443;
      } else {
        final uri = Uri.tryParse(parts[1]);
        if (uri == null || uri.host.isEmpty) {
          client.destroy();
          return;
        }
        targetHost = uri.host;
        targetPort = uri.hasPort ? uri.port : (uri.scheme == 'https' ? 443 : 80);
      }

      upstream = await _openSocks5(
        config: config,
        targetHost: targetHost,
        targetPort: targetPort,
      );

      final upstreamReader = _StreamReader(upstream);
      final clientLeftover = reader.takeBuffer();

      if (isConnect) {
        client.add(ascii.encode('HTTP/1.1 200 Connection Established\r\n\r\n'));
        await client.flush();
        if (clientLeftover.isNotEmpty) {
          upstream.add(clientLeftover);
        }
      } else {
        upstream.add(headerBytes);
        if (clientLeftover.isNotEmpty) {
          upstream.add(clientLeftover);
        }
      }

      final doneA = reader.pipeRemainingTo(upstream);
      final doneB = upstreamReader.pipeRemainingTo(client);
      await Future.wait([doneA, doneB]);
    } catch (_) {
      try {
        client.add(ascii.encode('HTTP/1.1 502 Bad Gateway\r\n\r\n'));
      } catch (_) {}
      client.destroy();
      upstream?.destroy();
    }
  }

  static Future<Socket> _openSocks5({
    required Socks5ProxyConfig config,
    required String targetHost,
    required int targetPort,
    Duration timeout = const Duration(seconds: 8),
  }) async {
    final socket = await Socket.connect(
      config.host,
      config.port,
      timeout: timeout,
    );
    final reader = _StreamReader(socket);
    try {
      final hasAuth =
          (config.username?.isNotEmpty ?? false) && config.password != null;
      if (hasAuth) {
        socket.add(const [0x05, 0x02, 0x00, 0x02]);
      } else {
        socket.add(const [0x05, 0x01, 0x00]);
      }
      await socket.flush();

      final greet = await reader.readExact(2, timeout: timeout);
      if (greet[0] != 0x05) {
        throw const SocketException('Invalid SOCKS5 response');
      }
      if (greet[1] == 0x02) {
        final u = utf8.encode(config.username ?? '');
        final p = utf8.encode(config.password ?? '');
        if (u.length > 255 || p.length > 255) {
          throw const SocketException('SOCKS5 credentials too long');
        }
        socket.add(<int>[0x01, u.length, ...u, p.length, ...p]);
        await socket.flush();
        final auth = await reader.readExact(2, timeout: timeout);
        if (auth[1] != 0x00) {
          throw const SocketException('SOCKS5 auth failed');
        }
      } else if (greet[1] != 0x00) {
        throw SocketException('Unsupported SOCKS5 auth method: ${greet[1]}');
      }

      final hostBytes = utf8.encode(targetHost);
      if (hostBytes.isEmpty || hostBytes.length > 255) {
        throw const SocketException('Invalid SOCKS5 target host length');
      }
      socket.add(<int>[
        0x05,
        0x01,
        0x00,
        0x03,
        hostBytes.length,
        ...hostBytes,
        (targetPort >> 8) & 0xFF,
        targetPort & 0xFF,
      ]);
      await socket.flush();

      final head = await reader.readExact(4, timeout: timeout);
      if (head[0] != 0x05 || head[1] != 0x00) {
        throw SocketException('SOCKS5 connect failed (${head[1]})');
      }
      final atyp = head[3];
      if (atyp == 0x01) {
        await reader.readExact(6, timeout: timeout);
      } else if (atyp == 0x03) {
        final len = await reader.readExact(1, timeout: timeout);
        await reader.readExact(len[0] + 2, timeout: timeout);
      } else if (atyp == 0x04) {
        await reader.readExact(18, timeout: timeout);
      } else {
        throw SocketException('Unknown SOCKS5 atyp: $atyp');
      }

      reader.detachKeepListening(socket);
      return socket;
    } catch (_) {
      await reader.cancel();
      socket.destroy();
      rethrow;
    }
  }
}

class _StreamReader {
  _StreamReader._(this._socket, this._controller);

  factory _StreamReader(Socket socket) {
    final existing = _attached[socket];
    if (existing != null) return existing;
    final ctrl = StreamController<Uint8List>();
    final reader = _StreamReader._(socket, ctrl);
    _attached[socket] = reader;
    reader._sub = socket.listen(
      (chunk) {
        if (reader._piping) {
          ctrl.add(chunk);
        } else {
          reader._buf.addAll(chunk);
          reader._checkWaiters();
        }
      },
      onError: (Object err, StackTrace st) {
        reader._error = err;
        if (reader._piping) {
          ctrl.addError(err, st);
        } else {
          reader._failWaiter(err, st);
        }
      },
      onDone: () {
        reader._done = true;
        _attached[socket] = null;
        if (reader._piping) {
          ctrl.close();
        } else {
          reader._failWaiter(const SocketException('EOF'), StackTrace.current);
        }
      },
    );
    return reader;
  }

  static final Expando<_StreamReader> _attached = Expando<_StreamReader>();

  final Socket _socket;
  final StreamController<Uint8List> _controller;
  late final StreamSubscription<Uint8List> _sub;

  final List<int> _buf = [];
  Completer<Uint8List>? _waiter;
  int? _exactLen;
  List<int>? _delimiter;
  Object? _error;
  bool _done = false;
  bool _piping = false;

  void detachKeepListening(Socket s) {
    // Keep this reader attached in Expando so subsequent _StreamReader(s) reuses the same subscription & buffer.
    _attached[s] = this;
  }

  Future<Uint8List> readExact(int length, {required Duration timeout}) {
    if (_buf.length >= length) {
      final out = Uint8List.fromList(_buf.sublist(0, length));
      _buf.removeRange(0, length);
      return Future.value(out);
    }
    if (_error != null) return Future.error(_error!);
    if (_done) return Future.error(const SocketException('EOF'));
    _exactLen = length;
    _delimiter = null;
    _waiter = Completer<Uint8List>();
    return _waiter!.future.timeout(timeout);
  }

  Future<Uint8List> readUntil(List<int> delim, {required Duration timeout}) {
    final idx = _indexOfDelim(delim);
    if (idx >= 0) {
      final end = idx + delim.length;
      final out = Uint8List.fromList(_buf.sublist(0, end));
      _buf.removeRange(0, end);
      return Future.value(out);
    }
    if (_error != null) return Future.error(_error!);
    if (_done) return Future.error(const SocketException('EOF'));
    _exactLen = null;
    _delimiter = delim;
    _waiter = Completer<Uint8List>();
    return _waiter!.future.timeout(timeout);
  }

  Uint8List takeBuffer() {
    final out = Uint8List.fromList(_buf);
    _buf.clear();
    return out;
  }

  Future<void> pipeRemainingTo(Socket dest) async {
    _piping = true;
    if (_error != null) {
      dest.destroy();
      _attached[_socket] = null;
      return;
    }
    if (_buf.isNotEmpty) {
      dest.add(takeBuffer());
    }
    if (_done) {
      try {
        await dest.close();
      } catch (_) {}
      return;
    }
    try {
      await for (final chunk in _controller.stream) {
        dest.add(chunk);
      }
      await dest.flush();
      await dest.close();
    } catch (_) {
      dest.destroy();
    } finally {
      _attached[_socket] = null;
    }
  }

  Future<void> cancel() async {
    _attached[_socket] = null;
    await _sub.cancel();
    if (!_controller.isClosed) {
      await _controller.close();
    }
  }

  void _checkWaiters() {
    final w = _waiter;
    if (w == null || w.isCompleted) return;
    if (_exactLen != null && _buf.length >= _exactLen!) {
      final out = Uint8List.fromList(_buf.sublist(0, _exactLen!));
      _buf.removeRange(0, _exactLen!);
      _waiter = null;
      _exactLen = null;
      w.complete(out);
    } else if (_delimiter != null) {
      final idx = _indexOfDelim(_delimiter!);
      if (idx >= 0) {
        final end = idx + _delimiter!.length;
        final out = Uint8List.fromList(_buf.sublist(0, end));
        _buf.removeRange(0, end);
        _waiter = null;
        _delimiter = null;
        w.complete(out);
      }
    }
  }

  void _failWaiter(Object err, StackTrace st) {
    final w = _waiter;
    if (w != null && !w.isCompleted) {
      _waiter = null;
      w.completeError(err, st);
    }
  }

  int _indexOfDelim(List<int> delim) {
    if (_buf.length < delim.length) return -1;
    for (var i = 0; i <= _buf.length - delim.length; i++) {
      var matched = true;
      for (var j = 0; j < delim.length; j++) {
        if (_buf[i + j] != delim[j]) {
          matched = false;
          break;
        }
      }
      if (matched) return i;
    }
    return -1;
  }
}
