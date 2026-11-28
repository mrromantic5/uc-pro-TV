# UCPRO TV

**UCPRO TV** is a fast, TypeScript + Vite web application that unifies three entertainment hubs—**Movies & Series**, **Live Football**, and **Novel Reading**—into one cohesive, responsive interface built around a disciplined Red (`#E50914`), Black (`#0A0A0A` / `#000000`), and White (`#FFFFFF`) design system.

---

## Features

### 1. Movies & Series (Netflix-Style Hub)
- **Full-Bleed Hero Billboard** with auto-rotating featured titles, metadata badges, synopsis, and quick Play / More Info / My List actions.
- **Horizontal Content Carousels** including *Continue Watching* (with progress bars), *Top 10 on UCPRO TV* (ranked numerals), *Trending Now*, and lazy-loaded catalog rows.
- **Title Detail Modal** with season/episode selector, quality & download resolution (`360p`–`1080p`), cast & related crew profiles (`staffrel`), and similar title recommendations.
- **Custom Edge-to-Edge Video Player** with auto-hiding HUD, Red scrub bar, ±10s skip controls, quality & playback speed picker, subtitle loader (SRT → WebVTT conversion), audio/dub switcher, and local watch-progress resume.

### 2. Live Football
- **Featured Match Hero** with pulsing `● LIVE` indicator, team crests, tabular-numeral scores, live clock, and direct *Watch Live* CTA.
- **Matchday Filter Bar** for *All Live*, *Upcoming*, *Results*, recent dates, and individual leagues.
- **Match Theater View** with HLS live streaming (`hls.js`), multi-server switcher, *Sync to Live* button, live score polling, and side panel tabs for *Live Stats*, *Lineups*, and *Other Matches*.
- **Sports News & Highlights** lazy-loaded below the match grid.

### 3. Novel Reading
- **Discovery & Library View** with *Continue Reading* progress strip, curated popular catalog (infinite scroll), genre shelves, and instant inline search.
- **Novel Overview** with cover art, badges (`HOT`, `TOP RATED`, `ONGOING`, `COMPLETED`, `NEW CH.`), stats, tags, and a searchable/sortable chapter list supporting 500+ chapters.
- **Distraction-Free Reader** (`max-width: 68ch`) with auto-hiding toolbars, 2px top reading progress bar, silent `N+1` chapter prefetching past 70% scroll, chapter drawer, and an Appearance Drawer (font size, line height, Serif/Sans toggle, and **Obsidian**, **OLED**, or **Paper** themes).

### 4. Global UX & Performance
- **Global Search** across Movies & Series, Live Football, and Novels with debounced autocomplete suggestions.
- **My List & Local Persistence** (`localStorage`) for bookmarks, watch progress, reading history, and reader preferences—no account required.
- **Zero-CLS Skeleton Loaders** matching exact aspect ratios (`16:9`, `2:3`, match cards, and reader paragraphs).
- **Viewport-Triggered Lazy Loading** (`IntersectionObserver` with `300px` rootMargin) and deferred media player initialization.

---

## Quick Start

Requires **Node.js 18+**. Because the upstream API does not send browser CORS headers, UCPRO TV includes same-origin `/api/*` proxy & media relay middleware in both the Vite dev server and Vercel serverless functions.

```bash
npm install
npm run dev
```
Then open `http://localhost:5173`.

### Available Scripts
- `npm run dev` — Start Vite dev server with HMR and built-in `/api/*` proxy + HLS relay
- `npm run typecheck` — Run strict TypeScript type checks across frontend (`tsconfig.json`) and server/API (`tsconfig.server.json`)
- `npm run build` — Type-check and build production bundle into `dist/`
- `npm run preview` — Preview the production build locally with `/api/*` proxy enabled
- `npm start` — Run the standalone TypeScript server (`server.ts`) via `tsx`

---

## Project Structure

```text
ucpro tv/
├── index.html            # App shell, fonts, overlay mount layers
├── vite.config.ts        # Vite config + built-in /api proxy & relay middleware
├── tsconfig.json         # Strict TypeScript config for frontend (src/)
├── tsconfig.server.json  # Strict TypeScript config for API functions & server
├── server.ts             # Standalone Node.js TypeScript static server + /api proxy
├── api/                  # Vercel TypeScript serverless functions
│   ├── ping.ts           # Health check endpoint
│   ├── proxy.ts          # /api/* -> https://api.omegatech.app/api/* proxy
│   └── relay.ts          # Media/HLS relay with Referer/Origin headers & m3u8 rewriting
├── css/
│   └── styles.css        # Design tokens, layouts, badges, skeletons, animations
├── public/
│   ├── assets/           # Brand wordmark, U monogram mark, hub ambient SVGs
│   ├── favicon.svg       # Site favicon
│   └── diag.html         # Live endpoint diagnostics page
├── src/
│   ├── types.ts          # Shared domain models, OmegaTech API types, UI & store types
│   ├── main.ts           # App bootstrap and route table
│   ├── api.ts            # Unified OmegaTech API client, caching, throttling & normalizers
│   ├── routes.ts         # History-aware hash router & overlay navigation
│   ├── store.ts          # localStorage state (My List, watch/read progress, preferences)
│   ├── nav.ts            # Sticky top bar, mobile bottom nav, global search dropdown
│   ├── ui.ts             # Typed DOM builder, SVG icons, badges, skeletons, carousels
│   ├── movies.ts         # Hub 1: Hero billboard, carousels, genre catalog
│   ├── title.ts          # Title detail modal, episodes, downloads, cast dialog
│   ├── player.ts         # Custom HTML5 video player with HUD, subtitles & quality switching
│   ├── football.ts       # Hub 2: Live matches, filters, HLS match theater
│   ├── novels.ts         # Hub 3: Novel discovery, overview, chapter list
│   ├── reader.ts         # Distraction-free novel reader & appearance/TOC drawers
│   └── library.ts        # My List, Continue Watching/Reading, full search results
├── start.bat             # Windows launcher
└── vercel.json           # Vercel build & /api rewrite configuration
```

---

## API Configuration

All API requests are centralized in `src/api.ts` and target `https://api.omegatech.app` via the same-origin `/api/*` proxy:

| Service | Endpoint | Actions Used |
| --- | --- | --- |
| **MovieBox-Pro** | `/api/movie/MovieBox-pro` | `country`, `home`, `trending`, `suggest`, `search`, `filter`, `detail`, `recommend`, `staffrel`, `download`, `video` |
| **Sports** | `/api/Sport/Sport` (+ `match-detail`, `sport-feeds`, `sport-trend`) | `leagues`, `matches`, `live`, `stream`, `news`, `aggregate`, `info` |
| **Novel** | `/api/Novel/novel` | `search`, `content-list`, `recommend`, `chapters`, `chapter` |

- **Caching & Fair Use:** Stable metadata responses are cached in memory with TTLs and throttled to 6 concurrent requests. Signed download/stream URLs are never cached.
- **Custom API Base:** Set `window.UCPRO_API_BASE` before booting to target an alternate proxy or mirror.

---

## Keyboard Shortcuts

### Video Player
| Key | Action |
| --- | --- |
| `Space` / `K` | Play / Pause |
| `←` / `J` | Rewind 10 seconds |
| `→` / `L` | Forward 10 seconds |
| `M` | Mute / Unmute |
| `F` | Toggle Fullscreen |
| `Esc` | Close menu / Exit player |

### Novel Reader
| Key | Action |
| --- | --- |
| `←` / `→` | Previous / Next chapter |
| `Esc` | Close drawer / Exit reader |
