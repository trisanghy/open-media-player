# Fast CI build policy
Normal CI does not capture screenshots, render theme galleries, or update README image galleries. Optional manual macOS diagnostics: OMP_SCREENSHOTS=1 bash open-media-player/capture.sh home or playback. Windows visual smoke can be enabled with OMP_SCREENSHOTS=1 in its diagnostic environment.

- Upload the verified macOS DMG before functional smoke. Nightly manifests still require functional home/playback and package checks. Windows uploads the original updater-compatible artifact immediately after functional smoke.
- Reuse the official VLCKit archive after pinned SHA-256 and size validation. Restore NuGet through the project package references and preserve license checks.
- Reuse FrameOutput.o only for an exact source/compiler/SDK/target/flags key, matching digest and architecture. Lab and Self Optimize archive it under previews-local/build-reuse/frame-output/ with the existing thin-app archive. Cache misses compile from source.
- Shared Swift probe sources live under open-media-player/ci. Normal tests check live windows, presented video frame counters, seek/subtitles, PiP and functional GUI reports, not screenshot pixels or a visual theme matrix.
- Stable publication remains explicitly approved and gated; historical checkpoints stay unchanged.
