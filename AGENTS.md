# Open Media Player — immutable development rules

- Canonical source: `trisanghy/open-media-player`, branch `experiment/open-media-player-lab`, folder `open-media-player/`. Verify branch HEAD and installer target before every write.
- The former website demo branch is historical; never change or build old player source.
- Group related macOS, Windows, tests, localization and documentation changes into one meaningful commit per round. Never force-push, rewrite pushed history or overwrite concurrent edits.
- Preserve existing features and preferences; keep the existing installer pointed at Lab HEAD.
- Verify CI and actual UI captures; disclose unverified functionality. Never publish Stable or replace Stable tags/assets without explicit authorization.
