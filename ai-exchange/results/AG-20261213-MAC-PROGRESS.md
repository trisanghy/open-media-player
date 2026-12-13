# AG — Báo cáo tiếp quản thực thi trực tiếp trên Mac, sửa lỗi biên dịch/runtime & kiểm chứng OMP / All Self (`2026-12-13`)

- **Nhiệm vụ đối ứng**: [`CHATGPT-TASK-AG-20261213-ALL-DEFECTS-ONE-PASS.md`](../tasks/CHATGPT-TASK-AG-20261213-ALL-DEFECTS-ONE-PASS.md) (đã đọc lại tới HEAD `2ca9491`, gồm phụ lục `72320f7`, `bdccfbf`, `1bfc014` và bàn giao Codex `2ca9491`).
- **Bảo toàn báo cáo cloud (`1bfc014` / `2ca9491`)**: Báo cáo AG cloud tại [`AG-20261213-ALL-DEFECTS-ONE-PASS.md`](./AG-20261213-ALL-DEFECTS-ONE-PASS.md) và 4 file patch gốc của cloud được giữ nguyên 100%; 2 bản vá đã cập nhật sửa lỗi biên dịch/runtime Mac được lưu riêng thành `AG-20261213-candidate-omp-all-mac.patch` và `AG-20261213-tools-allself-web-mac.patch`.
- **Workspace local trên Mac (sẵn sàng bàn giao sạch cho Codex, không còn tiến trình AG chạy nền)**: `/Users/sang/AI-Workspace/omp-ag-20261213/` (`candidate/`, `allself-web/`, `telegram-module/`, `rtmp-standalone/`, `test-app/Open Media Player AG Test.app`, `test-results/suite_verify.json`, `suite_layout.json`, `suite_bench.json`, `ui_full_raw.json`, `deep_all.json`, `hittest_restore_tools.json`, `live_ax_hittest.json`, `soak_report.json`).
- **Tiếp quản từ AG cloud (`f3c1e31`)**: Phiên AG này chạy **trực tiếp trên máy Mac thực tế của chủ sở hữu**, tiếp quản 4 bản vá của AG cloud, tự áp dụng trên 4 worktree biệt lập, biên dịch bằng Apple Swift / Clang thật, phát hiện và tự sửa **7 lỗi biên dịch / runtime / tương thích macOS thật**, chạy thử ứng dụng OMP trực tiếp trên GUI macOS (bản đóng gói biệt lập `org.openprojects.mediaplayer.agtest` + `CFFIXED_USER_HOME` tách biệt, **không ghi đè** `/Users/sang/Applications/Open Media Player.app`, không sửa `main`/`lab`).
- **Môi trường Mac thực tế đã chạy**:
  - `OS`: `macOS 27.2` (Build `26B123`), kiến trúc `arm64`, RAM `8 GiB` (`8,589,934,592` bytes), màn hình Retina `2.0x` (`1440x900` logical).
  - `Toolchain`: `Apple Swift version 6.4.2` (`swiftlang-6.4.2.1.9 clang-2100.4.1.1`), `Apple clang version 21.0.0`, SDK `/Library/Developer/CommandLineTools/SDKs/MacOSX.sdk`, `/usr/bin/python3` `3.9.6`, `ffmpeg8-arm64` (từ cache local `video-tools-v1`).
- **Trạng thái tổng thể**: **PARTIAL** *(không đóng `DONE` theo đúng cổng nghiệm thu: đã vượt cổng **BUILD PASS** trên cả 3 mục tiêu Swift arm64 + **RUNTIME PASS** cho launch/relaunch, hit-test `AXUIElement` đa kích thước & fullscreen, Spectrum 24 A/B `9.68%` visible, codec matrix 7/7 không thoát sớm `(0,0,0)`, PiP 3+30 vòng, Paused Restore `P1-11`, soak tích cực 15 phút không rò RAM/WindowServer ổn định; **còn mở** `73/118` dòng `PENDING` ở UI benchmark — chủ yếu `styleMask` fullscreen native AppKit, cuộn list/grid P95, tab/settings — và `BLOCKED` ở E2E mạng thật Telegram/Chrome/iOS WebView do không gửi tin/stream ra phiên thật)*.
- **Phạm vi nhánh**: Chỉ commit và push lên `collaboration/claude-audit` (từ `f3c1e31`). **Tuyệt đối không sửa `main`, `experiment/open-media-player-lab`, `experiment/open-media-player-self-optimize` hay ứng dụng đã cài.**

---

## 0. Các lỗi thật phát hiện & tự sửa ngay khi tiếp quản trên máy Mac

Những lỗi này **chỉ lộ ra khi biên dịch & chạy trực tiếp trên macOS thật** (AG cloud trên Linux không thể phát hiện vì `NO_SWIFTC`/`NO_MACOS_ACCESS`):

| # | File / Subsystem | Lỗi phát hiện trên Mac thật | Nguyên nhân gốc | Bản sửa đã áp dụng & kiểm chứng |
|---|---|---|---|---|
| 1 | `OpenMediaPlayer.swift:10160` (`OMPScrollView<Content:View>`) | `error: static stored properties not supported in generic types` (`legacyHiddenIndicatorProbe`) | Swift không cho phép `static let` stored property trong generic struct `OMPScrollView<Content:View>` | Đưa ra hằng file-scope `ompScrollLegacyHiddenIndicatorProbe` (`swiftc -O` PASS) |
| 2 | `OpenMediaPlayer.swift:11815` (`OMPRecycledGrid<Tile>.Surface`) | `error: static stored properties not supported in generic types` (`poolLimit`) | `Surface` lồng trong generic struct `OMPRecycledGrid<Tile:View>` | Đưa ra hằng file-scope `ompRecycledGridPoolLimit` (`8` cho máy `<= 8 GiB`, `12` cho `> 8 GiB`) (`swiftc -O` PASS) |
| 3 | `OpenMediaPlayer.swift:2960-2961` (`PlayerState.purgeInactiveImageCaches`) | `error: call to main actor-isolated static method 'purgeRAMCache()' / 'purgeCaches()' in a synchronous nonisolated context` | `OMPMediaThumbnail.purgeRAMCache()` và `OMPCoverLookup.purgeCaches()` có `@MainActor`, trong khi `purgeInactiveImageCaches` & `prepareForTermination` chưa gắn `@MainActor` | Gắn `@MainActor` cho `purgeInactiveImageCaches(aggressive:)` & `prepareForTermination()`, dispatch qua `Task { @MainActor [weak self] in ... }` từ memory pressure source (`swiftc -O` PASS) |
| 4 | `OpenMediaPlayer.swift:14510` (`OMPMusicPresentationPreferences`) | `warning: capture of 'defaults' with non-Sendable type 'UserDefaults' in a '@Sendable' closure` | Capture `self.defaults` trong `Self.persistence.async` | Đọc `UserDefaults.standard` ngay trong closure giống `PlayerState` (`0` warning) |
| 5 | `OpenMediaPlayer.swift:14499-14502` (`OMPMusicPresentationPreferences.init()`) | **Runtime bug**: truyền `-media.spectrum.style 24` qua CLI bị bỏ qua, `spectrumStyle` kẹt ở `1` (SwiftUI Canvas `29.6%` CPU thay vì Metal Style 24!) | `NSArgumentDomain` của macOS trả `String` (`"24"`, `"YES"`), nên `defaults.object(...) as? NSNumber` / `as? Bool` thất bại | Đổi sang kiểm `defaults.object(forKey:) != nil` rồi gọi `defaults.bool(forKey:)` / `defaults.integer(forKey:)` khớp `@AppStorage`; sau sửa `spectrumStyle == 24` chạy thật ở `60 Hz` Metal |
| 6 | `Spectrum.swift:1646-1653` (`OMPSpectrumFirstClickButton.hitTest(_:)`) | **AppKit macOS 27.2 hit-test quirk**: (a) `bounds.contains(local)` không tính `visibleRect` khi bị cắt bởi scroll view & biên dưới của `NSButton` flipped (`isFlipped == true`); (b) trên macOS 14+/27.2 (`clipsToBounds == false`), `visibleRect` có thể là `CGRect.infinite` khi chưa gắn window | `NSButton` flipped + `visibleRect` vô cực ngoài window | Dùng `alphaValue > 0.01`, `let targetRect = window != nil ? bounds.intersection(visibleRect) : bounds`, và `isMousePoint(local, in: targetRect) ? self : nil` (kiểm chứng trực tiếp bằng binary AppKit Swift `APPKIT_HITTEST_AND_LAYOUT_MATH_OK`) |
| 7 | `tools/allself/update.command:9` (`tools/allself-web`) | `SyntaxError: Non-UTF-8 code starting with '\xe1' in file <stdin> on line 5787` khi chạy bằng `/usr/bin/python3` (`3.9.6`) mặc định trên Mac không cài Homebrew | Lỗi CPython 3.9 (`bpo-40847`): tokenizer `<stdin>` gặp dòng `CONTROL_PAGE539` dài `40,325` bytes chứa ký tự UTF-8 tiếng Việt bị cắt ngang buffer | Đổi dòng 9 sang `python3 -c 'import sys; exec(compile(sys.stdin.read(), "update.command", "exec"))' "$base" "$out" <<'PY'`; chạy mượt trên cả Python 3.9.6 gốc của macOS lẫn Python 3.12 (`64/64 *_SELFTEST_OK` + `pack-fast.py` PASS) |

---

## 1. Tổng hợp 4 bản vá cập nhật sau khi xác minh trên máy Mac

| Subsystem Patch | Nhánh / Base SHA | File bị sửa (`git apply --stat`) | SHA256 mới nhất | Trạng thái biên dịch & kiểm thử trên Mac |
|---|---|---|---|---|
| [`AG-20261213-candidate-omp-all-mac.patch`](../patches/AG-20261213-candidate-omp-all-mac.patch) *(thay cho bản cloud khi áp lên Mac)* | `experiment/omp-codex-ag-combined-20261212` @ `b515b3dda414f4021758f242c5c0ddcb8f1c890c` (`0.10.2.231`) | `FrameOutput.m`, `OpenMediaPlayer.swift`, `Spectrum.swift`, `OMP_SelfOptimize_Auto.command`, `queue.py`, `test_allself_v2_and_mirror.py` (`6 files`, `1307+, 305-`, `2631` dòng) | `bb8d5f45def5844548119bc546a8d69ac7ec4372e5622a2aee6e5bdf98d16a5a` | **BUILD PASS** (`build.sh` arm64 Release `-O`, `codesign --verify --strict` rc=0) · **RUNTIME PARTIAL** (xem Mục 2 & 3) |
| [`AG-20261213-tools-allself-web-mac.patch`](../patches/AG-20261213-tools-allself-web-mac.patch) *(thay cho bản cloud khi chạy Python 3.9.6 gốc Mac)* | `tools/allself-web` @ `70fb99ace348e4637fe7c2c3471f75edc576a3b9` (`V5.30` -> `V5.31`) | `tools/allself/update.command` (`1 file`, `648+, 5-`, `679` dòng) | `1d321c9dbf161963c77d397344c70c01ef05ff0d36c0a737b9b92842ba20ea2e` | **BUILD PASS** (`V5.31` built bằng `/usr/bin/python3` 3.9.6, `main.swift` compiled `AllSelfWeb531-arm64` rc=0, `pack-fast.py` + `lc30` + `64/64 *_SELFTEST_OK`) · **Live Chrome/ChatGPT E2E `BLOCKED`** |
| [`AG-20261213-tools-telegram-webrtc-live.patch`](../patches/AG-20261213-tools-telegram-webrtc-live.patch) | `tools/allself-telegram-module` @ `65c18e4ebb2ba6c000e9be529d7b32be7b331cd1` (`1.0.36` -> `1.0.37`) | `tools/allself/module/manifest.json`, `tools/allself/module/telegram_bot.py` (`2 files`, `206+, 98-`, `514` dòng) | `dcd87700cb5b703c89524db11fe3847c797a2b6ba8242d8783c0197008419317` | **MAC SELFTEST PASS** (`27/27 *_SELFTEST_OK` gồm cả localhost HTTP frame server `548` và `549`) · **Live Bot/WebRTC mạng thật `BLOCKED`** |
| [`AG-20261213-tools-rtmp-standalone.patch`](../patches/AG-20261213-tools-rtmp-standalone.patch) | `tools/rtmp-standalone` @ `4edc9d4e26cf296acdadfedeef043e44dc841604` | `tools/rtmp-standalone/engine.py`, `tools/rtmp-standalone/main.swift` (`2 files`, `57+, 13-`, `162` dòng) | `ecd59300e2e9dc06347d493abc9d7205c134c2ba8e8d0433758eb2743ce2b3d4` | **BUILD PASS** (`open-rtmp-arm64` `swiftc -O` rc=0, `RTMP_OFFLINE_SELFTEST_OK`, `ffmpeg8-arm64` 60fps `h264_videotoolbox` & `libx264` GOP `0.5s` PASS) · **Live ingest server `BLOCKED`** |

> Cả 2 patch có chỉnh sửa trên Mac đều đã vượt `git apply -R --check` (round-trip sạch 100% trên `b515b3d` và `70fb99a`) và `git diff --check` (`0` lỗi).

---

## 2. Kết quả kiểm thử thực tế theo 7 phạm vi bắt buộc (Mac thật)

### Mục 1 (P0) — Ô chat rảnh gửi được, không kẹt queue, busy/retry/timeout/cancel/recovery & đường gửi chung
- **Trạng thái**: **PARTIAL** (`BUILD PASS` + `MAC SELFTEST PASS 64/64 & 27/27`, **Live Chrome/ChatGPT & Live Telegram Bot `BLOCKED`** vì không dùng tài khoản/nhắn tin thật trong phiên kiểm thử biệt lập).
- **Đã xác minh trên Mac**:
  - `AllSelfWeb V5.31` build từ `V4.56 -> V4.57 -> V5.31` bằng Apple Python 3.9.6 (`exit 0`), `main.swift` biên dịch sạch bằng Apple Swift 6.4.2 `-O` ra `/tmp/omp-ag-tools-out/AllSelfWeb531-arm64` (`exit 0`).
  - `lc30` regression (`{"limit":30}` giữ nguyên), `pack-fast.py`, `fast-install.command --selftest`: **`64/64 *_SELFTEST_OK`** gồm `ALLSELF_BUSY_PRESERVING_531_SELFTEST_OK`, `ALLSELF_549_WEBRTC_QUEUE_LIVE_SELFTEST_OK`, `INSTALLER_531_SELFTEST_OK`.
  - `all-self-v2/queue.py`: `OMP_ALL_SELF_V2_SELFTEST_OK`, `OMP_V2_CONTROLLER_LOCK_SELFTEST_OK` (`test_mirror_dom_and_plain_parser` cần `node` chưa cài trên Mac này; đã PASS trên Linux Node v22 ở `f3c1e31`).

### Mục 2 (P0) — RAM tăng bất thường, UI restart, treo ứng dụng, watchdog & Soak test thực tế trên Mac
- **Trạng thái**: **PASS (15 phút active stress soak trên OMP biệt lập)** / **PARTIAL** so với mốc lý tưởng 30 phút & đối chứng soak dài trên `.231` chưa vá.
- **Kết quả đo thực tế (`run_soak_test.py 900`, app `org.openprojects.mediaplayer.agtest`, binary SHA256 `860bdd95...`)**:
  - **Thời lượng thực đo**: **`903.1` giây (`15` phút `3` giây)**, hoàn thành **`30` vòng stress liên tục** (`video`, `video_native`, `video_pip_fixture_load` → `enter` → `next` → `previous` → `pinch_cycle` → `exit` → `finish`, `minimize` → `show` → `hide` → `show`), lấy **`58` mẫu telemetry** mỗi `15s`.
  - **App RSS**: Baseline **`121,792 KiB` (`118.9 MiB`)** → Peak **`151,984 KiB` (`148.4 MiB`)** → Cuối **`107,792 KiB` (`105.3 MiB`)** *(giảm dưới baseline, không có xu hướng rò RAM trong 15 phút)*.
  - **WindowServer**: PID **`672` liên tục 100%**, **`0` lần restart**; RSS `65,360 KiB` → Peak `70,720 KiB` → Cuối `66,112 KiB` (`+0.7 MiB`).
  - **Swap & Áp lực RAM hệ thống (`8 GiB`)**: Swap giữ nguyên **`554.75 MiB → 554.75 MiB` (`+0.00 MiB`)**, `memory_pressure` thấp nhất `37% free` (mức bình thường), **`0` treo / `0` thoát sớm**.
  - **Ghi chú trung thực**: Trong lượt soak 15 phút này, lệnh `music` trả `no_media` do bước `test_paused_restore` trước đó đã lưu thư mục `test-home-restore` (chỉ có video) vào `cfprefsd` của `agtest`; toàn bộ phần nhạc Spectrum 24 đã được đo riêng ở 3 cặp A/B (`RSS 134–151 MiB`, `0` crash). Soak 15 phút không chứng minh tuyệt đối không bao giờ rò RAM về dài hạn; để đóng hoàn toàn mốc 30 phút cần chạy thêm 1 vòng 30 phút có đủ nhạc+ảnh+video cùng đối chứng `.231` gốc.

### Mục 3 (P0) — Khôi phục hit-test / vùng ấn khớp vị trí nút mới (resize, fullscreen, scale/Retina)
- **Trạng thái**: **PASS (Mac Runtime + Live `AXUIElement` + AppKit Swift test)**.
- **Bằng chứng đo thực tế trên màn hình Retina `2.0x` (`1440x900`)**:
  1. **`OMP_LAYOUT_REPORT` (`840x540`)**: `header [0,0,840,56]`, `transport [0,436.65,840,103.35]`, `transportContent [7.8,444.45,824.4,87.75]`, `timeline [235.95,498.43,292.05,31.20]` → **6/6 kiểm tra hình học PASS** (không chồng, không tràn khung).
  2. **Live `AXUIElement` quét toàn bộ nút/slider đang hiển thị trên cửa sổ OMP thật (`run_live_ax_hittest.py`)**:
     - Cửa sổ nhỏ **`820x572`**: `19` nút/slider transport → **`0` chồng lấn**, **`0` tràn biên**.
     - Cửa sổ vừa **`1100x720`**: `17` nút/slider transport → **`0` chồng lấn**, **`0` tràn biên**.
     - Cửa sổ lớn **`1250x775`**: `17` nút/slider transport → **`0` chồng lấn**, **`0` tràn biên**.
     - **Fullscreen thật (`1440x900`)**: `12` nút/slider (`Previous`, `Play / Pause`, `Stop`, `Next`, `Repeat off`, `Mute`, `AXSlider`, `Cast / AirPlay`, `Sleep timer`, `Video sizing`, `Subtitles`, `Exit video fullscreen`) → **`0` chồng lấn**, **`0` tràn biên**.
  3. **Bấm tương tác thật qua `AXPress`**: Bấm nút `"Play"` chuyển `playing: false -> true` (`play_pressed: true`); bấm `"Fullscreen"` vào toàn màn hình thật `1440x900` (`fullscreen_pressed: true`).
  4. **Unit test AppKit Swift thật (`hittest_check`)**: `APPKIT_HITTEST_AND_LAYOUT_MATH_OK` (đã sửa lỗi `visibleRect == CGRect.infinite` của `OMPSpectrumFirstClickButton.hitTest(_:)` trên macOS 27.2).

### Mục 4 (P1) — Video mất lúc khởi tạo drawable, chuyển media, seek, fullscreen, PiP, Paused Restore & Codec Matrix
- **Trạng thái**: **PASS (các ca đã chạy trên Mac)** / **NOT_RUN** cho 4K/HDR thực và trackpad vật lý.
- **Ma trận codec thực đo (`--omp-field-trace`, mở qua `open -n -a` giống Finder double-click)**:

| Ca kiểm thử | Mở app (`open`) | Sống đủ 7.5s / Early exit `(0,0,0)` | `surface_es_reset` / `recovery` | Kết quả đầu ra thực tế (`OMP_FIELD_TRACE`) | Peak RSS |
|---|---|---|---|---|---|
| `h264_audio_native` | `rc=0` | Sống / **0 thoát sớm** | `0 / 0` | `native=1`, `nat_sub=1`, `841x506`, `nat_layer_contents=1`, `nat_scale=2.0`, `track=0`, `clock=5.656s` | `216.7 MiB` |
| `h264_audio_cpu` | `rc=0` | Sống / **0 thoát sớm** | `0 / 0` | `cpu=1`, **`frames=204`**, `stale=0`, `busy=0`, `clock=6.406s` | `218.7 MiB` |
| `portrait_h264_native` | `rc=0` | Sống / **0 thoát sớm** | `0 / 0` | `native=1`, `nat_sub=1`, `nat_layer_contents=1`, `nat_scale=2.0`, `clock=6.156s` | `209.3 MiB` |
| `hevc10_native` | `rc=0` | Sống / **0 thoát sớm** | `0 / 0` | `native=1`, `nat_sub=1`, `nat_layer_contents=1`, `nat_scale=2.0`, `clock=6.155s` | `172.2 MiB` |
| `hevc10_cpu` | `rc=0` | Sống / **0 thoát sớm** | `0 / 0` | `cpu=1`, **`frames=157`**, `stale=0`, `busy=0`, `clock=6.155s` | `172.7 MiB` |
| `mkv_hevc_native` | `rc=0` | Sống / **0 thoát sớm** | `0 / 0` | `native=1`, `nat_sub=1`, `nat_layer_contents=1`, `nat_scale=2.0`, `clock=6.286s` | `155.5 MiB` |
| `mov_h264_native` | `rc=0` | Sống / **0 thoát sớm** | `0 / 0` | `native=1`, `nat_sub=1`, `nat_layer_contents=1`, `nat_scale=2.0`, `clock=6.405s` | `160.5 MiB` |

- **PiP lặp nhiều vòng (`P1-13`)**: **3/3 vòng** ở benchmark suite + **30/30 vòng** trong soak test 15 phút (`enter`, `next`, `previous`, `pinch_cycle`, `exit` đều `ok`, `videoOutput_after_exit: true`).
- **Paused Automatic Restore (`P1-11`)**: **PASS** — Phiên 1 phát video tới `3.655s` rồi thoát bình thường (lưu mốc `4.587s`); Phiên 2 mở lại không truyền file với `reopenLastFile=YES, autoplayRestoredFile=NO` → khôi phục đúng `kind="video"`, `playing=false`, `elapsed=4.587s`; bấm `play` phát tiếp lên `7.086s` với `videoOutput=true`.
- **Hồi quy `.231` width-fit**: `photoWidthFitChecks` **2/2 PASS**, `videoWidthFitChecks` **2/2 PASS**.

### Mục 5 (P1) — WebRTC, RTMP độ trễ thấp 60fps (`/rtmp1 <phút>`), Live 1 & Cleanup
- **Trạng thái**: **PARTIAL** (`BUILD PASS` + `MAC FFMPEG 60FPS LOW-DELAY PASS` + `SELFTEST PASS`, **E2E mạng thật tới Telegram/RTMP ingest/iOS WebView `BLOCKED`**).
- **Đã xác minh trên Mac**:
  - `tools/rtmp-standalone/main.swift` biên dịch sạch `-O` arm64 (`open-rtmp-arm64`, `exit 0`); `engine.py --offline-selftest` → `RTMP_OFFLINE_SELFTEST_OK`.
  - Đo thực tế cờ encoder mới của patch bằng `ffmpeg8-arm64` trên máy Mac (`1280x720@60fps`, 4 giây, `-fflags nobuffer -flags low_delay -g 30 -force_key_frames expr:gte(t,n_forced*1)`):
    - **`h264_videotoolbox` (`-realtime 1 -allow_sw 1`)**: `rc=0`, mã hóa 4s trong `1.84s` (`>2.1x` thời gian thực), keyframe đều mỗi **`0.5s`** (`[0.0, 0.5, 1.0, 1.5, 2.0, 2.5, 3.0, 3.5]`, `max_gop_s=0.5s`).
    - **`libx264` fallback (`-preset ultrafast -tune zerolatency`)**: `rc=0`, mã hóa 4s trong `0.225s` (`>17x` thời gian thực), keyframe đều mỗi **`0.5s`**.

### Mục 6 (P1) — Hồi quy Telegram/typing, Mini App HTML/chat/live view, 60fps & tính năng cũ
- **Trạng thái**: **PASS (Mac selftest đầy đủ)** / **BLOCKED (Live Telegram client)**.
- **Kết quả chạy trên Mac**: `telegram_bot.py` `1.0.37` vượt **`27/27 *_SELFTEST_OK`** (gồm server HTTP localhost thật ở `ALLSELF_CONTROL_FRAME_HTTP_548_SELFTEST_OK` và `ALLSELF_549_WEBRTC_QUEUE_LIVE_SELFTEST_OK`); `AllSelfWeb V5.31` vượt **`64/64 *_SELFTEST_OK`**.

### Mục 7 — Benchmark Spectrum 24 A/B & Fresh 118/118 UI Benchmark trên Mac thật
- **Spectrum 24 A/B (3 cặp đối chứng, `style=24`, `60 Hz` Metal submission thật trên `org.openprojects.mediaplayer.agtest`)**:

| Cặp A/B | Candidate Visible CPU (`direct_hz`) | Control Legacy Visible CPU (`direct_hz`) | Candidate Resumed CPU | Control Resumed CPU | Paused / Hidden / Min Delta | Candidate Peak RSS |
|---|---|---|---|---|---|---|
| Pair 1 | **`8.23%`** (`59.85 Hz`) | `10.90%` (`59.56 Hz`) | `10.70%` | `10.91%` | **`0 / 0 / 0`** | `142 MiB` |
| Pair 2 | `10.49%` (`60.00 Hz`) | `10.22%` (`60.09 Hz`) | `10.35%` | `10.45%` | **`0 / 0 / 0`** | `151 MiB` |
| Pair 3 | `10.34%` (`59.97 Hz`) | `10.66%` (`60.15 Hz`) | **`9.82%`** | `10.47%` | **`0 / 0 / 0`** | `149 MiB` |
| **Trung bình** | **`9.68%`** *(đạt `<=10%`, `-0.91%` vs Control)* | `10.59%` | **`10.29%`** *(`-0.32%` vs Control)* | `10.61%` | **`0 / 0 / 0`** *(Paused `0.53–0.63%`, Hidden `0.90–0.94%`)* | **`147.6 MiB`** *(vs `150.5 MiB`)* |

- **Fresh `118/118` UI Benchmark (`ui-retest-all`, không dùng cache lịch sử, `fullValid: true`, `164.56s`)**:
  - **Tổng kết**: **`118/118` `stateMatched=True`**, **`45/118 PASS`**, **`73/118 PENDING`**.
  - **Cải thiện xác nhận PASS từ bản vá**:
    - `video_swipe_next`: `112.859ms` → **`PASS` (`handler=0.10ms`, `p95=10.45ms`, `max=31.99ms`, `gap33=0.00%`)**
    - `video_mute`: `34.669ms` → **`PASS` (`handler=0.31ms`, `p95=9.58ms`, `max=32.36ms`, `gap33=0.00%`)**
    - `video_next_button` / `video_previous_button`: **`PASS` (`max=32.45ms` / `26.02ms`)**
    - `video_pinch_zoom`: handler `8.592ms` → **`0.37ms`** *(nhanh hơn 23 lần; còn `PENDING` sát ngưỡng do 1 nhịp `max=33.44ms`, `gap33=1.52%`)*
    - `video_pan` (`10.17ms`), `video_rotate` (`11.68ms`), `video_seek` (`18.42ms`), `video_seek_resume_native` (`21.73ms`), `photos_pinch_zoom` (`26.91ms`), `photos_swipe_next/prev` (`34.81/30.33ms`): tất cả **PASS**.
  - **Các nhóm còn `PENDING` (trung thực để làm vòng tối ưu tiếp theo)**:
    - Fullscreen enter/exit (music/photos/video/IPTV): `handler=31–124ms`, `max=63–144ms` — nguyên nhân đã đo tách pha trong `fullscreenNativePhasesMs`: AppKit `window.styleMask` (`28–37ms`) + `window.setFrame` (`26–28ms`) đồng bộ trên cùng `NSWindow`.
    - Scroll list/grid (`music`/`video`/`photos`): `p95=17.2–34.0ms`, `max=17.9–54.0ms`.
    - Tab switches (`tab_*`), `sidebar_toggle` (`max=76.1ms`), `search`/`search_clear` (`112.4/73.8ms`), `settings_*` (`39.5–154.6ms`), `music_open` (`125.3ms`), `music_spectrum_toggle` (`66.7ms`, đo trước khi sửa bug init `style=24`).

---

## 3. Nhật ký bằng chứng lệnh & mã thoát trên máy Mac

```text
1. Build OMP arm64 Release (sau sửa 6 lỗi Swift/Runtime/AppKit):
   cd candidate/open-media-player && OMP_RUST_SEARCH_BUILD=0 OMP_SWIFT_BUILD_JOBS=2 OMP_SKIP_DMG=1 bash ./build.sh
   -> exit 0 (initial 176s, incremental 118s -> final 8s)
   -> codesign --verify --strict PASS (exit 0)
   -> Binary SHA256 (dist): 4ceb85bde235767f8108302d7b0b38242a2e6878482cbed265f146d44d1e8d65
   -> Binary SHA256 (isolated agtest): 860bdd95d1be0f7d2c0a47de4dcdaee4f0e97ff21749c39e06a7ecda5533b77e

2. Static & Unit suites trên Mac:
   python3 open-media-player/localization/check.py -> en: 701/701, vi: 701/701 (exit 0)
   bash -n open-media-player/benchmarks/OMP_SelfOptimize_Auto.command -> exit 0
   python3 open-media-player/benchmarks/test_pip_frame_trace.py -> 8/8 trace regression checks passed (exit 0)
   git apply -R --check AG-20261213-candidate-omp-all.patch & AG-20261213-tools-allself-web.patch -> REVERSE_APPLY_ROUNDTRIP_OK (exit 0)

3. Tools build & selftest trên Mac:
   xcrun swiftc -target arm64-apple-macos13.0 -swift-version 5 -O tools/rtmp-standalone/main.swift -o open-rtmp-arm64 -> exit 0
   python3 tools/rtmp-standalone/engine.py --offline-selftest -> RTMP_OFFLINE_SELFTEST_OK (exit 0)
   python3 tools/allself/module/telegram_bot.py selftest -> 27/27 *_SELFTEST_OK (exit 0)
   bash tools/allself/update.command V4.57 --build-only -> V5.31 built + 64/64 *_SELFTEST_OK + pack-fast.py + lc30 PASS (exit 0)
   xcrun swiftc -target arm64-apple-macos13.0 -swift-version 5 -O V5.31/main.swift -o AllSelfWeb531-arm64 -> exit 0

4. Live Mac GUI Runtime suites (trên bản biệt lập org.openprojects.mediaplayer.agtest):
   run_omp_mac_suite.py verify && layout -> codesign_rc=0, 6/6 geometry_checks PASS, relaunch_alive=true, WindowServer PID 672 continuous (exit 0)
   run_live_ax_hittest.py -> 0 overlaps & 0 out-of-bounds ở 820x572, 1100x720, 1250x775, 1440x900 fullscreen; AXPress Play/Fullscreen PASS (exit 0)
   run_omp_deep_tests.py all -> 3 pairs Spectrum 24 A/B (vis 9.68% vs 10.59%, deltas 0/0/0) + 7/7 codec matrix 0 early exits (exit 0)
   run_hittest_restore_tools.py -> P1-11 paused_restore PASS, APPKIT_HITTEST_AND_LAYOUT_MATH_OK, ffmpeg8-arm64 60fps GOP 0.5s PASS (exit 0)
   run_soak_test.py 900 -> 903.1s, 30 cycles, RSS 118.9->148.4->105.3 MiB, WS PID 672 65.4->70.7->66.1 MiB, swap +0.0 MiB, 0 hangs (exit 0)
```

---

## 4. Lỗi còn lại & Điều kiện cần để đóng `DONE`

1. **Áp dụng 4 bản vá đã kiểm chứng trên Mac vào đúng nhánh đích** (theo `PROTOCOL.md`, AG chỉ đẩy qua mailbox `collaboration/claude-audit`, không tự push nhánh mã nguồn):
   - Áp `AG-20261213-candidate-omp-all-mac.patch` (`bb8d5f45...`) lên `experiment/omp-codex-ag-combined-20261212` (`b515b3d`), sau khi chốt có thể tăng `version.sh` lên `0.10.2.232`.
   - Áp `AG-20261213-tools-allself-web-mac.patch` (`1d321c9d...`) lên `tools/allself-web` (`70fb99a`) — gồm bản sửa Python 3.9.6 cho macOS gốc.
   - Áp `AG-20261213-tools-telegram-webrtc-live.patch` (`dcd87700...`) lên `tools/allself-telegram-module` (`65c18e4`).
   - Áp `AG-20261213-tools-rtmp-standalone.patch` (`ecd59300...`) lên `tools/rtmp-standalone` (`4edc9d4`).
2. **Hạng mục còn mở để đóng hoàn toàn `DONE`**:
   - Chạy vòng tối ưu tiếp theo cho `73/118` dòng `PENDING` ở UI benchmark (đặc biệt tách trình bày fullscreen không mutate `window.styleMask` trực tiếp, tối ưu P95 cuộn list/grid và `tab_*`/`settings_*`), đồng thời chạy lại `118/118` sau bản sửa `style=24` init.
   - Chạy E2E trực tiếp với Telegram Bot thật + Chrome/ChatGPT + iOS/Safari WebView (khi có phiên test có chủ sở hữu cho phép gửi tin thử) để đo độ trễ end-to-end thực tế cho `/st`, `/rtmp1` và `/live1`.
   - Chạy thêm soak đối chứng đủ 30 phút gồm cả nhạc Spectrum 24 + ảnh + video so với `.231` gốc và bổ sung mẫu 4K/HDR.
3. **Cờ rollback App qua `UserDefaults`** (giữ nguyên 100%):
   - `media.fullscreen.legacyAnimatedFrame`, `media.transport.legacySliderLayout`, `media.transport.legacyMusicSlider`, `media.transport.legacyVideoSlider`, `media.transport.legacyClockLabels`, `media.metadata.legacyPausedResumeSweep`, `media.scroll.legacyHiddenIndicatorProbe`, `media.spectrum.legacyDoubleAnalysis`, `media.spectrum.legacySyncShaderInit`.
