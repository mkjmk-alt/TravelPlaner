// Standalone local training room. No Supabase keys or production endpoints.
import { build } from 'vite';
import react from '@vitejs/plugin-react';
import { createServer } from 'node:http';
import { actors, startDatabase } from './team-postgres.mjs';

const built = await build({
  configFile: false,
  logLevel: 'warn',
  plugins: [react()],
  define: { 'process.env.NODE_ENV': '"production"' },
  build: { write: false, lib: { entry: 'scripts/team-preview.jsx', formats: ['es'], fileName: 'demo' } },
});
const { output } = Array.isArray(built) ? built[0] : built;
const js = output.find((file) => file.type === 'chunk').code;
const css = output.find((file) => file.fileName.endsWith('.css')).source;
const port = Number(process.env.TEAM_PORT || 4186);
let host;
let origin;
const { call, stop } = await startDatabase();
const app = createServer(async (req, res) => {
  res.setHeader('Cache-Control', 'no-store');
  res.setHeader('Content-Security-Policy', "default-src 'self'; frame-ancestors 'none'");
  if (req.headers.host !== host) {
    res.writeHead(403).end();
    return;
  }
  if (
    req.url === '/rpc' &&
    req.method === 'POST' &&
    req.headers.origin === origin &&
    req.headers['content-type'] === 'application/json'
  ) {
    try {
      let body = '';
      req.setEncoding('utf8');
      for await (const part of req) {
        body += part;
        if (body.length > 50000) throw Error();
      }
      const { actor, action, input } = JSON.parse(body);
      const result = await call(actor, action, input);
      res.writeHead(200, { 'Content-Type': 'application/json' }).end(JSON.stringify(result));
    } catch {
      res.writeHead(400).end();
    }
  } else if (req.url === '/app.js') res.writeHead(200, { 'Content-Type': 'application/javascript' }).end(js);
  else if (req.url === '/app.css') res.writeHead(200, { 'Content-Type': 'text/css' }).end(css);
  else if (req.url === '/')
    res
      .writeHead(200, { 'Content-Type': 'text/html; charset=utf-8' })
      .end(
        '<!doctype html><html lang="ko"><meta name="viewport" content="width=device-width,initial-scale=1"><title>TripPlot 공동 여행 연습</title><link rel="stylesheet" href="/app.css"><div id="root" data-actors="' +
          actors.join(',') +
          '"></div><script type="module" src="/app.js"></script></html>',
      );
  else res.writeHead(404).end();
});
let stopping = false;
async function shutdown() {
  if (stopping) return;
  stopping = true;
  app.close();
  await stop();
}
process.once('SIGINT', shutdown);
process.once('SIGTERM', shutdown);
app.once('error', async (error) => {
  console.error(error.message);
  process.exitCode = 1;
  await shutdown();
});
app.listen(port, '127.0.0.1', () => {
  // Port zero gives browser tests an isolated port alongside an open practice room.
  host = '127.0.0.1:' + app.address().port;
  origin = 'http://' + host;
  console.log('TripPlot 공동 여행 연습', origin);
  process.send?.({ origin });
});
