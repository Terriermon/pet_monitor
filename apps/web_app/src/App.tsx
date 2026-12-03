import { useEffect, useRef, useState } from 'react';
import { defaultEndpoint, signalingAddress } from './signaling-address';
import { Calls, type Entry } from './calls';
import { download, record, screenshot } from './media/capture';

const key = 'pet-monitor.calls.v1';
function read() {
  try {
    return JSON.parse(localStorage.getItem(key) || '{}');
  } catch {
    return {};
  }
}
const duration = (s: number) => Math.floor(s / 60) + ' 分 ' + (s % 60) + ' 秒';
function PetMark() {
  return (
    <div className="pet-art" aria-hidden="true">
      <div className="orbit" />
      <div className="cat">
        <i />
        <i />
        <b />
        <em />
      </div>
    </div>
  );
}
export function App() {
  const [name, setName] = useState(''),
    [signed, setSigned] = useState(false),
    [busy, setBusy] = useState(false);
  const [hosting, setHosting] = useState(true),
    [address, setAddress] = useState('');
  const [to, setTo] = useState(''),
    [notice, setNotice] = useState(''),
    [, paint] = useState(0);
  const [missing, setMissing] = useState<string[]>([]),
    [recording, setRecording] = useState(false);
  const calls = useRef<Calls | undefined>(undefined),
    video = useRef<HTMLVideoElement>(null);
  const rec = useRef<MediaRecorder | undefined>(undefined);
  const account = useRef<{
    name: string;
    auto: boolean;
    history: Entry[];
    hosting: boolean;
    endpoint: string;
  }>({
    name: '',
    hosting: true,
    endpoint: '',
    auto: true,
    history: [],
  });
  function persist() {
    try {
      localStorage.setItem(key, JSON.stringify(account.current));
    } catch {
      setNotice('浏览器无法保存当前账户数据');
    }
  }
  async function permissions() {
    const result = await Promise.all(
      ['camera', 'microphone'].map(async (p, i) => {
        try {
          const status = await navigator.permissions.query({
            name: p as PermissionName,
          });
          return status.state === 'granted' ? '' : ['摄像头', '麦克风'][i];
        } catch {
          return ['摄像头', '麦克风'][i] + '（状态待确认）';
        }
      }),
    );
    setMissing(result.filter(Boolean));
  }
  function login(
    value: string,
    usePageService = hosting,
    remoteAddress = address,
  ) {
    if (calls.current || !value.trim()) return;
    let endpoint: string;
    try {
      endpoint = usePageService
        ? defaultEndpoint()
        : signalingAddress(remoteAddress);
    } catch {
      setNotice('请输入有效的服务地址，例如 100.68.47.30');
      return;
    }
    if (location.protocol === 'https:' && endpoint.startsWith('ws://')) {
      setNotice(
        'HTTPS 网页请填写 WSS 服务地址，或用本机 HTTP 通话台连接这个 IP',
      );
      return;
    }
    const user = value.trim();
    setName(user);
    setBusy(true);
    setNotice('');
    const stored = read();
    account.current =
      stored.name === user &&
      (stored.endpoint || defaultEndpoint()) === endpoint
        ? {
            name: user,
            hosting: usePageService,
            endpoint,
            auto: stored.auto !== false,
            history: Array.isArray(stored.history) ? stored.history : [],
          }
        : {
            name: user,
            auto: true,
            history: [],
            hosting: usePageService,
            endpoint,
          };
    try {
      const session = new Calls(
        user,
        () => paint((n) => n + 1),
        () => {
          persist();
          setSigned(true);
          setBusy(false);
          void permissions();
        },
        () => account.current.auto,
        (entry) => {
          account.current.history = [entry, ...account.current.history].slice(
            0,
            100,
          );
          persist();
        },
        (reason) => {
          calls.current = undefined;
          setSigned(false);
          setBusy(false);
          setNotice(reason);
        },
        endpoint,
      );
      calls.current = session;
    } catch {
      setBusy(false);
      setNotice('无法连接通话服务，请检查服务地址');
    }
  }
  useEffect(() => {
    const saved = read();
    if (saved.name) {
      const mode = saved.hosting !== false;
      const target = mode ? '' : saved.endpoint || '';
      setHosting(mode);
      setAddress(target);
      login(saved.name, mode, target);
    }
    const refresh = () => {
      if (calls.current) void permissions();
    };
    window.addEventListener('focus', refresh);
    return () => {
      window.removeEventListener('focus', refresh);
      calls.current?.close();
      calls.current = undefined;
    };
  }, []);
  const c = calls.current,
    active = c?.phase === 'active',
    remote = c?.remote;
  useEffect(() => {
    if (video.current) video.current.srcObject = remote || null;
  }, [active, remote]);
  useEffect(() => {
    if (!active && rec.current?.state === 'recording') rec.current.stop();
  }, [active]);
  function logout() {
    c?.close();
    calls.current = undefined;
    localStorage.removeItem(key);
    setHosting(true);
    setAddress('');
    setSigned(false);
    setBusy(false);
    setName('');
    setTo('');
    setNotice('');
    setMissing([]);
  }
  async function grant() {
    try {
      const s = await navigator.mediaDevices.getUserMedia({
        video: true,
        audio: true,
      });
      s.getTracks().forEach((t) => t.stop());
      await permissions();
    } catch {
      setNotice('请在浏览器的网站权限中允许摄像头和麦克风');
    }
  }
  function capture(movie: boolean) {
    if (!remote || !video.current) return;
    if (!movie) {
      void screenshot(video.current)
        .then((b) => download(b, 'png'))
        .catch(() => setNotice('尚无可截图的画面'));
      return;
    }
    if (rec.current?.state === 'recording') {
      rec.current.stop();
      return;
    }
    try {
      rec.current = record(
        remote,
        (b) => {
          download(b, b.type.includes('mp4') ? 'mp4' : 'webm');
          setRecording(false);
        },
        () => {
          setRecording(false);
          setNotice('录像保存失败');
        },
      );
      setRecording(true);
    } catch {
      setNotice('浏览器无法录制当前通话');
    }
  }
  const toggle = (kind: string, label: string) => {
    const on = c?.local?.getTracks().find((t) => t.kind === kind)?.enabled;
    return (
      <button aria-pressed={on} onClick={() => c?.toggle(kind)}>
        {label} · {on ? '开' : '关'}
      </button>
    );
  };
  return (
    <main>
      <header>
        <span className="brand">
          <span aria-hidden="true" className="brand-icon">
            ◉
          </span>{' '}
          Pet Monitor
        </span>
        {signed && (
          <button className="quiet" onClick={logout}>
            退出登录
          </button>
        )}
      </header>
      {!signed ? (
        <div className="login-layout">
          <section className="cover">
            <PetMark />
            <div>
              <h1>宠物视频通话</h1>
              <p>默认自动接听，接通时开启摄像头和麦克风。</p>
            </div>
          </section>
          <form
            className="login card"
            onSubmit={(e) => {
              e.preventDefault();
              login(name);
            }}
          >
            <h2>登录通话台</h2>
            <p>选择一个用户名，让对方可以呼叫这台设备。</p>
            <label htmlFor="name">用户名</label>
            <input
              id="name"
              disabled={busy}
              autoComplete="username"
              maxLength={64}
              required
              value={name}
              onChange={(e) => setName(e.target.value)}
              placeholder="给这台设备起个名字"
            />
            <label className="switch host-mode">
              <span>
                <strong>作为通话主机</strong>
                <small>
                  {hosting
                    ? '其他设备可加入本页所在的通话服务'
                    : '连接另一台设备提供的通话服务'}
                </small>
              </span>
              <input
                type="checkbox"
                role="switch"
                disabled={busy}
                checked={hosting}
                onChange={(e) => {
                  setHosting(e.target.checked);
                  setNotice('');
                }}
              />
            </label>
            {!hosting && (
              <>
                <label htmlFor="service">服务地址</label>
                <input
                  id="service"
                  inputMode="url"
                  disabled={busy}
                  required
                  value={address}
                  placeholder="服务端的 Tailscale IP"
                  onChange={(e) => setAddress(e.target.value)}
                />
              </>
            )}
            <button
              className="primary"
              disabled={busy || !name.trim() || (!hosting && !address.trim())}
            >
              {busy ? '正在连接…' : '登录'}
            </button>
          </form>
        </div>
      ) : active ? (
        <section className="stage">
          <video playsInline autoPlay ref={video} />
          <div className="call-title">
            <small>通话中</small>
            <h2>{c.peer}</h2>
            {!c.remoteCamera && '对方摄像头已关闭'}{' '}
            {!c.remoteMic && '对方已静音'}
          </div>
          <aside>
            <button onClick={() => capture(true)}>
              {recording ? '停止录屏' : '录屏'}
            </button>
            <button onClick={() => capture(false)}>截图</button>
            <button
              onClick={() => {
                setNotice('');
                c.requestFlip();
              }}
            >
              翻转对方镜头
            </button>
          </aside>
          <footer>
            {toggle('video', '摄像头')}
            <button
              title="翻转己方摄像头"
              aria-label="翻转己方摄像头"
              onClick={async () => {
                const ok = await c.flip();
                if (calls.current === c)
                  setNotice(ok ? '已切换镜头' : '当前镜头无法切换');
              }}
            >
              <svg
                aria-hidden="true"
                width="22"
                height="22"
                viewBox="0 0 24 24"
                fill="none"
                stroke="currentColor"
                strokeWidth="1.8"
              >
                <path d="M3 10a9 9 0 0 1 16-4l2 3m0-6v6h-6M21 14a9 9 0 0 1-16 4l-2-3m0 6v-6h6" />
                <circle cx="12" cy="12" r="2.6" />
              </svg>
            </button>
            {toggle('audio', '麦克风')}
            <button className="danger" onClick={() => c.end()}>
              挂断
            </button>
          </footer>
        </section>
      ) : (
        c && (
          <>
            <div className="identity">
              <small>我的通话台</small>
              <h1>{name}</h1>
            </div>
            {c.phase === 'ringing' && (
              <section
                role="alert"
                className="ring"
                ref={(el) => {
                  el?.scrollIntoView({ block: 'nearest' });
                }}
              >
                <strong>{c.peer} 来电</strong>
                <button onClick={() => void c.accept()}>接听</button>
                <button onClick={() => c.end('已拒接')}>拒接</button>
              </section>
            )}
            {!!missing.length && (
              <div className="permission">
                <span>待授权 · {missing.join('、')}</span>
                <button className="quiet" onClick={grant}>
                  授权并立即关闭采集
                </button>
              </div>
            )}
            <div className="desk">
              <section className="card">
                <h2>拨打视频通话</h2>
                <form
                  onSubmit={(e) => {
                    e.preventDefault();
                    setNotice('');
                    c.dial(to.trim());
                  }}
                >
                  <label htmlFor="to">对方用户名</label>
                  <input
                    id="to"
                    value={to}
                    maxLength={64}
                    onChange={(e) => setTo(e.target.value)}
                    placeholder="输入对方的密钥"
                  />
                  <button
                    className="primary"
                    disabled={!to.trim() || c.phase !== 'idle'}
                  >
                    拨打
                  </button>
                </form>
                {['dialing', 'joining', 'connecting'].includes(c.phase) && (
                  <div role="status">
                    正在连接 {c.peer}…{' '}
                    <button className="quiet" onClick={() => c.end('已取消')}>
                      取消
                    </button>
                  </div>
                )}
                <label className="switch">
                  <span>
                    <strong>自动接听</strong>
                    <small>来电时自动开启摄像头和麦克风</small>
                  </span>
                  <input
                    type="checkbox"
                    role="switch"
                    checked={account.current.auto}
                    onChange={(e) => {
                      account.current.auto = e.target.checked;
                      persist();
                      paint((n) => n + 1);
                    }}
                  />
                </label>
              </section>
              <section className="card history">
                <h2>最近通话</h2>
                {!account.current.history.length ? (
                  <p className="empty">暂无通话记录</p>
                ) : (
                  <ul>
                    {account.current.history.map((e) => (
                      <li key={e.start}>
                        <div>
                          <strong>{e.peer}</strong>
                          <small>
                            {new Date(e.start).toLocaleString('zh-CN')}
                          </small>
                        </div>
                        <span>{duration(e.seconds)}</span>
                      </li>
                    ))}
                  </ul>
                )}
              </section>
            </div>
          </>
        )
      )}
      {(notice || c?.notice) && (
        <p className="message" role="status">
          {notice || c?.notice}
        </p>
      )}
    </main>
  );
}
