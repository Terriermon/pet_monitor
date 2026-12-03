import 'dart:async';
import 'viewing_key.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

class HostControls extends StatefulWidget {
  const HostControls({super.key});
  @override
  State<HostControls> createState() => _HostControlsState();
}

class _HostControlsState extends State<HostControls> {
  static const channel = MethodChannel('pet_monitor/host');
  Timer? timer;
  bool share = true;
  final keyField = TextEditingController();
  bool hasKey = false;
  bool audio = false, busy = false, active = false;
  String status = '已停止', error = '';
  int frames = 0;
  int? textureId;
  double aspectRatio = 4 / 3;
  String network = 'unknown';
  static const networks = {
    'wifi': 'Wi-Fi',
    'cellular': '数据流量',
    'offline': '离线',
    'other': '其他网络',
  };

  @override
  void initState() {
    super.initState();
    refresh();
    timer = Timer.periodic(const Duration(seconds: 3), (_) => refresh());
  }

  Future<void> refresh() async {
    try {
      final s = await channel.invokeMapMethod<String, dynamic>('status');
      if (!mounted || s == null) return;
      if (active == s['active'] &&
          status == s['state'] &&
          frames == s['frames'] &&
          network == s['network'] &&
          textureId == s['textureId'] &&
          hasKey == (s['hasKey'] == true)) {
        return;
      }
      setState(() {
        active = s['active'] == true;
        status = s['state'];
        frames = s['frames'];
        aspectRatio = (s['aspectRatio'] as num?)?.toDouble() ?? 4 / 3;
        textureId = s['textureId'];
        network = s['network'] ?? 'unknown';
        hasKey = s['hasKey'] == true;
      });
    } on MissingPluginException {
      // No host platform channel in widget tests.
    }
  }

  Future<void> toggle() async {
    setState(() {
      busy = true;
      error = '';
    });
    try {
      final token = viewingToken(keyField.text);
      if (!active && !hasKey) {
        await channel.invokeMethod<void>('initializeKey', token);
      }
      await channel.invokeMethod<void>(active ? 'stop' : 'start', {
        'token': token,
        'audio': audio,
        'share': share,
      });
      keyField.clear();
      await refresh();
    } on PlatformException catch (e) {
      if (mounted) setState(() => error = e.message ?? '无法启动监控');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  void dispose() {
    timer?.cancel();
    keyField.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      const Divider(height: 40),
      const Text('本机监控', style: TextStyle(fontSize: 20)),
      Text('服务：$status　采集帧数：$frames'),
      Text('当前网络：${networks[network] ?? '未知'}'),
      if (active && textureId != null) ...[
        AspectRatio(
          aspectRatio: aspectRatio,
          child: Texture(textureId: textureId!),
        ),
        OutlinedButton.icon(
          icon: const Icon(Icons.cameraswitch_outlined),
          label: const Text('翻转摄像头'),
          onPressed: busy
              ? null
              : () async {
                  setState(() {
                    busy = true;
                    error = '';
                  });
                  try {
                    await channel.invokeMethod<String>('switchCamera');
                  } on PlatformException {
                    if (mounted) setState(() => error = '无法切换摄像头');
                  } finally {
                    if (mounted) setState(() => busy = false);
                  }
                },
        ),
      ],
      CheckboxListTile(
        title: const Text('启用麦克风（分享时允许双向对讲）'),
        value: audio,
        onChanged: active || busy
            ? null
            : (v) => setState(() => audio = v == true),
      ),
      CheckboxListTile(
        title: const Text('允许测试查看端观看'),
        value: share,
        onChanged: active || busy
            ? null
            : (v) => setState(() => share = v == true),
      ),
      if (!active)
        TextField(
          controller: keyField,
          enabled: !busy,
          autocorrect: false,
          enableSuggestions: false,
          decoration: InputDecoration(
            labelText: hasKey ? '输入已设置的查看密钥' : '设置自定义查看密钥',
          ),
          onChanged: (_) => setState(() {}),
        ),
      if (!active && hasKey)
        TextButton(
          onPressed: busy || keyField.text.trim().isEmpty
              ? null
              : () async {
                  final token = viewingToken(keyField.text);
                  final confirm = await showDialog<bool>(
                    context: context,
                    builder: (context) => AlertDialog(
                      title: const Text('将输入的内容设为新密钥？'),
                      actions: [
                        TextButton(
                          onPressed: () => Navigator.pop(context, false),
                          child: const Text('取消'),
                        ),
                        FilledButton(
                          onPressed: () => Navigator.pop(context, true),
                          child: const Text('更换'),
                        ),
                      ],
                    ),
                  );
                  if (!mounted || confirm != true) return;
                  setState(() => busy = true);
                  try {
                    await channel.invokeMethod<void>('saveKey', token);
                    if (mounted) setState(() => error = '新密钥已保存');
                  } on PlatformException {
                    if (mounted) setState(() => error = '密钥保存失败');
                  } finally {
                    if (mounted) setState(() => busy = false);
                  }
                },
          child: const Text('更换已保存的密钥'),
        ),
      FilledButton(
        onPressed: busy || (!active && keyField.text.trim().isEmpty)
            ? null
            : toggle,
        child: Text(active ? '停止监听' : '开始监听'),
      ),
      if (error.isNotEmpty) Text(error),
    ],
  );
}
