// Local upstream for the temporary Tailscale Serve experiment. Forward synthetic probes only.
import http from 'node:http';
import https from 'node:https';
import { readFileSync } from 'node:fs';
import net from 'node:net';
import { once } from 'node:events';

const target = process.argv[2];
const octets = target?.split('.').map(Number);
if (!net.isIPv4(target ?? '') || octets[0] !== 100 || octets[1] < 64 || octets[1] > 127)
  throw Error('Usage: node tools/probe/https-upstream.mjs <Android Tailnet IPv4>');
// A supplied certificate lets an operator exercise TLS without changing
// system trust or the Tailnet's Serve configuration.
const [, , , certPath, keyPath] = process.argv;
if (Boolean(certPath) !== Boolean(keyPath) || process.argv.length > 5)
  throw Error('Provide both certificate and key PEM paths, or neither');
const server = certPath
  ? https.createServer({cert: readFileSync(certPath), key: readFileSync(keyPath)})
  : http.createServer();
server.on('request', async (req,res) => {
  if (req.method !== 'GET' || req.url !== '/api/v1/health') { res.writeHead(404).end(); return; }
  try {
    const response = await fetch('http://'+target+':8080/api/v1/health',{signal:AbortSignal.timeout(5000),redirect:'error'});
    const data = await response.json();
    if (!response.ok || data.v !== 1 || data.ok !== true) throw Error();
    res.writeHead(200,{'content-type':'application/json','cache-control':'no-store'}).end('{"v":1,"ok":true}');
  } catch { res.writeHead(502).end(); }
});
server.on('upgrade',(req,client,head) => {
  if (req.method !== 'GET' || req.url !== '/probe/ws' || req.headers.upgrade?.toLowerCase() !== 'websocket') {
    client.destroy(); return;
  }
  const key = req.headers['sec-websocket-key'];
  if (typeof key !== 'string' || !/^[A-Za-z0-9+/]{22}==$/.test(key)) { client.destroy(); return; }
  const android = net.connect(8080,target,() => {
    android.write('GET /probe/ws HTTP/1.1\r\nHost: '+target+':8080\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Version: 13\r\nSec-WebSocket-Key: '+key+'\r\n\r\n');
    if(head.length) android.write(head);
    client.pipe(android).pipe(client);
  });
  const close = () => {client.destroy(); android.destroy();};
  android.setTimeout(6000,close);
  for (const s of [client,android]) { s.on('error',close); s.on('close',close); }
});
server.listen(0,'127.0.0.1');
await once(server,'listening');
console.log(server.address().port);
