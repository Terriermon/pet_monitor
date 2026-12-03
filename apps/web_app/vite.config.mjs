import { attachSignaling } from './signaling.mjs';
const attach = (server) => {
  if (server.httpServer) attachSignaling(server.httpServer);
};
const signalingPort = 10086;
export default {
  server: { port: signalingPort, strictPort: true },
  preview: { port: signalingPort, strictPort: true },
  plugins: [
    {
      name: 'call-signaling',
      configureServer: attach,
      configurePreviewServer: attach,
    },
  ],
};
