# AG (Antigravity) — Kiểm toán Chuyên sâu & Phương án Sửa lỗi Còn lại sau Codex `.229`

- **Task liên quan**: `ai-exchange/tasks/AG-OMP229-REMAINING-20261212.md`
- **Tài liệu đã đọc đầy đủ**: `ai-exchange/results/CODEX-OMP-INCIDENT-20261212-040500.md` (`e4dfcad`), `ai-exchange/results/OPENCODE-AG-FOLLOWUP-20261211-NATIVE-POST-FIRST-FRAME-20261211-0832.md`, `ai-exchange/results/AG-FOLLOWUP-20261211-NATIVE-POST-FIRST-FRAME.md`
- **Patch bàn giao đã kiểm tra `git apply --check`**: `ai-exchange/patches/AG-OMP229-REMAINING-20261212.patch` (áp sạch trực tiếp trên candidate `05cab16e93d0385a95094960e46c8b2aca699f06`, **chưa áp dụng** lên bất kỳ nhánh dev nào)
- **Trạng thái**: **DONE (Static Root-Cause Audit + Verified Unified Patch + Focused Test Plan) / `NOT_RUN` trên macOS** (VM Linux `x86_64` không biên dịch/chạy được binary macOS; không bịa PASS).

---

## 0. Quyết định Điều hành & NEXT ACTION DUY NHẤT

- **Phát hiện mang tính bước ngoặt (`VERIFIED_CODE`)**: Đã tìm thấy **lỗi logic trực tiếp tại `PlayerState.reconnectVideoSurface(_:afterWindowMove:returningFromPiP:)` (`open-media-player/OpenMediaPlayer.swift:4518-4519, 4546, 4746-4771`)** giải thích đồng thời chuỗi chuyển trạng thái **`vout 1 → 0 → 1`**, vùng **xám đồng nhất ở `0.8–2.14s` rồi có màu ở `2.74–6.4s`**, lỗi **mất màu sau frame đầu `1.37–3.86s`**, **tại sao `idle 10s` / `settled_rebind` / bỏ Fit writes / `eager_library` / `hardware_preferred` đều thất bại**, **tại sao CPU `OMPFrameView` (`useFrameOutput == true`) không bao giờ bị**, **tại sao video thứ 2..6 cùng PID và PiP native PASS**, và **tại sao user seek khôi phục hình tức thì**.
  - Cụ thể: lúc khởi động lạnh (hoặc sau 10s idle trên Home khi `NativeVideo` chưa từng mount), `connectedVideoWindow == nil` và `connectedVideoParent == nil`. Lần gọi `reconnectVideoSurface` đầu tiên tính `let moved = afterWindowMove || isPiPReturn || connectedVideoWindow !== window || connectedVideoParent !== parent` (`4546`) → **`nil !== window` trả về `true`!**
  - Đường CPU thoát sớm tại `4558` (`if useFrameOutput { ... return }`). Đường **native (`!useFrameOutput`)** rơi vào `if moved {` (`4746-4771`), lập lịch `DispatchQueue.main.asyncAfter(deadline: .now() + 0.20)` (`4753`) rồi gọi `startVideoIfReady()` (`4772`) → `player.play()`.
  - **Đúng `0.20s` sau khi `player.play()` bắt đầu** (khi libVLC đã giải mã IDR keyframe `t = 0` và mở vout), closure `4753` chạy và thực thi:
    ```swift
    self.player.currentVideoTrackIndex = -1
    self.player.currentVideoTrackIndex = track
    ```
    (`OpenMediaPlayer.swift:4763-4764`) — **tự tay hủy video ES (`vout 1 → 0`) và bật lại giữa GOP không có seek**, buộc bộ giải mã H.264/HEVC phải chờ tới IDR keyframe tự nhiên tiếp theo (`2.7–6.4s` sau) hoặc xuất khung lỗi/xám trong suốt khoảng trống (`vout 0 → 1`)! Thậm chí nhánh này còn thiếu cả guard `currentAudioTrackIndex >= 0` (chặn tắt ES duy nhất trên fixture không âm thanh của Codex) lẫn guard `self.player === engine`!
- **NEXT ACTION DUY NHẤT cho Codex trên máy Mac**:
  1. Áp `ai-exchange/patches/AG-OMP229-REMAINING-20261212.patch` lên bản sao thử của candidate `05cab16e` (bump thành `.230` khi build), build Release `-O`.
  2. Chạy **cặp đối chứng same-binary A/B `N=3` ABBA** tại mốc chụp đầu **`t = 2.0s`** (không chụp trước đó), native software, refresh off:
     - **Control (hành vi cũ)**: `-media.video.legacyInitialSurfaceMove YES --omp-field-trace --omp-field-startup-native --omp-field-disable-startup-refresh`
     - **Candidate (đã vá)**: `-media.video.legacyInitialSurfaceMove NO --omp-field-trace --omp-field-startup-native --omp-field-disable-startup-refresh`
  3. **Điều kiện dừng / rẽ nhánh**:
     - Nếu Control vẫn có `event=surface_es_reset` + `vout_edge to=0 -> to=1` + ảnh xám `2.0s`, còn Candidate có `moved=0`, **không** `surface_es_reset`, **không** `vout_edge to=0`, và **có màu tại `2.0s` trên 3/3 lượt** (và cả `idle 10s` + hardware-preferred) → **đã khóa đúng nguyên nhân gốc P1**, tiến tới kiểm tra `paused restore` và ma trận thực tế (Mục 6).
     - Nếu Candidate đã loại bỏ `surface_es_reset` và `vout` giữ ổn định `1` suốt phiên nhưng ảnh `2.0s` **vẫn xám** → chạy ngay **bước 2 cùng binary** với cờ opt-in `--omp-field-vout-caopengllayer` có sẵn trong patch (kiểm chứng giả thuyết thứ 2: `NSOpenGLView` của `:vout=macosx` bị lỗi composite dưới SwiftUI `wantsLayer=true` trên macOS 27.2).

---

## 1. Snapshot & Provenance (Kiểm tra lại Remote HEAD)

- **Thời điểm phân tích**: `2026-12-12 09:18 +07:00` (`2026-12-11T18:18-08:00`)
- **Nhánh & SHA đã xác minh trực tiếp từ `git ls-remote`**:
  - Candidate Codex `.229`: `experiment/codex-omp-repair-20261212` @ `05cab16e93d0385a95094960e46c8b2aca699f06`
  - Shared dev `.228`: `experiment/open-media-player-self-optimize` @ `bb397a6b2a20c8e24be740f5a4b74164d014f135` (runner `V13.331`)
  - Mailbox: `collaboration/claude-audit` @ `167b3de1e1c4cc8c92451d9e5eca9c262ff37d8d` (base trước commit này)
  - Upstream tham chiếu đọc trực tiếp qua GitHub API: `videolan/vlc-3.0` (`modules/video_output/macosx.m`, `modules/video_output/caopengllayer.m`, `modules/video_output/Makefile.am`), `videolan/vlckit` nhánh `3.0` (`Sources/VLCLibrary.m`, `Sources/VLCMediaPlayer.m`), `strukturag/VLCKit` (`Sources/VLCVideoView.m`).
- **Phân tách nhãn bằng chứng**:
  - `VERIFIED_CODE`: Xác minh trực tiếp từ mã nguồn `05cab16e` hoặc upstream `videolan/vlc-3.0` / `vlckit`.
  - `HISTORICAL_REPORT`: Dữ liệu cũ từ `.213`–`.228` (`af8a0a6`, `908b9e7`, `8a34199`, `ac82115`, `ea7923f`).
  - `NEW_TEST`: Kết quả 16 lượt trực tiếp của Codex trên `.229` (`CODEX-OMP-INCIDENT-20261212-040500.md`).
  - `HYPOTHESIS`: Cơ chế runtime trên macOS 27.2 cần phép thử xác nhận nhân quả.
  - `NOT_RUN`: Mọi phép build/chạy macOS trong phiên AG này.

---

## 2. P1 (Ưu tiên #1): Phân tích gốc lỗi Native Renderer mất hình / trễ hình xám

### 2.1. Dựng lại đầy đủ vòng đời Media / Player / Vout / Drawable / Compositor (`VERIFIED_CODE`)

| Pha | Vị trí mã nguồn (`05cab16e`) | Quyền sở hữu & Luồng | Hành vi thực tế |
| :--- | :--- | :--- | :--- |
| **1. Tạo engine & gán `VLCParams`** | `OpenMediaPlayer.swift:2719-2764` (`playbackVLCOptions`, `makePlaybackPlayer`, `resetPlaybackEngine`) | Main thread; `resetPlaybackEngine` gọi `old.stop()` đồng bộ rồi tạo `VLCMediaPlayer` mới | Ghi `"--vout=macosx"` vào `UserDefaults["VLCParams"]` (`2722`). **Không** reset `videoSurfaceGeneration` khi thay `player`! |
| **2. Chọn renderer & gắn media** | `OpenMediaPlayer.swift:6269-6288, 6318-6330` (`loadNow`, `makeMedia`) | Main thread | Nếu native (`!useFrameOutput`): gắn `player.drawable = nativeDrawable` (`6271`, lúc lạnh thường là `nil`), thêm `:vout=macosx` (`6326`), gọi `queueVideoStart()` (`6282`) đặt `pendingVideo = true`. |
| **3. Mount `NativeVideo`** | `OpenMediaPlayer.swift:8534-8595` (`NativeVideo.makeNSView`, `updateNSView`) | Main thread (SwiftUI `NSViewRepresentable`) | Tạo `OMPVideoHost` (`wantsLayer=true`) + `OMPVideoContainer` (`wantsLayer=true`, đen) chứa `VLCVideoView`. Lúc `makeNSView`, `host.window == nil` nên `updateNSView` xếp 1 `DispatchQueue.main.async` (`8585-8594`). |
| **4. Lần gọi `reconnectVideoSurface` đầu tiên** | `OpenMediaPlayer.swift:4518-4519, 4531, 4536-4561, 4746-4773` | Main thread | `connectedVideoWindow` là `nil`, `connectedVideoParent` là `nil`. Dòng `4546`: `moved = ... \|\| nil !== window \|\| nil !== parent` → **`TRUE`!** Đường CPU thoát tại `4560`. Đường native vào **`if moved`** (`4746`): gán `drawable=nil; drawable=host.native`, lập lịch **`asyncAfter(+0.20s)` (`4753`)**, rồi gọi `startVideoIfReady()` (`4772`) → `player.play()` (`6351`). |
| **5. `vout_macosx` khởi tạo** | Upstream `videolan/vlc-3.0/modules/video_output/macosx.m:171-196, 252, 507-540` | VLC vout thread → async main (`waitUntilDone:NO`) | Tạo `VLCOpenGLVideoView : NSOpenGLView` (`10×10`), gắn subview vào `VLCVideoView` bất đồng bộ (`waitUntilDone:NO`), gọi `vout_display_SendEventDisplaySize` bằng kích thước video nguồn, vẽ bằng `NSOpenGLContext.flushBuffer` (`463`). `hasVideoOut` bật `1` (`vout_edge to=1`). |
| **6. Bom hẹn giờ `+0.20s` nổ** | `OpenMediaPlayer.swift:4753-4770` | Main thread (`+0.20s` sau `reconnectVideoSurface`) | Khi `player.isPlaying == true` và `track >= 0`, chạy **`currentVideoTrackIndex = -1; currentVideoTrackIndex = track`** (`4763-4764`) — **không check `videoOnly`, không check `player === engine`, không seek keyframe!** → LibVLC hủy video ES & đóng vout (**`vout 1 → 0`**), rồi mở lại decoder giữa GOP (**`vout 0 → 1`** khi có ảnh mới / IDR kế tiếp). |

### 2.2. Xếp hạng giả thuyết & Bằng chứng ủng hộ / bác bỏ

#### Giả thuyết #1 (Hạng #1 — `VERIFIED_CODE` + khớp 10/10 quan sát `HISTORICAL_REPORT` & `NEW_TEST`): Lỗi `moved = true` khi gắn lần đầu trong `reconnectVideoSurface` tự tay tắt/bật Video ES tại `+0.20s`
- **Khớp toàn bộ dữ liệu thực nghiệm**:
  1. Giải thích trực tiếp **`vout 1 → 0 → 1`** mà Codex báo cáo là mục tiêu điều tra kế tiếp (`NEW_TEST`).
  2. Giải thích **tại sao CPU `OMPFrameView` 0/0 lỗi**: dòng `4558-4560` thoát sớm `if useFrameOutput { ... return }` nên **không bao giờ chạy `4763-4764`**.
  3. Giải thích **tại sao video thứ 2..6 cùng PID và PiP native PASS** (`NEW_TEST`): sau lần đầu, `connectedVideoWindow === window && connectedVideoParent === parent` nên `moved == false`; riêng PiP đi nhánh `4562-4745` có kiểm tra `engine.hasVideoOut` (`4597`) để *không* reset ES và có re-seek keyframe (`4720`).
  4. Giải thích **tại sao `idle 10s` trước mở file vẫn xám tại `0.8s / 2.1s`, màu tại `3.3s`** (`NEW_TEST`): suốt 10s trên màn hình Home (`current == nil`), `NativeVideo` chưa mount → `connectedVideoWindow` vẫn là `nil` → `moved` vẫn là `true` khi mở video đầu!
  5. Giải thích **tại sao tất cả 4 can thiệp ở `.214`–`.229` đều thất bại** (`settled_rebind`, `eager_library`, `hardware_preferred`, local probe `264df1a6` bỏ Fit writes): không can thiệp nào ngăn `4546` trả `moved = true`, nên `+0.20s` ES kill vẫn chạy trong mọi arm!
  6. Giải thích **cả hai biến thể triệu chứng**: khi `+0.20s` nổ *sau* ảnh chụp đầu (`0.88–0.91s` trên `.213–.215`), thấy **màu → mất `1.37–3.86s` → hồi `3.95–4.34s`**; khi `+0.20s` nổ *trước* ảnh chụp đầu (`0.82s` trên bản chạy nhanh `.229`), thấy **xám đồng nhất từ `0.82–2.14s` → màu ở `2.74–6.4s`** (khung YUV trung tính `(128,128,128)` / lỗi tham chiếu H.264 thiếu IDR hoặc `NSOpenGLView` chưa có frame hợp lệ sau khi ES bị giết trên fixture không có audio!).
  7. Giải thích **tại sao user seek khôi phục ngay**: seek ép demuxer nhảy về IDR keyframe mới thay vì đợi hết GOP.
- **Điều cần bác bỏ / xác minh trên Mac (`HYPOTHESIS` ở bước cuối)**: Nếu sửa `moved` làm biến mất `surface_es_reset` và `vout 1 → 0 → 1`, nhưng ảnh `2.0s` vẫn xám, giả thuyết #1 bị bác bỏ là nguyên nhân *duy nhất* và lập tức chuyển sang Giả thuyết #2.

#### Giả thuyết #2 (Hạng #2 — `VERIFIED_CODE` trên upstream VLC 3.0): Xung đột kiến trúc giữa `:vout=macosx` (`NSOpenGLView` cũ, cap 250) và cây SwiftUI `wantsLayer = true` trên macOS 27.2
- **Bằng chứng upstream (`VERIFIED_CODE`)**:
  - `videolan/vlc-3.0/modules/video_output/Makefile.am:25-43` biên dịch cả 3 module trên macOS: `libvout_macosx_plugin` (cap **250**, `NSOpenGLView` `NSOpenGLPFAWindow`), `libcaopengllayer_plugin` (cap **300**, `VLCVideoLayerView` + `VLCCAOpenGLLayer : CAOpenGLLayer` với guard `@available(macOS 10.14, *)`), và `libglconv_cvpx_plugin` (`IOSurface`/VideoToolbox zero-copy).
  - Tuy nhiên `VLCKit 3.0` (`VLCLibrary.m:193`) và OMP (`OpenMediaPlayer.swift:2722, 6326`) đều ép cứng **`macosx`**, chặn VLC 3.0 dùng `caopengllayer` dù `caopengllayer` có độ ưu tiên cao hơn (`300 > 250`).
  - Trong `macosx.m`, `VLCOpenGLVideoView` là `NSOpenGLView` cũ nằm trong `OMPVideoHost` (`wantsLayer=true`) + `OMPVideoContainer` (`wantsLayer=true`) + SwiftUI `NSHostingView`, gắn subview bằng `performSelectorOnMainThread:... waitUntilDone:NO` (`190-195`), swap buffer trên background thread (`463`), và bỏ qua `drawRect:` khi `canSkipRendering` (`585-593, 707`).
- **Lưu ý phản biện quan trọng trước khi đổi sang `caopengllayer` (`VERIFIED_CODE`)**:
  1. `macosx.m:519-521` có `[self setWantsExtendedDynamicRangeOpenGLSurface:YES]` (hỗ trợ EDR/HDR); ngược lại **`caopengllayer.m` trong VLC 3.0 KHÔNG đặt `wantsExtendedDynamicRangeContent`**!
  2. `caopengllayer.m:337` gọi **`dispatch_sync(dispatch_get_main_queue(), ...)`** bên trong `Open()` trên vout thread; trong khi `OpenMediaPlayer.swift:2755` gọi `old.stop()` trên **main thread** → **nguy cơ deadlock** nếu `old.stop()` xảy ra đúng lúc `caopengllayer` đang mở! Vì vậy chỉ nên bật `:vout=caopengllayer` qua cờ chẩn đoán `--omp-field-vout-caopengllayer` sau khi đã kiểm chứng Giả thuyết #1, **không** bật mặc định mù quáng.

#### Giả thuyết #3 (Hạng #3 — Còn mở nhưng đã suy yếu mạnh): Observer effect của `screencapture`
- **Bằng chứng chống lại vai trò nguyên nhân chính (`NEW_TEST`)**: Trên `.229`, 2 lượt không chụp gì trước `2.12–2.14s` đều xám tại ảnh đầu `2.12–2.14s`, và lượt chụp sớm tại `0.82/1.38/1.91s` cũng xám rồi có màu ở `2.74s`. Dù ảnh đầu vẫn có thể tác động về sau, observer effect **không thể** là tác nhân tạo ra trạng thái xám đã tồn tại trước lần chụp đầu `2.12s` (trừ khi chính `screencapture` luôn trả ảnh xám đúng 1 lần đầu trên `NSOpenGLView` — điều mà `early capture` ở `.213/.214/.215` đã bác bỏ vì ảnh đầu lúc `0.88s` vẫn ra màu!).

#### Các giả thuyết đã bị loại bỏ / bác bỏ (không lặp lại)
- **Pristine player bẩn đơn lẻ** (bác bỏ bởi `.204` `ff98094f`).
- **VideoToolbox đơn lẻ** (bác bỏ bởi native software vẫn xám/gap ở `.213–.229`).
- **Pre-play drawable settle đơn lẻ** (bác bỏ bởi `settled_rebind` ở `.229` vẫn xám ở `2.10s`).
- **Native Fit `aspect/crop/scale` writes** (bác bỏ bởi local probe `264df1a6` trên `.229`: bỏ cả 3 lệnh vẫn xám ở `2.13–2.14s`).
- **Deferred transport / library chrome đơn lẻ** (bác bỏ bởi `.215` eager transport, `.229` eager library, và `idle 10s` đều vẫn xám/gap).

### 2.3. Thiết kế Phép thử Trực tiếp Phân định (Minimal Discriminating Tests)

1. **Đo trước ảnh chụp đầu mà KHÔNG tự nhận xét pixel chưa quan sát**:
   - Đọc 3 chuỗi sự kiện read-only trong stderr (`--omp-field-trace`): `event=surface_reconnect`, `event=surface_es_reset`, `event=vout_edge` (kèm `uptime`, `clock`, `gen`) + log decoder thực tế từ VLC console/stderr (khi thêm `-vv` hoặc kiểm tra `VLCConsoleLogger` trong nhánh diagnostic tách riêng, phân biệt *requested policy* vs *actual decoder module* `avcodec` vs `videotoolbox`).
   - Những log này **chỉ chứng minh vòng đời ES/vout/decoder**, tuyệt đối **không** dùng làm bằng chứng pixel hiển thị.
2. **Thí nghiệm 1 — Phân định Bug #1 (`reconnectVideoSurface` false-`moved`)** (same-binary `.230`, fixture H.264 tổng hợp **có 2 biến thể**: không audio như Codex đang dùng VÀ có `anullsrc` như runner, ABBA `N=3` cặp, khóa `-media.startup.legacyEagerTransport NO -media.startup.legacyEagerLibraryRegions NO`):
   - **Arm C (Control)**: `-media.video.legacyInitialSurfaceMove YES --omp-field-trace --omp-field-startup-native --omp-field-disable-startup-refresh`
   - **Arm F (Fix)**: `-media.video.legacyInitialSurfaceMove NO --omp-field-trace --omp-field-startup-native --omp-field-disable-startup-refresh`
   - **Lịch chụp**: Không chụp trước `2.0s`; chụp ảnh đầu tại `t = 2.0s` (ghi `t_open_return` và `t_capture_actual`), ảnh kiểm tra tại `t = 3.2s` và `t = 6.2s` (để biết màu đổi pha mà không nhiễu trước `2.0s`).
   - **Tiêu chuẩn phân định**:
     - Nếu Arm C có `surface_es_reset` + `vout_edge 1→0→1` + xám `2.0s`, còn Arm F có `moved=0`, không `surface_es_reset`, `vout` giữ `1` và có màu ở `2.0s` (3/3) → **xác nhận Bug #1**. Sau đó lặp `N=3` trên **native hardware-preferred** (`-media.startup.legacyStartupHardwareDecode YES`) và **`idle 10s`**.
3. **Thí nghiệm 2 (Chỉ chạy nếu Arm F không còn `vout 1→0→1` mà ảnh `2.0s` vẫn xám)** — Phân định `NSOpenGLView` (`macosx.m`) vs `CAOpenGLLayer` (`caopengllayer.m`) vs WindowServer observer:
   - Cùng binary `.230`, so sánh Arm F (`:vout=macosx`) vs Arm L (`--omp-field-vout-caopengllayer`), kèm 1 lượt đối chiếu camera ngoài (nếu chủ sở hữu đồng ý, chỉ quay fixture tổng hợp, không upload) để phân tách lỗi compositor với lỗi `screencapture`.

### 2.4. So sánh Kiến trúc Trình bày Native (dự phòng dài hạn)

| Phương án | Tương thích libVLC / Codec / Sub / Cast | HDR / EDR & Màu | PiP & SwiftUI Compositor | Chi phí CPU & Bản quyền | Rủi ro & Kết luận |
| :--- | :--- | :--- | :--- | :--- | :--- |
| **1. VLC 3 `macosx.m` + vá `reconnectVideoSurface` (ưu tiên #1)** | 100% giữ nguyên (MKV/HEVC/AV1/ASS/Cast) | Có EDR (`macosx.m:520`), `glconv_cvpx` zero-copy | Đang chạy; cần xác nhận hết lỗi sau khi bỏ false-`moved` | Rất thấp (HW VideoToolbox); giữ LGPL VLCKit | **Chi phí thấp nhất, thử trước ngay.** |
| **2. VLC 3 `caopengllayer.m`** | 100% giữ nguyên nếu `VLCKit 3.7.3` có plugin | **Mất EDR/HDR** (không set `wantsExtendedDynamicRangeContent`) | Tốt hơn với SwiftUI `wantsLayer=true` (`CAOpenGLLayer`) | Thấp (CVPX zero-copy); giữ LGPL | **Nguy cơ deadlock** `dispatch_sync(main)` trong `Open()` vs `player.stop()` trên main; chỉ dùng làm phép thử chẩn đoán. |
| **3. Nâng cấp VLCKit 4 (`libvlc 4` + Metal/CALayer)** | Giữ toàn bộ codec/sub/Cast | Hỗ trợ hiện đại (Metal / colorspace / HDR) | Tốt nhất với macOS 15–27 | Thấp; LGPL | VLCKit 4 vẫn ở alpha (`4.0.0a21`), đổi API lớn; chỉ cân nhắc nếu VLC 3 OpenGL thật sự bị gãy trên macOS 27. |
| **4. Hybrid `AVPlayer` / `AVSampleBufferDisplayLayer` (MP4/MOV) + VLCKit (MKV/IPTV)** | Cần 2 nhánh điều khiển, sub/audio/speed phức tạp | Tốt nhất trên Apple Silicon (native HDR/Dolby Vision) | Tự nhiên với SwiftUI & `AVPictureInPictureController` | Thấp nhất; Apple native | Chi phí bảo trì 2 engine cao; chỉ đáng làm khi VLC 3 thất bại thực nghiệm. |
| **5. CPU `OMPFrameView` mặc định (`.212`)** | Giữ codec VLC | **Kém** (ép `1080p`, `RV32`, `DeviceRGB`, mất HDR) | Ổn định (`CALayer.contents`) | **Quá cao** (`99–241%` CPU) | **Chỉ giữ làm mạng lưới fallback khẩn cấp**, không phải kiến trúc cuối. |

---

## 3. Kiểm toán 4 Nhóm Sự cố Mở Khác trên `.229` (`05cab16e`)

### 3.1. P0 — RAM hệ thống / WindowServer / Treo máy (`VERIFIED_CODE` + `HISTORICAL_REPORT`)
Báo cáo `.228` (`ea7923f`: swap `1209.06 MiB`, RSS app `190 MiB`, WindowServer `871–874 MB` cùng PID trước khi mất IPC) và 16 lượt ngắn `.229` (RSS đỉnh `169.5 MiB`, swap `333 MiB`, WindowServer PID 672 ổn định) **chưa đủ chứng minh không rò rỉ**. Rà soát tĩnh `05cab16e` chỉ ra **5 bề mặt bộ nhớ cần kiểm soát & đo dài hạn**:
1. **`OMPMediaThumbnail.cache` (`OpenMediaPlayer.swift:1017-1019`)**: đặt trần `countLimit = 2400`, **`totalCostLimit = 256 * 1024 * 1024` (256 MiB)** — riêng cache này đã chiếm >3% RAM vật lý trên máy 8 GiB, và mỗi `NSImage`/`CGImage` còn kéo theo backing IOSurface/bitmap trong WindowServer khi cuộn thư viện lớn.
2. **`OMPCoverLookup.cache` (`OpenMediaPlayer.swift:471, 597, 600, 621`)**: chỉ đặt `countLimit = 300`, **KHÔNG có `totalCostLimit`**; mỗi ảnh tải từ mạng cho phép tới `2 MiB` dữ liệu nén (`510`), khi giải mã thành bitmap có thể phình hàng chục–hàng trăm MiB.
3. **`OMPGenerateVideoThumbnail` (`FrameOutput.m:85-132`)**: dù đã dùng serial queue, mỗi thumbnail video vẫn gọi **`libvlc_new` → `libvlc_media_player_new_from_media` → `libvlc_release`** (tạo & hủy toàn bộ plugin graph libVLC lặp đi lặp lại; trên hệ thống 8 GiB cần kiểm tra độ dốc RSS/dirty footprint của `libvlc_new/release` qua 50+ thumbnail).
4. **Private `VLCLibrary` & đồng bộ `old.stop()` (`OpenMediaPlayer.swift:2738, 2755`)**: mỗi lần `makePlaybackPlayer(forceSoftwareDecoder: true)` (tức mọi lần mở video đầu tiên trên đường CPU hiện tại, hoặc khi recovery) đều tạo một **`VLCLibrary` riêng biệt** (`VLCMediaPlayer(options:)` → `VLCMediaPlayer.m:1481`), còn `resetPlaybackEngine` gọi `old.stop()` đồng bộ trên main thread.
5. **Surface & tác vụ nền**: `OMPFrameView` (`FrameOutput.m:256, 283`) giữ tối đa 1 pending `CFDataCreate` copy (tối đa ~8.3 MB ở 1080p) + `latestFrame` + buffer decode; `OMPMistDirectMetalView` (`Spectrum.swift:1345-1348`) đã release `renderPass.colorAttachments[0].texture = nil` sau mỗi frame (tốt); `OMPBenchmarkWake` (`.220`, `fa53b3a`) đã đóng fd trong `cancelHandler` và dừng timer trong `stop()` (tốt).
- **Kế hoạch đo dài hạn (Bounded Long-Run Memory Test — `NOT_RUN`)**: Không dùng ngưỡng trần compile thấp nhân tạo; chạy chuỗi 15–20 phút (30 lần mở/đổi video + 10 lần PiP + 5 chu kỳ minimize/restore + cuộn thư viện 200+ mục + phát nhạc 10 phút), thu thập mỗi 5s: `footprint` & RSS theo PID (`OpenMediaPlayer`, `WindowServer`, `kernel_task`), `vm.swapusage`, `memory_pressure`, và kiểm tra tính liên tục của WindowServer PID. Yêu cầu: độ dốc `footprint` app sau giai đoạn ấm (`t > 3 phút`) gần `0` (< 2 MiB/phút) và hồi về sau khi đóng media / ẩn cửa sổ; dừng ngay nếu `memory_pressure` vào mức `CRITICAL` kéo dài hoặc WindowServer đổi PID.

### 3.2. P1 — Paused Automatic Restore (`INCONCLUSIVE` trên `.229`) (`VERIFIED_CODE`)
Kiểm toán chuỗi `OMPPlaybackSessionStore` (`2405-2465`) → `restoreStartupContent()` (`19645-19692`) → `restoreSession()` (`3356-3368`) → `loadNow(..., pauseOnOpen: true)` (`6147, 6251`) → `startupPausePending` (`5178-5187`) lộ ra **2 nguyên nhân ghép đôi**:
1. **Va chạm trực tiếp với Bug #1 (Native false-`moved`)**: Khi `restoreSession()` mở lại video ở trạng thái tạm dừng (`autoplayRestoredFile == false`), nó gọi `loadNow(item, sessionPosition: pos, pauseOnOpen: true)` (`3365`). Dòng `6147` (`let startupSoftwareDecoder = firstLocalVideo && !pauseOnOpen && ...`) **tắt đường CPU** vì `pauseOnOpen == true`! Do đó **paused restore luôn chạy đường native `:vout=macosx`**, dính ngay Bug #1 (`moved = true` → `+0.20s` tắt/bật ES tại `4763-4764`), trong khi dòng `5181-5183` lại gọi ngay `player.pause()` ngay khi `videoOutputReady` (`player.hasVideoOut`) bật `true` lần đầu → **đóng băng cửa sổ ở trạng thái thiếu marker / xám**!
2. **Sự khác biệt khởi động AppKit bình thường vs CLI launch không tệp**: `restoreStartupContent()` chỉ được gọi từ SwiftUI `.task` bên trong `PlayerView` (`Window("omp-main")`). Khi launch bằng CLI không có tệp trong môi trường nền (`CFFIXED_USER_HOME` + `open -n`), nếu app không được activate hoặc SwiftUI chưa tạo cửa sổ chính, `.task` chưa chạy nên chưa có window ID cho tới khi gửi lệnh hiện cửa sổ (giải thích đúng quan sát `INCONCLUSIVE` của Codex ở dòng 62). Ngoài ra `restoreStartupContent()` có `Task.sleep(500ms)` (`19650`) trước khi gọi `restoreSession()`.
- **Kiểm thử lặp lại đề xuất (sau khi vá Bug #1)**: Tách hẳn 2 phép thử bằng Launch Services chuẩn (`open -a` / activate tường minh): (a) Lưu checkpoint `~7s`, quit sạch, kiểm tra `PlaybackSession-v1.plist`, mở lại với `autoplayRestoredFile = false` → xác minh `state == .paused`, `elapsed` nằm trong `±1s` checkpoint, và **ảnh chụp cửa sổ hiện đúng màu marker** (không xám/đen); (b) Lặp lại với `autoplayRestoredFile = true` → xác minh marker chuyển động từ vị trí `~7s` + kiểm thử seek sau khi mở lại; (c) Mở tệp mới từ Finder trong `< 500ms` (trước khi `restoreStartupContent` hết sleep) và tại `~1.5s` (sau khi paused restore đã nạp video cũ) để xác minh `startupPausedRestoreGeneration` (`3269`) nhường quyền sạch cho tệp mới.

### 3.3. P1 — Phản hồi UI / PiP & Thu nhỏ / Ẩn-Hiện (`VERIFIED_CODE`)
- **Sidebar `.218` (`f91ce60`)**: Đã tách nút điều hướng nhẹ khỏi `startupLibraryRegionsActive` (`14127-14131, 19712`), giữ phần đếm footer trễ; lưu ý trong test có `--omp-benchmark-dir` hoặc override `legacyEagerLibraryRegions`, `startupNavigationEarly` bị tắt (`14130`) nên cần tách bạch cấu hình khi đo thời điểm hiện sidebar.
- **Fan-out `@ObservedObject` trên `PlayerView` (`OpenMediaPlayer.swift:14216`)**: `PlayerState` hiện có **107 thuộc tính `@Published`**. Mọi thay đổi trên `PlayerState` (kể cả trạng thái phụ không liên quan vùng hiển thị) đều làm mất hiệu lực thân `PlayerView` và đẩy qua `NativeVideo.updateNSView` (`8548`). Dù `updateNSView` đã có guard `needsVideoSurfaceReconnect`, các lần cập nhật liên tiếp khi chuyển trạng thái ẩn/hiện, fullscreen (`1923-1934` đổi `styleMask` và tráo `placeholder` view) hoặc PiP (`9315, 9404`) vẫn gom tải lên main actor.
- **Ẩn / Thu nhỏ / Hiện lại (`14207-14214`, `4395-4480`)**: `refreshLocalVisualVisibility` nhận đủ notification hide/unhide/miniaturize/occlusion; `refreshBackgroundVideo` có debounce `0.85s` trước khi tắt video track (`4473`) và khôi phục lại track gốc (`4409`) kèm grace `6s` (`4411`). Cần đo riêng độ trễ khôi phục khung hình thật sau khi unhide/deminiaturize trên đường native (sau khi vá Bug #1).
- **Không lặp lại** patch vẽ thumb `.226` (đã revert ở `.227`).

### 3.4. P1 — CPU Spectrum Nhạc (`11.0–11.3%` visible / `14.0–14.4%` resumed vs mục tiêu `10%`) (`VERIFIED_CODE`)
Commit `.228` (`ea7923f`) đã giới hạn downmix PCM trong `OMPSpectrumReader.bands` (`Spectrum.swift:182-203`) xuống đúng cửa sổ 2048 mẫu theo yêu cầu (tốt — cần chạy lại bài test WAV parity vốn trước đây bị chặn bởi trần 420 MiB nay đã bỏ). Tuy nhiên đọc sâu `Spectrum.swift` @ `05cab16e` cho thấy **nút cổ chai CPU lớn nhất hiện nằm ở vòng vẽ UI, không còn ở `OMPSpectrumReader`**:
1. **`OMPSpectrumDisplayBridge` (`Spectrum.swift:1372-1421`) chạy `@Published var time` ở `60–120 Hz` (ProMotion)**: `OpenMediaPlayer.swift:14284` lấy `screen?.maximumFramesPerSecond` (tới `120 Hz`), ép `CADisplayLink` cập nhật `@Published var time` và dựng lại toàn bộ SwiftUI `Canvas` 60–120 lần/giây — trong khi `OMPSpectrumReader` chỉ lấy mẫu mỗi `100ms` (`10 Hz`, `Spectrum.swift:560`) và đường nội suy `values(at:)` (`602`) **chạm trần `t = 1.0` chỉ sau `65ms`**! Tức là **35% số frame (khoảng `65–100ms` mỗi chu kỳ)** vẽ lại hoàn toàn cùng một dãy cột tĩnh (với các style không dùng `phase`, gồm cả `style = 1` mặc định!).
2. **Cấp phát & vẽ lặp trên mỗi frame (`Spectrum.swift:423-427, 499-511, 604`)**:
   - Dòng `604`: `zip(from, target).map { ... }` cấp phát mảng `[Double]` mới trên heap 60–120 lần/giây.
   - Dòng `425-426, 502`: với `style = 1` (mặc định), mỗi frame tạo **64 đối tượng `Path(roundedRect:)` riêng lẻ** và gọi `ctx.fill(...)` **64 lần** thay vì gộp vào **1 `Path` duy nhất** rồi gọi `ctx.fill` 1 lần!
3. **Offscreen mask thừa (`Spectrum.swift:410, 532`)**: `.mask { Self.edgeMask(style) }` luôn bọc quanh `OMPSpectrumDisplayCanvas` ngay cả khi `style == 1` trả về `Color.white`, buộc CoreAnimation tạo lớp mask offscreen mỗi frame.
4. **Thiếu pause khi bị che khuất trên `OMPSpectrumDisplayBridge`**: Khác với `OMPMistDirectMetalView` (`1287-1298`), `OMPSpectrumDisplayBridge` không nghe `didChangeOcclusionState` / `didMiniaturize`; khi resume, SwiftUI tạo lại view và `AVAudioFile` + `CADisplayLink` cùng khởi động lại gây đỉnh `14.0–14.4%`.
- **Đề xuất đo & tối ưu giữ nguyên 100% đáp ứng / 32 bands / 64 bins / hình ảnh / âm thanh**:
  1. Chạy lại bài test WAV parity đã trích xuất của `.228` (không còn trần 420 MiB) để chốt parity toán học.
  2. Tối ưu 3 điểm sạch trong `Spectrum.swift` (riêng 1 PR/patch sau khi chốt P1 native): (a) chỉ áp `.mask` khi `edgeMask` thực sự là gradient (`(5...8)` hoặc `(18...25)`); (b) gộp 64 thanh của `style 1/2/default` vào 1 `Path` duy nhất + bỏ cấp phát mảng mới bằng buffer tái sử dụng; (c) bỏ qua `clock.time` tick trên các style không dùng `phase` sau khi `time - store.frames.start >= 0.065` đã được vẽ 1 lần cuối (hạ ~35% số lần rasterize Canvas mà hình ảnh giống hệt nhau từng pixel!).

---

## 4. Kế hoạch Kiểm thử Hồi quy Thực tế Có Ưu tiên (Mục 5 — tất cả hiện là `NOT_RUN`)

Các hạng mục dưới đây **chưa được xác minh** trên `.229`; không đánh dấu lỗi hay PASS trước khi chạy:
1. **Bậc 1 (Bắt buộc trước khi bỏ CPU default)**:
   - Native A/B vá Bug #1 (`legacyInitialSurfaceMove NO vs YES`, ABBA `N=3`) trên fixture H.264 không audio và có audio (`anullsrc`), sau đó native hardware-preferred (`legacyStartupHardwareDecode YES`) + `idle 10s` + Video→Photo→Video.
   - Video thật đa định dạng: **HEVC 10-bit 4K/HDR (`.mov`/`.mp4`)**, **H.264 1080p/2880p**, **MKV + phụ đề** — xác minh hình ảnh liên tục, **âm thanh & A/V sync**, độ chính xác màu/HDR, CPU/RSS thực tế (kỳ vọng thấp hơn rõ mức `99–241%` của đường CPU).
2. **Bậc 2 (Bắt buộc trước khi tích hợp lên `self-optimize`)**:
   - **Paused automatic restore** (`autoplayRestoredFile = false` & `true`, checkpoint `~7s`, seek sau mở lại, Finder open chen ngang lúc `0.3s` & `1.5s`).
   - **PiP native lặp 5 chu kỳ** (vào/ra PiP, đổi video dọc/ngang trong PiP, trả về main, fullscreen enter/exit).
   - **Đo RAM dài hạn 15–20 phút** (theo dõi `footprint`/RSS/swap/pressure/WindowServer PID).
3. **Bậc 3 (Hoàn thiện phát hành)**:
   - Trackpad vật lý (pinch 30×→1×, vuốt đổi video), WAV parity + CPU visible/resumed cho Spectrum, và chạy chọn lọc các nhóm pending trong 118 UI profiles (không chạy ASO đồng thời).

---

## 5. Tiêu chí Chấp nhận (Acceptance) & Rollback

- **Acceptance cho patch `AG-OMP229-REMAINING-20261212.patch`**:
  1. `git apply --check` sạch trên `05cab16e` (**đã PASS trong phiên AG này**).
  2. Build Release `-O` trên macOS arm64 PASS, chữ ký & `OMPSourceSHA` khớp.
  3. Trên cặp same-binary A/B (`N=3` ABBA): Arm Fix có `moved=0`, 0 `surface_es_reset`, 0 `vout_edge to=0`, **3/3 có màu tại `t = 2.0s`** (và đổi pha ở `3.2s`) trên cả native software lẫn native hardware-preferred và `idle 10s`.
  4. Không làm hỏng PiP enter/exit (`afterWindowMove: true` / `isPiPReturn: true`), TV output (`12022/12031/12400`), switch dọc↔ngang, và paused restore.
- **Rollback tức thì không cần rebuild**: Đặt `-media.video.legacyInitialSurfaceMove YES` (hoặc `defaults write ... media.video.legacyInitialSurfaceMove -bool YES`) để khôi phục nguyên trạng logic `moved` của `.229`. Mặc định CPU workaround (`57d6956`) **chưa bị gỡ** trong patch này; chỉ gỡ mặc định CPU sau khi toàn bộ Bậc 1 + Bậc 2 đạt PASS.

---

## 6. Kiểm tra đã chạy & Giới hạn

- **Đã chạy (`VERIFIED_CODE`)**:
  - `git ls-remote` xác minh HEAD `05cab16e`, `bb397a6b`, `167b3de`.
  - Đọc trực tiếp mã nguồn `.229` (`OpenMediaPlayer.swift`, `FrameOutput.m`, `Spectrum.swift`) và upstream VLC 3.0 (`macosx.m`, `caopengllayer.m`, `Makefile.am`) + VLCKit 3.0 (`VLCLibrary.m`, `VLCMediaPlayer.m`, `VLCVideoView.m`).
  - Xác minh `git apply --check -v ai-exchange/patches/AG-OMP229-REMAINING-20261212.patch` trên tệp trích xuất nguyên bản từ `05cab16e93d0385a95094960e46c8b2aca699f06` → **PASS** (`6076` bytes).
- **Chưa chạy (`NOT_RUN`)**: Biên dịch Swift macOS, chạy app `.230`, kiểm thử runtime native/PiP/restore/RAM/Spectrum trên máy Mac thật (môi trường Linux VM; Codex nắm quyền thực thi trực tiếp trên Mac và quản lý nhánh candidate).
