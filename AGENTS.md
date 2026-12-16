# Open Media Player — immutable source location

Only edit Open Media Player source in `trisanghy/open-media-player`, branch `experiment/open-media-player-lab`, folder `open-media-player/`. Do not edit the old player source in `trisanghy/trisanghy.github.io`.

## Mandatory OMP CI and updater contract

- Work on the authorized branch only. Do not move main, publish Stable, force-push or change repository security settings without explicit approval.
- Batch CI/workflow fixes into one reviewed commit. Do not edit workflow files while a Nightly publication is pending unless fixing a blocking failure; first inspect active runs and retain verified artifacts. Ordinary app changes must bump the branch version. Workflow-only fixes need not bump the app version.
- Never cancel an active Mac build merely because another source commit is queued. Mac ARM64 is the critical path: native build, verified DMG, basic home/external-open smoke, license/provenance, Nightly release and updater manifest come before extended playback/PiP, parser benchmarks and Windows. Nightly is experimental; never claim deferred checks passed. Stable retains all full cross-platform gates. Keep the DMG artifact independently available.
- For GitHub's built-in token, reserve the exact immutable Nightly source tag before expensive compilation while its .github/workflows tree matches the default branch; check the remote tag SHA again at publication. A reserved tag is not a release. Do not create or move an unauthorized historical tag. If not authorized, fail visibly; never invent a release, retag a different commit, bypass permission restrictions, or silently skip a required publication. Ordinary source-only changes must not block publication.
- Never mark a Nightly as delivered until its public immutable release, exact source SHA, DMG, checksum and channel manifest have been verified. Older releases must never replace newer ones; retry concurrent manifest writes safely. Existing releases must not be overwritten. On a publish failure, keep artifacts/cache; do not rebuild unchanged source merely to retry an authorized release.
- Stable requires explicit approval and its full cross-platform gates. Lab and Self Optimize remain isolated; a CI pass alone does not mean the app can discover the update.
- Report actual CI and manifest state, not estimates or assumed success. If blocked by external permissions, state the exact evidence and do not ask for secrets in chat.

- Mac and Windows have separate job-level concurrency so previous Windows work cannot hold the next Mac update in the workflow-level queue. Preserve exact compiler cache keys; a workflow-only change must not invalidate a verified executable. Record measured cold and warm build timings separately.

- App update discovery must read the channel-specific verified manifest first, with a cache-busting request, and fall back to the Releases API only for unavailable/invalid metadata. Never treat a successful HTTP response containing an older generic release list as authoritative. Keep all DMG identity, signing and checksum checks.

- Explicit user-requested Mac CI restart: use a preview commit marked `[restart mac]` to cancel the previous Mac preview job via the same concurrency group. Ordinary commits never cancel an active Mac build; never apply this marker to Stable or release-verification runs.
