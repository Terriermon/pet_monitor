// Run from a viewer on the test Tailnet, using the Android IP or MagicDNS name.
import { createSocket } from 'node:dgram';
import { lookup } from 'node:dns/promises';
import { once } from 'node:events';
import assert from 'node:assert/strict';

const target = process.argv[2];
if (!target) throw Error('Expected an Android Tailnet host or an HTTPS proxy origin');
const secure = target.startsWith('https://');
let address, httpOrigin, wsOrigin;
if (secure) {
  const url = new URL(target);
  if (url.href !== url.origin + '/') throw Error('Expected a bare HTTPS origin');
  httpOrigin = url.origin;
  wsOrigin = 'wss://' + url.host;
} else {
  const result = await lookup(target, { family: 4 });
  address = result.address;
  const [a, b] = address.split('.').map(Number);
  if (a !== 100 || b < 64 || b > 127) throw Error('Expected a Tailnet IPv4 address');
  httpOrigin = 'http://' + target + ':8080';
  wsOrigin = 'ws://' + target + ':8080';
}
const challenge = 'pet-monitor-probe';
async function check(name, run) {
  try {
    await run();
    console.log(name + ' OK');
  } catch {
    console.error(name + ' FAILED');
    process.exitCode = 1;
  }
}
await check(secure ? 'HTTPS' : 'HTTP', async () => {
  const res = await fetch(httpOrigin + '/api/v1/health', {
    signal: AbortSignal.timeout(6000),
    redirect: 'error',
  });
  assert.equal(res.status, 200);
  assert.deepEqual(await res.json(), { v: 1, ok: true });
});
await check(secure ? 'WSS' : 'WebSocket', async () => {
  const ws = new WebSocket(wsOrigin + '/probe/ws');
  const controller = new AbortController();
  const { signal } = controller;
  // A failed WebSocket handshake may leave no active Node handles.
  const deadline = setTimeout(() => controller.abort(), 6000);
  const abort = () => controller.abort();
  ws.addEventListener('error', abort);
  ws.addEventListener('close', abort);
  try {
    await once(ws, 'open', { signal });
    const reply = once(ws, 'message', { signal });
    ws.send(challenge);
    assert.equal((await reply)[0].data, challenge);
  } finally {
    clearTimeout(deadline);
    ws.removeEventListener('error', abort);
    ws.removeEventListener('close', abort);
    ws.close();
  }
});
if (!secure) await check('UDP', async () => {
  const udp = createSocket('udp4');
  try {
    udp.connect(8080, address);
    await once(udp, 'connect');
    const reply = once(udp, 'message', { signal: AbortSignal.timeout(6000) });
    udp.send(challenge);
    assert.equal((await reply)[0].toString(), challenge);
  } finally {
    udp.close();
  }
});
