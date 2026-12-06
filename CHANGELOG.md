# Changelog / Nhật ký thay đổi

## 0.10.2 — 2026-12-06 — Lab preview

- macOS: increase sidebar transparency during music playback (Light Minimal 12% tint, dark themes 20% tint; previously 30%). Preserve navigation text, selection and normal library browsing surfaces.
- Includes the refined cover blur and shared titlebar backdrop from the experimental branch. No stable publication or main update.

## 0.10.1 — 2026-12-06 — fix release candidate / ứng viên bản sửa lỗi

- macOS: keep app theme consistent during music playback, use a light album scrim for Light Minimal, correct settings and song editor colors, and improve selected-track and artwork contrast.
- Windows: contrast-aware accent buttons and controls, coherent light playback backdrop and fullscreen surfaces.
- Native visual CI: five themes, 119 Mac window captures and 55 WPF renders in the previous 0.10.0 test run; fix false contrast failures caused by downsampling text. The 0.10.1 build must pass its own tests.
- Local updater v14: include the repository LICENSE in sparse checkout so installation from source works with the new license packaging.
- Preserve third-party notices; stable redistribution review remains pending.

## 0.10.0 — 2026-12-05 — release candidate / ứng viên phát hành

- Video: pointer-focused zoom, rotation/pan and reversible edge paging; fullscreen/PiP, subtitle tools and TV output.
- Music: adjacent-track artwork/metadata/lyrics prewarming, rapid Next/Previous, continuous cover/background handoff, timed lyrics typography, LRCLIB contribution validation, local AI Free analysis export.
- Photos: Finder sibling discovery, transient filmstrip, fast arrow navigation, zoomed edge paging, slideshow background music and paired portrait presentation.
- IPTV/HLS: source/group/channel controls, actual channel title in transport, stream switching and recovery.
- Native TV: automatic external-display shortcut beside Cast; shared zoom/rotation/pan and music presentation; LAN receiver is a separate mode.
- Library: persisted index/cache, local Bayesian recommendations, mixed collections, restoration and search.
- UI: consistent outline utility icons, original filled media buttons, adjustable transport sizing, and Swift 6.4 lifecycle type-inference fixes.
- Unified version 0.10.0 on Mac and Windows; rewritten eight localized READMEs (Vietnamese/English detailed guides, six translated feature summaries). Added six selectable Beta UI translations: Simplified Chinese, Japanese, Korean, Russian, Spanish and French, with English fallback; full English/Vietnamese catalog validation retained. Latest archived screenshots are labelled by their actual source/version, not relabelled as 0.10.0.
- Release is not certified until both native builds, playback/UI/localization gates and distribution-license review pass. Do not infer a published tag from this entry.

## 2026-12-04 — AI lyrics recognition fallback (Lab)

- Updated Vietnamese and English AI lyrics prompts on macOS and Windows to prioritize listening to the attached recording, reusing existing ASR models, self-provisioning compatible models when the AI runtime permits, vocal separation, and forced alignment before spectrum-only estimates.
- Explicitly distinguish cloud/local model availability, actual inference and timing evidence; retain permitted-output limits, UTF-8 LRC/TXT and timestamped credit. This changes generated instructions, not the native app's model runtime. No model download is initiated by the app itself. Native build and screenshot verification pending.

## 2026-12-04 — LRCLIB search fallback (Lab)

- macOS manual and automatic lyrics lookup now try structured title/artist queries, normalized spelling and shorter title fragments when full metadata misses indexed tracks. Manual results retain alternate artists and versions; automatic selection keeps its existing match and duration checks.
- Regression case: `Chi Can Em Vui De Anh Duoc Vui` / `Ung Dai Ve` also tries `chi can em duoc vui`. Live API, native build and screenshots remain unverified; no Stable release.

## 2026-12-04 — Liquid glow without floating circles (Lab)

- Removed the five bass-triggered floating droplets from the macOS Liquid glow spectrum, including its preset preview. Retained wave layers, color palette, mesh, reflection and edge fade. Windows Liquid glow already renders without these droplets; other presets are unchanged. Native build and screenshot verification pending.

## 2026-12-04 — AI Free button clarification (Lab)

- Added a compact secondary line to the AI Free TXT export button on macOS and Windows, in Vietnamese and English, clarifying its intended use for free AI or when limits are reached. Export behavior is unchanged; external service limits still apply. Native build and screenshot verification pending.

## 2026-12-04 — Softer spectrum edges (Lab)

- Added a symmetric alpha fade over the outer 8.5% of wave-style spectra on macOS and Windows, including preset previews. Stroke, fill and glow blend into the existing background; center, size, colors and audio response remain unchanged. Bar and radial presets are untouched.
- Native build and screenshot verification pending; no Stable release.

## 2026-12-04 — Open Media Player Lab

- Continued the complete development history from `762a0ff` on `experiment/open-media-player-lab`.
- Retargeted preview CI, source-build and archived Mac launchers, version fetch, Windows artifact filtering, and multilingual README links to Lab. Added a desktop command launcher for latest Lab HEAD.
- Removed the historical one-off 0.9.226 publishing workflow from Lab; no automatic Stable release. Old demo remains historical pending GitHub repository default-branch migration.

## 2026-12-04 — AI Free lyrics export (experimental)

- Added native local FFT, energy, spectral onset, tempo and harmonic-repeat candidates on macOS and Windows. Export a single UTF-8 TXT with current/imported lyrics or local sidecars from the Import lyrics dialog. No new AI model, Python or automatic upload.
- Bounded local-track analysis to 15 minutes; runs off the UI thread. Signal estimates do not identify words or guarantee lyric timestamps.
- Giữ nguyên chế độ sao chép prompt + nhạc + lời; thêm nút Xuất TXT AI Free. Chưa xác minh độ chính xác LRC trên tài khoản Free, thời gian xử lý native hoặc ảnh giao diện mới; cần kiểm tra bản build preview.
- Preview only; no Stable release.

## 2026-12-04 — Independent preview migration

- Migrated all 518 tracked project and workflow files from source commit [cd9d32c](https://github.com/trisanghy/trisanghy.github.io/commit/cd9d32c547d4861c1f5123aa2989273e490f6211).
- Continued the original 0.9.x patch sequence (migration import: 0.9.224).
- Rebound source-build, preview archive and Windows artifact lookup URLs to the independent repository.
- Retained legacy preview binaries and real screenshots as historical evidence; they do not verify the migrated build.
- Added English/Vietnamese project documentation and clear preview-only instructions.

**Evidence:** [Initial independent CI run](https://github.com/trisanghy/open-media-player/actions/runs/47273434295). Consult its job conclusions and artifact screenshots; migration itself does not certify playback or GUI parity.

No Stable tag or release.

## 2026-12-04 — Independent project naming

- Renamed the active project directory to `open-media-player/` and CI workflow to `open-media-player.yml`; updated build, updater, archive and documentation paths.
- Kept the existing development branch for compatibility; historical version calculation includes both directory names. No Stable release.

## Transport mode visibility

- macOS and Windows: fixed-size tinted background and outline distinguish active Shuffle and Repeat from off. Repeat-one uses the numbered symbol/badge; no layout jump.
- Added Windows UI regression for off / shuffle / repeat all / repeat one and a screenshot artifact. Native CI verification pending.

## Refined transport mode styling

- Owner-approved minimalist controls: remove selected backgrounds, outlines and glow. Preserve the original icon geometry and 34-point hit area; active Mac symbols use medium rather than regular weight, active Windows strokes increase from 1.65 to 1.98 (20%), with theme accent color. Repeat-one retains a small plain numeral.
- Updated Windows mode appearance regression to verify stroke and color rather than a bordered surface. Native CI and screenshot validation pending.

## Lab consolidation

- Merged Demo transport-mode changes and archived test evidence into Lab; kept Lab launchers and preview pointers. No Stable release.

## Community lyrics sharing (Lab)

- macOS and Windows: add Share lyrics to the song editor and lyric import flow for the currently playing recording. Confirm sharing rights and listening verification, validate timing and metadata, check LRCLIB for existing synchronized lyrics, and solve its publish challenge away from the UI thread.
- Upload only lyric text and track metadata, not audio or file paths. No automatic uploads or Stable release. Native CI and live publishing verification pending.

- Community share menu: choose current lyrics, imported lyrics or a local LRC/TXT/SRT file; TXT is submitted as plain lyrics, with existing synchronized lyrics protected. After publishing, re-query LRCLIB for a matching record ID and offer Open/Copy link; if indexing is delayed, label the fallback lookup URL explicitly. macOS and Windows native validation pending.
