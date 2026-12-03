import { access, cp, mkdir, rm } from 'node:fs/promises';

const source = new URL('../../apps/web_app/dist/', import.meta.url);
const target = new URL('../../apps/flutter_app/assets/web/', import.meta.url);
await access(new URL('index.html', source));
await rm(target, { recursive: true, force: true });
await mkdir(target, { recursive: true });
await cp(source, target, { recursive: true });
