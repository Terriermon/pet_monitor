import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pet_monitor/host/host_controls.dart';
import 'package:pet_monitor/host/viewing_key.dart';

void main() {
  testWidgets('监听只能在输入密钥后开启，再次启动需要重新输入', (tester) async {
    await tester.binding.setSurfaceSize(const Size(480, 1100));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    const channel = MethodChannel('pet_monitor/host');
    var active = false;
    String? verifier;
    final messages = <String>[];
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'status') {
        return {
          'hasKey': verifier != null,
          'active': active,
          'state': active ? '运行中' : '已停止',
          'frames': 0,
          'network': 'wifi',
          'textureId': active ? 42 : null,
        };
      }
      messages.add(call.method);
      if (call.method == 'initializeKey') verifier = call.arguments as String;
      if (call.method == 'start') {
        if (call.arguments['token'] != verifier) {
          throw PlatformException(code: 'key', message: '密钥不正确');
        }
        active = true;
      }
      if (call.method == 'stop') active = false;
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: ListView(children: const [HostControls()])),
      ),
    );
    expect(
      tester.widget<TextField>(find.byType(TextField)).obscureText,
      isFalse,
    );
    final button = find.byType(FilledButton);
    expect(tester.widget<FilledButton>(button).onPressed, isNull);
    await tester.enterText(find.byType(TextField), '  ');
    expect(tester.widget<FilledButton>(button).onPressed, isNull);
    await tester.enterText(find.byType(TextField), '看猫 1');
    await tester.pump();
    await tester.ensureVisible(button);
    await tester.tap(button);
    await tester.pumpAndSettle();
    expect(messages, ['initializeKey', 'start']);
    expect(find.byType(Texture), findsOneWidget);
    expect(find.text('当前网络：Wi-Fi'), findsOneWidget);
    expect(find.text('翻转摄像头'), findsOneWidget);
    expect(verifier, viewingToken('看猫 1'));
    await tester.pump();
    await tester.ensureVisible(button);
    await tester.tap(button);
    await tester.pumpAndSettle();
    expect(tester.widget<FilledButton>(button).onPressed, isNull);
    await tester.enterText(find.byType(TextField), '错误');
    await tester.pump();
    await tester.ensureVisible(button);
    await tester.tap(button);
    await tester.pumpAndSettle();
    expect(find.text('密钥不正确'), findsOneWidget);
    expect(active, isFalse);
    await tester.pumpWidget(const SizedBox());
  });
}
