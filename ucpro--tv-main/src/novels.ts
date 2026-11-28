/** Hub 3 — Novels: library/discovery, novel overview with chapter list. */
import {
  h,
  icon,
  img,
  badge,
  carousel,
  lazySection,
  skRow,
  infiniteList,
  errorBox,
  myListButton,
  debounce,
  type InfiniteListController,
} from './ui';
import { ApiError, getNovelContentList, searchNovels, getNovelChapters, getNovelRecommendations, getCachedNovel } from './api';
import { reads, myList } from './store';
import { openNovel, readChapter } from './routes';
import { setHero, setAmbient } from './nav';
import type { MyListItem, Novel, NovelChapter, NovelStatus, PageController, ReadProgress } from './types';

const SUFFIX_MULT: Record<string, number> = { K: 1e3, M: 1e6, B: 1e9 };

function parseViews(s: string | undefined): number {
  const m = String(s || '').match(/([\d.]+)\s*([KMB])?/i);
  if (!m) return 0;
  return parseFloat(m[1]) * (SUFFIX_MULT[(m[2] || '').toUpperCase()] || 1);
}

export type NovelLike = Partial<Novel> & Pick<Novel, 'id' | 'title'>;

export function novelStatus(n: Pick<NovelLike, 'statusRaw'>): NovelStatus {
  const raw = n.statusRaw || '';
  if (/complet|finish|ended/i.test(raw)) return 'COMPLETED';
  if (/ongoing|serial|updat/i.test(raw)) return 'ONGOING';
  return '';
}

const isHot = (n: NovelLike): boolean => parseViews(n.views) >= 500_000;
const isTop = (n: NovelLike): boolean => (n.score || 0) >= 9.5;

export function novelCard(n: NovelLike, opts: { sub?: string } = {}): HTMLElement {
  const st = novelStatus(n);
  const corner = isTop(n) ? 'TOP RATED' : isHot(n) ? 'HOT' : '';
  const card = h(
    'article',
    { class: 'ncover', tabindex: '0', role: 'link', 'aria-label': n.title },
    h(
      'div',
      { style: { position: 'relative' } },
      img(n.cover || '', { cls: 'media', alt: n.title, fallback: n.title }),
      corner ? h('div', { class: 'corner-badge' }, badge(corner, 'b-red')) : null,
      n.updated && Date.now() - n.updated < 864e5
        ? h('div', { class: 'newch' }, h('span', { class: 'b b-newch' }, h('span', { class: 'reddot' }), 'NEW CH.'))
        : null,
      st ? h('div', { class: 'stat' }, badge(st, st === 'COMPLETED' ? 'b-white' : 'b-ongoing')) : null
    ),
    h('div', { class: 'ttl' }, n.title),
    n.author ? h('div', { class: 'au' }, n.author) : null,
    opts.sub ? h('div', { class: 'au' }, opts.sub) : null
  );
  const open = () => openNovel(n);
  card.addEventListener('click', open);
  card.addEventListener('keydown', (e: KeyboardEvent) => {
    if (e.key === 'Enter') open();
  });
  let t: ReturnType<typeof setTimeout> | undefined;
  card.addEventListener('mouseenter', () => {
    t = setTimeout(() => card.classList.add('hot'), 120);
  });
  card.addEventListener('mouseleave', () => {
    clearTimeout(t);
    card.classList.remove('hot');
  });
  return card;
}

/* ---------------------------------------------------------- discovery */

const SHELVES: ReadonlyArray<readonly [string, string]> = [
  ['Fantasy & Adventure', 'fantasy'],
  ['Romance', 'romance'],
  ['Action & Cultivation', 'cultivation'],
  ['Sci‑Fi & Games', 'game system'],
  ['Mystery & Thriller', 'mystery'],
];

export function renderNovels(): PageController {
  setHero(false);
  const page = h('div', { class: 'page' });
  const head = h(
    'div',
    { class: 'pagehead' },
    h('h1', null, 'Novels'),
    h('p', null, 'Read on any screen. Your place is saved on this device.')
  );
  const q = h('input', {
    class: 'field',
    type: 'search',
    placeholder: 'Search novels or authors',
    'aria-label': 'Search novels',
    style: { width: 'min(420px, 100%)', marginTop: '16px' },
  });
  const results = h('div');
  const body = h('div');
  head.append(q);
  page.append(head, h('div', { style: { height: '12px' } }), results, body);

  const cont = reads.all().filter((r): r is ReadProgress & { chapterId: string } => Boolean(r.chapterId));
  if (cont.length) {
    body.append(
      h(
        'section',
        { 'aria-label': 'Continue reading' },
        h('div', { class: 'row-head', style: { marginTop: '18px' } }, h('h2', null, 'Continue Reading')),
        h(
          'div',
          { class: 'cont-strip' },
          cont.map((r) => {
            const total = r.total || r.chapters || 0;
            const p = total ? Math.min(1, (r.seq || 1) / total) : 0;
            return h(
              'button',
              { class: 'contcard', onClick: () => readChapter(r.id, r.chapterId) },
              img(r.cover, { alt: r.title, fallback: r.title }),
              h(
                'div',
                { class: 'tx' },
                h('div', null, h('b', null, r.title), h('div', { class: 'muted', style: { fontSize: '12px', marginTop: '2px' } }, r.author || '')),
                h(
                  'div',
                  { class: 'pr' },
                  h('div', { class: 'pbar' }, h('i', { style: { '--p': p } })),
                  h('div', { class: 't' }, total ? `Ch. ${r.seq || 1} / ${total}` : `Ch. ${r.seq || 1}`)
                ),
                h('span', { class: 'btn btn-red btn-sm', style: { justifySelf: 'start' } }, 'Resume')
              )
            );
          })
        )
      )
    );
  }

  const catalog = h(
    'section',
    { 'aria-label': 'Popular novels' },
    h('div', { class: 'row-head', style: { marginTop: '28px' } }, h('h2', null, 'Popular right now'))
  );
  const grid = h('div', { class: 'grid', style: { '--gw': '112px' } });
  const list: InfiniteListController = infiniteList({
    container: grid,
    loadPage: async (p) => {
      const r = await getNovelContentList(52, p, 18);
      if (p === 1 && r.items[0]?.cover) setAmbient(r.items[0].cover, 'novels');
      return r;
    },
    renderItem: (n) => novelCard(n),
    emptyText: 'No novels found.',
  });
  catalog.append(list.el);
  body.append(catalog);
  setTimeout(() => void list.next(), 0);

  SHELVES.forEach(([title, term]) =>
    body.append(
      lazySection({
        skeleton: skRow({ count: 8 }),
        loader: async () => {
          const r = await searchNovels(term, 1, 14);
          if (!r.items.length) return null;
          return carousel({ title, items: r.items, renderCard: (n) => novelCard(n) });
        },
      })
    )
  );

  /* inline search */
  let sctl: AbortController | undefined;
  const run = debounce(async (term: string) => {
    sctl?.abort();
    sctl = new AbortController();
    results.replaceChildren(
      h(
        'div',
        { class: 'grid' },
        Array.from({ length: 6 }, () => h('div', { class: 'sk', style: { aspectRatio: '2/3' } }))
      )
    );
    try {
      const r = await searchNovels(term, 1, 24, sctl.signal);
      results.replaceChildren(
        r.items.length
          ? h('section', null, h('div', { class: 'row-head' }, h('h2', null, `Results for “${term}”`)), h('div', { class: 'grid' }, r.items.map((n) => novelCard(n))))
          : h('div', { class: 'empty' }, h('h3', null, `No novels match “${term}”`))
      );
    } catch (e) {
      if (!(e instanceof ApiError && e.aborted)) results.replaceChildren(errorBox(e));
    }
  }, 350);

  q.addEventListener('input', () => {
    const t = q.value.trim();
    body.hidden = Boolean(t);
    if (!t) {
      sctl?.abort();
      results.replaceChildren();
    } else {
      run(t);
    }
  });

  return {
    el: page,
    destroy() {
      list.destroy();
      sctl?.abort();
    },
  };
}

/* ------------------------------------------------------------ overview */

export function renderNovel(id: string): PageController {
  setHero(false);
  const page = h('div', { class: 'page' });
  const top = h('div');
  const chaptersBox = h(
    'section',
    { class: 'chapters' },
    h('div', { class: 'sk', style: { height: '24px', width: '200px', marginBottom: '16px' } }),
    ...Array.from({ length: 8 }, () => h('div', { class: 'sk', style: { height: '44px', marginBottom: '2px' } }))
  );
  const recBox = h('div');
  page.append(top, chaptersBox, recBox);

  let dead = false;
  let chapters: NovelChapter[] = [];
  let chapterIo: IntersectionObserver | null = null;
  const novel: Novel | ReadProgress | (MyListItem & { kind: 'novel' }) | null =
    getCachedNovel(id) ||
    reads.get(id) ||
    myList.all().find((x): x is MyListItem & { kind: 'novel' } => x.kind === 'novel' && x.id === id) ||
    null;

  const sk = () =>
    h(
      'div',
      { class: 'novel-hero' },
      h('div', { class: 'sk cv' }),
      h(
        'div',
        { class: 'info' },
        h('div', { class: 'sk', style: { height: '44px', width: '70%' } }),
        h('div', { class: 'sk', style: { height: '14px', width: '90%' } }),
        h('div', { class: 'sk', style: { height: '14px', width: '80%' } })
      )
    );

  function drawHero(): void {
    const n: NovelLike = novel || { id, title: 'Novel', cover: '', tags: [], genres: [] };
    const prog = reads.get(id);
    const latest = chapters[chapters.length - 1];
    const fresh = Boolean(latest && latest.updated && Date.now() - latest.updated < 864e5);
    const st = novelStatus(n);
    const firstId = chapters[0]?.id;
    const startBtn = h(
      'button',
      {
        class: 'btn btn-red',
        disabled: !chapters.length,
        onClick: () => {
          const cid = prog?.chapterId || firstId;
          if (cid) readChapter(id, cid);
        },
      },
      icon('book'),
      prog?.chapterId ? `Resume Ch. ${prog.seq || 1}` : 'Start Reading'
    );
    const syn = h('p', { class: 'syn' }, n.summary || 'No synopsis available.');
    const more =
      n.summary && n.summary.length > 320
        ? h(
            'button',
            {
              class: 'btn btn-dark btn-sm',
              style: { justifySelf: 'start' },
              onClick: (e: MouseEvent) => {
                syn.classList.toggle('full');
                (e.currentTarget as HTMLElement).textContent = syn.classList.contains('full') ? 'Show less' : 'Read more';
              },
            },
            'Read more'
          )
        : null;

    top.replaceChildren(
      h(
        'section',
        { class: 'novel-hero' },
        img(n.cover || '', { cls: 'cv', alt: n.title, eager: true, fallback: n.title }),
        h(
          'div',
          { class: 'info' },
          h(
            'div',
            { style: { display: 'flex', gap: '6px', flexWrap: 'wrap', alignItems: 'center' } },
            isTop(n) ? badge('TOP RATED', 'b-red') : null,
            isHot(n) ? badge('HOT', 'b-red') : null,
            st ? badge(st, st === 'COMPLETED' ? 'b-white' : 'b-ongoing') : null,
            fresh ? h('span', { class: 'b b-newch' }, h('span', { class: 'reddot' }), 'NEW CH.') : null
          ),
          h('h1', null, n.title),
          n.author ? h('div', { class: 'muted' }, 'by ', h('b', { style: { color: '#fff' } }, n.author)) : null,
          h(
            'div',
            { class: 'stats' },
            n.score ? h('div', null, h('b', null, `★ ${n.score}`), 'Rating') : null,
            n.views ? h('div', null, h('b', null, n.views), 'Views') : null,
            chapters.length || n.chapters ? h('div', null, h('b', null, String(chapters.length || n.chapters)), 'Chapters') : null,
            n.words ? h('div', null, h('b', null, n.words), 'Words') : null
          ),
          syn,
          more,
          h('div', { class: 'tagrow' }, [...(n.genres || []), ...(n.tags || [])].slice(0, 10).map((t) => h('span', { class: 'tag' }, t))),
          h(
            'div',
            { style: { display: 'flex', gap: '10px', flexWrap: 'wrap' } },
            startBtn,
            novel ? myListButton({ ...novel, kind: 'novel', cover: novel.cover || '' }, { label: true, round: false }) : null
          )
        )
      )
    );
  }

  /* chapter list: client search + sort, sentinel-paginated in slices (handles 500+ chapters) */
  function drawChapters(): void {
    let order: 'ASC' | 'DESC' = 'ASC';
    let term = '';
    const prog = () => reads.get(id);
    const list = h('div', { class: 'clist' });
    const sentinel = h('div', { class: 'sentinel' });
    const countEl = h('span', { class: 'muted' });
    let view: NovelChapter[] = [];
    let shown = 0;
    const SLICE = 80;

    const compute = () => {
      const t = term.toLowerCase();
      view = chapters.filter((c) => !t || c.title.toLowerCase().includes(t) || String(c.seq) === t);
      if (order === 'DESC') view = view.slice().reverse();
      shown = 0;
      list.replaceChildren();
      more();
      countEl.textContent = `${view.length} chapter${view.length === 1 ? '' : 's'}`;
    };

    function more(): void {
      const frag = document.createDocumentFragment();
      const cur = prog();
      view.slice(shown, shown + SLICE).forEach((c) => {
        const read = reads.isRead(id, c.id);
        frag.append(
          h(
            'button',
            { class: `crow ${read ? 'read' : ''} ${cur?.chapterId === c.id ? 'cur' : ''}`, onClick: () => readChapter(id, c.id) },
            h('span', { class: 'n' }, String(c.seq)),
            h('span', { class: 't' }, c.title.replace(/^chapter\s*\d+\s*[:\-–]?\s*/i, '') || c.title),
            read ? h('span', { class: 'chk' }, icon('check')) : null
          )
        );
      });
      shown += SLICE;
      list.append(frag);
    }

    chapterIo?.disconnect();
    chapterIo = new IntersectionObserver(
      (es) => {
        if (es.some((e) => e.isIntersecting) && shown < view.length) more();
      },
      { rootMargin: '600px' }
    );
    chapterIo.observe(sentinel);

    const search = h('input', { class: 'field', type: 'search', placeholder: 'Search chapters', 'aria-label': 'Search chapters' });
    search.addEventListener(
      'input',
      debounce(() => {
        term = search.value.trim();
        compute();
      }, 200)
    );
    const sortLabel = h('span', null, 'Oldest first');
    const sort = h(
      'button',
      {
        class: 'btn btn-dark btn-sm',
        onClick: () => {
          order = order === 'ASC' ? 'DESC' : 'ASC';
          sortLabel.textContent = order === 'ASC' ? 'Oldest first' : 'Newest first';
          compute();
        },
      },
      icon('menu'),
      sortLabel
    );
    chaptersBox.replaceChildren(
      h('div', { class: 'chead' }, h('h2', null, 'Chapters'), countEl, search, sort),
      chapters.length ? list : h('div', { class: 'empty' }, h('h3', null, 'No chapters yet')),
      sentinel
    );
    compute();
  }

  top.append(sk());
  getNovelChapters(id)
    .then((c) => {
      if (dead) return;
      chapters = c;
      drawHero();
      drawChapters();
    })
    .catch((e) => {
      if (dead) return;
      drawHero();
      chaptersBox.replaceChildren(errorBox(e, () => location.reload()));
    });
  if (novel) drawHero();

  recBox.append(
    lazySection({
      skeleton: skRow({ count: 8 }),
      loader: async () => {
        const r = await getNovelRecommendations(id);
        const items = r.items.filter((x) => x.id !== id);
        if (!items.length) return null;
        return h('div', { style: { paddingBottom: '80px' } }, carousel({ title: 'You might also like', items, renderCard: (n) => novelCard(n) }));
      },
    })
  );

  return {
    el: page,
    destroy() {
      dead = true;
      chapterIo?.disconnect();
    },
  };
}
