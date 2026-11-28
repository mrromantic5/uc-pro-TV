/** Global chrome: sticky top bar (hub switcher, search, My List, profile) + mobile bottom nav. */
import { h, icon, img, debounce, fmtKick } from './ui';
import { getSuggestions, searchTitles, searchNovels, getLiveMatches, getMatches } from './api';
import { profile, onChange } from './store';
import { isLite } from './net';
import type { HubId, IconName, Match, Novel, TitleSubject } from './types';

interface HubDef {
  id: Exclude<HubId, 'library'>;
  label: string;
  short: string;
  href: string;
  ico: IconName;
}

const HUBS: readonly HubDef[] = [
  { id: 'movies', label: 'Movies & TV', short: 'Movies', href: '#/movies', ico: 'film' },
  { id: 'football', label: 'Live Football', short: 'Football', href: '#/football', ico: 'ball' },
  { id: 'novels', label: 'Novels', short: 'Novels', href: '#/novels', ico: 'book' },
];

export const wordmark = (): HTMLAnchorElement =>
  h(
    'a',
    { class: 'wordmark', href: '#/movies', 'aria-label': 'UCPRO TV home' },
    h('img', { src: 'assets/app-icon.png', alt: '', width: 32, height: 32, decoding: 'async', class: 'brand-icon' }),
    h('span', { class: 'brand-name' }, 'UCPRO'),
    h('span', { class: 'tv' }, 'TV')
  );

/** Full-page blurred backdrop. Real artwork from the API when given, bundled art per hub otherwise. */
let ambIdx = 0;
let ambUrl = '';

export function setAmbient(url: string, hub: 'movies' | 'football' | 'novels' = 'movies'): void {
  const el = document.getElementById('ambient');
  if (!el || isLite()) return;
  const src = url || `assets/bg-${hub}.svg`;
  if (src === ambUrl) return;
  ambUrl = src;
  const pre = new Image();
  pre.onload = () => {
    const layers = el.querySelectorAll<HTMLDivElement>('.a-img');
    ambIdx ^= 1;
    const next = layers[ambIdx];
    if (next) next.style.backgroundImage = `url("${src}")`;
    layers.forEach((l, i) => l.classList.toggle('on', i === ambIdx));
  };
  pre.onerror = () => {
    if (url) setAmbient('', hub);
  };
  pre.src = src;
}

let topbar: HTMLElement | null = null;
let hubsEl: HTMLElement | null = null;
let underline: HTMLSpanElement | null = null;
let bottomnav: HTMLElement | null = null;
let state: { hub: HubId; hero: boolean } = { hub: 'movies', hero: false };

export function mountChrome(): void {
  topbar = document.getElementById('topbar');
  bottomnav = document.getElementById('bottomnav');
  if (!topbar || !bottomnav) return;

  /* hub switcher with spring underline */
  underline = h('span', { class: 'ul' });
  hubsEl = h(
    'nav',
    { class: 'hubs', 'aria-label': 'Hubs' },
    HUBS.map((x) => h('a', { href: x.href, dataset: { hub: x.id } }, x.label)),
    underline
  );

  /* search */
  const input = h('input', {
    type: 'search',
    placeholder: 'Titles, matches, novels',
    'aria-label': 'Search',
    autocomplete: 'off',
    spellcheck: 'false',
  });
  const dd = h('div', { class: 'dropdown', role: 'listbox' });
  const box = h(
    'div',
    { class: 'search' },
    h('button', { class: 'icon-btn', 'aria-label': 'Search', onClick: () => toggleSearch(true) }, icon('search')),
    input,
    dd
  );
  setupSearch(box, input, dd);

  /* profile */
  const av = h('div', { class: 'avatar' }, 'G');
  const nameEl = h('b', null, 'Guest');
  const menu = h(
    'div',
    { class: 'menu', role: 'menu' },
    h('div', { class: 'who' }, nameEl, h('span', null, 'Saved on this device')),
    h('a', { href: '#/library', role: 'menuitem' }, icon('list'), 'My List & progress'),
    h(
      'button',
      {
        role: 'menuitem',
        onClick: () => {
          const n = prompt('Display name', profile.get().name);
          if (n && n.trim()) profile.set({ name: n.trim().slice(0, 24) });
          menu.classList.remove('show');
        },
      },
      icon('user'),
      'Edit name'
    ),
    h(
      'button',
      {
        role: 'menuitem',
        onClick: () => {
          if (confirm('Clear My List and all watch/read progress on this device?')) {
            Object.keys(localStorage)
              .filter((k) => k.startsWith('ucpro:') && k !== 'ucpro:profile')
              .forEach((k) => localStorage.removeItem(k));
            location.reload();
          }
        },
      },
      icon('x'),
      'Clear local data'
    )
  );
  const pbtn = h(
    'button',
    {
      class: 'icon-btn',
      'aria-label': 'Profile menu',
      'aria-haspopup': 'menu',
      onClick: (e: MouseEvent) => {
        e.stopPropagation();
        menu.classList.toggle('show');
      },
    },
    av
  );
  const prof = h('div', { class: 'profile' }, pbtn, menu);
  const syncProfile = () => {
    const n = profile.get().name || 'Guest';
    av.textContent = n[0].toUpperCase();
    nameEl.textContent = n;
  };
  syncProfile();
  onChange((k) => {
    if (k === 'profile') syncProfile();
  });
  document.addEventListener('click', (e: MouseEvent) => {
    if (!(e.target instanceof Node) || !prof.contains(e.target)) menu.classList.remove('show');
  });

  const listBtn = h('a', { class: 'icon-btn hide-m', href: '#/library', 'aria-label': 'My List', title: 'My List' }, icon('list'));
  topbar.replaceChildren(wordmark(), hubsEl, h('div', { class: 'grow' }), h('div', { class: 'tools' }, box, listBtn, prof));

  /* mobile bottom nav */
  bottomnav.replaceChildren(
    ...HUBS.map((x) =>
      h(
        'a',
        { href: x.href, dataset: { hub: x.id }, 'aria-label': x.short },
        icon(x.ico),
        h('span', null, x.short),
        x.id === 'football' ? h('i', { class: 'nav-live', hidden: true }) : null
      )
    ),
    h(
      'button',
      {
        class: 'bn-btn',
        'aria-label': 'Search',
        onClick: () => {
          scrollTo({ top: 0 });
          toggleSearch(true);
          document.querySelector<HTMLInputElement>('.search input')?.focus();
        },
      },
      icon('search'),
      h('span', null, 'Search')
    ),
    h('a', { href: '#/library', dataset: { hub: 'library' }, 'aria-label': 'Library and search' }, icon('lib'), h('span', null, 'Library'))
  );

  const dot = bottomnav.querySelector<HTMLElement>('.nav-live');
  const refreshLive = () => {
    if (document.hidden || !dot) return;
    getLiveMatches()
      .then((l) => {
        dot.hidden = !l.length;
        dot.textContent = l.length > 9 ? '9+' : String(l.length);
      })
      .catch(() => {});
  };
  refreshLive();
  setInterval(refreshLive, 60000);
  addEventListener('scroll', applySolid, { passive: true });
  addEventListener('resize', () => placeUnderline(false));
  document.fonts?.ready.then(() => placeUnderline(false));
}

export function setActiveHub(hub: HubId, { hero = false }: { hero?: boolean } = {}): void {
  state = { hub, hero };
  if (hub !== 'movies' || !ambUrl) setAmbient('', hub === 'library' ? 'movies' : hub);
  hubsEl?.querySelectorAll<HTMLAnchorElement>('a').forEach((a) => {
    const on = a.dataset.hub === hub;
    a.classList.toggle('active', on);
    a.toggleAttribute('aria-current', on);
  });
  bottomnav?.querySelectorAll<HTMLAnchorElement>('a').forEach((a) => a.classList.toggle('active', a.dataset.hub === hub));
  placeUnderline(true);
  applySolid();
}

function placeUnderline(animate: boolean): void {
  if (!hubsEl || !underline) return;
  const a = hubsEl.querySelector<HTMLAnchorElement>('a.active');
  if (!a) {
    underline.style.opacity = '0';
    return;
  }
  underline.style.opacity = '1';
  if (!animate) underline.style.transition = 'none';
  underline.style.width = `${a.offsetWidth}px`;
  underline.style.transform = `translateX(${a.offsetLeft}px)`;
  if (!animate) {
    requestAnimationFrame(() => {
      if (underline) underline.style.transition = '';
    });
  }
}

function applySolid(): void {
  topbar?.classList.toggle('solid', !state.hero || scrollY > 40);
}

export function setHero(hero: boolean): void {
  state.hero = hero;
  applySolid();
}

/* ------------------------------------------------------------- search */

let toggleSearch: (open: boolean) => void = () => {};

function setupSearch(box: HTMLDivElement, input: HTMLInputElement, dd: HTMLDivElement): void {
  let seq = 0;
  let items: HTMLButtonElement[] = [];
  let idx = -1;
  let ctl: AbortController | undefined;

  toggleSearch = (open: boolean) => {
    box.classList.toggle('open', open);
    if (open) input.focus();
    else {
      dd.classList.remove('show');
      input.value = '';
    }
  };
  const close = () => {
    if (!input.value) toggleSearch(false);
    dd.classList.remove('show');
  };
  document.addEventListener('click', (e: MouseEvent) => {
    if (!(e.target instanceof Node) || !box.contains(e.target)) close();
  });

  input.addEventListener('keydown', (e: KeyboardEvent) => {
    if (e.key === 'Escape') {
      input.value = '';
      toggleSearch(false);
      input.blur();
    } else if (e.key === 'ArrowDown' || e.key === 'ArrowUp') {
      e.preventDefault();
      if (!items.length) return;
      idx = (idx + (e.key === 'ArrowDown' ? 1 : -1) + items.length) % items.length;
      items.forEach((el, i) => el.classList.toggle('focus', i === idx));
      items[idx].scrollIntoView({ block: 'nearest' });
    } else if (e.key === 'Enter') {
      if (idx >= 0) items[idx].click();
      else if (input.value.trim()) {
        location.hash = `#/search/${encodeURIComponent(input.value.trim())}`;
        dd.classList.remove('show');
        input.blur();
      }
    }
  });

  input.addEventListener('focus', () => {
    if (input.value.trim()) dd.classList.add('show');
  });

  const run = debounce(async (q: string) => {
    const my = ++seq;
    ctl?.abort();
    ctl = new AbortController();
    const sig = ctl.signal;
    show(skeletonDD());
    const [words, titles, novels, matches] = await Promise.allSettled([
      getSuggestions(q, sig),
      searchTitles(q, 1, sig),
      searchNovels(q, 1, 4, sig),
      matchSearch(q),
    ]);
    if (my !== seq) return;
    const ok = <T,>(r: PromiseSettledResult<T>): T | null => (r.status === 'fulfilled' ? r.value : null);
    show(renderDD(q, ok(words) || [], ok(titles)?.items || [], ok(novels)?.items || [], ok(matches) || []));
  }, 300);

  input.addEventListener('input', () => {
    const q = input.value.trim();
    idx = -1;
    if (!q) {
      ctl?.abort();
      dd.classList.remove('show');
      return;
    }
    run(q);
  });

  function show(node: Node): void {
    dd.replaceChildren(node);
    dd.classList.add('show');
    items = [...dd.querySelectorAll<HTMLButtonElement>('.dd-item')];
    idx = -1;
  }

  function skeletonDD(): HTMLDivElement {
    return h(
      'div',
      { class: 'dd-group' },
      h('div', { class: 'dd-title' }, 'Searching…'),
      [0, 1, 2].map(() =>
        h(
          'div',
          { class: 'dd-line' },
          h('div', { class: 'sk', style: { width: '34px', height: '51px' } }),
          h('div', { class: 'sk', style: { flex: 1, height: '14px' } })
        )
      )
    );
  }

  const go = (hash: string) => {
    location.hash = hash;
    dd.classList.remove('show');
    input.blur();
    if (matchMedia('(max-width:768px)').matches) toggleSearch(false);
  };

  function renderDD(
    q: string,
    words: string[],
    titles: TitleSubject[],
    novels: Novel[],
    matches: Match[]
  ): HTMLDivElement {
    const frag = h('div');
    if (words.length) {
      frag.append(
        h(
          'div',
          { class: 'dd-group' },
          h('div', { class: 'dd-title' }, 'Suggestions'),
          words
            .slice(0, 3)
            .map((w) => h('button', { class: 'dd-item', onClick: () => go(`#/search/${encodeURIComponent(w)}`) }, icon('search'), h('b', null, w)))
        )
      );
    }
    if (titles.length) {
      frag.append(
        h(
          'div',
          { class: 'dd-group' },
          h('div', { class: 'dd-title' }, 'Movies & Series'),
          titles.slice(0, 4).map((t) =>
            h(
              'button',
              { class: 'dd-item', onClick: () => go(`#/title/${t.id}`) },
              img(t.cover, { cls: 'thumb', alt: '' }),
              h(
                'div',
                null,
                h('b', null, t.title),
                h('span', null, [t.type === 'series' ? 'Series' : 'Movie', t.year, t.rating && `★ ${t.rating}`].filter(Boolean).join(' • '))
              )
            )
          )
        )
      );
    }
    if (matches.length) {
      frag.append(
        h(
          'div',
          { class: 'dd-group' },
          h('div', { class: 'dd-title' }, 'Live Football'),
          matches.slice(0, 3).map((m) =>
            h(
              'button',
              { class: 'dd-item', onClick: () => go(`#/football/match/${m.id}`) },
              img(m.home.logo, { cls: 'thumb sq', contain: true }),
              h(
                'div',
                null,
                h('b', null, `${m.home.name} v ${m.away.name}`),
                h('span', null, `${m.league} • ${m.state === 'live' ? 'LIVE' : m.state === 'ended' ? 'FT' : fmtKick(m.start)}`)
              )
            )
          )
        )
      );
    }
    if (novels.length) {
      frag.append(
        h(
          'div',
          { class: 'dd-group' },
          h('div', { class: 'dd-title' }, 'Novels'),
          novels.slice(0, 4).map((n) =>
            h(
              'button',
              { class: 'dd-item', onClick: () => go(`#/novel/${n.id}`) },
              img(n.cover, { cls: 'thumb', alt: '' }),
              h('div', null, h('b', null, n.title), h('span', null, [n.author, n.chapters && `${n.chapters} ch.`].filter(Boolean).join(' • ')))
            )
          )
        )
      );
    }
    if (!frag.children.length) return h('div', { class: 'dd-empty' }, `No results for “${q}”`);
    frag.append(
      h(
        'div',
        { class: 'dd-group' },
        h('button', { class: 'dd-item', onClick: () => go(`#/search/${encodeURIComponent(q)}`) }, icon('search'), h('b', null, `See all results for “${q}”`))
      )
    );
    return frag;
  }
}

async function matchSearch(q: string): Promise<Match[]> {
  const [live, upcoming] = await Promise.all([
    getLiveMatches().catch((): Match[] => []),
    getMatches({ perPage: 40 })
      .then((r) => r.items)
      .catch((): Match[] => []),
  ]);
  const seen = new Set<string>();
  const all: Match[] = [];
  for (const m of [...live, ...upcoming]) {
    if (!seen.has(m.id)) {
      seen.add(m.id);
      all.push(m);
    }
  }
  const n = q.toLowerCase();
  return all.filter((m) => `${m.home.name} ${m.away.name} ${m.league}`.toLowerCase().includes(n));
}
