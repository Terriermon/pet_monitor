# Pet Monitor｜跨平台私有宠物监控系统开发文档

> 版本：v1.0 · 2026-12-03 · 状态：设计基线（待 PoC 验证）  
> 适用对象：产品、Flutter、Android、React、测试及 AI 开发；可作为 AI Coding 的项目上下文。  
> 本文中 MUST 表示必须实现，SHOULD 表示推荐，MAY 表示可选。所有性能指标是验收目标或初始配置，不代表实测结果。

## 1. 产品目标与边界

将闲置手机变成可长期运行的家庭宠物监控设备。主人通过手机、电脑或浏览器跨网络查看实时视频、与宠物对讲、浏览本地录像和活动记录。利用手机电池及 SIM 卡，在家庭断电或宽带断网时尽可能继续工作。音视频、AI 推理及录像默认留在用户设备上。

### 1.1 设计约束

- 移动端和桌面端使用同一个 Flutter 工程；Web 使用 React + TypeScript；统一 Monorepo。
- Android 监控端为第一版唯一正式采集端；iOS、Android、macOS、Windows、Web 为查看端。Linux 和桌面采集为后续扩展。
- Tailscale 官方客户端负责组网；两端提前加入允许互访的 Tailnet。应用不自建公网业务服务器、SFU、STUN/TURN 或账号服务作为 MVP 前提。
- WebRTC 负责媒体，监控端内置 HTTP/WebSocket 服务；查看端不监听应用端口。业务控制统一走 WebSocket，第一版不使用 DataChannel。
- Tailscale 可能通过 DERP 或 Peer Relay 中继，不保证物理 P2P；不配置 WebRTC STUN/TURN 的方案必须通过真机验证。
- 所有网络都不可用时无法远程观看；手机耗尽电量、被强制停止、重启后系统禁止自动采集等情况无法保证无人干预恢复。
- 不将宠物检测结果作为医疗诊断或安全保障，不进行未经授权的音视频采集。

### 1.2 功能范围

| 优先级 | 功能 | 交付标准 |
|---|---|---|
| P0 | 手动输入地址、扫码配对、授权撤销 | 未配对设备不能读取状态或媒体 |
| P0 | 实时视频、监控端声音、双向对讲、切换摄像头 | Flutter 与 React 在受支持网络条件下互通；浏览器对讲需 HTTPS |
| P0 | Android 前台服务、熄屏运行、断网/断电恢复 | 服务状态可见，失败能诊断，不静默假装在线 |
| P0 | 电量、供电、网络、温度状态 | 实时状态与最后更新时间可查询 |
| P1 | 本地录像、事件时间轴、断点续传 | 网络离线期间继续记录；恢复后增量同步 |
| P1 | 猫狗识别、猫叫狗叫、区域访问 | 端侧运行、可关闭、置信度及规则可配置 |
| P2 | 多设备宫格、多查看者、桌面采集、离线推送 | 独立验证性能、浏览器证书与通知基础设施 |
| 非目标 | 云录像、直播分享、公网暴露、宠物健康诊断 | 不在 MVP 实现 |

### 1.3 平台能力矩阵

| 能力 | Android | iOS | macOS/Windows | React Web |
|---|---|---|---|---|
| 查看/对讲 | P0 | P0 | P0 | P0（可信 HTTPS 对讲） |
| 后台监控采集 | P0（受系统限制） | 不承诺 | P2（设备不休眠） | 不支持长期后台 |
| HTTP/WS 服务 | P0 | 不实现 | P2 | 浏览器不监听 |
| AI/录像 | P1 | 不实现 | P2 | 不实现 |
| Tailscale | 官方 App | 官方 App | 官方 App | 宿主系统 VPN |

## 2. 系统架构

```mermaid
flowchart LR
  subgraph Viewer[查看设备]
    F[Flutter Viewer]
    W[React Viewer]
  end
  T[Tailscale Tailnet]
  subgraph Host[Android 监控设备]
    S[HTTP / WebSocket Server]
    C[Session Coordinator]
    M[Native WebRTC Engine]
    A[Camera / Audio Pipeline]
    E[AI / Event Engine]
    D[(SQLite / MP4)]
    H[Foreground Service / Health]
    S --> C
    C --> M
    A --> M
    A --> E
    A --> D
    E --> D
    S --> D
    H --> C
    H --> A
  end
  F <-->|HTTPS/WSS + WebRTC| T
  W <-->|HTTPS/WSS + WebRTC| T
  T <-->|业务| S
  T <-->|媒体| M
```

信令和媒体是独立通道；媒体不经过 HTTP/WS Server。Tailscale 仅提供网络路由及加密，应用必须自己实现鉴权。监控设备是唯一数据权威（source of truth），查看端持有缓存，不需要分布式数据库。

### 2.1 技术选型（建议锁定后记录 ADR）

| 模块 | 选择 |
|---|---|
| Flutter | FVM 锁定 Flutter/Dart 版本；BLoC、go_router、freezed/json_serializable 可选 |
| React | Vite、TypeScript strict、React Router、Zustand、TanStack Query |
| 服务 | Dart Shelf + shelf_web_socket；Android 服务持有 Flutter Engine 或独立原生实现 |
| 媒体 | flutter_webrtc（PoC）；Android 原生 libwebrtc 适配层（需要时）；Web 原生 RTCPeerConnection |
| 存储 | SQLite（Flutter 可采用 Drift）、文件系统；Web IndexedDB 缓存 |
| AI | MediaPipe Tasks/LiteRT；EfficientDet-Lite0 INT8、YAMNet |
| 协议 | OpenAPI 3.1、AsyncAPI、JSON Schema；JSON 消息 |
| 工程 | Pub Workspace、Melos、pnpm workspace、Just、GitLab CI 或 GitHub Actions |

版本不在本文猜测：PoC 固定已验证的依赖版本与原生 WebRTC revision，提交 lockfile、SDK 配置及兼容矩阵。

## 3. Monorepo 工程布局

```text
pet_monitor/
  apps/
    flutter_app/              # Android/iOS/macOS/Windows；单工程
      lib/app/                # 启动、路由、依赖装配、主题
      lib/features/           # pairing/devices/viewer/host/events/settings
      android/                # Foreground Service 集成
      ios/ macos/ windows/
      assets/web/             # 可选内置 Web 构建物（生成）
    web_app/                  # React + Vite
      src/app/
      src/features/
  packages/
    dart/
      monitor_core/           # 领域类型、状态机、接口（纯 Dart）
      monitor_protocol/       # 协议 DTO、校验、编解码（生成+手写）
      monitor_client/         # HTTP/WS、配对、同步、会话协调
      monitor_server/         # Shelf 路由、鉴权、会话管理
      monitor_webrtc/         # 媒体适配与 PeerConnection 管理
      monitor_platform/       # 联邦插件接口、Android 原生服务
      monitor_storage/        # SQLite、录像索引、配额、事件日志
      monitor_ai/             # 推理适配、行为规则（P1）
    typescript/
      monitor-protocol/       # 生成类型 + 运行时校验
      monitor-client/         # API、WS、同步
      monitor-webrtc/         # 浏览器媒体适配
  shared/
    schemas/                  # OpenAPI / AsyncAPI / JSON Schema
    fixtures/                 # Dart/TS 共享契约测试样本
    design-tokens/            # 色彩、间距等，不共享组件
  models/                     # manifest、校验值、授权记录；大文件另行获取
  tools/codegen/              # 生成器、生成一致性检查
  tools/build/                # Web 构建复制、签名、发布脚本
  tests/e2e/                  # 多端、网络故障、长稳测试
  docs/adr/                   # 架构决策
  pubspec.yaml
  pubspec.lock
  package.json
  pnpm-workspace.yaml
  pnpm-lock.yaml
  justfile
  README.md
```

依赖方向：App -> Client/Server -> Protocol/Core；Client/Server 通过 Core 中接口调用媒体、存储、平台实现。Protocol 只依赖独立基础类型，Core 不依赖具体 I/O。Android 插件和 Flutter UI 不互相持有。TS SDK 不依赖 React。

MVP 可先实现 core/protocol/client/server/webrtc/platform，其余先作为 server 的内部模块，待接口稳定再拆包；避免为了 Monorepo 过早创建空包。

### 3.1 初始化与任务约定

```yaml
# 根 pubspec.yaml（实际 workspace 成员按已创建包填写）
name: pet_monitor_workspace
publish_to: none
environment:
  sdk: '>=3.6.0 <4.0.0'
workspace:
  - apps/flutter_app
  - packages/dart/monitor_core
  - packages/dart/monitor_protocol
  - packages/dart/monitor_client
  - packages/dart/monitor_server
  - packages/dart/monitor_webrtc
  - packages/dart/monitor_platform
```

子成员声明 `resolution: workspace` 并使用同一 SDK 范围；根统一依赖解析。创建项目后按实际 SDK 要求调整下限。

```yaml
# pnpm-workspace.yaml
packages:
  - 'apps/web_app'
  - 'packages/typescript/*'
  - 'tools/codegen'
```

```makefile
# justfile 示例：命令对应实现需在初始化任务中补齐
bootstrap:
    fvm flutter pub get
    pnpm install --frozen-lockfile

generate:
    pnpm --filter @pet-monitor/codegen run generate

dev-web:
    pnpm --filter @pet-monitor/web dev

lint:
    fvm dart analyze
    pnpm -r lint

test:
    fvm dart run melos run test
    pnpm -r test

build-web:
    pnpm --filter @pet-monitor/web build

build-android:
    cd apps/flutter_app && fvm flutter build apk --release
```

首次初始化 pnpm 尚无 lockfile 时先运行 `pnpm install`，之后 CI 使用 frozen-lockfile。Melos test、生成器、Web assets 复制任务由 T01 建立；以上不是现成可运行仓库。

## 4. 设备发现、身份与权限

### 4.1 连接配置

监控端 HTTP/WS 默认使用端口 8080（调试）；正式环境采用可信 TLS 或经过明确评估的 Tailnet 专用认证传输。不要开启公网端口映射、Tailscale Funnel。初次手工配置 Tailnet 地址/MagicDNS 名称，后续扫码。不能假设 Android VPN 虚拟 IP 可直接 bind：先验证监听与入站路由，若必须监听所有接口，则通过应用鉴权、网络访问策略及受测接口限制保护，不能只依赖私网 IP 判断身份。

### 4.2 配对协议

1. 监控端用户主动开启配对窗口（建议 120 秒），生成至少 128 bit 随机一次性 token，保存摘要和过期时间。
2. QR 包含 `v, deviceId, name, baseUrl, pairingToken, expiresAt, serverFingerprint`（最后一项用于已实现的证书/身份绑定流程）。二维码不含长期密钥。
3. 查看端先确认监控端身份（可信 HTTPS 或支持证书固定的原生 TLS），提交 token 和查看设备信息，监控端确认后原子消费 token。
4. 签发随机高熵长期凭证，原生端安全存储，服务端存储摘要；签发短期会话 token（建议 15 分钟）并支持刷新、吊销。
5. 浏览器使用同源 HTTPS 下的 Secure、HttpOnly、SameSite cookie，配合 CSRF 和 Origin 校验。原生端 HTTP 使用 Authorization Bearer。WebSocket 握手后在 5 秒内完成鉴权（浏览器 cookie 或首条 auth 消息），鉴权前不开放任何业务数据。
6. 移除查看设备后立即撤销凭证、关闭 WS 和媒体会话；配对 token 限速、单次使用、不得记录到日志。

原生自签名证书方案必须通过二维码指纹绑定并正确实现证书校验；禁止全局 `badCertificateCallback => true`。浏览器无法任意绕过证书信任。密钥轮换需要重新绑定或可信的旧身份签名流程。PoC 可在隔离 Tailnet 使用明文 HTTP/WS 进行非敏感连通性验证，不作为正式发布默认配置。

### 4.3 权限

| 角色 | 允许 |
|---|---|
| Owner（监控端本地授权） | 设置监控、创建/撤销配对、管理存储 |
| Viewer | 看视频、查询状态和事件、下载录像 |
| Operator（可由 Owner 授权） | Viewer 权限 + 对讲、拍照、切换摄像头 |

监控端每条命令都检查授权，不依赖前端按钮隐藏。新增查看者需本地确认；监控端显示正在观看的设备以及本地停止按钮。

## 5. HTTP 与 WebSocket 契约

Base path `/api/v1`，时间统一 UTC Unix 毫秒，ID 使用 UUID 或等价随机 ID，JSON UTF-8；未知字段向前兼容，未知命令明确返回错误。接口表为实施契约草案，T02 将其转为 OpenAPI / AsyncAPI。

| 方法 | 路径 | 功能 |
|---|---|---|
| GET | /health | 最小健康探测（不含私密数据） |
| POST | /pairings/consume | 兑换一次性配对凭证 |
| POST | /auth/session | 验证长期凭证并签发短期会话 |
| POST | /auth/refresh | 更新会话（按具体凭证方案） |
| GET | /device | 设备信息、协议版本、能力 |
| GET | /device/state | 当前电源、网络、温度、媒体等状态 |
| GET | /events?afterSeq=…&limit=… | 事件分页补拉 |
| GET | /events/snapshot | 一致性快照及快照游标 |
| GET | /recordings?cursor=…&limit=… | 录像索引 |
| GET | /recordings/{id}/content | MP4 下载，支持 Range/206/416 |
| GET | /recordings/{id}/thumbnail | 缩略图 |
| GET | /snapshots/{id} | 授权照片下载 |
| GET Upgrade | /ws | WebSocket 信令及业务事件 |

除 `/health` 与配对/认证入口外均需授权。文件 ID 映射数据库索引，禁止客户端指定真实路径；限制单次下载并发和尺寸，断网可使用 Range 续传。

### 5.1 WebSocket Envelope

```json
{
  "v": 1,
  "type": "monitor.start",
  "id": "message-uuid",
  "requestId": "request-uuid",
  "sessionId": "monitor-session-uuid",
  "generation": 1,
  "ts": 1796300000000,
  "payload": {"video": true, "audio": true, "profile": "balanced"}
}
```

- `id` 唯一；响应复用请求 `requestId`，广播事件可省略 requestId。
- `sessionId` 和 `generation` 用于媒体相关消息，设备级消息可省略；事件序号 `seq` 为十进制字符串（防止 JS 64 位整数精度问题）。
- 消息上限建议 128 KiB；SDP/Candidate 单独限制；设置有界发送队列、每会话命令限频。禁止把大文件塞进 WS。
- 幂等：start/stop/capture 等命令以 deviceId + requestId 去重，缓存结果（建议 5 分钟）；过期请求拒绝重放，时间偏差容忍以服务端会话策略为准。

| 消息 | 方向 | 主要字段 |
|---|---|---|
| auth / auth.ok | C→S / S→C | token；deviceId、serverEpoch、capabilities |
| ping / pong | 双向 | nonce |
| monitor.start / monitor.started | C→S / S→C | profile、media options；sessionId、generation |
| monitor.stop / monitor.stopped | 双向 / S→C | sessionId、reason |
| rtc.offer / rtc.answer | S→C / C→S | sdp、generation |
| rtc.candidate | 双向 | candidate、sdpMid、sdpMLineIndex、generation；结束标记 |
| rtc.restart | C→S | reason、generation（S 负责发起新 Offer） |
| camera.switch | C→S | facing |
| camera.capture | C→S | requestId；返回 snapshotId |
| audio.talk | C→S | enabled；权限与本地同意 |
| device.state | S→C | 最新状态，无持久化序号要求 |
| event.append | S→C | event、seq、serverEpoch |
| event.sync | C→S | afterSeq、serverEpoch |
| event.batch / event.syncEnd | S→C | events、watermark；同步结束 |
| event.ack | C→S | lastSeq、serverEpoch |
| event.resetRequired | S→C | reason、oldestSeq、serverEpoch |
| error | S→C | code、message、retryable、requestId |

### 5.2 错误码

| code | HTTP 等价（如适用） | 策略 |
|---|---|---|
| AUTH_REQUIRED / TOKEN_EXPIRED | 401 | 重新认证/刷新 |
| FORBIDDEN / PAIRING_INVALID | 403 | 不自动重复 |
| DEVICE_BUSY / SESSION_CONFLICT | 409 | 等待或本地确认 |
| SESSION_NOT_FOUND / FILE_NOT_FOUND | 404 | 刷新状态 |
| PROTOCOL_UNSUPPORTED | 426 | 提示升级 |
| RESET_REQUIRED | 409 | 全量快照 |
| CAMERA_UNAVAILABLE / MEDIA_FAILED | 503 | 有限次数恢复 |
| RATE_LIMITED | 429 | 按 retryAfterMs 退避 |
| STORAGE_FULL | 507 | 停止新录像并提示 |

错误只返回可公开的解释，禁止包含 token、SDP 原文、文件系统路径等敏感信息。

## 6. WebRTC 媒体会话

### 6.1 建立连接

```mermaid
sequenceDiagram
  participant V as Viewer
  participant H as Host WS
  participant M as Host Media
  V->>H: WS + auth
  H-->>V: auth.ok + state
  V->>H: monitor.start
  H->>M: allocate session + start capture
  H-->>V: monitor.started(sessionId,generation)
  M-->>V: rtc.offer (via WS)
  V-->>M: rtc.answer (via WS)
  V<<->>M: ICE candidates (via WS)
  V<<->>M: ICE + DTLS/SRTP
  M-->>V: video + optional audio
  V-->>M: audio (talk only)
  V->>H: monitor.stop
  H->>M: release session resources
```

监控端固定发起 Offer，减少 glare；预先配置视频 sendonly 和音频 sendrecv（授权后才启用麦克风；无麦克风授权可以 recvonly/禁用相应能力）。查看端视频 recvonly。音频可通过预协商 transceiver 的 `replaceTrack` 启停，是否需要重新协商按实测确定。停止查看只释放媒体会话，不停止用户开启的本地 AI/录像。

ICE Candidate 可能早于 remoteDescription：按 sessionId/generation 排队，设置 remoteDescription 后按序添加；旧代次直接丢弃，结束标记按 SDK API 处理。使用单线程/串行 actor 执行同一 PeerConnection 的状态修改。

```dart
// PoC 配置：验证 Tailnet Host Candidate，不是生产连通性保证。
final pc = await createPeerConnection({
  'iceServers': [],
  'iceTransportPolicy': 'all',
  'sdpSemantics': 'unified-plan',
});
```

`getStats()` 通过 transport.selectedCandidatePairId 找到选中 pair，再查两端候选地址、类型和协议；记录 RTT、jitter、packetsLost、framesDecoded、bytesReceived 与码率。浏览器可能隐藏候选地址；不能仅靠 host 类型断言 Tailscale 直连。另用 Tailscale 客户端诊断确认 direct/relay。

### 6.2 媒体策略

- MVP 单监控端只允许一个活跃查看会话；第二个请求返回 DEVICE_BUSY。未来每个查看者独立 PeerConnection，按实际编码器/上行能力限制并发。
- 编解码优先尝试 H.264 + Opus，协商不支持则使用双方实际支持的 VP8 等；不能假定所有 Android 硬件及浏览器均可用 H.264 同一 profile。
- 无人查看关闭实时编码/PeerConnection；本地录像编码器独立管理。优先清晰度但设最低可接受帧率，参数根据设备温度、移动网络和 WebRTC 拥塞控制调整。

| Profile | 分辨率 | fps | 最大视频码率（初始） |
|---|---|---:|---:|
| high | 1080p | 25 | 3 Mbps |
| balanced | 720p | 15 | 1.2 Mbps |
| saver | 480p | 10 | 500 kbps |
| emergency | 360p | 5 | 200 kbps |

首帧超时 10 秒进入恢复流程；首次 ICE 建立超时建议 15 秒。均可配置。若媒体 PoC 无法走 VPN，检查原生 WebRTC 网络接口过滤及路由；备选为 JPEG 定时预览 + HTTP 录像（明确标示降级，不假装实时）。

## 7. 连接管理与异常恢复

状态独立，禁止用一个巨大枚举或一个 isOnline 表示所有状态。

| 状态维度 | 状态 |
|---|---|
| HostService | stopped / starting / running / degraded / failed |
| Network | unknown / unavailable / reachable |
| Signaling | idle / connecting / authenticating / ready / reconnecting |
| Media | idle / negotiating / connected / recovering / failed / closing |
| Power | charging / battery / low / critical |
| Recording | idle / recording / finalizing / failed |
| AI | disabled / ready / throttled / failed |

```mermaid
stateDiagram-v2
  [*] --> idle
  idle --> negotiating: start
  negotiating --> connected: first frame
  negotiating --> recovering: timeout
  connected --> recovering: ice failure or frame stall
  recovering --> connected: resumed / first frame
  recovering --> negotiating: rebuild PC
  recovering --> failed: retry exhausted
  failed --> idle: release
  connected --> idle: stop
  negotiating --> idle: cancel
```

- 查看时心跳建议 5 秒一次、连续 3 次无响应判定信令不可用；空闲时可 20 秒一次。任何有效业务收包可刷新接收时间；独立检测媒体帧是否前进。
- WS 重连退避 0.5/1/2/4/8/16/30 秒上限，加入 ±20% 随机抖动；网络恢复事件可提前触发一次重试，禁止并行重复连接。
- WS 断开但媒体仍正常时保持媒体短暂运行，重新认证并尝试恢复同一会话；服务端保存建议 30 秒租约，租约过期释放媒体。客户端主动 stop 时取消所有恢复任务。
- ICE disconnected 等待约 3 秒；failed 或持续无帧先恢复信令，再请求 ICE Restart；最多两次（每次新 generation），失败则重建 PC。每次 recovery 必须检查会话仍有效。
- 网络切换后不强制重建正常媒体。Tailscale IP 通常稳定但可能变化/重新授权；地址失效时提示重新绑定，不猜测其他设备身份。
- 主机进程重启生成新 `runtimeId` 使旧媒体会话失效；持久化 `serverEpoch` 仅在事件库重置时更换，不能每次进程重启改变。

## 8. Android 监控服务与采集架构

### 8.1 生命周期

用户在可见 Activity 内授予摄像头权限（声音检测/对讲另需麦克风权限），明确点击开始监控后启动前台服务、显示持续通知。Android 14+ 按类型声明前台服务及权限；Android 15 等版本限制从 BOOT_COMPLETED 启动 camera/microphone 服务。不得用普通后台任务绕过限制。

```xml
<!-- 示意：按实际 targetSdk、功能和发布要求完善 -->
<uses-permission android:name="android.permission.INTERNET" />
<uses-permission android:name="android.permission.ACCESS_NETWORK_STATE" />
<uses-permission android:name="android.permission.CAMERA" />
<uses-permission android:name="android.permission.RECORD_AUDIO" />
<uses-permission android:name="android.permission.FOREGROUND_SERVICE" />
<uses-permission android:name="android.permission.FOREGROUND_SERVICE_CAMERA" />
<uses-permission android:name="android.permission.FOREGROUND_SERVICE_MICROPHONE" />
<uses-permission android:name="android.permission.POST_NOTIFICATIONS" />
<application>
  <service android:name=".MonitoringService"
    android:exported="false"
    android:foregroundServiceType="camera|microphone" />
</application>
```

按运行中功能选择实际 foreground service type；不能在后台随意新增受 while-in-use 限制的 microphone 类型。声音监控由用户开始监控时明确启用；否则远程对讲需按平台能力降级或要求本地重新启用。通知权限拒绝时仍按系统规则启动并展示必要说明，不能隐藏服务。

### 8.2 服务归属与实施分支

- PoC：验证 service-owned FlutterEngine 中 Shelf 与 flutter_webrtc 能否脱离 Activity 正常运行；UI 关闭后 engine 继续持有业务状态。注意插件 Activity 绑定、纹理和摄像头生命周期。
- 正式实现若 PoC 失败：Kotlin Foreground Service 持有原生 libwebrtc、摄像头、AI、录像；Dart Server 由 service-owned Engine 持有，或改为原生 HTTP/WS adapter；保持协议及接口不变。不要同时保留两套竞争的媒体 owner。
- UI 通过 MethodChannel/EventChannel 或绑定服务发命令和读状态，不拥有媒体对象。原生进程被强制停止、权限撤销、系统重启后的恢复能力单独测试；不能承诺自动启动摄像头。

### 8.3 单路采集，多路消费

```mermaid
flowchart LR
  C[Camera Capturer] --> D[Frame Dispatcher]
  D -->|full frame| W[WebRTC VideoSource]
  D -->|downsample 1-2fps| A[AI Inference]
  D -->|recording frames| R[MediaCodec + Muxer]
  M[Audio source] --> U[Audio fan-out]
  U --> W
  U --> A
  U --> R
```

原生层处理帧，Dart 只收状态、结果及事件；不经 MethodChannel 逐帧传图。每个消费者有界队列，AI 保留最新帧、忙时丢旧帧；引用计数或显式复制保证 buffer 生命周期。不要让推理阻塞采集/编码线程。摄像头打开失败需退避并释放旧资源；切换摄像头需同步旋转、镜像和 ROI 坐标。

音频共享属于高风险 PoC：默认 WebRTC ADM 与独立 AudioRecord 不保证可同时可靠采集；需要验证单采集源、自定义 ADM/PCM tap、回声消除和录音。未实现前按功能互斥降级，不启动两个无协调麦克风采集器。

## 9. 供电、网络与设备健康

供电、网络、温度相互独立，按最严格约束选择 profile。监听电池/充电广播、ConnectivityManager 回调及系统 thermal status；网络可用性最终以实际 Tailnet 服务请求为准，不能仅凭 Wi-Fi 已连接判断。普通 App 不保证能控制 Tailscale 的底层网络切换。

| 情况 | 策略 |
|---|---|
| 充电 + Wi-Fi + 温度正常 | balanced/high；按需编码 |
| 断电 | saver 或 balanced；降低 AI 频率，记录事件 |
| Wi-Fi 无互联网 | 等待系统移动网络切换，实际请求探测 |
| 移动网络 | saver；用户可设流量上限/仅 Wi-Fi 观看 |
| 电量低于 20% | saver，降低检测频率，限制录像 |
| 电量低于 10% | emergency/定时截图；用户可关闭采集 |
| 系统热状态严重 | 降分辨率、停 AI、必要时停采集；冷却后按滞回恢复 |
| 完全离线 | 不推流，按本地策略录像/检测，恢复后同步 |

阈值为建议默认值，需要机型验证；温度使用系统 thermal 状态优先，不把电池温度当 CPU 温度。Watchdog 分别观测采集、编码、录像、WS、AI 最近成功时间；空闲禁用对应超时检查。限制唤醒锁使用时间与范围。老化、鼓包、异常发热的电池不得用于无人值守长期充电。

## 10. 本地存储、录像及增量同步

SQLite 开启事务与 WAL（经实际平台验证）；持久化数据按监控端设备隔离。示例 schema（字段在实现时补充索引、迁移及约束）：

```sql
CREATE TABLE authorized_viewer (
  id TEXT PRIMARY KEY, name TEXT NOT NULL, credential_hash TEXT NOT NULL,
  role TEXT NOT NULL, created_at INTEGER NOT NULL, revoked_at INTEGER
);
CREATE TABLE event_log (
  seq INTEGER PRIMARY KEY AUTOINCREMENT, id TEXT NOT NULL UNIQUE,
  type TEXT NOT NULL, occurred_at INTEGER NOT NULL, payload_json TEXT NOT NULL
);
CREATE INDEX event_time_idx ON event_log(occurred_at);
CREATE TABLE recording (
  id TEXT PRIMARY KEY, relative_path TEXT NOT NULL UNIQUE,
  started_at INTEGER NOT NULL, ended_at INTEGER,
  size_bytes INTEGER NOT NULL DEFAULT 0, state TEXT NOT NULL,
  event_id TEXT, FOREIGN KEY(event_id) REFERENCES event_log(id)
);
CREATE TABLE roi (
  id TEXT PRIMARY KEY, camera_id TEXT NOT NULL, type TEXT NOT NULL,
  polygon_json TEXT NOT NULL, enabled INTEGER NOT NULL DEFAULT 1
);
CREATE TABLE meta (key TEXT PRIMARY KEY, value TEXT NOT NULL);
```

- Event seq 单调递增、允许空洞，不以 `seq+1` 判定缺失；服务端维护持久化 `serverEpoch`、已清理边界 `prunedThroughSeq`、lastCommittedSeq。
- `event_log` 记录事实（power.lost, pet.detected, zone.visited, audio.detected, recording.completed 等），瞬时设备状态不必每秒写日志。
- 录像优先事件触发，分段 30~60 秒（初始）；写入临时文件 -> 完成 mux -> 原子重命名 -> 更新索引；启动时修复悬挂状态/孤儿文件。若录制前缓冲未实现，明确只记录触发后视频；后续可通过编码环形缓冲实现前录。
- 默认录像上限建议 2 GiB 或设备空闲空间的 20%（取较小），保留 7 天，优先清理最早未锁定已完成文件；确保系统留有空间。下载时持有引用，清理不删除正在写/读的文件。清理失败可重试并记录诊断。
- 存储加密：系统沙箱与设备文件保护为基础；若提供应用层录像加密，需要支持可随机访问的分块认证加密或关闭 Range，不能以普通 AES 整文件加密直接声称支持随机读取。

### 10.1 同步算法（避免补拉与实时之间遗漏）

1. 鉴权后服务端建立订阅并在同一串行事件协调器内捕获 highWatermark，实时新事件先缓冲。
2. 检查 client epoch 与 `afterSeq >= prunedThroughSeq` 且不高于 watermark；否则返回 resetRequired。
3. 分页返回 `(afterSeq, highWatermark]` 范围的事件，保证排序；发送 syncEnd 后按序冲刷 `seq > highWatermark` 的缓冲事件，再转实时。
4. 客户端事务写入事件、按 `(deviceId, serverEpoch, seq)` 去重并更新游标，提交成功后才 ACK。旧连接/旧 epoch 的响应丢弃。
5. 缓冲区有上限，超限断开并重新同步；服务端同步期间需保护所需历史或检测清理并返回 resetRequired。客户端缓存不可把最新状态误当持久历史。
6. 快照返回一致的事件/录像索引及 snapshotSeq；客户端原子替换相应设备的缓存，再从 snapshotSeq 订阅。服务端对过旧客户端给出实际可恢复的历史范围。

## 11. 端侧 AI 设计

| 模型/算法 | 输入 | 输出 | 用途 |
|---|---|---|---|
| 帧差/低分辨率运动检测 | 灰度小图 | motion score | 唤醒较贵模型 |
| EfficientDet-Lite0 INT8 | 320×320 图像 | cat/dog/person 等 bbox、score | 宠物存在与位置 |
| IoU + Kalman 或简化跟踪 | bbox + 时间 | 临时 trackId | 区域和移动统计，不是跨天身份 |
| YAMNet | 16kHz mono PCM，约 0.975 秒窗口 | 声音类别分数 | 猫叫、狗叫等 |
| ROI 状态机 | 归一化坐标、时间、跟踪状态 | 疑似行为事件 | 食盆、水盆、休息区访问 |

推理默认 1 fps、运动时 2 fps，无运动仍每 10 秒检测一次；分数阈值初始 0.5，连续 2 次确认、连续 3 次未见再判离开，遮挡时不强制判定行为结束（可设超时）。录制并用真实家庭日夜视频评测精确率/召回率，禁止把阈值当模型准确率。YAMNet 去重窗口和音频阈值按样本校准。

ROI 使用相机原始方向下 0~1 归一化多边形，UI 通过实际视频 fit/旋转/镜像逆变换。相机位置变化时提示重新标记。宠物进入区域以 bbox 底部中心或经验证的关键点为准，设置停留和退出滞回。

| 事件 | 初始规则 | UI 文案 |
|---|---|---|
| zone.food | 食盆区域停留 ≥15 秒 | 食盆访问/疑似进食 |
| zone.water | 水盆区域停留 ≥5 秒 | 水盆访问 |
| zone.litter | 猫砂盆进入后退出 | 猫砂盆访问 |
| pet.rest | 持续可见、低位移 ≥10 分钟 | 疑似休息 |
| audio.vocal | 多窗口达到阈值 | 检测到叫声 |

所有 AI 结果包含 `modelVersion, confidence, ruleVersion, observedAt`（规则事件的 confidence 可空，不能伪造概率）。断网时继续本地推理。宠物个体识别、复杂姿态、健康分析不属于 MVP；模型权重许可、SHA-256、来源、模型版本、输入预处理写入 models/manifest.json，商用前逐项核查。

## 12. 多端客户端与 Web 部署

### 12.1 页面与交互

| 页面 | 功能 |
|---|---|
| 首次启动 | 选择监控/查看角色，Tailscale 配置指引及连通性诊断 |
| 设备列表 | 配对、设备名称、最后在线时间、缩略图、健康状态 |
| 实时监控 | 视频、对讲、拍照、切换、清晰度、连接状态与重试 |
| 活动 | 分日事件、区域访问、叫声、录像入口 |
| 回放 | 分段 MP4 播放、Range 下载、失败提示 |
| 监控端设置 | 开始/停止、权限、可见运行状态、授权设备、功耗/存储/AI 策略 |

Flutter BLoC 管理 DeviceList/Pairing/MonitorSession/EventTimeline/HostService 等业务；桌面与手机通过窗口宽度适配，不把全部业务逻辑放 Widget。React Zustand 维护连接及会话状态、TanStack Query 管理 HTTP 缓存；PeerConnection 由独立 SDK 管理，组件销毁时显式释放或转交会话，避免 React StrictMode 重复连接。

### 12.2 Web 发布模式及阻塞条件

首选最终模式：Vite dist 打包为监控端静态资源，通过同源 `/api/v1`、`/api/v1/ws` 访问，SPA 路由 fallback 仅适用于页面路径，不吞掉 API 404；哈希资源长期缓存，index.html no-cache。Web UI 不负责启动本地 Socket Server。

浏览器对讲依赖可信 HTTPS（非 localhost 的 HTTP 一般无 getUserMedia），且 HTTPS 页面访问 ws/http 会受混合内容及浏览器网络访问策略影响。Tailscale 加密不等于浏览器认可 HTTPS。Android 官方客户端不能直接假定具备桌面 CLI 的 Serve/证书功能。

T03 必须验证以下路径之一：

- Android 上部署用户可验证的可信证书与 HTTPS/WSS，维护证书更新；或
- 已有 Tailnet 桌面设备使用 Tailscale Serve/可信反向代理（会引入额外设备依赖，若用于转发信令需正确保护源服务及 Origin），媒体仍需独立验证直达 Android；或
- 隔离开发环境使用 HTTP 同源只读查看（浏览器是否可建立媒体要实测），不承诺麦克风。正式 Web 发布未解决 HTTPS 前仅为实验功能，不对外宣称完整 P0。

部署本地静态站点避免额外公网托管，若后续选择公网静态站点，仍需处理跨源、混合内容、私网访问及用户网络权限。MVP 浏览器运行设备须安装并启用 Tailscale。Web 主动对讲需用户手势和权限，自动播放失败提示点击播放。

## 13. 安全、隐私与可观测性

- Tailnet 使用最小权限访问策略，只授权查看设备访问监控设备需要的业务端口及经 PoC 确定的媒体流量；默认禁止公网上暴露服务。用户登出、设备移除及 Tailnet 授权变化需要重新检查应用授权。
- 音视频采集必须有本地明确授权和持续运行提示；禁止隐藏相机或麦克风状态。访客隐私模式可立即停止采集和当前会话，不允许远程强行开启已被本地禁止的摄像头/麦克风。
- 文件接口鉴权、路径遍历防护、消息长度限制、配对限速、凭证撤销、TLS 验证、Origin/CSRF 防护必须纳入负向测试。
- 默认不上传录像/音频/AI 事件；诊断导出经用户确认，自动删除 token、完整 SDP、个人地址、文件名等私密信息。用户可删除全部录像和事件并撤销授权。
- 默认不引入分析 SDK；如未来接入需单独告知用途和取得适用授权。无公网服务模式不能保证查看端在后台收到离线通知；可选云心跳 + APNs/FCM 属于后续独立 ADR。

### 13.1 诊断指标

每次会话用 sessionId、generation、runtimeId 关联本机日志；使用单调时钟计算耗时，不直接用跨设备墙钟相减。

| 指标 | 采集位置 |
|---|---|
| ws_connect_ms / auth_ms | 查看端连接发起至完成 |
| start_to_offer_ms | 监控端命令接收至 Offer 发送 |
| ice_connect_ms | 查看端协商至 ICE connected |
| first_frame_ms | 查看端用户点击至首次渲染真实视频帧 |
| reconnect_to_frame_ms | 查看端检测中断至恢复首帧 |
| fps / bitrate / packet_loss / RTT | RTC stats |
| last_capture_ms / last_encoded_ms | 监控端 watchdog |
| ai_inference_ms / queue_drop_count | 原生 AI 调度器 |
| battery_delta / thermal_status / PSS | 监控端，固定条件实测 |
| event_sync_lag / recording_errors | 存储与同步模块 |

诊断页面展示当前阶段、最近错误码、媒体路径（已知才显示 direct/relay）及连接重试次数；“最后在线”不是对当前在线的保证。

## 14. 开发任务与里程碑

依赖以编号为准，先完成技术闸门再铺开 UI 与 AI。M0 为验证阶段，不是可交付商业版本。

| ID | 优先级 | 任务与交付物 | 前置 | 完成条件 |
|---|---|---|---|---|
| T01 | P0 | 初始化 Flutter/React、workspace、代码检查、CI、SDK/lockfile | 无 | 两端空壳构建成功；CI lint/test 通过 |
| T02 | P0 | HTTP/WS 契约、Dart/TS DTO、fixtures、生成脚本 | T01 | 双端读取相同 fixture，未知字段及错误码一致 |
| T03 | P0 | Tailscale TCP/UDP、入站路由、Web HTTPS 技术验证 | T01 | 跨网访问与故障报告；可信 Web 入口路径明确 |
| T04 | P0 | Android foreground service + 摄像头 + 本地 Server PoC | T01 | 熄屏、Activity 退出后可访问并采集；明确 engine/native 分支 |
| T05 | P0 | Flutter↔Flutter、Flutter↔React WebRTC PoC | T03,T04 | 双向音频、视频、ICE 路径和首帧日志；确定 codec |
| T06 | P0 | 设备配对、TLS、鉴权、授权撤销 | T02,T03 | 未授权访问、重放、撤销测试通过 |
| T07 | P0 | Client/Server SDK、连接状态机、心跳、重连、会话租约 | T02,T05,T06 | 断开与重复 start/stop 均可恢复，无会话泄漏 |
| T08 | P0 | Flutter 监控/查看 UI、设备管理、桌面适配 | T06,T07 | Android/iOS/macOS/Windows 查看端冒烟通过 |
| T09 | P0 | React 查看 UI、WebRTC SDK、Web 发布 | T03,T05,T06,T07 | HTTPS 访问、对讲权限、浏览器互通验证 |
| T10 | P0 | 电源、网络、热管理、watchdog、诊断 | T04,T07 | 断电、断网、移动网络恢复矩阵通过 |
| T11 | P1 | SQLite 事件日志、同步游标、快照及缓存 | T02,T07 | 并发事件、清理、重启下无重复和遗漏 |
| T12 | P1 | 单路采集多消费者、分段录像、回放、配额 | T04,T10,T11 | 录像可播放、离线继续录、崩溃后修复 |
| T13 | P1 | EfficientDet-Lite0、YAMNet、推理线程与降级 | T04,T12 | 离线运行；记录实际性能、准确率、许可证 |
| T14 | P1 | ROI 行为规则、活动页面、事件触发录像 | T11,T13 | 标注样本测试，疑似行为文案正确 |
| T15 | P0/P1 | 安全审计、端到端、72h 长稳、发布打包 | T08,T09,T10；P1 另需 T11~T14 | 对应版本发布闸门全部通过 |

里程碑：M0（T01–T05）技术可行性；M1（T06–T10、T15 的 P0 部分）基础监控；M2（T11–T14、T15 的 P1 部分）智能监控。若 Web HTTPS 或音频采集技术闸门失败，允许先发布明确缩小范围的原生端内测版本，但不能标记完整 M1 已完成。

## 15. 测试与验收

### 15.1 技术验证执行顺序（M0）

1. 两台真实手机安装 Tailscale，监控端 Wi-Fi、查看端移动网络；通过隔离 Tailnet 的 `/health` 和 WS echo 验证 TCP 入站。
2. 使用授权测试 App 双向发送 UDP 数据包，验证虚拟地址、监听端口、防火墙与 VPN 路由。
3. 设置 `iceServers: []`，用原生查看端与 Android 建立 PeerConnection，保存脱敏 stats；验证 WebRTC 是否通过 Tailnet，而非偶然使用同一局域网。
4. 用浏览器重复连接，分别记录 Chrome/Edge/Safari 的 ICE、视频解码和麦克风权限；验证可信 HTTPS/WSS。
5. 退出 Activity、熄屏、断开充电、拔路由器 WAN、关闭 Wi-Fi；观察前台服务、Tailscale、摄像头及恢复链路。测试 Wi-Fi 有连接但无互联网这一独立场景。
6. 若失败，逐层定位 TCP/UDP、候选过滤、网络绑定、权限、进程生命周期、证书；形成 ADR，不在失败基础上假设功能可用。

### 15.2 测试矩阵

| 用例 | 验收目标（待实测） |
|---|---|
| 好网络首帧 | 30 次以上样本；p50 ≤2s、p95 ≤5s（已配对、Tailnet 已就绪，冷/热启动分别统计） |
| WebRTC 路径 | 确认选中 candidate pair，单独确认 Tailnet direct/relay；不能确认时记录 unknown |
| WS 断开但媒体正常 | 恢复信令，避免不必要的媒体重建 |
| Wi-Fi→4G / 4G→Wi-Fi | 在 Tailnet 恢复可达后 p95 ≤10s 恢复视频；同时记录总故障时间 |
| 完全离线 30 分钟 | P1 本地检测/录像按策略执行，重连后事件不重复不遗漏 |
| 外部电源断开 | 服务继续运行并记录电源事件；电量不足正常降级 |
| Wi-Fi 无互联网 | 不误报在线；能切换时恢复，不能切换时明确离线 |
| 连续运行 | 目标 Android 真机 72h，无崩溃或不可恢复卡死；包含熄屏、观看及空闲 |
| 进程被强停 / 重启 | 明确显示最后在线/需本地启动，不承诺违反系统限制的自启 |
| 并发会话 | 单查看者限制生效，退出后可重新连接 |
| 事件同步 | 历史补拉与实时事件并发、重复、epoch 变化、清理边界测试全部通过 |
| 录像 | 磁盘不足、写入中崩溃、下载中清理、Range 合法/非法区间处理正确 |
| 安全 | 未授权 API/WS、凭证重放、撤销、Origin/CSRF、路径遍历及超大消息均被拒绝 |
| AI | 家庭实际光照/遮挡样本标注并统计 precision/recall；先定义标注及评测集，再决定上线门槛 |
| 功耗 | 对照 8h 空闲、1h 观看、开启/关闭 AI；记录电量、流量、PSS、热状态，建立基线后确定上限 |

设备矩阵至少包括两种 Android 厂商设备、一个较新 Android 版本与一个支持范围内旧版本，iOS 真机、macOS、Windows、Chrome/Edge/Safari；按实际支持版本和浏览器制定 CI/人工组合。良好网络、弱网、中继与直连数据分开统计，不混用。

### 15.3 自动化分层

- 单元测试：状态机、退避、请求幂等、ROI 滞回、配额策略、权限校验。
- 契约测试：Dart 与 TS 共用正例/反例 JSON fixtures；CI 检查 schema 生成结果未漂移。
- 集成测试：本地 HTTP/WS Server、SQLite 事务、事件补拉、文件 Range、错误注入。
- E2E：Flutter integration_test、Playwright；用测试媒体源验证信令与 UI，真机验证采集、权限、Tailscale、故障恢复。Playwright mock 不能替代真实 VPN/摄像头测试。
- CI：format/analyze/lint -> unit/contract -> build web -> platform smoke build；iOS/macOS 使用 macOS runner，Windows 使用 Windows runner，签名凭证只放受保护的 CI secrets。

## 16. 架构决策与风险清单

| ADR | 决策 | 需要关闭的风险 |
|---|---|---|
| 001 | Tailscale 官方客户端 + 无公网业务服务器 | 第三方控制面、中继、账号及网络依赖；商业使用条款与集成许可 |
| 002 | WebRTC P2P 替代 LiveKit SFU | Android/iOS/browser VPN Candidate 兼容，媒体路线与中继性能 |
| 003 | 固定监控端 Server，查看端 Client | 查看端后台无法可靠收到离线告警 |
| 004 | Android 为首个监控端 | 前台服务、OEM 杀进程、重启、权限及热管理 |
| 005 | Flutter/React 共享契约不共享代码 | 生成工具对 AsyncAPI/JSON Schema 的支持程度，必要时自定义生成 |
| 006 | 本地 Web 静态部署 | Android 可信 HTTPS/WSS 证书生命周期、浏览器限制 |
| 007 | 单采集、多消费者 | flutter_webrtc 原生 hook、录制和音频共享需 PoC，必要时原生重构 |
| 008 | 本地 AI + 规则引擎 | 识别误差、模型许可、功耗、遮挡及实际环境 |

每条 ADR 记录日期、上下文、备选方案、决定、验证证据及重新评估条件。以上为当前建议基线；不得把未完成实验写成已支持能力。

## 17. AI Coding 执行约定

- 以 T01–T15 为工作单元，每次先读取本文、相关 ADR、协议 schema 与当前测试。
- 优先提交小范围可运行的 vertical slice（例如监控端 `/health` → 查看端设备状态 → 测试），不要一次生成所有未实现模块。
- 不新增中心服务、SFU、云存储或跨平台框架，不私自改变角色、协议或隐私边界；修改契约先更新 schema、fixtures 和版本兼容策略。
- 新功能必须有错误路径、资源释放、取消逻辑、测试与必要日志；不得使用 mock 声称真机功能已验证。
- Definition of Done：代码审查、格式/静态检查、测试通过、文档和 ADR 更新、依赖许可证核查；硬件相关任务附实测机型、系统、网络和脱敏日志。

## 18. 官方参考资料

以下资料用于核实方案中的平台限制与模型选择（查阅日期：2026-12-03）。具体版本仍需项目锁定和真机验证。

- Tailscale [连接类型](https://tailscale.com/docs/reference/connection-types)、[设备连接诊断](https://tailscale.com/docs/reference/device-connectivity)、[Android 安装](https://tailscale.com/docs/install/android)、[HTTPS 证书](https://tailscale.com/docs/how-to/set-up-https-certificates)、[Serve CLI](https://tailscale.com/docs/reference/tailscale-cli/serve)。
- Android Developers [前台服务类型](https://developer.android.com/develop/background-work/services/fgs/service-types)、[后台启动限制](https://developer.android.com/develop/background-work/services/fgs/restrictions-bg-start)、[Android 15 前台服务变更](https://developer.android.com/about/versions/15/changes/foreground-service-types)。
- MDN [getUserMedia 安全上下文](https://developer.mozilla.org/en-US/docs/Web/API/MediaDevices/getUserMedia)。
- Dart [Pub Workspaces](https://dart.dev/tools/pub/workspaces)。
- Google AI Edge [Object Detector](https://developers.google.com/edge/mediapipe/solutions/vision/object_detector)、[Audio Classifier](https://developers.google.com/edge/mediapipe/solutions/audio/audio_classifier)、[输入预处理](https://developers.google.com/edge/mediapipe/solutions/prepare_data)。

---

**首个开发任务：T01 工程初始化，并行启动 T03、T04 技术验证；完成 T05 媒体互通后再冻结 MVP 媒体和后台服务实现。**
