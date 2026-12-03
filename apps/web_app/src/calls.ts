import { defaultEndpoint } from './signaling-address';
type Message = {
  type: string;
  id?: string;
  name?: string;
  to?: string;
  data?: any;
  message?: string;
  caller?: boolean;
  peer?: string;
};
export type Phase =
  | 'connecting'
  | 'idle'
  | 'dialing'
  | 'ringing'
  | 'joining'
  | 'active';
export type Entry = { peer: string; start: number; seconds: number };
export class Calls {
  phase: Phase = 'connecting';
  peer = '';
  notice = '';
  remote?: MediaStream;
  local?: MediaStream;
  remoteCamera = true;
  remoteMic = true;
  private ws: WebSocket;
  private pc?: RTCPeerConnection;
  private dc?: RTCDataChannel;
  private closed = false;
  private flipping = false;
  private id = '';
  private caller = false;
  private start = 0;
  private timer?: number;
  private early: RTCIceCandidateInit[] = [];
  private queue = Promise.resolve();
  constructor(
    name: string,
    private changed: () => void,
    private online: () => void,
    private auto: () => boolean,
    private save: (entry: Entry) => void,
    private offline: (reason: string) => void,
    endpoint = defaultEndpoint(),
  ) {
    this.ws = new WebSocket(endpoint);
    this.ws.onopen = () => this.signal({ type: 'login', name });
    this.ws.onmessage = (e) => {
      const m = JSON.parse(e.data) as Message;
      if (m.type === 'released' && m.id === this.id)
        this.finish('对方已结束连接');
      else this.enqueue(() => this.receive(m));
    };
    this.ws.onclose = () => {
      this.closed = true;
      this.finish();
      this.offline(this.notice || '连接已断开，请重新登录');
    };
    this.ws.onerror = () => {
      this.notice = '无法连接通话服务';
    };
  }
  private enqueue(action: () => Promise<void>) {
    this.queue = this.queue
      .then(() => (this.closed ? undefined : action()))
      .catch(() => this.end('通话未能建立，请检查权限和网络'));
  }
  private signal(m: Message) {
    if (this.ws.readyState === 1) this.ws.send(JSON.stringify(m));
  }
  private control(type: string, data?: unknown) {
    if (this.dc?.readyState === 'open')
      this.dc.send(JSON.stringify({ type, data }));
  }
  dial(to: string) {
    if (this.phase !== 'idle') return;
    this.phase = 'dialing';
    this.peer = to;
    this.notice = '';
    this.signal({ type: 'dial', to });
    this.changed();
  }
  private async receive(m: Message) {
    if (m.type === 'online') {
      this.phase = 'idle';
      this.online();
      this.changed();
      return;
    }
    if (m.type === 'error') {
      if (this.id) return;
      this.notice = m.message || '连接失败';
      if (this.phase === 'connecting') this.ws.close();
      else {
        this.phase = 'idle';
        this.changed();
      }
      return;
    }
    if (m.type === 'pair') {
      if (this.phase !== 'dialing' && (m.caller || this.phase !== 'idle')) {
        this.signal({ type: 'release', id: m.id });
        return;
      }
      this.id = m.id!;
      this.peer = m.peer!;
      this.caller = !!m.caller;
      this.notice = '';
      this.phase = this.caller ? 'dialing' : 'connecting';
      this.timer = window.setTimeout(() => this.end('通话连接超时'), 60000);
      const pc = (this.pc = new RTCPeerConnection());
      pc.onicecandidate = (e) => {
        if (e.candidate && this.pc === pc) {
          if (this.dc?.readyState === 'open') this.control('ice', e.candidate);
          else this.signal({ type: 'ice', id: m.id, data: e.candidate });
        }
      };
      pc.ontrack = (e) => {
        if (this.pc === pc) {
          this.remote = e.streams[0];
          this.changed();
        }
      };
      pc.onconnectionstatechange = () => {
        if (this.pc === pc && pc.connectionState === 'failed')
          this.end('通话连接中断');
      };
      pc.ondatachannel = (e) => this.bind(e.channel, pc);
      if (this.caller) {
        this.bind(pc.createDataChannel('calls'), pc);
        await this.describe('offer', false);
      }
      this.changed();
      return;
    }
    if (!m.id || m.id !== this.id) return;
    if (m.type === 'released') {
      this.finish('对方已结束连接');
      return;
    }
    if (m.type === 'ice') await this.ice(m.data);
    if (m.type === 'offer' || m.type === 'answer') {
      await this.description(m.data);
      if (m.type === 'offer') await this.describe('answer', false);
    }
  }
  private async describe(type: 'offer' | 'answer', direct: boolean) {
    const pc = this.pc!;
    const desc =
      type === 'offer' ? await pc.createOffer() : await pc.createAnswer();
    await pc.setLocalDescription(desc);
    if (this.pc !== pc) return;
    if (direct) this.control(type, desc);
    else this.signal({ type, id: this.id, data: desc });
  }
  private async description(data: RTCSessionDescriptionInit) {
    const pc = this.pc!;
    await pc.setRemoteDescription(data);
    for (const candidate of this.early.splice(0))
      await pc.addIceCandidate(candidate);
  }
  private async ice(data: RTCIceCandidateInit) {
    if (this.pc?.remoteDescription) await this.pc.addIceCandidate(data);
    else this.early.push(data);
  }
  private bind(dc: RTCDataChannel, pc: RTCPeerConnection) {
    if (this.pc !== pc) {
      dc.close();
      return;
    }
    this.dc = dc;
    dc.onopen = () => {
      if (this.caller) this.control('invite');
    };
    dc.onclose = () => {
      if (this.pc === pc) this.end('通话已结束');
    };
    dc.onmessage = (e) =>
      this.enqueue(async () => {
        if (this.pc !== pc) return;
        const { type, data } = JSON.parse(e.data);
        if (type === 'invite' && !this.caller && this.phase === 'connecting') {
          this.phase = 'ringing';
          this.changed();
          if (this.auto()) await this.accept();
        } else if (
          type === 'accept' &&
          this.caller &&
          this.phase === 'dialing'
        ) {
          this.phase = 'joining';
          this.changed();
          if (await this.media()) await this.describe('offer', true);
        } else if (
          type === 'offer' &&
          !this.caller &&
          this.phase === 'joining'
        ) {
          await this.description(data);
          await this.describe('answer', true);
          this.active();
        } else if (
          type === 'answer' &&
          this.caller &&
          this.phase === 'joining'
        ) {
          await this.description(data);
          this.active();
        } else if (type === 'ice') await this.ice(data);
        else if (type === 'end')
          this.end(data === 'reject' ? '对方已拒接' : '通话已结束', false);
        else if (type === 'flip' && this.phase === 'active') {
          const ok = await this.flip();
          if (this.pc === pc) this.control('flipped', ok);
        } else if (type === 'flipped') {
          this.notice = data ? '对方镜头已切换' : '对方镜头无法切换';
          this.changed();
        } else if (type === 'state') {
          this.remoteCamera = data.camera;
          this.remoteMic = data.mic;
          this.changed();
        }
      });
  }
  private active() {
    if (!this.pc) return;
    clearTimeout(this.timer);
    this.phase = 'active';
    this.start = Date.now();
    this.changed();
  }
  private async media() {
    const pc = this.pc;
    const stream = await navigator.mediaDevices.getUserMedia({
      video: true,
      audio: true,
    });
    if (!pc || pc !== this.pc) {
      stream.getTracks().forEach((t) => t.stop());
      return false;
    }
    this.local = stream;
    stream.getTracks().forEach((t) => pc.addTrack(t, stream));
    return true;
  }
  async accept() {
    if (this.phase !== 'ringing') return;
    this.phase = 'joining';
    this.changed();
    try {
      if (await this.media()) this.control('accept');
    } catch {
      this.end('无法打开摄像头或麦克风，请检查权限');
    }
  }
  requestFlip() {
    this.control('flip');
  }
  async flip(): Promise<boolean> {
    const stream = this.local,
      pc = this.pc,
      old = stream?.getVideoTracks()[0];
    if (this.flipping || !stream || !pc || !old?.enabled) return false;
    this.flipping = true;
    let next: MediaStreamTrack | undefined;
    try {
      const cameras = (await navigator.mediaDevices.enumerateDevices()).filter(
        (d) => d.kind === 'videoinput',
      );
      const index = cameras.findIndex(
        (d) => d.deviceId === old.getSettings().deviceId,
      );
      if (cameras.length < 2 || index < 0) return false;
      const device = cameras[(index + 1) % cameras.length];
      next = (
        await navigator.mediaDevices.getUserMedia({
          video: { deviceId: { exact: device.deviceId } },
          audio: false,
        })
      ).getVideoTracks()[0];
      if (pc !== this.pc) return false;
      const sender = pc.getSenders().find((s) => s.track === old);
      if (!sender) return false;
      await sender.replaceTrack(next);
      if (pc !== this.pc) return false;
      next.enabled = old.enabled;
      stream.removeTrack(old);
      stream.addTrack(next);
      old.stop();
      next = undefined;
      return true;
    } catch {
      return false;
    } finally {
      next?.stop();
      this.flipping = false;
    }
  }
  toggle(kind: string) {
    const t = this.local?.getTracks().find((t) => t.kind === kind);
    if (t) {
      t.enabled = !t.enabled;
      this.control('state', {
        camera: this.local!.getVideoTracks()[0].enabled,
        mic: this.local!.getAudioTracks()[0].enabled,
      });
      this.changed();
    }
  }
  end(reason = '通话已结束', notify = true) {
    if (notify)
      this.control('end', this.phase === 'ringing' ? 'reject' : 'hangup');
    if (this.id) this.signal({ type: 'release', id: this.id });
    this.finish(reason);
  }
  private finish(reason = '') {
    clearTimeout(this.timer);
    if (this.start)
      this.save({
        peer: this.peer,
        start: this.start,
        seconds: Math.floor((Date.now() - this.start) / 1000),
      });
    this.start = 0;
    const pc = this.pc;
    this.pc = undefined;
    this.dc?.close();
    pc?.close();
    this.local?.getTracks().forEach((t) => t.stop());
    this.local = undefined;
    this.remote = undefined;
    this.dc = undefined;
    this.early = [];
    this.id = '';
    this.remoteCamera = true;
    this.remoteMic = true;
    this.phase = 'idle';
    this.notice = reason || this.notice;
    this.changed();
  }
  close() {
    this.closed = true;
    this.ws.onclose = null;
    this.ws.onmessage = null;
    this.end();
    this.ws.close();
  }
}
