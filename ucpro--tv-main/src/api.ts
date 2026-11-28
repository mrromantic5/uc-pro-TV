/**
 * UCPRO TV — data layer (TypeScript).
 *
 * One module for all three OmegaTech services (MovieBox-Pro, Sport, Novel).
 * - All JSON path quirks (data.data.items, data.subjectList, results, …) are
 *   normalised HERE so UI code only ever sees clean typed arrays/objects.
 * - Requests are cached (TTL), de-duplicated while in flight, throttled to a
 *   small concurrency window (fair-use policy), time-limited and retried once.
 * - Signed URLs (HLS / download links) are NEVER cached.
 *
 * The API does not send CORS headers, so the browser talks to a same-origin
 * `/api/*` path which the Vite dev server, server.ts, or Vercel forwards to
 * https://api.omegatech.app. Override with window.UCPRO_API_BASE.
 */
import { isLite } from './net';
import type {
  BannerItem,
  CastMember,
  ChapterContent,
  DownloadLinks,
  DownloadLinksParams,
  DownloadQuality,
  DubOption,
  FilterCatalogParams,
  HomeFeed,
  HomeSection,
  League,
  Match,
  MatchDetailResponse,
  MatchesQueryParams,
  MatchState,
  MatchStatEntry,
  MatchStreamResponse,
  MatchTeam,
  Novel,
  NovelChapter,
  PaginatedResult,
  RawStreamMatch,
  RequestOptions,
  SeasonInfo,
  SportFeeds,
  SportHighlight,
  SportNewsItem,
  StaffProfile,
  StaffRelatedResponse,
  StreamSource,
  SubtitleTrack,
  TitleDetail,
  TitleSubject,
} from './types';

type RawObj = Record<string, unknown>;
type QueryParams = Record<string, string | number | boolean | null | undefined>;

/* Persistent (localStorage) copy of cacheable GETs: instant repeat visits, and a fallback when the network fails. */
const LS_PREFIX = 'ucpro:c:';
const LS_MAX_BYTES = 350_000;
const LITE_MAX_AGE = 30 * 60_000;
/* live data (scores, live lists: ttl < 1 min) is never persisted or served stale */
const PERSIST_MIN_TTL = 60_000;

interface Stored {
  t: number;
  value: RawObj;
}

function lsGet(url: string): Stored | null {
  try {
    const s = localStorage.getItem(LS_PREFIX + url);
    return s ? (JSON.parse(s) as Stored) : null;
  } catch {
    return null;
  }
}

function lsPrune(): void {
  try {
    const rows: Array<{ k: string; t: number }> = [];
    for (let i = 0; i < localStorage.length; i++) {
      const k = localStorage.key(i);
      if (!k || !k.startsWith(LS_PREFIX)) continue;
      let t = 0;
      try {
        t = (JSON.parse(localStorage.getItem(k) || '{}') as Stored).t || 0;
      } catch {
        /* corrupt entry: oldest */
      }
      rows.push({ k, t });
    }
    rows.sort((a, b) => a.t - b.t);
    rows.slice(0, Math.max(4, Math.ceil(rows.length / 2))).forEach((r) => localStorage.removeItem(r.k));
  } catch {
    /* storage unavailable */
  }
}

function lsSet(url: string, value: RawObj): void {
  try {
    const json = JSON.stringify({ t: Date.now(), value } satisfies Stored);
    if (json.length > LS_MAX_BYTES) return;
    try {
      localStorage.setItem(LS_PREFIX + url, json);
    } catch {
      lsPrune();
      localStorage.setItem(LS_PREFIX + url, json);
    }
  } catch {
    /* quota / private mode: ignore */
  }
}

const ROOT: string = (typeof window !== 'undefined' && window.UCPRO_API_BASE) || '/api';
const MOVIE = `${ROOT}/movie/MovieBox-pro`;
const SPORT = `${ROOT}/Sport/Sport`;
const SPORT_BASE = `${ROOT}/Sport`;
const NOVEL = `${ROOT}/Novel/novel`;

/* ------------------------------------------------------------------ core */

interface CacheEntry {
  t: number;
  ttl: number;
  value: RawObj;
}

interface QueueItem {
  task: () => Promise<RawObj>;
  resolve: (value: RawObj) => void;
  reject: (reason?: unknown) => void;
}

const cache = new Map<string, CacheEntry>();
const inflight = new Map<string, Promise<RawObj>>();
const MAX_CONCURRENT = 4;
let active = 0;
const queue: QueueItem[] = [];

function schedule(task: () => Promise<RawObj>): Promise<RawObj> {
  return new Promise<RawObj>((resolve, reject) => {
    queue.push({ task, resolve, reject });
    pump();
  });
}

function pump(): void {
  while (active < MAX_CONCURRENT && queue.length) {
    const next = queue.shift();
    if (!next) break;
    active++;
    next
      .task()
      .then(next.resolve, next.reject)
      .finally(() => {
        active--;
        pump();
      });
  }
}

export interface ApiErrorOptions {
  status?: number;
  aborted?: boolean;
  network?: boolean;
  invalid?: boolean;
  vercelNotFound?: boolean;
}

export class ApiError extends Error {
  status?: number;
  aborted?: boolean;
  network?: boolean;
  invalid?: boolean;
  vercelNotFound?: boolean;

  constructor(message: string, opts: ApiErrorOptions = {}) {
    super(message);
    this.name = 'ApiError';
    this.status = opts.status;
    this.aborted = opts.aborted;
    this.network = opts.network;
    this.invalid = opts.invalid;
    this.vercelNotFound = opts.vercelNotFound;
  }
}

function qs(params: QueryParams): string {
  const q = new URLSearchParams();
  for (const [k, v] of Object.entries(params)) {
    if (v !== undefined && v !== null && v !== '') q.append(k, String(v));
  }
  return q.toString();
}

const DIRECT = 'https://api.omegatech.app/api';

/* Public CORS relays: ONLY for local previews (Live Server / file). Never used on a deployed site,
   where the /api serverless function is the proxy and its real error must be shown instead. */
const RELAYS: ReadonlyArray<(u: string) => string> = [
  (u) => `https://api.allorigins.win/raw?url=${encodeURIComponent(u)}`,
  (u) => `https://api.codetabs.com/v1/proxy?quest=${encodeURIComponent(u)}`,
];

const isLocal =
  typeof location === 'undefined' ||
  /^(localhost|127\.|192\.168\.|10\.|\[::1\])/.test(location.hostname) ||
  location.protocol === 'file:';

let mode: 'proxy' | 'direct' | 'relay' = 'proxy';
let relayIdx = 0;

function isDeadError(e: unknown): boolean {
  if (!(e instanceof ApiError)) return false;
  if (e.aborted) return false;
  return Boolean(
    e.network ||
      e.invalid ||
      (e.status !== undefined && [404, 405, 429, 500, 502, 503].includes(e.status))
  );
}

/** Turns a failed /api call into an actionable message for a deployed site. */
function deployedError(e: unknown): unknown {
  if (e instanceof ApiError && e.vercelNotFound) {
    return new ApiError(
      'Vercel could not find this /api route (404). Open /api/ping on your site; if that is also 404 the "api" folder and vercel.json are not at the root of the deployed project (Vercel → Settings → Root Directory).',
      { status: 404 }
    );
  }
  return e;
}

/** On a deployed site call the function file itself (/api/proxy?g=..&p=..) so Vercel's rewrite rule is not a failure point. */
function toFn(url: string): string {
  const m = url.match(/^\/api\/(movie|Sport|Novel)\/([^?]+)(?:\?(.*))?$/);
  return m ? `/api/proxy?g=${m[1]}&p=${m[2]}${m[3] ? `&${m[3]}` : ''}` : url;
}

interface FetchOnceOpts {
  signal?: AbortSignal;
  timeout?: number;
}

/** Local: /api, then direct, then public relays. Deployed: /api only, with the real error surfaced. */
async function fetchJson(url: string, opts: FetchOnceOpts = {}): Promise<RawObj> {
  if (!url.startsWith(ROOT) || ROOT.startsWith('http')) return fetchOnce(url, opts);
  if (!isLocal) {
    try {
      return await fetchOnce(toFn(url), opts);
    } catch (e) {
      if (e instanceof ApiError && e.aborted) throw e;
      throw deployedError(e);
    }
  }
  const direct = DIRECT + url.slice(ROOT.length);
  const viaRelay = async (): Promise<RawObj> => {
    for (let i = 0; i < RELAYS.length; i++) {
      const k = (relayIdx + i) % RELAYS.length;
      try {
        const r = await fetchOnce(RELAYS[k](direct), opts);
        relayIdx = k;
        mode = 'relay';
        return r;
      } catch (e) {
        if (!isDeadError(e)) throw e;
      }
    }
    throw new ApiError(
      'Network error — run the app through "npm run dev" or deploy it to Vercel (the browser blocks direct API calls).'
    );
  };
  if (mode === 'relay') return viaRelay();
  if (mode === 'direct') {
    try {
      return await fetchOnce(direct, opts);
    } catch (e) {
      if (!isDeadError(e)) throw e;
      mode = 'relay';
      return viaRelay();
    }
  }
  try {
    return await fetchOnce(url, opts);
  } catch (e) {
    if (!isDeadError(e)) throw e;
    try {
      const r = await fetchOnce(direct, opts);
      mode = 'direct';
      return r;
    } catch (e2) {
      if (!isDeadError(e2)) throw e2;
      mode = 'relay';
      return viaRelay();
    }
  }
}

async function fetchOnce(url: string, { signal, timeout = 60000 }: FetchOnceOpts = {}): Promise<RawObj> {
  const ctl = new AbortController();
  const timer = setTimeout(() => ctl.abort(new DOMException('timeout', 'TimeoutError')), timeout);
  const onAbort = () => ctl.abort(signal?.reason);
  signal?.addEventListener('abort', onAbort, { once: true });
  try {
    const res = await fetch(url, { signal: ctl.signal, headers: { Accept: 'application/json' } });
    const raw = await res.text();
    let body: RawObj | null = null;
    try {
      const parsed: unknown = JSON.parse(raw);
      if (parsed && typeof parsed === 'object') body = parsed as RawObj;
    } catch {
      /* handled below */
    }
    const vercel = res.headers.get('x-vercel-error') || '';
    const snippet = raw.replace(/<[^>]*>/g, ' ').replace(/\s+/g, ' ').trim().slice(0, 120);
    const ct = (res.headers.get('content-type') || '').split(';')[0];
    if (!res.ok) {
      const bodyErr = typeof body?.error === 'string' ? body.error : '';
      const er = new ApiError(
        bodyErr || (vercel ? `Vercel error ${vercel} (HTTP ${res.status})` : `HTTP ${res.status}${snippet ? ` — ${snippet}` : ''}`),
        {
          status: res.status,
          vercelNotFound:
            vercel === 'NOT_FOUND' || (res.status === 404 && !body && /could not be found|NOT_FOUND/i.test(raw)),
        }
      );
      throw er;
    }
    if (!body) {
      throw new ApiError(
        `Unreadable response from /api (HTTP ${res.status}, ${ct || 'no type'}${vercel ? `, ${vercel}` : ''}, ${raw.length} bytes)${snippet ? `: ${snippet}` : ''}`,
        { invalid: true }
      );
    }
    const statusCode = typeof body.statusCode === 'number' ? body.statusCode : undefined;
    if (body.success === false || (statusCode && statusCode !== 200)) {
      throw new ApiError(typeof body.error === 'string' ? body.error : 'API reported failure', { status: statusCode });
    }
    return body;
  } catch (e) {
    if (signal?.aborted) throw new ApiError('Request cancelled', { aborted: true });
    if (e instanceof ApiError) throw e;
    const errName = e instanceof Error || e instanceof DOMException ? e.name : '';
    if (errName === 'TimeoutError' || errName === 'AbortError') {
      throw new ApiError('The server took too long to respond');
    }
    throw new ApiError('Network error — check your connection', { network: true });
  } finally {
    clearTimeout(timer);
    signal?.removeEventListener('abort', onAbort);
  }
}

/** GET JSON with cache + dedupe + throttle + one retry. ttl in ms (0 = no cache). */
export async function request(
  base: string,
  params: QueryParams = {},
  { ttl = 0, signal, timeout, fresh = false }: RequestOptions = {}
): Promise<RawObj> {
  const queryStr = qs(params);
  const url = queryStr ? `${base}?${queryStr}` : base;
  if (ttl && !fresh) {
    const hit = cache.get(url);
    if (hit && Date.now() - hit.t < hit.ttl) return hit.value;
    /* slow link: paint from the stored copy right away, refresh quietly in the background */
    if (isLite() && ttl >= PERSIST_MIN_TTL) {
      const old = lsGet(url);
      if (old && Date.now() - old.t < LITE_MAX_AGE) {
        cache.set(url, { t: old.t, ttl, value: old.value });
        void request(base, params, { ttl, fresh: true }).catch(() => {});
        return old.value;
      }
    }
  }
  if (!signal && inflight.has(url)) {
    return inflight.get(url)!;
  }
  const run = async (): Promise<RawObj> => {
    let lastErr: unknown;
    for (let attempt = 0; attempt < 3; attempt++) {
      try {
        const value = await schedule(() => fetchJson(url, { signal, timeout }));
        if (ttl) {
          cache.set(url, { t: Date.now(), ttl, value });
          if (ttl >= PERSIST_MIN_TTL) lsSet(url, value);
        }
        return value;
      } catch (e) {
        lastErr = e;
        if (e instanceof ApiError && (e.aborted || (e.status && e.status < 500 && e.status !== 429))) break;
        if (attempt < 2) await new Promise((r) => setTimeout(r, 600 * (attempt + 1)));
      }
    }
    /* network is down or too slow: fall back to the last stored copy instead of an error screen */
    if (ttl >= PERSIST_MIN_TTL && !(lastErr instanceof ApiError && lastErr.aborted)) {
      const old = lsGet(url);
      if (old) return old.value;
    }
    throw lastErr;
  };
  const p = run().finally(() => inflight.delete(url));
  if (!signal) inflight.set(url, p);
  return p;
}

const MIN = 60_000;

/* ----------------------------------------------------------- normalisers */

function obj(v: unknown): RawObj {
  return v && typeof v === 'object' && !Array.isArray(v) ? (v as RawObj) : {};
}

function arr<T = RawObj>(v: unknown): T[] {
  return Array.isArray(v) ? (v as T[]) : [];
}

function str(v: unknown): string {
  return v === undefined || v === null ? '' : String(v);
}

function pick(...vals: unknown[]): unknown {
  return vals.find((x) => x !== undefined && x !== null && x !== '');
}

export function normSubject(raw: unknown): TitleSubject | null {
  if (!raw || typeof raw !== 'object') return null;
  const s = raw as RawObj;
  const genres = str(s.genre)
    .split(',')
    .map((g) => g.trim())
    .filter(Boolean);
  const coverObj = obj(s.cover);
  const stillsObj = obj(s.stills);
  const trailerObj = obj(s.trailer);
  const trailerAddr = obj(trailerObj.videoAddress);
  const trailerCoverObj = obj(trailerObj.cover);
  const rawRating = str(s.imdbRatingValue);

  return {
    id: str(s.subjectId),
    kind: 'title',
    type: Number(s.subjectType) === 2 ? 'series' : 'movie',
    title: str(s.title) || 'Untitled',
    desc: str(s.description),
    releaseDate: str(s.releaseDate),
    year: str(s.releaseDate).slice(0, 4),
    duration: Number(s.duration) || 0,
    genres,
    rating: rawRating && rawRating !== '0.0' ? rawRating : '',
    ratingCount: Number(s.imdbRatingCount) || 0,
    cover: str(coverObj.url),
    still: str(stillsObj.url),
    trailer: str(trailerAddr.url),
    trailerCover: str(trailerCoverObj.url),
    detailPath: str(s.detailPath),
    subtitles: str(s.subtitles)
      .split(',')
      .map((x) => x.trim())
      .filter(Boolean),
    dubs: arr<RawObj>(s.dubs).map(
      (d): DubOption => ({
        subjectId: str(d.subjectId),
        detailPath: str(d.detailPath) || undefined,
        lanName: str(d.lanName),
        original: Boolean(d.original),
      })
    ),
    corner: str(s.corner),
    country: str(s.countryName),
    hasResource: s.hasResource !== false,
  };
}

function normList(items: unknown): TitleSubject[] {
  return arr(items)
    .map(normSubject)
    .filter((x): x is TitleSubject => x !== null);
}

/* ------------------------------------------------------------- MOVIEBOX */

const movie = (action: string, params: QueryParams = {}, opts: RequestOptions = {}) =>
  request(MOVIE, { action, ...params }, opts);

/** Endpoint #1 — country */
export async function getCountry(): Promise<string> {
  const res = await movie('country', {}, { ttl: 60 * MIN });
  return str(obj(res.data).countryCode);
}

/** Endpoint #2 — home */
export async function getHomeFeed(): Promise<HomeFeed> {
  const res = await movie('home', {}, { ttl: 5 * MIN });
  const data = obj(res.data);
  const list = arr<RawObj>(data.operatingList);
  const bannerSec = list.find((o) => o.type === 'BANNER');
  const banners: BannerItem[] = [];

  for (const b of arr<RawObj>(obj(bannerSec?.banner).items)) {
    const subject = normSubject(b.subject);
    if (!b.subjectId || !subject) continue;
    banners.push({
      id: str(b.subjectId),
      image: str(obj(b.image).url),
      title: str(b.title) || undefined,
      subject,
    });
  }

  const seen = new Set<string>();
  const sections: HomeSection[] = [];
  for (const o of list) {
    const oType = str(o.type);
    if (oType !== 'SUBJECTS_MOVIE' && oType !== 'APPOINTMENT_LIST') continue;
    const items = normList(o.subjects).filter((i) => i.cover);
    if (!items.length) continue;
    const title = str(o.title) || 'More to watch';
    const key = title.toLowerCase();
    if (seen.has(key)) continue;
    seen.add(key);
    sections.push({ title, type: oType, items });
  }

  return {
    platforms: arr<RawObj>(data.platformList)
      .map((p) => str(p.name))
      .filter(Boolean),
    banners,
    sections,
  };
}

/** Endpoint #3 — trending */
export async function getTrending(): Promise<TitleSubject[]> {
  const res = await movie('trending', {}, { ttl: 5 * MIN });
  return normList(obj(res.data).subjectList);
}

/** Endpoint #4 — suggest */
export async function getSuggestions(keyword: string, signal?: AbortSignal): Promise<string[]> {
  if (!keyword.trim()) return [];
  const res = await movie('suggest', { keyword }, { ttl: 5 * MIN, signal });
  return arr<RawObj>(obj(res.data).items)
    .map((i) => str(i.word))
    .filter(Boolean);
}

/** Endpoint #5 — search → data.data.items (double nested), falls back to data.items */
export async function searchTitles(
  keyword: string,
  page: number | string = 1,
  signal?: AbortSignal
): Promise<PaginatedResult<TitleSubject>> {
  const res = await movie('search', { keyword, page }, { ttl: 5 * MIN, signal });
  const data = obj(res.data);
  const d = data.data ? obj(data.data) : data;
  const pager = d.pager ? obj(d.pager) : obj(data.pager);
  return {
    items: normList(d.items || data.items),
    hasMore: Boolean(pager.hasMore),
    nextPage: (pager.nextPage as number | string | null | undefined) ?? null,
  };
}

/** Endpoint #6 — filter */
export async function filterCatalog(
  { genre, year, page = 1 }: FilterCatalogParams,
  signal?: AbortSignal
): Promise<PaginatedResult<TitleSubject>> {
  const res = await movie('filter', { genre, year, page }, { ttl: 5 * MIN, signal });
  const data = obj(res.data);
  const pager = obj(data.pager);
  return {
    items: normList(data.items),
    hasMore: Boolean(pager.hasMore),
    nextPage: (pager.nextPage as number | string | null | undefined) ?? null,
  };
}

/** Endpoint #7 — detail (singular): subject + cast + available seasons/resolutions + dub list. */
export async function getTitleDetail(subjectId: string, opts: RequestOptions = {}): Promise<TitleDetail> {
  const res = await movie('detail', { subjectId }, { ttl: 10 * MIN, ...opts });
  const d = obj(res.data);
  const subject = normSubject(d.subject);
  if (!subject) throw new ApiError('Title not found');

  const seasons: SeasonInfo[] = arr<RawObj>(obj(d.resource).seasons).map((s) => {
    const listed = str(s.allEp)
      .split(',')
      .map((x) => parseInt(x, 10))
      .filter((n) => !Number.isNaN(n) && n > 0);
    const maxEp = Number(s.maxEp) || 0;
    return {
      se: Number(s.se) || 0,
      maxEp,
      episodes: listed.length ? listed : Array.from({ length: maxEp }, (_, i) => i + 1),
      resolutions: arr<RawObj>(s.resolutions)
        .map((r) => Number(r.resolution))
        .filter((n) => !Number.isNaN(n) && n > 0),
    };
  });

  const allRes = seasons.flatMap((s) => s.resolutions);
  const stars: CastMember[] = arr<RawObj>(d.stars).map((s) => ({
    id: str(s.staffId),
    name: str(s.name),
    role: str(s.character),
    type: str(s.staffType),
    avatar: str(s.avatarUrl),
    detailPath: str(s.detailPath),
  }));

  return {
    ...subject,
    stars,
    seasons,
    maxRes: allRes.length ? Math.max(...allRes) : 0,
    metaDesc: str(obj(d.metadata).description),
  };
}

/** Endpoint #8 — recommend: the first element can be the title itself — always drop it. */
export async function getRecommendations(
  subjectId: string,
  opts: RequestOptions = {}
): Promise<TitleSubject[]> {
  const res = await movie('recommend', { subjectId }, { ttl: 10 * MIN, ...opts });
  return normList(obj(res.data).items).filter((i) => i.id !== String(subjectId));
}

/** Endpoint #9 — staffrel */
export async function getStaffRelated(staffId: string): Promise<StaffRelatedResponse> {
  const res = await movie('staffrel', { staffId }, { ttl: 10 * MIN });
  const d = obj(res.data);
  const items: StaffProfile[] = arr<RawObj>(d.items).map((s) => ({
    id: str(s.staffId),
    name: str(s.name),
    role: Array.isArray(s.staffType) ? s.staffType.map(String).join(', ') : str(s.staffType),
    bio: str(s.description),
    avatar: str(s.avatarUrl),
    born: str(s.born),
    works: Number(s.subjectNum) || 0,
    detailPath: str(s.detailPath),
  }));
  return {
    items,
    hasMore: Boolean(obj(d.pager).hasMore),
  };
}

/** Endpoint #10 — download: signed links (never cached). se/ep forced to 0 for movies. */
export async function getDownloadLinks(
  { subjectId, detailPath, isMovie = true, se = 0, ep = 0 }: DownloadLinksParams,
  opts: RequestOptions = {}
): Promise<DownloadLinks> {
  const res = await movie(
    'download',
    { subjectId, detailPath, se: isMovie ? 0 : se, ep: isMovie ? 0 : ep },
    { timeout: 90000, ...opts }
  );

  const qualities: DownloadQuality[] = arr<RawObj>(res.qualities)
    .map((q) => {
      const label = str(q.quality || q.resolution);
      return {
        label,
        height: parseInt(str(q.resolution || q.quality), 10) || 0,
        size: Number(q.size) || 0,
        format: str(q.format) || 'mp4',
        direct: str(q.directUrl),
        stream: str(q.streamUrl),
        download: str(q.downloadUrl || q.directUrl),
        locked: Boolean(q.vipLocked),
      };
    })
    .sort((a, b) => a.height - b.height);

  const subtitles: SubtitleTrack[] = arr<RawObj>(res.subtitles)
    .map((s) => ({
      id: str(s.id || s.url),
      lang: str(s.lang),
      label: str(s.label || s.langName || s.language || s.lang) || 'Subtitle',
      url: str(s.url),
    }))
    .filter((s) => Boolean(s.url));

  const streams = arr(res.availableStreams);

  return {
    isMovie: Boolean(res.isMovie),
    qualities,
    best: res.bestQuality ? str(res.bestQuality) : null,
    bestUrl: res.bestQualityUrl ? str(res.bestQualityUrl) : null,
    subtitles,
    audioTracks: arr(res.audioTracks),
    streams,
    available: qualities.length > 0 || streams.length > 0,
  };
}

/** Endpoint #11 — video: proxied URL for HTML5 <video> src (never fetched as JSON). */
export function buildProxyVideoUrl(rawMediaUrl: string): string {
  const base =
    mode !== 'proxy' ? `${DIRECT}/movie/MovieBox-pro` : isLocal ? MOVIE : '/api/proxy?g=movie&p=MovieBox-pro';
  return `${base}${base.includes('?') ? '&' : '?'}action=video&url=${encodeURIComponent(rawMediaUrl)}`;
}

/* ---------------------------------------------------------------- SPORT */

const sport = (params: QueryParams, opts: RequestOptions = {}) => request(SPORT, params, opts);

function normTeam(raw: unknown): MatchTeam {
  const x = obj(raw);
  return {
    id: str(x.id),
    name: str(x.name) || '—',
    score: x.score === '' || x.score === null || x.score === undefined ? null : Number(x.score),
    logo: str(x.avatar),
    abbr: str(x.abbreviation),
    votes: Number(x.voteCount) || 0,
  };
}

export function normMatch(raw: unknown): Match {
  const m = obj(raw);
  const home = m.home || m.team1 || {};
  const away = m.away || m.team2 || {};
  const status = str(m.status);
  const statusLive = str(m.statusLive);
  const explicitlyUnLive = /^UnLive$/i.test(statusLive);
  let state: MatchState = 'upcoming';
  if (m.isEnded === true || /Ended|Final|Finish|^FT$/i.test(status)) {
    state = 'ended';
  } else if (
    m.isLive === true ||
    /^Live$/i.test(statusLive) ||
    (/MatchIn(g)?|Live/i.test(status) && !explicitlyUnLive)
  ) {
    state = 'live';
  } else if (m.isUpcoming === true || /NotStart|Upcoming/i.test(status)) {
    state = 'upcoming';
  }

  return {
    id: str(m.id),
    kind: 'match',
    league: str(m.league),
    leagueId: str(m.leagueId),
    round: str(m.matchRound || m.round),
    season: str(m.season),
    start: Number(m.startTime) || 0,
    state,
    home: normTeam(home),
    away: normTeam(away),
    playPath: str(m.playPath),
    sources: arr<RawObj>(m.playSources || m.playSource).map((s) => ({
      title: str(s.title),
      url: str(s.path),
    })),
    highlights: arr(m.highlights),
    raw: m,
  };
}

export async function getLeagues(): Promise<League[]> {
  const res = await sport({ action: 'leagues' }, { ttl: 30 * MIN });
  return arr<RawObj>(obj(res.data).leagues).map((l) => ({
    id: str(l.id),
    name: str(l.name),
    local: str(l.localName) || undefined,
  }));
}

export async function getMatches(
  { leagueId = 0, date, status, page, perPage = 30 }: MatchesQueryParams = {},
  opts: RequestOptions = {}
): Promise<PaginatedResult<Match>> {
  const res = await sport({ action: 'matches', leagueId, date, status, page, perPage }, { ttl: MIN, ...opts });
  const data = obj(res.data);
  return {
    items: arr(data.matches).map(normMatch),
    hasMore: Boolean(data.hasMore),
  };
}

/** Live scores: short TTL, re-fetched on a timer by the UI. */
export async function getLiveMatches(opts: RequestOptions = {}): Promise<Match[]> {
  const res = await sport({ action: 'live' }, { ttl: 15_000, ...opts });
  return arr(obj(res.data).matches).map(normMatch);
}

/** Fresh signed stream every time the user opens a match (never cached). */
export async function getMatchStream(matchId: string, opts: RequestOptions = {}): Promise<MatchStreamResponse> {
  const res = await sport({ action: 'stream', matchId }, opts);
  const d = obj(res.data);
  const streams: StreamSource[] = arr<RawObj>(d.streams)
    .map((s) => {
      const type = str(s.type);
      const hdr = s.headers && typeof s.headers === 'object' ? (s.headers as Record<string, string>) : null;
      return {
        type,
        title: str(s.title) || (type === 'hls' ? 'Primary HLS' : 'Channel'),
        url: str(s.url),
        quality: str(s.quality),
        playable: typeof s.playable === 'boolean' ? s.playable : undefined,
        headers: hdr,
      };
    })
    .filter((s) => Boolean(s.url))
    .sort((a, b) => {
      const score = (s: StreamSource) => (s.type === 'hls' ? 2 : 0) + (s.playable === true ? 1 : 0);
      return score(b) - score(a);
    });

  return {
    match: d.match && typeof d.match === 'object' ? (d.match as RawStreamMatch) : undefined,
    streams,
    primaryHls: str(d.primaryHls) || streams.find((s) => s.type === 'hls')?.url || '',
  };
}

export async function getMatchDetail(id: string, opts: RequestOptions = {}): Promise<MatchDetailResponse> {
  const res = await request(`${SPORT_BASE}/match-detail`, { id }, { ttl: 20_000, ...opts });
  const rawMatch = res.match ? obj(res.match) : null;
  const statsRaw = rawMatch?.stats ?? res.stats ?? null;

  return {
    match: rawMatch ? normMatch({ ...rawMatch, home: rawMatch.team1, away: rawMatch.team2 }) : null,
    stats: statsRaw && typeof statsRaw === 'object' ? (statsRaw as Record<string, MatchStatEntry>) : null,
    lineups: rawMatch?.lineups ?? res.lineups ?? null,
    stream: res.stream ?? null,
    raw: res,
  };
}

function coverUrl(cover: unknown): string {
  if (typeof cover === 'string') return cover;
  return str(obj(cover).url);
}

function mkNews(raw: unknown): SportNewsItem {
  const n = obj(raw);
  return {
    id: str(n.id || n.newsId || n.title),
    title: str(n.title),
    summary: str(n.summary || n.description),
    cover: coverUrl(n.cover) || str(n.image || n.thumbnail),
    at: (n.createdAt || n.publishTime || 0) as number | string,
    url: str(n.url || n.link) || undefined,
  };
}

export async function getSportsNews(): Promise<SportNewsItem[]> {
  const res = await sport({ action: 'news' }, { ttl: 5 * MIN });
  return arr<RawObj>(obj(res.data).news).map((n) => ({
    id: str(n.id),
    title: str(n.title),
    summary: str(n.summary),
    cover: coverUrl(n.cover),
  }));
}

export async function getSportTrend(): Promise<SportNewsItem[]> {
  const res = await request(`${SPORT_BASE}/sport-trend`, {}, { ttl: 5 * MIN });
  return arr<RawObj>(res.news).map((n) => ({
    id: str(n.id),
    title: str(n.title),
    summary: str(n.summary),
    cover: coverUrl(n.cover),
    at: (n.createdAt as number | string | undefined) ?? undefined,
  }));
}

/** Docs: sport-feeds = live matches + news + highlights. Shapes are defensive. */
export async function getSportFeeds(opts: RequestOptions = {}): Promise<SportFeeds> {
  const res = await request(`${SPORT_BASE}/sport-feeds`, {}, { ttl: MIN, ...opts });
  const d = res.data ? obj(res.data) : res;
  const highlights: SportHighlight[] = arr<RawObj>(d.highlights)
    .map((x) => ({
      id: str(x.id || x.title),
      title: str(x.title),
      cover: coverUrl(x.cover) || str(x.image),
      url: str(x.url || x.path || x.videoUrl),
      league: str(x.league),
    }))
    .filter((x) => Boolean(x.title));

  return {
    live: arr(d.live || d.matches || d.liveMatches).map(normMatch),
    news: arr(d.news).map(mkNews),
    highlights,
  };
}

export async function getSportAggregate(): Promise<RawObj> {
  const r = await sport({ action: 'aggregate' }, { ttl: MIN });
  return r.data ? obj(r.data) : r;
}

export async function getSportInfo(): Promise<RawObj> {
  const r = await sport({ action: 'info' }, { ttl: 30 * MIN });
  return r.data ? obj(r.data) : r;
}

/** News with fallbacks: sport-trend -> action=news -> sport-feeds. */
export async function getAnyNews(): Promise<SportNewsItem[]> {
  const sources: ReadonlyArray<() => Promise<SportNewsItem[]>> = [
    getSportTrend,
    getSportsNews,
    async () => (await getSportFeeds()).news,
  ];
  for (const fn of sources) {
    try {
      const n = await fn();
      if (n.length) return n;
    } catch {
      /* try next */
    }
  }
  return [];
}

/* ---------------------------------------------------------------- NOVEL */

const novel = (action: string, params: QueryParams, opts: RequestOptions = {}) =>
  request(NOVEL, { action, ...params }, opts);

const novelCache = new Map<string, Novel>();

export function getCachedNovel(id: string): Novel | null {
  return novelCache.get(String(id)) || null;
}

function normNovelRaw(raw: unknown): Novel {
  const n = obj(raw);
  return {
    id: str(n.novelId),
    kind: 'novel',
    title: str(n.title) || 'Untitled',
    author: str(n.author),
    cover: str(n.cover),
    summary: str(n.summary).replace(/\s*—\s*$/, ''),
    score: Number(n.score) || 0,
    views: str(n.totalViews),
    chapters: Number(n.totalChapters) || 0,
    words: str(n.totalWords),
    genres: arr<string>(n.genres).map(String),
    tags: arr<string>(n.tags).map(String),
    language: str(n.language),
    statusRaw: str(n.status),
    detailPath: str(n.detailPath),
    updated: Number(n.lastUpdateTime) || 0,
  };
}

export function normNovel(raw: unknown): Novel {
  const o = normNovelRaw(raw);
  novelCache.set(o.id, o);
  return o;
}

function novelPage(res: RawObj): PaginatedResult<Novel> {
  return {
    items: arr(res.results).map(normNovel),
    hasMore: Boolean(res.hasMore),
    nextPage: (res.nextPage as number | string | null | undefined) ?? null,
  };
}

export async function searchNovels(
  query: string,
  page: number | string = 1,
  perPage = 20,
  signal?: AbortSignal
): Promise<PaginatedResult<Novel>> {
  return novelPage(await novel('search', { query, page, perPage }, { ttl: 5 * MIN, signal }));
}

export async function getNovelContentList(
  opConfId: string | number,
  page: number | string = 1,
  perPage = 20,
  signal?: AbortSignal
): Promise<PaginatedResult<Novel>> {
  return novelPage(await novel('content-list', { opConfId, page, perPage }, { ttl: 5 * MIN, signal }));
}

export async function getNovelRecommendations(
  novelId: string,
  page: number | string = 1,
  perPage = 12
): Promise<PaginatedResult<Novel>> {
  return novelPage(await novel('recommend', { novelId, page, perPage }, { ttl: 10 * MIN }));
}

export async function getNovelChapters(
  novelId: string,
  order: 'ASC' | 'DESC' = 'ASC'
): Promise<NovelChapter[]> {
  const res = await novel('chapters', { novelId, order }, { ttl: 5 * MIN, timeout: 120000 });
  return arr<RawObj>(res.chapters).map((c) => {
    const seq = Number(c.seq) || 0;
    return {
      id: str(c.chapterId),
      title: str(c.chapterName) || `Chapter ${seq}`,
      seq,
      words: Number(c.totalWords) || 0,
      updated: (Number(c.lastUpdateTime) || 0) * 1000,
    };
  });
}

export async function getChapterContent(
  chapterId: string,
  opts: RequestOptions = {}
): Promise<ChapterContent> {
  const res = await novel('chapter', { chapterId }, { ttl: 30 * MIN, ...opts });
  const raw = pick(res.content, obj(res.data).content, obj(res.chapter).content, '');
  const text = Array.isArray(raw) ? raw.map(String).join('\n') : str(raw);
  return {
    id: str(res.chapterId || chapterId),
    novelId: str(res.novelId),
    title: str(res.chapterName),
    seq: Number(res.seq) || 0,
    words: Number(res.totalWords) || 0,
    paragraphs: text
      .split(/\n+/)
      .map((p) => p.trim())
      .filter(Boolean),
  };
}

/* low-priority warm-up used for hover prefetch */
export function prefetchTitle(id: string): void {
  getTitleDetail(id).catch(() => {});
}

export function prefetchChapter(id: string): void {
  getChapterContent(id).catch(() => {});
}

/** Routes a media/HLS URL through our /api/relay function (adds provider Referer/Origin server-side). */
export function relayUrl(url: string, headers: Record<string, string> | null = null): string {
  if (!url || mode !== 'proxy' || ROOT.startsWith('http')) return url;
  const pickHeader = (k: string): string => (headers && (headers[k] || headers[k.toLowerCase()])) || '';
  const q = new URLSearchParams({ u: url });
  const r = pickHeader('Referer');
  const o = pickHeader('Origin');
  if (r) q.set('r', r);
  if (o) q.set('o', o);
  return `${ROOT}/relay?${q.toString()}`;
}
