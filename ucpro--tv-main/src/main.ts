/** App bootstrap + route table. Pages cross-fade (180ms); overlays (title/player/reader) layer on top of the last page. */
import '../css/styles.css';
import { mountChrome, setActiveHub } from './nav';
import { initRouter, onRoute, navigate } from './routes';
import { renderMovies, renderBrowse } from './movies';
import { renderFootball, renderTheater } from './football';
import { renderNovels, renderNovel } from './novels';
import { renderLibrary, renderSearch } from './library';
import { mountTitle } from './title';
import { mountPlayer } from './player';
import { mountReader } from './reader';
import { initNet } from './net';
import { toast } from './ui';
import type {
  HubId,
  PageController,
  PlayerOverlayController,
  ReaderOverlayController,
  TitleOverlayController,
} from './types';

const main = document.getElementById('main')!;
let page: PageController | null = null;
let pageKey = '';
let title: TitleOverlayController | null = null;
let player: PlayerOverlayController | null = null;
let readerView: ReaderOverlayController | null = null;

function setPage(key: string, hub: HubId, build: () => PageController): void {
  if (key === pageKey && page) return;
  pageKey = key;
  page?.destroy?.();
  const next = build();
  main.replaceChildren(next.el);
  page = next;
  setActiveHub(hub);
  scrollTo(0, 0);
}

function route(path: string): void {
  const parts = path.split('/').filter(Boolean);
  const [a, b, c, d] = parts;
  const overlay = a === 'title' || a === 'watch' || a === 'read';

  /* overlays */
  if (a === 'title' && b) {
    if (!title || title.id !== b) {
      title?.destroy();
      title = mountTitle(b);
    }
  } else if (title) {
    title.destroy();
    title = null;
  }

  if (a === 'watch' && b) {
    const key = `${b}/${c || 0}/${d || 0}`;
    if (!player || player.key !== key) {
      player?.destroy();
      player = mountPlayer({ id: b, se: c ? +c : 0, ep: d ? +d : 0 });
      player.key = key;
    }
  } else if (player) {
    player.destroy();
    player = null;
  }

  if (a === 'read' && b && c) {
    if (readerView && readerView.novelId === b) {
      if (readerView.key !== `${b}/${c}`) {
        readerView.key = `${b}/${c}`;
        readerView.switchTo(c);
      }
    } else {
      readerView?.destroy();
      readerView = mountReader(b, c);
    }
  } else if (readerView) {
    readerView.destroy();
    readerView = null;
  }

  /* underlying page (stays mounted beneath overlays so Back restores scroll/state) */
  if (overlay) {
    if (!page) {
      if (a === 'read' && b) {
        setPage(`novel/${b}`, 'novels', () => renderNovel(b));
      } else {
        setPage('movies', 'movies', renderMovies);
      }
    }
    return;
  }

  switch (a) {
    case undefined:
    case 'movies':
      setPage('movies', 'movies', renderMovies);
      return;
    case 'browse':
      setPage(`browse/${b || ''}`, 'movies', () => renderBrowse(b));
      return;
    case 'football':
      if (b === 'match' && c) setPage(`match/${c}`, 'football', () => renderTheater(c));
      else setPage('football', 'football', renderFootball);
      return;
    case 'novels':
      setPage('novels', 'novels', renderNovels);
      return;
    case 'novel':
      if (b) setPage(`novel/${b}`, 'novels', () => renderNovel(b));
      else navigate('#/novels', { replace: true });
      return;
    case 'library':
      setPage('library', 'library', renderLibrary);
      return;
    case 'search':
      setPage(`search/${b || ''}`, 'library', () => renderSearch(b));
      return;
    default:
      navigate('#/movies', { replace: true });
  }
}

mountChrome();
onRoute((p) => {
  main.classList.remove('hub-fade');
  void main.offsetWidth;
  main.classList.add('hub-fade');
  route(p);
});
initRouter();
initNet();
requestAnimationFrame(() => setTimeout(() => document.getElementById('splash')?.classList.add('gone'), 250));

/* connection feedback */
addEventListener('offline', () => toast('You’re offline — showing saved content'));
addEventListener('online', () => toast('Back online'));

/* service worker: instant repeat visits + cached posters. Dev server keeps it off so edits always show. */
if ('serviceWorker' in navigator) {
  if (import.meta.env.PROD) {
    addEventListener('load', () => {
      navigator.serviceWorker.register('/sw.js').catch(() => {});
    });
  } else {
    navigator.serviceWorker
      .getRegistrations()
      .then((rs) => rs.forEach((r) => void r.unregister()))
      .catch(() => {});
    caches
      ?.keys?.()
      .then((ks) => ks.forEach((k) => void caches.delete(k)))
      .catch(() => {});
  }
}
