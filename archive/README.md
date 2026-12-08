# Historical preview archive — self-optimize

Old preview binaries, screenshots and build logs were removed from this branch's active checkout, not from Git history. The original snapshot is immutable and recoverable without force-push.

- Original snapshot: [1f4881329b8fcd2413ea6b7a63b674b90b0657e6](https://github.com/trisanghy/open-media-player/tree/1f4881329b8fcd2413ea6b7a63b674b90b0657e6)
- [Historical verified previews](https://github.com/trisanghy/open-media-player/tree/1f4881329b8fcd2413ea6b7a63b674b90b0657e6/open-media-player/previews)
- [Historical local previews](https://github.com/trisanghy/open-media-player/tree/1f4881329b8fcd2413ea6b7a63b674b90b0657e6/open-media-player/previews-local)
- Removed from the active checkout: 2106 files, 513238391 logical bytes (uncompressed Git tree sizes; not a network transfer or repository storage measurement).
- Retained both sets of current pointers and all existing subtrees for the three SHA identifiers referenced by multilingual README images or current installer pointers: 0b65335ee56e12904ff64d3d296db43489c88fd0, 600694044d78b82b4c11fe02099860dedadc7b75, 42107cf028d22a64d6baab574d4ae54c5023e797.

Restore a specific archived file if needed with `git restore --source=1f4881329b8fcd2413ea6b7a63b674b90b0657e6 -- <original-path>` in a separate working copy. Do not bulk-restore historical ZIPs into self-optimize. Main and lab are unchanged. No history was rewritten.


## Delivery recovery backup V1 — 2026-12-08

Operator confirmed report `OMP-SELFOPT3-1796735381-75399` was received from the exact OMP V13.84 runner. Full executable sender and supervisor are retained immutably in [OMP V13.84 confirmed snapshot](https://github.com/trisanghy/open-media-player/blob/c13891bf168e0dd498d3f67082d1b5b7fee55297/open-media-player/benchmarks/OMP_SelfOptimize_Auto.command). The previous transport-only recovery is retained in [V13.83](https://github.com/trisanghy/open-media-player/blob/35f034010a83b5fe50f590989f8f58721d77d543/open-media-player/benchmarks/OMP_SelfOptimize_Auto.command). The successful received report proves cached completion and delivery, not new playback performance. Never copy its incident-specific tab ID, temporary paths or marker into other runners.

Cross-repo sender parity 13.51.3 preserves exact route, tab, document token, payload SHA-256, source SHA and marker in a local private journal before insertion; a localized existing report card may be recovered after positively observed dispatch only with matching provenance, unique card, and exact marker or sufficiently matching truncated prefix. Unknown/multiple cards remain blocked. Keep durable submit intent and receipt/ACK verification. No repeat submission after uncertain send, no rebenchmark solely for delivery, no quota workaround. The new cross-repo patch has only static JavaScript syntax verification so far; macOS/Chrome integration remains unverified.

| Repository / branch | Before (full source) | After (full source) |
|---|---|---|
| open-iptv-pro / `experiment/self-optimize` | [4d7ce83a](https://github.com/trisanghy/open-iptv-pro/blob/4d7ce83a9e74e060f07dfae005df2a82f6aa0648/tools/SelfOptimize.command) | [80ae0da1](https://github.com/trisanghy/open-iptv-pro/blob/80ae0da156463765e6e32435860c809de9372e49/tools/SelfOptimize.command) |
| open-clipboard-pro / `experiment/self-optimize` | [4e31c92f](https://github.com/trisanghy/open-clipboard-pro/blob/4e31c92faffd90c13dc8e14cb4fe55215eab912f/launchers/OCP_Self_Optimize.command) | [a03a25a2](https://github.com/trisanghy/open-clipboard-pro/blob/a03a25a23766129f2422be0dd9b2e473c5297f4e/launchers/OCP_Self_Optimize.command) |
| keep-screen-on-apps-schedule / `experiment/self-optimize` | [0204546c](https://github.com/trisanghy/keep-screen-on-apps-schedule/blob/0204546c44e983a73b20725b0bf8bed901d389b8/tools/SelfOptimize.command) | [181f9145](https://github.com/trisanghy/keep-screen-on-apps-schedule/blob/181f914573027c675625bd54c7982dae3f8a9f3d/tools/SelfOptimize.command) |
| iptv-studio / `experiment/self-optimize` | [15c44a07](https://github.com/trisanghy/iptv-studio/blob/15c44a079061fc082ec3415621b834ebe648cc71/tools/SelfOptimize.command) | [209b3991](https://github.com/trisanghy/iptv-studio/blob/209b3991507ed760b0854c388652716034aaab86/tools/SelfOptimize.command) |
| open-iptv-pro-tizen / `experiment/self-optimize` | [c2b74fa3](https://github.com/trisanghy/open-iptv-pro-tizen/blob/c2b74fa3d2f2dc23986375bf2e555c628686a25a/tools/SelfOptimize.command) | [0b9515c1](https://github.com/trisanghy/open-iptv-pro-tizen/blob/0b9515c18daccb5b40ab1da185e5760d2bc64fb9/tools/SelfOptimize.command) |
| trisanghy.github.io / `experiment/self-optimize` | [2e88104a](https://github.com/trisanghy/trisanghy.github.io/blob/2e88104ac19b3736a4a00ed34db2f0983984ce82/tools/SelfOptimize.command) | [2f8534db](https://github.com/trisanghy/trisanghy.github.io/blob/2f8534dbcd7f0c18ba07e01a59ab8a97bb8be8fe/tools/SelfOptimize.command) |
| open-iptv-pro / `experiment/tizen-self-optimize` | [397a17b4](https://github.com/trisanghy/open-iptv-pro/blob/397a17b48ed1a512317f4f508b252284cca4e7d2/tools/SelfOptimize.command) | [a6ea3338](https://github.com/trisanghy/open-iptv-pro/blob/a6ea33387b8ee80e9d0d53f7572ef92e0615d72e/tools/SelfOptimize.command) |

Rollback: in a separate clean checkout of the intended self-optimize branch, verify the current HEAD, then use `git restore --source=<pinned-commit> -- <runner-path>`, review the diff, test syntax and commit a new fast-forward revision. Do not reset or force-push. Keep local outbox, journals and receipts when restoring code. Never include private reports or browser state in a public backup.
