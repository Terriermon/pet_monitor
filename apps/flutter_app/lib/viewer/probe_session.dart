import 'dart:async';
import '../host/viewing_key.dart';
import 'local_capture.dart';
import 'dart:convert';
import 'dart:io';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:monitor_protocol/monitor_protocol.dart' as protocol;

/// One desktop viewing attempt, including all of its native resources.
class ProbeSession {
  ProbeSession(this.report);
  final void Function(String) report;
  LocalCapture? capture;
  String hostNetwork = '等待设备上报';
  bool _canSwitch = false;
  String? _cameraRequest;
  bool get cameraReady =>
      !_closed && _answered && _canSwitch && _cameraRequest == null;
  Future<void>? _captureAction;
  bool get captureReady =>
      !_closed && capture != null && _captureAction == null;

  void selectCamera(String facing) {
    if (!cameraReady) return;
    _cameraRequest = _next();
    _send(
      'camera.switch',
      {'facing': facing},
      request: _cameraRequest,
      media: true,
    );
    report('正在切换摄像头');
  }

  Future<void> saveMedia(bool snapshot) async {
    if (!captureReady) return;
    final c = capture!;
    _captureAction = snapshot
        ? c.screenshot()
        : c.recording
        ? c.stop()
        : c.start();
    report(snapshot ? '正在截图' : '正在处理录像');
    try {
      await _captureAction;
    } catch (_) {
      report('媒体文件保存失败');
    } finally {
      _captureAction = null;
    }
  }

  final renderer = RTCVideoRenderer();
  WebSocket? _socket;
  RTCPeerConnection? _peer;
  MediaStream? _mic;
  RTCRtpSender? _sender;
  bool _closed = false,
      _allowTalk = false,
      _answered = false,
      _changing = false;
  bool get talkReady => !_closed && _answered && _allowTalk && _sender != null;
  bool get talking => _mic != null;
  Map<String, dynamic>? _scope;
  int _counter = 0;
  final _early = <RTCIceCandidate>[];

  String _next() =>
      'native-${DateTime.now().microsecondsSinceEpoch}-${_counter++}';
  void _send(
    String type,
    Map<String, dynamic> payload, {
    String? request,
    bool media = false,
  }) {
    if (_socket?.readyState != WebSocket.open) return;
    _socket!.add(
      jsonEncode({
        'v': 1,
        'type': type,
        'id': _next(),
        'ts': DateTime.now().millisecondsSinceEpoch,
        'payload': payload,
        'requestId': ?request,
        if (media) ...?_scope,
      }),
    );
  }

  Future<void> run(String key) async {
    final startRequest = _next();
    final elapsed = Stopwatch()..start();
    Timer? firstFrame;
    bool rendererReady = false;
    try {
      await renderer.initialize();
      rendererReady = true;
      if (_closed) return;
      renderer.onFirstFrameRendered = () {
        if (!_closed) {
          firstFrame?.cancel();
          final track = renderer.srcObject?.getVideoTracks().firstOrNull;
          if (track != null) capture ??= LocalCapture(track, report);
          report('已收到视频帧（${elapsed.elapsedMilliseconds} ms）');
        }
      };
      final socket = _socket = await WebSocket.connect(
        'ws://127.0.0.1:8081/api/v1/ws',
      );
      if (_closed) return;
      firstFrame = Timer(const Duration(seconds: 20), () {
        report('等待首帧超时');
        close();
      });
      _send('auth', {'token': viewingToken(key)}, request: _next());
      await for (final raw in socket) {
        if (_closed) break;
        final m =
            protocol.decodeProtocol('Message', raw as String)
                as Map<String, dynamic>;
        final p = m['payload'] as Map<String, dynamic>;
        if (m['type'] == 'device.state') {
          hostNetwork =
              const {
                'wifi': 'Wi-Fi',
                'cellular': '数据流量',
                'other': '其他网络',
                'offline': '离线',
              }[p['network']] ??
              '未知';
          report('监控端网络：$hostNetwork');
          continue;
        }
        if (m['type'] == 'error') {
          if (_cameraRequest != null && m['requestId'] == _cameraRequest) {
            _cameraRequest = null;
            report(p['message'] as String);
            continue;
          }
          report(p['message'] as String);
          break;
        }
        if (m['type'] == 'auth.ok') {
          _canSwitch =
              p['role'] == 'operator' &&
              p['capabilities']['switchCamera'] == true;
          _allowTalk =
              m['payload']['role'] == 'operator' &&
              p['capabilities']['talk'] == true;
          _send('monitor.start', {
            'video': true,
            'audio': p['capabilities']['audio'],
            'profile': 'saver',
          }, request: startRequest);
          continue;
        }
        if (m['type'] == 'monitor.started' &&
            m['requestId'] == startRequest &&
            _peer == null) {
          _scope = {'sessionId': m['sessionId'], 'generation': m['generation']};
          final pc = _peer = await createPeerConnection({
            'iceServers': [],
            'sdpSemantics': 'unified-plan',
          });
          pc.onIceCandidate = (c) =>
              _send('rtc.candidate', c.toMap(), media: true);
          pc.onTrack = (event) {
            if (!_closed &&
                event.streams.isNotEmpty &&
                event.track.kind == 'video') {
              renderer.srcObject = event.streams.first;
            }
          };
          report('正在协商媒体');
          continue;
        }
        final pc = _peer;
        if (pc == null ||
            m['sessionId'] != _scope?['sessionId'] ||
            m['generation'] != _scope?['generation']) {
          continue;
        }
        switch (m['type']) {
          case 'rtc.offer':
            await pc.setRemoteDescription(
              RTCSessionDescription(p['sdp'], 'offer'),
            );
            for (final c in _early) {
              await pc.addCandidate(c);
            }
            _early.clear();
            if (_allowTalk) {
              for (final t in await pc.getTransceivers()) {
                if (t.receiver.track?.kind == 'audio') {
                  await t.setDirection(TransceiverDirection.SendRecv);
                  _sender = t.sender;
                }
              }
            }
            final answer = await pc.createAnswer();
            await pc.setLocalDescription(answer);
            _send(
              'rtc.answer',
              {'sdp': answer.sdp},
              media: true,
              request: m['requestId'],
            );
            _answered = true;
            report('等待视频');
          case 'rtc.candidate':
            if (p['candidate'] == null) continue;
            final c = RTCIceCandidate(
              p['candidate'],
              p['sdpMid'],
              p['sdpMLineIndex'],
            );
            if (_answered) {
              await pc.addCandidate(c);
            } else if (_early.length < 128) {
              _early.add(c);
            } else {
              throw StateError('ICE queue full');
            }
          case 'camera.switched':
            if (m['requestId'] == _cameraRequest) {
              _cameraRequest = null;
              report(p['facing'] == 'front' ? '已启用前置摄像头' : '已启用后置摄像头');
            }
          case 'audio.talked':
            report(p['enabled'] == true ? '对讲已开启' : '对讲已关闭');
          case 'monitor.stopped':
            return;
        }
      }
    } finally {
      _closed = true;
      firstFrame?.cancel();
      try {
        await _captureAction;
        await capture?.stop();
      } catch (_) {
        report('媒体文件保存失败');
      }
      await _releaseMic();
      try {
        if (_peer != null) {
          try {
            await _peer!.close();
          } finally {
            await _peer!.dispose();
          }
        }
      } finally {
        await _socket?.close();
        if (rendererReady) {
          renderer.srcObject = null;
          await renderer.dispose();
        }
      }
    }
  }

  Future<void> toggleTalk() async {
    if (!talkReady || _changing) return;
    _changing = true;
    try {
      if (_mic == null) {
        final m = await navigator.mediaDevices.getUserMedia({
          'audio': true,
          'video': false,
        });
        _mic = m;
        if (_closed) {
          await _releaseMic();
          return;
        }
        await _sender!.replaceTrack(m.getAudioTracks().single);
      } else {
        await _releaseMic();
        await _sender!.replaceTrack(null);
      }
      if (!_closed) {
        _send(
          'audio.talk',
          {'enabled': talking},
          media: true,
          request: _next(),
        );
      }
    } catch (_) {
      await _releaseMic();
      rethrow;
    } finally {
      _changing = false;
    }
  }

  Future<void> _releaseMic() async {
    final m = _mic;
    _mic = null;
    if (m != null) {
      for (final track in m.getTracks()) {
        await track.stop();
      }
      await m.dispose();
    }
  }

  void close() {
    if (_closed) return;
    if (_scope != null) {
      _send(
        'monitor.stop',
        {'reason': 'viewer exit'},
        media: true,
        request: _next(),
      );
    }
    _closed = true;
    unawaited(_socket?.close());
  }
}
