/**
 * /api/relay?u=<url>&r=<referer>&o=<origin>
 * Streams movie files and live HLS through your own domain with the headers the provider requires
 * (browsers cannot set Referer/Origin themselves). HLS playlists are rewritten so every segment and
 * key also flows through this relay. Range requests are passed through so seeking works.
 */
import type { IncomingMessage, ServerResponse } from 'node:http';
import { Readable } from 'node:stream';
import type { ReadableStream as WebReadableStream } from 'node:stream/web';

const UA =
  'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/124.0 Safari/537.36';
const PASS: readonly string[] = [
  'content-type',
  'content-length',
  'content-range',
  'accept-ranges',
  'etag',
  'last-modified',
];
const PRIVATE = /^(localhost|127\.|10\.|0\.|169\.254\.|192\.168\.|172\.(1[6-9]|2\d|3[01])\.|\[?::1|\[?f[cd])/i;

function selfUrl(req: IncomingMessage): string {
  const fwdHost = req.headers['x-forwarded-host'];
  const host = (Array.isArray(fwdHost) ? fwdHost[0] : fwdHost) || req.headers.host || 'localhost';
  const fwdProto = req.headers['x-forwarded-proto'];
  const proto =
    (Array.isArray(fwdProto) ? fwdProto[0] : fwdProto) ||
    (/^(localhost|127\.|192\.168\.|10\.)/.test(host) ? 'http' : 'https');
  return `${proto}://${host}/api/relay`;
}

function wrap(base: string, abs: string, r: string, o: string): string {
  const q = new URLSearchParams({ u: abs });
  if (r) q.set('r', r);
  if (o) q.set('o', o);
  return `${base}?${q.toString()}`;
}

function rewritePlaylist(text: string, baseUrl: string, relay: string, r: string, o: string): string {
  const abs = (u: string): string => {
    try {
      return new URL(u, baseUrl).href;
    } catch {
      return u;
    }
  };
  return text
    .split(/\r?\n/)
    .map((line) => {
      if (!line.trim()) return line;
      if (line.startsWith('#')) {
        return line.replace(/URI="([^"]+)"/g, (_match, u: string) => `URI="${wrap(relay, abs(u), r, o)}"`);
      }
      return wrap(relay, abs(line.trim()), r, o);
    })
    .join('\n');
}

export default async function handler(req: IncomingMessage, res: ServerResponse): Promise<void> {
  res.setHeader('Access-Control-Allow-Origin', '*');
  res.setHeader('Access-Control-Allow-Methods', 'GET, HEAD, OPTIONS');
  res.setHeader('Access-Control-Allow-Headers', 'Range, Content-Type, Accept');
  res.setHeader('Access-Control-Expose-Headers', 'Content-Length, Content-Range, Accept-Ranges, Content-Type');
  res.setHeader('Access-Control-Max-Age', '86400');

  if (req.method === 'OPTIONS') {
    res.statusCode = 204;
    res.end();
    return;
  }

  const q = new URL(req.url || '', 'http://x').searchParams;
  const target = q.get('u') || '';
  const r = q.get('r') || '';
  const o = q.get('o') || '';

  let t: URL;
  try {
    t = new URL(target);
  } catch {
    res.statusCode = 400;
    res.end('bad url');
    return;
  }
  if (!/^https?:$/.test(t.protocol) || PRIVATE.test(t.hostname)) {
    res.statusCode = 400;
    res.end('blocked');
    return;
  }

  const headers: Record<string, string> = {
    'User-Agent': UA,
    Accept: '*/*',
    'Accept-Encoding': 'identity',
  };
  if (r) headers.Referer = r;
  if (o) headers.Origin = o;
  if (typeof req.headers.range === 'string') headers.Range = req.headers.range;

  const ctl = new AbortController();
  const timeout = setTimeout(() => ctl.abort(new Error('Relay timeout')), 55_000);
  res.on('close', () => {
    if (!res.writableEnded) ctl.abort();
  });

  try {
    const up = await fetch(t.href, {
      method: req.method === 'HEAD' ? 'HEAD' : 'GET',
      headers,
      redirect: 'follow',
      signal: ctl.signal,
    });
    const type = up.headers.get('content-type') || '';
    const isPlaylist = /mpegurl/i.test(type) || /\.m3u8(\?|$)/i.test(t.pathname + t.search);
    const cacheable = /^(image\/|text\/vtt|application\/x-subrip|text\/plain)/i.test(type) && up.ok;
    res.setHeader('Cache-Control', cacheable ? 'public, max-age=86400, s-maxage=86400' : 'no-store');

    if (isPlaylist && up.ok) {
      const text = rewritePlaylist(await up.text(), up.url || t.href, selfUrl(req), r, o);
      res.statusCode = 200;
      res.setHeader('Content-Type', 'application/vnd.apple.mpegurl');
      res.end(text);
      return;
    }

    res.statusCode = up.status;
    const encoded = Boolean(up.headers.get('content-encoding'));
    for (const h of PASS) {
      if (encoded && h === 'content-length') continue;
      const v = up.headers.get(h);
      if (v) res.setHeader(h, v);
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
    res.end(JSON.stringify({ success: false, error: `Relay failed: ${message}` }));
  } finally {
    clearTimeout(timeout);
  }
}
