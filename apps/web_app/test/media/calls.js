import { screenshot, record } from '../../src/media/capture.ts';
import { Calls } from '../../src/calls.ts';
const until = async (fn) => {
  const start = Date.now();
  while (!fn()) {
    if (Date.now() - start > 8000) throw Error('等待超时 ' + fn.toString());
    await new Promise((r) => setTimeout(r, 30));
  }
};
const sessions = [],
  history = [];
let auto = false,
  requests = 0;
const devices = navigator.mediaDevices;
const acquire = devices.getUserMedia.bind(devices);
devices.getUserMedia = async (...args) => {
  requests++;
  return acquire(...args);
};
const login = (name) =>
  new Promise((resolve) => {
    const c = new Calls(
      name,
      () => {},
      () => resolve(c),
      () => auto,
      (e) => history.push(e),
      () => {},
    );
    sessions.push(c);
  });
let result;
try {
  const a = await login('测试甲'),
    b = await login('测试乙');
  a.dial('测试乙');
  await until(() => b.phase === 'ringing');
  if (requests) throw Error('接听前采集了媒体');
  b.end();
  await until(() => a.phase === 'idle');
  auto = true;
  a.dial('测试乙');
  await until(() => a.phase === 'active' && b.phase === 'active');
  if (
    requests !== 2 ||
    !b.remote?.getVideoTracks().length ||
    !a.remote?.getAudioTracks().length
  )
    throw Error('双向媒体缺失');
  const video = document.createElement('video');
  video.srcObject = a.remote;
  video.muted = true;
  await video.play();
  await until(() => video.videoWidth > 0);
  if (!(await screenshot(video)).size) throw Error('截图为空');
  const movie = await new Promise((resolve, reject) => {
    const recorder = record(a.remote, resolve, reject);
    setTimeout(() => recorder.stop(), 1100);
  });
  if (!movie.size) throw Error('录像为空');
  a.toggle('audio');
  await until(() => !b.remoteMic);
  b.requestFlip();
  await until(() => b.notice.includes('镜头'));
  const tracks = [...a.local.getTracks(), ...b.local.getTracks()];
  a.end();
  await until(() => b.phase === 'idle');
  if (history.length !== 2 || tracks.some((t) => t.readyState !== 'ended'))
    throw Error('挂断清理失败');
  const frame = document.createElement('iframe');
  frame.width = '375';
  frame.height = '812';
  frame.src = '/';
  document.body.append(frame);
  await until(() => frame.contentDocument?.getElementById('name'));
  const doc = frame.contentDocument;
  const mode = doc.querySelector('.login [role="switch"]');
  if (!mode.checked || doc.getElementById('service'))
    throw Error('服务端模式显示了地址框');
  mode.click();
  await until(() => doc.getElementById('service'));
  const address = doc.getElementById('service');
  Object.getOwnPropertyDescriptor(
    frame.contentWindow.HTMLInputElement.prototype,
    'value',
  ).set.call(address, import.meta.env.VITE_CALL_URL || location.origin);
  address.dispatchEvent(new Event('input', { bubbles: true }));
  const input = doc.getElementById('name');
  Object.getOwnPropertyDescriptor(
    frame.contentWindow.HTMLInputElement.prototype,
    'value',
  ).set.call(input, '网页测试');
  input.dispatchEvent(new Event('input', { bubbles: true }));
  doc.querySelector('form').requestSubmit();
  await until(() => doc.querySelector('.identity'));
  for (const [width, height] of [
    [375, 812],
    [812, 375],
    [1440, 900],
  ]) {
    frame.width = String(width);
    frame.height = String(height);
    await new Promise((r) => setTimeout(r, 40));
    if (doc.documentElement.scrollWidth > doc.documentElement.clientWidth)
      throw Error('页面溢出 ' + width);
  }
  const autoSwitch = doc.querySelector('.desk [role="switch"]');
  if (!autoSwitch.checked) throw Error('新账户未默认自动接听');
  autoSwitch.click();
  a.dial('网页测试');
  await until(() => doc.querySelector('.ring'));
  doc.querySelector('.ring button').click();
  await until(() => doc.querySelector('.stage video')?.videoWidth > 0);
  for (const [width, height] of [
    [375, 812],
    [812, 375],
  ]) {
    frame.width = String(width);
    frame.height = String(height);
    await new Promise((r) => setTimeout(r, 40));
    const buttons = [...doc.querySelectorAll('.stage aside button')].map((b) =>
      b.getBoundingClientRect(),
    );
    if (
      buttons.length !== 3 ||
      buttons.slice(1).some((b, i) => b.top - buttons[i].bottom < 12)
    )
      throw Error('左侧工具栏按钮间距不足');
    if (
      buttons[2].bottom >
      doc.querySelector('.stage footer').getBoundingClientRect().top
    )
      throw Error('左侧工具栏与底部操作重叠');
  }
  doc.querySelector('button[aria-label="翻转己方摄像头"]').click();
  doc.querySelector('.danger').click();
  await until(() => doc.querySelector('.history li'));
  doc.querySelector('header button').click();
  await until(() => doc.getElementById('name'));
  if (localStorage.getItem('pet-monitor.calls.v1'))
    throw Error('退出后仍有账户数据');
  result = {
    ok: true,
    details:
      '登录、拒接前零采集、自动接听、双向音视频、静音同步、远端翻转反馈、媒体保存、挂断、手动接听、首页响应式布局、退出清理',
  };
} catch (e) {
  result = {
    ok: false,
    details:
      String(e) + ' ' + sessions.map((s) => s.phase + '/' + s.notice).join(' '),
  };
} finally {
  sessions.forEach((s) => s.close());
  await fetch('/result', { method: 'POST', body: JSON.stringify(result) });
}
