# Lab promotion — 0.10.2.190

Promoted benchmarked application source d5d438cf5cd51ae01ee7471e98c534923ffaa73a, with runner V13.251 from 9535e7438be7da17eba3328b4a0daec2955eb5dc. Lab preview history retained. The newer 0.10.2.191 experiment is not included because there was no confirming benchmark at selection time.

Historical coverage: 22/23 cold profiles and 8/8 PiP profiles. The remaining portrait MP4 H.264 cold start was SLOW (1.423656916 s) and Video Phase Gate was not ready. This is a Lab prerelease, not a Stable release. Lab updater tracks Lab, not Self Optimize. CI must pass existing platform parity, screenshot and license gates before publishing a separate prerelease tag; main remains untouched.

## Stable candidate — 0.10.2.259

Requested promotion of Self Optimize source 732e4a326dd56f7f3e53f3386bd553367e092285 (runner V13.344). Preserve Lab preview history, Lab updater and release workflow; include current main 2cd9aaf25cbecf45dba59fbfabd86b65dbfb5f85 as a merge parent, retaining its Intel Hann-window compiler fix and architecture workflow. The Lab localization implementation already contains main's compiled dynamic rules plus ViewTranslations; retain it.

Latest supplied Mac benchmark is 0.10.2.258, not .259: system 19/20, UI 50/118, recovery 3/3. .259 does not yet have confirming Mac performance or visual-parity results. This candidate must pass the existing Mac/Windows native CI, parity, package, screenshot and dependency-evidence gates before publication. Do not claim full Self Optimize coverage or measured CPU improvement for .259. Stable publishing and main advancement remain the responsibility of the existing gated workflow.
