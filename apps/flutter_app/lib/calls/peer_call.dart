import 'dart:async';
import 'dart:convert';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import '../viewer/local_capture.dart';

typedef Json = Map<String, dynamic>;

class PeerCall {
  PeerCall(
    this.peer,
    this.caller,
    this.signal,
    this.refresh,
    this.report,
    this.ended,
    this.auto,
  );
  final String peer;
  final bool caller;
  final void Function(String, dynamic) signal;
  final void Function() refresh;
  final void Function(String) report, ended;
  final bool Function() auto;
  final renderer = RTCVideoRenderer();
  RTCPeerConnection? _pc;
  RTCDataChannel? _dc;
  MediaStream? local;
  LocalCapture? capture;
  Future<void>? _saving;
  bool get saving => _saving != null;
  String phase = 'connecting';
  DateTime? startTime;
  bool closed = false,
      remoteCamera = true,
      remoteMic = true,
      _invited = false,
      _flipping = false;
  bool _hasRemoteDescription = false;
  final _early = <RTCIceCandidate>[];
  Timer? _timer;
  Future<void> _work = Future.value();
  void enqueue(Future<void> Function() fn) {
    _work = _work
        .then((_) async {
          if (!closed) await fn();
        })
        .catchError((Object e) {
          if (!closed) ended('连接失败，请检查权限与网络');
        });
  }

  Future<void> setup() async {
    _timer = Timer(const Duration(seconds: 60), () => ended('等待接听超时'));
    await renderer.initialize();
    if (closed) {
      await renderer.dispose();
      return;
    }
    final pc = await createPeerConnection({
      'iceServers': [],
      'sdpSemantics': 'unified-plan',
    });
    if (closed) {
      await pc.dispose();
      return;
    }
    _pc = pc;
    pc.onIceCandidate = (c) {
      if (closed || c.candidate == null) return;
      if (_open) {
        unawaited(send('ice', c.toMap()));
      } else {
        signal('ice', c.toMap());
      }
    };
    pc.onTrack = (ev) {
      if (closed || ev.streams.isEmpty || ev.track.kind != 'video') return;
      renderer.srcObject = ev.streams.first;
      capture = LocalCapture(ev.track, report);
      refresh();
    };
    pc.onConnectionState = (s) {
      if (!closed && s == RTCPeerConnectionState.RTCPeerConnectionStateFailed) {
        ended('通话连接中断');
      }
    };
    pc.onDataChannel = _bind;
    if (caller) {
      _bind(await pc.createDataChannel('calls', RTCDataChannelInit()));
      await _describe('offer', false);
    }
  }

  bool get _open => _dc?.state == RTCDataChannelState.RTCDataChannelOpen;
  Future<void> send(String type, [dynamic data]) async {
    if (!closed && _open) {
      await _dc!.send(
        RTCDataChannelMessage(jsonEncode({'type': type, 'data': data})),
      );
    }
  }

  void _bind(RTCDataChannel dc) {
    _dc = dc;
    void opened() {
      if (caller && !_invited && _open) {
        _invited = true;
        unawaited(send('invite'));
      }
    }

    dc.onDataChannelState = (s) {
      opened();
      if (!closed && s == RTCDataChannelState.RTCDataChannelClosed) {
        ended('通话已结束');
      }
    };
    dc.onMessage = (m) => enqueue(() async {
      final v = jsonDecode(m.text) as Json;
      final type = v['type'], data = v['data'];
      if (type == 'invite' && !caller && phase == 'connecting') {
        phase = 'ringing';
        refresh();
        if (auto()) await accept();
      } else if (type == 'accept' && caller && phase == 'connecting') {
        phase = 'joining';
        refresh();
        if (await _media()) await _describe('offer', true);
      } else if (type == 'offer' && !caller && phase == 'joining') {
        await _remote(type, data);
        await _describe('answer', true);
        _active();
      } else if (type == 'answer' && caller && phase == 'joining') {
        await _remote(type, data);
        _active();
      } else if (type == 'end') {
        ended(data == 'reject' ? '对方已拒接' : '通话已结束');
      } else if (type == 'ice') {
        await _ice(data);
      } else if (type == 'state') {
        remoteCamera = data['camera'] == true;
        remoteMic = data['mic'] == true;
        refresh();
      } else if (type == 'flip' && phase == 'active') {
        await send('flipped', await flip());
      } else if (type == 'flipped') {
        report(data == true ? '对方镜头已切换' : '对方镜头无法切换');
      }
    });
    opened();
  }

  Future<void> bootstrap(String type, Json data) async {
    if (type == 'ice') {
      await _ice(data);
      return;
    }
    if (phase != 'connecting' || _open) return;
    await _remote(type, data);
    if (type == 'offer') await _describe('answer', false);
  }

  Future<void> _ice(Json data) async {
    final c = RTCIceCandidate(
      data['candidate'],
      data['sdpMid'],
      data['sdpMLineIndex'],
    );
    if (!_hasRemoteDescription) {
      _early.add(c);
    } else {
      await _pc!.addCandidate(c);
    }
  }

  Future<void> _remote(String type, Json data) async {
    await _pc!.setRemoteDescription(RTCSessionDescription(data['sdp'], type));
    _hasRemoteDescription = true;
    for (final c in _early) {
      await _pc!.addCandidate(c);
    }
    _early.clear();
  }

  Future<void> _describe(String type, bool direct) async {
    final pc = _pc!;
    final options = {
      'mandatory': {
        'OfferToReceiveAudio': direct,
        'OfferToReceiveVideo': direct,
      },
    };
    final d = type == 'offer'
        ? await pc.createOffer(options)
        : await pc.createAnswer(options);
    await pc.setLocalDescription(d);
    if (closed) return;
    if (direct) {
      await send(type, d.toMap());
    } else {
      signal(type, d.toMap());
    }
  }

  Future<bool> _media() async {
    final media = await navigator.mediaDevices.getUserMedia({
      'audio': true,
      'video': {'facingMode': 'user'},
    });
    if (closed) {
      await _stop(media);
      return false;
    }
    local = media;
    for (final track in media.getTracks()) {
      await _pc!.addTrack(track, media);
    }
    return true;
  }

  Future<void> accept() async {
    if (phase != 'ringing') return;
    phase = 'joining';
    refresh();
    try {
      if (await _media()) await send('accept');
    } catch (_) {
      if (!closed) ended('无法开启摄像头或麦克风');
    }
  }

  void _active() {
    if (closed) return;
    phase = 'active';
    startTime = DateTime.now();
    _timer?.cancel();
    refresh();
  }

  bool enabled(String kind) =>
      local?.getTracks().where((t) => t.kind == kind).firstOrNull?.enabled ==
      true;
  Future<void> toggle(String kind) async {
    final t = local?.getTracks().where((t) => t.kind == kind).firstOrNull;
    if (t == null) return;
    t.enabled = !t.enabled;
    refresh();
    await send('state', {'camera': enabled('video'), 'mic': enabled('audio')});
  }

  Future<bool> flip() async {
    if (_flipping || !enabled('video')) return false;
    _flipping = true;
    try {
      final cameras = await Helper.cameras;
      if (cameras.length < 2) return false;
      await Helper.switchCamera(local!.getVideoTracks().single);
      return true;
    } catch (_) {
      return false;
    } finally {
      _flipping = false;
    }
  }

  Future<void> saveMedia(bool photo) async {
    final cap = capture;
    if (cap == null || saving) return;
    try {
      _saving = photo
          ? cap.screenshot()
          : cap.recording
          ? cap.stop()
          : cap.start();
      refresh();
      await _saving;
    } catch (_) {
      report('保存失败，请稍后重试');
    } finally {
      _saving = null;
      refresh();
    }
  }

  Future<void> _stop(MediaStream s) async {
    for (final t in s.getTracks()) {
      await t.stop();
    }
    await s.dispose();
  }

  Future<void> close() async {
    if (closed) return;
    closed = true;
    _timer?.cancel();
    final stream = local;
    if (stream != null) await _stop(stream);
    try {
      await _saving;
      await capture?.stop();
    } finally {
      await _dc?.close();
      await _pc?.close();
      await _pc?.dispose();
      if (renderer.textureId != null) await renderer.dispose();
    }
  }
}
