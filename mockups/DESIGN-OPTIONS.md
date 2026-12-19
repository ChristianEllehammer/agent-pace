# AgentPace — Five Website Design Directions

Research notes and five distinct, working HTML directions. Open any `design-*/index.html` directly in a browser. Screenshots live in `build/screenshots/mockup-{1..5}-*.png`.

## What the research says

- **Evil Martians, "We studied 100 dev tool landing pages"** — centered heroes with real product UI or live embeds win; pair one specific primary CTA with a GitHub/docs secondary action; close with a large final CTA. https://evilmartians.com/chronicles/we-studied-100-devtool-landing-pages-here-is-what-actually-works-in-2025
- **Raycast design reference** — near-black grounds, cards defined by 1px light borders and top inner highlights rather than fills, one loud accent in the hero, physical-feeling buttons/keycaps, floating nav. https://devdojo.com/inspiration/raycast
- **Linear / Resend / Vercel** — confident short headline, restrained palette, product shot doing the proof, terminal/code snippets where relevant. https://spell.sh/blog/best-saas-landing-pages
- **Apple product pages** — one idea per screen, objective product visuals, big quiet whitespace, alternating light and dark chapters. https://synqro.co/blog/best-websites
- **Swiss / International Typographic Style** — strict modular grid, flush-left asymmetric type, oversized sans, numbered sections, one signal accent. https://save.design/elements/swiss-style-websites · https://socialanimal.dev/blog/swiss-style-web-design-grid/
- **Classic Mac OS (System 6/7)** — platinum window chrome, pinstripe active title bars, beveled buttons, menu bar with a live menu extra, hard pixel icons. https://system7.style/ · https://sakofchit.github.io/system.css/
- **Terminal / man-page aesthetic** — warm charcoal instead of pure black, cream text, restrained acid accent, README/man-page structure, real commands and copyable output; avoid lazy green-on-black costume. https://www.skillsui.app/blog/terminal-ui-design · https://3pt.co.jp/design-library/patterns/terminal-mono
- **Neo-brutalism** — thick strokes, hard offset shadows, saturated flat colour blocks, characterful display type, deliberate asymmetry. https://www.nngroup.com/articles/neobrutalism · https://reallygooddesigns.com/neo-brutalist-website-examples

## 1. System 7 — `design-1-system7/`

A love letter to classic Mac shareware, made literal for a Mac utility.

- **Research basis:** System 7 chrome, pinstriped title bars, beveled buttons, menu bar extra and desktop icons.
- **Type:** Pixelify Sans (display/UI), IBM Plex Mono (body).
- **Palette:** dithered platinum desktop, warm paper, black 1px borders, teal/coral/blue status bars.
- **Moments:** hero as a Quota Studio window, floating Pacing Lab window with live sliders, Finder-style providers window, widget cards, "About This Mac" security and Terminal install.
- **Best for:** maximum memorability and Mac heritage; strongest with the indie/dev audience.

## 2. Clean Light — `design-2-clean-light/`

A calm, Apple-grade product story that lets real widgets carry the page.

- **Research basis:** Apple's one-idea-per-screen chapters, Raycast's restrained accent and actual-UI hero, dark contrast band.
- **Type:** Instrument Sans (display + body), Geist Mono (eyebrows/labels).
- **Palette:** #f5f5f7 and white, ink #1d1d1f, teal accent, native widget status colours.
- **Moments:** macOS Notification Center + iPhone desktop scene, light interactive Pacing Lab card, full black widget band, six quiet feature cards, security sheet, install cards.
- **Best for:** broadest audience and the safest premium feel; looks like a shipped consumer product.

## 3. Swiss Signal — `design-3-swiss-signal/`

An industrial typographic poster turned into a dense product data sheet.

- **Research basis:** Swiss grid pillars (modular 12-column grid, flush-left, asymmetric), signal yellow accent, numbered sections, data tables.
- **Type:** Archivo variable (expanded display), IBM Plex Mono (specs/data).
- **Palette:** cool paper #f1f0eb, ink #101010, signal yellow #ffe600, status red/blue used only for data.
- **Moments:** oversized "NEVER RUN OUT MID-TASK." poster, black telemetry board with 76/28/64 readouts, instrument-style Pacing Lab with live SVG chart, 6-panel widget catalogue, feature index rows, black "PRIVATE BY DEFAULT." security block, huge closing typography.
- **Best for:** a bold, design-forward identity that still reads as engineered and data-first.

## 4. Man Page — `design-4-terminal/`

A terminal-native manual where every pixel is monospace and every claim is inspectable.

- **Research basis:** modern terminal aesthetic (warm charcoal, cream, one lime signal), man page / README structure, real commands and copyable output.
- **Type:** IBM Plex Mono 400/500/600 only.
- **Palette:** warm charcoal #141311, cream #ece7da, tobacco rules, acid lime #c9f25e, coral/blue only for status.
- **Moments:** `$ agentpace --status` hero with live status table and ticked meters, Pacing Lab as an inline shell instrument, providers as a man-page table, six widgets as wireframe spec boxes, copyable install block with `[ ok ]` output, `?` FAQ.
- **Best for:** developer trust and a no-marketing, high-signal voice.

## 5. Widget Pop — `design-5-widget-pop/`

A cheerful, tactile neo-brutalist toybox that makes quota tracking feel friendly.

- **Research basis:** neo-brutalist thick borders + offset shadows + saturated flat colours, Bricolage Grotesque's characterful display type, kinetic ticker.
- **Type:** Bricolage Grotesque (display), Geist (body), Geist Mono (micro labels).
- **Palette:** cream #fff5e1, ink #121210, cobalt #2f4bff, lime #c9f73f, coral #ff5b37, sky/pink accents.
- **Moments:** sticker collage hero with rotated quota cards and "NO COOKIES" seal, scrolling provider ticker, chunky two-card Pacing Lab, cobalt widget showcase grid, hard-shadow feature cards, lime security band, giant closing CTA.
- **Best for:** standing out on social/link shares and feeling approachable rather than corporate.

## Shared implementation notes

- All five are single-file HTML + CSS + tiny vanilla JS; fonts are self-hosted in `mockups/fonts/`; app icons/provider marks reuse `site/assets/`.
- All copy, sample data and URLs agree with the real app (macOS 14+, iOS 17+, MIT, 8 providers, 6 Mac layouts, 2 Lock Screen widgets, no cookies/telemetry).
- Every direction includes interactive pacing sliders and responsive layouts down to 390 px.
