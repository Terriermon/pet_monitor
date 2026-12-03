import { errorStatuses, messages, wireLimit } from './contract.mjs';

const ref = name => ({ $ref: './protocol.schema.json#/definitions/' + name });
const json = name => ({'application/json': {schema: ref(name)}});
const data = (name, description='成功') => ({description,content:json(name)});
const binary = (mime,description) => ({description,content:{[mime]:{schema:{type:'string',format:'binary'}}}});
const header = description => ({description,schema:{type:'string'}});
const param = (name, location, schema, required=false) => ({name,in:location,schema,required});
const limit = param('limit','query',{type:'integer',minimum:1,maximum:200,default:100});
const fileId = param('id','path',ref('Id'),true);
const credentials = [{bearerSession:[]},{sessionCookie:[]}];
const refresh = [{},{grantCookie:[],csrfHeader:[]}];
const paths = {};
function route(method, path, summary, success, {
  body, security=credentials, parameters=[], errors=[], priority='P0', role='viewer', capability,
}={}) {
  const responses = {...success};
  for (const status of new Set(errors)) {
    const codes = Object.keys(errorStatuses).filter(code=>errorStatuses[code]===status);
    responses[status] = data('ErrorBody',codes.join(' / '));
  }
  paths[path] = {[method]:{summary,security,parameters,responses,'x-role':role,'x-priority':priority,
    ...(capability && {'x-capability':capability}),
    ...(body && {requestBody:{required:true,content:json(body)}})}};
}
const readErrors=[401,403,429];
const authReply = (name,description) => ({
  ...data(name,description),headers:{'Set-Cookie':header('浏览器专用，Secure、HttpOnly、SameSite=Strict；原生仅返回 JSON 凭证。')},
});
route('get','/health','最小健康状态',{200:data('Health')},{security:[],role:'public'});
route('post','/pairings/consume','本地 Owner 确认后原子兑换一次性 token',{200:authReply('PairingGrant','浏览器设置 pm_grant；原生签发长期凭证。')},
  {body:'PairingRequest',security:[],role:'public',errors:[400,403,413,429]});
for (const path of ['/auth/session','/auth/refresh']) {
  route('post',path,'使用长期凭证签发短期会话',{200:authReply('SessionReply','浏览器设置 pm_session；原生返回 bearer token。')},
    {body:'SessionRequest',security:refresh,role:'credential-holder',errors:[400,401,403,413,429]});
}
route('get','/device','设备身份与能力',{200:data('Device')},{errors:readErrors});
route('get','/device/state','设备最近状态',{200:data('DeviceState')},{errors:readErrors});
route('get','/events','按 seq 升序；同轮分页使用首次返回的 watermark',{200:data('EventPage')},{
  priority:'P1',capability:'events',errors:[...readErrors,400,409],
  parameters:[param('afterSeq','query',ref('Seq'),true),param('serverEpoch','query',ref('Id'),true),param('watermark','query',ref('Seq')),limit]});
route('get','/events/snapshot','同一事务中的事件、录像索引与游标',{200:data('Snapshot')},{priority:'P1',capability:'events',errors:readErrors});
route('get','/recordings','录像索引分页',{200:data('RecordingPage')},{priority:'P1',capability:'recordings',errors:[...readErrors,400],parameters:[param('cursor','query',ref('Label')),limit]});
route('get','/recordings/{id}/content','按不透明文件 ID 下载 MP4',{
  200:{...binary('video/mp4','完整内容'),headers:{'Accept-Ranges':header('bytes')}},
  206:{...binary('video/mp4','单个字节范围'),headers:{'Content-Range':header('bytes start-end/length'),'Accept-Ranges':header('bytes')}},
},{priority:'P1',capability:'recordings',errors:[...readErrors,404,416],parameters:[fileId,param('Range','header',{type:'string'})]});
paths['/recordings/{id}/content'].get.responses[416].headers={'Content-Range':header('bytes */length')};
for (const [path,priority,capability] of [['/recordings/{id}/thumbnail','P1','recordings'],['/snapshots/{id}','P0','capture']]) {
  route('get',path,'按不透明 ID 读取 JPEG',{200:binary('image/jpeg','图像')},{priority,capability,errors:[...readErrors,404],parameters:[fileId]});
}
route('get','/ws','升级后 5 秒内完成鉴权，浏览器握手验证 Origin',{101:{description:'Switching Protocols；见 asyncapi.json'}},{security:[],role:'pre-auth',errors:[403,426,429]});
export const openapi = {openapi:'3.1.0',info:{title:'Pet Monitor HTTP',version:'1.0.0'},servers:[{url:'/api/v1'}],paths,
  components:{securitySchemes:{bearerSession:{type:'http',scheme:'bearer'},sessionCookie:{type:'apiKey',in:'cookie',name:'pm_session'},
    grantCookie:{type:'apiKey',in:'cookie',name:'pm_grant'},csrfHeader:{type:'apiKey',in:'header',name:'X-CSRF-Token'}}}};

const channelMessages = {};
const operations = {};
for (const {name,type,direction,priority,role,capability} of messages) {
  channelMessages[name] = {name:type,'x-priority':priority,'x-min-role':role,
    ...(capability && {'x-capability':capability}),
    payload:{schemaFormat:'application/schema+json;version=draft-07',schema:ref(name)}};
  for (const action of direction==='both'?['send','receive']:[direction]) {
    operations[action+name]={action,channel:{$ref:'#/channels/signaling'},
      messages:[{$ref:'#/channels/signaling/messages/'+name}]};
  }
}
export const asyncapi = {asyncapi:'3.0.0',info:{title:'Pet Monitor WebSocket (Android host)',version:'1.0.0'},
  defaultContentType:'application/json',channels:{signaling:{address:'/api/v1/ws','x-max-utf8-bytes':wireLimit,messages:channelMessages}},operations};
