// Debug-only, explicitly enabled from the monitor. USB carries signaling only.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:monitor_protocol/monitor_protocol.dart' as protocol;

final _random = Random.secure();
String _id() =>
    base64Url.encode(List.generate(18, (_) => _random.nextInt(256)));

class MediaProbe {
  MediaProbe(this.stream, this.verifyKey, {this.switchCamera, this.network});
  final Future<String> Function(String)? switchCamera;
  final Future<String> Function()? network;
  final MediaStream stream;
  final Future<bool> Function(String) verifyKey;
  final _runtime = _id();
  int _failures = 0;
  final _cooldown = Stopwatch();
  HttpServer? _server;
  WebSocket? _socket;
  bool _reserved = false, _closing = false;
  Future<void>? _session;

  Future<int> start({int port = 8081}) async {
    final server = _server = await HttpServer.bind(
      InternetAddress.loopbackIPv4,
      port,
    );
    server.listen(_connect);
    return server.port;
  }

  Future<void> _connect(HttpRequest r) async {
    final origin = r.headers.value('origin');
    if (r.uri.path != '/api/v1/ws' ||
        !WebSocketTransformer.isUpgradeRequest(r)) {
      r.response.statusCode = 404;
    } else if (origin != null &&
        !const {
          'http://127.0.0.1:5173',
          'http://localhost:5173',
        }.contains(origin)) {
      r.response.statusCode = 403;
    } else if (_reserved || _closing) {
      r.response.statusCode = 409;
    } else {
      _reserved = true;
      try {
        final socket = _socket = await WebSocketTransformer.upgrade(
          r,
          compression: CompressionOptions.compressionOff,
        );
        if (_closing) {
          await socket.close();
          return;
        }
        await (_session = _run(socket));
      } on Exception {
        // Malformed upgrades and broken connections terminate this attempt.
      } finally {
        _reserved = false;
        _socket = null;
        _session = null;
      }
      return;
    }
    await r.response.close();
  }

  Future<void> _run(WebSocket socket) async {
    RTCPeerConnection? peer;
    final sid = _id();
    final allowTalk = stream.getAudioTracks().isNotEmpty;
    var talking = false;
    MediaStreamTrack? incomingAudio;
    var authenticated = false, answered = false;
    final early = <RTCIceCandidate>[];
    var deadline = Timer(const Duration(seconds: 5), () => socket.close(1008));
    void send(
      String type,
      Map<String, dynamic> payload, {
      String? request,
      bool media = false,
    }) {
      if (_closing || socket.readyState != WebSocket.open) return;
      socket.add(
        jsonEncode({
          'v': 1,
          'id': _id(),
          'ts': DateTime.now().millisecondsSinceEpoch,
          'type': type,
          'payload': payload,
          'requestId': ?request,
          if (media) 'sessionId': sid,
          if (media) 'generation': 1,
        }),
      );
    }

    Timer? networkTimer;
    String? lastNetwork;
    Future<void> reportNetwork() async {
      final read = network;
      if (read == null) return;
      String value;
      try {
        value = await read();
      } catch (_) {
        value = 'unknown';
      }
      if (value == lastNetwork) return;
      lastNetwork = value;
      send('device.state', {
        'network': value,
        'updatedAt': DateTime.now().millisecondsSinceEpoch,
        'media': answered ? 'connected' : 'negotiating',
        'service': 'running',
        'thermal': 'unknown',
      });
    }

    try {
      await for (final raw in socket) {
        if (_closing) break;
        if (raw is! String) {
          throw const protocol.ProtocolError('INVALID_MESSAGE');
        }
        final m =
            protocol.decodeProtocol('Message', raw) as Map<String, dynamic>;
        final payload = m['payload'] as Map<String, dynamic>;
        final request = m['requestId'] as String?;
        if (!authenticated) {
          if (_cooldown.isRunning &&
              _cooldown.elapsed < const Duration(seconds: 30)) {
            throw const protocol.ProtocolError('RATE_LIMITED');
          }
          final token = payload['token'];
          if (m['type'] != 'auth' ||
              token is! String ||
              !await verifyKey(token)) {
            if (++_failures >= 5) {
              _failures = 0;
              _cooldown
                ..reset()
                ..start();
            }
            throw const protocol.ProtocolError('FORBIDDEN');
          }
          authenticated = true;
          _failures = 0;
          deadline.cancel();
          deadline = Timer(
            const Duration(seconds: 15),
            () => socket.close(1008),
          );
          send('auth.ok', {
            'deviceId': 'debug-host',
            'runtimeId': _runtime,
            'serverEpoch': _runtime,
            'role': allowTalk || switchCamera != null ? 'operator' : 'viewer',
            'capabilities': {
              'video': true,
              'audio': stream.getAudioTracks().isNotEmpty,
              'talk': allowTalk,
              'capture': false,
              'switchCamera': switchCamera != null,
            },
          }, request: request);
          if (network != null) {
            await reportNetwork();
            networkTimer = Timer.periodic(
              const Duration(seconds: 3),
              (_) => reportNetwork(),
            );
          }
          continue;
        }
        if (m.containsKey('sessionId') &&
            (m['sessionId'] != sid || m['generation'] != 1)) {
          continue;
        }
        switch (m['type']) {
          case 'monitor.start':
            if (peer != null || payload['video'] != true) {
              throw const protocol.ProtocolError('SESSION_CONFLICT');
            }
            peer = await createPeerConnection({
              'iceServers': [],
              'sdpSemantics': 'unified-plan',
            });
            send('monitor.started', {}, media: true, request: request);
            peer.onIceCandidate = (c) => send('rtc.candidate', {
              'candidate': c.candidate,
              'sdpMid': c.sdpMid,
              'sdpMLineIndex': c.sdpMLineIndex,
            }, media: true);
            peer.onTrack = (event) {
              if (event.track.kind == 'audio') {
                incomingAudio = event.track;
                event.track.enabled = allowTalk && talking;
              }
            };
            for (final track in stream.getTracks()) {
              if (track.kind == 'audio' && payload['audio'] != true) continue;
              await peer.addTransceiver(
                track: track,
                init: RTCRtpTransceiverInit(
                  direction: track.kind == 'audio' && allowTalk
                      ? TransceiverDirection.SendRecv
                      : TransceiverDirection.SendOnly,
                  streams: [stream],
                ),
              );
            }
            final offer = await peer.createOffer();
            await peer.setLocalDescription(offer);
            send(
              'rtc.offer',
              {'sdp': offer.sdp},
              media: true,
              request: request,
            );
          case 'rtc.answer':
            if (peer == null || answered) {
              throw const protocol.ProtocolError('SESSION_CONFLICT');
            }
            await peer.setRemoteDescription(
              RTCSessionDescription(payload['sdp'], 'answer'),
            );
            answered = true;
            for (final c in early) {
              await peer.addCandidate(c);
            }
            early.clear();
            deadline.cancel();
          case 'rtc.candidate':
            if (peer == null) {
              throw const protocol.ProtocolError('SESSION_NOT_FOUND');
            }
            if (payload['candidate'] == null) continue;
            final c = RTCIceCandidate(
              payload['candidate'],
              payload['sdpMid'],
              payload['sdpMLineIndex'],
            );
            if (answered) {
              await peer.addCandidate(c);
            } else if (early.length < 128) {
              early.add(c);
            } else {
              throw const protocol.ProtocolError('RATE_LIMITED');
            }
          case 'camera.switch':
            if (!answered || switchCamera == null) {
              throw const protocol.ProtocolError('FORBIDDEN');
            }
            try {
              final facing = await switchCamera!(payload['facing'] as String);
              send(
                'camera.switched',
                {'facing': facing},
                media: true,
                request: request,
              );
            } catch (_) {
              send('error', {
                'code': 'CAMERA_UNAVAILABLE',
                'message': '无法切换摄像头',
                'retryable': true,
              }, request: request);
            }
          case 'audio.talk':
            if (!allowTalk || !answered || incomingAudio == null) {
              throw const protocol.ProtocolError('FORBIDDEN');
            }
            talking = payload['enabled'] == true;
            incomingAudio!.enabled = talking;
            send(
              'audio.talked',
              {'enabled': talking},
              media: true,
              request: request,
            );
          case 'monitor.stop':
            send(
              'monitor.stopped',
              {'reason': 'viewer exit'},
              media: true,
              request: request,
            );
            return;
          default:
            throw const protocol.ProtocolError('FORBIDDEN');
        }
      }
    } on protocol.ProtocolError catch (e) {
      send('error', {
        'code': e.code,
        'message': '无法执行该验证请求',
        'retryable': false,
      });
    } catch (_) {
      send('error', {
        'code': 'MEDIA_FAILED',
        'message': '媒体协商失败',
        'retryable': true,
      });
    } finally {
      networkTimer?.cancel();
      deadline.cancel();
      try {
        if (peer != null) {
          try {
            await peer.close();
          } finally {
            await peer.dispose();
          }
        }
      } finally {
        await socket.close();
      }
    }
  }

  Future<void> close() async {
    _closing = true;
    await _server?.close(force: true);
    await _socket?.close();
    await _session;
  }
}
