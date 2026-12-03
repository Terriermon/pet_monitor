# T03 · Tailnet 入站与浏览器 HTTPS 验证

## 2026-12-04 实测

监控端为 RMX3350（Android 13），查看端为 Mac。Mac 的 Tailscale 版本为 1.104.7，MagicDNS 可用。手机与 Mac 当次使用的物理网络、手机 Tailscale 版本和 APK 构建号未单独记录。2026-12-03 的 Wi-Fi 与独立移动网络实测另见任务清单。

| 手机状态 | 访问方式 | HTTP 健康检查 | WebSocket 固定回显 | UDP 固定回显 |
| --- | --- | --- | --- | --- |
| 用户开启监听前 | Tailnet IPv4 / MagicDNS，各一轮 | 均失败 | 均失败 | 均失败 |
| 用户确认开始监听 | Tailnet IPv4 / MagicDNS，各一轮 | 均通过 | 均通过 | 均通过 |
| 用户确认停止监听 | Tailnet IPv4 / MagicDNS，各一轮 | 均失败 | 均失败 | 均失败 |

每个成功的响应都核对了协议内容。监听期间另采集 13 次健康响应，历时约 64 秒，全部成功。Tailscale ping 在此次探测期间报告 direct，仅代表该时刻两端的 Tailnet 路径。中继条件未测。服务绑定手机选出的 Tailnet IPv4，未发现该地址时回退至回环。尚未用 ACL 受限的第三台设备测试拒绝访问。

## 桌面反代与 TLS

复用已加入 Tailnet 的 Mac 作为反代。上游只转发固定健康检查和 WebSocket 回显。此次实测使用临时测试 CA 为回环地址签发证书，HTTPS 和 WSS 均经此代理到达正在监听的真机。默认不信任该 CA 的 Node 客户端两项均失败，仅为验证进程设置 CA 后两项均通过。测试结束时已关闭临时代理并删除测试证书。正式浏览器可信入口仍待验收。

本机 Tailscale 报告可签发域名列表为空，`tailscale cert` 提示 Tailnet 尚未启用或配置 HTTPS。管理员启用后，使用 Serve 管理 HTTPS 证书和续期，并保持反代 Mac 在线。签发公信证书会将节点域名写入公开证书透明度日志。[Tailscale HTTPS](https://tailscale.com/docs/how-to/set-up-https-certificates) · [Serve CLI](https://tailscale.com/docs/reference/tailscale-cli/serve)

## 复测

1. 手机显式开始监听。在查看端分别执行 `node tools/probe/reachability.mjs <手机-Tailnet-IPv4>` 与 `node tools/probe/reachability.mjs <手机-MagicDNS>`。另用 `tailscale ping <手机节点>` 确认 direct / relay。记录手机、查看端的物理网络与时间。
2. Mac 执行 `node tools/probe/https-upstream.mjs <手机-Tailnet-IPv4>`，记下输出的回环端口。在配置了 HTTPS 的测试 Tailnet，使用空闲端口运行前台 `tailscale serve --https=8443 http://127.0.0.1:<回环端口>`。从另一台查看设备执行 `node tools/probe/reachability.mjs https://<Mac-完整-MagicDNS>:8443`，再用目标浏览器打开同源健康检查并验证 WSS 回显。测试结束时终止本次前台 Serve 与上游进程。
3. 独立验证 TLS 终止时，可为代理提供匹配的 PEM 证书和私钥：`node tools/probe/https-upstream.mjs <手机-Tailnet-IPv4> <证书.pem> <私钥.pem>`。代理只在回环监听。用含回环 IP SAN 的测试证书，执行 `NODE_EXTRA_CA_CERTS=<测试CA.pem> node tools/probe/reachability.mjs https://127.0.0.1:<回环端口>`。移除环境变量，用同一测试证书复测拒绝路径。
4. 分别记录断充电、手机切换网络和 Wi-Fi 保持关联但 WAN 断开时的结果，恢复后重复探测。当前缺这些物理场景的对照数据。真实视频、媒体权限及远端对讲另按 T05 验证。

浏览器验收时打开 Serve 地址下的 `/api/v1/health`。确认浏览器正常验证证书后，在该页开发者控制台运行以下代码，记录安全上下文、相同来源的回显内容及浏览器版本。

```js
console.log('secure context', window.isSecureContext);
const probe = new WebSocket('wss://' + location.host + '/probe/ws');
const deadline = setTimeout(() => { console.log('WSS timeout'); probe.close(); }, 6000);
probe.onopen = () => probe.send('pet-monitor-probe');
probe.onmessage = ({ data }) => {
  console.log('WSS echo', data === 'pet-monitor-probe');
  probe.close();
};
probe.onerror = () => console.log('WSS failed');
probe.onclose = () => clearTimeout(deadline);
```
