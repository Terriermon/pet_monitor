import { decodeProtocol } from '@pet-monitor/protocol';
import type { Message, RtcCandidateMessage } from '@pet-monitor/protocol';

type Report = (status: string) => void;

// Only used by the development viewer. The Android listener is reached via adb forward.
export function openProbe(
  key: string,
  video: HTMLVideoElement,
  report: Report,
  onTalkReady?: () => void,
  onDiagnostics?: (text: string) => void,
  onCameraReady?: (ready: boolean) => void,
  onNetwork?: (type: string) => void,
) {
  const socket = new WebSocket('ws://127.0.0.1:8081/api/v1/ws');
  const startId = crypto.randomUUID();
  const started = performance.now();
  let scope: { sessionId: string; generation: number } | undefined;
  let peer: RTCPeerConnection | undefined;
  let closed = false;
  let answered = false,
    allowTalk = false;
  let cameraAvailable = false;
  let cameraRequest: string | undefined;
  let mic: MediaStream | undefined;
  let uplink: RTCRtpSender | undefined;
  let changingMic = false;
  async function setTalk(enabled: boolean) {
    if (closed || !answered || !uplink || !allowTalk || changingMic) return;
    changingMic = true;
    try {
      if (enabled) {
        const acquired = await navigator.mediaDevices.getUserMedia({
          audio: true,
          video: false,
        });
        if (closed) {
          acquired.getTracks().forEach((t) => t.stop());
          return;
        }
        mic = acquired;
        await uplink.replaceTrack(mic.getAudioTracks()[0]);
      } else {
        mic?.getTracks().forEach((t) => t.stop());
        mic = undefined;
        await uplink.replaceTrack(null);
      }
      if (!closed)
        send(
          'audio.talk',
          { enabled },
          { ...scope, requestId: crypto.randomUUID() },
        );
    } catch (error) {
      mic?.getTracks().forEach((t) => t.stop());
      mic = undefined;
      throw error;
    } finally {
      changingMic = false;
    }
  }
  const early: RTCIceCandidateInit[] = [];
  const media = new MediaStream();
  video.srcObject = media;
  function send(type: string, payload: object, fields: object = {}) {
    if (socket.readyState === WebSocket.OPEN)
      socket.send(
        JSON.stringify({
          v: 1,
          id: crypto.randomUUID(),
          ts: Date.now(),
          type,
          payload,
          ...fields,
        }),
      );
  }
  function finish(status: string) {
    if (closed) return;
    closed = true;
    clearTimeout(timeout);
    if (scope)
      send(
        'monitor.stop',
        { reason: 'viewer exit' },
        { ...scope, requestId: crypto.randomUUID() },
      );
    mic?.getTracks().forEach((t) => t.stop());
    peer?.close();
    socket.close();
    for (const track of media.getTracks()) track.stop();
    video.srcObject = null;
    report(status);
  }
  const timeout = window.setTimeout(() => finish('等待首帧超时'), 20000);
  async function accept(m: Message) {
    if (closed) return;
    if (m.type === 'device.state') {
      onNetwork?.(m.payload.network);
      return;
    }
    if (m.type === 'error') {
      if (cameraRequest && m.requestId === cameraRequest) {
        cameraRequest = undefined;
        onCameraReady?.(true);
        report(m.payload.message);
        return;
      }
      finish(m.payload.message);
      return;
    }
    if (m.type === 'auth.ok') {
      cameraAvailable = m.payload.role === 'operator' && m.payload.capabilities.switchCamera;
      allowTalk = m.payload.role === 'operator' && m.payload.capabilities.talk;
      send(
        'monitor.start',
        { video: true, audio: m.payload.capabilities.audio, profile: 'saver' },
        { requestId: startId },
      );
      return;
    }
    if (m.type === 'monitor.started' && m.requestId === startId && !peer) {
      scope = { sessionId: m.sessionId, generation: m.generation };
      peer = new RTCPeerConnection({ iceServers: [] });
      peer.onicecandidate = ({ candidate }) =>
        send(
          'rtc.candidate',
          candidate?.toJSON() ?? { candidate: null },
          scope,
        );
      peer.onconnectionstatechange = () => {
        if (peer?.connectionState === 'failed') finish('媒体连接失败');
      };
      peer.ontrack = ({ track }) => {
        media.addTrack(track);
        if (track.kind === 'video') {
          video.requestVideoFrameCallback(() => {
            if (!closed) {
              clearTimeout(timeout);
              report('已收到视频帧');
              if (peer && onDiagnostics) {
                const elapsed = Math.round(performance.now() - started);
                void peer
                  .getStats()
                  .then((stats) => {
                    if (closed) return;
                    const codecs = new Set<string>();
                    let pair = 'unknown';
                    stats.forEach((r) => {
                      if (r.type === 'inbound-rtp' && r.codecId) {
                        const mime = stats.get(r.codecId)?.mimeType;
                        if (mime) codecs.add(mime);
                      }
                      if (r.type === 'transport' && r.selectedCandidatePairId) {
                        const selected = stats.get(r.selectedCandidatePairId);
                        if (selected)
                          pair = [
                            selected.localCandidateId,
                            selected.remoteCandidateId,
                          ]
                            .map(
                              (id) => stats.get(id)?.candidateType ?? 'unknown',
                            )
                            .join(' / ');
                      }
                    });
                    onDiagnostics(
                      '首帧 ' +
                        elapsed +
                        ' ms · ' +
                        ([...codecs].join(', ') || '编解码器未知') +
                        ' · ICE ' +
                        pair,
                    );
                  })
                  .catch(() => {});
              }
            }
          });
          void video.play().catch(() => {
            if (!closed) report('请点击视频播放');
          });
        }
      };
      report('正在协商媒体');
      return;
    }
    if (
      !peer ||
      !scope ||
      m.sessionId !== scope.sessionId ||
      m.generation !== scope.generation
    )
      return;
    if (m.type === 'rtc.offer') {
      await peer.setRemoteDescription({ type: 'offer', sdp: m.payload.sdp });
      for (const c of early) await peer.addIceCandidate(c);
      early.length = 0;
      const audio = peer
        .getTransceivers()
        .find((t) => t.receiver.track.kind === 'audio');
      if (allowTalk && audio) {
        audio.direction = 'sendrecv';
        uplink = audio.sender;
      }
      const answer = await peer.createAnswer();
      await peer.setLocalDescription(answer);
      if (!closed)
        send(
          'rtc.answer',
          { sdp: answer.sdp },
          { ...scope, requestId: m.requestId },
        );
      answered = true;
      if (!closed && cameraAvailable) onCameraReady?.(true);
      if (!closed && uplink) onTalkReady?.();
    } else if (m.type === 'rtc.candidate') {
      const payload: RtcCandidateMessage['payload'] = m.payload;
      const c = {
        candidate: payload.candidate ?? '',
        sdpMid: payload.sdpMid,
        sdpMLineIndex: payload.sdpMLineIndex,
      };
      if (answered) await peer.addIceCandidate(c);
      else if (early.length < 128) early.push(c);
      else finish('候选消息过多');
    } else if (m.type === 'camera.switched' && m.requestId === cameraRequest) {
      cameraRequest = undefined;
      onCameraReady?.(true);
      report(m.payload.facing === 'front' ? '已启用前置摄像头' : '已启用后置摄像头');
    } else if (m.type === 'audio.talked') {
      report(m.payload.enabled ? '对讲已开启' : '对讲已关闭');
    } else if (m.type === 'monitor.stopped') finish('监控端已停止');
  }
  let pending = Promise.resolve();
  socket.onmessage = (event) => {
    pending = pending
      .then(() => accept(decodeProtocol('Message', event.data)))
      .catch(() => finish('信令或媒体协商失败'));
  };
  socket.onopen = async () => {
    try {
      const data = await crypto.subtle.digest('SHA-256',new TextEncoder().encode(key));
      const token = Array.from(new Uint8Array(data),byte => byte.toString(16).padStart(2,'0')).join('');
      send('auth',{token},{requestId:crypto.randomUUID()});
    } catch { finish('无法处理查看密钥'); }
  };
  socket.onerror = () => finish('无法连接测试信令');
  socket.onclose = () => finish('连接已结束');
  function selectCamera(facing: 'front' | 'back') {
    if (closed || !answered || !cameraAvailable || cameraRequest) return;
    cameraRequest = crypto.randomUUID();
    onCameraReady?.(false);
    send('camera.switch', { facing }, { ...scope, requestId: cameraRequest });
  }
  return { close: () => finish('已断开'), setTalk, selectCamera };
}
