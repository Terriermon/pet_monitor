export function defaultEndpoint(): string {
  return (
    import.meta.env.VITE_CALL_URL ||
    (location.protocol === 'https:' ? 'wss://' : 'ws://') +
      location.host +
      '/calls/ws'
  );
}

// Bare IPs use the fixed app port. Full URLs support TLS and custom deployments.
export function signalingAddress(input: string): string {
  const value = input.trim();
  if (!value || /\s/.test(value)) throw Error('请输入服务地址');
  const ipv4 = /^\d+\.\d+\.\d+\.\d+$/.test(value);
  const ipv6 =
    value.includes(':') &&
    /^[\da-f:\[\].]+$/i.test(value) &&
    value.split(':').length > 2;
  const host = ipv6 && !value.startsWith('[') ? '[' + value + ']' : value;
  const url = new URL(
    ipv4 || ipv6
      ? 'ws://' + host + ':10086'
      : value.includes('://')
        ? value
        : 'wss://' + value,
  );
  if (url.protocol === 'http:') url.protocol = 'ws:';
  if (url.protocol === 'https:') url.protocol = 'wss:';
  if (
    !['ws:', 'wss:'].includes(url.protocol) ||
    url.username ||
    url.password ||
    url.hash ||
    url.port === '0'
  )
    throw Error('请输入有效的服务地址');
  if (url.pathname === '/') url.pathname = '/calls/ws';
  return url.href;
}
