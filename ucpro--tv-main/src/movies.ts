/** Hub 1 — Movies & Series: hero billboard, carousels, genre browse. */
import {
  h,
  append,
  icon,
  img,
  badge,
  uMark,
  skHero,
  skRow,
  skGrid,
  lazySection,
  carousel,
  posterCard,
  infiniteList,
  errorBox,
  specBadges,
  fmtDuration,
  myListButton,
  reduceMotion,
  type InfiniteListController,
  type PosterCardItem,
  type PosterCardOptions,
} from './ui';
import { getHomeFeed, getTrending, getCountry, getTitleDetail, filterCatalog } from './api';
import { watch } from './store';
import { openTitle, playTitle } from './routes';
import { setHero, setAmbient } from './nav';
import { isLite } from './net';
import type { BannerItem, PageController, TitleDetail, TitleSubject, WatchProgress } from './types';

const GENRES: readonly string[] = [
  'Action',
  'Adventure',
  'Animation',
  'Comedy',
  'Crime',
  'Drama',
  'Fantasy',
  'Horror',
  'Mystery',
  'Romance',
  'Sci-Fi',
  'Thriller',
];

const cardOpts = <T extends PosterCardItem>(extra: PosterCardOptions<T> = {}): PosterCardOptions<T> => ({
  onOpen: openTitle,
  onPlay: (t) => playTitle(t),
  ...extra,
});

export function renderMovies(): PageController {
  const page = h('div', { class: 'page' });
  const heroSlot = h('div', null, skHero());
  const rows = h('div', { class: 'rows' }, skRow({ count: 10 }), skRow({ count: 10 }));
  page.append(heroSlot, rows);
  let heroDestroy: (() => void) | null = null;
  let dead = false;
  setHero(true);

  void (async () => {
    try {
      const [home, trending, country] = await Promise.all([
        getHomeFeed(),
        getTrending(),
        getCountry().catch(() => ''),
      ]);
      if (dead) return;
      const picks = new Set(home.banners.map((b) => b.id));
      const heroItems: BannerItem[] = home.banners.length
        ? home.banners.slice(0, 6)
        : trending.slice(0, 5).map((t) => ({ id: t.id, image: t.still || t.trailerCover || t.cover, subject: t }));
      if (heroItems.length) {
        const hero = buildHero(heroItems);
        heroSlot.replaceChildren(hero.el);
        heroDestroy = hero.destroy;
      } else {
        heroSlot.remove();
        setHero(false);
        page.style.paddingTop = 'var(--bar-h)';
      }

      setAmbient(heroItems[0]?.image || trending[0]?.still || trending[0]?.cover || '', 'movies');
      const top10 = trending.slice(0, 10);
      const topIds = new Set(top10.map((t) => t.id));
      rows.replaceChildren();

      /* above the fold: first two rows mount immediately */
      const cont = watch.all();
      if (cont.length) rows.append(continueRow(cont));
      if (top10.length) {
        const r = carousel({
          title: 'Top 10 on UCPRO TV',
          auto: true,
          items: top10,
          renderCard: (t, i) => posterCard(t, cardOpts({ rank: i + 1, pick: picks.has(t.id) })),
        });
        rows.append(r);
      }
      if (trending.length) {
        rows.append(
          carousel({
            title: 'Trending Now',
            auto: true,
            sub: country ? `Region ${country}` : '',
            items: trending,
            renderCard: (t) =>
              posterCard(
                t,
                cardOpts({
                  ribbon: topIds.has(t.id) ? top10.findIndex((x) => x.id === t.id) + 1 : 0,
                  pick: picks.has(t.id),
                })
              ),
          })
        );
      }
      rows.append(genreRow());

      /* below the fold: lazy-mount 300px before entering the viewport */
      home.sections.forEach((sec) => {
        rows.append(
          lazySection({
            skeleton: skRow({ count: 10 }),
            eager: false,
            loader: async () =>
              carousel({
                title: sec.title,
                auto: true,
                items: sec.items,
                renderCard: (t) =>
                  posterCard(
                    t,
                    cardOpts({
                      ribbon: topIds.has(t.id) ? top10.findIndex((x) => x.id === t.id) + 1 : 0,
                      pick: picks.has(t.id),
                    })
                  ),
              }),
          })
        );
      });

      if (home.platforms.length) {
        rows.append(
          h(
            'section',
            { class: 'sec', style: { padding: '24px var(--pad) 0' } },
            h(
              'div',
              {
                class: 'muted',
                style: {
                  fontSize: '12px',
                  letterSpacing: '.12em',
                  textTransform: 'uppercase',
                  fontWeight: '800',
                  marginBottom: '10px',
                },
              },
              'Sourced from'
            ),
            h('div', { class: 'tagrow' }, home.platforms.slice(0, 12).map((p) => h('span', { class: 'tag' }, p)))
          )
        );
      }
    } catch (e) {
      heroSlot.replaceChildren();
      setHero(false);
      rows.replaceChildren(
        h(
          'div',
          { style: { paddingTop: 'calc(var(--bar-h) + 24px)' } },
          errorBox(e, () => {
            page.replaceWith(renderMovies().el);
          })
        )
      );
    }
  })();

  return {
    el: page,
    destroy() {
      dead = true;
      heroDestroy?.();
    },
  };
}

function continueRow(cont: WatchProgress[]): HTMLElement {
  const items = cont.map((w) => ({ ...w, kind: 'title' as const, subtitles: [] as string[], dubs: [] }));
  return carousel({
    title: 'Continue Watching',
    items,
    renderCard: (t) =>
      posterCard(t, {
        wide: true,
        progress: t.pos / t.dur,
        caption: t.type === 'series' ? `S${t.se || 1}:E${t.ep || 1}` : `${Math.max(1, Math.round((t.dur - t.pos) / 60))}m left`,
        onCard: (x) => playTitle(x, x.type === 'series' ? x.se : undefined, x.ep),
        onPlay: (x) => playTitle(x, x.type === 'series' ? x.se : undefined, x.ep),
        onOpen: openTitle,
      }),
  });
}

function genreLine(genres?: string[]): HTMLElement | null {
  if (!genres?.length) return null;
  const el = h('div', { class: 'genres' });
  genres.slice(0, 3).forEach((g, k) => {
    if (k) el.append(h('i', { 'aria-hidden': 'true' }, '•'));
    el.append(g);
  });
  return el;
}

function genreRow(): HTMLElement {
  return h(
    'section',
    { class: 'row', 'aria-label': 'Browse by genre' },
    h('div', { class: 'row-head' }, h('h2', null, 'Browse by genre')),
    h('div', { class: 'pills' }, GENRES.map((g) => h('a', { class: 'pill', href: `#/browse/${encodeURIComponent(g)}` }, g)))
  );
}

/* --------------------------------------------------------------- hero */

interface HeroController {
  el: HTMLElement;
  destroy: () => void;
}

function buildHero(items: BannerItem[]): HeroController {
  let i = 0;
  let hover = false;
  const bgs = items.map((b, n) => {
    const w = img(b.image || b.subject.cover, { alt: '', eager: n === 0, cls: 'slide' });
    w.style.cssText = 'position:absolute;inset:0;opacity:0;transition:opacity .7s ease';
    return w;
  });
  const bg = h('div', { class: 'bg' }, bgs);
  const copy = h('div', { class: 'copy' });
  const dots = h(
    'div',
    { class: 'dots', role: 'tablist', 'aria-label': 'Featured titles' },
    items.map((_, n) => h('button', { role: 'tab', 'aria-label': `Slide ${n + 1}`, onClick: () => show(n, true) }))
  );
  const el = h(
    'section',
    { class: 'hero', 'aria-roledescription': 'carousel', 'aria-label': 'Featured' },
    bg,
    copy,
    items.length > 1 ? dots : null
  );
  el.addEventListener('mouseenter', () => {
    hover = true;
  });
  el.addEventListener('mouseleave', () => {
    hover = false;
  });

  function show(n: number, user = false): void {
    i = (n + items.length) % items.length;
    bgs.forEach((b, k) => {
      b.style.opacity = k === i ? '1' : '0';
    });
    dots.querySelectorAll('button').forEach((d, k) => {
      d.classList.toggle('on', k === i);
      d.setAttribute('aria-selected', String(k === i));
    });
    const t = items[i].subject;
    renderCopy(t, null);
    const mine = i;
    /* slow link: skip the extra per-slide detail request (it only adds quality badges) */
    if (!isLite()) {
      getTitleDetail(t.id)
        .then((d) => {
          if (mine === i) renderCopy({ ...t, ...d, desc: d.desc || t.desc }, d);
        })
        .catch(() => {});
    }
    if (user) restart();
  }

  function renderCopy(t: TitleSubject, detail: TitleDetail | null): void {
    const specs = detail ? specBadges(detail) : [];
    const meta: Array<string | HTMLSpanElement> = [
      t.year,
      t.type === 'series' ? 'Series' : fmtDuration(t.duration),
      ...specs.map((s) => badge(s, 'b-outline hi')),
      t.genres?.[0],
    ].filter((x): x is string | HTMLSpanElement => Boolean(x));

    const metaEl = h('div', { class: 'meta' });
    meta.forEach((m, k) => {
      if (k) metaEl.append(h('span', { class: 'sep', 'aria-hidden': 'true' }, '•'));
      metaEl.append(m instanceof Node ? m : h('span', null, m));
    });
    if (t.rating) metaEl.append(h('span', { class: 'sep' }, '•'), badge(`★ ${t.rating}`, 'b-outline hi'));
    const syn = t.desc || (t.genres?.length ? `${t.type === 'series' ? 'A series' : 'A film'} • ${t.genres.join(', ')}` : '');
    copy.replaceChildren();
    append(copy, [
      h('div', { class: 'tagline' }, uMark('umark'), t.type === 'series' ? 'UCPRO SERIES' : 'UCPRO FILM'),
      h('h1', null, t.title),
      metaEl,
      genreLine(t.genres),
      syn ? h('p', { class: 'syn' }, syn) : null,
      h(
        'div',
        { class: 'actions' },
        h('button', { class: 'btn btn-white', onClick: () => playTitle(t) }, icon('play'), 'Play'),
        h('button', { class: 'btn btn-ghost info-btn', 'aria-label': 'More info', onClick: () => openTitle(t) }, icon('menu'), h('span', { class: 't' }, 'More Info')),
        myListButton(t, { label: true, round: false })
      ),
    ]);
  }

  let timer: ReturnType<typeof setInterval> | undefined;
  const restart = () => {
    clearInterval(timer);
    if (items.length > 1 && !reduceMotion()) {
      timer = setInterval(() => {
        if (!hover && !document.hidden) show(i + 1);
      }, 9000);
    }
  };
  show(0);
  restart();
  return { el, destroy: () => clearInterval(timer) };
}

/* ------------------------------------------------------- genre browse */

export function renderBrowse(genreParam?: string): PageController {
  const genre = decodeURIComponent(genreParam || 'Action');
  setHero(false);
  const page = h('div', { class: 'page' });
  const year = { v: '' };
  const years = ['', ...Array.from({ length: 8 }, (_, k) => String(new Date().getFullYear() - k))];
  const gridBox = h('div');
  const pills = h(
    'div',
    { class: 'pills' },
    years.map((y) =>
      h(
        'button',
        {
          class: `pill ${y === '' ? 'on' : ''}`,
          onClick: (e: MouseEvent) => {
            year.v = y;
            pills.querySelectorAll('.pill').forEach((p) => p.classList.toggle('on', p === e.currentTarget));
            load();
          },
        },
        y || 'All years'
      )
    )
  );
  const genrePills = h(
    'div',
    { class: 'pills' },
    GENRES.map((g) => h('a', { class: `pill red ${g === genre ? 'on' : ''}`, href: `#/browse/${encodeURIComponent(g)}` }, g))
  );
  page.append(
    h('div', { class: 'pagehead' }, h('h1', null, genre), h('p', null, 'Browse the catalog — loads more as you scroll.')),
    genrePills,
    h('div', { style: { height: '8px' } }),
    pills,
    h('div', { style: { height: '18px' } }),
    gridBox
  );

  let list: InfiniteListController | undefined;
  function load(): void {
    list?.destroy();
    const grid = h('div', { class: 'grid' });
    gridBox.replaceChildren(skGrid(12));
    const current = infiniteList({
      container: grid,
      loadPage: (p) => filterCatalog({ genre, year: year.v, page: p }),
      renderItem: (t) => posterCard(t, cardOpts()),
      emptyText: 'No titles match these filters.',
    });
    list = current;
    void current.next().finally(() => gridBox.replaceChildren(current.el));
  }
  load();
  return { el: page, destroy: () => list?.destroy() };
}
