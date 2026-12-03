import { useEffect, useRef, useState } from 'react';
import { openProbe } from './probe-viewer';
import { download, record, screenshot } from './capture';

const networks: Record<string, string> = {
  wifi: 'Wi-Fi', cellular: '数据流量', ethernet: '以太网', offline: '离线', other: '其他网络',
};

function useLocalNetwork() {
  const [network, setNetwork] = useState('未知');
  useEffect(() => {
    const connection = (navigator as Navigator & {connection?: EventTarget & {type?: string}}).connection;
    const update = () => setNetwork(navigator.onLine ? networks[connection?.type ?? ''] ?? '未知' : '离线');
    update();
    connection?.addEventListener('change', update);
    window.addEventListener('online', update);
    window.addEventListener('offline', update);
    return () => {
      connection?.removeEventListener('change', update);
      window.removeEventListener('online', update);
      window.removeEventListener('offline', update);
    };
  }, []);
  return network;
}

export function ProbeView() {
  const [key, setKey] = useState('');
  const [status, setStatus] = useState('等待连接');
  const [busy, setBusy] = useState(false);
  const [live, setLive] = useState(false);
  const [diagnostics, setDiagnostics] = useState('');
  const [hostNetwork, setHostNetwork] = useState('');
  const network = useLocalNetwork();
  const player = useRef<HTMLVideoElement>(null);
  const connection = useRef<ReturnType<typeof openProbe>>(undefined);
  const [talkReady, setTalkReady] = useState(false);
  const [cameraReady, setCameraReady] = useState(false);
  const [talking, setTalking] = useState(false);
  const [changing, setChanging] = useState(false);
  const recorder = useRef<MediaRecorder>(undefined);
  const [recording, setRecording] = useState(false);
  const [notice, setNotice] = useState('');

  function stopRecording() {
    if (recorder.current?.state === 'recording') recorder.current.stop();
  }
  useEffect(() => () => { stopRecording(); connection.current?.close(); }, []);

  function connect() {
    if (!player.current || busy) return;
    setStatus('正在连接');
    setDiagnostics('');
    setNotice('');
    setBusy(true);
    try {
      connection.current = openProbe(key, player.current, s => {
        setStatus(s);
        if (s === '已收到视频帧') setLive(true);
        if (!player.current?.srcObject) {
          stopRecording();
          setBusy(false);
          setLive(false);
          setTalkReady(false);
          setTalking(false);
          setCameraReady(false);
          setHostNetwork('');
          setDiagnostics('');
        }
      }, () => setTalkReady(true), setDiagnostics, setCameraReady,
      type => setHostNetwork(networks[type] ?? '未知'));
    } catch {
      setBusy(false);
      setStatus('无法连接，请检查浏览器及监听服务');
    }
  }

  function toggleRecording() {
    if (recording) { stopRecording(); return; }
    const stream = player.current?.srcObject;
    if (!(stream instanceof MediaStream)) return;
    try {
      recorder.current = record(stream, blob => {
        download(blob, blob.type.includes('mp4') ? 'mp4' : 'webm');
        setRecording(false);
        setNotice('录像已生成');
      }, () => { setRecording(false); setNotice('录像失败'); });
      setRecording(true);
      setNotice('');
    } catch { setNotice('当前浏览器无法录制视频'); }
  }

  return <main>
    <header><span className="brand-mark" aria-hidden="true">◉</span> Pet Monitor</header>
    <h1>实时监控</h1>
    <div className="dashboard">
      <section className="monitor">
        <div className="section-heading"><h2>远端画面</h2><span className={live ? 'live status' : 'status'} role="status">{status}</span></div>
        <div className="screen">
          <video ref={player} controls={busy} autoPlay playsInline muted aria-label="远端实时视频" />
          {!busy && <div className="empty">连接监控设备后显示画面</div>}
        </div>
        <div className="actions">
          <button disabled={!live} onClick={async () => {
            if (!player.current) return;
            try { download(await screenshot(player.current), 'png'); setNotice('截图已生成'); }
            catch { setNotice('截图失败'); }
          }}>截图</button>
          <button disabled={!live && !recording} onClick={toggleRecording}>{recording ? '停止并保存录像' : '开始录像'}</button>
          <button disabled={!talkReady || changing} onClick={async () => {
            const active = connection.current;
            setChanging(true);
            try {
              await active?.setTalk(!talking);
              if (active === connection.current && player.current?.srcObject) setTalking(!talking);
            } catch { setNotice('请检查麦克风权限或设备'); }
            finally { setChanging(false); }
          }}>{talking ? '关闭对讲' : '开启对讲'}</button>
        </div>
        {notice && <p role="status">{notice}</p>}
        {diagnostics && <small>{diagnostics}</small>}
      </section>
      <aside>
        <section><h2>连接设备</h2><form onSubmit={e => {e.preventDefault(); connect();}}>
          <label htmlFor="key">查看密钥</label>
          <input id="key" type="text" autoComplete="off" autoCapitalize="none" spellCheck={false} value={key} disabled={busy} onChange={e => setKey(e.target.value)} />
          {busy ? <button type="button" onClick={() => connection.current?.close()}>断开连接</button>
            : <button className="primary" disabled={!key.trim()}>连接设备</button>}
        </form></section>
        <section><h2>摄像头</h2><div className="actions"><button disabled={!cameraReady} onClick={() => connection.current?.selectCamera('front')}>前置镜头</button><button disabled={!cameraReady} onClick={() => connection.current?.selectCamera('back')}>后置镜头</button></div></section>
        <section><h2>网络状态</h2><dl><div><dt>查看端</dt><dd>{network}</dd></div><div><dt>监控端</dt><dd>{hostNetwork || (busy ? '等待设备上报' : '未连接')}</dd></div></dl></section>
      </aside>
    </div>
  </main>;
}
