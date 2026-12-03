# ADR 005 · Flutter 与 React 共用 v1 线协议

2026-12-03，T02。协议契约已通过本地双端测试，运行中的主机服务由后续任务接入。

## 使用入口

[HTTP 路由](../../shared/schemas/openapi.json) 覆盖 /api/v1 下 13 个入口。[WebSocket 契约](../../shared/schemas/asyncapi.json) 从 Android 主机视角标明 send 和 receive。[JSON Schema](../../shared/schemas/protocol.schema.json) 定义字段、必填性、枚举和数值范围。HTTP 的 x-role 与 WS 的 x-min-role 表示最低角色，Operator 包含 Viewer 权限。Owner 只在监控手机上确认配对和撤销。T06 的服务端仍需按已认证身份逐条授权。

结构、方向和约束的维护入口是 [contract.mjs](../../tools/codegen/contract.mjs) 和 [api.mjs](../../tools/codegen/api.mjs)。采用小型生成器同步导出规范、DTO 与校验函数，避免两套模型手工修改后出现差异。新增 schema 构造时同步扩展生成器和反例。修改后运行：

```sh
just generate
just check-generated
just test-protocol
```

Dart 可使用 `PairingQr.decode(wire)` 或 `EventAckMessage.decode(wire).payload.lastSeq`。TypeScript 使用 `decodeProtocol('PairingQr', wire)` 或 `decodeProtocol('Message', wire)`，后者可按 type 收窄 payload。两端都提供 canUse，根据设备能力与角色决定可用操作。缺失的可选能力视为关闭。使用 [OpenAPI 3.1](https://spec.openapis.org/oas/v3.1.0.html) 与 [AsyncAPI 3.0](https://www.asyncapi.com/docs/reference/specification/v3.0.0)。

## 会话与兼容性

- 时间戳使用 UTC Unix 毫秒和安全整数。seq、afterSeq、watermark、snapshotSeq 均为规范十进制字符串，无前导零，零写作 `"0"`。排序按数值，可使用 BigInt。事件日志允许序号空洞。event.append 的权威序号在 payload.event.seq。
- runtimeId 随主机服务启动更新，用于识别失效的媒体会话。serverEpoch 绑定持久事件库，正常重启时保留，重建库时更新。epoch 不匹配或游标过旧时通过一致性快照重置游标。
- 每条消息有唯一 id。命令、应答使用同一 requestId，主机以已认证设备 ID 和 requestId 去重。monitor.start 请求到达时尚未分配媒体会话。主机通过 monitor.started 返回 sessionId 和正整数 generation。后续信令与媒体控制携带这两个字段，旧代次不再生效。ICE 结束标记为 candidate: null。
- 传输 UTF-8 JSON。WS 单帧最大 131072 字节，SDP 最多 65536 个 Unicode 码点，单条 candidate 最多 4096 个码点。HTTP JSON 写请求建议沿用 128 KiB 入站限制，二进制下载独立处理。服务端应在解析前实施字节上限。
- 同一版本可添加可选字段，解码器保留扩展字段。缺必填字段或类型错误返回 INVALID_MESSAGE，未知 WS 类型返回 UNKNOWN_COMMAND，不支持的整数版本返回 PROTOCOL_UNSUPPORTED。修改字段含义、必填项或方向时重新评估版本。
- 浏览器配对请求在同源 HTTPS 下发出，主机核对 Origin；兑换成功后通过 Secure、HttpOnly、SameSite=Strict Cookie 交付长期凭证。浏览器会话签发和刷新同时验证长期 Cookie、Origin 与 X-CSRF-Token。原生客户端在 JSON 请求中证明持有长期凭证，随后使用短期 Bearer 访问业务路由。浏览器 JSON 响应禁止出现 credential 或 token。
- WS 可以先升级连接。鉴权前只处理 auth，5 秒超时关闭。原生 auth 携带短期 token，浏览器可用经握手校验的同源 Cookie 并发送空 auth payload。完整鉴权后才返回 auth.ok、状态或信令。鉴权、会话代次、请求幂等与限频属于服务端运行时检查。

## 后续实现参考

分享文档中的双手机拓扑、轻量信令服务、断电与网络切换场景可用于 T03–T05 的试验设计。其中有查看端发 Offer 的示例。本项目按开发基线固定由 Android 主机发 rtc.offer、查看端回 rtc.answer；会话恢复和 ICE restart 复用同一方向。协议使用 v、ts 和带命名空间的消息类型。Tailscale 可达性、可信 HTTPS、Android 熄屏采集和音视频互通仍分别以真机记录为准。[用户提供的实现参考](https://chatgpt.com/share/6b1175d2-67d4-83e8-8d04-26292948c083)
