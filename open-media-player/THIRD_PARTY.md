# Open Media Player — third-party notices / Thông báo bản quyền

## Project code
First-party code that the project owner has the right to license is made available under GPL-3.0-or-later (see [LICENSE](../LICENSE)). Existing upstream code, artwork and dependencies retain their own licenses. This grant does not apply to media, streams, third-party logos, lyrics or metadata.

## Declared runtime components (0.10.0)
| Component | Version | License declaration | Upstream / evidence |
|---|---|---|---|
| VLCKit | 3.7.3 | LGPL-2.1-or-later | https://github.com/videolan/vlckit/blob/master/COPYING |
| libVLC (native macOS) | revision 79128878 | LGPL-2.1-or-later; individual modules vary | https://code.videolan.org/videolan/vlc |
| android-file-transfer-linux (macOS MTP helper) | commit 16954da0 | LGPL-2.1-or-later (full source in `vendor/aft-mtp/`) | https://github.com/whoozle/android-file-transfer-linux/tree/16954da01c4b8472c9d999e1486c216d3d8c02fd |
| LibVLCSharp.WPF / LibVLCSharp | 3.9.3 | LGPL-2.1-or-later | https://www.nuget.org/packages/LibVLCSharp.WPF/3.9.3 |
| VideoLAN.LibVLC.Windows | 3.0.24 | LGPL-2.1-or-later; individual modules vary | https://www.nuget.org/packages/VideoLAN.LibVLC.Windows/3.0.24 |
| TagLibSharp | 2.3.0 | LGPL-2.1-only (NuGet declaration) | https://www.nuget.org/packages/TagLibSharp/2.3.0 |
| NAudio and subpackages | 2.2.1 | MIT | https://github.com/naudio/NAudio/blob/v2.2.1/license.txt |
| SharpDX / SharpDX.DXGI / SharpDX.Direct3D11 | 4.2.0 | MIT; exact upstream copyright retained | https://github.com/sharpdx/SharpDX/blob/v4.2.0/License.txt |
| Microsoft.WindowsAppSDK | 1.5.240627000 | Package-specific license.txt and NOTICE.txt; verify redistribution terms and retain notices | https://www.nuget.org/packages/Microsoft.WindowsAppSDK/1.5.240627000 |
| .NET 8 / WPF runtime | resolved at publish | MIT upstream code; runtime-specific third-party notices and redistributable terms must be retained | https://github.com/dotnet/wpf and https://github.com/dotnet/runtime |

Full license texts: [LGPL 2.1](licenses/LGPL-2.1.txt), [android-file-transfer-linux LGPL 2.1](licenses/android-file-transfer-linux-LGPL-2.1.txt), [NAudio MIT](licenses/NAudio-2.2.1.txt), [SharpDX MIT](licenses/SharpDX-4.2.0-MIT.txt), [GPL 3](../LICENSE). Preserve original copyrights and all package-specific notices. For TagLibSharp, comply with its LGPL shared-library terms, including replacement/relinking and debugging rights; do not relabel it GPL-3.0. Check actual integration before redistribution.

## Exact macOS upstream
Official VLCKit package: https://download.videolan.org/pub/cocoapods/prod/VLCKit-3.7.3-319ed2c0-79128878.tar.xz
VLCKit source revision 319ed2c0: https://code.videolan.org/videolan/VLCKit
VLC source revision 79128878: https://code.videolan.org/videolan/vlc
android-file-transfer-linux revision 16954da01c4b8472c9d999e1486c216d3d8c02fd: https://github.com/whoozle/android-file-transfer-linux (compiled into standalone `Contents/MacOS/omp-mtp-helper` from vendored source in `open-media-player/vendor/aft-mtp/`).
Preserve the archive digest, upstream notices, exact source and build/configuration materials. Thinning and re-signing must not prevent lawful replacement of LGPL components.

## External services and development tools
LRCLIB, OpenSubtitles, TMDB and other external lookup services are not automatically licensed by this repository; comply with service terms and attribution requirements. FFmpeg used solely for CI synthetic fixtures is not thereby a shipped dependency. Audit the actual shipped file set, including downloaded or bundled codec modules and .NET runtime assets. Do not infer an FFmpeg build's license from the project name.


## Source and replacement information (0.10.2)
For the native libraries, the versioned upstream starting points are:
- VLCKit 3.7.3: https://github.com/videolan/vlckit/tree/319ed2c0724e3d4c4d34889a62fef1ae269491bc (includes the upstream build system and patch history).
- Embedded VLC revision from the official VLCKit archive name: https://github.com/videolan/vlc/tree/79128878ddb2c280bbb6c89c76a46b31a80ade1c .
- Windows VLC 3.0.24 source tag: https://github.com/videolan/vlc/tree/6de05adcbaf2e8b85fe86aad4169393098628119 ; upstream release directory: https://download.videolan.org/videolan/vlc/3.0.24/ . The original GPL-2.0 and LGPL-2.1 texts from that revision are included in the licenses directory.
- Windows App SDK 1.5.5 (1.5.240627000), official installer and redistributable: https://learn.microsoft.com/en-us/windows/apps/windows-app-sdk/downloads-archive#windows-app-sdk-15 . Preserve the exact package terms and notices; this link is not a blanket GPL-compatibility determination.

OMP does not intend to restrict recipients' rights to modify LGPL libraries or debug such modifications. The Windows distribution uses separate libVLC/LibVLCSharp/TagLibSharp binaries; use a separate local copy of the application and replace the relevant libraries with interface-compatible builds of the same architecture (for native VLC, keep the core and plugins mutually compatible). On macOS, OMP links to the separate VLCKit.framework under Contents/Frameworks with an executable-relative runtime search path. In a writable copy of the app, an interface-compatible ARM64 framework can be substituted; the changed copy may need local ad-hoc re-signing of the framework and app. The source build script is available for rebuilding OMP. Do not disable system-wide security checks. These are integration facts and a proposed replacement path, not a completed replacement test.

The above source references identify upstream revisions but do not yet establish complete corresponding source, contrib dependency versions, build flags, or the applicable source-delivery method for every shipped binary. See RELEASE-LICENSE-STATUS.md for the remaining release review. 

## Distribution review — pending
This is a direct-dependency inventory from the current macOS build and Windows csproj, not an exhaustive SBOM or legal certification. Before binary publication, resolve all transitive NuGet/runtime dependencies; inspect the exact VLCKit and Windows VLC plugin binaries and build flags, include original notices and complete applicable texts, provide corresponding source by a compliant distribution method, and verify replacement/relinking rights and codec restrictions. Record archive hashes and evidence in a completed release review. The stable gate must not be bypassed by creating a placeholder approval file.
