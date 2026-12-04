<h1 align="center">Open Media Player</h1>
<p align="center"><strong>All your media, one app. Wide codec support and lossless audio.</strong></p>
<p align="center">macOS Apple Silicon · Windows x64 · SwiftUI / WPF · libVLC</p>

## 🌐 Languages / Ngôn ngữ

[**🇻🇳 Tiếng Việt**](README.md) · [**🇬🇧 English**](README.en.md) · [**🇨🇳 简体中文**](README.zh-CN.md) · [**🇯🇵 日本語**](README.ja.md) · [**🇰🇷 한국어**](README.ko.md) · [**🇷🇺 Русский**](README.ru.md) · [**🇪🇸 Español**](README.es.md) · [**🇫🇷 Français**](README.fr.md)

[![Preview CI](https://github.com/trisanghy/open-media-player/actions/workflows/open-media-player.yml/badge.svg?branch=experiment%2Fopen-media-player-demo)](https://github.com/trisanghy/open-media-player/actions/workflows/open-media-player.yml) [![Development preview](https://img.shields.io/badge/status-Preview-blue)](https://github.com/trisanghy/open-media-player/actions) [![Platforms](https://img.shields.io/badge/platform-macOS%20%7C%20Windows-555)](https://github.com/trisanghy/open-media-player)

<p align="center"><a href="https://github.com/trisanghy/open-media-player/actions">Preview builds</a> · <a href="CHANGELOG.md">Changelog</a> · <a href="https://github.com/trisanghy/open-media-player/issues">Report an issue</a> · <a href="https://trisanghy.github.io/">More Open Projects</a></p>

> **Development preview — no Stable release yet.** Features and verification coverage may differ between macOS and Windows.

## An intuitive library and a powerful player

**More than playback.** Manage music, movies, photos, playlists and IPTV in one interface. Scan folders, browse files, search, sort, favorite and switch seamlessly between media types without juggling apps. Open files from the OS or library and resume your previous session.

**VLC-powered decoding, an expanded library experience.** Both platforms use libVLC, the playback engine behind VLC Media Player, targeting similarly broad codec compatibility. Open Media Player adds an integrated file-management experience, synchronized lyrics, artwork, spectrum visualization and other media tools beyond basic file playback.

### Lossless music and multi-format audio

**Lossless / high-quality audio:** FLAC, ALAC, WAV/PCM, AIFF/AIF, APE, WavPack (WV), TTA. The library also recognizes TAK, CAF, W64, AIFC, DSD (DSF/DFF) and TrueHD (THD). **Common audio:** MP3, AAC, M4A, OGG, Opus, WMA, MKA, MIDI.

**Video:** MP4, MKV, MOV, AVI, WebM, M4V, TS/M2TS, MPEG, WMV, FLV, VOB, 3GP, OGV, ISO. **Photos:** JPEG, PNG, HEIC/HEIF, GIF, TIFF, BMP, WebP. **IPTV:** M3U/M3U8, HLS.

> These are recognized library formats, not a guarantee of decoding every variant. Actual codecs depend on libVLC builds, containers, OS and hardware; no complete codec benchmark establishes superiority over VLC or bit-perfect output.

## Try or install with one command

**macOS · Terminal — try the latest source**

```bash
/bin/bash -c 'set -e; p=$(mktemp); trap "rm -f \"$p\"" EXIT; curl -fsSL "https://raw.githubusercontent.com/trisanghy/open-media-player/experiment/open-media-player-demo/open-media-player/build-latest-mac.sh?ts=$(date +%s)" -o "$p"; /bin/bash "$p" try'
```

**macOS · Terminal — install the latest source preview**

```bash
/bin/bash -c 'set -e; p=$(mktemp); trap "rm -f \"$p\"" EXIT; curl -fsSL "https://raw.githubusercontent.com/trisanghy/open-media-player/experiment/open-media-player-demo/open-media-player/build-latest-mac.sh?ts=$(date +%s)" -o "$p"; /bin/bash "$p" install'
```

The source launcher builds the current development HEAD, verifies the app signature and opens it. Try mode removes the temporary application on quit; install mode keeps it in `~/Applications`. Compatible Apple developer tools are required; the launcher can request their installation. It may need administrator or system confirmation. [Full setup and troubleshooting](open-media-player/LOCAL-BUILD.md).

**Windows x64 · CMD / PowerShell — open the verified preview download**

```bat
powershell.exe -NoProfile -Command "Start-Process 'https://github.com/trisanghy/open-media-player/actions/runs/47273434295/artifacts/15812361648'"
```

Sign in to GitHub if prompted, download the ZIP, extract it and run OpenMediaPlayer.exe. This command opens the official artifact page; it is not an unattended installer. The preview contains its .NET runtime and VLC dependencies. [All preview runs](https://github.com/trisanghy/open-media-player/actions). No Stable installer is available.

## A player built around your own library

Open Media Player brings local media and authorized IPTV sources into one place. Instead of switching between a music app, video player and photo viewer, browse your library, start playback and return to your previous session. On Mac, SwiftUI and AppKit provide a native interface; Windows uses WPF. Both use libVLC for media playback.

<p align="center"><img src="open-media-player/previews/600694044d78b82b4c11fe02099860dedadc7b75/home-real.png" width="880" alt="Actual Open Media Player macOS library window"></p>

*Actual archived macOS CI screenshot, preview 0.9.211, before the repository migration. Not a screenshot of the current HEAD.*

## Explore the features

| Area | What it offers |
|---|---|
| Music | Local tracks, album artwork, lyrics, playlists, shuffle, repeat one/all and playback history. |
| Video | Local files, compatible network media, subtitle search/import, fullscreen controls and aspect-ratio options. |
| Photos | Browse images, slideshow, zoom, pan and rotation; gesture support differs by OS. |
| IPTV | Import and manage authorized M3U/HLS sources; organize sources separately from local collections. No channels or subscriptions are supplied. |
| Library | Scan folders, hide or show sources, refresh, favorites, sorting, multi-selection and accent-insensitive search. |
| Playback | Seek, transport controls, resume options, media keys and sleep-timer options where supported. |
| Personalization | Themes, typography, motion preferences and a choice of interface language. English and Vietnamese are enabled; other draft languages are not enabled. |

### Make music more immersive

- Synchronized lyrics follow playback. Select a lyric to seek; adjust timing when the recording differs.
- Customize the font, size, spacing, weight and alignment. On macOS the active line changes brightness without altering its layout.
- Search for different lyric versions and artwork, import TXT/LRC/SRT, or export lyrics as TXT/LRC.
- Copy the AI prompt, original audio and available lyric files together where supported. The receiving app determines which clipboard formats it accepts.
- Audio-reactive spectrum styles, compact and fullscreen presentations; macOS fullscreen keeps lyrics above the spectrum and transport and hides the lyric scrollbar.

### Watch videos, browse photos and manage IPTV

Switch between local files and authorized stream sources, choose subtitles, and use the player controls without leaving the media view. Fullscreen, picture-in-picture, Cast, AirPlay, touchpad gestures and photo transformations have platform-dependent implementations and still need device-level validation. Windows does not implement a native AirPlay sender.

## macOS and Windows

| | macOS | Windows |
|---|---|---|
| Architecture | Apple Silicon (ARM64) | x64 |
| Interface | SwiftUI / AppKit | WPF / .NET 8 |
| Playback engine | VLCKit / libVLC | LibVLCSharp / libVLC |
| Preview format | Local source build; CI DMG validation and app archive | Self-contained ZIP |
| In-app update | Source version selection and staged replacement | CI version picker, local ZIP validation and staging |
| Status | Development preview | Development preview |

Intel Mac, 32-bit Windows and older Windows versions are not verified targets. Actual codec, stream, subtitle and receiver support depends on the media, backend and device. See the [cross-platform matrix](open-media-player/PARITY.md) for known differences.

## Screenshots and test evidence

| Library — macOS | Playback — macOS |
|---|---|
| <img src="open-media-player/previews/600694044d78b82b4c11fe02099860dedadc7b75/home-real.png" width="430" alt="Mac library screenshot"> | <img src="open-media-player/previews/600694044d78b82b4c11fe02099860dedadc7b75/playback-real.png" width="430" alt="Mac playback screenshot"> |

[Settings screenshot](open-media-player/previews/600694044d78b82b4c11fe02099860dedadc7b75/settings-real.png) · [Windows real screenshots and test logs](https://github.com/trisanghy/open-media-player/actions/runs/47273434295/artifacts/15812735640) · [Mac CI screenshots and logs](https://github.com/trisanghy/open-media-player/actions/runs/47273434295/artifacts/15812976962)

The two inline screenshots are historical Mac images from 0.9.211. The linked Windows and Mac artifacts are from the first independent CI run, source `4434986`, which passed localization, Mac build/DMG/GUI, Windows playback smoke and parity checks. [Inspect the run](https://github.com/trisanghy/open-media-player/actions/runs/47273434295). These results do not certify subsequent commits or every interactive feature.

## Downloads and verification

| Platform | Preview |
|---|---|
| Mac ARM64 | [Source launcher](open-media-player/build-latest-mac.sh) · [Archived preview launcher](open-media-player/run-latest-mac.sh) |
| Windows x64 | [Verified CI ZIP](https://github.com/trisanghy/open-media-player/actions/runs/47273434295/artifacts/15812361648) · [Test evidence](https://github.com/trisanghy/open-media-player/actions/runs/47273434295/artifacts/15812735640) |
| Latest development status | [Actions](https://github.com/trisanghy/open-media-player/actions) · [Changelog](CHANGELOG.md) |

GitHub artifacts expire and may require authentication. Check the source commit and available checksums before running a downloaded build. Archived Mac previews may lag the source HEAD. Do not bypass system-wide security settings to run an unsigned or untrusted build.

## Build from source

```bash
git clone -b experiment/open-media-player-demo https://github.com/trisanghy/open-media-player.git
cd open-media-player
bash open-media-player/build.sh
```

Mac: compatible Swift/Clang and macOS SDK. Windows: .NET 8 SDK and Windows build environment; follow the [CI workflow](.github/workflows/open-media-player.yml). For details see [Mac build instructions](open-media-player/LOCAL-BUILD.md) and [localization validation](open-media-player/localization/check.py).

## Privacy, rights and support

The local library and preferences are managed on the device. Online artwork, lyrics and subtitles use external providers when requested/enabled; search terms and media metadata may be transmitted. Only import streams and media you have permission to use. Never share private stream URLs, account credentials or personal media in issue logs.

Report problems with OS, architecture, app version, source SHA, reproduction steps and a screenshot or redacted log. [Open an issue](https://github.com/trisanghy/open-media-player/issues) · [Development rules](DEVELOPMENT.md) · [Third-party notices](open-media-player/THIRD_PARTY.md) · [Migration history](MIGRATION.md).

Project source licensing and third-party redistribution review remain pending. No Stable release is published automatically.
