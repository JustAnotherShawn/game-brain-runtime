// Local demonstration only. Serve the typed example files, never the enclosing project.
import { createServer } from 'node:http';
import { readFile } from 'node:fs/promises';
import { fileURLToPath } from 'node:url';

const routes = new Map([
  ['/', 'examples/race.html'],
  ...['examples/race.html', 'examples/race.mjs', 'index.mjs', 'src/brain.mjs', 'src/exp.mjs',
    'src/personality.mjs', 'src/roster.mjs', 'src/starter.mjs', 'src/sim.mjs', 'src/game.mjs',
    'starters/models/racing.json', 'starters/racing.json'].map(s => ['/'+s,s])
]);
const types = {html:'text/html',mjs:'text/javascript',json:'application/json'};
/** The files the demo serves, by request path (for tests: every module the page loads must be here). */
export const demoRoutes = routes;

export function startDemo(port = 0) {
  const server = createServer(async (req,res) => {
    res.setHeader('Cache-Control','no-store');
    res.setHeader('X-Content-Type-Options','nosniff');
    if (req.method !== 'GET' && req.method !== 'HEAD') { res.writeHead(405).end(); return; }
    const path = (req.url ?? '/').split('?')[0]; // a query string never changes which file is served
    if (path === '/') { res.writeHead(302,{Location:'/examples/race.html'}).end(); return; }
    const name = routes.get(path);
    if (!name) { res.writeHead(404).end('Unknown demo file'); return; }
    try {
      const bytes = await readFile(new URL(name,import.meta.url));
      res.writeHead(200,{'Content-Type':types[name.split('.').at(-1)]+'; charset=utf-8'});
      res.end(req.method === 'HEAD' ? undefined : bytes);
    } catch { res.writeHead(404).end('Required demo file unavailable'); }
  });
  server.listen(port,'127.0.0.1',()=>{
    console.log('Just Another Classifier · http://127.0.0.1:'+server.address().port+'/');
    console.log('Press Ctrl+C to stop.');
  });
  return server;
}
if (process.argv[1] === fileURLToPath(import.meta.url)) startDemo();
