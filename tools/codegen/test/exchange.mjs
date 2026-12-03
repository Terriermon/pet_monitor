import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import { readFileSync } from 'node:fs';
import { canUse, decodeProtocol, ProtocolError } from '../../../packages/typescript/monitor-protocol/src/index.ts';

const fixtures = JSON.parse(readFileSync('shared/fixtures/v1.json','utf8'));
const cases = fixtures.map(f => ({...f,wire:f.wire ?? JSON.stringify(f.value)}));
const base = {v:1,type:'ping',id:'m',ts:0,requestId:'r',payload:{nonce:'n'},pad:''};
const budget = 131072 - Buffer.byteLength(JSON.stringify(base));
base.pad = '猫'.repeat(Math.floor(budget/3)) + 'a'.repeat(budget%3);
const exact = JSON.stringify(base);
cases.push({name:'128 KiB UTF-8 boundary', schema:'Message',wire:exact,value:base});
cases.push({name:'128 KiB plus one byte', schema:'Message',wire:exact+' ',error:'MESSAGE_TOO_LARGE'});
cases.push({name:'typed message uses frame limit',schema:'PingMessage',wire:exact+' ',error:'MESSAGE_TOO_LARGE'});
for (const [type,payload] of [['rtc.offer',{sdp:'a'.repeat(65537)}],['rtc.candidate',{candidate:'a'.repeat(4097)}]]) {
  cases.push({name:type+' limit',schema:'Message',wire:JSON.stringify({...base,pad:'',type,sessionId:'s',generation:1,payload}),error:'INVALID_MESSAGE'});
}

function tsDecode(schema,wire) {
  try { return {wire:JSON.stringify(decodeProtocol(schema,wire))}; }
  catch (e) { if (e instanceof ProtocolError) return {error:e.code}; throw e; }
}
function dartDecode(batch) {
  return JSON.parse(execFileSync('dart',['run','tools/codegen/test/peer.dart'],{
    input:JSON.stringify(batch), encoding:'utf8', maxBuffer:8*1024*1024,
  }));
}
const ts = cases.map(c=>tsDecode(c.schema,c.wire));
const dart = dartDecode(cases.map(({schema,wire})=>({schema,wire})));
const outgoing = [];
for(const [i,c] of cases.entries()) {
  for(const result of [ts[i],dart[i]]) {
    if(c.error) assert.deepEqual(result,{error:c.error},c.name);
    else assert.deepEqual(JSON.parse(result.wire),c.value,c.name);
  }
  if(!c.error) {
    assert.deepEqual(JSON.parse(tsDecode(c.schema,dart[i].wire).wire),c.value,c.name);
    outgoing.push({schema:c.schema,wire:ts[i].wire,value:c.value,name:c.name});
  }
}
const received = dartDecode(outgoing);
outgoing.forEach((c,i)=>assert.deepEqual(JSON.parse(received[i].wire),c.value,c.name));
const cap = {video:true,audio:false,talk:true,capture:false,switchCamera:false};
assert.equal(canUse(cap,'viewer','video'),true);
assert.equal(canUse(cap,'viewer','talk'),false);
assert.equal(canUse(cap,'operator','talk'),true);
assert.equal(canUse(cap,'operator','events'),false);
console.log(cases.length+' protocol cases passed on both runtimes; '+outgoing.length+' successful bidirectional exchanges.');
