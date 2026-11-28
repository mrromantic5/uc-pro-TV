import { defineConfig, type Plugin, type Connect } from 'vite';
import type { IncomingMessage, ServerResponse } from 'node:http';
import pingHandler from './api/ping.ts';
import proxyHandler from './api/proxy.ts';
import relayHandler from './api/relay.ts';

function apiMiddleware(): Connect.NextHandleFunction {
  return (req: IncomingMessage, res: ServerResponse, next: Connect.NextFunction) => {
    const url = req.url || '';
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
    const match = url.match(/^\/api\/(movie|Sport|Novel)\/([^?]+)(?:\?(.*))?$/);
    if (match) {
      const [, g, p, qs] = match;
      req.url = `/api/proxy?g=${encodeURIComponent(g)}&p=${encodeURIComponent(p)}${qs ? `&${qs}` : ''}`;
      void proxyHandler(req, res);
      return;
    }
    next();
  };
}

function ucproApiPlugin(): Plugin {
  return {
    name: 'ucpro-api-proxy',
    configureServer(server) {
      server.middlewares.use(apiMiddleware());
    },
    configurePreviewServer(server) {
      server.middlewares.use(apiMiddleware());
    },
  };
}

export default defineConfig({
  plugins: [ucproApiPlugin()],
  server: {
    port: 5173,
    strictPort: false,
  },
  preview: {
    port: 5173,
  },
  build: {
    outDir: 'dist',
    sourcemap: false,
  },
});
