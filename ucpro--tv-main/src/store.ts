/** Persistent local state (My List, watch / read progress, reader appearance). */
import type {
  MyListItem,
  Novel,
  ReaderPrefs,
  ReadProgress,
  ReadProgressPatch,
  StoreKey,
  TitleSubject,
  UserProfile,
  WatchProgress,
} from './types';

const NS = 'ucpro:';
const bus = new EventTarget();

function read<T>(key: StoreKey, fallback: T): T {
  try {
    const v = localStorage.getItem(NS + key);
    return v === null ? fallback : (JSON.parse(v) as T);
  } catch {
    return fallback;
  }
}

function write<T>(key: StoreKey, value: T): void {
  try {
    localStorage.setItem(NS + key, JSON.stringify(value));
  } catch {
    /* storage full / blocked */
  }
  bus.dispatchEvent(new CustomEvent<StoreKey>('change', { detail: key }));
}

export function onChange(fn: (key: StoreKey) => void): () => void {
  const h = (e: Event) => fn((e as CustomEvent<StoreKey>).detail);
  bus.addEventListener('change', h);
  return () => bus.removeEventListener('change', h);
}

/* ---- My List: titles + novels, newest first ---- */
export type SaveableItem = MyListItem | TitleSubject | Novel;

const listKey = (it: Pick<MyListItem, 'kind' | 'id'>): string => `${it.kind}:${it.id}`;

export const myList = {
  all: (): MyListItem[] => read<MyListItem[]>('list', []),
  has: (it: Pick<MyListItem, 'kind' | 'id'>): boolean =>
    read<MyListItem[]>('list', []).some((x) => listKey(x) === listKey(it)),
  toggle(it: SaveableItem): boolean {
    const all = read<MyListItem[]>('list', []);
    const i = all.findIndex((x) => listKey(x) === listKey(it));
    if (i >= 0) {
      all.splice(i, 1);
    } else {
      const entry: MyListItem = {
        kind: it.kind,
        id: it.id,
        type: 'type' in it ? it.type : undefined,
        title: it.title,
        cover: it.cover,
        year: 'year' in it ? it.year : undefined,
        genres: 'genres' in it ? it.genres : undefined,
        rating: 'rating' in it ? it.rating : undefined,
        detailPath: 'detailPath' in it ? it.detailPath : undefined,
        author: 'author' in it ? it.author : undefined,
        chapters: 'chapters' in it ? it.chapters : undefined,
        score: 'score' in it ? it.score : undefined,
        statusRaw: 'statusRaw' in it ? it.statusRaw : undefined,
        summary: 'summary' in it ? it.summary : undefined,
        tags: 'tags' in it ? it.tags : undefined,
        views: 'views' in it ? it.views : undefined,
        words: 'words' in it ? it.words : undefined,
        ts: Date.now(),
      };
      all.unshift(entry);
    }
    write('list', all);
    return i < 0;
  },
};

/* ---- Watch progress (Continue Watching) ---- */
export interface WatchTitleInput {
  id: string;
  type: TitleSubject['type'];
  title: string;
  cover: string;
  still?: string;
  trailerCover?: string;
  detailPath: string;
  genres: string[];
  year: string;
}

export const watch = {
  all: (): WatchProgress[] =>
    Object.values(read<Record<string, WatchProgress>>('watch', {})).sort((a, b) => b.ts - a.ts),
  get: (id: string): WatchProgress | null =>
    read<Record<string, WatchProgress>>('watch', {})[id] || null,
  save(title: WatchTitleInput, { se = 0, ep = 0, pos, dur }: { se?: number; ep?: number; pos: number; dur: number }): void {
    if (!dur || !Number.isFinite(dur)) return;
    const all = read<Record<string, WatchProgress>>('watch', {});
    if (pos / dur > 0.95) {
      delete all[title.id]; // finished
    } else {
      all[title.id] = {
        id: title.id,
        type: title.type,
        title: title.title,
        cover: title.cover,
        still: title.still || title.trailerCover,
        detailPath: title.detailPath,
        genres: title.genres,
        year: title.year,
        se,
        ep,
        pos,
        dur,
        ts: Date.now(),
      };
    }
    write('watch', all);
  },
  remove(id: string): void {
    const all = read<Record<string, WatchProgress>>('watch', {});
    delete all[id];
    write('watch', all);
  },
};

/* ---- Novel reading progress ---- */
export type ReadNovelInput = Partial<Novel> & { id: string; title: string };

export const reads = {
  all: (): ReadProgress[] =>
    Object.values(read<Record<string, ReadProgress>>('reads', {})).sort((a, b) => b.ts - a.ts),
  get: (id: string): ReadProgress | null =>
    read<Record<string, ReadProgress>>('reads', {})[id] || null,
  save(novel: ReadNovelInput, patch: ReadProgressPatch): void {
    const all = read<Record<string, ReadProgress>>('reads', {});
    const cur: Partial<ReadProgress> = all[novel.id] || { readIds: [] };
    const { markRead, ...restPatch } = patch;
    const readIds = new Set<string>(cur.readIds || []);
    if (markRead) readIds.add(markRead);

    const next: ReadProgress = {
      ...cur,
      ...restPatch,
      id: novel.id,
      title: novel.title,
      cover: novel.cover ?? cur.cover ?? '',
      author: novel.author ?? cur.author ?? '',
      total: novel.chapters || cur.total,
      summary: novel.summary ?? cur.summary,
      genres: novel.genres ?? cur.genres,
      tags: novel.tags ?? cur.tags,
      score: novel.score ?? cur.score,
      views: novel.views ?? cur.views,
      words: novel.words ?? cur.words,
      statusRaw: novel.statusRaw ?? cur.statusRaw,
      chapters: novel.chapters ?? cur.chapters,
      readIds: [...readIds],
      ts: Date.now(),
    };
    all[novel.id] = next;
    write('reads', all);
  },
  isRead: (novelId: string, chapterId: string): boolean =>
    (read<Record<string, ReadProgress>>('reads', {})[novelId]?.readIds || []).includes(chapterId),
};

/* ---- Reader appearance ---- */
const DEFAULT_READER: ReaderPrefs = { size: 20, lh: 1.75, font: 'serif', theme: 'obsidian' };

export const reader = {
  get: (): ReaderPrefs => ({ ...DEFAULT_READER, ...read<Partial<ReaderPrefs>>('reader', {}) }),
  set: (patch: Partial<ReaderPrefs>): void => write('reader', { ...reader.get(), ...patch }),
};

export const profile = {
  get: (): UserProfile => read<UserProfile>('profile', { name: 'Guest' }),
  set: (p: Partial<UserProfile>): void => write('profile', { ...profile.get(), ...p }),
};
