# 0.10.0 redistribution checklist — pending

This document is a work-in-progress status record, not the completed RELEASE-LICENSE-REVIEW.md required by the stable publication gate.

- [x] First-party GPL-3.0-or-later full license and explicit scope.
- [x] Declared macOS and Windows direct runtime dependency inventory, upstream references and common license texts.
- [x] Exact NAudio copyright and MIT notice.
- [x] Build configuration copies notices and texts into new Mac app and Windows publish output.
- [x] CI verified required license files in macOS app and Windows publish tree (run 47593729188).
- [ ] Resolve and archive exact transitive NuGet and runtime licenses and notices; inspect every VLC module and build flag.
- [ ] Match shipped native VLC/VLCKit binaries to full corresponding source and compilation/configuration materials; establish a compliant method of making these available to recipients.
- [ ] Verify LGPL replacement/relinking rights, GPL/LGPL compatibility, runtime redistribution terms, codec restrictions and asset provenance.
- [ ] Complete release review with source SHA, binary SHA-256, SBOM/notice inventory and reviewer record; only then create RELEASE-LICENSE-REVIEW.md.

Do not claim a stable release or bypass the existing parity and redistribution gates.

## Second audit: ten review areas (2026-12-06)

1. First-party scope: preserve GPL grant and upstream rights; other repositories retain MIT where already present.
2. VLC: versioned VLCKit 3.7.3 and LibVLCSharp 3.9.3 upstream license texts archived.
3. Windows: exact TagLibSharp-2.3.0 COPYING text archived; NAudio 2.2.1 exact license retained. NuGet package metadata and shipped files will be collected by CI, not assumed.
4. Rust: related Tauri and Swift branches now enumerate 511 Cargo.lock entries each; licenses of resolved crates still require package evidence.
5. Mobile: actual nested target lockfile lists 168 npm entries; Android/iOS native graphs still pending.
6. AI: related Rust and Swift branches flag a pinned Silero Rust implementation lacking an explicit code license at the reviewed revision; model licensing is separate.
7. Mobile: resolved Capgo player 8.3.0 MPL-2.0 and HLS.js 1.7.4 upstream terms archived.
8. FFmpeg: wrapper package GPL-3.0-or-later is not a license determination for the downloaded native binary; verify exact flags and source.
9. Packaging: CI checks required license files in Mac and Windows publish trees and uploads their inventory; new build results pending.
10. Binary evidence: collect-license-evidence.py inventories shipped files, SHA-256, NuGet metadata and available notices. It is evidence only, not approval. Corresponding source, module obligations, relinking and native package checks remain unresolved.

The source changes above are not a full ten-cycle build audit of every branch. Stable release remains gated.

## Successful native verification — 2026-12-06

Tested source: 175a5f4e95d7a4f687ba102dfedeacd01705452a. [CI run 47593729188](https://github.com/trisanghy/open-media-player/actions/runs/47593729188) passed macOS, Windows, localization, parity and screenshot archival. The successful Windows build uses explicit x64 Platform/PlatformTarget and self-contained Windows App SDK. The Windows self-test and actual VLC playback smoke passed.

Downloaded and inspected both license evidence archives: [macOS](https://github.com/trisanghy/open-media-player/actions/runs/47593729188/artifacts/15963639857) (77 published-tree entries), [Windows](https://github.com/trisanghy/open-media-player/actions/runs/47593729188/artifacts/15964460022) (1,152 published-tree entries, 119 NuGet package records). Windows records include Microsoft.WindowsAppSDK 1.5.240627000 (license file), SharpDX 4.2.0, NAudio subpackages and native VLC modules. Some records lack license declarations or individual notice files. Shipped binary component license/corresponding-source and asset review remains incomplete. Artifact evidence is not a completed redistribution approval. No Stable tag or main promotion is authorized by this document alone.

## Follow-up artifact review — 2026-12-06

Both CI ZIPs were inspected directly. The original collector recorded hashes of the six packaged license texts but copied only THIRD_PARTY.md into published-notices because its filename filter missed component-prefixed names. Fixed collector to preserve license-directory contents, component-prefixed notices, old notice patterns and legacy NuGet licenseUrl metadata. Windows inventory includes 119 NuGet entries, 103 without a modern license declaration; these are not necessarily unlicensed, and some are build-only or historical framework references. The exact SharpDX v4.2.0 MIT text is now included. Windows App SDK package-specific license/notice still needs review and distribution packaging verification. New CI must confirm corrected evidence extraction and unchanged application behavior. Stable redistribution review remains open.
