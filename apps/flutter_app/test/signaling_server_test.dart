import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:pet_monitor/calls/signaling_server.dart';

void main() {
  if (Platform.environment['PET_TEST_HOST_BROWSER'] == '1') {
    test(
      'Chrome calls interoperate with the native signaling service',
      () async {
        final host = await SignalingServer.start(
          address: InternetAddress.loopbackIPv4,
          port: 0,
        );
        addTearDown(host.close);
        final result = await Process.run(
          Platform.environment['NODE_BINARY'] ?? 'node',
          ['../web_app/test/media/smoke.mjs', '--calls'],
          environment: {'VITE_CALL_URL': host.endpoint.toString()},
        );
        expect(
          result.exitCode,
          0,
          reason: '${result.stdout}\n${result.stderr}',
        );
      },
      timeout: const Timeout(Duration(seconds: 60)),
    );
  }
  test(
    'native host pairs clients, relays only the active call, and releases disconnected peers',
    () async {
      final server = await SignalingServer.start(
        address: InternetAddress.loopbackIPv4,
        port: 0,
      );
      addTearDown(server.close);
      Future<({WebSocket ws, StreamIterator<dynamic> messages})> connect(
        String name,
      ) async {
        final ws = await WebSocket.connect(server.endpoint.toString());
        final messages = StreamIterator(ws);
        addTearDown(() async {
          await messages.cancel();
          await ws.close();
        });
        ws.add(jsonEncode({'type': 'login', 'name': name}));
        return (ws: ws, messages: messages);
      }

      Future<Map<String, dynamic>> next(StreamIterator<dynamic> it) async {
        expect(await it.moveNext().timeout(const Duration(seconds: 4)), isTrue);
        return jsonDecode(it.current as String);
      }

      final a = await connect('a'),
          b = await connect('b'),
          duplicate = await connect('b');
      expect((await next(a.messages))['type'], 'online');
      expect((await next(b.messages))['type'], 'online');
      expect((await next(duplicate.messages))['type'], 'error');
      a.ws.add('{"type":"dial","to":"b"}');
      final pair = await next(b.messages), id = pair['id'];
      expect(pair, {'type': 'pair', 'peer': 'a', 'id': id, 'caller': false});
      expect(await next(a.messages), {
        'type': 'pair',
        'peer': 'b',
        'id': id,
        'caller': true,
      });
      a.ws.add('{"type":"release","id":"stale"}');
      a.ws.add(
        jsonEncode({
          'type': 'offer',
          'id': id,
          'data': {'sdp': 'test'},
        }),
      );
      expect((await next(b.messages))['data'], {'sdp': 'test'});
      await a.ws.close();
      expect(await next(b.messages), {'type': 'released', 'id': id});
      b.ws.add('{"type":"dial","to":"a"}');
      expect((await next(b.messages))['type'], 'error');
    },
  );
}
