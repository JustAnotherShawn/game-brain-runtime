// node perf/javascript/run-chrome.mjs <label>
// Serves perf.html and the runtime on 127.0.0.1 (cross-origin isolated, so the page gets the finer clock), runs the
// page in headless Chrome on a fresh temporary profile, and writes results/<label>.json. CHROME names the browser
// executable (default: the usual Windows install path). PERF_HARDWARE and PERF_CPU_LOAD fill those fields.
import { createServer } from 'node:http';
import { readFile, writeFile, mkdir, mkdtemp, rm } from 'node:fs/promises';
import { existsSync, readFileSync } from 'node:fs';
import { spawn } from 'node:child_process';
import { tmpdir, cpus, totalmem, version, release } from 'node:os';
import { join, resolve, sep, extname } from 'node:path';
import { fileURLToPath } from 'node:url';

const label = process.argv[2] ?? 'chrome-run';
const repo = resolve(fileURLToPath(new URL('../..', import.meta.url)));
const allowed = [join(repo, 'javascript') + sep, join(repo, 'perf', 'javascript') + sep];
const chromePath = process.env.CHROME ?? 'C:/Program Files/Google/Chrome/Application/chrome.exe';
const types = { '.html': 'text/html', '.mjs': 'text/javascript', '.json': 'application/json' };

let finish;
const result = new Promise(r => (finish = r));
const server = createServer(async (req, res) => {
  const headers = { 'Cross-Origin-Opener-Policy': 'same-origin', 'Cross-Origin-Embedder-Policy': 'require-corp', 'Cache-Control': 'no-store' };
  const url = new URL(req.url, 'http://127.0.0.1');
  if (req.method === 'POST' && url.pathname === '/result') {
    const chunks = [];
    for await (const c of req) chunks.push(c);
    res.writeHead(204, headers).end();
    finish(Buffer.concat(chunks).toString('utf8'));
    return;
  }
  const file = resolve(repo, '.' + decodeURIComponent(url.pathname));
  if (!allowed.some(a => file.startsWith(a)) || !types[extname(file)]) { res.writeHead(404, headers).end(); return; }
  try { res.writeHead(200, { ...headers, 'Content-Type': types[extname(file)] + '; charset=utf-8' }).end(await readFile(file)); }
  catch { res.writeHead(404, headers).end(); }
});
await new Promise(r => server.listen(0, '127.0.0.1', r));
const port = server.address().port;

const profile = await mkdtemp(join(tmpdir(), 'jac-perf-chrome-'));
const chrome = spawn(chromePath, ['--headless=new', '--remote-debugging-port=0', '--user-data-dir=' + profile, '--no-first-run',
  '--no-default-browser-check', '--disable-background-networking', '--disable-component-update', '--disable-sync',
  '--disable-background-timer-throttling', '--disable-renderer-backgrounding', '--disable-backgrounding-occluded-windows',
  '--js-flags=--expose-gc', '--enable-precise-memory-info',
  `http://127.0.0.1:${port}/perf/javascript/perf.html?label=${encodeURIComponent(label)}`], { stdio: 'ignore', windowsHide: true });
const portFile = join(profile, 'DevToolsActivePort');
for (let i = 0; i < 200 && !existsSync(portFile); i++) await new Promise(r => setTimeout(r, 100));
const devtools = existsSync(portFile) ? readFileSync(portFile, 'utf8').split('\n')[0] : null;
const browser = devtools ? (await (await fetch(`http://127.0.0.1:${devtools}/json/version`)).json()).Browser : 'unknown';

const timeout = setTimeout(() => finish(null), 20 * 60 * 1000);
const text = await result;
clearTimeout(timeout);
chrome.kill();
server.closeAllConnections?.();
server.close();
await new Promise(r => setTimeout(r, 1000));
await rm(profile, { recursive: true, force: true }).catch(() => {});
if (!text) { console.error('no result from the page within 20 minutes'); process.exit(1); }
const out = JSON.parse(text);
const cpu = cpus();
out.engine_version = `${browser} (${out.engine_version})`;
out.build = 'Chrome release build, headless (--headless=new), page served from 127.0.0.1 with COOP and COEP headers (cross-origin isolated); flags --js-flags=--expose-gc and --enable-precise-memory-info for the memory counter only';
out.hardware = process.env.PERF_HARDWARE ?? `${cpu[0]?.model}, ${cpu.length} logical processors, ${Math.round(totalmem() / 2 ** 30)} GB RAM, ${version()} ${release()}`;
out.cpu_load_before_percent = process.env.PERF_CPU_LOAD ? Number(process.env.PERF_CPU_LOAD) : null;
await mkdir(new URL('results/', import.meta.url), { recursive: true });
await writeFile(new URL(`results/${label}.json`, import.meta.url), JSON.stringify(out, null, 1) + '\n');
console.log(JSON.stringify(out, null, 1));
