# Changelog / Nhật ký thay đổi

## 2026-12-04 — Independent preview migration

- Migrated all 518 tracked project and workflow files from source commit [cd9d32c](https://github.com/trisanghy/trisanghy.github.io/commit/cd9d32c547d4861c1f5123aa2989273e490f6211).
- Continued the original 0.9.x patch sequence (migration import: 0.9.224).
- Rebound source-build, preview archive and Windows artifact lookup URLs to the independent repository.
- Retained legacy preview binaries and real screenshots as historical evidence; they do not verify the migrated build.
- Added English/Vietnamese project documentation and clear preview-only instructions.

**Evidence:** [Initial independent CI run](https://github.com/trisanghy/open-media-player/actions/runs/47273434295). Consult its job conclusions and artifact screenshots; migration itself does not certify playback or GUI parity.

No Stable tag or release.

## 2026-12-04 — Independent project naming

- Renamed the active project directory to `open-media-player/` and CI workflow to `open-media-player.yml`; updated build, updater, archive and documentation paths.
- Kept the existing development branch for compatibility; historical version calculation includes both directory names. No Stable release.
