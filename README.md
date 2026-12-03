# Pet Monitor

每台运行通话服务的设备维护自己的在线用户名目录。双方登录同一服务后即可互拨。用不同的自定义密钥登录两台设备，即可按用户名互拨视频。新账户默认开启自动接听，在线设备会自动接听来电并打开音视频。退出登录会删除该端保存的用户名、自动接听设置和通话历史。用户主动保存的媒体文件可在本地保留。

## 选择哪台设备提供通话服务

在一台设备上提供服务，其他设备在登录页连接它。通话双方都可以主动拨打或接听。

| 登录页的「作为通话主机」 | 如何登录 |
| --- | --- |
| 开启 | 地址框隐藏，输入本机的用户名。Flutter 应用会在本机启动服务；Web 通话台使用提供页面的服务进程。 |
| 关闭 | 输入提供服务的设备 IP 和自己的用户名，裸 IP 自动使用端口 `10086`。 |

**用 Android 手机作为服务端**（iOS 和 Flutter 桌面端操作相同）：

1. 开启手机的 Tailscale 或连接局域网，打开 Pet Monitor，在登录页打开「作为通话主机」。输入用户名（例如 `pet-phone`）并登录。
2. 手机首页会显示服务 IP。应用优先监听本机的 Tailscale IPv4，其次选择局域网 IPv4。Android 登录并允许摄像头、麦克风后，会显示后台通话服务通知。按 Home 返回桌面后仍可接听，通知内可挂断。请保持 Tailscale 在线。退出登录会停止服务。iOS 托管请保持应用在前台。
3. 另一台手机或电脑上的原生应用关闭该开关，填入上一步显示的 IP，以另一个用户名登录。若使用电脑浏览器，可打开本机 Web 通话台，关闭开关并填入**手机**的 IP。此时用户注册、查找和呼叫都由手机处理。
4. 输入 `pet-phone` 拨打。手机托管时，两台原生设备可以在没有电脑在线的情况下互拨。

手机也提供 Web 静态页面。通过手机的明文 HTTP 地址可以检查服务是否可达。浏览器音视频通话需使用可信 HTTPS 入口或本机 localhost 页面；从 HTTPS 页面连接远端服务时使用 WSS。普通网页由提供它的设备进程监听端口，在浏览器所在设备托管可运行本项目的 Node 服务或安装原生应用。

## 用电脑作为服务端（Tailscale）

电脑运行 Web 通话台和信令服务，手机运行 Android 应用。两台设备都登录 Tailscale，加入同一个能互相访问的 Tailnet。首次搭建请先完成下方的「首次安装」。

| 在哪里操作 | 打开或填写的地址 |
| --- | --- |
| 运行服务的电脑浏览器 | [打开本机通话台](http://127.0.0.1:10086/) |
| Android 登录页关闭服务端开关后的「服务地址」 | `100.68.47.30` |

`100.68.47.30` 是本次验证所用电脑的 Tailscale IPv4。换电脑时，请换成新电脑的 Tailscale IPv4。手机直接粘贴电脑的 IP 即可，应用会自动连接固定端口 `10086` 上的 `/calls/ws`。已有的完整服务地址也可以继续使用。

### 1. 在电脑上启动通话台

在项目根目录运行以下命令，使用期间保持终端运行。如果浏览器已能打开上表的通话台，可以直接进入下一步。

```sh
pnpm --filter @pet-monitor/web dev --host 127.0.0.1
```

Web 开发服务和本地预览默认都使用 `10086`。换电脑运行时端口相同，请在新电脑上配置下一步的转发，并让双方都连接新电脑。端口已被占用时，服务会报告错误并停止启动。

### 2. 将端口转发给 Tailnet 内的手机

当前 Mac 已配置后台转发。打开另一个终端查看配置，并在更换电脑时查询它的 Tailscale IPv4。

```sh
TS=/Applications/Tailscale.app/Contents/MacOS/Tailscale
"$TS" ip -4
"$TS" serve status
```

状态中应能看到 Tailnet 的 TCP 端口 `10086` 指向 `127.0.0.1:10086`。新电脑或尚未配置转发时，在同一终端执行一次：

```sh
"$TS" serve --bg --tcp=10086 tcp://127.0.0.1:10086
```

已将 Tailscale CLI 加入 PATH 的电脑可用 `tailscale` 替代 `"$TS"`。后台转发与通话台是两个独立进程。重启电脑后，请确认 Tailscale 在线，并按第 1 步启动通话台。需要取消这条转发时，运行 `"$TS" serve --tcp=10086 off`。

### 3. 安装应用并登录两端

已安装新版 Android 应用的手机可以直接打开。首次通过 USB 安装时，开启手机的 USB 调试并授权电脑，在项目根目录运行：

```sh
just build-android
adb install -r apps/flutter_app/build/app/outputs/flutter-apk/app-debug.apk
```

1. **手机**打开 Pet Monitor，关闭「作为通话主机」，按上表填写「服务地址」，输入自定义用户名，例如 `pet-phone`，点击「登录」并按提示授权摄像头和麦克风。地址在运行时填写，登录成功后会保存在本机。要更换服务，退出登录后重新填写。通过 Tailscale 通话时可以拔掉 USB。
2. **电脑**用浏览器打开上表的本机通话台，保持「作为通话主机」开启，以另一个用户名登录，例如 `desk-web`。如果首页列出待授权项，可点击授权。登录完成后，两端的摄像头和麦克风保持关闭。

### 4. 拨打一通电话

在电脑的「对方用户名」输入 `pet-phone`，点击「拨打」。新账户将自动接听并开启音视频。需要手动接听时，在手机首页关闭「自动接听」；已有账户会沿用保存的开关状态。手机也可以输入 `desk-web` 呼叫电脑。挂断后可以在「最近通话」查看开始时间和时长。

### 连不上时怎么检查

| 现象 | 检查方法 |
| --- | --- |
| 手机提示「无法启动本机通话服务」 | 若以前用过 USB 调试，在电脑运行 `adb -d reverse --list`。若出现 `tcp:10086 tcp:10086`，运行 `adb -d reverse --remove tcp:10086` 释放手机端口，然后在手机重试登录。 |
| 电脑打不开通话台 | 确认第 1 步的进程仍在运行，终端显示的端口为 `10086`。 |
| 电脑能打开，手机登录失败 | 先用手机浏览器打开完整网址 `http://100.68.47.30:10086/`（换电脑时替换 IP）。若页面打不开，检查两端 Tailscale 在线状态、电脑的 Tailscale IPv4、Tailnet 访问权限和第 2 步的转发状态。若页面能打开，请在 Android 应用内填写该电脑的 IP 登录，并检查用户名是否已被占用。 |
| 登录成功，但拨号提示对方未在线 | 核对对方首页显示的用户名，确认两端连接的是同一台电脑上的通话服务。 |
| 收到呼叫但没有音视频 | 检查两端摄像头和麦克风权限，再检查设备间的 WebRTC 直连网络。TCP 转发负责登录和初次建连，通话控制走 DataChannel，音视频走 WebRTC 媒体轨道。 |

### 其他连接方式

- **USB 调试**：手机作为客户端时，在电脑执行 `adb -d reverse tcp:10087 tcp:10086`，手机应用的服务地址填写 `http://127.0.0.1:10087`，使用期间保持 USB 连接。手机端的 `10086` 专供主机模式监听。
- **同一局域网**：将第 1 步的 `--host` 改为电脑的局域网 IP，例如 `192.168.1.10`。手机应用填写 `192.168.1.10`。可在本机另行使用 HTTPS 代理为浏览器提供安全上下文。
- **HTTPS 部署**：远端浏览器通过 HTTPS 打开通话台，反向代理需支持同源 `/calls/ws` 的 WebSocket 升级。手机可填写 `https://call.example.com` 或完整的 `wss://call.example.com/calls/ws`。Web 静态文件单独托管时可用 `VITE_CALL_URL` 指定信令地址。
- **构建预览与测试**：在根目录运行 `just build-web` 后可用 `pnpm --filter @pet-monitor/web exec vite preview` 预览。运行 `node apps/web_app/test/media/smoke.mjs --calls` 可使用本机 Chrome 和虚拟媒体设备测试双方通话。

## 首次安装

1. 安装 Flutter 3.44.1（内含 Dart 3.12.1）、Node 24.22.3、pnpm 10.6.5 和 just。使用 FVM 时，在根目录执行 `fvm install 3.44.1` 和 `fvm use 3.44.1`，将项目的 `.fvm/flutter_sdk/bin` 加入 PATH。Node 版本见 `.node-version`，可用 `corepack enable` 启用项目指定的 pnpm。
2. 核对 `flutter --version`、`node -v`、`pnpm -v`、`just --version`。运行 `flutter doctor -v` 检查目标平台工具链。首次解析需要访问 pub.dev、npm 与 Flutter 制品仓库。已设置其他 Pub 镜像的开发机可先设置 `PUB_HOSTED_URL=https://pub.dev`，与根锁文件一致。
3. 在根目录运行 `just bootstrap`。Dart Pub 与 pnpm 各自使用根目录锁文件。运行 `dart run melos list` 可查看 Dart 成员。

| 目标 | 本地工具链 | 启动方式 |
| --- | --- | --- |
| Web | Node、pnpm | 根目录运行 `pnpm --filter @pet-monitor/web dev`，打开终端显示的本机地址 |
| Android | Android Studio、Android SDK 36、Build-Tools 36.0.0、JDK 17 或兼容版本，接受 SDK licenses | 在 apps/flutter_app 运行 `flutter devices`，再运行 `flutter run -d <设备ID>` |
| iOS 15+ | macOS、Xcode、iOS Simulator；真机还需配置签名 | 在同一目录运行 `flutter run -d <设备ID>` |
| macOS 12+ | macOS、Xcode，按 Flutter Doctor 配齐开发工具 | 在同一目录运行 `flutter run -d macos` |
| Windows | Windows、Visual Studio 的“使用 C++ 的桌面开发”工作负载与 Windows SDK | 在同一目录运行 `flutter run -d windows` |

## 检查与构建

| 根目录命令 | 内容或产物 |
| --- | --- |
| `just lint` | Dart 格式、Flutter analyze、TypeScript strict 检查 |
| `just test` | Flutter widget 测试与 React 登录页测试 |
| `just build-web` | Vite 静态目录 apps/web_app/dist |
| `just build-android` | 调试包 apps/flutter_app/build/app/outputs/flutter-apk/app-debug.apk |
| `just copy-web` | 重建 Web 并替换 apps/flutter_app/assets/web 中的生成资源，供 T09 接入 |
| `just generate` | 生成 OpenAPI、AsyncAPI、共享 JSON Schema 及双端 DTO 与校验代码 |

运行 `just check-generated` 可检测生成漂移，`just test-protocol` 可单独运行双端协议样本交换。

GitHub Actions 在 Linux 检查双端并构建 Web 和 Android，在 macOS 构建未签名 iOS 应用和 macOS 应用，在 Windows 构建桌面应用。平台构建与真机验收分别记录。

Android 后台采集与媒体验证使用调试构建。WebRTC 真机验证入口、自定义查看密钥和本地 Chrome 冒烟命令见 [ADR 002](docs/adr/002-media-probe.md)。

## M0 真机准备

准备一台连接 Wi-Fi 的 Android 监控手机、一台使用独立移动网络的查看手机，以及可加入同一测试 Tailnet 的浏览器设备。记录系统、机型、Tailscale 和浏览器版本，用于 T03 的跨网 TCP/WS/UDP、HTTPS 验证和 T04 的退出界面、熄屏采集验证。

## T01 本地验收记录（2026-12-03）

| 验证命令或环境 | 实际结果 |
| --- | --- |
| 临时干净源码副本，`just bootstrap` | Pub 严格按根锁解析，pnpm 报告锁文件一致 |
| `dart run melos list` | 输出 pet_monitor |
| `just lint`、`just test` | Dart 格式无变更，Flutter analyze 无问题，TypeScript 检查通过。Flutter 与 React 首屏测试各通过 1 项 |
| `just build-web`、`just copy-web` | Chrome 从本机 HTTP 地址加载生产产物并渲染“暂无已配对的设备”。复制目录与 dist 逐文件一致 |
| `flutter run -d macos --no-pub --no-resident` | 构建出 build/macos/Build/Products/Debug/pet_monitor.app 并启动 Dart 运行时。CLI 报告窗口前置失败 |
| `flutter build ios --debug --no-codesign`、`flutter build ios --simulator --debug` | Xcode 27.2 分别生成 build/ios/iphoneos/Runner.app 与 build/ios/iphonesimulator/Runner.app。iOS 和 macOS 的 build 路径均相对 apps/flutter_app |
| `just build-android`、ADB 安装和冷启动 | RMX3350，Android 13（API 33），调试版本 0.1.0+1，USB 部署。安装输出 Success，MainActivity 返回 Status: ok、LaunchState: COLD。UI Automator 读取到“暂无已配对的设备”。设备已安装 Tailscale，跨网连通性留待 T03 实测 |
| Windows、托管 CI | 工作流已配置，暂无运行记录 |

本机核对了 Web 安装树中 58 个包的许可证字段，包含 MIT、Apache-2.0、ISC 和 BSD-3-Clause。Dart 已解析的外部包目录附带 LICENSE，SDK 中的 flutter_test 使用 Flutter 仓库许可证。
