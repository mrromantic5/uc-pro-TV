/** Distraction-free novel reader with appearance + chapter drawers and N+1 prefetch. */
import { h, icon, skReader, errorBox, debounce } from './ui';
import { getChapterContent, getNovelChapters, getCachedNovel, prefetchChapter } from './api';
import { reads, reader as prefs, myList, type ReadNovelInput } from './store';
import { closeOverlay, navigate } from './routes';
import type { ChapterContent, MyListItem, NovelChapter, ReaderOverlayController, ReaderPrefs } from './types';

export function mountReader(novelId: string, initialChapterId: string): ReaderOverlayController {
  let chapterId = initialChapterId;
  const layer = document.getElementById('layer-reader')!;
  const root = h('div', { class: 'reader', role: 'dialog', 'aria-modal': 'true', 'aria-label': 'Reader' });
  layer.replaceChildren(root);
  document.body.classList.add('no-scroll');
  requestAnimationFrame(() => root.classList.add('show'));

  const novel: ReadNovelInput =
    getCachedNovel(novelId) ||
    reads.get(novelId) ||
    myList.all().find((x): x is MyListItem & { kind: 'novel' } => x.kind === 'novel' && x.id === novelId) || {
      id: novelId,
      title: 'Novel',
      chapters: 0,
    };

  let dead = false;
  let chapters: NovelChapter[] = [];
  let idx = -1;
  let chapter: ChapterContent | null = null;
  let prefetched = false;
  let marked = false;
  let lastY = 0;

  const prog = h('i');
  const progBar = h('div', { class: 'rprog' }, prog);
  const titleB = h('b', null, novel.title);
  const titleS = h('span', null, '');
  const back = h('button', { class: 'icon-btn', 'aria-label': 'Close reader', onClick: () => closeOverlay(`#/novel/${novelId}`) }, icon('left'));
  const tocBtn = h('button', { class: 'icon-btn', 'aria-label': 'Chapters', title: 'Chapters', onClick: () => openDrawer('toc') }, icon('menu'));
  const aaBtn = h('button', { class: 'icon-btn', 'aria-label': 'Appearance', title: 'Appearance', onClick: () => openDrawer('look') }, icon('aa'));
  const topBar = h('div', { class: 'rbar top' }, back, h('div', { class: 'ttl' }, titleB, titleS), tocBtn, aaBtn);
  const prevBtn = h('button', { class: 'btn btn-dark', onClick: () => go(idx - 1) }, icon('left'), 'Prev');
  const nextBtn = h('button', { class: 'btn btn-red', onClick: () => go(idx + 1) }, 'Next', icon('right'));
  const mid = h('div', { class: 'mid' });
  const botBar = h('div', { class: 'rbar bot' }, prevBtn, mid, nextBtn);
  const col = h('article', { class: 'rcol' }, skReader());
  const drawer = h('div', { class: 'rdrawer' });
  root.append(progBar, topBar, col, botBar, drawer);

  /* ---------- appearance ---------- */
  function applyPrefs(): void {
    const p = prefs.get();
    root.dataset.theme = p.theme === 'oled' || p.theme === 'paper' ? p.theme : 'obsidian';
    root.dataset.font = p.font;
    root.style.setProperty('--r-size', `${p.size}px`);
    root.style.setProperty('--r-lh', String(p.lh));
  }
  applyPrefs();

  /* ---------- chrome auto-hide ---------- */
  const setChrome = (show: boolean) => root.classList.toggle('chrome-off', !show);

  const saveScroll = debounce(() => {
    if (chapter) {
      const max = root.scrollHeight - root.clientHeight;
      reads.save(novel, {
        chapterId: chapter.id,
        seq: chapter.seq || chapters[idx]?.seq,
        scroll: max > 0 ? root.scrollTop / max : 0,
      });
    }
  }, 600);

  function onScroll(): void {
    const y = root.scrollTop;
    const max = root.scrollHeight - root.clientHeight;
    prog.style.transform = `scaleX(${max > 0 ? Math.min(1, y / max) : 0})`;
    if (Math.abs(y - lastY) > 8) {
      setChrome(y < lastY || y < 80);
      lastY = y;
    }
    const ratio = max > 0 ? y / max : 1;
    if (!prefetched && ratio > 0.7 && idx >= 0 && chapters[idx + 1]) {
      prefetched = true;
      prefetchChapter(chapters[idx + 1].id);
    }
    if (!marked && ratio > 0.92 && chapter) {
      marked = true;
      reads.save(novel, { markRead: chapter.id });
    }
    saveScroll();
  }

  root.addEventListener('scroll', onScroll, { passive: true });
  col.addEventListener('click', (e: MouseEvent) => {
    if (!(e.target instanceof Element) || !e.target.closest('button, a')) {
      setChrome(root.classList.contains('chrome-off'));
    }
  });

  /* ---------- drawers ---------- */
  function closeDrawer(): void {
    drawer.classList.remove('open');
  }

  function openDrawer(kind: 'toc' | 'look'): void {
    const panel = h('div', { class: 'panel', role: 'dialog', 'aria-label': kind === 'toc' ? 'Chapters' : 'Appearance' });
    panel.append(
      h('div', { class: 'ph-head' }, h('h3', null, kind === 'toc' ? 'Chapters' : 'Appearance'), h('button', { class: 'icon-btn', 'aria-label': 'Close', onClick: closeDrawer }, icon('x')))
    );
    panel.append(kind === 'toc' ? tocPanel() : lookPanel());
    drawer.replaceChildren(h('div', { class: 'scrim', onClick: closeDrawer }), panel);
    requestAnimationFrame(() => drawer.classList.add('open'));
  }

  function lookPanel(): HTMLDivElement {
    const p = prefs.get();
    const row = (label: string, valEl: HTMLElement, ctl: HTMLElement) => h('div', null, h('label', { class: 'l' }, label, valEl), ctl);
    const sizeV = h('span', null, `${p.size}px`);
    const lhV = h('span', null, String(p.lh));
    const size = h('input', { type: 'range', min: '15', max: '30', step: '1', value: p.size, 'aria-label': 'Font size' });
    size.addEventListener('input', () => {
      prefs.set({ size: +size.value });
      sizeV.textContent = `${size.value}px`;
      applyPrefs();
    });
    const lh = h('input', { type: 'range', min: '1.3', max: '2.2', step: '0.05', value: p.lh, 'aria-label': 'Line height' });
    lh.addEventListener('input', () => {
      prefs.set({ lh: +lh.value });
      lhV.textContent = (+lh.value).toFixed(2);
      applyPrefs();
    });

    type SegOpt<V extends string> = readonly [V, string] | readonly [V, string, readonly [string, string]];
    const makeSeg = <K extends 'font' | 'theme'>(
      key: K,
      opts: readonly SegOpt<ReaderPrefs[K]>[]
    ): HTMLDivElement => {
      const w = h('div', { class: 'seg' });
      const draw = () =>
        w.replaceChildren(
          ...opts.map(([v, l, sw]) =>
            h(
              'button',
              {
                class: prefs.get()[key] === v ? 'on' : '',
                'aria-pressed': String(prefs.get()[key] === v),
                onClick: () => {
                  prefs.set({ [key]: v } as Partial<ReaderPrefs>);
                  applyPrefs();
                  draw();
                },
              },
              sw ? [h('span', { class: 'sw', style: { background: sw[0], color: sw[1] } }, 'Aa'), l] : l
            )
          )
        );
      draw();
      return w;
    };

    const themes = makeSeg('theme', [
      ['obsidian', 'Obsidian', ['#0A0A0A', '#E6E6E6']],
      ['oled', 'OLED', ['#000', '#E6E6E6']],
      ['paper', 'Paper', ['#FAFAFA', '#1a1a1a']],
    ]);
    themes.classList.add('themes');

    const fonts = makeSeg('font', [
      ['serif', 'Serif'],
      ['sans', 'Sans'],
    ]);

    return h('div', { class: 'pbody' }, row('Font size', sizeV, size), row('Line height', lhV, lh), row('Typeface', h('span'), fonts), row('Theme', h('span'), themes));
  }

  function tocPanel(): HTMLDivElement {
    const list = h('div', { class: 'cdrawer-list' });
    const search = h('input', { class: 'field', type: 'search', placeholder: 'Jump to chapter…', 'aria-label': 'Search chapters' });
    let view = chapters;
    let shown = 0;
    const sentinel = h('div', { class: 'sentinel' });
    const more = () => {
      const frag = document.createDocumentFragment();
      view.slice(shown, shown + 100).forEach((c) =>
        frag.append(
          h(
            'button',
            {
              class: `crow ${reads.isRead(novelId, c.id) ? 'read' : ''} ${chapter?.id === c.id ? 'cur' : ''}`,
              style: { color: 'inherit' },
              onClick: () => {
                closeDrawer();
                go(chapters.indexOf(c));
              },
            },
            h('span', { class: 'n' }, String(c.seq)),
            h('span', { class: 't' }, c.title)
          )
        )
      );
      shown += 100;
      list.insertBefore(frag, sentinel);
    };
    const io = new IntersectionObserver(
      (es) => {
        if (es.some((e) => e.isIntersecting) && shown < view.length) more();
      },
      { root: list, rootMargin: '400px' }
    );
    list.append(sentinel);
    more();
    io.observe(sentinel);
    search.addEventListener(
      'input',
      debounce(() => {
        const t = search.value.trim().toLowerCase();
        view = chapters.filter((c) => !t || c.title.toLowerCase().includes(t) || String(c.seq) === t);
        [...list.querySelectorAll('.crow')].forEach((n) => n.remove());
        shown = 0;
        more();
      }, 200)
    );
    queueMicrotask(() => list.querySelector('.cur')?.scrollIntoView({ block: 'center' }));
    return h('div', { style: { display: 'flex', flexDirection: 'column', minHeight: 0, flex: 1 } }, search, list);
  }

  /* ---------- chapter loading ---------- */
  function go(i: number): void {
    if (i < 0 || i >= chapters.length) return;
    navigate(`#/read/${novelId}/${chapters[i].id}`, { replace: true });
  }

  async function load(): Promise<void> {
    col.replaceChildren(skReader());
    root.scrollTop = 0;
    prog.style.transform = 'scaleX(0)';
    prefetched = false;
    marked = false;
    try {
      const [ch, list] = await Promise.all([
        getChapterContent(chapterId),
        chapters.length ? Promise.resolve(chapters) : getNovelChapters(novelId).catch((): NovelChapter[] => []),
      ]);
      if (dead) return;
      chapters = list;
      chapter = ch;
      idx = chapters.findIndex((c) => c.id === chapterId);
      const seq = ch.seq || chapters[idx]?.seq || 0;
      const total = novel.chapters || chapters.length;
      titleS.textContent = ch.title || `Chapter ${seq}`;
      mid.textContent = total ? `${seq} / ${total}` : '';
      prevBtn.disabled = idx <= 0;
      nextBtn.disabled = idx < 0 || idx >= chapters.length - 1;
      const paras = ch.paragraphs.length ? ch.paragraphs : ['This chapter has no text yet.'];
      col.replaceChildren(
        h('div', { class: 'kicker' }, novel.title),
        h('h1', null, ch.title || `Chapter ${seq}`),
        ...paras.map((p) => h('p', null, p)),
        h(
          'div',
          { class: 'end' },
          h('span', null, idx >= 0 && idx < chapters.length - 1 ? 'End of chapter' : 'You’re up to date'),
          idx >= 0 && idx < chapters.length - 1 ? h('button', { class: 'btn btn-red', onClick: () => go(idx + 1) }, 'Next chapter', icon('right')) : null
        )
      );
      reads.save(novel, { chapterId: ch.id, seq, scroll: 0 });
      const saved = reads.get(novelId);
      if (saved?.chapterId === ch.id && (saved.scroll || 0) > 0.02 && saved.resumed !== ch.id) {
        requestAnimationFrame(() => {
          root.scrollTop = (saved.scroll || 0) * (root.scrollHeight - root.clientHeight);
        });
      }
      setChrome(true);
      onScroll();
      if (root.scrollHeight <= root.clientHeight + 40) {
        if (chapters[idx + 1]) prefetchChapter(chapters[idx + 1].id);
        reads.save(novel, { markRead: ch.id });
      }
    } catch (e) {
      if (dead) return;
      col.replaceChildren(errorBox(e, () => void load()));
    }
  }

  const onKey = (e: KeyboardEvent) => {
    const inInput = e.target instanceof Element && Boolean(e.target.closest('input'));
    if (e.key === 'Escape') {
      if (drawer.classList.contains('open')) closeDrawer();
      else closeOverlay(`#/novel/${novelId}`);
    } else if (e.key === 'ArrowRight' && !inInput) {
      go(idx + 1);
    } else if (e.key === 'ArrowLeft' && !inInput) {
      go(idx - 1);
    }
  };
  document.addEventListener('keydown', onKey);
  void load();

  return {
    key: `${novelId}/${chapterId}`,
    novelId,
    switchTo(cid: string) {
      chapterId = cid;
      void load();
    },
    destroy() {
      dead = true;
      saveScroll.cancel();
      document.removeEventListener('keydown', onKey);
      root.classList.remove('show');
      setTimeout(() => {
        if (layer.firstChild === root) layer.replaceChildren();
      }, 200);
      if (!document.getElementById('layer-modal')?.firstChild) document.body.classList.remove('no-scroll');
    },
  };
}
