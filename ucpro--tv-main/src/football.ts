/** Hub 2 — Live Football: featured hero, filter bar, match grid, theater view. */
import { h, icon, img, badge, liveBadge, skMatchGrid, errorBox, fmtKick, fmtDay, toast, lazySection } from './ui';
import { getLiveMatches, getMatches, getLeagues, getMatchStream, getMatchDetail, getAnyNews, getSportFeeds, relayUrl } from './api';
import { openMatch, closeOverlay } from './routes';
import { setHero, setAmbient } from './nav';
import type {
  DomChild,
  HlsConstructor,
  HlsInstance,
  League,
  Match,
  MatchDetailResponse,
  MatchStreamResponse,
  MatchTeam,
  PageController,
} from './types';

const POLL_MS = 30_000;
const DERBIES: ReadonlyArray<readonly [string, string]> = [
  ['Liverpool', 'Manchester United'],
  ['Real Madrid', 'Barcelona'],
  ['Arsenal', 'Tottenham'],
  ['AC Milan', 'Inter'],
  ['Manchester City', 'Manchester United'],
];

const isDerby = (m: Match): boolean =>
  DERBIES.some(
    ([a, b]) => (m.home.name.includes(a) && m.away.name.includes(b)) || (m.home.name.includes(b) && m.away.name.includes(a))
  );

/** Approximate match clock from kickoff (the API exposes no minute field). */
export function clockLabel(m: Match): string {
  if (m.state === 'ended') return 'FT';
  if (m.state === 'upcoming') return fmtKick(m.start);
  const mins = Math.floor((Date.now() - m.start) / 60000);
  if (mins < 0) return 'LIVE';
  if (mins <= 45) return `${Math.max(1, mins)}'`;
  if (mins <= 62) return 'HT';
  if (mins <= 110) return `${Math.min(90, mins - 17)}'`;
  return "90+'";
}

const stateBadge = (m: Match): HTMLSpanElement => (m.state === 'live' ? liveBadge() : badge(clockLabel(m), 'b-state'));
const crest = (team: MatchTeam, cls = 'crest'): HTMLDivElement =>
  img(team.logo, { cls, contain: true, alt: team.name, fallback: team.abbr });

function scoreEl(m: Match): [string | number, string | number] {
  const show = m.state !== 'upcoming';
  return [show ? (m.home.score ?? 0) : '–', show ? (m.away.score ?? 0) : '–'];
}

interface MatchCardHandle {
  el: HTMLButtonElement;
  sc: HTMLDivElement;
  state: HTMLSpanElement;
}

interface HeroScoreHandle {
  m: Match;
  hscore: HTMLSpanElement;
  ascore: HTMLSpanElement;
}

/* ------------------------------------------------------------ main page */

export function renderFootball(): PageController {
  setHero(false);
  const page = h('div', { class: 'page' });
  const heroSlot = h(
    'div',
    { style: { margin: 'calc(var(--bar-h) + 20px) var(--pad) 0' } },
    h('div', { class: 'sk', style: { height: '340px', borderRadius: '8px' } })
  );
  const pillsBox = h('div', { class: 'pills', style: { marginTop: '24px' } });
  const gridBox = h('div', null, skMatchGrid(6));
  const newsBox = h('div');
  page.append(heroSlot, pillsBox, h('div', { style: { height: '14px' } }), gridBox, newsBox);

  let filter = 'live';
  let leagues: League[] = [];
  let live: Match[] = [];
  let recent: Match[] = [];
  let timer: ReturnType<typeof setInterval> | undefined;
  let dead = false;
  let gridToken = 0;
  let heroHandle: HeroScoreHandle | null = null;
  const cards = new Map<string, MatchCardHandle>();

  const dayChips = Array.from({ length: 5 }, (_, k) => {
    const d = new Date(Date.now() - (k - 1) * 864e5);
    const iso = d.toLocaleDateString('en-CA');
    return {
      id: `d:${iso}`,
      label: k === 1 ? 'Today' : d.toLocaleDateString(undefined, { weekday: 'short', day: 'numeric' }),
    };
  });
  const FIXED = [
    { id: 'live', label: 'All Live' },
    { id: 'upcoming', label: 'Upcoming' },
    { id: 'ended', label: 'Results' },
  ];

  function drawPills(): void {
    const leagueList = leagues.filter((l) => l.id !== '0').map((l) => ({ id: l.id, label: l.local || l.name }));
    pillsBox.replaceChildren(
      ...[...FIXED, ...dayChips, ...leagueList].map((p) =>
        h(
          'button',
          {
            class: `pill ${filter === p.id ? 'on' : ''}`,
            onClick: () => {
              filter = p.id;
              drawPills();
              void drawGrid();
            },
          },
          p.label
        )
      )
    );
  }

  const dedupe = (list: Match[]): Match[] => {
    const s = new Set<string>();
    return list.filter((m) => {
      if (s.has(m.id)) return false;
      s.add(m.id);
      return true;
    });
  };

  async function drawGrid(): Promise<void> {
    const token = ++gridToken;
    let list: Match[];
    if (filter === 'live') list = live;
    else if (filter === 'upcoming')
      list = dedupe([...recent, ...live])
        .filter((m) => m.state === 'upcoming')
        .sort((a, b) => a.start - b.start);
    else if (filter === 'ended') list = recent.filter((m) => m.state === 'ended');
    else {
      gridBox.replaceChildren(skMatchGrid(6));
      try {
        list = (await getMatches(filter.startsWith('d:') ? { date: filter.slice(2), perPage: 40 } : { leagueId: filter, perPage: 30 })).items;
      } catch (e) {
        gridBox.replaceChildren(errorBox(e, () => void drawGrid()));
        return;
      }
      if (token !== gridToken) return;
    }
    cards.clear();
    if (!list.length) {
      gridBox.replaceChildren(
        h(
          'div',
          { class: 'empty' },
          h('h3', null, filter === 'live' ? 'No matches are live right now' : 'No matches found'),
          h('p', null, filter === 'live' ? 'Check Upcoming for the next kickoffs.' : 'Try another filter.'),
          filter === 'live'
            ? h(
                'button',
                {
                  class: 'btn btn-dark btn-sm',
                  style: { marginTop: '14px' },
                  onClick: () => {
                    filter = 'upcoming';
                    drawPills();
                    void drawGrid();
                  },
                },
                'See upcoming'
              )
            : null
        )
      );
      return;
    }
    const grid = h('div', { class: 'mgrid' });
    list.forEach((m) => grid.append(matchCard(m)));
    gridBox.replaceChildren(grid);
  }

  function matchCard(m: Match): HTMLButtonElement {
    const [hs, as] = scoreEl(m);
    const sc = h('div', { class: 'sc' }, h('span', { class: 'd h' }, String(hs)), ' – ', h('span', { class: 'd a' }, String(as)));
    const state = h('span', { class: 'st' }, stateBadge(m));
    const c = h(
      'button',
      { class: 'mcard', 'aria-label': `${m.home.name} versus ${m.away.name}`, onClick: () => openMatch(m) },
      h('div', { class: 'hd' }, state, h('span', { class: 'lg' }, m.league), m.state !== 'live' ? h('span', { class: 'rnd' }, fmtDay(m.start)) : null),
      h(
        'div',
        { class: 'tm' },
        h('div', { class: 't' }, crest(m.home), h('b', null, m.home.name)),
        sc,
        h('div', { class: 't' }, crest(m.away), h('b', null, m.away.name))
      ),
      h(
        'div',
        { class: 'ft' },
        isDerby(m) ? badge('DERBY', 'b-red') : null,
        m.state === 'live' ? badge('1080P 60FPS', 'b-outline hi') : null,
        m.sources.length > 0 || m.playPath ? badge(m.sources.length > 1 ? 'MULTI-SERVER' : 'STREAM', 'b-outline') : null,
        m.round ? h('span', { class: 'rnd' }, m.round.replace(m.league, '').trim()) : null
      )
    );
    cards.set(m.id, { el: c, sc, state });
    return c;
  }

  function flashScore(el: HTMLElement): void {
    el.classList.remove('flash');
    void el.offsetWidth;
    el.classList.add('flash');
  }

  function applyLive(next: Match[]): void {
    next.forEach((m) => {
      const c = cards.get(m.id);
      if (!c) return;
      const [hs, as] = scoreEl(m);
      const dh = c.sc.querySelector<HTMLElement>('.h');
      const da = c.sc.querySelector<HTMLElement>('.a');
      if (dh && dh.textContent !== String(hs)) {
        dh.textContent = String(hs);
        flashScore(dh);
      }
      if (da && da.textContent !== String(as)) {
        da.textContent = String(as);
        flashScore(da);
      }
      c.state.replaceChildren(stateBadge(m));
    });
  }

  function drawHero(): void {
    const m = live[0] || recent.filter((x) => x.state === 'upcoming').sort((a, b) => a.start - b.start)[0] || recent[0];
    if (!m) {
      heroSlot.remove();
      return;
    }
    const [hs, as] = scoreEl(m);
    const hscore = h('span', { class: 'd' }, String(hs));
    const ascore = h('span', { class: 'd' }, String(as));
    heroSlot.replaceChildren(
      h(
        'section',
        { class: 'fhero', 'aria-label': 'Featured match', style: { margin: 0 } },
        h(
          'div',
          { class: 'top' },
          m.state === 'live' ? liveBadge() : badge(m.state === 'ended' ? 'FT' : fmtKick(m.start), 'b-state'),
          badge('FEATURED', 'b-red'),
          isDerby(m) ? badge('DERBY', 'b-red') : null,
          h('span', { class: 'league' }, [m.league, m.round && m.round.replace(m.league, '').trim()].filter(Boolean).join(' • '))
        ),
        h(
          'div',
          { class: 'teams' },
          h('div', { class: 'team' }, crest(m.home), h('b', null, m.home.name)),
          h(
            'div',
            { class: 'score' },
            h('div', { class: 'scoreline' }, hscore, h('span', { class: 'dash' }, '–'), ascore),
            m.state === 'live' ? h('span', { class: 'minute' }, clockLabel(m)) : null,
            m.state === 'upcoming' ? h('span', { class: 'muted' }, fmtDay(m.start)) : null
          ),
          h('div', { class: 'team' }, crest(m.away), h('b', null, m.away.name))
        ),
        h(
          'div',
          { class: 'cta' },
          h('button', { class: 'btn btn-red', onClick: () => openMatch(m) }, icon('play'), m.state === 'live' ? 'Watch Live' : m.state === 'ended' ? 'Match details' : 'Open match')
        )
      )
    );
    heroHandle = { m, hscore, ascore };
  }

  async function poll(): Promise<void> {
    try {
      const next = await getLiveMatches({ fresh: true });
      if (dead) return;
      const mine = heroHandle && next.find((x) => x.id === heroHandle!.m.id);
      if (mine && heroHandle) {
        const [a, b] = scoreEl(mine);
        if (heroHandle.hscore.textContent !== String(a)) {
          heroHandle.hscore.textContent = String(a);
          flashScore(heroHandle.hscore);
        }
        if (heroHandle.ascore.textContent !== String(b)) {
          heroHandle.ascore.textContent = String(b);
          flashScore(heroHandle.ascore);
        }
      }
      const ids = next.map((x) => x.id).join();
      const old = live.map((x) => x.id).join();
      live = next;
      if (filter === 'live' && ids !== old) void drawGrid();
      else applyLive(next);
    } catch {
      /* keep the last good data */
    }
  }

  void (async () => {
    try {
      const [lv, rec, lg] = await Promise.all([getLiveMatches({ fresh: true }), getMatches({ perPage: 40 }), getLeagues().catch((): League[] => [])]);
      if (dead) return;
      live = lv;
      recent = rec.items;
      leagues = lg;
      setAmbient('', 'football');
      if (!live.length) filter = 'upcoming';
      drawHero();
      drawPills();
      await drawGrid();

      newsBox.append(
        lazySection({
          skeleton: h('div'),
          loader: async () => {
            const f = await getSportFeeds().catch(() => null);
            const hl = (f?.highlights || []).slice(0, 10);
            if (!hl.length) return null;
            return h(
              'section',
              null,
              h('div', { class: 'row-head', style: { marginTop: '28px' } }, h('h2', null, 'Highlights')),
              h(
                'div',
                { class: 'hl-row' },
                hl.map((x) =>
                  h(
                    x.url ? 'a' : 'div',
                    { class: 'hl', href: x.url || undefined, target: x.url ? '_blank' : undefined, rel: x.url ? 'noopener' : undefined },
                    img(x.cover, { alt: '' }),
                    h('b', null, x.title),
                    x.league ? h('span', null, x.league) : null
                  )
                )
              )
            );
          },
        })
      );

      newsBox.append(
        lazySection({
          skeleton: h(
            'div',
            { class: 'news' },
            Array.from({ length: 3 }, () => h('div', { class: 'sk', style: { aspectRatio: '16/10' } }))
          ),
          loader: async () => {
            const news = await getAnyNews();
            if (!news.length) return null;
            return h(
              'section',
              null,
              h('div', { class: 'row-head', style: { marginTop: '28px' } }, h('h2', null, 'Sports news')),
              h(
                'div',
                { class: 'news' },
                news.slice(0, 6).map((n) =>
                  h('article', { class: 'ncard' }, img(n.cover, { alt: '' }), h('div', { class: 'tx' }, h('b', null, n.title), n.summary ? h('span', null, n.summary) : null))
                )
              )
            );
          },
        })
      );

      timer = setInterval(() => {
        if (!document.hidden) void poll();
      }, POLL_MS);
    } catch (e) {
      heroSlot.remove();
      pillsBox.remove();
      gridBox.replaceChildren(h('div', { style: { paddingTop: 'calc(var(--bar-h) + 24px)' } }, errorBox(e, () => location.reload())));
    }
  })();

  return {
    el: page,
    destroy() {
      dead = true;
      clearInterval(timer);
    },
  };
}

/* -------------------------------------------------------- match theater */

let hlsLib: Promise<HlsConstructor | undefined> | null = null;

function loadHls(): Promise<HlsConstructor | undefined> {
  if (hlsLib) return hlsLib;
  hlsLib = new Promise<HlsConstructor | undefined>((res, rej) => {
    if (window.Hls) {
      res(window.Hls);
      return;
    }
    const s = document.createElement('script');
    s.src = 'https://cdn.jsdelivr.net/npm/hls.js@1/dist/hls.min.js';
    s.onload = () => res(window.Hls);
    s.onerror = () => {
      hlsLib = null;
      rej(new Error('Player library failed to load'));
    };
    document.head.append(s);
  });
  return hlsLib;
}

export function renderTheater(id: string): PageController {
  setHero(false);
  const page = h('div', { class: 'page' });
  const stageBox = h('div', { class: 'stage' });
  const serverBox = h('div', { class: 'servers' });
  const headBox = h('div', { class: 'mhead' });
  const side = h('aside', { class: 'side' });
  page.append(h('div', { class: 'theater' }, h('div', { class: 'stage-col' }, stageBox, serverBox, headBox), side));

  let dead = false;
  let hls: HlsInstance | null = null;
  let video: HTMLVideoElement | null = null;
  let poll: ReturnType<typeof setInterval> | undefined;
  let match: Match | null = null;
  let stream: MatchStreamResponse | null = null;
  let active = 0;
  let playerMode: 'auto' | 'native' | 'hlsjs' = 'auto';
  let usedNative = false;
  let blackT: ReturnType<typeof setTimeout> | undefined;
  let codecNote = '';

  stageBox.append(h('div', { class: 'sk', style: { position: 'absolute', inset: 0, borderRadius: 0 } }));
  side.append(h('div', { class: 'tabpanel' }, [0, 1, 2].map(() => h('div', { class: 'sk', style: { height: '56px' } }))));

  function destroyPlayer(): void {
    clearTimeout(blackT);
    try {
      hls?.destroy();
    } catch {
      /* noop */
    }
    hls = null;
    if (video) {
      video.pause();
      video.removeAttribute('src');
      video.load();
      video.remove();
    }
    video = null;
  }

  function overlayMsg(title: string, text: string, actions: DomChild[] = []): void {
    stageBox.append(
      h(
        'div',
        { class: 'pstate', style: { background: 'rgba(0,0,0,.7)', zIndex: 4 } },
        h(
          'div',
          { class: 'box' },
          h('h3', null, title),
          h('p', null, text),
          h('div', { style: { display: 'flex', gap: '8px', flexWrap: 'wrap', justifyContent: 'center' } }, actions)
        )
      )
    );
  }

  async function playSource(i: number): Promise<void> {
    active = i;
    destroyPlayer();
    stageBox.querySelectorAll('.pstate, iframe').forEach((n) => n.remove());
    drawServers();
    const s = stream?.streams[i];
    if (!s) {
      overlayMsg('No stream available', 'This match has no playable sources right now.');
      return;
    }
    if (s.type !== 'hls') {
      overlayMsg(s.title || 'External channel', 'This channel is hosted by a third-party site and can’t be embedded here.', [
        h('a', { class: 'btn btn-red btn-sm', href: s.url, target: '_blank', rel: 'noopener' }, icon('ext'), 'Open channel'),
      ]);
      return;
    }
    const v = h('video', { playsinline: true, controls: true, autoplay: true, muted: false });
    video = v;
    stageBox.prepend(v);
    const fail = () => {
      stageBox.querySelectorAll('.pstate').forEach((n) => n.remove());
      overlayMsg(
        'Stream couldn’t start',
        'The provider may restrict browser playback or the match may not be streaming yet.',
        [
          h('button', { class: 'btn btn-red btn-sm', onClick: () => void reload() }, icon('refresh'), 'Reload stream'),
          ...(stream?.streams || [])
            .filter((x) => x.type !== 'hls')
            .slice(0, 2)
            .map((x) => h('a', { class: 'btn btn-dark btn-sm', href: x.url, target: '_blank', rel: 'noopener' }, x.title)),
        ]
      );
    };
    try {
      const src = relayUrl(s.url, s.headers);
      const native = Boolean(v.canPlayType('application/vnd.apple.mpegurl'));
      let Hls: HlsConstructor | undefined;
      if (playerMode !== 'native') {
        try {
          Hls = await loadHls();
        } catch {
          Hls = undefined;
        }
        if (dead) return;
      }
      usedNative = !(Hls && Hls.isSupported()) || playerMode === 'native';
      if (usedNative) {
        if (!native) {
          fail();
          return;
        }
        v.src = src;
        v.addEventListener('error', fail, { once: true });
      } else if (Hls) {
        hls = new Hls({
          lowLatencyMode: false,
          liveSyncDurationCount: 3,
          maxBufferLength: 20,
          manifestLoadingMaxRetry: 2,
          levelLoadingMaxRetry: 2,
          fragLoadingMaxRetry: 3,
        });
        hls.loadSource(src);
        hls.attachMedia(v);
        hls.on(Hls.Events.MANIFEST_PARSED, (_ev, d) => {
          const vc = d.levels?.find((l) => l.videoCodec)?.videoCodec;
          codecNote = vc && 'MediaSource' in window && !MediaSource.isTypeSupported(`video/mp4;codecs="${vc}"`) ? vc : '';
        });
        hls.on(Hls.Events.ERROR, (_ev, d) => {
          if (d.fatal) fail();
        });
      }
      v.play().catch(() => {});
      clearTimeout(blackT);
      blackT = setTimeout(function chk() {
        if (dead || !video) return;
        if (!video.paused && video.readyState >= 2 && video.currentTime > 1 && video.videoWidth === 0) {
          blackHelp();
          return;
        }
        if (video.paused || video.readyState < 2) blackT = setTimeout(chk, 4000);
      }, 7000);
    } catch {
      fail();
    }
    v.addEventListener('timeupdate', syncState);
    v.addEventListener('pause', syncState);
  }

  function blackHelp(): void {
    if (stageBox.querySelector('.pstate')) return;
    const other = usedNative ? 'Try compatibility player' : 'Try native player';
    overlayMsg(
      'Sound but no picture',
      codecNote
        ? `This stream's video format (${codecNote}) isn't supported by your browser. Another server or device may work.`
        : 'Your browser is not showing this stream’s video. Switching player mode often fixes it.',
      [
        h(
          'button',
          {
            class: 'btn btn-red btn-sm',
            onClick: () => {
              playerMode = usedNative ? 'hlsjs' : 'native';
              void playSource(active);
            },
          },
          icon('refresh'),
          other
        ),
        h(
          'button',
          {
            class: 'btn btn-sm',
            onClick: (e: MouseEvent) => {
              (e.currentTarget as HTMLElement).closest('.pstate')?.remove();
            },
          },
          'Dismiss'
        ),
      ]
    );
  }

  function behind(): number {
    if (!video || !video.seekable?.length) return 0;
    return video.seekable.end(video.seekable.length - 1) - video.currentTime;
  }

  const syncBtn = h(
    'button',
    {
      class: 'sync-btn live',
      'aria-label': 'Sync to live',
      onClick: () => {
        if (video?.seekable?.length) {
          video.currentTime = video.seekable.end(video.seekable.length - 1) - 0.5;
          video.play().catch(() => {});
        }
      },
    },
    h('span', { class: 'dot' }),
    'Sync to live'
  );

  function syncState(): void {
    syncBtn.classList.toggle('live', behind() < 8 && !video?.paused);
  }

  async function reload(): Promise<void> {
    try {
      stream = await getMatchStream(id);
      void playSource(0);
    } catch (e) {
      toast(e instanceof Error ? e.message : 'Stream reload failed');
    }
  }

  function drawServers(): void {
    if (!stream) return;
    serverBox.replaceChildren(
      h('span', { class: 'lbl' }, 'Servers'),
      ...stream.streams.map((s, i) =>
        h(
          'button',
          { class: `pill ${i === active ? 'on red' : ''}`, onClick: () => void playSource(i) },
          s.type === 'hls' ? 'Server 1 • HLS' : s.title || `Channel ${i}`
        )
      ),
      h('button', { class: 'icon-btn', title: 'Reload stream', 'aria-label': 'Reload stream', onClick: () => void reload() }, icon('refresh'))
    );
  }

  function drawHead(): void {
    const m = match;
    if (!m) return;
    headBox.replaceChildren(
      h(
        'div',
        { class: 'row1' },
        stateBadge(m),
        isDerby(m) ? badge('DERBY', 'b-red') : null,
        badge('1080P 60FPS', 'b-outline hi'),
        (stream?.streams.length || 0) > 1 ? badge('MULTI-SERVER', 'b-outline hi') : null,
        h('span', { class: 'muted' }, [m.league, m.round && m.round.replace(m.league, '').trim()].filter(Boolean).join(' • '))
      ),
      h('h1', null, `${m.home.name} ${m.state === 'upcoming' ? 'vs' : `${m.home.score ?? 0} – ${m.away.score ?? 0}`} ${m.away.name}`)
    );
  }

  const tabs = ['Live Stats', 'Lineups', 'Other Matches'] as const;
  let tab = 0;
  let others: Match[] = [];
  let detail: MatchDetailResponse | null = null;

  function drawSide(): void {
    const bar = h(
      'div',
      { class: 'tabs', role: 'tablist' },
      tabs.map((t, i) =>
        h(
          'button',
          {
            role: 'tab',
            class: i === tab ? 'on' : '',
            'aria-selected': String(i === tab),
            onClick: () => {
              tab = i;
              drawSide();
            },
          },
          t
        )
      )
    );
    const body = h('div', { class: 'tabpanel', role: 'tabpanel' });
    if (tab === 0) {
      const m = match;
      const stats = detail?.stats;
      if (stats && typeof stats === 'object' && Object.keys(stats).length) {
        Object.entries(stats)
          .slice(0, 8)
          .forEach(([k, v]) => {
            const a = Number(v?.home ?? v?.[0]) || 0;
            const b = Number(v?.away ?? v?.[1]) || 0;
            if (a + b) body.append(statRow(k, a, b));
          });
      }
      if (!body.children.length) {
        const hv = m?.home.votes || 0;
        const av = m?.away.votes || 0;
        body.append(h('div', { class: 'note' }, 'Detailed live statistics aren’t published for this match yet.'));
        if (m && hv + av > 0) {
          body.append(h('div', null, h('div', { class: 'dd-title', style: { padding: '0 0 8px' } }, 'Fan prediction'), statRow('Votes', hv, av, m)));
        }
      }
    } else if (tab === 1) {
      const lu = detail?.lineups;
      body.append(h('div', { class: 'note' }, lu ? 'Lineups are being processed.' : 'Lineups haven’t been announced for this match.'));
    } else {
      if (!others.length) body.append(h('div', { class: 'note' }, 'No other live matches right now.'));
      else {
        body.append(
          h(
            'div',
            { class: 'other' },
            others.map((o) =>
              h(
                'button',
                { class: 'orow', onClick: () => openMatch(o) },
                h('span', { class: 'tn' }, crest(o.home), o.home.abbr || o.home.name),
                h('span', { class: 'sc' }, o.state === 'upcoming' ? fmtKick(o.start) : `${o.home.score ?? 0}–${o.away.score ?? 0}`),
                h('span', { class: 'tn r' }, o.away.abbr || o.away.name, crest(o.away)),
                h('span', { class: 'm' }, stateBadge(o), h('span', { class: 'lg' }, o.league))
              )
            )
          )
        );
      }
    }
    side.replaceChildren(bar, body);
  }

  function statRow(label: string, a: number, b: number, m?: Match): HTMLDivElement {
    const tot = a + b || 1;
    const pa = Math.round((a / tot) * 100);
    return h(
      'div',
      { class: 'statrow' },
      h(
        'div',
        { class: 'lab' },
        h('b', null, m ? `${m.home.abbr || 'H'} ${a}` : String(a)),
        h('span', null, label),
        h('b', null, m ? `${b} ${m.away.abbr || 'A'}` : String(b))
      ),
      h('div', { class: 'bar' }, h('i', { class: 'h', style: { width: `${pa}%` } }), h('i', { class: 'a', style: { width: `${100 - pa}%` } }))
    );
  }

  function uMarkMini(): SVGSVGElement {
    const s = document.createElementNS('http://www.w3.org/2000/svg', 'svg');
    s.setAttribute('viewBox', '0 0 24 24');
    s.setAttribute('width', '12');
    s.setAttribute('height', '12');
    s.innerHTML = '<path d="M4 3h5v11a3 3 0 0 0 6 0V3h5v11a8 8 0 0 1-16 0z" fill="#E50914"/>';
    return s;
  }
  stageBox.append(h('div', { class: 'wm' }, uMarkMini(), 'UCPRO LIVE'), h('div', { class: 'sync' }, syncBtn));

  void (async () => {
    const [st, det, lv] = await Promise.allSettled([getMatchStream(id), getMatchDetail(id), getLiveMatches()]);
    if (dead) return;
    stageBox.querySelectorAll('.sk').forEach((n) => n.remove());
    detail = det.status === 'fulfilled' ? det.value : null;
    others = (lv.status === 'fulfilled' ? lv.value : []).filter((x) => x.id !== id);
    if (detail?.match) match = detail.match;
    if (st.status === 'fulfilled') {
      stream = st.value;
      if (!match && st.value.match) {
        const sm = st.value.match;
        const scoreParts = String(sm.score || '').split('-');
        match = {
          id,
          kind: 'match',
          league: sm.league || '',
          leagueId: '',
          round: '',
          season: '',
          state: sm.isLive ? 'live' : 'ended',
          start: Number(sm.startTime) || 0,
          home: { id: '', name: sm.home || 'Home', score: Number(scoreParts[0]) || 0, logo: '', abbr: '', votes: 0 },
          away: { id: '', name: sm.away || 'Away', score: Number(scoreParts[1]) || 0, logo: '', abbr: '', votes: 0 },
          playPath: '',
          sources: [],
          highlights: [],
        };
      }
      if (match && st.value.match) match.state = st.value.match.isLive ? 'live' : match.state;
      drawHead();
      drawSide();
      if (match?.state === 'ended' && !stream.streams.length) overlayMsg('This match has ended', 'No replay is available.');
      else void playSource(0);
    } else {
      serverBox.remove();
      drawHead();
      drawSide();
      const reasonMsg = st.reason instanceof Error ? st.reason.message : 'Could not load the stream for this match.';
      overlayMsg('Stream unavailable', reasonMsg, [
        h('button', { class: 'btn btn-red btn-sm', onClick: () => location.reload() }, icon('refresh'), 'Try again'),
        h('button', { class: 'btn btn-dark btn-sm', onClick: () => closeOverlay('#/football') }, 'Back'),
      ]);
    }
    if (!match) headBox.replaceChildren(h('h1', null, 'Match'));
    poll = setInterval(async () => {
      if (document.hidden) return;
      try {
        const lv2 = await getLiveMatches({ fresh: true });
        const me = lv2.find((x) => x.id === id);
        if (me && match) {
          match.home.score = me.home.score;
          match.away.score = me.away.score;
          match.state = me.state;
          drawHead();
        }
        others = lv2.filter((x) => x.id !== id);
        if (tab === 2) drawSide();
      } catch {
        /* ignore */
      }
    }, POLL_MS);
  })();

  return {
    el: page,
    destroy() {
      dead = true;
      clearInterval(poll);
      destroyPlayer();
    },
  };
}
