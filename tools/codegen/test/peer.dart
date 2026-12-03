import 'dart:convert';
import 'dart:io';
import 'package:monitor_protocol/monitor_protocol.dart';

Future<void> main() async {
  final cases = jsonDecode(await stdin.transform(utf8.decoder).join()) as List;
  final results = [];
  for (final item in cases) {
    try {
      final data = decodeProtocol(item['schema'], item['wire']);
      results.add({'wire': jsonEncode(data)});
    } on ProtocolError catch (error) {
      results.add({'error': error.code});
    }
  }
  final cap = Capabilities.decode(
    '{"video":true,"audio":false,"talk":true,"capture":false,"switchCamera":false}',
  );
  if (!canUse(cap, DeviceRole.viewer, Feature.video) ||
      canUse(cap, DeviceRole.viewer, Feature.talk) ||
      !canUse(cap, DeviceRole.operator, Feature.talk) ||
      canUse(cap, DeviceRole.operator, Feature.events)) {
    throw StateError('Capability gate mismatch');
  }
  final cursor = EventAckMessage.decode(
    '{"v":1,"type":"event.ack","id":"m","ts":0,"requestId":"r","payload":{"serverEpoch":"e","lastSeq":"9007199254740993"}}',
  );
  if (cursor.payload.lastSeq != '9007199254740993')
    throw StateError('Cursor mismatch');
  stdout.write(jsonEncode(results));
}
