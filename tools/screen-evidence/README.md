# Shared screen evidence 1.0.0

Local visual evidence for macOS applications and GitHub-hosted test scripts. No uploads, network calls, or benchmark scoring in the common module.

- `python3 tools/screen-evidence/screen_evidence.py self-test`
- For a caller-owned synthetic window: use `FrameEvidence.add(path, verified=True)`, `mark()`, and `finish(destination, result, source_verified=True)` after timing. Frames must be immutable; not compositor FPS. No clip for PASS or SLOW unless verification is explicitly requested.
- For a separate diagnostic on a clean display: `python3 tools/screen-evidence/screen_evidence.py record --allow-full-display --seconds 20 --verify -- <local-test-command>`. The optional test marker file uses `{"offset_s": number}` via SCREEN_EVIDENCE_TRIGGER. Raw recording stays local. Explicit opt-in; do not collect personal media or other windows.

## OMP black-screen reproduction 1.0.0

Field observation: ordinary launch sometimes black, but seek restores image; recording-first may mask the issue. The prior synthetic fixture was portrait-mp4-h264.mp4. Keep the same installed app, fixture and preferences, quit normally between arms. No benchmark IPC, build, or forced quit. Do not infer pixels from hasVideoOut or clocks. A phone video is the independent observation channel for the unrecorded interval.

1. `python3 tools/screen-evidence/omp_black_screen_ab.py --self-test`
2. `python3 tools/screen-evidence/omp_black_screen_ab.py --arm baseline` (normal launch, no recording).
3. `python3 tools/screen-evidence/omp_black_screen_ab.py --arm after --allow-full-display` (capture requested 8 s after open).
4. `python3 tools/screen-evidence/omp_black_screen_ab.py --arm before --allow-full-display` (recording before open).
5. Repeat after with `--seek` to request a right-arrow seek six seconds after capture starts. A returned key command does not prove seek; check the trace and images. Accessibility permission may be required.

For OMP 0.10.2.200 or later with the opt-in diagnostic, repeat arms with `--trace` to log bounded native vout, clock, visibility, track, renderer, recovery and seek. This is not the benchmark IPC; the diagnostic itself can still affect scheduling. `--arm trigger --trace --allow-full-display` automatically requests capture on persistent eligible loss of native output or a previously progressing nonzero clock stuck at a value. It cannot detect black pixels if VLC reports normal output. No trigger is not PASS. A zero startup clock alone is not classified.

Reports and clips are private local files on Desktop. Inspect recording before sharing; full display can contain other apps. No automatic delivery or runner integration in this change. A production seek recovery is deliberately not introduced without field reproduction. The diagnostic flag does not change normal playback policy.
