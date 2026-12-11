# Kết quả kiểm toán độc lập (Claude Audit) — Open Media Player (Black-Screen Cold Start)

- **Trạng thái**: COMPLETED (vòng kiểm toán đầu tiên cho `ai-exchange/OMP_CLAUDE_TASK.md`)
- **Thời điểm phân tích**: `2026-12-11` (UTC+7) / `2026-12-10T16:50-08:00`
- **Nhánh nguồn đã kiểm toán (chỉ đọc)**: `experiment/open-media-player-self-optimize` @ `9d0d146f0d80243b592ce9df23fdbc28efa03f71`
  - Phiên bản ứng dụng: `0.10.2.213` (`open-media-player/version.sh:7`)
  - Phiên bản benchmark runner: `V13.310` (`open-media-player/benchmarks/OMP_SelfOptimize_Auto.command:4`)
- **Nhánh giao tiếp**: `collaboration/claude-audit` (base `b3f78eb28725b59b64ce4b76bd760bebe0e0f9d0`)
- **Môi trường thực thi & giới hạn (`[BLOCKER-ENV]`)**: Phiên Claude này chạy trên máy ảo Linux `x86_64` cô lập (Ubuntu 24.04), **không có quyền truy cập tệp cục bộ trên máy Mac của người dùng**, không thể đọc báo cáo `video_coldstart` / `OMP-SELFOPT3-*.txt` ngoài các trích đoạn đã nêu trong `OMP_CLAUDE_TASK.md`, và không thể biên dịch/chạy binary macOS. Không có nhánh `main`, `lab` hay `experiment/open-media-player-self-optimize` nào bị chỉnh sửa.

Quy ước nhãn bằng chứng trong báo cáo này:
- `[VERIFIED-CODE]`: Đã xác minh trực tiếp từ mã nguồn tại SHA `9d0d146f0d80243b592ce9df23fdbc28efa03f71`.
- `[VERIFIED-EXCERPT]`: Dựa trên số liệu trích đoạn benchmark do ChatGPT cung cấp trong `OMP_CLAUDE_TASK.md`.
- `[UNVERIFIED-MAC]`: Giả thuyết cơ chế runtime macOS / AppKit / VLCKit / WindowServer cần phép thử thực nghiệm trên máy Mac thật để kết luận nhân quả.

---

## 1. Phản biện dữ liệu benchmark & 4 điểm cần đính chính trước khi kết luận

Trước khi xếp hạng nguyên nhân gốc, cần phản biện thẳng 4 điểm dễ gây ngộ nhận trong các trích đoạn `OMP-SELFOPT3-*`:

1. **`visual NOT_OBSERVED` trong `FIELD_REAL_TRIAL` KHÔNG phải bằng chứng màn hình đen trên video thật (`[VERIFIED-CODE]`)**:
   - Tại `open-media-player/benchmarks/OMP_SelfOptimize_Auto.command:9090`, mọi lượt chạy video thật (`FIELD_REAL_TRIAL`) đều khởi tạo cứng `visual_status='NOT_OBSERVED', exact_source_verified=False` và **cố ý không chụp màn hình** để bảo vệ quyền riêng tư media cá nhân (`OMP_SelfOptimize_Auto.command:2542, 9090-9145`).
   - Do đó, các trích đoạn ở `3c43f81c`, `ff98094f`, `e352ec08` (`Real HEVC ... clock delta 10.059s, visual NOT_OBSERVED`) chỉ chứng minh tiến trình sống, clock tiến ~10s và `startup_refresh` đạt `requested`; **chúng không chứng minh video thật bị đen, cũng không chứng minh video thật đã lên hình**.

2. **`normal_no_trace first sampled colors 8.294s` ở `3c43f81c` là hệ quả của cửa sổ quan sát trễ, không phải bằng chứng màn hình đen suốt 8.2 giây (`[VERIFIED-CODE]`)**:
   - Tại `OMP_SelfOptimize_Auto.command:9164-9179`, `normal_no_trace` dùng `observer_policy='delayed_or_triggered'` với `pre_capture_pixels='UNOBSERVED'` (trì hoãn chụp để tránh chính ScreenCaptureKit đánh thức compositor sớm). Ngược lại, `early_capture_no_trace` ở `OMP-SELFOPT3-1796947737-808512472.txt` ghi nhận màu fixture ngay từ `0.904s` và chuyển động tại `1.87s`.

3. **`native refresh ineligible_external` ở `0.10.2.213` là hệ quả trực tiếp của việc chuyển mặc định sang CPU callback renderer từ commit `57d6956`, KHÔNG phải lỗi phân loại tệp Finder (`[VERIFIED-CODE]`)**:
   - Trong `PlayerState.openExternalFiles(_:)` (`open-media-player/OpenMediaPlayer.swift:3248-3260`), ứng dụng gọi `load(first)` / `loadNow(...)` **trước** khi kiểm tra điều kiện arm `startupNativeRefresh` ở dòng `3250-3251`.
   - Từ commit `57d6956` (`0.10.2.212`), đối với video cục bộ đầu tiên đủ điều kiện (`startupSoftwareDecoder == true`, dòng `6147-6149`), dòng `6161-6163` mặc định đặt `softwareDecode = true` (trừ khi truyền `--omp-field-startup-native` hoặc bật `media.startup.legacyStartupNativeOutput`), rồi dòng `6198` gọi `useFrameOutput = frameOutput.attach(player)` làm `useFrameOutput == true`.
   - Khi quay về `openExternalFiles` dòng `3251` (`if ..., !useFrameOutput, !casting`), điều kiện `!useFrameOutput` sai nên rơi xuống dòng `3260`: `noteStartupNativeRefresh("ineligible_external")`.
   - **Hệ quả quan trọng**: Ở HEAD `9d0d146f`, lần mở video cục bộ đầu tiên **không còn kiểm tra hay đi qua đường native `VLCVideoView` (`:vout=macosx`) nữa**, mà đã bị né bằng bộ vẽ CPU `OMPFrameView` (`RV32` -> `CGImage` -> `CALayer.contents`).

4. **Giải mã chính xác độ trễ `transport 2.331s` / `sidebar 2.827s` và hiện tượng `motion` lùi từ `1.825s` lên `2.345s` khi bật `eager_transport` (`[VERIFIED-CODE]` + `[VERIFIED-EXCERPT]`)**:
   - Tại `PlayerView.activateStartupTransport()` (`OpenMediaPlayer.swift:14034-14054`), comment dòng `14038` viết *"Bound the total defer to 400ms after the first view task starts"*, nhưng ngay sau vòng lặp giới hạn `limit = 375ms` (`14040-14049`), dòng **`14050`** lại chặn tiếp bằng `guard await state.waitForStartupVideoPriority()`.
   - Trong khi đó, `startupVideoPriorityActive` (`OpenMediaPlayer.swift:4880-4891`, được arm tại dòng `6129-6131` với `startupVideoPriorityDeadline = uptime + 6.0`) chỉ giải phóng sớm ở dòng `4888` khi `playing && lastPlayingPosition >= 0.5 && now >= startupVideoPriorityDeadline - 4.5` — tức là **áp đặt một sàn chờ cứng tối thiểu `1.5s` kể từ `loadNow`**! Cộng ~`0.83s` khởi chạy tiến trình sẽ ra đúng ~`2.33s` cho transport, và cộng thêm `settleDelay: 0.25s` ở dòng `21340` / `21359` (+ chu kỳ poll `50ms` ở dòng `4908`) ra đúng ~`2.83s` cho sidebar.
   - Ngược lại, trong `early_trace_shell_eager_transport`, thanh transport xuất hiện ở `0.886s` nhưng thời điểm quan sát `motion` lại lùi từ `1.825s` sang `2.345s` (`+0.520s`). Dù mẫu chụp bị left-censored, điều này hoàn toàn hợp lý về mặt cơ chế vì khi đang dùng CPU callback renderer (`OMPFrameView`), mỗi frame đều phải xếp hàng `dispatch_async(dispatch_get_main_queue())` (`FrameOutput.m:291`) cạnh tranh trực tiếp với công việc dựng/cập nhật cây SwiftUI transport sớm trên main thread.

---

## 2. Phân biệt rạch ròi 3 tầng khung hình: Decoded vs. Layer-Submitted vs. Screen-Presented

Mọi chẩn đoán và benchmark tiếp theo cần giữ ranh giới nghiêm ngặt giữa 3 đại lượng sau (`[VERIFIED-CODE]`):

| Tầng | Đại lượng / Ký hiệu trong mã | Vị trí mã nguồn | Ý nghĩa thực sự & Giới hạn |
| :--- | :--- | :--- | :--- |
| **1. Decoded / VLC Callback** | `OMPFrameView.received`, `busy`, `stale`, `setups` (chỉ có khi `useFrameOutput == true`); hoặc `player.hasVideoOut` trên đường native | `open-media-player/FrameOutput.m:272-282`; `OpenMediaPlayer.swift:4222, 4844` | `Display(opaque, picture)` được thread vmem của libVLC gọi sau khi giải mã + convert `RV32`. Nếu main thread chưa vẽ xong frame trước (`view.pendingFrame == YES`), frame bị **bỏ rơi tại chỗ** và tăng `view.busy++`. Trên đường native (`:vout=macosx`), `FrameOutput` không gắn nên các bộ đếm này bằng 0; `player.hasVideoOut` chỉ báo module vout tồn tại, **không báo số frame giải mã**. |
| **2. Layer-Submitted** | `OMPFrameView.frameCount` -> `layer_submissions_per_wall_s` (legacy: `callback_frames_per_wall_s`) | `open-media-player/FrameOutput.m:291-300`; `OMP_SelfOptimize_Auto.command:8803-8806` | Tăng trên **main queue** sau khi kiểm tra `view.attached && image && view.window && !view.hidden && bounds > 1x1`, gán `self.videoLayer.contents = (__bridge id)image` trong `CATransaction` (`FrameOutput.m:324-341`), và xác nhận `videoLayer.superlayer == view.layer`. Chứng minh `CALayer` của app đã nhận ảnh, nhưng **không phải tốc độ quét màn hình (display FPS)** và không tồn tại cho đường native `VLCVideoView`. |
| **3. Screen-Presented** | Mẫu pixel cửa sổ (`fixture_colors`, `moving_before_seek`, mắt người dùng / WindowServer) | `OMP_SelfOptimize_Auto.command:8810-8816, 9176-9180` | Kết quả thực sự sau khi WindowServer composite toàn bộ cây `NSView` / `CALayer` / `CAOpenGLLayer` ra framebuffer. Chịu **hiệu ứng quan sát viên (observer effect)**: bản thân ScreenCaptureKit / quay màn hình có thể buộc WindowServer đánh dấu dirty và composite lại surface OpenGL bị kẹt. |

---

## 3. Các đường dẫn mã nguồn & biểu tượng trọng tâm đã kiểm toán (`9d0d146f`)

- **Luồng nhận tệp Finder & khởi chạy cửa sổ**:
  - `OpenMediaPlayerApp.body` (`open-media-player/OpenMediaPlayer.swift:21502-21534`): gọi `fileOpenDelegate.attachBeforeWindow(player)` (`21510`) trước khi `Window("Open Media Player", id: "omp-main")` xuất hiện (`onAppear` dòng `21513-21516`).
  - `OMPFileOpenDelegate.receive(_:)` & `scheduleFlush()` (`21448-21474`): gom URL và gọi `player.openExternalFiles(urls)` ở lượt `DispatchQueue.main.async` kế tiếp.
  - `PlayerState.openExternalFiles(_:)` (`3219-3263`): gọi `load(first)` / `loadNow(first, coldDocumentAfterPausedRestore: true)` (`3248-3249`), sau đó mới xét arm `startupNativeRefresh` (`3250-3260`).
- **Chọn bộ giải mã, tạo engine VLC và gắn bề mặt hiển thị**:
  - `PlayerState.makePlaybackPlayer(forceSoftwareDecoder:)` (`2713-2720`) & `resetPlaybackEngine(replace:forceSoftwareDecoder:)` (`2725-2740`): tạo mới `VLCMediaPlayer(options: ["--codec=avcodec", "--avcodec-hw=none"])` khi ép software decode vì module `videotoolbox` của VLC độc lập với media option `:avcodec-hw=none`.
  - `PlayerState.loadNow(...)` (`6124-6235`): xác định `firstLocalVideo` (`6145`), `startupSoftwareDecoder` (`6147-6149`), quyết định `softwareDecode = true` (`6161-6163`), gọi `resetPlaybackEngine` (`6172-6173`), gắn `useFrameOutput = frameOutput.attach(player)` hoặc `player.drawable = nativeDrawable` (`6198-6199`), gán `player.media = makeMedia(item)` (`6205`, thêm `:vout=macosx` nếu `!useFrameOutput` ở `6254`), rồi `queueVideoStart()` (`6210`) + fallback `asyncAfter(0.3s)` (`6212-6215`).
  - `PlayerState.videoSurfaceVisible` (`4266-4270`), `startVideoIfReady()` (`6283-6302`), `beginPlayback()` (`6259-6282`): ngay khi `window.isVisible && bounds > 1x1`, gán `player.drawable = nativeDrawable` và gọi `player.play()`.
- **Cây `NSView` / SwiftUI cho video, PiP và phục hồi**:
  - `OMPVideoHost` (`8190-8340`), `OMPVideoContainer` (`8341-8368`), `NativeVideo` (`8417-8496`), `videoSwipeSurface` / `videoPanel` (`15411-15470`, `18813-18814`).
  - `PlayerState.needsVideoSurfaceReconnect(_:)` (`4452-4463`) & `reconnectVideoSurface(_:afterWindowMove:returningFromPiP:)` (`4464-4701`): khi chuyển cửa sổ/PiP (`4490-4511`, `4674-4699`), thực hiện tường minh `engine.drawable = nil; engine.drawable = host.native`, còn lúc cold start trong cùng cửa sổ chính thì chỉ gán một chiều `if (player.drawable as? NSView) !== host.native { player.drawable = host.native }` (`4699`).
  - `OMPStartupNativeRefresh` (`2496-2514`) & `refreshStartupNativeDrawable(actual:length:running:)` (`4812-4861`): thực hiện một lần same-position seek `player.position = Float(actual / length)` khi `actual >= 1.5s`, **không** rebind `player.drawable` và **không** ép `VLCVideoView` layout/display lại.
  - `PlayerState.commitSeek(_:)` (`3928-3945`) & `tickSeekFade()` (`3946-3964`): seek người dùng đặt `seekTarget`, `player.position = Float(target / duration)` (kèm fade âm thanh nếu chạy qua `seek(...)`).
  - `OMPFrameView` (`open-media-player/FrameOutput.h:28-40`, `open-media-player/FrameOutput.m:245-390`): `libvlc_video_set_callbacks` + `libvlc_video_set_format_callbacks`, ép `RV32`, trần `1920x1080`, `CGColorSpaceCreateDeviceRGB()`, `CFDataCreate` copy mỗi frame, đẩy lên main queue gán `videoLayer.contents`.

---

## 4. Xếp hạng giả thuyết nguyên nhân gốc (Ranked Hypotheses)

### Giả thuyết H1 (Hạng #1 — Khả năng cao nhất cho lỗi gốc trên đường Native `:vout=macosx`): Race khởi tạo `VLCVideoView` / `CAOpenGLLayer` với `player.drawable` & `player.play()` trong lượt xuất hiện cửa sổ lạnh đầu tiên (`[VERIFIED-CODE]` cấu trúc + `[UNVERIFIED-MAC]` xác nhận runtime)

- **Cơ chế**:
  1. Nhờ `attachBeforeWindow` (`21510`), `OMPFileOpenDelegate.scheduleFlush()` (`21462`) chạy rất sát thời điểm SwiftUI vừa dựng `Window("omp-main")` và gọi `NativeVideo.makeNSView` (`8430-8450`).
  2. Ngay khi `VLCVideoView` vừa có `window.isVisible == true` và `bounds > 1x1`, `videoSurfaceVisible` (`4266-4270`) trả về `true`, khiến `queueVideoStart()` -> `startVideoIfReady()` (`6275, 6283-6302`) lập tức gán `player.drawable = nativeDrawable` và gọi `player.play()` **ngay trong cùng chu kỳ khởi tạo cửa sổ**, trước cả khi lượt `DispatchQueue.main.async` của `NativeVideo.updateNSView` (`8479-8490`) chạy xong và trước khi `CATransaction` đầu tiên của cửa sổ chính ổn định với WindowServer.
  3. Module `vout_macosx` của libVLC 3 gắn một subview OpenGL nội bộ (`VLCOpenGLVideoView` + `CAOpenGLLayer`) vào `VLCVideoView` từ luồng sự kiện/main block của VLCKit. Khi việc nhúng subview hoặc khởi tạo ngữ cảnh `CAOpenGLLayer` trùng vào pha thay đổi geometry/backing-scale/deferred-chrome ban đầu của cửa sổ SwiftUI, `vout` vẫn báo khởi tạo thành công (`player.hasVideoOut == true`), audio vẫn phát bình thường, nhưng subview/layer OpenGL bị lệch frame/bounds (`0x0`), bị tách khỏi transaction hiển thị, hoặc không được đánh dấu `needsDisplay` sau khi backing store cửa sổ hoàn tất.
- **Bằng chứng ủng hộ**:
  - Giải thích nhất quán **cả 4 triệu chứng lịch sử**:
    1. *Có tiếng, cửa sổ chính đen, không tự kích hoạt recovery*: Vì `player.hasVideoOut == true` và clock vẫn chạy, cả `startupZeroClock` (`4707`), `startupNativeLoss` (`4775-4804`) lẫn `videoOutputDeadline` (`5156`) đều coi output đã sẵn sàng và tự hủy!
    2. *Mở PiP lại thấy hình*: `OMPPiPController.open` (`9127-9175`) nhấc `OMPVideoHost` sang `OMPBorderlessPiPPanel` mới, kích hoạt `reconnectVideoSurface` nhánh `moved && videoHostInPiP` (`4490-4511`) chạy tường minh **`engine.drawable = nil; engine.drawable = host.native; host.invalidateSizing()`**, buộc libVLC gắn lại subview OpenGL vào cửa sổ PiP đã có geometry cố định.
    3. *Seek bất kỳ khôi phục hình*: Lệnh seek làm libVLC flush vout/decoder và phát lại chuỗi sự kiện format/display; tuy nhiên một lần same-position seek tự động sớm (`refreshStartupNativeDrawable` tại `1.5s`, dòng `4857`) không phải lúc nào cũng đủ nếu `drawable` binding chưa được làm mới.
    4. *Mở lại khi đang quay màn hình đôi khi không tái hiện*: Screen recording buộc WindowServer liên tục poll/composite lại các layer OpenGL của cửa sổ.
  - Khớp với ghi chú thực nghiệm trong chính mã nguồn (`OpenMediaPlayer.swift:6154-6155`): *"The matched software-decoder field A/B found a native marker gap but no gap with callbacks"* — tức là **cùng một bộ giải mã phần mềm**, xuất qua `VLCVideoView` vẫn bị hụt hình (marker gap), còn xuất qua `OMPFrameView` (`CALayer.contents`) thì không bị. Điều này khoanh vùng lỗi trực tiếp vào tầng `VLCVideoView` / `:vout=macosx` chứ không phải bộ giải mã!
- **Bằng chứng chống lại / Điều chưa xác minh**:
  - Chưa có log nội quan về `nativeDrawable.subviews` / `sublayers` / `bounds` tại đúng thời điểm xảy ra marker gap trên máy Mac thật (`[UNVERIFIED-MAC]`).

### Giả thuyết H2 (Hạng #2 — Rủi ro kiến trúc đã xác thực ở HEAD `9d0d146f`): Đường vòng mặc định `OMPFrameView` (Cold CPU Presentation, commit `57d6956`) che khuất lỗi native trên fixture 360x640 nhưng làm suy giảm chất lượng & hiệu năng nghiêm trọng cho phiên xem video thật đầu tiên (`[VERIFIED-CODE]`)

- **Bằng chứng mã nguồn**:
  - Vì `57d6956` bật `softwareDecode = true` -> `useFrameOutput = true` cho **mọi video cục bộ đầu tiên mở từ Finder** (`OpenMediaPlayer.swift:6147-6163, 6198`), toàn bộ phiên xem bộ phim đầu tiên đó bị khóa vào `OMPFrameView`:
    1. Tắt hoàn toàn tăng tốc phần cứng VideoToolbox (`--codec=avcodec --avcodec-hw=none`, dòng `2715`).
    2. Hạ độ phân giải cứng tối đa xuống **`1920x1080`** (`FrameOutput.m:249-250`: `fmin(1.0, fmin(1920.0/(*width), 1080.0/(*height)))`), làm mất độ nét 4K/Retina.
    3. Ép chuyển sang `RV32` với **`CGColorSpaceCreateDeviceRGB()`** (`FrameOutput.m:258, 285`), làm sai lệch màu BT.709 / Display P3 và mất hoàn toàn HDR/EDR trên màn hình MacBook Pro.
    4. Cấp phát và copy toàn bộ buffer pixel bằng CPU (`CFDataCreate`, ~8.3 MB/frame ở 1080p) rồi đẩy từng frame lên `dispatch_get_main_queue()` (`FrameOutput.m:283-291`).
  - **Tại sao fixture benchmark không lộ nhược điểm này**: Fixture tổng hợp chỉ là `360x640 @ 24fps yuv420p` (~0.9 MB/frame, `OMP_SelfOptimize_Auto.command:9161`), nên dễ dàng đạt `received 24.05/s`, `submissions 23.93/s`, `busy delta 1`. Trên video thật 4K60 HEVC 10-bit, đường CPU này có nguy cơ cao gây nghẽn CPU/pin, tăng `busy` (drop frame do main thread bận) và giảm chất lượng hình ảnh suốt cả bộ phim đầu tiên.

### Giả thuyết H3 (Hạng #3 — Đã xác thực trong mã UI Shell): Mâu thuẫn cổng trễ `activateStartupTransport()` (`400ms` theo thiết kế vs `>= 1500ms` thực tế) và can nhiễu main-thread lên CPU frame presenter (`[VERIFIED-CODE]` + `[VERIFIED-EXCERPT]`)

- **Bằng chứng**: Như đã chứng minh ở Mục 1.4 (`OpenMediaPlayer.swift:14038-14050` gọi chồng `waitForStartupVideoPriority()` có sàn `1.5s` tại dòng `4888`). Tuy nhiên, việc bỏ cổng này khi vẫn đang chạy CPU callback renderer (`useFrameOutput == true`) lại làm tăng tranh chấp main queue (nhánh `eager_transport` có `motion 2.345s` so với `1.825s` của deferred baseline). Vì vậy, chỉ nên rút ngắn cổng transport **sau khi** đã khôi phục an toàn đường native `VLCVideoView` (vốn vẽ trên thread/context của vout thay vì copy `CGImage` qua main queue mỗi frame).

### Giả thuyết H4 (Hạng #4 — Đã bác bỏ là nguyên nhân đơn lẻ): Lỗi thuần ở bộ giải mã phần cứng VideoToolbox (`[VERIFIED-CODE]`)

- **Bằng chứng bác bỏ**: Ngay cả khi đã loại bỏ hoàn toàn module VideoToolbox bằng `VLCMediaPlayer(options: ["--codec=avcodec", "--avcodec-hw=none"])` (`2715`), cặp A/B cùng software decoder nhưng khác tầng hiển thị (native `:vout=macosx` vs CPU `OMPFrameView`) vẫn ghi nhận marker gap bên phía native (`6154-6155`). VideoToolbox có thể thay đổi thời điểm xuất frame đầu tiên, nhưng điểm gãy hiển thị nằm ở sự gắn kết `VLCVideoView` / `:vout=macosx`.

---

## 5. Đề xuất Patch tối giản (Minimal Proposed Diff — CHƯA áp dụng)

Theo nguyên tắc bảo thủ, **không thay đổi hành vi mặc định ngay lập tức khi chưa qua phép thử bác bỏ trên Mac thật**. Patch tối giản dưới đây làm 2 việc hoàn toàn an toàn, chỉ kích hoạt khi có cờ `--omp-field-trace`:

1. **Nội quan Zero-Capture cho `VLCVideoView` trong `sampleFieldTrace`**: Ghi nhận số lượng subview nội bộ mà VLCKit gắn vào `nativeDrawable` (`nat_sub`), kích thước subview đầu tiên (`nat_w`, `nat_h`), trạng thái gắn `window` của subview (`nat_win`) và `occlusionState` của cửa sổ (`win_vis`) — chỉ đọc trên main thread mỗi `0.5s`, chi phí gần bằng 0, giúp bắt tận tay lỗi `VLCVideoView` bị rỗng/0x0 mà **không cần ScreenCaptureKit**.
2. **Nhánh thử nghiệm launch-only `--omp-field-startup-native-settled`**: Chạy đường native (`!useFrameOutput`, giữ nguyên được cả VideoToolbox khi kết hợp `-media.startup.legacyStartupHardwareDecode YES`), nhưng trì hoãn `player.drawable = nativeDrawable` + `player.play()` cho đến khi `VLCVideoView` đã đi qua **1 lượt settled main-runloop sau khi cửa sổ hiển thị và hoàn tất `layoutSubtreeIfNeeded()`**, kèm một lần rebind sạch `drawable = nil; drawable = nativeDrawable` trước `play()` nếu view đã đổi geometry trong pha dựng cửa sổ.

```diff
diff --git a/open-media-player/OpenMediaPlayer.swift b/open-media-player/OpenMediaPlayer.swift
--- a/open-media-player/OpenMediaPlayer.swift
+++ b/open-media-player/OpenMediaPlayer.swift
@@ -4213,12 +4213,19 @@ final class PlayerState: ObservableObject {
     private var fieldTraceLast:TimeInterval=0
     private var fieldTraceCount=0
+    private var nativeDrawableSettledGeneration:UUID?
+    private var nativeDrawableSettleQueued=false
     private func sampleFieldTrace(actual:Double,running:Bool){
         guard Self.fieldTraceEnabled,current?.kind == .video,current?.url.isFileURL == true,fieldTraceCount<120 else{return}
         let now=ProcessInfo.processInfo.systemUptime
         guard now-fieldTraceLast>=0.5 else{return}
         fieldTraceLast=now;fieldTraceCount+=1
         let times=String(format:"uptime=%.3f clock=%.3f",now,actual)
-        NSLog("%@","OMP_FIELD_TRACE sample "+times+" running=\(running ? 1:0) native=\(player.hasVideoOut ? 1:0) cpu=\(useFrameOutput ? 1:0) frames=\(frameOutput.frameCount) track=\(player.currentVideoTrackIndex) visible=\(videoSurfaceVisible ? 1:0) demand=\(localVideoDemand ? 1:0) pending=\(pendingVideo ? 1:0) suspended=\(suspendedVideo != nil ? 1:0) seek=\(seekTarget != nil || pausedLocalSeek != nil ? 1:0) recovery=\(videoRecoveryAttempts) decoderpolicy=\(fieldStartupDecoderPolicy) "+frameOutput.callbackStats().replacingOccurrences(of:",",with:" "))
+        let sub=nativeDrawable?.subviews.first
+        let subCount=nativeDrawable?.subviews.count ?? -1
+        let subW=Int(sub?.bounds.width.rounded() ?? -1),subH=Int(sub?.bounds.height.rounded() ?? -1)
+        let subWin=sub?.window != nil ? 1:0
+        let winVis=nativeDrawable?.window?.occlusionState.contains(.visible) == true ? 1:0
+        let vlcGeometry="nat_sub=\(subCount) nat_w=\(subW) nat_h=\(subH) nat_win=\(subWin) win_vis=\(winVis)"
+        NSLog("%@","OMP_FIELD_TRACE sample "+times+" running=\(running ? 1:0) native=\(player.hasVideoOut ? 1:0) cpu=\(useFrameOutput ? 1:0) frames=\(frameOutput.frameCount) track=\(player.currentVideoTrackIndex) visible=\(videoSurfaceVisible ? 1:0) demand=\(localVideoDemand ? 1:0) pending=\(pendingVideo ? 1:0) suspended=\(suspendedVideo != nil ? 1:0) seek=\(seekTarget != nil || pausedLocalSeek != nil ? 1:0) recovery=\(videoRecoveryAttempts) decoderpolicy=\(fieldStartupDecoderPolicy) "+vlcGeometry+" "+frameOutput.callbackStats().replacingOccurrences(of:",",with:" "))
     }
@@ -6155,7 +6162,9 @@ final class PlayerState: ObservableObject {
         // local video; subsequent media retain the normal native path.
         let fieldArgs=ProcessInfo.processInfo.arguments
-        let fieldNative=Self.fieldTraceEnabled && fieldArgs.contains("--omp-field-startup-native")
+        let fieldNativeSettled=Self.fieldTraceEnabled && fieldArgs.contains("--omp-field-startup-native-settled")
+        let fieldNative=Self.fieldTraceEnabled && (fieldArgs.contains("--omp-field-startup-native") || fieldNativeSettled)
         let fieldCPU=Self.fieldTraceEnabled && fieldArgs.contains("--omp-field-startup-cpu")
         let legacyNative=UserDefaults.standard.bool(forKey:"media.startup.legacyStartupNativeOutput")
         if startupSoftwareDecoder && !fieldNative && (fieldCPU || !legacyNative){
             softwareDecode=true
         }
@@ -6297,6 +6306,24 @@ final class PlayerState: ObservableObject {
                   (useFrameOutput && (videoPendingSince.map{Date().timeIntervalSince($0)>1} ?? false)) else{return}
         }
+        if !useFrameOutput && !casting && Self.fieldTraceEnabled &&
+           ProcessInfo.processInfo.arguments.contains("--omp-field-startup-native-settled"),
+           nativeDrawableSettledGeneration != playbackGeneration {
+            guard !nativeDrawableSettleQueued,let drawable=nativeDrawable,let window=drawable.window,window.isVisible else{return}
+            nativeDrawableSettleQueued=true
+            let generation=playbackGeneration
+            DispatchQueue.main.async { [weak self, weak drawable] in
+                guard let self else{return}
+                self.nativeDrawableSettleQueued=false
+                guard self.playbackGeneration == generation,self.pendingVideo,
+                      let drawable,let window=drawable.window,window.isVisible else{return}
+                window.contentView?.layoutSubtreeIfNeeded()
+                CATransaction.flush()
+                self.player.drawable=nil
+                self.player.drawable=drawable
+                self.nativeDrawableSettledGeneration=generation
+                self.startVideoIfReady()
+            }
+            return
+        }
         if !useFrameOutput && !casting{player.drawable=nativeDrawable}
         beginPlayback()
     }
```

---

## 6. Thiết kế Phép thử Bác bỏ có Đối chứng Không Chụp Màn hình (Targeted Falsification Test with No-Capture Control)

Để loại bỏ triệt để nguy cơ **ScreenCaptureKit tự chữa lành lỗi màn hình đen** (observer effect đã được người dùng ghi nhận qua triệu chứng *"reopening under screen recording sometimes does not reproduce"*):

1. **Cấu hình 4 nhánh chạy ghép cặp (lặp tối thiểu `N = 3` cặp đảo chiều ABBA trên cùng fixture `360x640` có mã màu đối xứng)**:
   - **Arm 1 (`native_early_capture`)**: `--omp-field-trace --omp-field-startup-native --omp-field-disable-startup-refresh` + chụp sớm như hiện tại (`0.5s..8.0s`).
   - **Arm 2 (`native_no_capture_6s` — Đối chứng Không-Chụp)**: Cùng tham số launch như Arm 1, nhưng **tuyệt đối không gọi helper chụp màn hình trong suốt `0.0s .. 6.0s` đầu tiên**. Chỉ lấy log nội quan `nat_sub / nat_w / nat_h / nat_win / win_vis` qua stderr, sau đó chụp **đúng 1 ảnh hậu kiểm tại `t = 6.2s`** (trước seek) và — nếu thiếu màu fixture — gửi 1 lệnh seek rồi chụp **1 ảnh tại `t = 7.6s`**.
   - **Arm 3 (`native_settled_no_capture_6s`)**: `--omp-field-trace --omp-field-startup-native-settled --omp-field-disable-startup-refresh` + `-media.startup.legacyStartupHardwareDecode YES` (khôi phục trọn vẹn VideoToolbox + Native `:vout=macosx`), cũng dùng chế độ **Không-Chụp suốt `0.0s .. 6.0s`** rồi chụp 1 ảnh hậu kiểm tại `t = 6.2s`.
   - **Arm 4 (`default_cpu_no_capture_6s`)**: Nhánh mặc định hiện tại (`OMPFrameView`) ở chế độ Không-Chụp `0.0s .. 6.0s` làm mốc tham chiếu.

2. **Tiêu chuẩn phân định & bác bỏ (Falsification Matrix)**:
   - **Trường hợp A**: Arm 2 (`native_no_capture_6s`) bị đen tại `t = 6.2s` (và phục hồi tại `7.6s` sau seek) nhiều hơn rõ rệt so với Arm 1 (`native_early_capture`) -> **Chứng minh thực nghiệm hiệu ứng quan sát viên của ScreenCaptureKit**; từ nay mọi kết luận visual trên đường native bắt buộc phải có cổng `no_capture_6s`.
   - **Trường hợp B**: Trong các lần Arm 1 hoặc Arm 2 bị thiếu màu fixture, log stderr cho thấy `player.hasVideoOut == 1` nhưng `nat_sub == 0` hoặc `nat_w == 0` / `nat_win == 0` -> **Chứng minh trực tiếp H1 ở cấp độ cấu trúc AppKit/VLCKit**.
   - **Trường hợp C**: Arm 2 tái hiện lỗi đen/marker-gap tại `6.2s`, trong khi Arm 3 (`native_settled_no_capture_6s` với VideoToolbox) đạt `100%` có màu fixture tại `6.2s` qua các lượt lặp mà không cần seek -> **Xác nhận bản sửa gốc H1 thành công**, cho phép gỡ bỏ đường vòng CPU `OMPFrameView` 1080p ở `57d6956` để trả lại VideoToolbox 4K/HDR cho video đầu tiên.
   - **Trường hợp D**: Ngay cả Arm 3 vẫn bị đen tại `6.2s` dù `nat_sub == 1`, `nat_w > 100`, `nat_win == 1` -> **Bác bỏ giả thuyết race trước `play()`**; chứng tỏ `CAOpenGLLayer` của libVLC 3 bị kẹt *sau* khi vout khởi tạo (ví dụ do thay đổi backing layer khi mount deferred chrome), khi đó cần chuyển sang thử một lần `drawable` rebind (`drawable = nil; drawable = host.native`) ngay tại thời điểm `hasVideoOut` vừa chuyển từ `false -> true` thay vì seek hay dùng CPU `RV32`.

---

## 7. Rủi ro, Blockers & Câu hỏi phối hợp gửi ChatGPT

### Rủi ro & Blockers hiện tại
- **`[BLOCKER-ENV]`**: Claude không có quyền truy cập máy Mac cục bộ nên chưa đọc được `FIELD_SUMMARY` của bản chạy `V13.310` (`9d0d146f`) nếu bản chạy đó vừa hoàn tất trên máy người dùng sau commit `9d0d146f`.
- **Rủi ro chất lượng sản phẩm đang hiện hữu trên `experiment/open-media-player-self-optimize`**: Như phân tích ở **H2**, để mặc định `OMPFrameView` (`57d6956`) cho video đầu tiên mở từ Finder sẽ âm thầm hạ cấp mọi bộ phim 4K / HDR / P3 đầu tiên của người dùng xuống software decode + 1080p + `DeviceRGB` + copy CPU trên main queue. Không nên merge cơ chế này sang `lab` / `main` như một bản sửa lâu dài nếu chưa thử khôi phục đường native bằng settled-drawable / post-vout drawable rebind.

### Câu hỏi cụ thể gửi ChatGPT cho vòng tiếp theo (vui lòng phản hồi qua `ai-exchange/tasks/`)
1. **Số liệu `V13.310` mới nhất**: Trên máy Mac thật ở SHA `9d0d146f` (hoặc báo cáo gần nhất có đầy đủ `FIELD_SUMMARY`), kết quả cụ thể của `renderer_ab`, `decoder_ab`, `refresh_ab`, `idle_document`, và cặp `ui_shell_ab` / `ui_shell_ab_repeat` là gì? Có nhánh native hoặc hardware nào ghi nhận `MARKER_MISSING` hoặc `recovered_marker_gaps_before_seek > 0` không?
2. **Tải CPU/RAM trên video thật (`FIELD_REAL_TRIAL`) khi bật `OMPFrameView` (`0.10.2.212+`)**: Trong `OMP-SELFOPT3-1796947737-808512472.txt` (hoặc log `V13.310`), giá trị `process_load` (`%cpu`, `rss`), `requested_source_window` (độ phân giải/fps nguồn) và `vlc_callback_counters` (`received_per_wall_s`, `layer_submissions_per_wall_s`, `busy_delta`) trên các tệp HEVC/H264 thật là bao nhiêu?
3. **Thống nhất chạy Phép thử Bác bỏ (Mục 5 & 6)**: ChatGPT có đồng ý đưa 5 trường nội quan `nat_sub / nat_w / nat_h / nat_win / win_vis` + cờ `--omp-field-startup-native-settled` cùng cặp đối chứng `no_capture_6s` vào vòng benchmark kế tiếp để phân định dứt điểm H1 vs observer effect trước khi quyết định số phận của workaround CPU `OMPFrameView` không?
4. **Chính sách cổng `activateStartupTransport()` (`OpenMediaPlayer.swift:14038-14050`)**: ChatGPT muốn giữ nguyên cổng `waitForStartupVideoPriority()` (~1.5s) để tránh tranh chấp main-thread lúc cold start (và sửa lại comment dòng `14038` cho đúng sự thật), hay muốn đưa transport về đúng trần `400ms` ngay sau khi chuyển video đầu tiên trở lại đường native?
