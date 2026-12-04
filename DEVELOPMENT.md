# Development and release policy

- Only active development/build branch: `experiment/open-media-player-lab`. Check its actual HEAD before editing; use a new commit and never force-push.
- Keep the original website repository as historical backup. Do not edit it as the active player source.
- Preserve existing approved UI and functionality. Document platform-specific differences; do not claim parity from source alone.
- For every code iteration, compile Mac and Windows, run localization, scanner and metadata tests, capture actual application windows and verify media playback. Record SHA, version, CI run and screenshot evidence in the changelog.
- English is the default interface language. Keep English and Vietnamese strings in sync.
- A preview archive is not a Stable release. Never create a Stable tag, publish Stable or promote a prerelease without explicit owner instruction. No automatic promotion to main.
- Do not overwrite verified preview pointers with failing or superseded builds.
- Review the project license, third-party redistribution conditions and secrets before publishing any public release package.

The current version calculators and CI are in `open-media-player/` and `.github/workflows/open-media-player.yml`.

- All future Open Media Player source changes and preview builds belong to `experiment/open-media-player-lab`. The former demo branch is historical; do not commit new product work there. Never force-push, merge to main or publish Stable without explicit owner approval.
