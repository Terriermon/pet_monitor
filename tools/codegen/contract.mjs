// Each field refers to a named schema. A trailing ? marks an optional field.
export const definitions = {};
const ref = name => ({ $ref: '#/definitions/' + name });
const string = (minLength, maxLength) => ({ type: 'string', minLength, maxLength });
const integer = (minimum, maximum) => ({ type: 'integer', minimum, maximum });
const choices = (...values) => ({ type: 'string', enum: values });
const list = (item, maxItems) => ({ type: 'array', items: ref(item), maxItems });
const union = (...names) => ({ oneOf: names.map(ref) });
function object(fields) {
  const properties = {};
  const required = [];
  for (const [key, type] of Object.entries(fields)) {
    const name = key.replace(/\?$/, '');
    properties[name] = ref(type);
    if (name === key) required.push(name);
  }
  return { type: 'object', properties, required };
}

export const errorStatuses = {
  INVALID_MESSAGE: 400, UNKNOWN_COMMAND: 400, AUTH_REQUIRED: 401, TOKEN_EXPIRED: 401,
  FORBIDDEN: 403, PAIRING_INVALID: 403, DEVICE_BUSY: 409, SESSION_CONFLICT: 409,
  SESSION_NOT_FOUND: 404, FILE_NOT_FOUND: 404, PROTOCOL_UNSUPPORTED: 426,
  RESET_REQUIRED: 409, CAMERA_UNAVAILABLE: 503, MEDIA_FAILED: 503,
  RATE_LIMITED: 429, STORAGE_FULL: 507, MESSAGE_TOO_LARGE: 413, RANGE_INVALID: 416,
};
Object.assign(definitions, {
  Version: { const: 1 }, Id: { ...string(1, 128), pattern: '^[A-Za-z0-9_-]+$' },
  Seq: { ...string(1, 20), pattern: '^(0|[1-9][0-9]*)$' },
  Timestamp: integer(0, Number.MAX_SAFE_INTEGER), Generation: integer(1, 2147483647),
  Flag: { type: 'boolean' }, Label: string(1, 256), Text: string(1, 1024),
  Credential: string(22, 2048), HttpsUrl: { ...string(9, 2048), pattern: '^https://[^/\\s?#]+' },
  Percent: integer(0, 100), Bytes: integer(0, Number.MAX_SAFE_INTEGER),
  Role: choices('viewer', 'operator'), Profile: choices('high', 'balanced', 'saver', 'emergency'),
  Facing: choices('front', 'back'), HostState: choices('stopped', 'starting', 'running', 'degraded', 'failed'),
  Network: choices('wifi', 'cellular', 'offline', 'other', 'unknown'),
  Thermal: choices('nominal', 'moderate', 'severe', 'critical', 'unknown'),
  MediaState: choices('idle','negotiating','connected','recovering','failed','closing'),
  Data: { type: 'object' }, Empty: object({}), NullValue: { type: 'null' },
  PairingQr: object({v:'Version',deviceId:'Id',name:'Label',baseUrl:'HttpsUrl',pairingToken:'Credential',expiresAt:'Timestamp','serverFingerprint?':'Text'}),
  Transport: choices('native','browser'),
  PairingRequest: object({pairingToken:'Credential',viewerId:'Id',name:'Label',transport:'Transport'}),
  NativeGrant: object({transport:'Native',role:'Role',credential:'Credential'}),
  BrowserGrant: object({transport:'Browser',role:'Role',csrfToken:'Credential'}),
  Native: {const:'native'}, Browser: {const:'browser'},
  PairingGrant: union('NativeGrant','BrowserGrant'),
  SessionRequest: union('NativeSessionRequest','BrowserSessionRequest'),
  NativeSessionRequest: object({transport:'Native',credential:'Credential'}),
  BrowserSessionRequest: object({transport:'Browser'}),
  SessionReply: union('NativeSession','BrowserSession'),
  NativeSession: object({transport:'Native',token:'Credential',expiresAt:'Timestamp'}),
  BrowserSession: object({transport:'Browser',expiresAt:'Timestamp',csrfToken:'Credential'}),
  Capabilities: object({video:'Flag',audio:'Flag',talk:'Flag',capture:'Flag',switchCamera:'Flag','events?':'Flag','recordings?':'Flag'}),
  Device: object({v:'Version',deviceId:'Id',name:'Label',runtimeId:'Id',serverEpoch:'Id',capabilities:'Capabilities'}),
  Reachability: choices('unknown','unavailable','reachable'),
  Signaling: choices('idle','connecting','authenticating','ready','reconnecting'),
  DeviceState: object({'reachability?':'Reachability','signaling?':'Signaling',updatedAt:'Timestamp',service:'HostState',media:'MediaState',network:'Network',thermal:'Thermal','charging?':'Flag','batteryPercent?':'Percent'}),
  Health: object({v:'Version',ok:'Flag'}),
  ErrorCode: choices(...Object.keys(errorStatuses)),
  ErrorBody: object({code:'ErrorCode',message:'Text',retryable:'Flag','retryAfterMs?':'Bytes'}),
  Event: object({id:'Id',seq:'Seq',type:'Label',occurredAt:'Timestamp',payload:'Data'}),
  Events: list('Event',200),
  Recording: object({id:'Id',startedAt:'Timestamp',endedAt:'Timestamp',sizeBytes:'Bytes','eventId?':'Id'}),
  Recordings: list('Recording',200),
  RecordingPage: object({recordings:'Recordings','nextCursor?':'Label'}),
  EventPage: object({serverEpoch:'Id',events:'Events',watermark:'Seq',hasMore:'Flag'}),
  Snapshot: object({serverEpoch:'Id',snapshotSeq:'Seq',events:'SnapshotEvents',recordings:'SnapshotRecordings'}),
  SnapshotEvents: list('Event',100000), SnapshotRecordings: list('Recording',100000),
  Sdp: string(1,65536), IceLine: string(1,4096), CandidateValue: union('IceLine','NullValue'),
  Mid: union('Label','NullValue'), MLine: integer(0,65535), LineIndex: union('MLine','NullValue'),
});

// Browser responses deliver session credentials exclusively via HttpOnly cookies.
for (const name of ['BrowserGrant', 'BrowserSession']) {
  definitions[name].not = { anyOf: [{ required: ['credential'] }, { required: ['token'] }] };
}

export const messages = [];
function message(type, direction, payload, { media = false, request = true, role = 'viewer', capability } = {}) {
  const name = type.split('.').map(s => s[0].toUpperCase()+s.slice(1)).join('') + 'Message';
  const tag = name+'Type';
  definitions[tag] = { const: type };
  let body = payload;
  if (typeof payload !== 'string') {
    body = name+'Payload';
    definitions[body] = object(payload);
  }
  const fields = { v:'Version', type:tag, id:'Id', ts:'Timestamp', payload:body };
  fields[request === true ? 'requestId' : 'requestId?'] = 'Id';
  if (media) Object.assign(fields,{sessionId:'Id',generation:'Generation'});
  definitions[name] = object(fields);
  messages.push({type,name,direction,role,capability,priority:type.startsWith('event.')?'P1':'P0'});
}
message('auth','receive',{'token?':'Credential'},{role:'public'});
message('auth.ok','send',{deviceId:'Id',runtimeId:'Id',serverEpoch:'Id',role:'Role',capabilities:'Capabilities'});
for (const type of ['ping','pong']) message(type,'both',{nonce:'Id'});
message('monitor.start','receive',{profile:'Profile',video:'Flag',audio:'Flag'});
message('monitor.started','send','Empty',{media:true});
message('monitor.stop','both',{reason:'Text'},{media:true});
message('monitor.stopped','send',{reason:'Text'},{media:true});
message('rtc.offer','send',{sdp:'Sdp'},{media:true});
message('rtc.answer','receive',{sdp:'Sdp'},{media:true});
message('rtc.candidate','both',{candidate:'CandidateValue','sdpMid?':'Mid','sdpMLineIndex?':'LineIndex'},{media:true,request:false});
message('rtc.restart','receive',{reason:'Text'},{media:true});
for (const [command,reply,fields,result,capability] of [
  ['camera.switch','camera.switched',{facing:'Facing'},{facing:'Facing'},'switchCamera'],
  ['camera.capture','camera.captured',{}, {snapshotId:'Id'},'capture'],
  ['audio.talk','audio.talked',{enabled:'Flag'},{enabled:'Flag'},'talk'],
]) {
  message(command,'receive',fields,{media:true,role:'operator',capability});
  message(reply,'send',result,{media:true,capability});
}
message('device.state','send','DeviceState',{request:false});
message('event.append','send',{event:'Event',serverEpoch:'Id'},{request:false});
message('event.sync','receive',{afterSeq:'Seq',serverEpoch:'Id'});
message('event.batch','send',{events:'Events',watermark:'Seq',serverEpoch:'Id'});
message('event.syncEnd','send',{watermark:'Seq',serverEpoch:'Id'});
message('event.ack','receive',{lastSeq:'Seq',serverEpoch:'Id'});
message('event.resetRequired','send',{reason:'Text',oldestSeq:'Seq',serverEpoch:'Id'});
message('error','send','ErrorBody',{request:false});
definitions.Message = union(...messages.map(m => m.name));
export const wireLimit = 128 * 1024;
