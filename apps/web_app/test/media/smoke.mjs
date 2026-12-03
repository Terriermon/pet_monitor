import { createServer } from 'vite';
import { WebSocketServer } from 'ws';
import { attachSignaling } from '../../signaling.mjs';
const calls = process.argv.includes('--calls');
import { once } from 'node:events';
import { spawn } from 'node:child_process';
import { mkdtemp, rm } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { fileURLToPath } from 'node:url';
import assert from 'node:assert/strict';

const root = fileURLToPath(new URL('../../', import.meta.url));
const chrome =
  process.env.CHROME_BIN ||
  (process.platform === 'darwin'
    ? '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome'
    : 'google-chrome');
const profile = await mkdtemp(join(tmpdir(), 'pet-monitor-smoke-'));
let vite, relay, browser, timeout;
try {
  const result = Promise.withResolvers();
  vite = await createServer({
    root,
    configFile: false,
    logLevel: 'error',
    server: { host: '127.0.0.1', port: 0, hmr: false },
    plugins: [
      {
        name: 'test-page',
        configureServer(server) {
          if (calls) attachSignaling(server.httpServer);
          server.middlewares.use('/result', async (req, res) => {
            let body = '';
            for await (const chunk of req) body += chunk;
            res.end('ok');
            result.resolve(JSON.parse(body));
          });
          server.middlewares.use('/smoke', (_, res) => {
            res.setHeader('Content-Type', 'text/html');
            res.end(
              '<body><script type="module" src="/test/media/' +
                (calls ? 'calls' : 'browser') +
                '.js"></script></body>',
            );
          });
        },
      },
    ],
  });
  await vite.listen();
  const pageOrigin = 'http://127.0.0.1:' + vite.httpServer.address().port;
  if (!calls) {
    relay = new WebSocketServer({
      host: '127.0.0.1',
      port: 8081,
      maxPayload: 131072,
    });
    await once(relay, 'listening');
    const peers = new Map();
    relay.on('connection', (ws, req) => {
      const role = req.url;
      if (
        req.headers.origin !== pageOrigin ||
        !['/test-host', '/api/v1/ws'].includes(role) ||
        peers.has(role)
      ) {
        ws.close();
        return;
      }
      peers.set(role, ws);
      ws.on('message', (bytes) =>
        peers
          .get(role === '/test-host' ? '/api/v1/ws' : '/test-host')
          ?.send(bytes.toString()),
      );
      ws.on('close', () => peers.delete(role));
    });
  }
  browser = spawn(
    chrome,
    [
      '--headless',
      '--disable-gpu',
      '--no-first-run',
      '--disable-background-timer-throttling',
      '--use-fake-device-for-media-stream',
      '--use-fake-ui-for-media-stream',
      '--autoplay-policy=no-user-gesture-required',
      '--user-data-dir=' + profile,
      pageOrigin + '/smoke',
    ],
    { stdio: 'ignore' },
  );
  browser.on('error', result.reject);
  timeout = setTimeout(
    () => result.reject(Error('Browser media test timed out')),
    35000,
  );
  const { ok, details } = await result.promise;
  assert.ok(ok, details);
  console.log('Chrome WebRTC smoke passed: ' + details);
} finally {
  clearTimeout(timeout);
  if (
    browser?.pid &&
    browser.exitCode === null &&
    browser.signalCode === null
  ) {
    const exited = once(browser, 'exit');
    browser.kill();
    await exited;
  }
  for (const ws of relay?.clients ?? []) ws.terminate();
  relay?.close();
  await vite?.close();
  await rm(profile, { recursive: true, force: true, maxRetries: 3 });
}
