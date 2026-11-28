/** Library (My List + progress) and full search results page. */
import { h, icon, infiniteList, posterCard, carousel } from './ui';
import { searchTitles, searchNovels, getLiveMatches, getMatches } from './api';
import { myList, watch, reads } from './store';
import { novelCard } from './novels';
import { openTitle, playTitle, openMatch } from './routes';
import { setHero } from './nav';
import type { Match, MyListItem, PageController } from './types';

export function renderLibrary(): PageController {
  setHero(false);
  const page = h('div', { class: 'page' });
  const items = myList.all();
  const titles = items.filter((i): i is MyListItem & { kind: 'title' } => i.kind === 'title');
  const novels = items.filter((i): i is MyListItem & { kind: 'novel' } => i.kind === 'novel');

  page.append(h('div', { class: 'pagehead' }, h('h1', null, 'Library'), h('p', null, 'Your list and progress are stored on this device.')));
  const q = h('input', { type: 'search', placeholder: 'Search movies, matches and novels', 'aria-label': 'Search' });
  const box = h(
    'form',
    {
      class: 'searchbox',
      onSubmit: (e: SubmitEvent) => {
        e.preventDefault();
        if (q.value.trim()) location.hash = `#/search/${encodeURIComponent(q.value.trim())}`;
      },
    },
    icon('search'),
    q
  );
  page.append(box);

  const cw = watch.all();
  if (cw.length) {
    page.append(
      h(
        'div',
        { style: { marginTop: '28px' } },
        carousel({
          title: 'Continue Watching',
          items: cw,
          renderCard: (t) =>
            posterCard(
              { ...t, kind: 'title', subtitles: [], dubs: [] },
              {
                wide: true,
                progress: t.pos / t.dur,
                caption: t.type === 'series' ? `S${t.se || 1}:E${t.ep || 1}` : '',
                onCard: (x) => playTitle(x, x.type === 'series' ? x.se : undefined, x.ep),
                onPlay: (x) => playTitle(x, x.type === 'series' ? x.se : undefined, x.ep),
                onOpen: openTitle,
              }
            ),
        })
      )
    );
  }

  page.append(h('div', { class: 'libhead' }, h('h2', null, 'My List'), h('span', { class: 'muted' }, `${items.length} saved`)));
  if (!items.length) {
    page.append(h('div', { class: 'empty' }, h('h3', null, 'Nothing saved yet'), h('p', null, 'Tap + on any title or novel to keep it here.')));
  }
  if (titles.length) {
    page.append(
      h(
        'div',
        { class: 'grid' },
        titles.map((t) => posterCard({ ...t, subtitles: [], dubs: [] }, { onOpen: openTitle, onPlay: (x) => playTitle(x) }))
      )
    );
  }
  if (novels.length) {
    page.append(
      h('div', { class: 'libhead' }, h('h2', null, 'Novels')),
      h('div', { class: 'grid' }, novels.map((n) => novelCard(n)))
    );
  }
  const rd = reads.all().filter((r) => r.chapterId && !novels.find((n) => n.id === r.id));
  if (rd.length) {
    page.append(
      h('div', { class: 'libhead' }, h('h2', null, 'Reading history')),
      h('div', { class: 'grid' }, rd.map((n) => novelCard({ ...n, kind: 'novel' }, { sub: `Ch. ${n.seq || 1}` })))
    );
  }
  page.append(h('div', { style: { height: '80px' } }));
  return { el: page, destroy() {} };
}

export function renderSearch(termParam?: string): PageController {
  const term = decodeURIComponent(termParam || '');
  setHero(false);
  const page = h('div', { class: 'page' });
  page.append(h('div', { class: 'pagehead' }, h('h1', null, `“${term}”`), h('p', null, 'Movies & series, live football and novels.')));
  const sec = h('div');
  page.append(sec);

  let dead = false;
  const titleGrid = h('div', { class: 'grid' });
  const list = infiniteList({
    container: titleGrid,
    loadPage: (p) => searchTitles(term, p),
    renderItem: (t) => posterCard(t, { onOpen: openTitle, onPlay: (x) => playTitle(x) }),
    emptyText: 'No movies or series found.',
  });
  sec.append(h('div', { class: 'libhead' }, h('h2', null, 'Movies & Series')), list.el);
  setTimeout(() => void list.next(), 0);

  Promise.allSettled([
    searchNovels(term, 1, 12),
    Promise.all([
      getLiveMatches().catch((): Match[] => []),
      getMatches({ perPage: 40 })
        .then((r) => r.items)
        .catch((): Match[] => []),
    ]),
  ]).then(([n, m]) => {
    if (dead) return;
    const n1 = n.status === 'fulfilled' ? n.value.items : [];
    const seen = new Set<string>();
    const all: Match[] = [];
    if (m.status === 'fulfilled') {
      for (const x of m.value.flat()) {
        if (!seen.has(x.id)) {
          seen.add(x.id);
          all.push(x);
        }
      }
    }
    const t = term.toLowerCase();
    const ms = all.filter((x) => `${x.home.name} ${x.away.name} ${x.league}`.toLowerCase().includes(t));
    if (ms.length) {
      page.insertBefore(
        h(
          'div',
          null,
          h('div', { class: 'libhead' }, h('h2', null, 'Live Football')),
          h(
            'div',
            { class: 'other', style: { padding: '0 var(--pad)', maxWidth: '640px' } },
            ms.slice(0, 6).map((x) =>
              h(
                'button',
                { class: 'orow', onClick: () => openMatch(x) },
                h('span', { class: 'tn' }, x.home.name),
                h('span', { class: 'sc' }, x.state === 'upcoming' ? 'vs' : `${x.home.score ?? 0}–${x.away.score ?? 0}`),
                h('span', { class: 'tn r' }, x.away.name),
                h('span', { class: 'm' }, h('span', { class: 'lg' }, x.league))
              )
            )
          )
        ),
        sec
      );
    }
    if (n1.length) {
      page.append(
        h('div', { class: 'libhead' }, h('h2', null, 'Novels')),
        h('div', { class: 'grid', style: { paddingBottom: '80px' } }, n1.map((x) => novelCard(x)))
      );
    }
  });

  return {
    el: page,
    destroy() {
      dead = true;
      list.destroy();
    },
  };
}
