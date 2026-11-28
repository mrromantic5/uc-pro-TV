/** Shared domain models, OmegaTech API contracts, UI props, and app state types for UCPRO TV. */

/* ---------------------------------------------------------- Global / Vendor */

export interface HlsLevel {
  videoCodec?: string;
}

export interface HlsManifestData {
  levels?: HlsLevel[];
}

export interface HlsErrorData {
  fatal?: boolean;
  type?: string;
  details?: string;
}

export interface HlsConfig {
  lowLatencyMode?: boolean;
  liveSyncDurationCount?: number;
  maxBufferLength?: number;
  manifestLoadingMaxRetry?: number;
  levelLoadingMaxRetry?: number;
  fragLoadingMaxRetry?: number;
}

export interface HlsInstance {
  loadSource(src: string): void;
  attachMedia(media: HTMLMediaElement): void;
  on(event: string, listener: (event: string, data: HlsManifestData & HlsErrorData) => void): void;
  destroy(): void;
}

export interface HlsConstructor {
  new (config?: HlsConfig): HlsInstance;
  isSupported(): boolean;
  Events: {
    MANIFEST_PARSED: string;
    ERROR: string;
  };
}

declare global {
  interface Window {
    UCPRO_API_BASE?: string;
    Hls?: HlsConstructor;
  }

  interface HTMLVideoElement {
    webkitEnterFullscreen?: () => void;
  }

  interface ScreenOrientation {
    lock?: (orientation: string) => Promise<void>;
  }
}

/* ----------------------------------------------------------- Navigation / UI */

export type HubId = 'movies' | 'football' | 'novels' | 'library';

export interface PageController {
  el: HTMLElement;
  destroy?: () => void;
}

export interface TitleOverlayController {
  id: string;
  destroy(): void;
}

export interface PlayerOverlayController {
  id: string;
  key: string;
  destroy(): void;
}

export interface ReaderOverlayController {
  key: string;
  novelId: string;
  switchTo(chapterId: string): void;
  destroy(): void;
}

export type IconName =
  | 'play'
  | 'pause'
  | 'plus'
  | 'check'
  | 'down'
  | 'left'
  | 'right'
  | 'x'
  | 'search'
  | 'list'
  | 'user'
  | 'film'
  | 'ball'
  | 'book'
  | 'lib'
  | 'back10'
  | 'fwd10'
  | 'vol'
  | 'mute'
  | 'full'
  | 'exit'
  | 'cc'
  | 'gear'
  | 'audio'
  | 'aa'
  | 'menu'
  | 'dl'
  | 'refresh'
  | 'ext'
  | 'clock';

export type DomChild =
  | Node
  | string
  | number
  | boolean
  | null
  | undefined
  | DomChild[];

export type StyleMap = Record<string, string | number | undefined>;

export interface DomProps {
  class?: string;
  dataset?: Record<string, string | number | undefined>;
  style?: StyleMap | string;
  [key: string]: unknown;
}

/* ----------------------------------------------------------- MovieBox-Pro API */

export type TitleType = 'movie' | 'series';

export interface DubOption {
  subjectId: string;
  detailPath?: string;
  lanName: string;
  original?: boolean;
}

export interface TitleSubject {
  id: string;
  kind: 'title';
  type: TitleType;
  title: string;
  desc: string;
  releaseDate: string;
  year: string;
  duration: number;
  genres: string[];
  rating: string;
  ratingCount: number;
  cover: string;
  still: string;
  trailer: string;
  trailerCover: string;
  detailPath: string;
  subtitles: string[];
  dubs: DubOption[];
  corner: string;
  country: string;
  hasResource: boolean;
  maxRes?: number;
}

export interface BannerItem {
  id: string;
  image: string;
  title?: string;
  subject: TitleSubject;
}

export interface HomeSection {
  title: string;
  type: string;
  items: TitleSubject[];
}

export interface HomeFeed {
  platforms: string[];
  banners: BannerItem[];
  sections: HomeSection[];
}

export interface SeasonInfo {
  se: number;
  maxEp: number;
  episodes: number[];
  resolutions: number[];
}

export interface CastMember {
  id: string;
  name: string;
  role: string;
  type: string;
  avatar: string;
  detailPath: string;
}

export interface TitleDetail extends TitleSubject {
  stars: CastMember[];
  seasons: SeasonInfo[];
  maxRes: number;
  metaDesc: string;
}

export interface StaffProfile {
  id: string;
  name: string;
  role: string;
  bio: string;
  avatar: string;
  born: string;
  works: number;
  detailPath: string;
}

export interface StaffRelatedResponse {
  items: StaffProfile[];
  hasMore: boolean;
}

export interface DownloadQuality {
  label: string;
  height: number;
  size: number;
  format: string;
  direct: string;
  stream: string;
  download: string;
  locked: boolean;
}

export interface SubtitleTrack {
  id: string;
  lang: string;
  label: string;
  url: string;
}

export interface DownloadLinks {
  isMovie: boolean;
  qualities: DownloadQuality[];
  best: string | null;
  bestUrl: string | null;
  subtitles: SubtitleTrack[];
  audioTracks: unknown[];
  streams: unknown[];
  available: boolean;
}

export interface PaginatedResult<T> {
  items: T[];
  hasMore: boolean;
  nextPage?: number | string | null;
}

/* --------------------------------------------------------------- Sports API */

export type MatchState = 'live' | 'upcoming' | 'ended';

export interface League {
  id: string;
  name: string;
  local?: string;
}

export interface MatchTeam {
  id: string;
  name: string;
  score: number | null;
  logo: string;
  abbr: string;
  votes: number;
}

export interface MatchSource {
  title: string;
  url: string;
}

export interface Match {
  id: string;
  kind: 'match';
  league: string;
  leagueId: string;
  round: string;
  season: string;
  start: number;
  state: MatchState;
  home: MatchTeam;
  away: MatchTeam;
  playPath: string;
  sources: MatchSource[];
  highlights: unknown[];
  raw?: unknown;
}

export interface StreamSource {
  type: string;
  title: string;
  url: string;
  quality: string;
  playable?: boolean;
  headers: Record<string, string> | null;
}

export interface RawStreamMatch {
  league?: string;
  isLive?: boolean;
  startTime?: number;
  home?: string;
  away?: string;
  score?: string;
}

export interface MatchStreamResponse {
  match?: RawStreamMatch;
  streams: StreamSource[];
  primaryHls: string;
}

export interface MatchStatEntry {
  home?: number | string;
  away?: number | string;
  0?: number | string;
  1?: number | string;
}

export interface MatchDetailResponse {
  match: Match | null;
  stats: Record<string, MatchStatEntry> | null;
  lineups: unknown;
  stream: unknown;
  raw: unknown;
}

export interface SportNewsItem {
  id: string;
  title: string;
  summary: string;
  cover: string;
  at?: number | string;
  url?: string;
}

export interface SportHighlight {
  id: string;
  title: string;
  cover: string;
  url: string;
  league: string;
}

export interface SportFeeds {
  live: Match[];
  news: SportNewsItem[];
  highlights: SportHighlight[];
}

/* ---------------------------------------------------------------- Novel API */

export type NovelStatus = 'COMPLETED' | 'ONGOING' | '';

export interface Novel {
  id: string;
  kind: 'novel';
  title: string;
  author: string;
  cover: string;
  summary: string;
  score: number;
  views: string;
  chapters: number;
  words: string;
  genres: string[];
  tags: string[];
  language: string;
  statusRaw: string;
  detailPath: string;
  updated: number;
}

export interface NovelChapter {
  id: string;
  title: string;
  seq: number;
  words: number;
  updated: number;
}

export interface ChapterContent {
  id: string;
  novelId: string;
  title: string;
  seq: number;
  words: number;
  paragraphs: string[];
}

/* ------------------------------------------------------------------- Store */

export type StoreKey = 'list' | 'watch' | 'reads' | 'reader' | 'profile';

export interface MyListItem {
  kind: 'title' | 'novel';
  id: string;
  type?: TitleType;
  title: string;
  cover: string;
  year?: string;
  genres?: string[];
  rating?: string;
  detailPath?: string;
  author?: string;
  chapters?: number;
  score?: number;
  statusRaw?: string;
  summary?: string;
  tags?: string[];
  views?: string;
  words?: string;
  ts?: number;
}

export interface WatchProgress {
  id: string;
  type: TitleType;
  title: string;
  cover: string;
  still?: string;
  detailPath: string;
  genres: string[];
  year: string;
  se: number;
  ep: number;
  pos: number;
  dur: number;
  ts: number;
}

export interface ReadProgress {
  id: string;
  title: string;
  cover: string;
  author: string;
  total?: number;
  summary?: string;
  genres?: string[];
  tags?: string[];
  score?: number;
  views?: string;
  words?: string;
  statusRaw?: string;
  chapters?: number;
  chapterId?: string;
  seq?: number;
  scroll?: number;
  resumed?: string;
  readIds: string[];
  ts: number;
}

export interface ReadProgressPatch {
  chapterId?: string;
  seq?: number;
  scroll?: number;
  resumed?: string;
  markRead?: string;
}

export type ReaderFont = 'serif' | 'sans';
export type ReaderTheme = 'obsidian' | 'oled' | 'paper';

export interface ReaderPrefs {
  size: number;
  lh: number;
  font: ReaderFont;
  theme: ReaderTheme;
}

export interface UserProfile {
  name: string;
}

/* ------------------------------------------------------------ API Options */

export interface RequestOptions {
  ttl?: number;
  signal?: AbortSignal;
  timeout?: number;
  fresh?: boolean;
}

export interface FilterCatalogParams {
  genre?: string;
  year?: string;
  page?: number | string;
}

export interface DownloadLinksParams {
  subjectId: string;
  detailPath: string;
  isMovie?: boolean;
  se?: number;
  ep?: number;
}

export interface MatchesQueryParams {
  leagueId?: number | string;
  date?: string;
  status?: string;
  page?: number;
  perPage?: number;
}
