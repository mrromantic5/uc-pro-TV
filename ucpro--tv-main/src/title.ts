/** Title detail modal: backdrop, specs, quality/download, seasons & episodes, cast, similar titles. */
import {
  h,
  icon,
  img,
  badge,
  uMark,
  lazySection,
  skRow,
  carousel,
  posterCard,
  specBadges,
  fmtDuration,
  fmtSize,
  myListButton,
  errorBox,
} from './ui';
import { getTitleDetail, getRecommendations, getDownloadLinks, getStaffRelated } from './api';
import { watch } from './store';
import { closeOverlay, openTitle, playTitle } from './routes';
import type { CastMember, StyleMap, TitleDetail, TitleOverlayController } from './types';

export function mountTitle(id: string): TitleOverlayController {
  const layer = document.getElementById('layer-modal')!;
  const prevFocus = document.activeElement instanceof HTMLElement ? document.activeElement : null;
  const modal = h('div', { class: 'modal', role: 'dialog', 'aria-modal': 'true', 'aria-label': 'Title details' });
  const backdrop = h('div', { class: 'backdrop' }, modal);
  const closeBtn = h('button', { class: 'close', 'aria-label': 'Close', onClick: () => closeOverlay() }, icon('x'));
  backdrop.addEventListener('mousedown', (e: MouseEvent) => {
    if (e.target === backdrop) closeOverlay();
  });
  const onKey = (e: KeyboardEvent) => {
    if (e.key === 'Escape' && !document.getElementById('layer-player')?.firstChild) closeOverlay();
  };
  document.addEventListener('keydown', onKey);
  modal.append(closeBtn, skeleton());
  layer.replaceChildren(backdrop);
  document.body.classList.add('no-scroll');
  requestAnimationFrame(() => backdrop.classList.add('show'));
  closeBtn.focus({ preventScroll: true });

  let dead = false;
  getTitleDetail(id)
    .then((t) => {
      if (dead) return;
      modal.replaceChildren(closeBtn, content(t));
    })
    .catch((e) => {
      if (!dead) {
        modal.replaceChildren(
          closeBtn,
          h(
            'div',
            { style: { padding: '56px 24px 32px' } },
            errorBox(e, () => {
              layer.replaceChildren();
              mountTitle(id);
            })
          )
        );
      }
    });

  return {
    id,
    destroy() {
      dead = true;
      document.removeEventListener('keydown', onKey);
      if (!document.getElementById('layer-player')?.firstChild) document.body.classList.remove('no-scroll');
      backdrop.classList.remove('show');
      setTimeout(() => {
        if (layer.firstChild === backdrop) layer.replaceChildren();
      }, 220);
      prevFocus?.focus({ preventScroll: true });
    },
  };
}

function skeleton(): HTMLDivElement {
  const s = (st: StyleMap) => h('div', { class: 'sk', style: st });
  return h(
    'div',
    { 'aria-hidden': 'true' },
    h(
      'div',
      { class: 'banner' },
      h('div', { class: 'sk', style: { position: 'absolute', inset: '0', borderRadius: '0' } }),
      h(
        'div',
        { class: 'over' },
        s({ height: '40px', width: '55%' }),
        s({ height: '14px', width: '35%' }),
        h('div', { style: { display: 'flex', gap: '10px' } }, s({ height: '44px', width: '120px' }), s({ height: '44px', width: '150px' }))
      )
    ),
    h('div', { class: 'body' }, s({ height: '14px', width: '90%' }), s({ height: '14px', width: '70%' }), s({ height: '120px', width: '100%' }))
  );
}

function content(t: TitleDetail): HTMLDivElement {
  const isSeries = t.type === 'series';
  const seasons = isSeries ? t.seasons.filter((s) => s.se > 0 && s.maxEp > 0) : [];
  const saved = watch.get(t.id);
  const specs = specBadges(t);
  const resAll = [...new Set(t.seasons.flatMap((s) => s.resolutions))].sort((a, b) => a - b);

  const meta = h('div', { class: 'meta-row' });
  const bits: Array<string | Node | false | null | undefined> = [
    t.rating ? h('span', { class: 'match' }, `★ ${t.rating}`) : null,
    t.year,
    isSeries ? (seasons.length ? `${seasons.length} season${seasons.length > 1 ? 's' : ''}` : 'Series') : fmtDuration(t.duration),
    t.country,
  ];
  bits
    .filter((b): b is string | Node => Boolean(b))
    .forEach((b, i) => {
      if (i) meta.append(h('span', { class: 'sep' }, '•'));
      meta.append(b instanceof Node ? b : h('span', null, b));
    });
  specs.forEach((s) => meta.append(badge(s, 'b-outline hi')));

  const resumeLabel = saved ? (isSeries ? `Resume S${saved.se || 1}:E${saved.ep || 1}` : 'Resume') : 'Play';
  const play = () =>
    saved
      ? playTitle(t, isSeries ? saved.se : undefined, saved?.ep)
      : playTitle(t, isSeries ? seasons[0]?.se || 1 : undefined, 1);

  const banner = h(
    'div',
    { class: 'banner' },
    img(t.trailerCover || t.still || t.cover, { alt: '', eager: true }),
    h(
      'div',
      { class: 'over' },
      h(
        'div',
        {
          class: 'tagline',
          style: { display: 'flex', alignItems: 'center', gap: '8px', fontSize: '11px', fontWeight: 800, letterSpacing: '.16em' },
        },
        uMark('umark'),
        'UCPRO'
      ),
      h('h1', null, t.title),
      h(
        'div',
        { style: { display: 'flex', gap: '10px', flexWrap: 'wrap' } },
        h('button', { class: 'btn btn-red', onClick: play }, icon('play'), resumeLabel),
        myListButton(t, { label: true, round: false })
      )
    )
  );

  const facts = h(
    'div',
    { class: 'facts' },
    t.genres.length > 0 ? h('div', null, h('b', null, 'Genres'), t.genres.join(', ')) : null,
    t.country ? h('div', null, h('b', null, 'Country'), t.country) : null,
    t.subtitles.length > 0
      ? h('div', null, h('b', null, 'Subtitles'), t.subtitles.slice(0, 6).join(', '), t.subtitles.length > 6 ? ` +${t.subtitles.length - 6}` : '')
      : null,
    t.dubs.length > 1 ? h('div', null, h('b', null, 'Audio'), `${t.dubs.length} languages`) : null,
    t.ratingCount > 0 ? h('div', null, h('b', null, 'IMDb votes'), t.ratingCount.toLocaleString()) : null
  );

  const body = h(
    'div',
    { class: 'body' },
    h(
      'div',
      { class: 'cols' },
      h('div', { style: { display: 'grid', gap: '14px' } }, meta, h('p', { class: 'desc' }, t.desc || t.metaDesc || 'No synopsis available.')),
      facts
    )
  );

  /* ---- seasons & episodes (series) ---- */
  const dl = { se: isSeries ? saved?.se || seasons[0]?.se || 1 : 0, ep: isSeries ? saved?.ep || 1 : 0 };
  const dlBox = h('div');
  if (isSeries && seasons.length) {
    const sel = h(
      'select',
      { 'aria-label': 'Season' },
      seasons.map((s) => h('option', { value: s.se, selected: s.se === dl.se }, `Season ${s.se}`))
    );
    const list = h('div', { class: 'eplist' });
    const countSpan = h('span', { class: 'muted' });
    const draw = () => {
      const s = seasons.find((x) => x.se === dl.se) || seasons[0];
      countSpan.textContent = `${s.episodes.length} episodes`;
      list.replaceChildren(
        ...s.episodes.map((ep) => {
          const w = saved && saved.se === s.se && saved.ep === ep ? saved : null;
          return h(
            'div',
            {
              class: 'ep',
              role: 'button',
              tabindex: '0',
              onClick: () => playTitle(t, s.se, ep),
              onKeydown: (e: KeyboardEvent) => {
                if (e.key === 'Enter') playTitle(t, s.se, ep);
              },
            },
            h('span', { class: 'n' }, String(ep)),
            h('b', null, `Episode ${ep}`),
            w ? h('span', { class: 'pg', 'aria-label': 'Progress' }, h('i', { style: { width: `${Math.round((w.pos / w.dur) * 100)}%` } })) : null,
            h(
              'button',
              {
                class: 'round-btn',
                'aria-label': `Download options for episode ${ep}`,
                title: 'Download options',
                onClick: (e: MouseEvent) => {
                  e.stopPropagation();
                  dl.se = s.se;
                  dl.ep = ep;
                  renderDl();
                  dlBox.scrollIntoView({ block: 'nearest', behavior: 'smooth' });
                },
              },
              icon('dl')
            ),
            h('span', { class: 'round-btn', 'aria-hidden': 'true' }, icon('play'))
          );
        })
      );
    };
    sel.addEventListener('change', () => {
      dl.se = Number(sel.value);
      dl.ep = 1;
      draw();
      renderDl();
    });
    draw();
    body.append(h('section', null, h('div', { class: 'sect-title' }, 'Episodes'), h('div', { class: 'seasonbar' }, sel, countSpan), list));
  } else if (isSeries) {
    body.append(h('div', { class: 'note' }, 'Season and episode details aren’t available for this series yet.'));
  }

  /* ---- quality / download ---- */
  function renderDl(): void {
    const head = h('div', { class: 'sect-title' }, isSeries ? `Quality & downloads — S${dl.se}:E${dl.ep}` : 'Quality & downloads');
    const chips = h(
      'div',
      { class: 'tagrow', style: { marginBottom: '12px' } },
      ['360p', '480p', '720p', '1080p', '4K'].map((l) => {
        const px = l === '4K' ? 2160 : parseInt(l, 10);
        const has = resAll.includes(px);
        return h(
          'span',
          {
            class: `b b-outline ${has ? 'hi' : ''}`,
            style: { opacity: has || !resAll.length ? 1 : 0.35 },
            title: has ? 'Available for this title' : 'Not listed for this title',
          },
          l
        );
      })
    );
    const out = h('div');
    const btn = h('button', { class: 'btn btn-dark btn-sm', onClick: resolve }, icon('dl'), 'Get download links');
    dlBox.replaceChildren(head, chips, btn, out);
    async function resolve(): Promise<void> {
      btn.disabled = true;
      out.replaceChildren(
        h(
          'div',
          { class: 'qgrid' },
          [0, 1, 2].map(() => h('div', { class: 'sk', style: { height: '62px', borderRadius: '6px' } }))
        )
      );
      try {
        const r = await getDownloadLinks({ subjectId: t.id, detailPath: t.detailPath, isMovie: !isSeries, se: dl.se, ep: dl.ep });
        btn.remove();
        if (!r.available) {
          out.replaceChildren(
            h('div', { class: 'note' }, `Stream currently unavailable for this ${isSeries ? 'episode' : 'title'}. Try another episode or check back later.`)
          );
          return;
        }
        out.replaceChildren(
          h(
            'div',
            { class: 'qgrid' },
            r.qualities.map((q) =>
              h(
                'div',
                { class: 'qitem' },
                h('div', { class: 'grow' }, h('b', null, q.label), h('span', null, [q.format?.toUpperCase(), fmtSize(q.size)].filter(Boolean).join(' • '))),
                q.locked
                  ? badge('VIP', 'b-outline')
                  : h('a', { href: q.download, target: '_blank', rel: 'noopener', 'aria-label': `Download ${q.label}`, title: 'Download' }, icon('dl'))
              )
            )
          )
        );
      } catch (e) {
        btn.disabled = false;
        out.replaceChildren(errorBox(e, () => void resolve()));
      }
    }
  }
  renderDl();
  body.append(h('section', null, dlBox));

  /* ---- cast ---- */
  if (t.stars.length) {
    body.append(
      h(
        'section',
        null,
        h('div', { class: 'sect-title' }, 'Cast & crew'),
        h(
          'div',
          { class: 'cast' },
          t.stars.slice(0, 16).map((s) =>
            h(
              'button',
              { class: 'p p-btn', type: 'button', 'aria-label': `About ${s.name}`, onClick: () => openStaff(s) },
              img(s.avatar, { cls: '', alt: s.name, fallback: s.name?.[0] || '' }),
              h('b', null, s.name),
              h('span', null, s.role || '')
            )
          )
        )
      )
    );
  }

  /* ---- similar titles (lazy) ---- */
  body.append(
    lazySection({
      skeleton: skRow({ count: 6 }),
      rootMargin: '300px',
      loader: async () => {
        const recs = await getRecommendations(t.id);
        if (!recs.length) return null;
        return carousel({
          title: 'More like this',
          items: recs,
          renderCard: (x) => posterCard(x, { onOpen: openTitle, onPlay: (y) => playTitle(y) }),
        });
      },
    })
  );

  return h('div', null, banner, body);
}

/* Endpoint #9 — staffrel: related people for a cast/crew member */
function openStaff(s: CastMember): void {
  const body = h('div', { class: 'staff-collabs' }, h('div', { class: 'loader' }));
  const close = () => {
    dlg.classList.remove('show');
    setTimeout(() => dlg.remove(), 200);
    document.removeEventListener('keydown', esc, true);
  };
  const esc = (e: KeyboardEvent) => {
    if (e.key === 'Escape') {
      e.stopPropagation();
      close();
    }
  };
  const dlg = h(
    'div',
    { class: 'staff-dialog', role: 'dialog', 'aria-modal': 'true', 'aria-label': s.name },
    h(
      'div',
      { class: 'staff-card' },
      h('button', { class: 'close staff-close', 'aria-label': 'Close', onClick: close }, icon('x')),
      h(
        'div',
        { class: 'staff-head' },
        h('div', { class: 'ph' }, img(s.avatar, { alt: s.name, fallback: s.name?.[0] || '' })),
        h('div', { class: 'staff-info' }, h('h3', null, s.name), h('p', null, [s.type, s.role].filter(Boolean).join(' • ')))
      ),
      body
    )
  );
  dlg.addEventListener('mousedown', (e: MouseEvent) => {
    if (e.target === dlg) close();
  });
  document.addEventListener('keydown', esc, true);
  document.body.append(dlg);
  requestAnimationFrame(() => dlg.classList.add('show'));

  getStaffRelated(s.id)
    .then((r) => {
      const items = r.items.filter((x) => x.id !== s.id);
      if (!items.length) {
        body.replaceChildren(h('p', { class: 'staff-bio' }, 'No related profiles available.'));
        return;
      }
      body.replaceChildren(
        h('div', { class: 'sect-title' }, 'Related people'),
        h(
          'div',
          { class: 'collab-grid' },
          items.slice(0, 12).map((x) =>
            h(
              'div',
              { class: 'collab-card', title: x.bio || x.name },
              h('div', { class: 'ph' }, img(x.avatar, { alt: x.name, fallback: x.name?.[0] || '' })),
              h('div', null, h('b', null, x.name), h('span', null, x.works ? `${x.works} titles` : x.role))
            )
          )
        )
      );
    })
    .catch(() => body.replaceChildren(h('p', { class: 'staff-bio' }, 'Could not load related profiles.')));
}
