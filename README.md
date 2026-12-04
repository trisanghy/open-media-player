# Open Media Player

**[🇺🇸 English](README.md) · [🇻🇳 Tiếng Việt](README.vi.md)**

One place for your music, videos, photos and IPTV. Open Media Player is an independent native player project built around libVLC, with a SwiftUI/AppKit interface for Apple Silicon Macs and a WPF interface for Windows x64.

> Development preview — not a Stable release. Platform features and native test results may differ.

## Try the latest preview

[Builds and test screenshots](https://github.com/trisanghy/open-media-player/actions) · [Changelog](CHANGELOG.md) · [Report a problem](https://github.com/trisanghy/open-media-player/issues)

### macOS (Apple Silicon)

Paste into Terminal to build and run the latest source without installing the app permanently. Compatible Apple developer tools are needed; the launcher can request their installation when missing. macOS may require confirmation.

```bash
/bin/bash -c 'set -e; p=$(mktemp); trap "rm -f \"$p\"" EXIT; curl -fsSL "https://raw.githubusercontent.com/trisanghy/open-media-player/experiment/open-media-player-demo/open-media-player/build-latest-mac.sh?ts=$(date +%s)" -o "$p"; /bin/bash "$p" try'
```

For a permanent preview installation, replace the final `try` with `install`. [Detailed Mac build and update instructions](open-media-player/LOCAL-BUILD.md).

### Windows x64

Open [GitHub Actions](https://github.com/trisanghy/open-media-player/actions), choose a successful run on the development branch and download its Windows ZIP artifact. Extract the archive and start the executable. GitHub may require sign-in for artifact downloads. An installer or verified Stable package is not available yet.

## What you can do

- Browse a local media library, manage folders, favorites and playlists, and search with accent-insensitive matching.
- Play music and video, view photos, and import compatible M3U/HLS sources you are authorized to access.
- Find album artwork and lyrics, import or export lyrics, and adjust synchronization and typography.
- Use music visualization, playback controls and fullscreen layouts.

For platform-specific limitations and outstanding tests, see [platform parity](open-media-player/PARITY.md). These are implemented features, not a guarantee that every platform or format has passed native testing.

## Project information

[Source and migration history](MIGRATION.md) · [Third-party components](open-media-player/THIRD_PARTY.md) · [Development and release policy](DEVELOPMENT.md)

The source license and third-party redistribution obligations still need review before a public binary release. No automatic Stable release is permitted.
