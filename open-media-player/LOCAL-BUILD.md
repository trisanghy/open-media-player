# Build and try the latest source on Apple Silicon
This independent Mac developer launcher builds the branch HEAD, including commits not yet packaged by CI, and never substitutes an old preview.

```bash
/bin/bash -c 'set -e; p=$(mktemp); trap "rm -f \"$p\"" EXIT; curl -fsSL "https://raw.githubusercontent.com/trisanghy/open-media-player/experiment/open-media-player-lab/open-media-player/build-latest-mac.sh?ts=$(date +%s)" -o "$p"; /bin/bash "$p"'
```

Requires a native Apple Silicon Terminal, network access, a compatible macOS SDK, Swift and Clang. The launcher first detects installed Xcode or CLT without changing the global developer directory. If unavailable, it tries Software Update with administrator authorization (sudo may request the Mac password once), then requests Apple's supported CLT installer and resumes automatically once installation finishes (up to 30 minutes). macOS may require one system confirmation; the script cannot bypass it. The script never reads or stores a password; only Apple’s sudo may request it, accepts an Xcode license on behalf of the user, changes Gatekeeper, or installs unrelated packages. CLT stays installed. Source, downloaded framework, build objects, and temporary app are removed on quit (Command-Q) or normal script failure. App preferences are not removed. No DMG, no Homebrew, no Stable publishing. Local builds can fail if branch HEAD does not compile. Windows source remains unchanged: this launcher is intentionally macOS-only.

When developer tools are missing, the launcher asks for sudo authorization at the beginning of setup, then uses noninteractive sudo for Apple's installer. If tools are already installed, no password is needed. macOS may still require its own separate installer confirmation if Software Update cannot install the package.

SwiftUI compatibility: the player explicitly uses the existing `SwiftUI.State<Value>` property-wrapper type through an alias instead of the `@State` macro. A compiler preflight checks this before downloading VLCKit; the goal is compatibility with standalone CLT SDKs without installing full Xcode. The local build prints the compiler and SDK for diagnosis.

## Preview version rule
The independent preview continues the original patch sequence from the migration baseline. See MIGRATION.md at the repository root. Each subsequent first-parent commit touching project source, docs, build or workflow increments the patch automatically; preview archives and dist-only changes are excluded. Local source builds and Mac/Windows CI use the same Git history. Rebuilding the same commit keeps its version. No automatic Stable publishing.

Older launchers using shallow clones are supported: version.sh automatically fetches missing commit/tree history before calculating the patch. The checkout stays pinned to the originally selected source SHA; no preview app archives are downloaded for version calculation.

## VLCKit cache
The first local build saves the verified official VLCKit 3.7.3 archive in `~/Downloads/VLCKit-3.7.3-319ed2c0-79128878.tar.xz`. Future builds reuse it after checking the expected size and pinned SHA-256. A missing or invalid archive is downloaded to a temporary file, validated, and atomically moved into place. Quit still deletes the temporary source and app, not the reusable archive. CI uses an isolated temporary cache. If the upstream version changes, update the name, URL, expected digest and size together in prepare-vlckit.sh.

## Install / update permanently
Run the same latest-source launcher with the `install` argument. It builds locally, stages and verifies the new app, requests graceful termination of an existing copy at `~/Applications/Open Media Player.app`, replaces that copy only after build success, then opens the installed application. A failed replacement restores the previous copy. The app remains after quit; temporary files are cleaned, Downloads dependency cache and preferences are retained. No sudo needed when developer tools are already available. The default `try` mode is unchanged. This installs an experimental build, not a Stable release.


## Windows x64 — install/update latest tested Lab artifact

```bat
powershell.exe -NoProfile -Command "& ([scriptblock]::Create((Invoke-WebRequest -UseBasicParsing 'https://raw.githubusercontent.com/trisanghy/open-media-player/experiment/open-media-player-lab/open-media-player/install-latest-windows.ps1').Content))"
```

SHA-256 is required. Without a GitHub token, download the ZIP in the browser and enter its path when prompted. No Stable release is installed.

## Fast Build (V17.4)
Install mode defaults to persistent source-only Git fetch, a verified/thinned VLCKit framework cache, cached Objective-C object and SDK probe, and Swift incremental -O with 2 jobs. All new revisions still compile from source; app resources, bundle SHA, final signing identity and verification are refreshed. CI and try/list mode remain clean. Cache lives in ~/Library/Caches/org.openprojects.mediaplayer.preview/fast-build-v1, is serialized by the install lock, and holds one compiler generation; Git object storage can grow. Set OMP_FAST_BUILD=0 for a clean temporary build. First build populates caches; later timing depends on changed files and Swift dependency invalidation. No measured speedup claimed before hardware testing.
