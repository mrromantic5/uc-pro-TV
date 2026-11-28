/* UCPRO TV service worker — makes repeat visits fast and keeps the shell usable on bad networks.
 * Never touches /api/* (signed stream links + live data) or video byte-range requests. */
const VERSION = 'v1';
const SHELL = `ucpro-shell-${VERSION}`;
const ASSETS = `ucpro-assets-${VERSION}`;
const IMAGES = `ucpro-img-${VERSION}`;
const MAX_IMAGES = 220;

self.addEventListener('install', (e) => {
  e.waitUntil(caches.open(SHELL).then((c) => c.add('/')).catch(() => {}).then(() => self.skipWaiting()));
});

self.addEventListener('activate', (e) => {
  e.waitUntil(
    caches
      .keys()
      .then((keys) => Promise.all(keys.filter((k) => ![SHELL, ASSETS, IMAGES].includes(k)).map((k) => caches.delete(k))))
      .then(() => self.clients.claim())
  );
});

async function trim(cacheName, max) {
  const c = await caches.open(cacheName);
  const keys = await c.keys();
  if (keys.length > max) await Promise.all(keys.slice(0, keys.length - max).map((k) => c.delete(k)));
}

const cacheable = (res) => res && (res.ok || res.type === 'opaque');

/* page loads: network first (fresh deploys win), but fall back to the cached shell after 4s or offline */
async function navigation(req) {
  const cache = await caches.open(SHELL);
  try {
    const res = await Promise.race([
      fetch(req),
      new Promise((_, rej) => setTimeout(() => rej(new Error('slow')), 4000)),
    ]);
    if (res.ok) cache.put('/', res.clone());
    return res;
  } catch {
    return (await cache.match('/')) || (await cache.match(req)) || Response.error();
  }
}

/* hashed build files + fonts: cache first, they never change under the same URL */
async function cacheFirst(req, name) {
  const cache = await caches.open(name);
  const hit = await cache.match(req);
  if (hit) return hit;
  const res = await fetch(req);
  if (cacheable(res)) cache.put(req, res.clone());
  return res;
}

/* poster / cover art: show the cached copy instantly, refresh it quietly */
async function staleWhileRevalidate(req) {
  const cache = await caches.open(IMAGES);
  const hit = await cache.match(req);
  const net = fetch(req)
    .then((res) => {
      if (cacheable(res)) {
        cache.put(req, res.clone());
        trim(IMAGES, MAX_IMAGES);
      }
      return res;
    })
    .catch(() => null);
  return hit || (await net) || Response.error();
}

self.addEventListener('fetch', (e) => {
  const req = e.request;
  if (req.method !== 'GET' || req.headers.has('range')) return;
  const url = new URL(req.url);

  if (url.origin === location.origin) {
    if (url.pathname.startsWith('/api/')) return; // data + signed links stay network-only
    if (req.mode === 'navigate') return e.respondWith(navigation(req));
    if (url.pathname.startsWith('/assets/')) return e.respondWith(cacheFirst(req, ASSETS));
    return;
  }
  if (url.hostname === 'fonts.googleapis.com' || url.hostname === 'fonts.gstatic.com') {
    return e.respondWith(cacheFirst(req, ASSETS));
  }
  if (req.destination === 'image') return e.respondWith(staleWhileRevalidate(req));
});
