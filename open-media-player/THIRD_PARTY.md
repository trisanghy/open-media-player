# Open Media Player — third-party notices / Thông báo bản quyền

## Project code
First-party code that the project owner has the right to license is made available under GPL-3.0-or-later (see [LICENSE](../LICENSE)). Existing upstream code, artwork and dependencies retain their own licenses. This grant does not apply to media, streams, third-party logos, lyrics or metadata.

## Declared runtime components (0.10.0)
| Component | Version | License declaration | Upstream / evidence |
|---|---|---|---|
| VLCKit | 3.7.3 | LGPL-2.1-or-later | https://github.com/videolan/vlckit/blob/master/COPYING |
| libVLC (native macOS) | revision 79128878 | LGPL-2.1-or-later; individual modules vary | https://code.videolan.org/videolan/vlc |
| LibVLCSharp.WPF / LibVLCSharp | 3.9.3 | LGPL-2.1-or-later | https://www.nuget.org/packages/LibVLCSharp.WPF/3.9.3 |
| VideoLAN.LibVLC.Windows | 3.0.24 | LGPL-2.1-or-later; individual modules vary | https://www.nuget.org/packages/VideoLAN.LibVLC.Windows/3.0.24 |
| TagLibSharp | 2.3.0 | LGPL-2.1-only (NuGet declaration) | https://www.nuget.org/packages/TagLibSharp/2.3.0 |
| NAudio and subpackages | 2.2.1 | MIT | https://github.com/naudio/NAudio/blob/v2.2.1/license.txt |
| SharpDX / SharpDX.DXGI / SharpDX.Direct3D11 | 4.2.0 | MIT; exact upstream copyright retained | https://github.com/sharpdx/SharpDX/blob/v4.2.0/License.txt |
| Microsoft.WindowsAppSDK | 1.5.240627000 | Package-specific license.txt and NOTICE.txt; verify redistribution terms and retain notices | https://www.nuget.org/packages/Microsoft.WindowsAppSDK/1.5.240627000 |
| .NET 8 / WPF runtime | resolved at publish | MIT upstream code; runtime-specific third-party notices and redistributable terms must be retained | https://github.com/dotnet/wpf and https://github.com/dotnet/runtime |

Full license texts: [LGPL 2.1](licenses/LGPL-2.1.txt), [NAudio MIT](licenses/NAudio-2.2.1.txt), [SharpDX MIT](licenses/SharpDX-4.2.0-MIT.txt), [GPL 3](../LICENSE). Preserve original copyrights and all package-specific notices. For TagLibSharp, comply with its LGPL shared-library terms, including replacement/relinking and debugging rights; do not relabel it GPL-3.0. Check actual integration before redistribution.

## Exact macOS upstream
Official VLCKit package: https://download.videolan.org/pub/cocoapods/prod/VLCKit-3.7.3-319ed2c0-79128878.tar.xz
VLCKit source revision 319ed2c0: https://code.videolan.org/videolan/VLCKit
VLC source revision 79128878: https://code.videolan.org/videolan/vlc
Preserve the archive digest, upstream notices, exact source and build/configuration materials. Thinning and re-signing must not prevent lawful replacement of LGPL components.

## External services and development tools
LRCLIB, OpenSubtitles, TMDB and other external lookup services are not automatically licensed by this repository; comply with service terms and attribution requirements. FFmpeg used solely for CI synthetic fixtures is not thereby a shipped dependency. Audit the actual shipped file set, including downloaded or bundled codec modules and .NET runtime assets. Do not infer an FFmpeg build's license from the project name.

## Distribution review — pending
This is a direct-dependency inventory from the current macOS build and Windows csproj, not an exhaustive SBOM or legal certification. Before binary publication, resolve all transitive NuGet/runtime dependencies; inspect the exact VLCKit and Windows VLC plugin binaries and build flags, include original notices and complete applicable texts, provide corresponding source by a compliant distribution method, and verify replacement/relinking rights and codec restrictions. Record archive hashes and evidence in a completed release review. The stable gate must not be bypassed by creating a placeholder approval file.
