import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:path_provider/path_provider.dart';
import 'peer_call.dart';
import 'signaling_address.dart';
import 'signaling_server.dart';

class CallHome extends StatefulWidget {
  const CallHome({super.key});
  @override
  State<CallHome> createState() => _CallHomeState();
}

class _CallHomeState extends State<CallHome> with WidgetsBindingObserver {
  final user = TextEditingController(), target = TextEditingController();
  static const permissions = MethodChannel('pet_monitor/permissions');
  final server = TextEditingController();
  bool hosting = false;
  bool savedHosting = false;
  SignalingServer? host;
  String? addressError;
  String? savedEndpoint;
  static const background = MethodChannel('pet_monitor/background_calls');
  (String, String, String, bool)? notificationState;
  Timer? loginDeadline;
  WebSocket? socket;
  PeerCall? call;
  String id = '', name = '', note = '', pending = '';
  bool busy = false, auto = true;
  List<String> missing = [];
  List<Json> history = [];
  File? file;
  String savedName = '';
  final scroll = ScrollController();
  bool showedRing = false;
  Future<void> writes = Future.value();
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    if (Platform.isAndroid) {
      background.setMethodCallHandler((event) async {
        if (event.method == 'unavailable') {
          report('后台通话服务未能启动，请回到应用检查权限');
          return;
        }
        final c = call;
        if (c == null || event.arguments != id) return;
        if (event.method == 'accept' && c.phase == 'ringing') await c.accept();
        if (event.method == 'hang') await hang();
      });
    }
    restore();
  }

  Future<void> restore() async {
    try {
      final dir = await getApplicationSupportDirectory();
      file = File('${dir.path}/call-account.json');
      if (!await file!.exists() || !mounted || busy) return;
      final data = jsonDecode(await file!.readAsString());
      if (!mounted ||
          busy ||
          user.text.isNotEmpty ||
          server.text.isNotEmpty ||
          hosting) {
        return;
      }
      hosting = savedHosting = data['hosting'] == true;
      savedName = data['name'];
      user.text = savedName;
      auto = data['auto'] != false;
      history = List<Json>.from(data['history']);
      savedEndpoint = signalingAddress(data['endpoint'] as String? ?? '');
      if (data['portVersion'] == null && savedEndpoint != null) {
        final old = Uri.parse(savedEndpoint!);
        if (old.scheme == 'ws' &&
            old.port == 52173 &&
            old.path == '/calls/ws' &&
            InternetAddress.tryParse(old.host) != null &&
            !old.hasQuery) {
          savedEndpoint = old.replace(port: signalingPort).toString();
        }
      }
      server.text = hosting ? '' : savedEndpoint ?? '';
      refresh();
      if (hosting || savedEndpoint != null) await login(restore: true);
    } catch (_) {
      /* First launch or unavailable store. */
    }
  }

  Future<void> syncBackground({bool force = false}) async {
    if (!Platform.isAndroid || !mounted) return;
    final state = name.isEmpty
        ? null
        : (call?.phase ?? 'idle', id, call?.peer ?? '', auto);
    if (!force && notificationState == state) return;
    notificationState = state;
    try {
      if (state == null) {
        await background.invokeMethod<void>('stop');
      } else {
        await background.invokeMethod<void>('sync', {
          'phase': state.$1,
          'id': state.$2,
          'peer': state.$3,
          'auto': state.$4,
        });
      }
    } on PlatformException {
      if (mounted && state == notificationState) {
        setState(() => note = '后台通话服务未能启动，请回到应用检查权限');
      }
    }
  }

  void refresh() {
    if (!mounted) return;
    unawaited(syncBackground());
    setState(() {});
    final ringing = call?.phase == 'ringing';
    if (ringing && !showedRing && scroll.hasClients) scroll.jumpTo(0);
    showedRing = ringing;
  }

  void report(String message) {
    note = message;
    refresh();
  }

  Future<void> persist({bool clear = false}) {
    final data = jsonEncode({
      'name': name,
      'endpoint': savedEndpoint,
      'portVersion': 1,
      'hosting': savedHosting,
      'auto': auto,
      'history': history,
    });
    return writes = writes
        .then((_) async {
          final f = file ??= File(
            '${(await getApplicationSupportDirectory()).path}/call-account.json',
          );
          if (clear) {
            if (await f.exists()) await f.delete();
            return;
          }
          final temp = File('${f.path}.tmp');
          await temp.writeAsString(data, flush: true);
          await temp.rename(f.path);
        })
        .catchError((Object _) {
          report('本地数据保存失败');
        });
  }

  Future<void> check(bool ask) async {
    try {
      missing =
          await permissions.invokeListMethod<String>(
            ask ? 'request' : 'status',
          ) ??
          [];
    } on MissingPluginException {
      missing = ['摄像头、麦克风（通话时确认）'];
    } on PlatformException {
      missing = ['摄像头、麦克风（请检查系统权限）'];
    }
    if (name.isNotEmpty) await syncBackground(force: true);
    refresh();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && name.isNotEmpty) check(false);
  }

  Future<void> login({bool restore = false}) async {
    final key = user.text.trim();
    if (key.isEmpty || busy) return;
    final remote = signalingAddress(server.text);
    if (!hosting && remote == null) {
      addressError = '请输入有效的服务地址，例如 100.68.47.30';
      refresh();
      return;
    }
    addressError = null;
    busy = true;
    report('');
    try {
      if (!restore) await check(true);
      if (!mounted) return;
      if (hosting) {
        final service = await SignalingServer.start();
        if (!mounted) {
          await service.close();
          return;
        }
        host = service;
      }
      final endpoint = host?.endpoint.toString() ?? remote!;
      final client = HttpClient();
      late final WebSocket ws;
      try {
        ws = await WebSocket.connect(
          endpoint,
          customClient: client,
        ).timeout(const Duration(seconds: 10));
      } finally {
        // Upgraded sockets are detached. Cancel any unfinished HTTP handshake.
        client.close(force: true);
      }
      if (!mounted) {
        await ws.close();
        return;
      }
      socket = ws;
      loginDeadline = Timer(const Duration(seconds: 10), () {
        if (socket != ws || !busy) return;
        socket = null;
        busy = false;
        unawaited(ws.close());
        unawaited(stopHost());
        report('服务未响应登录，请检查服务地址');
      });
      ws.pingInterval = const Duration(seconds: 20);
      ws.listen(
        (raw) {
          if (socket != ws) return;
          final m = jsonDecode(raw as String) as Json;
          switch (m['type']) {
            case 'online':
              loginDeadline?.cancel();
              busy = false;
              if (savedHosting != hosting ||
                  savedName != key ||
                  (!hosting &&
                      savedEndpoint != null &&
                      savedEndpoint != endpoint)) {
                auto = true;
                history = [];
              }
              if (savedEndpoint == null) auto = true;
              savedHosting = hosting;
              savedEndpoint = endpoint;
              savedName = key;
              name = key;
              persist();
              check(false);
              refresh();
            case 'error':
              pending = '';
              if (name.isEmpty) {
                loginDeadline?.cancel();
                socket = null;
                busy = false;
                ws.close();
                unawaited(stopHost());
              }
              report(m['message']);
            case 'pair':
              if (m['caller'] == true && pending.isEmpty) {
                send({'type': 'release', 'id': m['id']});
                return;
              }
              pending = '';
              id = m['id'];
              final cid = id;
              late final PeerCall session;
              session = PeerCall(
                m['peer'],
                m['caller'],
                (type, data) => send({'type': type, 'id': cid, 'data': data}),
                refresh,
                (s) {
                  if (call == session) report(s);
                },
                (s) {
                  if (call == session) finish(s);
                },
                () => auto,
              );
              call = session;
              note = '';
              session.enqueue(session.setup);
              refresh();
            case 'released':
              if (id == m['id']) finish('对方已结束连接');
            case 'offer':
            case 'answer':
            case 'ice':
              final c = call;
              if (id == m['id'] && c != null) {
                c.enqueue(() => c.bootstrap(m['type'], m['data']));
              }
          }
        },
        onDone: () => disconnected(ws),
        onError: (Object _) => disconnected(ws),
      );
      send({'type': 'login', 'name': key});
    } catch (_) {
      await stopHost();
      busy = false;
      report(
        hosting ? '无法启动本机通话服务，请确认网络已连接且端口 10086 可用' : '无法连接通话服务，请检查网络和服务地址',
      );
    }
  }

  Future<void> stopHost() async {
    final service = host;
    host = null;
    await service?.close();
  }

  void disconnected(WebSocket ws) {
    if (socket != ws) return;
    loginDeadline?.cancel();
    socket = null;
    unawaited(stopHost());
    finish('连接已断开，请重新登录');
    busy = false;
    pending = '';
    name = '';
    refresh();
  }

  void send(Json m) {
    if (socket?.readyState == WebSocket.open) socket!.add(jsonEncode(m));
  }

  void dial() {
    final to = target.text.trim();
    if (to.isEmpty || call != null || pending.isNotEmpty) return;
    pending = to;
    report('');
    send({'type': 'dial', 'to': to});
  }

  void finish(String message) {
    final c = call;
    call = null;
    if (c != null) {
      final start = c.startTime;
      if (start != null) {
        history.insert(0, {
          'peer': c.peer,
          'start': start.millisecondsSinceEpoch,
          'seconds': DateTime.now().difference(start).inSeconds,
        });
        history = history.take(100).toList();
        persist();
      }
      send({'type': 'release', 'id': id});
      id = '';
      unawaited(c.close());
    }
    pending = '';
    report(message);
  }

  Future<void> hang() async {
    final c = call;
    try {
      await c?.send('end', c.phase == 'ringing' ? 'reject' : 'hangup');
    } finally {
      if (call == c) finish('通话已结束');
    }
  }

  Future<void> logout() async {
    finish('');
    final ws = socket;
    socket = null;
    await ws?.close();
    await stopHost();
    hosting = savedHosting = false;
    busy = false;
    name = '';
    auto = true;
    history = [];
    missing = [];
    savedEndpoint = null;
    savedName = '';
    addressError = null;
    server.clear();
    user.clear();
    target.clear();
    await persist(clear: true);
    refresh();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    if (Platform.isAndroid) {
      background.setMethodCallHandler(null);
      unawaited(background.invokeMethod<void>('stop'));
    }
    final ws = socket;
    socket = null;
    ws?.close();
    unawaited(stopHost());
    call?.close();
    loginDeadline?.cancel();
    server.dispose();
    scroll.dispose();
    user.dispose();
    target.dispose();
    super.dispose();
  }

  Widget title(String s) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: Text(
      s,
      style: Theme.of(
        context,
      ).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.bold),
    ),
  );
  Widget card(List<Widget> children) => Card(
    elevation: 0,
    color: Colors.white,
    margin: const EdgeInsets.only(bottom: 16),
    child: Padding(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: children,
      ),
    ),
  );
  Widget field(TextEditingController ctl, String label, VoidCallback submit) =>
      TextField(
        controller: ctl,
        maxLength: 64,
        enabled: !busy,
        onChanged: (_) => refresh(),
        onSubmitted: (_) => submit(),
        decoration: InputDecoration(
          labelText: label,
          counterText: '',
          border: const OutlineInputBorder(),
        ),
      );
  Widget tool(
    IconData icon,
    String label,
    VoidCallback? tap, {
    bool danger = false,
  }) => IconButton.filled(
    style: IconButton.styleFrom(
      backgroundColor: danger ? Colors.red.shade800 : const Color(0xff354c42),
      foregroundColor: Colors.white,
      minimumSize: const Size(48, 48),
    ),
    onPressed: tap,
    tooltip: label,
    icon: Icon(icon),
  );
  Widget stage(PeerCall c) => Scaffold(
    backgroundColor: const Color(0xff16251e),
    body: SafeArea(
      child: Stack(
        children: [
          Positioned.fill(child: RTCVideoView(c.renderer)),
          Positioned(
            top: 16,
            left: 16,
            right: 12,
            child: Text(
              [
                c.peer,
                '通话中',
                if (!c.remoteCamera) '对方摄像头已关闭',
                if (!c.remoteMic) '对方已静音',
                if (note.isNotEmpty) note,
              ].join(' · '),
              style: const TextStyle(
                backgroundColor: Colors.black54,
                color: Colors.white,
              ),
            ),
          ),
          Positioned(
            left: 12,
            top: 50,
            bottom: 64,
            child: Center(
              child: SingleChildScrollView(
                child: Column(
                  spacing: 12,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    tool(
                      c.capture?.recording == true
                          ? Icons.stop_circle
                          : Icons.fiber_manual_record,
                      c.capture?.recording == true ? '停止录屏' : '录屏',
                      c.capture == null || c.saving
                          ? null
                          : () => c.saveMedia(false),
                    ),
                    tool(
                      Icons.photo_camera,
                      '截图',
                      c.capture == null || c.saving
                          ? null
                          : () => c.saveMedia(true),
                    ),
                    tool(
                      Icons.cameraswitch_outlined,
                      '翻转对方摄像头',
                      () => c.send('flip'),
                    ),
                  ],
                ),
              ),
            ),
          ),
          Align(
            alignment: Alignment.bottomCenter,
            child: Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Wrap(
                spacing: 8,
                children: [
                  tool(
                    c.enabled('video') ? Icons.videocam : Icons.videocam_off,
                    c.enabled('video') ? '关闭摄像头' : '开启摄像头',
                    () => c.toggle('video'),
                  ),
                  tool(Icons.flip_camera_android, '翻转己方摄像头', () async {
                    final ok = await c.flip();
                    if (c == call) report(ok ? '已切换镜头' : '当前镜头无法切换');
                  }),
                  tool(
                    c.enabled('audio') ? Icons.mic : Icons.mic_off,
                    c.enabled('audio') ? '关闭麦克风' : '开启麦克风',
                    () => c.toggle('audio'),
                  ),
                  tool(Icons.call_end, '挂断', hang, danger: true),
                ],
              ),
            ),
          ),
        ],
      ),
    ),
  );
  @override
  Widget build(BuildContext context) {
    final c = call;
    if (c != null && c.phase == 'active') {
      return PopScope(
        canPop: false,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop) hang();
        },
        child: stage(c),
      );
    }
    return Scaffold(
      backgroundColor: const Color(0xfff8f7f2),
      appBar: AppBar(
        backgroundColor: const Color(0xfff8f7f2),
        title: const Row(
          children: [
            Icon(Icons.pets),
            SizedBox(width: 10),
            Text('Pet Monitor'),
          ],
        ),
        actions: [
          if (name.isNotEmpty)
            IconButton(
              onPressed: logout,
              tooltip: '退出登录',
              icon: const Icon(Icons.logout),
            ),
        ],
      ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 620),
            child: ListView(
              controller: scroll,
              padding: const EdgeInsets.all(20),
              children: [
                if (name.isEmpty) ...[
                  Container(
                    padding: const EdgeInsets.all(20),
                    decoration: BoxDecoration(
                      color: const Color(0xff254639),
                      borderRadius: BorderRadius.circular(22),
                    ),
                    child: Row(
                      children: [
                        const DecoratedBox(
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: Color(0xffffdeb7),
                          ),
                          child: Padding(
                            padding: EdgeInsets.all(12),
                            child: Icon(
                              Icons.pets,
                              color: Color(0xff684220),
                              size: 28,
                            ),
                          ),
                        ),
                        const SizedBox(width: 16),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                '登录通话台',
                                style: Theme.of(context).textTheme.headlineSmall
                                    ?.copyWith(
                                      color: Colors.white,
                                      fontWeight: FontWeight.bold,
                                    ),
                              ),
                              const SizedBox(height: 4),
                              const Text(
                                '用用户名拨打宠物视频通话',
                                style: TextStyle(color: Color(0xffdfede3)),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 16),
                  card([
                    TextField(
                      controller: user,
                      enabled: !busy,
                      maxLength: 64,
                      autofillHints: const [AutofillHints.username],
                      textInputAction: hosting
                          ? TextInputAction.done
                          : TextInputAction.next,
                      onChanged: (_) => refresh(),
                      onSubmitted: (_) {
                        if (hosting) login();
                      },
                      decoration: const InputDecoration(
                        labelText: '用户名',
                        hintText: '给这台设备起个名字',
                        helperText: '对方用这个名字呼叫你',
                        counterText: '',
                        prefixIcon: Icon(Icons.person_outline),
                        border: OutlineInputBorder(),
                      ),
                    ),
                    const SizedBox(height: 22),
                    Material(
                      color: hosting
                          ? const Color(0xffe7f1e7)
                          : const Color(0xfff4f3ef),
                      borderRadius: BorderRadius.circular(16),
                      clipBehavior: Clip.antiAlias,
                      child: SwitchListTile(
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 4,
                        ),
                        title: const Text(
                          '作为通话主机',
                          style: TextStyle(fontWeight: FontWeight.w600),
                        ),
                        subtitle: Text(
                          hosting ? '其他设备可通过本机 IP 加入' : '连接另一台设备提供的通话服务',
                        ),
                        value: hosting,
                        onChanged: busy
                            ? null
                            : (v) {
                                hosting = v;
                                addressError = null;
                                refresh();
                              },
                      ),
                    ),
                    if (!hosting) ...[
                      const SizedBox(height: 20),
                      TextField(
                        controller: server,
                        enabled: !busy,
                        keyboardType: TextInputType.url,
                        autocorrect: false,
                        enableSuggestions: false,
                        onSubmitted: (_) => login(),
                        decoration: InputDecoration(
                          labelText: '服务地址',
                          hintText: '例如 100.68.47.30',
                          helperText: '填写主机的 Tailscale IP，默认端口 $signalingPort',
                          helperMaxLines: 2,
                          prefixIcon: const Icon(Icons.dns_outlined),
                          errorText: addressError,
                          border: const OutlineInputBorder(),
                        ),
                        onChanged: (_) {
                          addressError = null;
                          refresh();
                        },
                      ),
                    ],
                    const SizedBox(height: 24),
                    FilledButton.icon(
                      style: FilledButton.styleFrom(
                        minimumSize: const Size.fromHeight(50),
                      ),
                      onPressed:
                          busy ||
                              user.text.trim().isEmpty ||
                              (!hosting && server.text.trim().isEmpty)
                          ? null
                          : login,
                      icon: const Icon(Icons.login_rounded),
                      label: Text(busy ? '正在连接…' : '登录'),
                    ),
                    const SizedBox(height: 12),
                    const Text(
                      '默认自动接听，接通时开启摄像头和麦克风。',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: Color(0xff536157)),
                    ),
                  ]),
                ] else ...[
                  if (c?.phase == 'ringing')
                    card([
                      title('${c!.peer} 来电'),
                      Wrap(
                        spacing: 12,
                        children: [
                          FilledButton(
                            onPressed: c.accept,
                            child: const Text('接听'),
                          ),
                          OutlinedButton(
                            onPressed: hang,
                            child: const Text('拒接'),
                          ),
                        ],
                      ),
                    ]),
                  const Text('我的通话台'),
                  title(name),
                  if (host != null)
                    card([
                      title('本机通话服务已开启'),
                      SelectableText(host!.address),
                      const SizedBox(height: 8),
                      const Text('其他设备填写上方 IP 即可连接。退出登录将停止服务。'),
                    ]),
                  if (missing.isNotEmpty)
                    card([
                      Text('待授权 · ${missing.join('、')}'),
                      TextButton(
                        onPressed: () => check(true),
                        child: const Text('检查权限'),
                      ),
                    ]),
                  card([
                    title('拨打视频通话'),
                    field(target, '对方用户名', dial),
                    const SizedBox(height: 12),
                    FilledButton.icon(
                      onPressed:
                          c == null &&
                              pending.isEmpty &&
                              target.text.trim().isNotEmpty
                          ? dial
                          : null,
                      icon: const Icon(Icons.call),
                      label: const Text('拨打'),
                    ),
                    if ((c != null && c.phase != 'ringing') ||
                        pending.isNotEmpty)
                      TextButton(
                        onPressed: hang,
                        child: Text('正在连接 ${c?.peer ?? pending} · 取消'),
                      ),
                    const Divider(height: 32),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('自动接听'),
                      subtitle: const Text('来电时自动开启摄像头和麦克风'),
                      value: auto,
                      onChanged: (v) {
                        auto = v;
                        persist();
                        refresh();
                      },
                    ),
                  ]),
                  card([
                    title('最近通话'),
                    if (history.isEmpty) const Text('暂无通话记录'),
                    for (final h in history)
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        leading: const Icon(Icons.history),
                        title: Text(h['peer']),
                        subtitle: Text(
                          DateTime.fromMillisecondsSinceEpoch(
                            h['start'],
                          ).toString().split('.').first,
                        ),
                        trailing: Text(
                          '${h['seconds'] ~/ 60} 分 ${h['seconds'] % 60} 秒',
                        ),
                      ),
                  ]),
                ],
                if (note.isNotEmpty)
                  Semantics(liveRegion: true, child: Text(note)),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
