# 0.10.0 redistribution checklist — pending

This document is a work-in-progress status record, not the completed RELEASE-LICENSE-REVIEW.md required by the stable publication gate.

- [x] First-party GPL-3.0-or-later full license and explicit scope.
- [x] Declared macOS and Windows direct runtime dependency inventory, upstream references and common license texts.
- [x] Exact NAudio copyright and MIT notice.
- [x] Build configuration copies notices and texts into new Mac app and Windows publish output.
- [ ] Test the new packaging on both native targets; verify installed license files.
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
