// The demo server must serve every module the browser example loads: follow the imports from the page's script
// through the module graph and check each file has a route, exists, and comes back with the right type.
import assert from 'node:assert/strict';
import { readFileSync, existsSync } from 'node:fs';
import { fileURLToPath } from 'node:url';
import { dirname, join, posix } from 'node:path';
import { startDemo, demoRoutes } from '../serve.mjs';

const root = join(dirname(fileURLToPath(import.meta.url)), '..');
const served = new Set([...demoRoutes.values()]);
const seen = new Set();
const follow = file => {
  if (seen.has(file)) return;
  seen.add(file);
  assert.ok(served.has(file), 'the demo server has no route for ' + file);
  assert.ok(existsSync(join(root, file)), 'missing file ' + file);
  const text = readFileSync(join(root, file), 'utf8');
  const named = [...text.matchAll(/^\s*(?:import|export)\b[^;'"]*?\bfrom\s+['"]([^'"]+)['"]/gm), ...text.matchAll(/^\s*import\s+['"]([^'"]+)['"]/gm)];
  for (const m of named) {
    if (m[1].startsWith('node:')) continue; // only reached in Node.js, never requested by a browser
    assert.ok(m[1].startsWith('.'), file + ' imports ' + m[1]);
    follow(posix.normalize(posix.join(posix.dirname(file), m[1])));
  }
};
const page = readFileSync(join(root, 'examples/race.html'), 'utf8');
const scripts = [...page.matchAll(/<script[^>]*\bsrc=["']([^"']+)["']/g)].map(m => posix.normalize(posix.join('examples', m[1])));
assert.ok(scripts.length > 0, 'the example page loads a script');
scripts.forEach(follow);
for (const file of served) assert.ok(existsSync(join(root, file)), 'a route names a missing file: ' + file);

// and over HTTP, on loopback: every module answers 200 as JavaScript; a file outside the list answers 404
const server = startDemo(0);
await new Promise(resolve => server.listening ? resolve() : server.once('listening', resolve));
const base = 'http://127.0.0.1:' + server.address().port;
try {
  for (const file of seen) {
    const res = await fetch(base + '/' + file + '?v=1');
    assert.equal(res.status, 200, file);
    assert.match(res.headers.get('content-type') ?? '', /^text\/javascript/, file);
    assert.equal(await res.text(), readFileSync(join(root, file), 'utf8'), file);
  }
  assert.equal((await fetch(base + '/package.json')).status, 404);
  assert.equal((await fetch(base + '/tests/run.mjs')).status, 404);
} finally {
  server.close();
}
console.log('Demo server serves all ' + seen.size + ' modules the example loads, and nothing outside its list');
