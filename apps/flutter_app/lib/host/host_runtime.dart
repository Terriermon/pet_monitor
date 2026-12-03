import 'dart:io';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'probe_server.dart';
import 'media_probe.dart';

/// Runs in the foreground service's engine, independently of the UI isolate.
Future<void> runHost() async {
  WidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('pet_monitor/runtime');
  final probes = ProbeServer();
  MediaStream? stream;
  MediaProbe? mediaProbe;
  var facing = 'back';
  var switching = false;
  Future<String> switchCamera(String? target) async {
    if (switching) throw PlatformException(code: 'busy', message: '正在切换镜头');
    if (target == facing) return facing;
    switching = true;
    try {
      final front = await Helper.switchCamera(stream!.getVideoTracks().single);
      return facing = front ? 'front' : 'back';
    } finally {
      switching = false;
    }
  }

  late Future<void> startup;
  channel.setMethodCallHandler((call) async {
    if (call.method == 'switchCamera') return switchCamera(null);
    if (call.method != 'shutdown') throw MissingPluginException();
    await startup;
    await mediaProbe?.close();
    await probes.close();
    final media = stream;
    if (media != null) {
      for (final track in media.getTracks()) {
        await track.stop();
      }
      await media.dispose();
    }
  });
  Future<void> start() async {
    try {
      final config = (await channel.invokeMapMethod<String, dynamic>(
        'config',
      ))!;
      stream = await navigator.mediaDevices.getUserMedia({
        'video': {
          'facingMode': 'environment',
          'width': 320,
          'height': 240,
          'frameRate': 10,
        },
        'audio': config['audio'] == true,
      });
      await channel.invokeMethod<void>(
        'attach',
        stream!.getVideoTracks().single.id,
      );
      final address = InternetAddress(config['address'] as String);
      await probes.start(address);
      if (config['share'] == true) {
        mediaProbe = MediaProbe(
          stream!,
          (token) async =>
              await channel.invokeMethod<bool>('verifyKey', token) ?? false,
          switchCamera: (await Helper.cameras).length > 1 ? switchCamera : null,
          network: () async =>
              await channel.invokeMethod<String>('network') ?? 'unknown',
        );
        await mediaProbe!.start();
      }
      await channel.invokeMethod<void>(
        'ready',
        address.isLoopback ? '本机' : 'Tailnet',
      );
    } catch (e) {
      // Only expose the failure category. Socket and plugin errors can contain addresses.
      await channel.invokeMethod<void>(
        'failed',
        e is SocketException ? '探测端口绑定失败' : '相机采集初始化失败',
      );
    }
  }

  startup = start();
  await startup;
}
