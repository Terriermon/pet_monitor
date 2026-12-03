import { WebSocketServer } from 'ws';
import { randomUUID } from 'node:crypto';

// Only online names, the active pair and initial SDP/ICE are kept in memory.
export function attachSignaling(server) {
  const sockets = new WebSocketServer({ noServer: true, maxPayload: 131072 });
  const online = new Map();
  server.on('upgrade', (req, socket, head) => {
    if (req.url === '/calls/ws')
      sockets.handleUpgrade(req, socket, head, (ws) =>
        sockets.emit('connection', ws),
      );
  });
  sockets.on('connection', (ws) => {
    let name;
    const send = (target, message) => {
      if (target?.readyState === 1) target.send(JSON.stringify(message));
    };
    function release() {
      const pair = ws.pair;
      if (!pair) return;
      delete ws.pair;
      delete pair.other.pair;
      send(pair.other, { type: 'released', id: pair.id });
    }
    ws.on('error', () => ws.terminate());
    ws.on('close', () => {
      release();
      if (name) online.delete(name);
    });
    ws.on('message', (bytes) => {
      let m;
      try {
        m = JSON.parse(bytes.toString());
      } catch {
        return ws.close(1003);
      }
      if (!m || typeof m.type !== 'string') return;
      if (!name) {
        if (
          m.type !== 'login' ||
          typeof m.name !== 'string' ||
          !m.name.trim() ||
          m.name !== m.name.trim() ||
          m.name.length > 64
        )
          return ws.close(1008);
        if (online.has(m.name))
          return send(ws, {
            type: 'error',
            message: '用户名已在线，请更换用户名或退出另一台设备',
          });
        name = m.name;
        online.set(name, ws);
        return send(ws, { type: 'online' });
      }
      if (m.type === 'dial') {
        const other = online.get(m.to);
        if (!other || other === ws || ws.pair || other.pair)
          return send(ws, {
            type: 'error',
            message: !other
              ? '对方未在线'
              : other === ws
                ? '请输入对方的用户名'
                : '线路忙，请稍后再拨',
          });
        const id = randomUUID();
        ws.pair = { id, other };
        other.pair = { id, other: ws };
        send(other, { type: 'pair', id, peer: name, caller: false });
        send(ws, { type: 'pair', id, peer: m.to, caller: true });
      } else if (ws.pair && ws.pair.id === m.id) {
        if (m.type === 'release') release();
        else if (['offer', 'answer', 'ice'].includes(m.type))
          send(ws.pair.other, { type: m.type, id: m.id, data: m.data });
      }
    });
  });
  server.once('close', () => sockets.close());
}
