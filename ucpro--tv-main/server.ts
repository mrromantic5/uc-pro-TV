/**
 * UCPRO TV production/standalone TypeScript server (Node 18+):
 * Serves built static files from dist/ and handles /api/ping, /api/relay, /api/proxy,
 * and /api/{movie,Sport,Novel}/* -> https://api.omegatech.app/api/*.
 *
 * Usage: npx tsx server.ts [port]   (or npm start)
 */
import http, { type IncomingMessage, type ServerResponse } from 'node:http';
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import pingHandler from './api/ping.ts';
import proxyHandler from './api/proxy.ts';
import relayHandler from './api/relay.ts';

const __filename = fileURLToPath(import.meta.url);
const __dirname = path.dirname(__filename);

const PORT = Number(process.argv[2]) || Number(process.env.PORT) || 5173;
const DIST = path.join(__dirname, 'dist');
const ROOT = fs.existsSync(path.join(DIST, 'index.html')) ? DIST : __dirname;

const MIME: Record<string, string> = {
  '.html': 'text/html; charset=utf-8',
  '.js': 'text/javascript; charset=utf-8',
  '.mjs': 'text/javascript; charset=utf-8',
  '.css': 'text/css; charset=utf-8',
  '.svg': 'image/svg+xml',
  '.json': 'application/json',
  '.png': 'image/png',
  '.jpg': 'image/jpeg',
  '.webp': 'image/webp',
  '.ico': 'image/x-icon',
};

http
  .createServer((req: IncomingMessage, res: ServerResponse) => {
    const url = req.url || '/';

    if (url === '/api/ping' || url.startsWith('/api/ping?')) {
      pingHandler(req, res);
      return;
    }
    if (url === '/api/relay' || url.startsWith('/api/relay?')) {
      void relayHandler(req, res);
      return;
    }
    if (url === '/api/proxy' || url.startsWith('/api/proxy?')) {
      void proxyHandler(req, res);
      return;
    }
    const apiMatch = url.match(/^\/api\/(movie|Sport|Novel)\/([^?]+)(?:\?(.*))?$/);
    if (apiMatch) {
      const [, g, p, qs] = apiMatch;
      req.url = `/api/proxy?g=${encodeURIComponent(g)}&p=${encodeURIComponent(p)}${qs ? `&${qs}` : ''}`;
      void proxyHandler(req, res);
      return;
    }

    let p = decodeURIComponent(url.split('?')[0]);
    if (p === '/') p = '/index.html';
    const file = path.join(ROOT, path.normalize(p));
    if (!file.startsWith(ROOT)) {
      res.writeHead(403);
      res.end();
      return;
    }
    fs.readFile(file, (err, buf) => {
      if (err) {
        res.writeHead(404);
        res.end('Not found');
        return;
      }
      res.writeHead(200, {
        'Content-Type': MIME[path.extname(file)] || 'application/octet-stream',
        'Cache-Control': 'no-cache',
      });
      res.end(buf);
    });
  })
  .listen(PORT, () => {
    console.log(`UCPRO TV running at http://localhost:${PORT}/  (serving ${ROOT})`);
  });
