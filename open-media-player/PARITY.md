# Cross-platform parity gate

## 0.10.0 release candidate — CI evidence

- Tested source: [cb6a98b3](https://github.com/trisanghy/open-media-player/commit/cb6a98b37ddc7b887a142a5564e79f8ea7885066), [CI run 47495066527](https://github.com/trisanghy/open-media-player/actions/runs/47495066527).
- macOS ARM64 native build, verified DMG, home/compact GUI, VLC playback and localization checks passed.
- Windows x64 self-contained build passed; library regression was cancelled and VLC/UI playback smoke was skipped. No Windows release artifact or complete Windows screenshot set was produced by that run.
- The localization gate passed. English/Vietnamese catalogs are complete; the six additional selectable languages are Beta with English fallback.
- All eight READMEs now link to the actual Mac 0.10.0 screenshot archive. Windows evidence must be captured from a passing native run.
- Stable publication and main promotion require a passing full parity gate and the documented project/third-party redistribution review. No license or review is inferred from the user's release request.

| Feature | macOS | Windows |
|---|---|---|
| Native VLC backend | implemented; playback smoke pending | implemented; build/smoke pending |
| Startup scan, selected folders, opt-out | implemented | implemented |
| M3U local, HLS, direct stream | implemented | implemented |
| Remote playlist | HTTP/HTTPS | HTTPS only — gap |
| Video/music/photo library, favorites, shuffle/repeat | implemented | implemented |
| Local/embedded album art, LRCLIB, timed lyrics | implemented | implemented |
| TMDB poster | implemented | fetch implemented; poster presentation gap |
| OpenSubtitles languages and versions | implemented; credentials required | implemented manual search; auto-search gap |
| Screenshot of real app | CI attempt | pending |
Do not count implementation as verified parity. Each change must update both platform sources or document explicit platform-specific reason and tests; both jobs must pass before claiming cross-platform completion. Experimental only.

| Default app first-launch consent + supported OS handler registration | implemented, native test pending | implemented, native test pending |

| Shared offline localization catalog, English default, user choice | implemented English/Vietnamese, six draft catalogs disabled | implemented English/Vietnamese, six draft catalogs disabled; restart to apply |

| Home media grid, resume/history, accent-insensitive search, periodic rescan, 5 themes | implemented 0.7; tests pending | implemented 0.7; tests pending |

| 0.9 sliding compact player + media-list fade; category-isolated shuffle (including previous/next and repeat) | implemented, CI pending | implemented, CI pending |

| Button press feedback | menu bar fade recovery 200 ms; plain app buttons fade on press/release; respects Reduce Motion | animated WPF app buttons; Windows taskbar thumbnail uses native OS feedback | visual validation pending |

| Grouped defaults and lossless discovery | up to four macOS UTType requests, no ISO association; file-specific overrides may remain | registers supported extensions, no ISO advertisement, Windows Settings handles consent | expanded classification regression tests; actual decoding and OS defaults require native testing |

| Lyric scroll smoothness | stable non-lazy lyric layout, equatable playback-clock boundary, 620 ms easing, reduced-motion support | compositor-frame-driven pixel scroll, manual wheel cancels active animation | no redundant library rebuild on unchanged scans; visual performance validation pending |

| Animation performance pass | cached library filtering, fewer playback publications, three concurrent thumbnail jobs, opacity transition instead of 3D flip, CI-only layout probes | lightweight opacity transitions, delayed thumbnail work, avoid redundant VLC volume changes | native frame-rate and interaction verification pending |

| Video fullscreen overlay | full video canvas with floating transport, seek, volume, sizing, subtitles and exit; idle hide 2.5s, fade 180ms | native VideoView.Content overlay, same idle hide and controls | based on Rust Lab renderer/index.html and player-ux.css/js at 87b8399; native validation pending |

| Persistent library index | atomic local JSON index keyed by scan roots and hidden folders, file size/date facts, hashed per-file thumbnail records and idle sequential prewarming | same local indexed snapshot and disk thumbnail cache, bounded incremental RAM eviction | invalidation by file size/modification date; 512 MiB thumbnail disk budget and expiration; no cloud DB; native validation pending |

| Playlist / IPTV-HLS separation | one-line sidebar labels, local HLS detected from manifest at scan/import, no segment expansion | same manifest classification and compact labels | library index v2 invalidates prior classification cache; regression fixtures added; native playback verification pending |

| End of playback and repeat | common-run-loop EOF polling with observed playback and near-end stopped fallback, once per playback; repeat off/all/one persisted | native EndReached with generation guard and polling fallback; same repeat modes | single local open uses category navigation; manual next ignores repeat-one; policy regression tests added; native EOF verification pending |

| Manual lyrics selection | title-only LRCLIB search, all artists/versions, duration and timing display, explicit apply; chosen lyrics persist separately from tags | same search and persistent selection, direct empty-state search | cross-recording timing defaults to plain unless selected; auto lookup remains strict; native UI validation pending |

| Lyrics typography | ellipsis menu, live preview, font size 12–36, spacing 0–24, weight, alignment, font design, reset; persisted | equivalent controls in lyric menu, persisted; rounded uses Segoe UI fallback | applies to plain and timed lyrics without re-fetching; native validation pending |

| Music artwork / playlist flip | restore scoped 360 ms 3D Y-axis flip, reduced-motion and effects setting respected | 360 ms horizontal two-phase card flip; respects Windows animation preference | no layout animation on library scrolling or lyrics; native visual verification pending |

| IPTV source management | compact sidebar, IPTV-specific manager, persisted local/remote M3U and HLS sources, refresh/remove, explicit rights consent before import and previously unapproved stream playback | equivalent source manager and consent, persistent sources; HTTP(S) manifests supported | scanner only indexes manifests; shared channels retained when a source is removed; native verification pending |

## Windows parity work after macOS 0.9.92
- Fix missing WPF visual-tree descendant helper (CS0103) and English/Vietnamese key-set mismatch.
- Match the Mac audio EOF stall fallback with pause, seek and buffering guards; add policy tests.
- Add persistent always-on-top, effects toggle, pinned startup video, basic photo slideshow, photo fullscreen, mouse zoom/pan and 90-degree rotation. Native Windows verification pending.
- Remaining gaps: precision-touchpad interactive swipe/pinch/rotation, video viewport transforms, borderless PiP/auto PiP, slideshow pairing/background music/effect selection, Cast/AirPlay, subtitle styling/automatic provider lookup and version selection/updater. Do not label the Windows build feature-complete or publish Stable until verified.

- Windows second parity batch: mixed-media collections persisted separately from M3U, multi-select scanned library picker with category/search/favorites, nested folder/source selector and persisted source enablement. Added mixed navigation and path boundary tests. UI remains a dialog-based Windows implementation; native testing pending.

- Windows third parity batch: crash diagnostics retained in CI; borderless separate VideoView PiP with return to main surface and auto option; photo touch manipulations, horizontal wheel navigation with interactive slide preview for image/music surfaces, Ctrl-wheel video zoom, slideshow shuffle and fade. WPF touch events are not guaranteed to expose precision-trackpad pinch/rotation; video HWND cannot be safely rotated or translated by WPF transforms. Video swipes use native media switching, not a live animated HWND. All new behavior pending native validation.

- Windows fourth parity batch: separate slideshow music player and multi-select local music picker, persisted music list, direct VLC RendererDiscoverer/SetRenderer Cast for music/video/IPTV and experimental photo image-demuxer Cast. Windows has no native AirPlay sender API in this implementation; the UI explicitly distinguishes Miracast settings. CI uploads self-contained Windows preview artifacts only after its native playback smoke passes. Native receiver and PiP/gesture validation still required; in-app updater, video rotation/pan, portrait pairing and subtitle styling remain gaps.

- Fifth parity batch: split macOS updater view into smaller SwiftUI sections to address compiler type-check timeout; Windows external SRT style (font, size, hex color, background) via derived ASS; Windows version picker lists non-expired CI artifact ZIPs with SHA-256, opens official download page, validates the local ZIP and stages each version in a separate user-local directory before opening it. Download requires user interaction and possibly GitHub login; no Stable releases or in-place overwrite. Native build and functional tests pending.

- Windows startup crash identified by CI stack trace: WPF BitmapFrame could not decode the embedded ICO in MainWindow constructor. Use a safe decoder with a vector fallback so startup no longer depends on decoding the resource. Native smoke must still pass.

- Windows Lab 0.10.2.315: settings now uses the Mac Lab category/section layout, adaptive dialog and version/build footer, with persistent live toggles and shared themed caption/switch/combo/scroll controls. CI saves the general settings in five themes and every other settings page for Graphite Purple. Windows input fixes separate horizontal wheel navigation from vertical gesture accumulation, anchor photo zoom, support edge overflow swipes, grid density, PiP resize, and combined taskbar controls. Actual Precision Touchpad and touchscreen event delivery is driver-dependent; test physical devices. Center-only VLC video zoom remains; free video pan/rotation, portrait pairing and the remaining Mac-only slideshow/updater details are not yet implemented. Do not claim complete parity based on source changes or CI alone.

- Windows Lab 0.10.2.316: follow the actual Mac settings gallery header (gear, Done, sidebar, wide sliders), add opt-in Windows launch at login, categorized gesture guide, independent library density controls and context menu, photo double-tap zoom, and bounded VLC crop-based video panning where the output supplies valid source dimensions. Add native settings page smoke independent of the optional theme screenshot matrix, and test video crop math. Crop-based video pan is not free transform/rotation, and physical Precision Touchpad/touch input is still unverified. Mac configurable shortcuts, portrait pair/slideshow appearance, drag reorder, cover restoration/archive, and public subtitle provider parity remain open.
- Fix Windows Lab setup channel bug discovered after 0.10.2.315 release: the previous Setup launcher always queried Stable. The new installer embeds and verifies the exact Windows payload and version, installs per-user in the channel directory, and does not query GitHub. CI self-test explicitly verifies embedded payload without installing. The Lab PowerShell script accepts only published Lab tags, tries the channel manifest and releases API, falls back to the public Lab releases page for API limits, verifies the exact ZIP hash and installs Lab without using legacy Setup. The setup is built for the source branch channel; a future explicitly approved Stable packaging run must set BuildChannel=Stable when using a Lab branch source.

- Windows Lab 0.10.2.317: editable persistent shortcut routing with conflict/reserved-key checks; drag row reorder in saved collections and current music queue; portrait pairing, one-time shuffle, transition duration/slide/zoom/fade/random, custom color and corner radius, and slideshow swipe navigation; opt-in guest SRT search matching the Mac provider; public Lab release picker (manifest, API, HTML fallback and exact Setup SHA-256, rejects pre-316 legacy installers); saved local cover archive export/restore and available lyric ZIP export. Added shortcut/order/portrait/guest/checksum policy regression tests. The cover archive is Windows-local (track location hash), not the Mac AI cover-package interchange format. Real provider network and physical input/display validation are pending. Native free video rotation, SubDL, AirPlay and full Mac artwork restoration workflow remain gaps. Do not publish Stable or claim complete parity.

- Windows Lab 0.10.2.318: correct guest SRT download path to the Mac provider's /strapi/uploads route; add opt-in SubDL fallback (in-memory key, title/year/episode/language and download URL validation); local experimental VLC quarter-turn video rotation via context menu and completed touch rotation preserving playhead/pause/subtitle, with software decoding during rotation and no rotation in PiP/Cast. Add Mac OMP-cover-exchange-v1 manifest/JPEG layout, include saved, embedded and sidecar artwork, import matched IDs, AI prompt and accurate restoration count. Track identifiers are location-specific: this archive is compatible with the AI exchange format but is not automatic cross-device music matching. Additional policy regression tests. Actual VLC rotation output, real subtitle services, physical Precision Touchpad/touch gestures, full Mac continuous video transforms and AirPlay must still be validated or implemented; do not imply native AirPlay support or complete parity.
