import { messageSchemas, record, valid, wireLimit } from './generated.ts';
import type { Capabilities, ErrorCode, Role, SchemaTypes } from './generated.ts';
export type * from './generated.ts';

export class ProtocolError extends Error {
  readonly code: ErrorCode;
  constructor(code: ErrorCode) { super(code); this.code = code; }
}

export function decodeProtocol<K extends keyof SchemaTypes>(name: K, wire: string): SchemaTypes[K] {
  const envelope = name.endsWith('Message');
  if (envelope && new TextEncoder().encode(wire).length > wireLimit)
    throw new ProtocolError('MESSAGE_TOO_LARGE');
  let value: unknown;
  try { value = JSON.parse(wire); } catch { throw new ProtocolError('INVALID_MESSAGE'); }
  if (record(value) && (envelope || name === 'PairingQr' || name === 'Device' || name === 'Health')
      && typeof value.v === 'number' && Number.isInteger(value.v) && value.v !== 1)
    throw new ProtocolError('PROTOCOL_UNSUPPORTED');
  if (envelope && record(value) && value.v === 1 && typeof value.type === 'string' && !messageSchemas.has(value.type))
    throw new ProtocolError('UNKNOWN_COMMAND');
  if (!valid(name, value)) throw new ProtocolError('INVALID_MESSAGE');
  return value;
}

export type Feature = 'video' | 'audio' | 'talk' | 'capture' | 'switchCamera' | 'events' | 'recordings';

export function canUse(capabilities: Capabilities, role: Role, feature: Feature): boolean {
  const needsOperator = ['talk', 'capture', 'switchCamera'].includes(feature);
  return capabilities[feature] === true && (!needsOperator || role === 'operator');
}
