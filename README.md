# Open Media Player

An independent preview project for music, video, photos and IPTV/HLS, using libVLC on macOS and Windows.

## Preview downloads and tests

[GitHub Actions builds and actual test evidence](https://github.com/trisanghy/open-media-player/actions)

### macOS (Apple Silicon)

Build and try the latest preview source (requires compatible Apple developer tools):

```bash
p=$(mktemp); curl -fsSL https://raw.githubusercontent.com/trisanghy/open-media-player/experiment/open-media-player-demo/media-player-demo/build-latest-mac.sh -o "$p" && /bin/bash "$p"; rm -f "$p"
```

The archived preview launcher is also available at `media-player-demo/run-latest-mac.sh`. Archived local-test and verified builds are distinct. Historical previews were copied from the original repository; use the source launcher for the latest independent source.

### Windows x64

Download the Windows preview ZIP from a successful Actions run. Extract it and open the application. GitHub Actions artifact downloads may require sign-in.

## Project files

- [Build instructions](media-player-demo/LOCAL-BUILD.md)
- [Platform parity](media-player-demo/PARITY.md)
- [Third-party components](media-player-demo/THIRD_PARTY.md)
- [Migration provenance](MIGRATION.md)

Preview only. No Stable release is published automatically.
