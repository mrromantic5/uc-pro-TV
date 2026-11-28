/**
 * Vercel serverless proxy: /api/* -> https://api.omegatech.app/api/*
 * Server-to-server request with clean headers (no Origin/Referer from your site),
 * so the upstream API sees a normal client, and the browser only talks to your own domain (no CORS).
 */
import type { IncomingMessage, ServerResponse } from 'node:http';
import { Readable } from 'node:stream';
import type { ReadableStream as WebReadableStream } from 'node:stream/web';

const UPSTREAM = 'https://api.omegatech.app';
const GROUPS: readonly string[] = ['movie', 'Sport', 'Novel'];
const PASS: readonly string[] = [
  'content-type',
  'content-length',
  'content-range',
  'accept-ranges',
  'content-disposition',
  'etag',
  'last-modified',
];

function resolveUpstreamPath(rawUrl: string): { g: string; p: string; url: string } | null {
  const q = new URL(rawUrl || '/', 'http://x');
  let g = q.searchParams.get('g') || '';
  let p = (q.searchParams.get('p') || '').replace(/^\/+/, '');
  q.searchParams.delete('g');
  q.searchParams.delete('p');

  // Support direct /api/<group>/<path> hits in addition to Vercel rewrite ?g=...&p=...
  if (!g || !p) {
    const direct = q.pathname.match(/^\/api\/(movie|Sport|Novel)\/(.+)$/);
    if (direct) {
      g = direct[1];
      p = direct[2].replace(/^\/+/, '');
    }
  }

  if (!GROUPS.includes(g) || !p || p.includes('..')) return null;
  const qs = q.searchParams.toString();
  return { g, p, url: `/api/${g}/${p}${qs ? `?${qs}` : ''}` };
}

async function fetchUpstreamWithRetry(
  target: string,
  init: RequestInit,
  canRetry: boolean
): Promise<Response> {
  let lastErr: unknown;
  const attempts = canRetry ? 2 : 1;
  for (let i = 0; i < attempts; i++) {
    try {
      const res = await fetch(target, init);
      if (canRetry && i === 0 && (res.status === 429 || res.status >= 502)) {
        await res.body?.cancel().catch(() => {});
        await new Promise((r) => setTimeout(r, 600));
        continue;
      }
      return res;
    } catch (err) {
      lastErr = err;
      if (!canRetry || i === attempts - 1 || init.signal?.aborted) throw err;
      await new Promise((r) => setTimeout(r, 600));
    }
  }
  throw lastErr;
}

export default async function handler(req: IncomingMessage, res: ServerResponse): Promise<void> {
  res.setHeader('Access-Control-Allow-Origin', '*');
  res.setHeader('Access-Control-Allow-Methods', 'GET, POST, HEAD, OPTIONS');
  res.setHeader('Access-Control-Allow-Headers', 'Range, Content-Type, Accept');
  res.setHeader('Access-Control-Expose-Headers', 'Content-Length, Content-Range, Accept-Ranges, Content-Type');
  res.setHeader('Access-Control-Max-Age', '86400');

  if (req.method === 'OPTIONS') {
    res.statusCode = 204;
    res.end();
    return;
  }

  const resolved = resolveUpstreamPath(req.url || '/');
  if (!resolved) {
    res.statusCode = 404;
    res.setHeader('Content-Type', 'application/json');
    res.end(JSON.stringify({ success: false, error: 'Invalid API route' }));
    return;
  }

  const { url } = resolved;
  const headers: Record<string, string> = {
    Accept: typeof req.headers.accept === 'string' ? req.headers.accept : 'application/json,*/*',
    'Accept-Encoding': 'identity',
    'Accept-Language': 'en-US,en;q=0.9',
    'User-Agent':
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/124.0 Safari/537.36',
  };
  if (typeof req.headers.range === 'string') headers.Range = req.headers.range;

  let body: Buffer | undefined;
  if (req.method === 'POST') {
    const chunks: Buffer[] = [];
    for await (const c of req) {
      chunks.push(Buffer.isBuffer(c) ? c : Buffer.from(c));
    }
    body = Buffer.concat(chunks);
    headers['Content-Type'] =
      typeof req.headers['content-type'] === 'string' ? req.headers['content-type'] : 'application/json';
  }

  const ctl = new AbortController();
  const timeout = setTimeout(() => ctl.abort(new Error('Upstream timeout')), 55_000);
  // IMPORTANT: Listen on `res.on('close')` guarded by `!res.writableEnded`, NOT `req.on('close')`,
  // because Node 18+ fires `req`'s 'close' as soon as a GET request body ends (before fetch completes).
  res.on('close', () => {
    if (!res.writableEnded) ctl.abort();
  });

  try {
    const method = req.method === 'POST' ? 'POST' : req.method === 'HEAD' ? 'HEAD' : 'GET';
    const isVideoStream = /action=video\b/.test(url);
    const up = await fetchUpstreamWithRetry(
      UPSTREAM + url,
      {
        method,
        body: body ? new Uint8Array(body) : undefined,
        headers,
        redirect: 'follow',
        signal: ctl.signal,
      },
      method === 'GET' && !isVideoStream
    );

    res.statusCode = up.status;
    const encoded = Boolean(up.headers.get('content-encoding'));
    for (const h of PASS) {
      if (encoded && h === 'content-length') continue;
      const v = up.headers.get(h);
      if (v) res.setHeader(h, v);
    }
    const isJson = (up.headers.get('content-type') || '').includes('json');
    const signed = /action=(stream|download|video)\b/.test(url);
    res.setHeader(
      'Cache-Control',
      isJson && !signed && up.ok ? 'public, s-maxage=120, stale-while-revalidate=900' : 'no-store'
    );

    if (!up.ok && !isJson) {
      const snippet = (await up.text().catch(() => ''))
        .replace(/<[^>]*>/g, ' ')
        .replace(/\s+/g, ' ')
        .trim()
        .slice(0, 140);
      res.statusCode = up.status === 404 ? 502 : up.status;
      res.setHeader('Content-Type', 'application/json');
      res.end(
        JSON.stringify({
          success: false,
          error: `Provider returned ${up.status} for ${url.split('?')[0]}${snippet ? ` — ${snippet}` : ''}`,
        })
      );
      return;
    }

    if (!up.body || req.method === 'HEAD') {
      res.end();
      return;
    }

    Readable.fromWeb(up.body as unknown as WebReadableStream)
      .on('error', () => {
        if (!res.writableEnded) res.end();
      })
      .pipe(res);
  } catch (e) {
    if (res.headersSent) {
      if (!res.writableEnded) res.end();
      return;
    }
    const message = e instanceof Error ? e.message : 'unknown';
    res.statusCode = 502;
    res.setHeader('Content-Type', 'application/json');
    res.end(JSON.stringify({ success: false, error: `Upstream request failed: ${message}` }));
  } finally {
    clearTimeout(timeout);
  }
}
