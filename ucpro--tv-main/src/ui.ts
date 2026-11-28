/** UI toolkit: typed DOM builder, icons, badges, images, skeletons, carousels, lazy sections. */
import { myList, watch, onChange, type SaveableItem } from './store';
import { prefetchTitle, getTitleDetail, relayUrl } from './api';
import { isLite } from './net';
import type { DomChild, DomProps, IconName, PaginatedResult, StyleMap, TitleSubject } from './types';

/* ---------------------------------------------------------------- DOM */

/**
 * h('div', { class: 'x', onClick: fn, dataset: { a: 1 } }, 'text', childNode)
 * Text is ALWAYS inserted as a Text node (API data is untrusted).
 */
export function h<K extends keyof HTMLElementTagNameMap>(
  tag: K,
  props?: DomProps | null,
  ...kids: DomChild[]
): HTMLElementTagNameMap[K] {
  const el = document.createElement(tag);
  if (props) {
    for (const [k, v] of Object.entries(props)) {
      if (v === undefined || v === null || v === false) continue;
      if (k === 'class') {
        el.className = String(v);
      } else if (k === 'dataset' && typeof v === 'object') {
        for (const [dk, dv] of Object.entries(v as Record<string, string | number | undefined>)) {
          if (dv !== undefined) el.dataset[dk] = String(dv);
        }
      } else if (k === 'style' && typeof v === 'object') {
        for (const [sk, sv] of Object.entries(v as StyleMap)) {
          if (sv === undefined) continue;
          if (sk.includes('-')) el.style.setProperty(sk, String(sv));
          else (el.style as unknown as Record<string, string>)[sk] = String(sv);
        }
      } else if (k.startsWith('on') && typeof v === 'function') {
        el.addEventListener(k.slice(2).toLowerCase(), v as EventListener);
      } else if (v === true) {
        el.setAttribute(k, '');
      } else {
        el.setAttribute(k, String(v));
      }
    }
  }
  append(el, kids);
  return el;
}

export function append<T extends ParentNode>(el: T, kids: DomChild[]): T {
  const flat = (items: DomChild[]): void => {
    for (const k of items) {
      if (k === null || k === undefined || k === false || k === true) continue;
      if (Array.isArray(k)) flat(k);
      else el.append(k instanceof Node ? k : document.createTextNode(String(k)));
    }
  };
  flat(kids);
  return el;
}

export function clear<T extends Element>(el: T): T {
  el.replaceChildren();
  return el;
}

export function $<T extends Element = HTMLElement>(sel: string, root: ParentNode = document): T | null {
  return root.querySelector<T>(sel);
}

/* -------------------------------------------------------------- icons */

const P: Record<IconName, string> = {
  play: '<path d="M7 4.5v15l13-7.5z"/>',
  pause: '<path d="M6 4h4v16H6zM14 4h4v16h-4z"/>',
  plus: '<path d="M12 5v14M5 12h14"/>',
  check: '<path d="M5 12.5l4.5 4.5L19 7.5"/>',
  down: '<path d="M6 9l6 6 6-6"/>',
  left: '<path d="M15 5l-7 7 7 7"/>',
  right: '<path d="M9 5l7 7-7 7"/>',
  x: '<path d="M6 6l12 12M18 6L6 18"/>',
  search: '<circle cx="11" cy="11" r="6.5"/><path d="M16 16l4.5 4.5"/>',
  list: '<path d="M6 4h12a1 1 0 0 1 1 1v15l-7-4-7 4V5a1 1 0 0 1 1-1z"/>',
  user: '<circle cx="12" cy="8" r="4"/><path d="M4 21c1-4 4.5-6 8-6s7 2 8 6"/>',
  film: '<rect x="3" y="4" width="18" height="16" rx="2"/><path d="M3 9h18M3 15h18M8 4v16M16 4v16"/>',
  ball: '<circle cx="12" cy="12" r="9"/><path d="M12 7.5l3.8 2.8-1.4 4.5H9.6L8.2 10.3zM12 7.5V3M15.8 10.3l4.3-1.4M14.4 14.8l2.7 3.7M9.6 14.8l-2.7 3.7M8.2 10.3L3.9 8.9"/>',
  book: '<path d="M4 5.5A2.5 2.5 0 0 1 6.5 3H20v16H6.5A2.5 2.5 0 0 0 4 21.5zM4 19.5A2.5 2.5 0 0 1 6.5 17H20"/>',
  lib: '<path d="M4 4v16M9 4v16M14 6l5 14M14 6l5-1.5"/>',
  back10: '<path d="M4 12a8 8 0 1 0 3-6.2M4 4v4.5h4.5"/>',
  fwd10: '<path d="M20 12a8 8 0 1 1-3-6.2M20 4v4.5h-4.5"/>',
  vol: '<path d="M4 9.5v5h3.5L12 18.5v-13L7.5 9.5zM15.5 9a4 4 0 0 1 0 6M18 6.5a8 8 0 0 1 0 11"/>',
  mute: '<path d="M4 9.5v5h3.5L12 18.5v-13L7.5 9.5zM16 9.5l5 5M21 9.5l-5 5"/>',
  full: '<path d="M4 9V4h5M20 9V4h-5M4 15v5h5M20 15v5h-5"/>',
  exit: '<path d="M9 4v5H4M15 4v5h5M9 20v-5H4M15 20v-5h5"/>',
  cc: '<rect x="3" y="5" width="18" height="14" rx="2"/><path d="M10 10.2a2.2 2.2 0 1 0 0 3.6M17 10.2a2.2 2.2 0 1 0 0 3.6"/>',
  gear: '<circle cx="12" cy="12" r="3"/><path d="M19.4 15a1.7 1.7 0 0 0 .3 1.8l.1.1a2 2 0 1 1-2.8 2.8l-.1-.1a1.7 1.7 0 0 0-1.8-.3 1.7 1.7 0 0 0-1 1.5V21a2 2 0 1 1-4 0v-.1a1.7 1.7 0 0 0-1.1-1.5 1.7 1.7 0 0 0-1.8.3l-.1.1a2 2 0 1 1-2.8-2.8l.1-.1a1.7 1.7 0 0 0 .3-1.8 1.7 1.7 0 0 0-1.5-1H3a2 2 0 1 1 0-4h.1a1.7 1.7 0 0 0 1.5-1.1 1.7 1.7 0 0 0-.3-1.8l-.1-.1a2 2 0 1 1 2.8-2.8l.1.1a1.7 1.7 0 0 0 1.8.3H9a1.7 1.7 0 0 0 1-1.5V3a2 2 0 1 1 4 0v.1a1.7 1.7 0 0 0 1 1.5 1.7 1.7 0 0 0 1.8-.3l.1-.1a2 2 0 1 1 2.8 2.8l-.1.1a1.7 1.7 0 0 0-.3 1.8V9a1.7 1.7 0 0 0 1.5 1H21a2 2 0 1 1 0 4h-.1a1.7 1.7 0 0 0-1.5 1z"/>',
  audio: '<path d="M3 12h2M7 8v8M11 5v14M15 8v8M19 11v2"/>',
  aa: '<path d="M3 19L8 6l5 13M5 14.5h6M15 19l3-8 3 8M16.2 16.5h3.6"/>',
  menu: '<path d="M4 7h16M4 12h16M4 17h10"/>',
  dl: '<path d="M12 4v11M7.5 11L12 15.5 16.5 11M5 20h14"/>',
  refresh: '<path d="M20 11a8 8 0 1 0-2.3 6M20 4v7h-7"/>',
  ext: '<path d="M14 4h6v6M20 4l-9 9M18 14v5a1 1 0 0 1-1 1H5a1 1 0 0 1-1-1V7a1 1 0 0 1 1-1h5"/>',
  clock: '<circle cx="12" cy="12" r="9"/><path d="M12 7v5l3 2"/>',
};

export function icon(name: IconName, cls = ''): SVGSVGElement {
  const s = document.createElementNS('http://www.w3.org/2000/svg', 'svg');
  s.setAttribute('viewBox', '0 0 24 24');
  s.setAttribute('class', `i ${name === 'play' || name === 'pause' ? 'fill ' : ''}${cls}`.trim());
  s.setAttribute('aria-hidden', 'true');
  s.innerHTML = P[name] || '';
  return s;
}

export function uMark(cls = 'umark'): SVGSVGElement {
  const s = document.createElementNS('http://www.w3.org/2000/svg', 'svg');
  s.setAttribute('viewBox', '0 0 24 24');
  s.setAttribute('class', cls);
  s.setAttribute('aria-hidden', 'true');
  s.innerHTML = '<path d="M4 3h5v11a3 3 0 0 0 6 0V3h5v11a8 8 0 0 1-16 0z"/>';
  return s;
}

/* ------------------------------------------------------------ formats */

export function fmtDuration(sec: number): string {
  if (!sec) return '';
  const m = Math.round(sec / 60);
  const hh = Math.floor(m / 60);
  const mm = m % 60;
  return hh ? `${hh}h ${mm}m` : `${mm}m`;
}

export function fmtClock(s: number): string {
  if (!Number.isFinite(s)) return '0:00';
  const clamped = Math.max(0, Math.floor(s));
  const hh = Math.floor(clamped / 3600);
  const mm = Math.floor((clamped % 3600) / 60);
  const ss = clamped % 60;
  return hh
    ? `${hh}:${String(mm).padStart(2, '0')}:${String(ss).padStart(2, '0')}`
    : `${mm}:${String(ss).padStart(2, '0')}`;
}

export function fmtSize(b: number): string {
  return b ? (b >= 1e9 ? `${(b / 1e9).toFixed(2)} GB` : `${Math.round(b / 1e6)} MB`) : '';
}

export function fmtKick(ms: number): string {
  return new Date(ms).toLocaleTimeString([], { hour: '2-digit', minute: '2-digit', hour12: false });
}

export function fmtDay(ms: number): string {
  const d = new Date(ms);
  const t = new Date();
  const same = (a: Date, b: Date) => a.toDateString() === b.toDateString();
  if (same(d, t)) return 'Today';
  const tm = new Date(t);
  tm.setDate(t.getDate() + 1);
  const ys = new Date(t);
  ys.setDate(t.getDate() - 1);
  if (same(d, tm)) return 'Tomorrow';
  if (same(d, ys)) return 'Yesterday';
  return d.toLocaleDateString([], { weekday: 'long', day: 'numeric', month: 'short' });
}

export const ago = (ms: number): number => Date.now() - ms;

export interface DebouncedFn<A extends unknown[]> {
  (...args: A): void;
  cancel: () => void;
}

export function debounce<A extends unknown[]>(fn: (...args: A) => void, ms = 300): DebouncedFn<A> {
  let t: ReturnType<typeof setTimeout> | undefined;
  const d = ((...a: A) => {
    clearTimeout(t);
    t = setTimeout(() => fn(...a), ms);
  }) as DebouncedFn<A>;
  d.cancel = () => clearTimeout(t);
  return d;
}

export const reduceMotion = (): boolean => matchMedia('(prefers-reduced-motion: reduce)').matches;
export const canHover = (): boolean => matchMedia('(hover: hover) and (pointer: fine)').matches;

/* ------------------------------------------------------------- toast */

export function toast(msg: string): void {
  const box = document.getElementById('toasts');
  if (!box) return;
  const t = h('div', { class: 'toast' }, msg);
  box.append(t);
  setTimeout(() => {
    t.style.transition = 'opacity .2s';
    t.style.opacity = '0';
    setTimeout(() => t.remove(), 220);
  }, 2200);
}

/* ------------------------------------------------------------- badges */

export const badge = (text: string, cls = 'b-state', extra?: DomProps): HTMLSpanElement =>
  h('span', { class: `b ${cls}`, ...extra }, text);

export const liveBadge = (): HTMLSpanElement =>
  h('span', { class: 'b b-live' }, h('span', { class: 'dot' }), 'LIVE');

export const ribbon10 = (n: number): HTMLDivElement =>
  h('div', { class: 'ribbon10', 'aria-label': `Top ${n}` }, h('small', null, 'TOP'), h('b', null, String(n)));

export const pickMark = (): HTMLDivElement =>
  h('div', { class: 'pick', title: 'UCPRO Pick' }, uMark(), h('span', { class: 'lbl' }, 'UCPRO PICK'));

/** Specs known from data only (never invented). */
export function specBadges(
  t: { maxRes?: number; subtitles?: string[]; dubs?: unknown[] },
  { maxRes = 0 }: { maxRes?: number } = {}
): string[] {
  const out: string[] = [];
  const res = maxRes || t.maxRes || 0;
  if (res >= 2160) out.push('4K');
  if (res >= 1080) out.push('1080p');
  else if (res >= 720) out.push('720p');
  else if (res > 0) out.push('HD');
  if (t.subtitles?.length) out.push('SUB');
  if (t.dubs && t.dubs.length > 1) out.push('DUB');
  return out;
}

/* ------------------------------------------------------------- images */

export interface ImgOptions {
  alt?: string;
  cls?: string;
  contain?: boolean;
  eager?: boolean;
  fallback?: string;
}

/** Fixed-geometry container; image fades in over 300ms; native lazy + async decode. */
export function img(
  src: string,
  { alt = '', cls = '', contain = false, eager = false, fallback = '' }: ImgOptions = {}
): HTMLDivElement {
  const box = h('div', { class: `ph ${contain ? 'contain' : ''} ${cls}` });
  if (!src) {
    if (fallback) box.append(h('div', { class: 'fallback' }, fallback));
    return box;
  }
  const im = new Image();
  im.alt = alt;
  im.decoding = 'async';
  im.loading = eager ? 'eager' : 'lazy';
  im.referrerPolicy = 'no-referrer';
  if (eager) im.fetchPriority = 'high';
  const done = () => im.classList.add('in');
  im.addEventListener('load', done, { once: true });
  let retried = false;
  im.addEventListener('error', () => {
    const via = !retried && /^https?:/.test(src) ? relayUrl(src) : '';
    if (via && via !== src) {
      retried = true;
      im.src = via;
      return;
    }
    im.remove();
    if (fallback) box.append(h('div', { class: 'fallback' }, fallback));
  });
  im.src = src;
  box.append(im);
  if (im.complete && im.naturalWidth) done();
  return box;
}

/* ---------------------------------------------------------- skeletons */

const sk = (cls = '', style?: StyleMap) => h('div', { class: `sk ${cls}`, style });

export const skHero = (): HTMLDivElement =>
  h(
    'div',
    { class: 'sk sk-hero', 'aria-hidden': 'true' },
    h(
      'div',
      { class: 'copy' },
      sk('sk-line', { width: '70%', height: '48px' }),
      sk('sk-line', { width: '40%' }),
      sk('sk-line', { width: '95%' }),
      sk('sk-line', { width: '80%' }),
      h(
        'div',
        { style: { display: 'flex', gap: '10px', marginTop: '6px' } },
        sk('', { width: '120px', height: '44px', 'border-radius': '4px' }),
        sk('', { width: '150px', height: '44px', 'border-radius': '4px' })
      )
    )
  );

export const skRow = ({ wide = false, count = 8 }: { wide?: boolean; count?: number } = {}): HTMLDivElement =>
  h(
    'div',
    { class: 'row', 'aria-hidden': 'true' },
    h('div', { class: 'row-head' }, sk('sk-row-head')),
    h(
      'div',
      { class: 'track', style: { overflow: 'hidden' } },
      Array.from({ length: count }, () => sk(`sk-card${wide ? ' wide' : ''}`))
    )
  );

export const skGrid = (n = 12, ratio = '2/3'): HTMLDivElement =>
  h(
    'div',
    { class: 'grid', 'aria-hidden': 'true' },
    Array.from({ length: n }, () => sk('', { 'aspect-ratio': ratio }))
  );

export const skMatch = (): HTMLDivElement =>
  h(
    'div',
    { class: 'sk-match', 'aria-hidden': 'true' },
    h('div', { class: 'r' }, sk('sk-line', { width: '40%' }), sk('sk-line', { width: '18%' })),
    h(
      'div',
      { class: 'r', style: { justifyContent: 'space-around' } },
      sk('sk-circle'),
      sk('', { width: '64px', height: '34px' }),
      sk('sk-circle')
    ),
    h('div', { class: 'r', style: { justifyContent: 'flex-start' } }, sk('', { width: '86px', height: '20px', 'border-radius': '10px' }))
  );

export const skMatchGrid = (n = 6): HTMLDivElement => h('div', { class: 'mgrid' }, Array.from({ length: n }, skMatch));

export function skReader(): HTMLDivElement {
  const widths = ['100%', '94%', '98%', '86%', '70%', '100%', '96%', '90%', '100%', '62%'];
  return h(
    'div',
    { class: 'sk-reader', 'aria-hidden': 'true' },
    sk('sk-line', { width: '58%', height: '28px', 'margin-bottom': '16px' }),
    widths.map((w, i) => sk('sk-line', { width: w, ...(i === 4 || i === 9 ? { 'margin-bottom': '14px' } : {}) }))
  );
}

/* ------------------------------------------------- viewport-lazy mount */

export interface LazySectionOptions {
  skeleton: Node;
  loader: () => Promise<Node | null>;
  eager?: boolean;
  rootMargin?: string;
}

/**
 * Renders `skeleton` immediately, then swaps in `loader()` output the first time
 * the placeholder comes within 300px of the viewport. `eager` mounts at once.
 */
export function lazySection({
  skeleton,
  loader,
  eager = false,
  rootMargin = '300px',
}: LazySectionOptions): HTMLDivElement {
  const slot = h('div', { class: 'lazy-slot' }, skeleton);
  let started = false;
  const mount = async () => {
    if (started) return;
    started = true;
    try {
      const node = await loader();
      if (node) {
        slot.replaceChildren(node);
        if (node instanceof Element) reveal(node);
      } else {
        slot.replaceChildren();
      }
    } catch (e) {
      slot.replaceChildren(
        errorBox(e, () => {
          started = false;
          slot.replaceChildren(skeleton);
          void mount();
        })
      );
    }
  };
  if (eager || !('IntersectionObserver' in window)) {
    queueMicrotask(() => void mount());
  } else {
    const io = new IntersectionObserver(
      (es) => {
        if (es.some((e) => e.isIntersecting)) {
          io.disconnect();
          void mount();
        }
      },
      { rootMargin }
    );
    io.observe(slot);
  }
  return slot;
}

/** Stagger children in: 30ms apart, 8px settle (CSS .reveal). */
export function reveal(root: Element): void {
  if (reduceMotion()) return;
  const targets = root.querySelectorAll<HTMLElement>('.card, .ncover, .mcard, .contcard, .ncard');
  targets.forEach((el, i) => {
    el.classList.add('reveal');
    el.style.setProperty('--i', String(Math.min(i, 24)));
    el.addEventListener(
      'animationend',
      () => {
        el.classList.remove('reveal');
        el.style.opacity = '';
      },
      { once: true }
    );
  });
}

export function errorBox(err: unknown, retry?: () => void): HTMLDivElement {
  const msg = err instanceof Error ? err.message : 'Something went wrong';
  return h(
    'div',
    { class: 'errbox', role: 'alert' },
    h('div', null, h('b', null, 'Couldn’t load this section'), h('span', { class: 'muted' }, msg)),
    retry ? h('button', { class: 'btn btn-dark btn-sm', onClick: retry }, icon('refresh'), 'Retry') : null
  );
}

export interface InfiniteListOptions<T> {
  container: HTMLElement;
  loadPage: (page: number | string) => Promise<PaginatedResult<T>>;
  renderItem: (item: T, index: number) => Node;
  emptyText?: string;
  startPage?: number | string;
}

export interface InfiniteListController {
  el: HTMLDivElement;
  destroy: () => void;
  next: () => Promise<void>;
}

/** Sentinel-driven pagination (supports both numeric pages and cursor tokens via `nextPage`). */
export function infiniteList<T>({
  container,
  loadPage,
  renderItem,
  emptyText = 'Nothing here yet.',
  startPage = 1,
}: InfiniteListOptions<T>): InfiniteListController {
  let page: number | string = startPage;
  let busy = false;
  let done = false;
  let dead = false;
  let count = 0;
  const seen = new Set<string>();

  const sentinel = h('div', { class: 'sentinel' });
  const loader = h('div', { class: 'sentinel-load' });
  const wrap = h('div', null, container, sentinel, loader);
  const io = new IntersectionObserver(
    (es) => {
      if (es.some((e) => e.isIntersecting)) void next();
    },
    { rootMargin: '600px' }
  );

  async function next(): Promise<void> {
    if (busy || done || dead) return;
    busy = true;
    loader.replaceChildren(h('div', { class: 'sk', style: { width: '120px', height: '4px' } }));
    try {
      const { items, hasMore, nextPage } = await loadPage(page);
      if (dead) return;
      const frag = document.createDocumentFragment();
      let added = 0;
      items.forEach((it) => {
        const key =
          it && typeof it === 'object' && 'id' in it && (it as { id?: unknown }).id !== undefined
            ? String((it as { id: unknown }).id)
            : null;
        if (key !== null) {
          if (seen.has(key)) return;
          seen.add(key);
        }
        frag.append(renderItem(it, count + added));
        added++;
      });
      container.append(frag);
      count += added;
      const nextCursor =
        nextPage !== undefined && nextPage !== null && String(nextPage) !== ''
          ? nextPage
          : typeof page === 'number'
            ? page + 1
            : Number.isFinite(Number(page))
              ? Number(page) + 1
              : null;
      const cursorStuck = nextCursor === null || String(nextCursor) === String(page);
      if (!cursorStuck && nextCursor !== null) page = nextCursor;
      done = !hasMore || !items.length || cursorStuck;
      if (!count) loader.replaceChildren(h('div', { class: 'empty' }, h('h3', null, emptyText)));
      else loader.replaceChildren();
    } catch (e) {
      loader.replaceChildren(
        errorBox(e, () => {
          busy = false;
          void next();
        })
      );
      busy = false;
      return;
    }
    busy = false;
    if (done) io.disconnect();
  }

  io.observe(sentinel);
  return {
    el: wrap,
    destroy() {
      dead = true;
      io.disconnect();
    },
    next,
  };
}

/* ----------------------------------------------------------- carousel */

export interface CarouselOptions<T> {
  title: string;
  sub?: string;
  items: T[];
  renderCard: (item: T, index: number) => Node;
  seeAll?: string;
  id?: string;
  /** gently advance the row on its own while it is on screen (pauses when the user touches it) */
  auto?: boolean;
}

export function carousel<T>({ title, sub, items, renderCard, seeAll, id, auto = false }: CarouselOptions<T>): HTMLElement {
  const CHUNK = isLite() ? 6 : 12;
  let shown = Math.min(items.length, CHUNK);
  const track = h('div', { class: 'track', tabindex: '-1' }, items.slice(0, shown).map((it, i) => renderCard(it, i)));
  const more = () => {
    if (shown >= items.length) return;
    const nextCount = Math.min(items.length, shown + CHUNK);
    track.append(...items.slice(shown, nextCount).map((it, i) => renderCard(it, shown + i)));
    shown = nextCount;
  };
  const l = h('button', { class: 'chev l', 'aria-label': 'Scroll left', hidden: true, onClick: () => scroll(-1) }, icon('left'));
  const r = h('button', { class: 'chev r', 'aria-label': 'Scroll right', onClick: () => scroll(1) }, icon('right'));
  const head = h(
    'div',
    { class: 'row-head' },
    h('h2', null, title),
    sub ? h('span', { class: 'muted' }, sub) : null,
    seeAll ? h('a', { class: 'see', href: seeAll }, 'Explore all ›') : null
  );
  const row = h('section', { class: 'row', 'aria-label': title, id }, head, l, track, r);

  function scroll(dir: number): void {
    track.scrollBy({ left: dir * track.clientWidth * 0.85, behavior: reduceMotion() ? 'auto' : 'smooth' });
  }

  const upd = () => {
    if (track.scrollLeft + track.clientWidth * 2.2 >= track.scrollWidth) more();
    l.hidden = track.scrollLeft < 8;
    r.hidden = track.scrollLeft + track.clientWidth >= track.scrollWidth - 8;
  };
  track.addEventListener('scroll', upd, { passive: true });
  requestAnimationFrame(upd);
  new ResizeObserver(upd).observe(track);

  /* auto-scroll: only while visible, never fights the user (8s pause after any touch / hover / key focus) */
  if (auto && !reduceMotion() && items.length > 4) {
    let visible = false;
    let pausedUntil = 0;
    const io = new IntersectionObserver((es) => {
      visible = es.some((e) => e.isIntersecting);
    }, { threshold: 0.25 });
    io.observe(row);
    const bump = () => {
      pausedUntil = Date.now() + 8000;
    };
    ['pointerdown', 'touchstart', 'wheel', 'keydown'].forEach((ev) => track.addEventListener(ev, bump, { passive: true }));
    const timer = setInterval(() => {
      if (!row.isConnected) {
        clearInterval(timer);
        io.disconnect();
        return;
      }
      if (!visible || document.hidden || Date.now() < pausedUntil) return;
      if (row.matches(':hover') || track.matches(':focus-within')) return;
      const max = track.scrollWidth - track.clientWidth;
      if (track.scrollLeft >= max - 8) track.scrollTo({ left: 0, behavior: 'smooth' });
      else track.scrollBy({ left: track.clientWidth * 0.6, behavior: 'smooth' });
    }, 4200 + Math.round(Math.random() * 2400));
  }
  return row;
}

/* ------------------------------------------------------- hover intent */

export function hoverIntent(el: HTMLElement, { delay = 120, onEnter }: { delay?: number; onEnter?: () => void } = {}): void {
  if (!canHover()) return;
  let t: ReturnType<typeof setTimeout> | undefined;
  el.addEventListener('mouseenter', () => {
    clearTimeout(t);
    t = setTimeout(() => {
      el.classList.add('hot');
      onEnter?.();
    }, delay);
  });
  const off = () => {
    clearTimeout(t);
    el.classList.remove('hot');
  };
  el.addEventListener('mouseleave', off);
  el.addEventListener('focusin', () => {
    el.classList.add('hot');
    onEnter?.();
  });
  el.addEventListener('focusout', (e: FocusEvent) => {
    if (!(e.relatedTarget instanceof Node) || !el.contains(e.relatedTarget)) off();
  });
}

/* ---------------------------------------------------- my-list button */

const listButtons = new Map<HTMLButtonElement, () => void>();

export function myListButton(
  item: SaveableItem,
  { label = false, round = true }: { label?: boolean; round?: boolean } = {}
): HTMLButtonElement {
  const ico = h('span', { class: 'ico' }, icon('plus', 'plus'), icon('check', 'check'));
  const btn = h(
    'button',
    {
      class: `mylist-btn ${round ? 'round-btn' : ''} ${label ? 'has-label btn btn-ghost' : ''}`,
      type: 'button',
    },
    ico,
    label ? h('span', { class: 'lbl' }, 'My List') : null
  );
  const sync = () => {
    const on = myList.has(item);
    btn.classList.toggle('on', on);
    btn.setAttribute('aria-pressed', String(on));
    btn.setAttribute('aria-label', on ? 'Remove from My List' : 'Add to My List');
    btn.title = on ? 'Remove from My List' : 'Add to My List';
  };
  sync();
  btn.addEventListener('click', (e) => {
    e.stopPropagation();
    const on = myList.toggle(item);
    sync();
    toast(on ? `Added “${item.title}” to My List` : 'Removed from My List');
  });
  listButtons.set(btn, sync);
  return btn;
}

onChange((key) => {
  if (key !== 'list') return;
  for (const [b, sync] of listButtons) {
    if (!b.isConnected) listButtons.delete(b);
    else sync();
  }
});

/* ------------------------------------------------------- poster card */

export type PosterCardItem = Pick<TitleSubject, 'id' | 'kind' | 'title' | 'cover'> &
  Partial<Omit<TitleSubject, 'id' | 'kind' | 'title' | 'cover'>> & {
    se?: number;
    ep?: number;
    pos?: number;
    dur?: number;
  };

export interface PosterCardOptions<T extends PosterCardItem = PosterCardItem> {
  rank?: number;
  ribbon?: number;
  wide?: boolean;
  progress?: number;
  pick?: boolean;
  caption?: string;
  onOpen?: (item: T) => void;
  onPlay?: (item: T) => void;
  onCard?: (item: T) => void;
}

export function posterCard<T extends PosterCardItem>(t: T, opts: PosterCardOptions<T> = {}): HTMLElement {
  const { rank, wide, progress, pick, onOpen, onPlay, caption } = opts;
  const poster = img(wide ? t.still || t.trailerCover || t.cover : t.cover, {
    alt: t.title,
    cls: 'media',
    fallback: t.title,
  });
  const resSlot = h('span', { class: 'res-slot' });
  const tags = h(
    'div',
    { class: 'tags' },
    t.rating ? badge(`★ ${t.rating}`, 'b-outline hi') : null,
    badge(t.type === 'series' ? 'Series' : 'Movie', 'b-outline'),
    resSlot
  );
  const playBtn = h(
    'button',
    {
      class: 'round-btn solid',
      'aria-label': `Play ${t.title}`,
      title: 'Play',
      onClick: (e: MouseEvent) => {
        e.stopPropagation();
        (onPlay || onOpen)?.(t);
      },
    },
    icon('play')
  );
  const infoBtn = h(
    'button',
    {
      class: 'round-btn',
      'aria-label': 'More info',
      title: 'Details',
      onClick: (e: MouseEvent) => {
        e.stopPropagation();
        onOpen?.(t);
      },
    },
    icon('down')
  );
  const tray = h(
    'div',
    { class: 'tray' },
    h('div', { class: 'btns' }, playBtn, myListButton(t), h('span', { class: 'spacer' }), infoBtn),
    h('div', { class: 'ttl' }, t.title),
    tags,
    t.genres?.length ? h('div', { class: 'gen' }, t.genres.slice(0, 3).join(' • ')) : null
  );

  const ribbonNum = opts.ribbon || rank || 0;
  const media = h(
    'div',
    { class: 'media-wrap', style: { position: 'relative' } },
    poster,
    pick ? pickMark() : null,
    ribbonNum > 0 && ribbonNum <= 10 ? ribbon10(ribbonNum) : null,
    wide ? h('div', { class: 'wide-meta' }, caption || '') : null,
    typeof progress === 'number'
      ? h(
          'div',
          { class: 'prog', 'aria-label': `${Math.round(progress * 100)}% watched` },
          h('i', { style: { '--p': Math.max(0.02, Math.min(1, progress)) } })
        )
      : null,
    tray
  );

  const card = h('article', {
    class: `card ${wide ? 'wide' : ''} ${rank ? 't10' : ''}`,
    tabindex: '0',
    role: 'link',
    'aria-label': t.title,
    dataset: { id: t.id },
  });
  if (rank) {
    const two = rank >= 10;
    card.append(
      h('div', { class: `numeral ${two ? 'two' : ''}`, 'aria-hidden': 'true' }, String(rank)),
      h('div', { class: 'poster' }, media)
    );
  } else {
    card.append(media);
  }
  if (wide && !rank) card.append(h('div', { class: 'cap' }, t.title));

  const open = () => (opts.onCard || onOpen)?.(t);
  card.addEventListener('click', open);
  card.addEventListener('keydown', (e: KeyboardEvent) => {
    if (e.key === 'Enter' || e.key === ' ') {
      e.preventDefault();
      open();
    }
  });
  let fetched = false;
  hoverIntent(card, {
    delay: 120,
    onEnter: () => {
      if (fetched) return;
      fetched = true;
      getTitleDetail(t.id)
        .then((d) => {
          const s = specBadges(d);
          const best = s.find((x) => /4K|1080p|720p|HD/.test(x));
          if (best) resSlot.replaceWith(badge(best, 'b-outline hi'));
        })
        .catch(() => {});
    },
  });
  return card;
}

export const isInProgress = (id: string): boolean => Boolean(watch.get(id));
export { prefetchTitle };
