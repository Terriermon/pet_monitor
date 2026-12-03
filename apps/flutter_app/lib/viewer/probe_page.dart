import 'package:flutter/material.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'probe_session.dart';

class ProbePage extends StatefulWidget {
  const ProbePage({super.key});
  @override
  State<ProbePage> createState() => _ProbePageState();
}

class _ProbePageState extends State<ProbePage> {
  final keyField = TextEditingController();
  ProbeSession? session;
  String status = '等待连接';
  bool changing = false;
  void report(String text) {
    if (mounted) setState(() => status = text);
  }

  Future<void> connect() async {
    final s = ProbeSession(report);
    final key = keyField.text;
    keyField.clear();
    setState(() {
      session = s;
      status = '正在连接';
    });
    try {
      await s.run(key);
      if (!status.contains('保存') &&
          status != '等待首帧超时' &&
          status != '无法执行该验证请求') {
        report('连接已结束');
      }
    } catch (_) {
      report('无法完成连接，请检查 USB 信令转发与手机密钥');
    } finally {
      if (mounted) setState(() => session = null);
    }
  }

  @override
  void dispose() {
    session?.close();
    keyField.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      TextField(
        controller: keyField,
        decoration: const InputDecoration(labelText: '自定义查看密钥'),
        autocorrect: false,
        enableSuggestions: false,
        enabled: session == null,
        onChanged: (_) => setState(() {}),
      ),
      FilledButton(
        onPressed: session != null
            ? session!.close
            : keyField.text.trim().isEmpty
            ? null
            : connect,
        child: Text(session == null ? '连接' : '断开'),
      ),
      Text(status),
      if (session != null)
        AspectRatio(aspectRatio: 4 / 3, child: RTCVideoView(session!.renderer)),
      if (session != null) ...[
        Text('监控端网络：${session!.hostNetwork}'),
        Wrap(
          spacing: 8,
          children: [
            for (final facing in ['front', 'back'])
              OutlinedButton(
                onPressed: session!.cameraReady
                    ? () => session!.selectCamera(facing)
                    : null,
                child: Text(facing == 'front' ? '前置镜头' : '后置镜头'),
              ),
            for (final snapshot in [true, false])
              OutlinedButton(
                onPressed: session!.captureReady
                    ? () async {
                        await session?.saveMedia(snapshot);
                        if (mounted) setState(() {});
                      }
                    : null,
                child: Text(
                  snapshot
                      ? '截图'
                      : session!.capture?.recording == true
                      ? '停止并保存录像'
                      : '开始录像',
                ),
              ),
          ],
        ),
      ],
      if (session?.talkReady == true)
        OutlinedButton(
          onPressed: changing
              ? null
              : () async {
                  setState(() => changing = true);
                  try {
                    await session?.toggleTalk();
                  } catch (_) {
                    report('麦克风不可用，请检查设备权限');
                  } finally {
                    if (mounted) setState(() => changing = false);
                  }
                },
          child: Text(session!.talking ? '关闭对讲' : '开启对讲'),
        ),
    ],
  );
}
