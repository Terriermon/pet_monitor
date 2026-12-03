import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:shelf/shelf.dart' as shelf;
import 'package:shelf/shelf_io.dart' as shelf_io;

const probeText = 'pet-monitor-probe';

/// Synthetic reachability checks only. No camera or device data enters these sockets.
class ProbeServer {
  HttpServer? _http;
  RawDatagramSocket? _udp;
  final _clients = <WebSocket>{};
  bool _closed = false;

  Future<int> start(InternetAddress address, {int port = 8080}) async {
    try {
      final server = _http = await HttpServer.bind(address, port);
      server.idleTimeout = const Duration(seconds: 5);
      final udp = _udp = await RawDatagramSocket.bind(address, server.port);
      udp.listen((event) {
        if (event != RawSocketEvent.read) return;
        final packet = udp.receive();
        if (packet != null &&
            packet.data.length == probeText.length &&
            ascii.decode(packet.data, allowInvalid: true) == probeText) {
          udp.send(packet.data, packet.address, packet.port);
        }
      });
      server.listen(_handle);
      return server.port;
    } catch (_) {
      await close();
      rethrow;
    }
  }

  Future<void> _handle(HttpRequest request) async {
    if (request.uri.path == '/probe/ws' &&
        WebSocketTransformer.isUpgradeRequest(request)) {
      if (_clients.length >= 4) {
        request.response.statusCode = 429;
        await request.response.close();
        return;
      }
      WebSocket? socket;
      try {
        socket = await WebSocketTransformer.upgrade(
          request,
          compression: CompressionOptions.compressionOff,
        );
        if (_closed) return;
        _clients.add(socket);
        final message = await socket.first.timeout(const Duration(seconds: 5));
        if (message == probeText) socket.add(probeText);
      } on Exception {
        // Interrupted or idle probe.
      } on StateError {
        // Peer closed before sending a message.
      } finally {
        _clients.remove(socket);
        await socket?.close();
      }
      return;
    }
    await shelf_io.handleRequest(request, (r) {
      if (r.method == 'GET' &&
          const {'health', 'api/v1/health'}.contains(r.url.path)) {
        return shelf.Response.ok(
          '{"v":1,"ok":true}',
          headers: {
            'content-type': 'application/json',
            'cache-control': 'no-store',
          },
        );
      }
      return shelf.Response.notFound('');
    });
  }

  Future<void> close() async {
    _closed = true;
    _udp?.close();
    for (final client in _clients.toList()) {
      unawaited(client.close());
    }
    await _http?.close(force: true);
  }
}
