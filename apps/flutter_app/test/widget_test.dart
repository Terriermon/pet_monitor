import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pet_monitor/main.dart';

void main() {
  testWidgets('首次启动展示登录页', (tester) async {
    await tester.pumpWidget(const PetMonitorApp());
    expect(find.text('登录通话台'), findsOneWidget);
    expect(find.text('用户名'), findsOneWidget);
    expect(find.text('服务地址'), findsOneWidget);
    await tester.tap(find.byType(Switch));
    await tester.pumpAndSettle();
    expect(find.text('服务地址'), findsNothing);
    await tester.tap(find.byType(Switch));
    await tester.pumpAndSettle();
    expect(find.text('服务地址'), findsOneWidget);
    final fields = find.byType(TextField);
    await tester.enterText(fields.first, '测试用户');
    expect(
      tester.widget<FilledButton>(find.byType(FilledButton)).onPressed,
      isNull,
    );
    await tester.enterText(fields.last, 'ftp://example.com');
    await tester.pumpAndSettle();
    expect(
      tester.widget<FilledButton>(find.byType(FilledButton)).onPressed,
      isNotNull,
    );
    await tester.ensureVisible(find.byType(FilledButton));
    await tester.tap(find.byType(FilledButton));
    await tester.pumpAndSettle();
    expect(find.textContaining('请输入有效的服务地址'), findsOneWidget);
  });
}
