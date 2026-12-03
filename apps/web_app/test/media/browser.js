// Runs inside a fresh headless Chrome profile. The host track is an animated canvas.
import { record, screenshot } from '/src/media/capture.ts';
import { openProbe } from '/src/media/probe-viewer.ts';

const host = new RTCPeerConnection({ iceServers: [] });
const canvas = document.createElement('canvas');
canvas.width = 160;
canvas.height = 120;
const ctx = canvas.getContext('2d');
let tick = 0;
const timer = setInterval(() => {
  ctx.fillStyle = ++tick % 2 ? 'blue' : 'green';
  ctx.fillRect(0, 0, canvas.width, canvas.height);
}, 60);
const stream = canvas.captureStream(15);
host.addTransceiver(stream.getVideoTracks()[0], {
  direction: 'sendonly',
  streams: [stream],
});
const audioContext = new AudioContext();
await audioContext.resume();
const tone = audioContext.createOscillator();
const output = audioContext.createMediaStreamDestination();
tone.connect(output);
tone.start();
host.addTransceiver(output.stream.getAudioTracks()[0], {
  direction: 'sendrecv',
  streams: [stream],
});
const video = document.createElement('video');
video.autoplay = video.muted = video.playsInline = true;
document.body.append(video);
const socket = new WebSocket('ws://127.0.0.1:8081/test-host');
const sessionId = 'canvas-session';
function send(type, payload, requestId, scoped = true) {
  socket.send(
    JSON.stringify({
      type,
      payload,
      requestId,
      v: 1,
      id: crypto.randomUUID(),
      ts: Date.now(),
      ...(scoped ? { sessionId, generation: 1 } : {}),
    }),
  );
}
const candidates = [];
let answer = false;
let stop;
let offered;
let reportSent = false;
const stages = [];
async function report(ok, details) {
  if (reportSent) return;
  reportSent = true;
  if (!ok)
    details +=
      '; state=' +
      host.connectionState +
      ', signaling=' +
      host.signalingState +
      ', early=' +
      sentEarly +
      ', messages=' +
      stages.join(',') +
      ', video=' +
      video.readyState;
  stop?.close();
  clearInterval(timer);
  for (const track of stream.getTracks()) track.stop();
  host.close();
  tone.stop();
  await audioContext.close();
  socket.close();
  await fetch('/result', {
    method: 'POST',
    body: JSON.stringify({ ok, details }),
  });
}
let sentEarly = false;
async function receive(m) {
  stages.push(m.type);
  if (m.type === 'auth') {
    if (m.payload.token !== 'c9723c3cac86bc63266af8d8a57151dd44b45c00e7244e21da5461e869efcdff') throw Error('custom key encoding');
    send(
      'auth.ok',
      {
        deviceId: 'canvas',
        runtimeId: 'test',
        serverEpoch: 'test',
        role: 'operator',
        capabilities: {
          video: true,
          audio: true,
          talk: true,
          capture: false,
          switchCamera: true,
        },
      },
      m.requestId,
      false,
    );
  }
  if (m.type === 'monitor.start') {
    send('monitor.started', {}, m.requestId);
    // An invalid candidate from another generation must be ignored.
    socket.send(
      JSON.stringify({
        v: 1,
        id: 'old',
        ts: 0,
        type: 'rtc.candidate',
        sessionId,
        generation: 2,
        payload: { candidate: 'obsolete' },
      }),
    );
    host.onicecandidate = ({ candidate }) => {
      if (!candidate) return;
      send('rtc.candidate', candidate.toJSON());
      if (!sentEarly) {
        sentEarly = true;
        send('rtc.offer', { sdp: offered.sdp }, m.requestId);
      }
    };
    offered = await host.createOffer();
    await host.setLocalDescription(offered);
  }
  if (m.type === 'camera.switch') {
    if (m.payload.facing !== 'front' || m.sessionId !== sessionId) throw Error('Invalid camera request');
    send('camera.switched', {facing: 'front'}, m.requestId);
  }
  if (m.type === 'audio.talk') {
    send('audio.talked', { enabled: m.payload.enabled }, m.requestId);
  }
  if (m.type === 'rtc.answer') {
    await host.setRemoteDescription({ type: 'answer', sdp: m.payload.sdp });
    answer = true;
    for (const c of candidates) await host.addIceCandidate(c);
  }
  if (m.type === 'rtc.candidate' && m.payload.candidate) {
    if (answer) await host.addIceCandidate(m.payload);
    else candidates.push(m.payload);
  }
}
let queue = Promise.resolve();
socket.onmessage = ({ data }) => {
  queue = queue
    .then(() => receive(JSON.parse(data)))
    .catch(() => report(false, 'host negotiation failed'));
};
socket.onopen = () => {
  stop = openProbe('看猫 1', video, (status) => {
    if (status === '已收到视频帧') {
      void (async () => {
        if (!sentEarly || video.videoWidth !== 160 || video.videoHeight !== 120)
          throw Error('Video dimensions or candidate ordering failed');
        const png = await screenshot(video);
        const bitmap = await createImageBitmap(png);
        if (bitmap.width !== 160 || bitmap.height !== 120) throw Error('Wrong screenshot size');
        bitmap.close();
        const clip = await new Promise((resolve, reject) => {
          const recorder = record(video.srcObject, resolve, reject);
          setTimeout(() => recorder.stop(), 750);
        });
        if (!clip.size || !clip.type.startsWith('video/')) throw Error('Invalid recording');
        const playback = document.createElement('video');
        playback.muted = true;
        playback.src = URL.createObjectURL(clip);
        try {
          await playback.play();
          if (playback.videoWidth !== 160 || playback.videoHeight !== 120) throw Error('Recording playback failed');
        } finally {
          playback.pause();
          URL.revokeObjectURL(playback.src);
        }
        stop.selectCamera('front');
      })().catch(error => report(false, String(error)));
    } else if (status === '已启用前置摄像头') {
      void stop.setTalk(true).catch(() => report(false, 'microphone setup failed'));
    } else if (status === '对讲已开启') {
      void (async () => {
        for (let attempt = 0; attempt < 30; attempt++) {
          const stats = [...(await host.getStats()).values()];
          const rx = stats.find(
            (r) =>
              r.type === 'inbound-rtp' &&
              r.kind === 'audio' &&
              r.packetsReceived > 0,
          );
          const tx = stats.find(
            (r) =>
              r.type === 'outbound-rtp' &&
              r.kind === 'audio' &&
              r.packetsSent > 0,
          );
          if (rx && tx) {
            await stop.setTalk(false);
            return;
          }
          await new Promise((resolve) => setTimeout(resolve, 100));
        }
        await report(false, 'bidirectional audio RTP timed out');
      })().catch(() => report(false, 'audio stats failed'));
    } else if (status === '对讲已关闭') {
      void host.getStats().then((stats) => {
        const codecs = [...stats.values()]
          .filter((r) => r.type === 'outbound-rtp' && r.packetsSent > 0)
          .map((r) => stats.get(r.codecId)?.mimeType ?? 'unknown');
        return report(
          true,
          'decoded 160x120, PNG screenshot, playable recording, camera switch, early ICE, bidirectional audio RTP; ' +
            codecs.join(', '),
        );
      });
    } else if (
      [
        '媒体连接失败',
        '等待首帧超时',
        '信令或媒体协商失败',
        '无法连接测试信令',
      ].includes(status)
    ) {
      void report(false, status);
    }
  });
};
