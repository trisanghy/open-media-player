# 0.10.1 redistribution checklist — pending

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

## Runtime notice packaging — 2026-12-06

CI 47596017668 Windows job passed including self-test and native VLC smoke. Inspected the actual updated Windows evidence ZIP (artifact 15964922524): 1,153 shipped entries; 119 NuGet records; 115 records have either a modern license declaration or collected notice file. Four have neither: three SharpDX 4.2.0 packages (covered by the separately verified upstream MIT license text) and Microsoft.Windows.SDK.BuildTools 10.0.22621.756 (build tooling; verify it is not shipped). Legacy license URLs are now retained. This is not a count of approved redistribution rights. All seven packaged project/dependency license texts and THIRD_PARTY.md were captured in the ZIP.

The Windows App SDK NuGet archive contains Microsoft-specific software terms and third-party notices, not a blanket MIT grant for its binaries. Pin the already-resolved 1.5.240627000 package and copy its exact license.txt and NOTICE.txt into publish. CI must verify both. The .NET runtime packs were separately identified from MSBuild output as Microsoft.NETCore.App.Runtime.win-x64 and Microsoft.WindowsDesktop.App.Runtime.win-x64; WindowsDesktop version observed 8.0.34. A new CI step collects LICENSE and THIRD-PARTY-NOTICES directly from each exact pack using the included framework versions in the published runtimeconfig, before creating the inventory. Validate on the next build. Local publish outside CI must run the same helper before redistribution.

Microsoft deployment reference: https://learn.microsoft.com/en-us/windows/apps/package-and-deploy/self-contained-deploy/deploy-self-contained-apps . Deployment documentation is not by itself a determination that every shipped binary is redistributable under GPL-compatible terms. Native VLC corresponding source, module-specific terms and asset provenance remain open. No completed approval file has been created.

## Desktop runtime follow-up

CI 47596418518: Windows compilation/publish succeeded and .NET Core 8.0.34 pack notices were copied; the desktop pack notice collection failed, so playback/parity/publication were not reached. Mac and localization passed. The exact upstream WPF and WinForms v8.0.34 LICENSE.TXT and THIRD-PARTY-NOTICES.TXT are now archived. Collector keeps any actual pack root texts and adds the exact source notices with explicit provenance when the desktop package omits one. This fallback is not a claim that all packaged native files have been cleared. New CI must validate the fix. Stable review remains incomplete.

## 0.10.1 candidate

Previous run 47607614825: native Windows job passed; macOS built and captured 119 real windows but the downscaled pixel checker failed 43 settings captures. Direct image review and full-resolution sampling of the 45 settings screenshots showed readable labels in all three navigation bands, unlike the original white-on-white user screenshot (cropped to comparable sheet geometry). The checker now preserves native pixels and independently checks three navigation bands; its actual macOS execution still requires CI. The source updater now includes the root LICENSE in sparse checkout. New versioned candidate may be mirrored to main as source only; neither main nor a version marker is proof of stable publication. Do not create the completed redistribution review until the native VLC and other remaining obligations are verified.

## Light Minimal album backdrop refinement

Retain the animated album-cover backdrop on macOS and Windows. Reduce the Mac white scrim from 84% to 58%, use a subtle 2–10% white gradient and 58pt light-theme blur (dark theme unchanged). Reduce the Windows light scrim alpha from 215 to 130; dark alpha unchanged. The existing native theme matrix and settings contrast gate must pass again. The new color treatment has not yet been visually confirmed on the resulting build. No change to stable redistribution status.

## 0.10.2 native binary evidence review — 2026-12-06

CI [47615011761](https://github.com/trisanghy/open-media-player/actions/runs/47615011761) passed native macOS, Windows, localization, parity and screenshot archival for source 508e62df4f48897c4ee955d520d5362ac3a5048f. Stable publication was skipped. The two actual evidence ZIPs were downloaded and inspected: [Mac 15973925203](https://github.com/trisanghy/open-media-player/actions/runs/47615011761/artifacts/15973925203) and [Windows 15973785095](https://github.com/trisanghy/open-media-player/actions/runs/47615011761/artifacts/15973785095).

- macOS: 82 published entries (including symlinks), 12 notice candidates. The native VLCKit framework binary is 36,700,688 bytes, SHA-256 c591f3af09a53111a1d048bed203aeb3ede40d168e482705ca00935f397b3252. The official upstream archive hash recorded by build and repository evidence is 019afdae4e2e2d0f3ac325fac8f7ba0af25dca70b9d157df7d60db88e0be8e5d. The build verifies that archive, thins the framework to ARM64 and ad-hoc signs it; links OMP dynamically using @executable_path/../Frameworks. The individual embedded native modules cannot be inferred from the small bundle file count.
- Windows: 1,167 published entries, 119 resolved NuGet packages, 22 packaged notice candidates, 422 files under libvlc/. The actual manifest lists 321 VLC plugin DLLs, including 51 codec DLLs. Other plugin categories: demux 44, video_filter 39, access 31, audio_filter 22, video_chroma 19, stream_out 18, video_output 15, packetizer 13, mux 9, stream_filter 9, access_output 8, audio_output 7, spu 7, misc 5, visualization 4, services_discovery 3, text_renderer 3, video_splitter 3, audio_mixer 2, keystore 2, meta_engine 2, d3d11/d3d9/logger/lua/stream_extractor one each. Codec module names include avcodec, aom, dav1d, flac, opus, vorbis, vpx, x26410b, libass, and mpg123. These are actual file counts, not the count of independently licensed codec implementations.
- Windows libvlc.dll SHA-256 c0b1bedbc8e11267b39111733920a6af73d08791e333e4f8902eaffe4daf6db9; libvlccore.dll SHA-256 c089f281affe1e85c61edd5996c2b496191f82fa5cdc7ef709b0c09bf754cdbe. The resolved NuGet VideoLAN.LibVLC.Windows/3.0.24 declares LGPL-2.1-or-later; this declaration alone does not resolve every native plugin and its linked contrib dependencies.
- Confirmed full upstream Git revisions by fetching the commits: VLCKit 319ed2c0724e3d4c4d34889a62fef1ae269491bc; embedded VLC 79128878ddb2c280bbb6c89c76a46b31a80ade1c; Windows VLC source tag 3.0.24 resolves to 6de05adcbaf2e8b85fe86aad4169393098628119. Added exact COPYING and COPYING.LIB from that Windows VLC source revision. These will be picked up by the existing licenses/*.txt packaging rules. Actual corresponding-source completeness, contrib archives/patches and binary build provenance remain open.
- Microsoft Windows App SDK 1.5.240627000 is the documented 1.5.5 release dated 2024-07-09. Microsoft lists its runtime installer and redistributable at https://learn.microsoft.com/en-us/windows/apps/windows-app-sdk/downloads-archive#windows-app-sdk-15 . Inspected exact NuGet license sections 3 and 4: distribution conditions and restrictions on imposing source-disclosure terms on Microsoft code apply. The actual packaged LICENSE and NOTICE match the exact NuGet files byte-for-byte (SHA-256 b3ee2dbfdf34393650b5afcc4988173eb06fb3cfb94906058f76f24494df0fdc and e25393c0d340a1821827b093fa4dbbfcccd8feb7bf769e7fa773e3955cd5314b). This establishes notice preservation and a documented runtime deployment route, not GPL compatibility or clearance of every file in the self-contained SDK payload.
- .NET 8.0.34 runtime/WPF/WinForms notices appear in the actual published tree, including the recorded WPF/WinForms upstream fallback provenance. Of 119 resolved package records, 115 have modern license metadata or collected notice files; the three SharpDX packages are covered by the separately included MIT text, and Windows SDK BuildTools is build tooling (no path containing BuildTools in the published inventory; this is not a full byte-level exclusion proof).
- Added source and replacement information in THIRD_PARTY.md. LGPL replacement remains to be tested with interface-compatible modified libraries on both platforms. The current linked framework/DLL architecture is favorable, but ordinary playback tests do not prove replacement.
- Extended collect-license-evidence.py to write native-vlc-inventory.json with each Windows plugin hash, exact matching NuGet DLL paths, and macOS archive/framework hashes and native linkage/signature/symbol evidence. Missing or stripped symbols are not proof of absent modules. This new collector has not yet completed native CI. No package rights were broadened and no gate was removed.

Remaining: exact native module/contrib license and source mapping; verify the corresponding source distribution method; determine Microsoft runtime file-by-file terms and compatibility; exercise LGPL replacement; verify non-code assets; finish evidence for the actual final candidate and record review approval. Do not treat this progress record as RELEASE-LICENSE-REVIEW.md.
