<h1 align="center">Open Media Player</h1>
<p align="center"><strong>Listen your way. Watch everything in one app.</strong></p>
<p align="center">macOS Apple Silicon · Windows x64 · SwiftUI / AppKit · WPF / .NET · libVLC</p>

**0.11.0.82 (`main`)** — adds **USB & external drives, local disks, LAN shares (SMB/AFP/NFS), and native macOS Android (MTP over IOKit)** browsing with direct HTTP Range video streaming, on-demand photo/video & filmstrip thumbnails, automatic USB hotplug detection, slideshow prefetch & flicker-free portrait pairing, minimalist toolbar & photo-transport polish, layered macOS native fullscreen gestures, and automatic pruning of unavailable sources from Recent history. Latest published Stable release: [**v0.10.2.259**](https://github.com/trisanghy/open-media-player/releases/tag/v0.10.2.259).

[**🇻🇳 Tiếng Việt**](README.md) · [🇬🇧 English](README.en.md) · [🇨🇳 简体中文](README.zh-CN.md) · [🇯🇵 日本語](README.ja.md) · [🇰🇷 한국어](README.ko.md) · [🇷🇺 Русский](README.ru.md) · [🇪🇸 Español](README.es.md) · [🇫🇷 Français](README.fr.md)

[![Version target](https://img.shields.io/badge/version-0.11.0.82-777)](https://github.com/trisanghy/open-media-player/releases) [![Build & test](https://github.com/trisanghy/open-media-player/actions/workflows/open-media-player.yml/badge.svg?branch=main)](https://github.com/trisanghy/open-media-player/actions/workflows/open-media-player.yml) [![Latest published release](https://img.shields.io/github/v/release/trisanghy/open-media-player)](https://github.com/trisanghy/open-media-player/releases/latest)

[**Releases**](https://github.com/trisanghy/open-media-player/releases) · [Builds & tests](https://github.com/trisanghy/open-media-player/actions) · [Changelog](CHANGELOG.md) · [Issues](https://github.com/trisanghy/open-media-player/issues) · [More Open Projects](https://trisanghy.github.io/)

Open Media Player brings music, movies, photos, slideshows, IPTV/HLS, and **External drives, LAN & Android (MTP) devices** into one native desktop library. Built on libVLC, it targets VLC-class codec coverage while extending the everyday experience with synced lyrics, visualizers, local recommendations, gesture navigation, media collections and an external-screen player.

Only a published release that passes the release gates is Stable. Most detailed features below describe macOS; see [platform parity](open-media-player/PARITY.md) for Windows limitations.

## Actual application screenshots

<!-- VERIFIED_SCREENSHOTS_BEGIN -->
**Actual application screenshots — 0.10.2.259** · Source: `79baa87c` · [Test results](https://github.com/trisanghy/open-media-player/actions/runs/49225492092)

| Mac library | Mac video |
|---|---|
| <img src="open-media-player/previews/79baa87c2fe99c8325165cd6bec6b117e4af8f6a/gallery/home-real.png" width="480" alt="Mac library"> | <img src="open-media-player/previews/79baa87c2fe99c8325165cd6bec6b117e4af8f6a/gallery/playback-real.png" width="480" alt="Mac video"> |
| **Mac music** | **Mac photos** |
| <img src="open-media-player/previews/79baa87c2fe99c8325165cd6bec6b117e4af8f6a/gallery/music-real.png" width="480" alt="Mac music"> | <img src="open-media-player/previews/79baa87c2fe99c8325165cd6bec6b117e4af8f6a/gallery/external-open-real.png" width="480" alt="Mac photos"> |
| **Mac settings** | **Mac compact window** |
| <img src="open-media-player/previews/79baa87c2fe99c8325165cd6bec6b117e4af8f6a/gallery/settings-real.png" width="480" alt="Mac settings"> | <img src="open-media-player/previews/79baa87c2fe99c8325165cd6bec6b117e4af8f6a/gallery/home-small-real.png" width="480" alt="Mac compact window"> |
| **Windows library** | **Windows music** |
| <img src="open-media-player/previews/79baa87c2fe99c8325165cd6bec6b117e4af8f6a/gallery/home-win.png" width="480" alt="Windows library"> | <img src="open-media-player/previews/79baa87c2fe99c8325165cd6bec6b117e4af8f6a/gallery/music-win.png" width="480" alt="Windows music"> |
| **Windows fullscreen music** | **Windows photos** |
| <img src="open-media-player/previews/79baa87c2fe99c8325165cd6bec6b117e4af8f6a/gallery/music-fullscreen-win.png" width="480" alt="Windows fullscreen music"> | <img src="open-media-player/previews/79baa87c2fe99c8325165cd6bec6b117e4af8f6a/gallery/photo-win.png" width="480" alt="Windows photos"> |
<!-- VERIFIED_SCREENSHOTS_END -->

## What makes Open Media Player different

| Experience | Standout capabilities |
|---|---|
| External drives, LAN & Android (Mac & Windows) | Browse USB drives, local disks, LAN shares (SMB/AFP/NFS/UNC), and Android devices (native IOKit MTP on Mac & WPD MTP on Windows); stream videos directly with auto hotplug and full gesture/slideshow parity. |
| Immersive music | Synced and seekable lyrics, blurred artwork, vinyl presentation and multiple audio visualizers. |
| Phone-like browsing | Pointer-focused zoom, pinch, rotation, pan, edge paging while zoomed, and layered native macOS fullscreen gestures. |
| Photo slideshows | Next-slide prefetching, independent background music, flicker-free paired portraits and adjustable transitions. |
| Dedicated TV player | Automatic external-display shortcut on Mac; music, cover, lyrics and spectrum layouts. |
| Lyrics and subtitle tools | LRCLIB, editable timing, LRC/TXT export, AI prompts and local audio-signal analysis. |
| Smart local library | On-device Bayesian suggestions, accent-insensitive search, thumbnail cache, automatic cleanup of missing Recent items and mixed collections. |

## 1. Video

- Local and compatible network playback powered by libVLC; seek, speed, volume, repeat and navigation.
- True fullscreen, fading auto-hidden overlay, Mac notch avoidance and cursor hiding.
- Fit, fill, stretch and original size; pointer-focused zoom, free/90° rotation, pan and reset.
- Pinch and two-finger swipe, including reversible edge paging while zoomed (Mac).
- Separate PiP window, return to main player, optional auto PiP and always-on-top.
- Automatic/manual subtitle search by language, version selection, file import and an AI SRT prompt.
- Subtitle font, size, weight, foreground/background and timing adjustment.
- Resume unfinished movies, remember position, pin a startup video and play on a compatible external screen or renderer.

## 2. Music

- Lossless and common audio formats through libVLC; sequential playback, category-aware shuffle, repeat one/all and history.
- Cover and metadata from embedded tags, sidecars and enabled online sources; edit title, artist and artwork, optional embedding in supported files.
- Album sleeve/record presentation, cover-derived blurred background, fullscreen listening, expandable lyrics and track list.
- Audio-reactive spectrum presets including bars, waves, glow and radial record-rim visualizers; adjustable and optional, Mac display-aware refresh.
- Warm adjacent tracks, cache covers, metadata and lyrics, reduce switching delay; crossfades, gesture navigation and responsive Next/Previous.
- System media controls, Now Playing and AirPlay artwork when supported by the receiver.
- LRCLIB synced/plain lyrics search with alternate versions, artists, accent-insensitive fallback and explicit selection.
- Auto-scroll and highlight the active line, click a line to seek, adjust timestamp offset and retain chosen lyrics.
- Custom font, size, weight, alignment and spacing, independent window/fullscreen sizes; surrounding-line fade without reflow.
- Import TXT/LRC/SRT, export UTF-8 TXT/LRC and edit lyrics. Prefer plain lyrics if another recording's timing does not match.
- Generate AI prompts with existing lyrics/audio when requested; AI Free TXT export with local FFT, energy, tempo/onset analysis. Signal analysis alone does not recognize words and the app does not automatically upload audio to an AI service.
- Optional LRCLIB contribution after confirmation, recording/timing validation, duplicate safety, optional credit and read-back verification. Share only authorized lyrics.

## 3. Photos

- Browse JPEG, PNG, HEIC/HEIF, GIF, TIFF, BMP, WebP and supported image formats.
- Open from Finder, discover neighboring photos, fullscreen viewer and transient thumbnail filmstrip (Mac).
- Pointer-focused pinch zoom, pan, free rotation with quarter-turn snapping, reset, and fast arrow-key navigation.
- iPhone-style edge paging: pan within a zoomed image, continue past the edge to pull in the next image, reverse to cancel.
- Sequential/shuffled slideshows, repeat, configurable timing and transitions, optional launch autoplay.
- Pair portrait images side by side, configurable corners and background.
- Independent background-music queue with multi-selection, seek and playback controls while viewing photos.
- Display-name and advanced photo metadata editing on Mac; native external-screen slideshow with shared zoom/rotation/pan.

## 4. IPTV / HLS

- Local M3U/M3U8 and remote HTTP(S) playlists, HLS and compatible streams; distinguish a media playlist from an HLS manifest.
- Explicit rights consent on import/opening unapproved streams.
- Persistent sources, group/folder and per-channel enablement, rename, refresh and removal.
- Search, sort, favorites, list/grid and saved group expansion/order.
- Actual channel title in the transport bar, channel navigation, fullscreen and PiP where supported.
- Stream-opening timeout/recovery behavior; compatibility depends on codecs and source.
- Cast and native TV playback where compatible. No bundled channels, accounts, DRM bypass or unauthorized access.

## 5. Library

- Scan chosen folders, drag/drop files, open URLs, periodic refresh, local persistent index and thumbnail cache.
- Grid/list, density settings, category/folder/favorites/history/playlist filtering.
- Accent-insensitive search, filename and keyword matching; name/date/size/recommendation sorting, scroll and library state restoration.
- Mixed-media collections, multi-select library picker, playlist management and M3U export.
- Last-file/position restoration, playback history, consent-based default app associations.
- **What to watch today?** Local Bayesian habit-based recommendations, category filtering and refresh. Model history remains on-device, can be reset and disabled.

## 6. TV, output and system tools

- Compatible VLC/Chromecast/DLNA renderers depending on backend/device; native macOS AirPlay audio and screen options.
- External-display shortcut appears when a wired or wireless display connects; direct one-click playback or display selection.
- Independent extended-screen TV player with shared music layout, cover, lyrics, spectrum and time bar; adjustable TV lyric offset.
- Shared zoom, rotation and pan for the Mac native TV window. Mirroring uses fullscreen; LAN TV Receiver is a distinct connection-code/address mode, not full native parity.
- Sleep timer: stop playback, turn off display or shut down (permissions permitting); keep-display-awake options.
- Custom shortcuts, media keys, fullscreen cursor/toolbar hiding, effects toggle and Reduce Motion.
- Themes, independently scaled window/fullscreen transport height and icons, context menus and optional debug diagnostics.
- Version picker and source/artifact updater with logs.

## Formats

| Category | Examples recognized by the library |
|---|---|
| Lossless | FLAC, ALAC, WAV/PCM, AIFF, APE, WavPack, TTA; also recognizes TAK, CAF, W64, AIFC, DSD DSF/DFF, TrueHD |
| Audio | MP3, AAC, M4A, OGG, Opus, WMA, MKA, MIDI |
| Video | MP4, MKV, MOV, AVI, WebM, M4V, TS/M2TS, MPEG, WMV, FLV, VOB, 3GP, OGV, ISO |
| Photos | JPEG, PNG, HEIC/HEIF, GIF, TIFF, BMP, WebP |
| Network | M3U, M3U8, HLS, compatible stream URLs |

Recognition is not a guarantee of decoding every variant. Actual playback depends on libVLC, container, OS, hardware and stream. No claim of superior codec coverage to VLC, bit-perfect output or DRM playback.

## Download and update

Published Stable packages: [GitHub Releases](https://github.com/trisanghy/open-media-player/releases). Check SHA256SUMS.txt. macOS ARM64 DMG is ad-hoc signed, not notarized; Windows x64 ZIP is self-contained. Do not disable system-wide security protections.

**Mac — install latest Lab source (Terminal, Apple Silicon):**

```bash
/bin/bash -c 'set -e; p=$(mktemp); trap "rm -f \"$p\"" EXIT; curl -fsSL --retry 3 "https://raw.githubusercontent.com/trisanghy/open-media-player/experiment/open-media-player-lab/open-media-player/build-latest-mac.sh?ts=$(date +%s)" -o "$p"; /bin/bash "$p" install latest'
```

Use `try latest` for a temporary launch. Requires compatible Apple developer tools; install persists in `~/Applications`. [Local build guide](open-media-player/LOCAL-BUILD.md).

**Windows x64 — tested Lab artifact (CMD/PowerShell):**

```bat
powershell.exe -NoProfile -Command "& ([scriptblock]::Create((Invoke-WebRequest -UseBasicParsing 'https://raw.githubusercontent.com/trisanghy/open-media-player/experiment/open-media-player-lab/open-media-player/install-latest-windows.ps1').Content))"
```

The script verifies SHA-256 and may ask you to download the ZIP in a browser. Lab builds are not Stable.

| Platform | UI & engine | Notes |
|---|---|---|
| macOS ARM64 | SwiftUI/AppKit, VLCKit/libVLC | Build targets macOS 13+; native validation required |
| Windows x64 | WPF/.NET 8, LibVLCSharp/libVLC | Some gestures, video transforms, TV/AirPlay, slideshow and subtitles differ |

[Platform feature and test matrix](open-media-player/PARITY.md). Intel Mac, Windows ARM64/32-bit are unverified. The app offers eight selectable UI languages: English, Vietnamese, Simplified Chinese, Japanese, Korean, Russian, Spanish and French. English/Vietnamese catalogs are complete; the six additional languages are Beta with English fallback for untranslated text. Full UI translation validation on both platforms remains pending.

## Privacy, development and support

Library, recommendation model and preferences are local. Opt-in metadata, lyrics and subtitle requests may share search terms with external services. LRCLIB sharing requires confirmation. Use LAN receiver only on trusted networks. Do not publish private URLs, tokens or personal media in issues. Respect copyright, providers' terms and third-party licenses.

[Development](DEVELOPMENT.md) · [Third-party components](open-media-player/THIRD_PARTY.md) · [CI](https://github.com/trisanghy/open-media-player/actions) · [Issues](https://github.com/trisanghy/open-media-player/issues).

Both platform builds, playback/UI checks, localization and checksum gates matter; automated tests are not exhaustive device certification.

## Open-source licensing

Project source: [GPL-3.0-or-later](LICENSE). Third-party licenses and copyrights: [Combined notices](open-media-player/THIRD_PARTY.md).
