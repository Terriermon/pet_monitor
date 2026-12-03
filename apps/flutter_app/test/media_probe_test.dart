import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:pet_monitor/host/media_probe.dart';

class SilentStream extends Fake implements MediaStream {
  @override
  List<MediaStreamTrack> getAudioTracks() => [];
}

void main() {
  test(
    'loopback signaling checks origin, reuses user keys and releases sessions',
    () async {
      var key = 'custom-viewer-credential-012345';
      final host = MediaProbe(SilentStream(), (value) async => value == key);
      final port = await host.start(port: 0);
      final url = 'ws://127.0.0.1:$port/api/v1/ws';
      addTearDown(host.close);
      await expectLater(
        WebSocket.connect(
          url,
          headers: {'Origin': 'https://unrelated.invalid'},
        ),
        throwsA(isA<WebSocketException>()),
      );
      Future<Map<String, dynamic>> login(String value) async {
        final socket = await WebSocket.connect(url);
        final rx = StreamIterator(socket);
        try {
          socket.add(
            jsonEncode({
              'v': 1,
              'type': 'auth',
              'id': 'm',
              'requestId': 'r',
              'ts': 1,
              'payload': {'token': value},
            }),
          );
          expect(await rx.moveNext(), isTrue);
          return jsonDecode(rx.current as String);
        } finally {
          await socket.close();
          await rx.cancel();
        }
      }

      expect(
        (await login('wrong-test-credential-00001'))['payload']['code'],
        'FORBIDDEN',
      );
      final first = key;
      final ok = await login(first);
      expect(ok['type'], 'auth.ok');
      expect(ok['payload']['role'], 'viewer');
      expect(ok['payload']['capabilities']['talk'], false);
      expect((await login(first))['type'], 'auth.ok');
      key = 'replacement-viewer-credential-012345';
      expect((await login(first))['payload']['code'], 'FORBIDDEN');
      expect((await login(key))['type'], 'auth.ok');
    },
  );
}
