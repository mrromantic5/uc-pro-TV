/** Edge-to-edge custom video player. Mounted only when the user presses Play (deferred media). */
import { h, icon, fmtClock, toast, append, img } from './ui';
import { ApiError, getTitleDetail, getDownloadLinks, buildProxyVideoUrl, relayUrl, getRecommendations } from './api';
import { watch } from './store';
import { isLite } from './net';
import { closeOverlay, navigate } from './routes';
import type {
  DomChild,
  DownloadLinks,
  DownloadQuality,
  DubOption,
  PlayerOverlayController,
  TitleDetail,
  TitleSubject,
} from './types';

const srtToVtt = (txt: string): string =>
  'WEBVTT\n\n' +
  txt
    .replace(/\r+/g, '')
    .replace(/(\d{2}:\d{2}:\d{2}),(\d{3})/g, '$1.$2')
    .replace(/^\d+\n(?=\d{2}:)/gm, '');

type MenuKind = 'quality' | 'subs' | 'audio' | null;

class EmptyStreamError extends Error {
  readonly empty = true;
  constructor() {
    super('empty');
  }
}

export interface MountPlayerParams {
  id: string;
  se?: number;
  ep?: number;
}

export function mountPlayer({ id, se, ep }: MountPlayerParams): PlayerOverlayController {
  const layer = document.getElementById('layer-player')!;
  const root = h('div', { class: 'player', role: 'dialog', 'aria-modal': 'true', 'aria-label': 'Video player' });
  layer.replaceChildren(root);
  document.body.classList.add('no-scroll');
  requestAnimationFrame(() => root.classList.add('show'));

  let dead = false;
  let title: TitleDetail | null = null;
  let links: DownloadLinks | null = null;
  let qi = 0;
  let srcList: string[] = [];
  let srcIdx = 0;
  let video: HTMLVideoElement | null = null;
  let hudTimer: ReturnType<typeof setTimeout> | undefined;
  let lastSave = 0;
  let dub: DubOption | null = null;
  let trailerMode = false;
  let subUrl: string | null = null;
  let resumeAt = 0;
  let wantPlay = true;
  let menuKind: MenuKind = null;
  const S = { se: se ?? 0, ep: ep ?? 0 };
  const ctl = new AbortController();

  const state = h('div', { class: 'pstate' });
  const showState = (kind: 'unavailable' | 'error', msg: string, actions: DomChild[] = []) => {
    stopPct();
    root.classList.remove('idle');
    state.replaceChildren(
      h(
        'div',
        { class: 'box' },
        h('h3', null, kind === 'unavailable' ? 'Stream currently unavailable' : 'Playback problem'),
        h('p', null, msg),
        h('div', { style: { display: 'flex', gap: '8px', flexWrap: 'wrap', justifyContent: 'center' } }, actions)
      )
    );
  };
  /* ---- percent loader: a centred box that counts 1 → 100 as the stream buffers ---- */
  const BUFFER_TARGET = 6; // seconds of video that must be buffered ahead for the counter to reach ~99
  interface PctUi {
    el: HTMLElement;
    num: HTMLElement;
    bar: HTMLElement;
    lbl: HTMLElement;
    raf: number;
    shown: number;
    target: number;
    t0: number;
    lastGain: number;
    finishing: boolean;
  }
  let pct: PctUi | null = null;

  const bufferedAhead = (v: HTMLVideoElement): number => {
    const t = v.currentTime || 0;
    const b = v.buffered;
    for (let i = 0; i < b.length; i++) {
      if (b.start(i) <= t + 0.6 && b.end(i) >= t) return b.end(i) - t;
    }
    return 0;
  };

  /** 0–99 from what is really buffered: waiting for headers ≈ 0–12, metadata ≈ 15, then buffer-ahead fills the rest. */
  const realProgress = (): number => {
    const v = video;
    if (!v || v.readyState === 0) return 0;
    const left = Number.isFinite(v.duration) ? Math.max(1, v.duration - (v.currentTime || 0)) : BUFFER_TARGET;
    const need = Math.min(BUFFER_TARGET, left);
    return 15 + Math.min(1, bufferedAhead(v) / need) * 84;
  };

  const paintPct = (p: PctUi, value: number): void => {
    const n = Math.max(1, Math.min(100, Math.round(value)));
    p.num.firstChild!.textContent = String(n);
    p.bar.style.setProperty('--p', String(n / 100));
  };

  const tickPct = (): void => {
    const p = pct;
    if (!p) return;
    const now = performance.now();
    if (!p.finishing) {
      let t = realProgress();
      /* before any data arrives, creep towards 12 so the box visibly works */
      if (t === 0) t = Math.min(12, ((now - p.t0) / 1000) * 3);
      if (t > p.target + 0.4) p.lastGain = now;
      p.target = Math.max(p.target, Math.min(99, t));
      const stalled = now - p.lastGain;
      p.el.classList.toggle('slow', stalled > 10000);
      p.lbl.textContent =
        stalled > 10000
          ? 'Slow network — try a lower quality (⚙)'
          : p.target < 15
            ? 'Connecting…'
            : p.target < 99
              ? 'Buffering…'
              : 'Starting…';
    }
    p.shown += (p.target - p.shown) * (p.finishing ? 0.4 : 0.14);
    paintPct(p, p.finishing && p.target - p.shown < 0.6 ? 100 : Math.min(p.shown, p.finishing ? 100 : 99));
    if (p.finishing && p.target - p.shown < 0.6) {
      paintPct(p, 100);
      p.el.classList.add('done');
      p.raf = 0;
      setTimeout(() => {
        if (pct === p) {
          state.replaceChildren();
          pct = null;
        }
      }, 260);
      return;
    }
    p.raf = requestAnimationFrame(tickPct);
  };

  const stopPct = (): void => {
    if (pct) cancelAnimationFrame(pct.raf);
    pct = null;
  };

  /** Playback is ready: run the count up to 100, then dissolve the box. */
  const finishLoading = (): void => {
    const p = pct;
    if (!p) {
      state.replaceChildren();
      return;
    }
    if (p.finishing) return;
    p.finishing = true;
    p.target = 100;
    p.lbl.textContent = 'Ready';
    p.el.classList.remove('slow');
  };

  const setLoading = (): void => {
    if (pct && !pct.finishing && state.contains(pct.el)) return; // already counting (repeated 'waiting' events)
    stopPct();
    const num = h('div', { class: 'num', 'aria-hidden': 'true' }, '1', h('small', null, '%'));
    const bar = h('div', { class: 'bar', 'aria-hidden': 'true' }, h('i'));
    const lbl = h('div', { class: 'lbl' }, 'Connecting…');
    const el = h('div', { class: 'pct', role: 'progressbar', 'aria-label': 'Loading video', 'aria-valuemin': '0', 'aria-valuemax': '100' }, num, bar, lbl);
    state.replaceChildren(h('div', { class: 'box' }, el));
    const now = performance.now();
    pct = { el, num, bar, lbl, raf: 0, shown: 1, target: 1, t0: now, lastGain: now, finishing: false };
    pct.raf = requestAnimationFrame(tickPct);
  };

  const isLoading = (): boolean => Boolean(pct);

  /* ---------------- HUD ---------------- */
  const titleEl = h('div', { class: 'title' });
  const back = h('button', { class: 'icon-btn', 'aria-label': 'Back', onClick: () => close() }, icon('left'));
  const top = h('div', { class: 'top' }, back, titleEl);
  const playBtnBig = h('button', { class: 'big', 'aria-label': 'Play/Pause', onClick: () => toggle() }, icon('play'));
  const skipB = h('button', { class: 'skip', 'aria-label': 'Back 10 seconds', onClick: () => seek(-10) }, icon('back10'), h('small', null, '10'));
  const skipF = h('button', { class: 'skip', 'aria-label': 'Forward 10 seconds', onClick: () => seek(10) }, icon('fwd10'), h('small', null, '10'));
  const center = h('div', { class: 'center' }, skipB, playBtnBig, skipF);
  const buf = h('div', { class: 'buf' });
  const cur = h('div', { class: 'cur' });
  const knob = h('div', { class: 'knob' });
  const tip = h('div', { class: 'tip' }, '0:00');
  const scrub = h(
    'div',
    { class: 'scrub', role: 'slider', 'aria-label': 'Seek', tabindex: '0', 'aria-valuemin': '0' },
    h('div', { class: 'rail' }, buf, cur),
    knob,
    tip
  );
  const timeEl = h('span', { class: 't' }, '0:00 / 0:00');
  const playSmall = h('button', { class: 'icon-btn', 'aria-label': 'Play/Pause', onClick: () => toggle() }, icon('play'));
  const volIn = h('input', { type: 'range', min: '0', max: '1', step: '0.05', value: '1', 'aria-label': 'Volume' });
  const muteBtn = h(
    'button',
    {
      class: 'icon-btn',
      'aria-label': 'Mute',
      onClick: () => {
        if (video) video.muted = !video.muted;
      },
    },
    icon('vol')
  );
  const nextBtn = h('button', { class: 'icon-btn', 'aria-label': 'Next episode', title: 'Next episode', hidden: true, onClick: () => goEp(nextEp()) }, icon('right'));
  const audioBtn = h(
    'button',
    { class: 'icon-btn', 'aria-label': 'Audio', title: 'Audio', hidden: true, onClick: (e: MouseEvent) => openMenu('audio', e) },
    icon('audio')
  );
  const subBtn = h('button', { class: 'icon-btn', 'aria-label': 'Subtitles', title: 'Subtitles', onClick: (e: MouseEvent) => openMenu('subs', e) }, icon('cc'));
  const qBtn = h('button', { class: 'icon-btn', 'aria-label': 'Quality', title: 'Quality', onClick: (e: MouseEvent) => openMenu('quality', e) }, icon('gear'));
  const fsBtn = h('button', { class: 'icon-btn', 'aria-label': 'Fullscreen', title: 'Fullscreen (F)', onClick: () => void fullscreen() }, icon('full'));
  const ctrls = h('div', { class: 'ctrls' }, playSmall, nextBtn, h('div', { class: 'vol' }, muteBtn, volIn), timeEl, h('span', { class: 'grow' }), audioBtn, subBtn, qBtn, fsBtn);
  const bot = h('div', { class: 'bot' }, scrub, ctrls);
  const menu = h('div', { class: 'pmenu', role: 'menu' });
  const hud = h('div', { class: 'hud' }, top, center, bot);
  const stage = h('div', { class: 'pstage' });
  append(stage, [state, hud, menu]);
  const info = h('div', { class: 'pinfo' });
  const side = h('aside', { class: 'pside' });
  root.append(h('div', { class: 'pwrap' }, h('div', { class: 'pmain' }, stage, info), side));

  /* ---------------- helpers ---------------- */
  const maxEp = (): number => title?.seasons.find((s) => s.se === S.se)?.maxEp || 0;
  const epList = (): number[] => title?.seasons.find((s) => s.se === S.se)?.episodes || [];
  const nextEp = (): number => epList().find((e) => e > S.ep) || 0;
  const hasNext = (): boolean => title?.type === 'series' && Boolean(nextEp());

  function bumpHud(): void {
    root.classList.remove('idle');
    clearTimeout(hudTimer);
    if (video && !video.paused && !menuKind) hudTimer = setTimeout(() => root.classList.add('idle'), 3000);
  }
  function toggle(): void {
    if (!video) return;
    if (video.paused) video.play().catch(() => {});
    else video.pause();
  }
  function seek(d: number): void {
    if (video && Number.isFinite(video.duration)) {
      video.currentTime = Math.max(0, Math.min(video.duration, video.currentTime + d));
      bumpHud();
    }
  }
  async function fullscreen(): Promise<void> {
    if (document.fullscreenElement) {
      try {
        screen.orientation?.unlock?.();
      } catch {
        /* ignore */
      }
      document.exitFullscreen().catch(() => {});
      return;
    }
    try {
      if (stage.requestFullscreen) {
        await stage.requestFullscreen();
        try {
          await screen.orientation?.lock?.('landscape');
        } catch {
          /* not supported */
        }
      } else {
        video?.webkitEnterFullscreen?.();
      }
    } catch {
      video?.webkitEnterFullscreen?.();
    }
  }
  const unlockOnExit = () => {
    if (!document.fullscreenElement) {
      try {
        screen.orientation?.unlock?.();
      } catch {
        /* ignore */
      }
    }
    root.classList.toggle('fs', Boolean(document.fullscreenElement));
  };
  document.addEventListener('fullscreenchange', unlockOnExit);

  function goEp(n: number): void {
    navigate(`#/watch/${id}/${S.se}/${n}`, { replace: true });
  }
  function close(): void {
    saveProgress(true);
    closeOverlay(`#/title/${id}`);
  }
  function saveProgress(force: boolean): void {
    if (!video || !title || trailerMode || !Number.isFinite(video.duration) || video.duration < 30) return;
    const now = Date.now();
    if (!force && now - lastSave < 5000) return;
    lastSave = now;
    watch.save(title, { se: S.se, ep: S.ep, pos: video.currentTime, dur: video.duration });
  }
  const setPlayIcon = (paused: boolean) => {
    for (const b of [playBtnBig, playSmall]) b.replaceChildren(icon(paused ? 'play' : 'pause'));
  };

  /* ---------------- seek bar ---------------- */
  let dragging = false;
  const ratioFrom = (e: PointerEvent): number => {
    const r = scrub.getBoundingClientRect();
    return Math.max(0, Math.min(1, (e.clientX - r.left) / r.width));
  };
  const paintScrub = (ratio: number) => {
    cur.style.transform = `scaleX(${ratio})`;
    scrub.style.setProperty('--x', `${ratio * scrub.clientWidth}px`);
    knob.style.left = '0';
  };
  scrub.addEventListener('pointerdown', (e: PointerEvent) => {
    if (!video?.duration) return;
    dragging = true;
    scrub.classList.add('drag');
    scrub.setPointerCapture(e.pointerId);
    paintScrub(ratioFrom(e));
  });
  scrub.addEventListener('pointermove', (e: PointerEvent) => {
    const r = ratioFrom(e);
    tip.textContent = fmtClock((video?.duration || 0) * r);
    tip.style.setProperty('--x', `${Math.max(0, Math.min(scrub.clientWidth - 40, r * scrub.clientWidth - 20))}px`);
    if (dragging) paintScrub(r);
  });
  const endDrag = (e: PointerEvent) => {
    if (!dragging) return;
    dragging = false;
    scrub.classList.remove('drag');
    if (video?.duration) video.currentTime = ratioFrom(e) * video.duration;
  };
  scrub.addEventListener('pointerup', endDrag);
  scrub.addEventListener('pointercancel', () => {
    dragging = false;
    scrub.classList.remove('drag');
  });
  scrub.addEventListener('keydown', (e: KeyboardEvent) => {
    if (e.key === 'ArrowLeft') {
      e.stopPropagation();
      seek(-5);
    } else if (e.key === 'ArrowRight') {
      e.stopPropagation();
      seek(5);
    }
  });

  /* ---------------- menus ---------------- */
  function openMenu(kind: Exclude<MenuKind, null>, e?: MouseEvent): void {
    e?.stopPropagation();
    if (menuKind === kind) {
      closeMenu();
      return;
    }
    menuKind = kind;
    const items: HTMLElement[] = [];
    if (kind === 'quality') {
      items.push(h('h4', null, 'Quality'));
      const qs = links?.qualities || [];
      qs.slice()
        .reverse()
        .forEach((q) => {
          const idx = qs.indexOf(q);
          items.push(opt(q.label + (q.locked ? ' (VIP)' : ''), qi === idx && !trailerMode, () => !q.locked && setQuality(idx)));
        });
      if (!qs.length) items.push(h('div', { class: 'note', style: { margin: '6px' } }, trailerMode ? 'Trailer only' : 'No alternatives'));
      items.push(h('h4', null, 'Speed'));
      [0.75, 1, 1.25, 1.5, 2].forEach((s) =>
        items.push(
          opt(s === 1 ? 'Normal' : `${s}×`, video?.playbackRate === s, () => {
            if (video) video.playbackRate = s;
          })
        )
      );
    } else if (kind === 'subs') {
      items.push(h('h4', null, 'Subtitles'));
      items.push(opt('Off', !subUrl, () => void setSubtitle(null)));
      const subs = normSubs();
      subs.forEach((s) => items.push(opt(s.label, subUrl === s.url, () => void setSubtitle(s))));
      if (!subs.length) {
        items.push(
          h(
            'div',
            { class: 'note', style: { margin: '6px', maxWidth: '240px' } },
            title?.subtitles?.length ? 'Subtitle files aren’t offered for this stream.' : 'No subtitles listed.'
          )
        );
      }
    } else if (kind === 'audio') {
      items.push(h('h4', null, 'Audio'));
      (title?.dubs || []).forEach((d) =>
        items.push(opt(d.lanName + (d.original ? ' (original)' : ''), dub ? dub.subjectId === d.subjectId : Boolean(d.original), () => void setDub(d)))
      );
    }
    menu.replaceChildren(...items);
    menu.classList.add('show');
    bumpHud();
  }

  const closeMenu = () => {
    menuKind = null;
    menu.classList.remove('show');
    bumpHud();
  };

  const opt = (label: string, on: boolean, fn: () => void): HTMLButtonElement =>
    h(
      'button',
      {
        class: on ? 'on' : '',
        role: 'menuitemradio',
        'aria-checked': String(Boolean(on)),
        onClick: (e: MouseEvent) => {
          e.stopPropagation();
          fn();
          closeMenu();
        },
      },
      h('span', { class: 'tick' }, icon('check')),
      label
    );

  root.addEventListener('click', (e: MouseEvent) => {
    if (menuKind && (!(e.target instanceof Node) || !menu.contains(e.target))) closeMenu();
  });

  const normSubs = () => (links?.subtitles || []).map((s) => ({ label: s.label, url: s.url }));

  async function setSubtitle(s: { label: string; url: string } | null): Promise<void> {
    video?.querySelectorAll('track').forEach((t) => t.remove());
    subUrl = s?.url || null;
    if (!s || !video) return;
    try {
      let res = await fetch(relayUrl(s.url)).catch(() => null);
      if (!res || !res.ok) res = await fetch(buildProxyVideoUrl(s.url));
      if (!res.ok) throw new Error('bad');
      let txt = await res.text();
      if (!txt.trim().startsWith('WEBVTT')) txt = srtToVtt(txt);
      const url = URL.createObjectURL(new Blob([txt], { type: 'text/vtt' }));
      const tr = h('track', { kind: 'subtitles', label: s.label, src: url, default: true });
      video.append(tr);
      tr.addEventListener('load', () => {
        tr.track.mode = 'showing';
      });
      tr.track.mode = 'showing';
    } catch {
      subUrl = null;
      toast('Couldn’t load that subtitle file');
    }
  }

  /* ---------------- sources ---------------- */
  function buildVideo(): void {
    video?.remove();
    const v = h('video', { playsinline: true, preload: 'auto' });
    video = v;
    v.addEventListener('click', () => {
      if (root.classList.contains('idle')) bumpHud();
      else toggle();
    });
    v.addEventListener('dblclick', () => void fullscreen());
    v.addEventListener('play', () => {
      setPlayIcon(false);
      bumpHud();
    });
    v.addEventListener('pause', () => {
      setPlayIcon(true);
      bumpHud();
      saveProgress(true);
    });
    v.addEventListener('waiting', setLoading);
    v.addEventListener('playing', finishLoading);
    v.addEventListener('canplay', () => {
      if (isLoading()) finishLoading();
    });
    v.addEventListener('loadedmetadata', () => {
      if (resumeAt && v.duration > resumeAt + 5) v.currentTime = resumeAt;
      resumeAt = 0;
      scrub.setAttribute('aria-valuemax', String(Math.floor(v.duration || 0)));
      if (wantPlay) {
        v.play().catch(() => {
          finishLoading();
          setPlayIcon(true);
        });
      }
    });
    v.addEventListener('timeupdate', () => {
      const d = v.duration || 0;
      const t = v.currentTime || 0;
      if (!dragging && d) paintScrub(t / d);
      timeEl.textContent = `${fmtClock(t)} / ${fmtClock(d)}`;
      scrub.setAttribute('aria-valuenow', String(Math.floor(t)));
      saveProgress(false);
    });
    v.addEventListener('progress', () => {
      const b = v.buffered;
      if (b.length && v.duration) buf.style.transform = `scaleX(${b.end(b.length - 1) / v.duration})`;
    });
    v.addEventListener('volumechange', () => {
      volIn.value = String(v.muted ? 0 : v.volume);
      muteBtn.replaceChildren(icon(v.muted || v.volume === 0 ? 'mute' : 'vol'));
    });
    v.addEventListener('ended', () => {
      watch.remove(id);
      if (hasNext() && !trailerMode) goEp(nextEp());
      else root.classList.remove('idle');
    });
    v.addEventListener('error', onVideoError);
    stage.insertBefore(v, stage.firstChild);
    volIn.oninput = () => {
      v.volume = Number(volIn.value);
      v.muted = v.volume === 0;
    };
  }

  function onVideoError(): void {
    if (dead || !video) return;
    if (srcIdx + 1 < srcList.length) {
      srcIdx++;
      setLoading();
      video.src = srcList[srcIdx];
      video.load();
      return;
    }
    showState('error', 'This stream couldn’t be played in the browser. Try another quality or open it directly.', [
      h('button', { class: 'btn btn-red btn-sm', onClick: () => startSources(srcList, video?.currentTime || 0) }, icon('refresh'), 'Retry'),
      links?.qualities?.[qi]?.direct
        ? h('a', { class: 'btn btn-dark btn-sm', href: links.qualities[qi].direct, target: '_blank', rel: 'noopener' }, icon('ext'), 'Open file')
        : null,
      !trailerMode && title?.trailer ? h('button', { class: 'btn btn-dark btn-sm', onClick: playTrailer }, 'Play trailer') : null,
    ]);
  }

  function startSources(list: string[], at = 0): void {
    srcList = list;
    srcIdx = 0;
    resumeAt = at;
    buildVideo();
    setLoading();
    if (video && srcList[0]) {
      video.src = srcList[0];
      video.load();
    }
    setPlayIcon(true);
  }

  // Prefer provider streamUrl first (direct CORS byte-range without Vercel serverless timeout),
  // then fall back to MovieBox-Pro video proxy and /api/relay.
  const sourcesFor = (q: DownloadQuality): string[] =>
    [
      q.stream,
      q.direct && buildProxyVideoUrl(q.direct),
      q.stream && relayUrl(q.stream),
      q.direct && relayUrl(q.direct),
    ].filter((x, i, a): x is string => Boolean(x) && a.indexOf(x) === i);

  function setQuality(i: number): void {
    if (!links || (i === qi && !trailerMode)) return;
    const t = video?.currentTime || 0;
    wantPlay = !video?.paused;
    qi = i;
    trailerMode = false;
    startSources(sourcesFor(links.qualities[i]), t);
    updateTitle();
  }

  function playTrailer(): void {
    if (!title?.trailer) return;
    trailerMode = true;
    wantPlay = true;
    startSources([relayUrl(title.trailer), buildProxyVideoUrl(title.trailer)].filter(Boolean), 0);
    updateTitle();
  }

  async function setDub(d: DubOption): Promise<void> {
    dub = d;
    wantPlay = !video?.paused;
    await resolve(video?.currentTime || 0);
  }

  function updateTitle(): void {
    titleEl.replaceChildren(
      title?.title || '',
      h(
        'small',
        null,
        trailerMode
          ? 'Trailer'
          : title?.type === 'series'
            ? `Season ${S.se} • Episode ${S.ep}${links?.qualities?.[qi] ? ` • ${links.qualities[qi].label}` : ''}`
            : links?.qualities?.[qi]?.label || ''
      )
    );
    nextBtn.hidden = !hasNext() || trailerMode;
    audioBtn.hidden = !((title?.dubs?.length || 0) > 1);
    renderInfo();
  }

  let descOpen = false;
  function renderInfo(): void {
    if (!title) return;
    const meta = [
      title.year,
      title.rating && `★ ${title.rating}`,
      title.type === 'series' ? 'Series' : 'Movie',
      title.genres?.slice(0, 3).join(' • '),
    ].filter((x): x is string => Boolean(x));

    const kids: HTMLElement[] = [
      h('h1', { class: 'ptitle' }, title.title),
      h('div', { class: 'pmeta' }, meta.map((m) => h('span', null, m))),
    ];
    if (links?.qualities?.length) {
      kids.push(
        h(
          'div',
          { class: 'pchips', 'aria-label': 'Quality' },
          links.qualities.map((q, i) =>
            h(
              'button',
              { class: `chip${i === qi && !trailerMode ? ' on' : ''}`, disabled: Boolean(q.locked), onClick: () => setQuality(i) },
              q.label + (q.locked ? ' · VIP' : '')
            )
          )
        )
      );
    }
    if (title.type === 'series') {
      const seasons = title.seasons.filter((x) => x.se > 0);
      if (seasons.length > 1) {
        kids.push(
          h(
            'div',
            { class: 'pchips' },
            seasons.map((x) =>
              h(
                'button',
                {
                  class: `chip${x.se === S.se ? ' on' : ''}`,
                  onClick: () => navigate(`#/watch/${id}/${x.se}/1`, { replace: true }),
                },
                `Season ${x.se}`
              )
            )
          )
        );
      }
      const eps = epList().length ? epList() : Array.from({ length: maxEp() }, (_, i) => i + 1);
      if (eps.length) {
        kids.push(
          h(
            'div',
            { class: 'peps' },
            eps.map((n) => h('button', { class: `ep${n === S.ep ? ' on' : ''}`, onClick: () => n !== S.ep && goEp(n) }, String(n)))
          )
        );
      }
    }
    if (title.desc) {
      kids.push(
        h(
          'p',
          {
            class: `pdesc${descOpen ? ' open' : ''}`,
            onClick: (e: MouseEvent) => {
              descOpen = !descOpen;
              (e.currentTarget as HTMLElement).classList.toggle('open', descOpen);
            },
          },
          title.desc
        )
      );
    }
    info.replaceChildren(...kids);
  }

  function renderRecs(list: TitleSubject[]): void {
    if (!list.length) return;
    side.replaceChildren(
      h('h3', { class: 'pside-h' }, 'More like this'),
      ...list.slice(0, 16).map((t) =>
        h(
          'a',
          { class: 'rec', href: `#/title/${t.id}` },
          img(t.cover, { alt: t.title }),
          h(
            'div',
            { class: 'ri' },
            h('b', null, t.title),
            h('span', null, [t.year, t.type === 'series' ? 'Series' : 'Movie', t.rating && `★ ${t.rating}`].filter(Boolean).join(' • '))
          )
        )
      )
    );
  }

  async function resolve(at = 0): Promise<void> {
    if (!title) return;
    setLoading();
    try {
      links = await getDownloadLinks(
        {
          subjectId: dub?.subjectId || id,
          detailPath: dub?.detailPath || title.detailPath,
          isMovie: title.type !== 'series',
          se: S.se,
          ep: S.ep,
        },
        { signal: ctl.signal }
      );
      if (dead) return;
      trailerMode = false;
      if (!links.available) throw new EmptyStreamError();
      const usable = links.qualities.filter((q) => !q.locked);
      /* slow link / Data Saver: start at the best quality up to 480p (or the smallest available) */
      const lowPick = isLite() ? [...usable].reverse().find((x) => x.height > 0 && x.height <= 480) || usable[0] : undefined;
      qi = Math.max(0, links.qualities.indexOf(lowPick || usable[usable.length - 1] || links.qualities[0]));
      const q = links.qualities[qi];
      const srcs = q ? sourcesFor(q) : links.bestUrl ? [buildProxyVideoUrl(links.bestUrl)] : [];
      if (!srcs.length) throw new EmptyStreamError();
      updateTitle();
      const saved = watch.get(id);
      const startAt = at || (saved?.se === S.se && saved?.ep === S.ep ? saved.pos : 0);
      startSources(srcs, startAt);
    } catch (e) {
      if (dead || (e instanceof ApiError && e.aborted)) return;
      links = links && links.available ? links : null;
      updateTitle();
      const isEmpty = e instanceof EmptyStreamError;
      const msg = isEmpty
        ? `No playable streams were returned for this ${title.type === 'series' ? 'episode' : 'title'}.`
        : e instanceof Error
          ? e.message
          : 'Could not load the stream.';
      const acts: DomChild[] = [
        title?.trailer ? h('button', { class: 'btn btn-red btn-sm', onClick: playTrailer }, icon('play'), 'Watch trailer') : null,
        isEmpty ? h('button', { class: 'btn btn-dark btn-sm', onClick: () => void resolve(at) }, icon('refresh'), 'Check again') : null,
        h('button', { class: 'btn btn-dark btn-sm', onClick: close }, 'Back to details'),
      ];
      showState(isEmpty ? 'unavailable' : 'error', msg, acts);
    }
  }

  /* ---------------- keyboard / activity ---------------- */
  const onKey = (e: KeyboardEvent) => {
    if (e.target instanceof Element && e.target.closest('input, select, textarea') && e.key !== 'Escape') return;
    const k = e.key.toLowerCase();
    if (k === ' ' || k === 'k') {
      e.preventDefault();
      toggle();
    } else if (k === 'arrowright' || k === 'l') seek(10);
    else if (k === 'arrowleft' || k === 'j') seek(-10);
    else if (k === 'f') void fullscreen();
    else if (k === 'm' && video) video.muted = !video.muted;
    else if (k === 'escape') {
      if (menuKind) closeMenu();
      else if (!document.fullscreenElement) close();
    }
    bumpHud();
  };
  document.addEventListener('keydown', onKey);
  (['pointermove', 'pointerdown', 'touchstart'] as const).forEach((ev) => root.addEventListener(ev, bumpHud, { passive: true }));
  const onFs = () => fsBtn.replaceChildren(icon(document.fullscreenElement ? 'exit' : 'full'));
  document.addEventListener('fullscreenchange', onFs);
  const onHide = () => saveProgress(true);
  addEventListener('pagehide', onHide);

  /* ---------------- boot ---------------- */
  setLoading();
  void (async () => {
    try {
      title = await getTitleDetail(id, { signal: ctl.signal });
      if (dead) return;
      const saved = watch.get(id);
      if (title.type === 'series') {
        const first = title.seasons.find((s) => s.se > 0) || { se: 1 };
        if (!S.se) S.se = saved?.se || first.se;
        if (!S.ep) S.ep = saved?.ep || 1;
      } else {
        S.se = 0;
        S.ep = 0;
      }
      updateTitle();
      getRecommendations(id)
        .then((r) => {
          if (!dead) renderRecs(r);
        })
        .catch(() => {});
      await resolve();
    } catch (e) {
      if (dead || (e instanceof ApiError && e.aborted)) return;
      const msg = e instanceof Error ? e.message : 'Could not load this title.';
      showState('error', msg, [h('button', { class: 'btn btn-dark btn-sm', onClick: close }, 'Back')]);
    }
  })();

  return {
    id,
    key: `${id}/${S.se}/${S.ep}`,
    destroy() {
      dead = true;
      stopPct();
      saveProgress(true);
      ctl.abort();
      clearTimeout(hudTimer);
      document.removeEventListener('keydown', onKey);
      document.removeEventListener('fullscreenchange', onFs);
      document.removeEventListener('fullscreenchange', unlockOnExit);
      try {
        screen.orientation?.unlock?.();
      } catch {
        /* ignore */
      }
      removeEventListener('pagehide', onHide);
      if (document.fullscreenElement) document.exitFullscreen?.().catch(() => {});
      if (video) {
        video.pause();
        video.removeAttribute('src');
        video.load();
      }
      root.classList.remove('show');
      setTimeout(() => {
        if (layer.firstChild === root) layer.replaceChildren();
      }, 200);
      if (!document.getElementById('layer-modal')?.firstChild) document.body.classList.remove('no-scroll');
    },
  };
}
