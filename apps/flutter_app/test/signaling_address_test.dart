import 'package:flutter_test/flutter_test.dart';
import 'package:pet_monitor/calls/signaling_address.dart';

void main() {
  test('bare IPs use the fixed TCP port and signaling path', () {
    expect(
      signalingAddress(' 100.68.47.30 '),
      'ws://100.68.47.30:10086/calls/ws',
    );
    for (final input in ['fd7a:115c:a1e0::1', '[fd7a:115c:a1e0::1]']) {
      expect(
        signalingAddress(input),
        'ws://[fd7a:115c:a1e0::1]:10086/calls/ws',
      );
    }
    expect(
      signalingAddress('wss://100.68.47.30:8443/custom'),
      'wss://100.68.47.30:8443/custom',
    );
  });
  test(
    'accepts web origins, domain names and explicit WebSocket endpoints',
    () {
      expect(signalingAddress('  example.com  '), 'wss://example.com/calls/ws');
      expect(
        signalingAddress('https://example.com/'),
        'wss://example.com/calls/ws',
      );
      expect(
        signalingAddress('http://192.168.1.10:5173'),
        'ws://192.168.1.10:5173/calls/ws',
      );
      expect(
        signalingAddress('ws://[::1]:8080/custom'),
        'ws://[::1]:8080/custom',
      );
      expect(
        signalingAddress('wss://example.com/calls/ws'),
        'wss://example.com/calls/ws',
      );
    },
  );
  test('rejects unusable endpoints before requesting media permissions', () {
    for (final input in [
      '',
      'ws://',
      'https://a b',
      'ftp://server',
      'ws://host:99999',
      'https://me@host/#x',
    ]) {
      expect(signalingAddress(input), isNull, reason: input);
    }
  });
}
