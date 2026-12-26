import { existsSync } from 'node:fs';
import { fileURLToPath } from 'node:url';
import { resolve, join } from 'node:path';
import { spawnSync } from 'node:child_process';
const here = fileURLToPath(new URL('.', import.meta.url));
const fixtures = process.argv[2] || process.env.JAC_FIXTURES_DIR ||
  (existsSync(join(here,'../../tests/fixtures/parity.json')) ?
    join(here,'../../tests/fixtures') : join(here,'fixtures'));
const folder = resolve(fixtures);
for (const name of ['parity','profiles','rosters','starters','sims']) {
  if (!existsSync(join(folder, name+'.json'))) throw new Error('Missing required fixture '+name+'.json');
}
console.log('Using fixtures from',folder);
for (const suite of ['brain','roster','starter','sim','tick-loop','package','adapter','serve']) {
  const p = spawnSync(process.execPath,[join(here,suite+'.mjs')],{
    env:{...process.env,JAC_FIXTURES_DIR:folder},stdio:'inherit',windowsHide:true,timeout:120000
  });
  if (p.error || p.status!==0) {
    console.error('Failed',suite,p.error?.message??p.status);
    process.exit(p.status||1);
  }
}
console.log('PASS · five fixture families, per-agent tick loop, packages, adapter and demo server');
