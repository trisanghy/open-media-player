# AG — Báo cáo kiểm toán & bộ vá một lượt toàn bộ lỗi OMP / All Self (`2026-12-13`)

- **Nhiệm vụ đối ứng**: [`CHATGPT-TASK-AG-20261213-ALL-DEFECTS-ONE-PASS.md`](../tasks/CHATGPT-TASK-AG-20261213-ALL-DEFECTS-ONE-PASS.md) (đã đọc lại HEAD `bdccfbfa5a2c06a50c3fb87dabc2404ebab02119` gồm hai phụ lục `72320f7` & `bdccfbf`).
- **Môi trường thực thi của AG (trung thực tuyệt đối)**: `Linux devbox 6.18.65 x86_64` (`Ubuntu 24.04`, `Python 3.12.16`, `Bash`), **không có `swiftc`/`Xcode` (`NO_SWIFTC`), không có macOS GUI (`NO_MACOS_GUI`), không có `~/.ssh` hay kết nối tới máy Mac thực tế của chủ sở hữu (`NO_MACOS_ACCESS`)**.
- **Trạng thái tổng thể**: **PARTIAL · `BLOCKED` ở cổng build/runtime macOS** (`OFFLINE_PATCHES_AND_SELFTESTS_PASS`): toàn bộ 4 bản vá subsystem đã tạo sạch, re-anchor sát nhánh mới nhất, kiểm thử offline vượt 100% (`exit 0`); **mọi hạng mục yêu cầu máy Mac thực tế / Xcode arm64 / UI hit-test trực quan / soak 30 phút / đo latency RTC-RTMP-Live1 trên mạng thật đều ghi `BLOCKED (NO_MACOS_ACCESS / NO_SWIFTC / PROTOCOL_BRANCH_ISOLATION)`** theo đúng nguyên tắc không đánh đồng Linux/static check với runtime Mac.
- **Phạm vi nhánh**: Chỉ ghi lên nhánh mailbox `collaboration/claude-audit` (từ `bdccfbfa5a2c06a50c3fb87dabc2404ebab02119`). Tuân thủ [`PROTOCOL.md`](../PROTOCOL.md) & mục Thực thi (`"không lách quyền"`): không đẩy commit lên `main`, `experiment/open-media-player-lab`, `experiment/open-media-player-self-optimize`, hay các nhánh `experiment/*` / `tools/*` vốn khóa CI theo `github.ref`.

---

## 0. Tổng hợp 4 bản vá theo đúng Base SHA & Subsystem

> **Cập nhật nhánh candidate mới nhất**: Trong khi kiểm tra remote, phát hiện `origin/experiment/omp-codex-ag-combined-20261212` đã tiến từ `04f6fd5` (`.230`) lên **`b515b3dda414f4021758f242c5c0ddcb8f1c890c`** (`0.10.2.231` — `fit fullscreen video width on second upward swipe like photos`). AG đã re-anchor và kiểm chứng lại `AG-20261213-candidate-omp-all.patch` trực tiếp trên **`b515b3d` (`.231`)** (`0` xung đột, bảo toàn trọn vẹn sửa đổi `.231` về video width-fit).

| Subsystem Patch | Nhánh / Base SHA | Mục tiêu phiên bản | File bị sửa (`git apply --stat`) | SHA256 | Trạng thái kiểm thử (Linux vs Mac) |
|---|---|---|---|---|---|
| [`AG-20261213-candidate-omp-all.patch`](../patches/AG-20261213-candidate-omp-all.patch) | `experiment/omp-codex-ag-combined-20261212` @ `b515b3dda414f4021758f242c5c0ddcb8f1c890c` (`.231`, cũng apply sạch trên `.230`) | `.231` + sửa App, Hit-test Mục 3, Drawable Mục 4, V13.333 (`814ec27`) & `all-self-v2` | `FrameOutput.m`, `OpenMediaPlayer.swift`, `Spectrum.swift`, `OMP_SelfOptimize_Auto.command`, `queue.py`, `test_allself_v2_and_mirror.py` (`6 files`, `1305+, 304-`, `2624` dòng) | `33140fd199cb59620286627e070711778d300a13e0ae9f6e1a06a55b97e31d88` | **Linux PASS** (`git apply --check`, `diff --check`, `localization/check.py` `701/701`, `bash -n`, `py_compile`, `test_allself_v2_and_mirror.py`, `DELIMITERS_OK`) / **Mac `BLOCKED`** (`NO_SWIFTC`, `NO_MACOS_ACCESS`) |
| [`AG-20261213-tools-allself-web.patch`](../patches/AG-20261213-tools-allself-web.patch) | `tools/allself-web` / `v2` @ `70fb99ace348e4637fe7c2c3471f75edc576a3b9` | `V5.30` -> **`V5.31`** (kèm `telegram_bot.py` `1.0.37`) | `tools/allself/update.command` (`1 file`, `647+, 4-`, `675` dòng) | `2d7b8131384cddea0bae3dae43578d2b78ca12931ddf4ddb058504efc3bf6903` | **Linux PASS** (`--build-only` `V4.57`->`V5.31`, `ALLSELF_BUSY_PRESERVING_531_SELFTEST_OK`, `INSTALLER_531_SELFTEST_OK`, `64/64` `*_SELFTEST_OK`) / **Mac `BLOCKED`** (`NO_SWIFTC` cho `main.swift`, `NO_MACOS_ACCESS` cho Chrome live) |
| [`AG-20261213-tools-telegram-webrtc-live.patch`](../patches/AG-20261213-tools-telegram-webrtc-live.patch) | `tools/allself-telegram-module` @ `65c18e4ebb2ba6c000e9be529d7b32be7b331cd1` | `1.0.36` -> **`1.0.37`** | `tools/allself/module/manifest.json`, `tools/allself/module/telegram_bot.py` (`2 files`, `206+, 98-`, `514` dòng) | `dcd87700cb5b703c89524db11fe3847c797a2b6ba8242d8783c0197008419317` | **Linux PASS** (`MANIFEST_SHA256_OK 1.0.37 f067f5f8...`, `py_compile`, `27/27` `*_SELFTEST_OK` gồm `ALLSELF_549_WEBRTC_QUEUE_LIVE_SELFTEST_OK`) / **Mac `BLOCKED`** (E2E WebRTC/Live1 mạng thật) |
| [`AG-20261213-tools-rtmp-standalone.patch`](../patches/AG-20261213-tools-rtmp-standalone.patch) | `tools/rtmp-standalone` @ `4edc9d4e26cf296acdadfedeef043e44dc841604` | Standalone RTMP (`60 FPS`, `/rtmp1 <phút>`, low-delay, `libx264` fallback) | `tools/rtmp-standalone/engine.py`, `tools/rtmp-standalone/main.swift` (`2 files`, `57+, 13-`, `162` dòng) | `ecd59300e2e9dc06347d493abc9d7205c134c2ba8e8d0433758eb2743ce2b3d4` | **Linux PASS** (`py_compile`, `RTMP_OFFLINE_SELFTEST_OK`, `DELIMITERS_OK` `main.swift`) / **Mac `BLOCKED`** (`NO_SWIFTC`, `NO_MACOS_ACCESS`) |

---

## 1. Kết quả kiểm toán & sửa lỗi theo 7 phạm vi bắt buộc

### Mục 1 (P0) — Ô chat gửi được khi rảnh, không kẹt queue, busy/retry/timeout/cancel/recovery & đường gửi chung
- **Trạng thái**: **PARTIAL** (`OFFLINE_SELFTEST_PASS`, **chưa chạy UI thật Chrome/ChatGPT/Telegram live trên Mac**).
- **Nguyên nhân gốc đã xác minh (`VERIFIED_CODE`)**:
  1. **AllSelfWeb (`tools/allself/update.command` sinh `main.swift` `V5.30`)**:
     - `sendManual` (`main.swift:490-508`) gán `pendingDraft458 = (text, files)` **trước** guard `runBrowser`, nên khi `runBrowser` trả `rc = 1` (`"Đang bận"`), nháp ảo `pendingDraft458` không được hoàn tác khiến mọi lần bấm Gửi cùng nội dung sau đó rơi nhầm vào `checkManual()` thay vì gửi mới.
     - `refreshControls()` giữ mâu thuẫn trạng thái `sendChatButton.isEnabled = draftFree` dù `manualBusy` hoặc `watchdogRestart509` đang hoạt động, và để `timeout` trên `manual-send` lên tới `600s` (ternary dư thừa ở dòng `517`), làm người dùng/hàng đợi kẹt lâu khi trang bị đơ.
     - Đường tiếp nhận Telegram ingress trong `main.swift:1097` không chặn lúc `watchdogRestart509` hoặc `asoUpdatePending512`.
  2. **AllSelfWeb (`web.py` `V5.30`)**:
     - Khi ChatGPT đang sinh câu trả lời (`button[data-testid="stop-button"]` / `"Stop generating"` / `"Dừng tạo"` / `"Dừng phản hồi"` đang hiện), `web.py:730` gộp chung thành `'NOT_EMPTY'`. Vòng khôi phục `manual_action` (`web.py:1929-1968`) sau khi hết timeout rơi xuống `prepare_new_manual(...)`, tự động mở chat mới làm mất ngữ cảnh hội thoại đang tạo phản hồi.
  3. **All-Self V2 Queue & DOM Mirror (`OMP_SelfOptimize_Auto.command` + `all-self-v2/queue.py`)**:
     - Thiếu `lease_until` / `recover_stale_sending()` để thu hồi tác vụ `SENDING` chết giữa chừng và thiếu cạnh `WAIT_OFFLINE -> VERIFY_DELIVERY`.
     - `omp_ack2_probe` gặp các lỗi bóc tách DOM (`innerText` dính `<pre>/<code>`, bỏ sót `[role="main"]` và `conversation-turn-*` dùng heading `"You said:"`/`"ChatGPT said:"`, regex `chromeLine` dùng `\b` sau chữ tiếng Việt `'Đã suy nghĩ\b'` không khớp chuỗi `'Đã suy nghĩ trong 6 giây'`).
  4. **Telegram Mini App (`CONTROL_PAGE539` & `control_worker539` trong `telegram_bot.py` `1.0.36`)**:
     - Dùng chung biến `let busy=false` cho cả `#chatForm` và toàn bộ nút điều khiển tab khác; backend ghi một file duy nhất `command.json` và trả HTTP `409` nếu lệnh trước chưa kịp pop; `fetch('./...')` không có `AbortController` timeout.
- **Thay đổi trong patch**:
  - `AG-20261213-tools-allself-web.patch` (`V5.31`): lưu `priorPending = pendingDraft458` và rollback khi `rc == 1 && last == "Đang bận"`; khóa `draftFree = chatTransportAvailable526 && !watchdogRestart509 && !manualBusy`; rút timeout `manual-send`/`manual-rotate`/`manual-new`/`chat-reset-470`/`report-draft-475` xuống `110s` (`manual-send-files` `210s`, `bulk-*` `480s`); thêm trạng thái `'BUSY_GENERATING'` + `ManualBusyError531` giữ nguyên hội thoại hiện tại (test mới `ALLSELF_BUSY_PRESERVING_531_SELFTEST_OK`).
  - `AG-20261213-candidate-omp-all.patch`: tích hợp `lease_until`, `recover_stale_sending()`, `WAIT_OFFLINE -> VERIFY_DELIVERY` trong `queue.py` và bộ parser/normalize mới của `omp_ack2_probe` trong `OMP_SelfOptimize_Auto.command`.
  - `AG-20261213-tools-telegram-webrtc-live.patch` & `V5.31`: tách `chatBusy` / `ctrlBusy`, thêm `AbortController` `15s` + HTTP `429`, đổi queue backend sang thư mục `commands539/` (tối đa `32` lệnh xếp hàng, xử lý theo thứ tự FIFO trong `control_tick539`, tăng TTL từ `30s` -> `45s`, vẫn đọc `command.json` cũ).
- **Còn lại / Cần test trên Mac**: Chạy Chrome/ChatGPT thật kiểm tra gửi liên tiếp khi bận/rảnh, rút mạng offline rồi online lại (`WAIT_OFFLINE -> VERIFY_DELIVERY`) và gửi đồng thời từ Telegram `/send` + Mini App `#chatForm`.
- **Rollback**: Revert `AG-20261213-tools-allself-web.patch` (quay lại `V5.30`) hoặc revert riêng hunks `queue.py`/`omp_ack2_probe`.

---

### Mục 2 (P0) — RAM tăng bất thường, UI restart, treo ứng dụng, watchdog loop & force-quit an toàn
- **Trạng thái**: **PARTIAL** (`STATIC_PASS` + selftest offline, **peak RSS / soak / WindowServer Mac chưa đo `NOT_RUN`**).
- **Nguyên nhân gốc & kiểm toán vòng đời (`VERIFIED_CODE`)**:
  1. **OMP App (`OpenMediaPlayer.swift`, `FrameOutput.m`, `Spectrum.swift`)**:
     - Đã giữ đầy đủ 4 nhóm giải pháp từ bộ `ALL-OPEN-BLOCKERS` trên base `.230`: giới hạn thích nghi RAM cho `OMPCoverLookup` & `OMPMediaThumbnail`, xóa `photoDecodeCache`/`photoNativeCache` khi rời `.photos`/chuyển sang `.video`, sửa `OMPFrameView.detachPlayer:` (trước đây thoát sớm khi `!self.attached` làm rò giữ `latestFrame` + `videoLayer.contents`), giải phóng `AVAudioFile`/`AVAudioPCMBuffer` ở `OMPSpectrumReader.releaseDecodeBuffers()`, giới hạn `OMPFileFacts.directoryPaths` ở `8192`, pool thích nghi `8/12` + trim cho `OMPRecycledGrid.Surface`, và lắp `DispatchSource.makeMemoryPressureSource` + `purgeInactiveImageCaches(aggressive:)`.
  2. **AllSelfWeb (`main.swift` `V5.30`)**:
     - `tickWatchdog509` (`main.swift:864-914`) tự động restart vòng tối ưu mãi mãi mỗi 15 phút khi hộp chat đứng im (không giới hạn số lần liên tiếp, không backoff).
     - `stop()` và `finishQuit()` (`main.swift:862, 921, 1203-1210`) chỉ gửi `SIGTERM` (`p.terminate()`) rồi tự reply `true` sau deadline mà **không leo thang `SIGKILL`**, để lại tiến trình con Chrome-automation/mirror mồ côi giữ khóa lock Chrome profile và chưa kill `telegramProcess`.
  3. **Telegram Bot (`telegram_bot.py`)**:
     - Khi nhận `SIGTERM` hoặc thoát `Bot.run()`, chưa có `finally` thu hồi `control_proc539`, `stream_proc`, `rtmp_proc497`.
  4. **Benchmark Runner (`OMP_SelfOptimize_Auto.command`)**:
     - `stop_owned_benchmark` được giữ cải tiến từ `runner-allself.patch`: chỉ dùng AppleScript `quit` khi `pgrep` không thấy sibling `'Open Media Player'` khác, gửi `kill -TERM` trước (`<= 3s`) rồi mới đối chiếu kernel birth/identity trước `kill -KILL`; giữ nguyên phần gỡ bỏ static 8 GiB startup hold (`64becc3` V13.332).
- **Thay đổi trong patch**:
  - `AG-20261213-tools-allself-web.patch`: giới hạn `watchdogConsecutiveRestarts531 >= 3` với backoff lũy tiến `30s..300s` (reset về `0` khi hoàn tất phản hồi); bổ sung `forceKillProcess531` (`kill(-pid, SIGKILL); kill(pid, SIGKILL)`) + `forceKillHungChildren531()`, kích hoạt khi bấm nút dừng lần 2 (`"Bắt buộc dừng"`), khi treo quá `6s` sau `stop()`, hoặc quá deadline lúc Quit (kèm `telegramProcess`).
  - `AG-20261213-tools-telegram-webrtc-live.patch` (và `V5.31`): cài handler `SIGTERM` + `cleanup_children549()` trong `finally` của `Bot.run()`.
- **Còn lại / Cần test trên Mac**: Soak 15–20 phút trên máy Mac mục tiêu ghi `RSS`, `footprint`, `WindowServer MEM/PID`, kiểm tra force-quit không để sót process giữ lock Chrome hay giết nhầm phiên UI khác.
- **Rollback**: Cờ `UserDefaults` cho từng tối ưu App (xem Mục 4 bên dưới) và `V5.30` / `1.0.36` cho phần tools.

---

### Mục 3 (P0) — Khôi phục cơ chế hit-test / vùng ấn khớp chính xác vị trí nút mới (resize, fullscreen, scale/Retina)
- **Trạng thái**: **PARTIAL** (`STATIC_PASS` + `DELIMITERS_OK`, **ảnh chụp & test hit-test thực tế trên Mac `NOT_RUN`**).
- **Nguyên nhân gốc đã xác minh (`VERIFIED_CODE`)**:
  1. `open-media-player/OpenMediaPlayer.swift` — **`adaptivePlaybackControls`**: trên candidate `.230`, toàn bộ `playbackControls` bị bọc `.scaleEffect(scale)` (`16379-16386`). Trong AppKit/SwiftUI trên macOS Retina, `.scaleEffect` biến đổi hình ảnh hiển thị nhưng làm lệch/mất đồng bộ vùng nhận chuột của `NSViewRepresentable` (`OMPNativeMusicClockSlider`, `OMPWindowedVolumeControl`), `Slider` SwiftUI và vị trí neo `.popover`.
  2. `open-media-player/OpenMediaPlayer.swift` — **`playbackControls`**: cả 2 hàng nút điều khiển phía trên từng dùng `.frame(height: 48).offset(y: navigationDrop)` (`<= 10pt`). `.offset(y:)` chỉ dịch chuyển hình & hitbox của các nút xuống đè sát/chồng vào hàng dưới (`OMPWindowedTransportTimeline` / `OMPWindowedVolumeControl` cao `32pt`), đồng thời để trống dải trên cùng lọt click vào `reopenNowPlayingFromTransport`. Nút Play hình tròn dùng `.contentShape(Rectangle())` thay vì `.contentShape(Circle())`; nút nhạc nền ảnh nhồi label `34pt` vào `.frame(height: 20)` mà không khóa đúng tỷ lệ; `OMPWindowedVolumeControl` cần kẹp scale vào `bottomRowHeight`.
  3. `open-media-player/Spectrum.swift` — **`OMPSpectrumFirstClickButton`**: không override `hitTest(_:)`, nên khi đặt trong danh sách/scroll view bị cắt bớt hoặc che cạnh có thể nhận hit ra ngoài phần hiển thị thực tế.
  4. `open-media-player/benchmarks/OMP_SelfOptimize_Auto.command` — **Bộ kiểm tra `nativePoint` & `picker-point`**:
     - `nativePoint` trước đây từ chối khi `dx > 4` (vốn xảy ra khi màn hình phóng/thu zoom) và bỏ qua `window.visualViewport.scale`/`offset`, lại áp dụng trực tiếp tọa độ hiệu chỉnh `(0.30, 0.909, 0.943)` cho cả nút con bên trong.
     - `picker-point` gọi `nativePoint(found[0])` cho nút `+` (attach file), đẩy tọa độ bấm về phía `0.909 * outerWidth` (tọa độ nút Gửi bên phải!).
- **Thay đổi trong `AG-20261213-candidate-omp-all.patch`**:
  - Gỡ `.scaleEffect(scale)` khỏi `adaptivePlaybackControls`, truyền kích thước thật qua `.environment(\.ompTransportButtonScale, s)`.
  - Bỏ `.offset(y: navigationDrop)` trên cả 2 hàng nút trong `playbackControls`; thay bằng khoảng cách layout thực (`topShift`, `betweenGap >= 2*s`), nút Play dùng `.contentShape(Circle())`, giữ `clickableTransportArtwork` đúng `(size, size)` và nút nhạc nền ảnh đúng `(24*s, 20*s)`, `OMPWindowedVolumeControl` truyền `min(s, bottomRowHeight/34)`.
  - `OMPSpectrumFirstClickButton` override `hitTest(_ point: NSPoint) -> NSView?` kiểm tra `!isHidden`, `alphaValue > 0.01`, `bounds.contains(local)`.
  - `nativePoint(target, allowCalibrated=true)` hỗ trợ `visualViewport`, chỉ bật shortcut `(0.30, 0.909, 0.943)` tại zoom 1x khi `target === e || target === button`; `picker-point` truyền `allowCalibrated=false`.
- **Còn lại / Cần test trên Mac**: Phải chạy UI `118/118` + kiểm tra trực quan từng nút transport, Play/Pause, Next/Prev, Repeat/Shuffle, Volume, Timeline slider, `+`, Spectrum tiles ở các mức resize nhỏ/vừa/lớn, Fullscreen và màn Retina `1x`/`2x`.

---

### Mục 4 (P1) — Mất video lúc khởi tạo drawable, chuyển media, seek, fullscreen và thư viện media
- **Trạng thái**: **PARTIAL** (`STATIC_PASS`, **macOS video runtime & codec matrix `NOT_RUN`**).
- **Bảo toàn & nguyên nhân gốc (`VERIFIED_CODE`)**:
  - Giữ nguyên sửa đổi `.230` của Codex+AG (`connectedVideoPlayer === player`, giữ video ES khi không audio).
  - Trong `open-media-player/OpenMediaPlayer.swift` — **`reconnectVideoSurface`** (`5062-5092`): phát hiện khi `moved == true` ngay trong **cùng một `NSWindow`** (chuyển view thư viện ↔ player, toggle fullscreen không đổi window, relayout thanh điều khiển), code cũ vẫn thực hiện vô điều kiện `player.drawable = nil; player.drawable = host.native` rồi chạy lại `engine.currentVideoTrackIndex = -1` trong async dispatch sau đó, dễ gây nháy/mất hình khi seek hoặc chuyển cảnh nhanh. Ngoài ra deadline video cũ kiểm tra `self.player.isPlaying` thay vì `engine.isPlaying`.
- **Thay đổi trong `AG-20261213-candidate-omp-all.patch`**:
  - Chỉ detach `player.drawable = nil` và chỉ đặt lại `currentVideoTrackIndex = -1` khi `windowChanged || !surfaceMatched || !player.hasVideoOut`; giữ nguyên `host.invalidateSizing()`, đồng bộ `if engine.isPlaying { self.videoOutputDeadline = ... }`, đồng thời giữ sửa đổi `FrameOutput.m:detachPlayer:` xóa `latestFrame`/`videoLayer.contents` khi detach để tránh kẹt khung hình cũ.
- **Còn lại / Cần test trên Mac**: Thử chuyển liên tiếp giữa thư viện ↔ player, seek liên tục, vào/ra fullscreen, PiP return trên H.264/HEVC/10-bit/HDR/MKV/MOV (theo ma trận `P1-15`).

---

### Mục 5 (P1) — RTC không chạy, RTMP trễ ~10s, Live 1 chậm 3–4s, `/live` & `/live1`, `/rtmp1 <phút>`, cleanup/reconnect
- **Trạng thái**: **PARTIAL** (`OFFLINE_SELFTEST_PASS`, **đo latency mạng & stream avfoundation/VideoToolbox trên Mac `NOT_RUN`**).
- **Nguyên nhân gốc đã xác minh (`VERIFIED_CODE`)**:
  1. **WebRTC không chạy (`telegram_bot.py`)**:
     - `ffmpeg_args486` ép `-c:v h264_videotoolbox -allow_sw 0` cứng (dễ lỗi khi VideoToolbox từ chối session), đẩy `stderr=subprocess.DEVNULL` mất dấu nguyên nhân lỗi, thiếu `-fflags nobuffer -flags low_delay`.
     - `stream_open_player498` đặt `probesize=32768`, không đủ phân tích SPS/PPS MPEG-TS từ AVFoundation -> timeout `MediaPlayer timeout` hoặc `!player.video`.
     - `setCodecPreferences` lọc mỗi `video/h264` bỏ rơi `video/rtx`; `RTCConfiguration` chỉ có 1 STUN server; Mini App đợi tới `90×1.5s = 135s` mới báo fallback và đợi ICE hoàn tất tới `15s` mới chịu gửi SDP offer.
  2. **RTMP trễ lâu (`tools/rtmp-standalone/engine.py` & `telegram_bot.py`)**:
     - Thiếu `-fflags nobuffer -flags low_delay -avioflags direct -bufsize ...` và `-thread_queue_size 128` (`engine.py`); GOP đặt tận `fps*2` (`force_key_frames expr:gte(t,n_forced*2)`, tới `120` frame ở 60 FPS -> người xem phải chờ 2s+ mới bắt được keyframe); trạng thái `publishing` bị trì hoãn tới `count >= fps*3 && now-start >= 3`.
     - Thiếu parser `/rtmp1 <phút>` (`r'/rtmp ?(...)'` chỉ khớp `/rtmp 5` chứ không khớp `/rtmp1 5`) và nút `1 phút` / `60 FPS` trong standalone Swift UI.
  3. **Live 1 chậm 3–4s & dọn luồng cũ (`telegram_bot.py`)**:
     - Ở mỗi khung hình `live1` (mỗi 1s), `live_control498` đều gọi `with self.action538('upload_photo'):` phát thêm 1 HTTP POST `sendChatAction` tới Telegram trước khi `editMessageMedia`, kèm `timeout=15s` và ghi thêm 1 lệnh `editMessageCaption` khi vừa dừng để sang phiên mới (`live_restart531`); `Bot.run` giữ `getUpdates timeout=3, sleep(.7)` nên phản ứng chậm khi đổi `/live` ↔ `/live1`.
     - `stop()` của `engine.py`, `stream_stop486`, `rtmp_stop497` chỉ gọi `terminate()` chờ 5–12s mà không `kill()` leo thang nên tiến trình `ffmpeg` kẹt làm `/live` hoặc `/rtmp` sau báo bận.
- **Thay đổi trong `AG-20261213-tools-telegram-webrtc-live.patch`, `tools-rtmp-standalone.patch` & `V5.31`**:
  - **WebRTC**: thử `['h264_videotoolbox', 'libx264']` (`-allow_sw 1`), ghi `stderr_tail` vào `stream_diagnostic498`, nâng `probesize=262144` / `analyzeduration=1500000` + `nobuffer`, giữ `video/h264 + video/rtx`, cấu hình `stun.l.google.com` + `stun1.l.google.com` (+ `ALLSELF_ICE_SERVERS`), thêm `/stfps60`, Mini App chờ tối đa `22×1.2s` (~26s) & settle ICE `4.5s` trước khi chuyển sang HTTPS Live View.
  - **RTMP**: đặt GOP tối đa 1 giây (`-g min(fps, 30)`, `force_key_frames expr:gte(t,n_forced*1)`), `-fflags nobuffer -flags low_delay -avioflags direct -bufsize QUALITY486[height]`, preflight/fallback `libx264`, announce ở `count >= max(10, fps) && >= 1.2s`, hỗ trợ `/rtmp1 <phút>` & UI `1 phút` / `5 phút` / `60 FPS`, timeout `SIGKILL` sau `3s`.
  - **Live 1 & Cleanup**: chỉ gọi `ChatAction538('upload_photo')` ở frame đầu (`live_message498 is None`), HTTP upload timeout `8s`, bỏ `editMessageCaption` thừa khi `live_restart531` đang chờ, polling nhanh `timeout=1, sleep(.25)` khi restart Live/mở Mini App, leo thang `p.kill()` trong `stream_stop486` / `rtmp_stop497` và dọn toàn bộ tiến trình con ở `cleanup_children549`.
- **Còn lại / Cần đo thực địa trên Mac (`BLOCKED`)**: Đo thời gian lên hình đầu (TTFF) và độ trễ kính-tới-kính thực tế của `/st` (WebRTC vs HTTPS), `/rtmp` (10s -> mục tiêu vài giây với 1s GOP) và `/live1` (3–4s -> khung kế tiếp trên mạng thực tế). *Ghi nhận thêm từ GitHub Actions CI `All Self live cloud end-to-end` (run [`48557189207`](https://github.com/trisanghy/open-media-player/actions/runs/48557189207) trên `tools/allself-web`): runner `macos-15` từng `LIVE_E2E_FAIL` do `Cloudflare giới hạn yêu cầu (429)` — không đánh đồng retry WebRTC/fallback mới là PASS khi chưa chạy lại trên mạng Mac thật.*

---

### Mục 6 (P1) — Kiểm tra hồi quy Telegram/typing, Mini App HTML/chat/live view, tùy chọn 60fps & tính năng cũ
- **Trạng thái**: **PASS (Offline Python selftest suite)** / **`BLOCKED` (Live Telegram & Safari/iOS WebView)**.
- **Kết quả chạy thực tế trên bản vá cuối**:
  - `telegram_bot.py` (`1.0.37` cả standalone và nhúng trong `V5.31`): **`27/27` dòng `*_SELFTEST_OK` (`exit 0`)**, bao gồm `ALLSELF_CHAT_ACTION_538_SELFTEST_OK`, `ALLSELF_RTMP60_535_SELFTEST_OK`, `ALLSELF_CONTROL_539_SELFTEST_OK` .. `ALLSELF_CONTROL_FRAME_HTTP_548_SELFTEST_OK`, `ALLSELF_549_WEBRTC_QUEUE_LIVE_SELFTEST_OK`, `ALLSELF_TELEGRAM_CLEANUP_520_SELFTEST_OK`, `ALLSELF_TELEGRAM_RECONNECT_529_SELFTEST_OK`. Kiểm chứng chuỗi HTML `CONTROL_PAGE539` giữ nguyên rich Markdown/table/code-block và không dùng `innerHTML`.
  - Ghi nhận kỹ thuật nhỏ còn tồn (không lỗi): Python 3.12 cảnh báo `SyntaxWarning: invalid escape sequence '\/'` ở dòng 2174 `STREAM_PAGE486` cũ (nên gắn `r"""..."""` ở vòng dọn sau).

---

### Mục 7 — Benchmark V13.333, Provenance commit/version/score, Nhánh Installer & Đề xuất tăng version
- **Đối chiếu Candidate (`04f6fd5` `.230` -> `b515b3d` `.231`) vs `814ec27` (`self-optimize` V13.333)**:
  - `git diff --stat 04f6fd5..814ec27` cho thấy nhánh kết hợp chỉ thiếu phần V13.333 trong `OMP_SelfOptimize_Auto.command` (4 hunks: cảnh báo `V17_HISTORICAL_ONLY`, `BENCHMARK_SOURCE_VERIFIED mode=exact|runner_only_equivalent`, `UI_AUDIT_SCORE_VERIFIED`, `SYSTEM_SPECTRUM_RATE` tính `callback_hz`/`direct_hz`/`legacy_hz` kèm ghi chú `(submitted not displayed)`). **Đã tích hợp đầy đủ các hunks V13.333 này vào `AG-20261213-candidate-omp-all.patch` mà không đụng số liệu hay ACK ledger.**
  - `b515b3d` (`.231`) trên `experiment/omp-codex-ag-combined-20261212` vừa tăng `version.sh` từ `0.10.2.230` lên `0.10.2.231` và bổ sung `videoWidthFitSize` / `videoWidthFitChecks` (`OpenMediaPlayer.swift`); toàn bộ 2 file đổi ở `.231` được bảo toàn 100% trong patch re-anchor.
- **Kiểm tra nhánh của các script Installer (`04f6fd5`/`b515b3d`)**:
  - `open-media-player/build-latest-mac.sh:159`: đã trỏ đúng `branch=experiment/omp-codex-ag-combined-20261212`.
  - `open-media-player/version.sh:7`: đang là `release_version=0.10.2.231` ở HEAD `b515b3d`.
  - **Cảnh báo nhỏ cần lưu ý (`VERIFIED_CODE`)**: `open-media-player/Mo_Open_Media_Player.command:8` và `open-media-player/run-latest-mac.sh:10` vẫn `curl` script `build-latest-mac.sh` từ `experiment/open-media-player-lab`, đồng thời `build-latest-mac.sh:164` dùng cache `fast-build-self-optimize-v1` và `version.sh:14` fetch `refs/heads/experiment/open-media-player-self-optimize` khi unshallow (hiện an toàn nhờ `release_version=` đọc trực tiếp từ HEAD). Nếu phát hành tester cho nhánh candidate trực tiếp, nên sửa luôn URL `Mo_Open_Media_Player.command` & `run-latest-mac.sh`.
- **Đề xuất version**: Hiện HEAD nhánh kết hợp ở **`0.10.2.231`**; sau khi ChatGPT/Chủ sở hữu áp dụng `AG-20261213-candidate-omp-all.patch` lên `b515b3d` và vượt qua cổng build `swiftc` + test Mac (`>= 30` phút soak + `118/118`), đề xuất tăng `release_version` lên **`0.10.2.232`**.

---

## 2. Nhật ký bằng chứng kiểm chứng thực tế trên worktree sạch (Linux VM)

Chạy kiểm lại toàn bộ trực tiếp từ 4 file `.patch` cuối cùng ngay trước khi commit (đều `exit 0`):

```text
=== 1. candidate-omp-all.patch trên b515b3dda414f4021758f242c5c0ddcb8f1c890c (0.10.2.231) ===
git apply --check -v && git apply && git diff --check -> OK (0 conflicts)
python3 open-media-player/localization/check.py -> en: 701/701 complete, vi: 701/701 complete (exit 0)
bash -n open-media-player/benchmarks/OMP_SelfOptimize_Auto.command -> OK
python3 -m py_compile queue.py test_allself_v2_and_mirror.py -> OK
python3 test_allself_v2_and_mirror.py ->
  OMP_ALL_SELF_V2_SELFTEST_OK
  OMP_V2_CONTROLLER_LOCK_SELFTEST_OK
  OMP_MIRROR_DOM_PARSER_TESTS_OK
  ALL_SELF_V2_AND_MIRROR_SUITE_OK
DELIMITERS_OK: open-media-player/FrameOutput.m (391 lines)
DELIMITERS_OK: open-media-player/Spectrum.swift (1956 lines)
DELIMITERS_OK: open-media-player/OpenMediaPlayer.swift (22224 lines)

=== 2. tools-rtmp-standalone.patch trên 4edc9d4e26cf296acdadfedeef043e44dc841604 ===
git apply --check -v && git apply && git diff --check -> OK
python3 -m py_compile tools/rtmp-standalone/engine.py -> OK
python3 tools/rtmp-standalone/engine.py --offline-selftest -> RTMP_OFFLINE_SELFTEST_OK
DELIMITERS_OK: tools/rtmp-standalone/main.swift (339 lines)

=== 3. tools-telegram-webrtc-live.patch trên 65c18e4ebb2ba6c000e9be529d7b32be7b331cd1 ===
git apply --check -v && git apply && git diff --check -> OK
MANIFEST_SHA256_OK 1.0.37 f067f5f8facb11f2c49b5f9acebfe179bfa95007679d6f7bc7a4fa0cfeb66462
python3 tools/allself/module/telegram_bot.py selftest -> 27/27 *_SELFTEST_OK (kể cả ALLSELF_549_WEBRTC_QUEUE_LIVE_SELFTEST_OK)

=== 4. tools-allself-web.patch trên 70fb99ace348e4637fe7c2c3471f75edc576a3b9 ===
git apply --check -v && git apply && git diff --check -> OK
bash -n tools/allself/update.command -> OK
HOME=... bash update.command Install_AllSelf_V2_OMP_LocalAI_V4.57.command --build-only ->
  ALLSELF_CHAT_LOCK_528_SELFTEST_OK .. ALLSELF_BUSY_PRESERVING_531_SELFTEST_OK .. ALLSELF_JOB_457_SELFTEST_OK (35)
  ALLSELF_TELEGRAM_INGRESS_517_SELFTEST_OK .. ALLSELF_549_WEBRTC_QUEUE_LIVE_SELFTEST_OK .. ALLSELF_TELEGRAM_CLEANUP_520_SELFTEST_OK (27)
  ALLSELF_ATTACHMENTS_452_SELFTEST_OK (1) + INSTALLER_531_SELFTEST_OK (1) => 64/64 *_SELFTEST_OK
  Built: Install_AllSelf_V2_OMP_LocalAI_V5.31.command (266276 bytes)
```

- **Các cổng `BLOCKED` tại vòng này (cùng lý do chi tiết)**:
  1. Biên dịch Xcode/Swift/Clang (`build.sh` arm64) cho `AG-20261213-candidate-omp-all.patch` (`b515b3d`), `V5.31 main.swift` và `tools/rtmp-standalone/main.swift`: **`BLOCKED` (`NO_SWIFTC` trên Linux x86_64 + quy tắc `PROTOCOL.md` không cho AG đẩy thẳng code lên nhánh `experiment/*`/`tools/*` để kích hoạt CI `macos-15`)**.
  2. Chạy ứng dụng & kiểm thử trên **máy Mac thực tế** (launch/quit/relaunch, xác minh version/SHA app, nhấn từng nút hit-test & chụp ảnh khi resize/fullscreen/Retina `1x`/`2x`, UI `118/118`, System `20/20`, A/B Spectrum 24, ma trận video `P1-15`, soak test `>= 30` phút đo RSS baseline/peak/cuối & WindowServer): **`BLOCKED` (`NO_MACOS_ACCESS` — container sandbox không kết nối Mac/SSH/VNC)**.
  3. Đo end-to-end mạng thật với Telegram Bot + Chrome/ChatGPT + iOS/Safari WebView cho WebRTC `/st`, RTMPS `/rtmp1` và Live View `/live1`: **`BLOCKED` (`NO_MACOS_ACCESS` & thiếu phiên bot/Chrome sống trên Mac)**.

---

## 3. Điều kiện & bước triển khai để đóng nhiệm vụ trên máy Mac

1. **Áp dụng patch đúng nhánh nguồn** (do ChatGPT/Chủ sở hữu thực hiện trên nhánh triển khai được cấp quyền, hoặc cấp cho AG quyền SSH/self-hosted macOS runner + nhánh thử nghiệm kết hợp ở lượt tiếp theo):
   - Áp dụng `AG-20261213-candidate-omp-all.patch` lên `experiment/omp-codex-ag-combined-20261212` (`b515b3d`), chạy `build.sh`, sau đó mới tăng `version.sh` lên `0.10.2.232`.
   - Áp dụng tương ứng 3 patch tools trên `tools/allself-web`, `tools/allself-telegram-module`, `tools/rtmp-standalone` để kích hoạt CI `macos-15` kiểm payload V5.31, module `1.0.37` và standalone RTMP arm64/x86_64.
2. **Nghiệm thu trên máy Mac thực tế**: Thực hiện đủ lượt test Chat khi rảnh/busy, soak `>= 30` phút so baseline `.231`, ảnh/video hit-test từng nút, drawable `P1-15` và latency WebRTC/RTMP/Live1 thật rồi mới đổi trạng thái từ `BLOCKED`/`PARTIAL` sang `DONE`.
3. **Cờ rollback App qua `UserDefaults`**:
   - `media.fullscreen.legacyAnimatedFrame`, `media.transport.legacySliderLayout`, `media.transport.legacyMusicSlider`, `media.transport.legacyVideoSlider`, `media.transport.legacyClockLabels`, `media.metadata.legacyPausedResumeSweep`, `media.scroll.legacyHiddenIndicatorProbe`, `media.spectrum.legacyDoubleAnalysis`, `media.spectrum.legacySyncShaderInit`.
