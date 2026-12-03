import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart' show FlutterError;
import 'package:flutter/services.dart';
import 'signaling_address.dart';

/// Hosts one call directory, speaking the same wire protocol as signaling.mjs.
class SignalingServer {
  SignalingServer._(this._server) {
    _server.listen(_handle);
  }

  final HttpServer _server;
  final _clients = <_Client>{};
  final _online = <String, _Client>{};
  int _nextId = 0;
  bool _closed = false;
  String get address => _server.address.address;
  Uri get endpoint =>
      Uri(scheme: 'ws', host: address, port: _server.port, path: '/calls/ws');

  static Future<SignalingServer> start({
    InternetAddress? address,
    int port = signalingPort,
  }) async {
    final host = address ?? await _hostAddress();
    return SignalingServer._(await HttpServer.bind(host, port));
  }

  static Future<InternetAddress> _hostAddress() async {
    final networks = await NetworkInterface.list(
      type: InternetAddressType.IPv4,
    );
    final addresses = networks
        .expand((n) => n.addresses)
        .where((a) => !a.isLinkLocal)
        .toList();
    if (addresses.isEmpty) throw const SocketException('没有可用的本机 IPv4 地址');
    // Prefer the Tailnet interface, then a LAN interface.
    return addresses.firstWhere(
      (a) {
        final b = a.rawAddress;
        return b[0] == 100 && (b[1] & 192) == 64;
      },
      orElse: () => addresses.firstWhere((a) {
        final b = a.rawAddress;
        return b[0] == 10 ||
            (b[0] == 192 && b[1] == 168) ||
            (b[0] == 172 && b[1] >= 16 && b[1] <= 31);
      }, orElse: () => addresses.first),
    );
  }

  Future<void> _handle(HttpRequest request) async {
    try {
      if (request.uri.path == '/calls/ws' &&
          WebSocketTransformer.isUpgradeRequest(request)) {
        final ws = await WebSocketTransformer.upgrade(
          request,
          compression: CompressionOptions.compressionOff,
        );
        if (_closed) {
          await ws.close();
          return;
        }
        final client = _Client(ws);
        _clients.add(client);
        ws.pingInterval = const Duration(seconds: 30);
        try {
          await for (final raw in ws) {
            if (_closed) break;
            if (raw is! String || raw.length > 131072) {
              await ws.close(1009);
              break;
            }
            final msg = jsonDecode(raw);
            if (msg is! Map<String, dynamic>) {
              await ws.close(1003);
              break;
            }
            _receive(client, msg);
          }
        } on FormatException {
          await ws.close(1003);
        } finally {
          _clients.remove(client);
          if (client.name != null) _online.remove(client.name);
          _release(client);
        }
        return;
      }
      final path = request.uri.path;
      final file = path == '/' || path == '/index.html'
          ? 'index.html'
          : RegExp(r'^/assets/[a-zA-Z0-9_-]+\.(js|css)$').hasMatch(path)
          ? path.substring(1)
          : null;
      final res = request.response;
      if (file == null || request.method != 'GET') {
        res.statusCode = 404;
      } else {
        try {
          final data = await rootBundle.load('assets/web/$file');
          res.headers.contentType = ContentType.parse(
            file.endsWith('.js')
                ? 'text/javascript'
                : file.endsWith('.css')
                ? 'text/css'
                : 'text/html; charset=utf-8',
          );
          res.add(
            data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
          );
        } on FlutterError {
          res.statusCode = 404;
        }
      }
      await res.close();
    } on IOException {
      /* Client disconnected during an upgrade or response. */
    }
  }

  void _receive(_Client client, Map<String, dynamic> m) {
    final type = m['type'];
    if (client.name == null) {
      final name = m['name'];
      if (type != 'login' ||
          name is! String ||
          name.trim() != name ||
          name.isEmpty ||
          name.length > 64) {
        unawaited(client.socket.close(1008));
        return;
      }
      if (_online.containsKey(name)) {
        client.error('用户名已在线，请更换用户名或退出另一台设备');
        return;
      }
      client.name = name;
      _online[name] = client;
      client.send({'type': 'online'});
      return;
    }
    if (type == 'dial') {
      final other = _online[m['to']];
      if (other == null) {
        client.error('对方未在线');
        return;
      }
      if (other == client) {
        client.error('请输入对方的用户名');
        return;
      }
      if (client.peer != null || other.peer != null) {
        client.error('线路忙，请稍后再拨');
        return;
      }
      final id = (++_nextId).toString();
      client.peer = other;
      other.peer = client;
      client.callId = other.callId = id;
      other.send({
        'type': 'pair',
        'id': id,
        'peer': client.name,
        'caller': false,
      });
      client.send({
        'type': 'pair',
        'id': id,
        'peer': other.name,
        'caller': true,
      });
      return;
    }
    if (client.peer == null || m['id'] != client.callId) return;
    if (type == 'release') {
      _release(client);
    } else if (const {'offer', 'answer', 'ice'}.contains(type)) {
      client.peer!.send({'type': type, 'id': client.callId, 'data': m['data']});
    }
  }

  void _release(_Client client) {
    final other = client.peer;
    if (other == null) return;
    final id = client.callId;
    client.peer = other.peer = null;
    client.callId = other.callId = null;
    other.send({'type': 'released', 'id': id});
  }

  Future<void> close() async {
    _closed = true;
    final stop = _server.close(force: true);
    await Future.wait([
      stop,
      for (final c in _clients.toList()) c.socket.close(1001),
    ]);
  }
}

class _Client {
  _Client(this.socket);
  final WebSocket socket;
  String? name, callId;
  _Client? peer;
  void send(Map<String, dynamic> msg) {
    if (socket.readyState == WebSocket.open) socket.add(jsonEncode(msg));
  }

  void error(String message) => send({'type': 'error', 'message': message});
}
