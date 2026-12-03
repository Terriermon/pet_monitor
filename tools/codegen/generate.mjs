import { readFileSync, writeFileSync } from 'node:fs';
import { execFileSync } from 'node:child_process';
import { definitions } from './contract.mjs';
import { asyncapi, openapi } from './api.mjs';
import { typescript, dart } from './dto.mjs';

const root = new URL('../../', import.meta.url);
const check = process.argv.includes('--check');
function output(path, content) {
  const file = new URL(path,root);
  if (!check) writeFileSync(file,content);
  else if (readFileSync(file,'utf8') !== content) throw Error('生成文件已过期：'+path);
}
for(const [file,data] of Object.entries({
  'protocol.schema':{ $schema:'http://json-schema.org/draft-07/schema#',title:'Pet Monitor protocol v1',definitions },
  openapi, asyncapi,
})) output('shared/schemas/'+file+'.json', JSON.stringify(data,null,2)+'\n');
output('packages/typescript/monitor-protocol/src/generated.ts',typescript());
output('packages/dart/monitor_protocol/lib/generated.dart',execFileSync('dart',['format','--language-version=3.12','--output=show','--summary=none'],{input:dart(),encoding:'utf8'}));
