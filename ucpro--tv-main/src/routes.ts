/** Hash router helpers + in-app navigation (history-aware overlays). */

type RouteListener = (path: string) => void;

const subs = new Set<RouteListener>();
let lastPath: string | null = null;

export function onRoute(fn: RouteListener): () => void {
  subs.add(fn);
  return () => {
    subs.delete(fn);
  };
}

export function currentPath(): string {
  return location.hash.replace(/^#/, '') || '/movies';
}

export function navigate(hash: string, { replace = false }: { replace?: boolean } = {}): void {
  if (!hash.startsWith('#')) hash = `#${hash}`;
  if (hash === location.hash) return;
  history[replace ? 'replaceState' : 'pushState']({ app: true }, '', hash);
  fire();
}

function fire(): void {
  const p = currentPath();
  if (p === lastPath) return; // popstate + hashchange both fire on manual edits
  lastPath = p;
  subs.forEach((fn) => fn(p));
}

export function initRouter(): void {
  addEventListener('popstate', fire);
  addEventListener('hashchange', fire);
  // Intercept in-app links so every navigation is a history entry we control.
  document.addEventListener('click', (e: MouseEvent) => {
    if (!(e.target instanceof Element)) return;
    const a = e.target.closest<HTMLAnchorElement>('a[href^="#/"]');
    if (!a || e.defaultPrevented || e.metaKey || e.ctrlKey || e.shiftKey || a.target === '_blank') return;
    e.preventDefault();
    const href = a.getAttribute('href');
    if (href) navigate(href);
  });
  fire();
}

/** Close a title/player/reader overlay: go back when we came from inside the app. */
export function closeOverlay(fallback = '#/movies'): void {
  const state = history.state as { app?: boolean } | null;
  if (state?.app) history.back();
  else navigate(fallback, { replace: true });
}

export const openTitle = (t: { id: string }): void => navigate(`#/title/${t.id}`);

export const playTitle = (t: { id: string }, se?: number, ep?: number): void =>
  navigate(`#/watch/${t.id}${se !== undefined ? `/${se}/${ep ?? 1}` : ''}`);

export const openMatch = (m: { id: string }): void => navigate(`#/football/match/${m.id}`);

export const openNovel = (n: { id: string }): void => navigate(`#/novel/${n.id}`);

export const readChapter = (novelId: string, chapterId: string): void =>
  navigate(`#/read/${novelId}/${chapterId}`);
