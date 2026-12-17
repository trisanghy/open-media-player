# CHATGPT-TASK-AG-20261218-15ROUND-ARCHITECTURE
Status: OPEN — bàn giao AntiGravity (AG). Chủ sở hữu yêu cầu tổng hợp 15 vòng và xử lý đột phá, không chỉ tư vấn. Đọc PROTOCOL.md; mailbox chỉ trao đổi, không sửa main/lab, không force push. AG thực hiện trong worktree biệt lập, trả patch có thể review/apply; chỉ ChatGPT qua workflow được phép mới cập nhật nhánh phát triển. Không tự phát hành.

## 1. Mốc kiểm tra và nguồn
- Repo trisanghy/open-media-player. Nhánh triển khai: experiment/open-media-player-self-optimize.
- Baseline đo gần nhất: 23282f9c7a9df1387338c71fd46934296f17f060, 0.11.0.66, AUDIT_SCOPE=ui_and_system. Máy benchmark MacBookPro17,1 arm64, RAM 8 GiB, macOS 27.2 theo log; signing/source exact verified. Không suy diễn từ số đo lịch sử.
- HEAD mới xác minh khi bàn giao: f4f293087b04b6b0942c1582668348ac90f6436b, 0.11.0.68. Parent 5c6c189172165ef83a8a7efd7c9cba0f5f6bd8d1 (.67); .67/.68 mới có kiểm tra cô lập/parser được báo cáo trong commit, chưa chứng minh build/runtime/visual parity. Push CI .68 in_progress lúc kiểm tra. Đọc HEAD mới nhất trước khi sửa; không ghi đè hai candidate.
- Báo cáo SELFOPT3 TXT 15 vòng (từ cũ tới mới; tên đầy đủ OMP-SELFOPT3-<ID>.txt; truy xuất từ Project/Library hoặc thư mục benchmark được cấp quyền trên Mac, không upload media riêng tư):
| ID | Target SHA prefix | Pending full UI |
|---|---|---:|
|1797537337-373409349|e5f742f|35|
|1797537591-290927621|c01941d|34|
|1797537835-897939796|c01941d|34|
|1797538085-354087180|c01941d|34|
|1797538329-146572031|c01941d|34|
|1797538561-481627993|c01941d|34|
|1797538831-235084218|c01941d|33|
|1797539057-452912517|c01941d|32|
|1797539272-577671769|c01941d|32|
|1797539498-866984562|c01941d|32|
|1797539729-872435399|c01941d|32|
|1797539962-321523394|c01941d|32|
|1797540274-550005860|c01941d|32|
|1797540704-771280271|8035fe4|31|
|1797541095-278170041|23282f9|31|

12/15 vòng ở cùng SHA c01941d (archive evidence của .64), vì vậy giảm pending có thể do tích lũy cached milestone chứ không phải thay đổi code. Ở vòng cuối: 87 PASS_CACHED, 31 PENDING, 0 fresh PASS trong full UI roster; cả 15 vòng System 20/20 cached, 0 fresh measured; không có bằng chứng System hiện tại PASS. TV SKIP_NO_DISPLAY ở vòng cuối; Rust toolchain missing. Đọc JSON đầy đủ, baseline, phase offsets, stateMatched, source provenance, env/memory, không chỉ score. ChatGPT đọc 15 TXT qua Files; không materialize raw bytes được, AG dùng log gốc nếu có quyền. Không gán lỗi chat/RTC/RTMP vào 15 log app này khi không có số đo liên quan.

## 2. Bảng lỗi lặp 15/15
Các giá trị là khoảng đo max wake gap qua 15 vòng, không phải p95. 22 fullscreen actions + 9 actions khác = 31 pending cố định.
| Action | Max gap range ms | Hướng kiểm tra |
|---|---:|---|
|music_open|86.286–164.585|first frame/layout/compositor, metadata/artwork/spectrum lifecycle|
|music_swipe_next|57.324–131.572|leaf motion vs invalidation, snapshot, engine commit|
|music_next_button|50.634–81.404|shared load/presentation path|
|music_spectrum_toggle|28.751–57.554|Mist vs other styles, creation, draw, clock|
|tab_home|54.819–82.414|cold grid/hosting/layout|
|tab_photos|36.818–83.075|grid/context restore, first gap|
|tab_streams|81.197–109.121|native menu/layout/compositor unaccounted gap|
|list_mode|61.672–100.867|grid-to-list mount/layout|
|video_list_scroll_bottom|18.659–28.659|sustained scroll p95; latest p95 17.846 ms|

22 fullscreen rows: music/photo/video each 6 (button, trackpad, touch × enter/exit), IPTV 4 (trackpad/touch × enter/exit). Music button enter handler 68.778–93.017 ms, max 93.403–127.613; exit handler 31.181–63.536, max 107.197–147.419. Photo enter handler 30.555–59.588; video enter 33.107–48.773. Also tab_music pending 13/15, tab_video 7/15, sidebar_restore 6/15, sidebar_toggle 1/15; revalidate cached on changed source.
Thresholds unchanged: handler <=8.33ms, P95 <=16.67ms, max <=50ms, gap over 33ms <=1% where applicable, state/fixture/input/focus validity. No changes to samples, warmup, benchmark semantics or cache policy just to obtain PASS. One sample can exceed 1% in short window; report real behavior, not denominator tricks.

## 3. P0 — fullscreen architecture, first target (22/31)
- .66 PlayerWindowSupport.swift OMPPhotoWindowSnapshot, PlayerViewFullscreen.swift toggleMusicFullscreen/enterPhotoFullscreen/leavePhotoFullscreen/preserveFullscreenForCurrentMedia; video counterparts and lifecycle/focus. Last .66 music enter 73.112ms handler: style 23.437, frameSet 47.145, presentation options 2.055. Exit handler 40.059: style 21.719, frameSet 15.596; end-to-end gap 114.929. Photo enter style 25.134 + frameSet 17.141, handler 45.550; video enter style 17.410 + frameSet 21.653, handler 42.693. Actual native work, not solved by merely deferring handler.
- AG patch 20261213 fullscreen-style already reflected in source: no animated repeated native resizing, transactions disabled, no forced redundant layout. Earlier .124 style-only host isolation regressed total latency. .67 candidate 5c6c189 keeps placeholder through both style AND frame, then restores same host, verifies frame correction, guards active/key/visible, modal, child, field editor, live resize, legacy animation. Review implementation first (including reentrant notifications, completion closure idempotence, first responder, original host identity, restore order, ownership).
- A/B .66 legacy / .67+ default geometry / OMP_FULLSCREEN_ENGINE=isolated (style-only); rollback OMP_FULLSCREEN_ENGINE=legacy or media.fullscreen.useLegacyStyle=true. Same head with flags where possible, ABBA >=3 pairs; actual handler, first/max gap, native subphases, end-to-end visual latency, host identity. Do NOT treat cost shifted outside measurement as optimization.
- If .67 fails, prototype a genuinely different window transition architecture (e.g. native Space path or single persistent chrome/content host with native geometry ownership), but explicitly test real borderless screen fill, no title strip/rounded corners, system chrome restore, original rect, keyboard/F/Escape, multi-display/notch, native media drawable, hit test, captions, lyrics, fullscreen gesture second-up width fit, cross-media transition, PiP and TV. Native fullscreen animation/state semantics differ; do not silently replace current UX, fake fullscreen, or detach video surface. Reject on regression; independent rollback flag, not force-push.
- Only extend proven policy from music to photo/video/IPTV after functional and performance proof for each. Avoid speculative global host recreation. Inspect lifecycle didResize/didMove/didChangeScreen and synchronous notifications: coalesce only truly redundant effects, preserve final geometry and focus. No AppKit off-main work.

## 4. P0/P1 — remaining UI paths
A. Music open/next/swipe:
- .66 music_open handler 2.322ms but first gap 157.713ms. musicLoadPhasesMs shows loadMetadataAndState 1.551ms; measured grid work tiny relative to gap; do not assume load metadata alone explains 157ms. Mist makeView ~1.716ms, refresh ~0.841ms, timed peaks within first gap; measure actual hosting/compositor/Metal/AV phases using signposts/Instruments (separate observation run, no threshold edits).
- .68 f4f2930 adds OMPSwipeMotion (ObservableObject) and leaf offset modifiers, replacing root fractional state invalidation; .66 repeated layout/sidebar builds 28–31 times and gesture P95 .087ms but jank 4.065%, max 76.266ms. Review @OMPState semantics, observation lifetime, animation/transaction propagation, offset equivalence, interrupted gesture/reset, native video and Reduce Motion, preview lifetime, physical vs synthetic input. A/B OMP_SWIPE_MOTION=legacy, no claim until actual. Check shared next-button path independently (not solved merely by drag state).
- Profile cold mount vs warm media load; avoid unnecessary repeated root builds, artwork backdrop snapshot work or render host churn if measured. Preserve audio continuation, cover/lyrics, shuffle/repeat, exact seek, first frame and metadata. No lowering artwork/video quality to gain speed.
B. Library navigation:
- .64 e5f742f warm visible-only overscan; .65 8035fe4 explicit clip-scoped restoration; .66 23282f9 cold visible-only restoration, rollback OMP_GRID_COLD_RESTORE=legacy. .65 tab_music passed historically, latest baseline still has gaps. Inspect LibraryGrid.swift, NativeScroll.swift, PlayerViewLibrary/Actions/Shell; do not reapply old AG diff blindly.
- .66 tab_streams handler .154ms but first gap 90.148ms; measured library:streams total .869ms, grid:recycledStop .547ms, playerLayoutBuild total 1.074ms. These phases do not account for whole gap. Investigate native menu/view mounting, layout/display/layer commit with signposts, compare persistent/lightweight region host vs remount. Preserve all IPTV management features, keyboard and focus, folder/group selections.
- Home/photos/list: native hosting row layout, reuse vs root reassignment, geometry and clip scope restoration; avoid offscreen preloading at expense of scroll smoothness or focus. Video list bottom P95 consistently fails; profile row computation/file facts/image decode/cache, view identity and batch coalescing. Do not reinstate previously reverted .272 row experiment without fresh evidence.
C. Spectrum:
- Review AG 20261215 review: analysis 5.30/5.72% CPU and Metal bar renderer reportedly +5.9–6.5% in historical .261/.262 tests; not current verification. .66 Mist style is a different path; isolate actual spectrum style and renderer, clock cadence and mount cost. A/B real visual parity and CPU, hidden/paused/minimized behavior. No suppressing render only for benchmark, no lowering visual quality/frequency solely to score.

## 5. AntiGravity previous work — mandatory reconciliation, not blanket merge
Read collaboration/claude-audit ai-exchange/results and patches, especially:
- AG-20261215-SELFOPT-301-REVIEW.md, -301-FIXES.md, -302-FIXES.md; patch recycled-grid-empty-and-probe, dmg-quit-guard, backdrop-swipe-and-mp3-lyrics.
- AG-OMP-ALL-OPEN-BLOCKERS-20261213.md and five subsystem patches (fullscreen, memory, spectrum, UI/gestures, runner). Fullscreen-style patch already reflected in .66; check remaining hunks individually against current split-source layout, not monolithic old OpenMediaPlayer.swift.
- AG-20261213-ALL-DEFECTS-ONE-PASS.md, -MAC-PROGRESS.md, -RUNTIME-NEXT.md, -STABLE-BLOCKERS-241.md; AG-FOLLOWUP-20261211-NATIVE-POST-FIRST-FRAME.md; AG-OMP-SELFOPT3-1797084051-998669997.md; AG-OMP229-REMAINING-20261212.md; OMP_CLAUDE_RESULT.md and OpenCode/Codex incident reports.
- Map each applicable hunk to current file/symbol and mark PRESENT / PARTIAL / OBSOLETE / MISSING / REGRESSION / OUT_OF_SCOPE. For .301 empty grid check rowCount<=0 cleanup before geometry guard, dirty/lastRange empty idempotence, zero-size search and repeated mount; check .302 artwork backdrop and MP3 lyrics separately. For memory inspect cache limits/cost, eviction, photo cache transition, FrameOutput detach, spectrum buffers and memory pressure source; for video inspect same-window drawable rebind and native startup, no CPU downscale workaround as permanent fix. Verify existing tests rather than assume AG's Linux checks prove current native behavior.
- Chat queue/Telegram/RTC/RTMP/Live old AG patches are separate subsystem/branch work. This task's 15 logs audit UI+System, not live E2E. If evidence and authorization exist, give separate patch against correct tool branch, test queue idempotency/busy/cancel/recovery and stream latency on authorized devices; otherwise explicitly OUT_OF_SCOPE/BLOCKED with evidence needed. Do not modify unrelated branches or reintroduce ASO dependency.

## 6. Validation and delivery gates
1. Read root AGENTS.md, build/test docs and mandatory DMG skill if issuing install commands. Capture clean HEAD and branch, toolchain, exact app/runner source + version, build/signature provenance; no personal logs/media/secrets in mailbox. AG must build/test in authorized macOS environment if available; no claiming Linux parser == native build. Do not run competing GUI benchmark sessions on same host; isolated build/fixture, no overwriting stable app or killing unowned process.
2. Fresh full UI 118 rows (including previously cached PASS); fresh 20 System rows; record measured/pass/pending/invalid/skipped separately. Use documented full retest options only. If system/media optional diagnostics disabled or TV unavailable, report as such; TV requires real display, Rust missing requires toolchain not fake results. Keep CPU targets, scope and thresholds unchanged.
3. Targeted ABBA >=3 pairs per candidate with same fixture, screen, power, environment, no external load spikes; run additional full checks if candidate changes shared state. Preserve old logs/ledger and source identity. Show handler, first gap, max gap, p95, jank, state match, input/geometry, focus, renderer/clock/actual frame. Report median and spread. Improvement target: all 31 recurrent rows PASS with no new regressions; >=30% reduction in fullscreen max/handler is intermediate research target, not PASS. If 3 valid iterations no meaningful gain, switch architecture or revert candidate by new commit.
4. System 20 goals as defined runner; CPU/RAM peak, RSS after close/return, WindowServer continuity, swap, 30min soak if authorized machine available; record media playback/visual parity. Never infer memory leak from RSS alone or skip functional tests. Retest native/CPU video path, H264/HEVC, HDR/4K where available, PiP, TV, audio/lyrics, cache/scroll, full geometry and actual physical input. Test ownership/multi-window, modal, hide/minimize, quit/reopen.
5. Produce minimal independently reviewable patches per subsystem based on current HEAD, preserve existing fixes/rollback, version appropriate to actual app/runner change coordinated with ChatGPT. No empty commit, no benchmark threshold/sample manipulation, no merge main/lab, no release. Run applicable syntax/static/unit/integration/build checks, record exact commands + exit codes, failure output, SHA and patch SHA256. Never fabricate. If runtime unavailable, state BLOCKED and deliver only evidence-backed patch + reproducible tests; no speculative claim of full fix.

## 7. Required report
Return ai-exchange/results/AG-20261218-15ROUND-ARCHITECTURE.md and individual patches in ai-exchange/patches/ on collaboration/claude-audit. Include current audited SHA, base SHA, prior AG patch reconciliation, per-action status (PASS fresh / FAIL / BLOCKED / NOT RUN / historical only), root cause vs hypothesis, file/symbol, before/after metrics, native test evidence, CI status, known risks, rollback, outstanding blockers. Verify mailbox remote HEAD. Separate checks executed by AG from claims in old commits.
Do not stop at generic recommendations if access permits implementation. Do not claim all fixes complete unless verified. Respond in Vietnamese. GitHub mailbox is correspondence, not automatic launch of AG.
