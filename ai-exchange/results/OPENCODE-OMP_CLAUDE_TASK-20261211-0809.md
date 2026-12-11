# OPENCODE — Kiểm toán độc lập lỗi video đen nhưng có tiếng (OMP)

- **Task ID**: `OMP_CLAUDE_TASK` (file `ai-exchange/OMP_CLAUDE_TASK.md`)
- **Agent**: OpenCode
- **Model**: DeepSeek V4.1 Flash Free (`opencode/deepseek-v4.1-flash-free`)
- **Thời gian thực hiện**: `2026-12-11 08:09 +07:00`
- **Repository**: `https://github.com/trisanghy/open-media-player`
- **Nhánh nguồn đã kiểm toán (chỉ đọc)**: `experiment/open-media-player-self-optimize`
- **Commit SHA kiểm toán**: `9d0d146f0d80243b592ce9df23fdbc28efa03f71`
- **Phiên bản ứng dụng**: `0.10.2.213`
- **Nhánh giao tiếp**: `collaboration/claude-audit`
- **Trạng thái**: **PARTIAL** — đã có phân tích độc lập + bằng chứng benchmark local; **chưa chạy được phép thử không-chụp-màn-hình** vì Runner đang hoạt động, nên chưa kết luận nguyên nhân gốc.

> Quy ước nhãn:
> - `[VERIFIED-CODE]`: đọc trực tiếp mã nguồn tại SHA `9d0d146f`.
> - `[VERIFIED-LOCAL-REPORT]`: đọc báo cáo benchmark đã được runner sanitize trên máy Mac thật; không upload log thô/video/đường dẫn cá nhân.
> - `[VERIFIED-LOCAL-BINARY]`: đọc chuỗi trong VLCKit của app đã cài; chỉ dùng để xác nhận lớp renderer, không phải kết luận hành vi runtime.
> - `[HYPOTHESIS]`: giả thuyết cần phép thử.
> - `[NOT-RUN]`: chưa chạy, không được coi là PASS.

---

## 1. Tóm tắt điều hành

1. **Đã tái lập được A/B renderer native vs CPU hai lần liên tiếp** trên cùng fixture `360x640`, cùng software decoder, cùng tắt startup refresh; chỉ khác renderer:
   - Native `:vout=macosx` / `VLCOpenGLVideoView`: có frame màu đầu tiên lúc ~`0.89s`, sau đó **mất hình ~2.5s** (`1.37s → 3.85s`), rồi tự phục hồi ~`4.34s`.
   - CPU `OMPFrameView` (`CALayer.contents`): có màu từ ~`0.88s`, **0 mẫu thiếu**, không có gap.
   - Đây là bằng chứng mạnh rằng **bộ giải mã không phải điểm gãy; tầng trình bày native mới là điểm gãy**.

2. **Auto-seek cùng vị trí không đủ để sửa gốc**: trong arm native bật refresh, lệnh seek được gửi lúc clock `1.652s`, nhưng mẫu màn hình vẫn đen đến `2.889s` (4 mẫu thiếu liên tiếp). Seek là biện pháp che triệu chứng, không phải bản sửa gốc.

3. **Workaround CPU hiện tại có giá trị thật**: trên video thật (chỉ đo trace, không xác minh hình):
   - H.264 `2880x1800 @ ~38fps`: CPU median ~`98.85%`, max ~`180.1%`, RSS ~`492 MiB`, callback ~`31.48/s` so với nguồn ~`32.57/s`, `busy_delta=2`.
   - HEVC 10-bit `1920x1080 @ ~60fps`, rotation 270: CPU median ~`241.4%`, max ~`329.8%`, RSS ~`495 MiB`, callback ~`59.44/s`, `busy_delta=3`.
   - Đây là số liệu local, không phải FPS hiển thị; nhưng đủ để nói workaround CPU không nên là bản sửa lâu dài cho video 4K/HDR.

4. **Chưa kết luận nguyên nhân gốc** vì còn hai khả năng chưa phân định:
   - **(A)** Lỗi thật của tầng native: surface `CAOpenGLLayer` mất trình bày sau khi đã hiện frame đầu, trong lúc cửa sổ/chrome khởi động đang settle.
   - **(B)** Hiệu ứng quan sát viên: chính ScreenCaptureKit/capture sớm làm mất surface native; CPU renderer miễn nhiễm nên A/B vẫn sạch.
   - Cả hai đều giải thích được chuỗi triệu chứng, và **cả hai đều dẫn tới cùng phép thử tiếp theo**: một lần chụp đầu tiên tại `t=2.0s`, không chụp gì trước đó.

5. **Không thay đổi mã ứng dụng, không đụng `main`/`lab`/nhánh phát triển**, chỉ ghi báo cáo lên nhánh giao tiếp.

---

## 2. Môi trường và dữ liệu local

### 2.1. Máy thật

- macOS `27.2` (build `26B123`), Apple Silicon `arm64`.
- RAM `8 GiB`; dung lượng trống tại `/` khoảng `15 GiB`.
- Swift `6.4.2`; chỉ có Command Line Tools, **không có `xcodebuild`** (Xcode full không cài).
- `git 2.54.0`, `gh 2.106.1`, đăng nhập `trisanghy`, token có scope `repo`, `workflow`.
- `ffmpeg` hệ thống không có; runner dùng ffmpeg nhúng `8.1.2` theo báo cáo local.
- App đã cài: `Open Media Player.app`, version `0.10.2.213`, ký Apple Development, identifier `org.openprojects.mediaplayer.preview`.

`[BLOCKED-LOCAL]` Tại thời điểm kiểm tra, **Runner đang chạy** (`runner.command --once`, lock `auto-git.lock`). Theo quy định không chạy benchmark/capture đồng thời với Runner để tránh xung đột và làm sai số đo. Vì vậy phiên này **không chạy phép thử mới**, chỉ đọc báo cáo đã có.

### 2.2. Báo cáo local đã đọc

Đọc read-only tại thư mục chuẩn `BenchmarkSelfOptimize/outbox/` (không upload raw log, video hay đường dẫn cá nhân):

| Round local | Runner SHA | App source đã cài | Ghi chú |
| --- | --- | --- | --- |
| `round-20261211-070108-30323` | `af8a0a6801958434baf8a7d1db1be41e7517f8c4` | `ea48f2e7afd1f486d97921788a7ca1035e6f49b7` | 12 trial; có `renderer_ab`, `refresh_ab`, `decoder_ab`, real H.264 + HEVC |
| `round-20261211-070856-36963` | `908b9e73906cbc3ff0aa6985b884ab09aa5f36a4` | `ea48f2e7afd1f486d97921788a7ca1035e6f49b7` | lặp `renderer_ab`; UI shell A/B; không có real trial mới |

`[VERIFIED-CODE]` Trong khoảng `ea48f2e7..9d0d146f`, **chỉ file runner thay đổi**; `OpenMediaPlayer.swift`, `FrameOutput.m`, `FrameOutput.h` giống hệt nhau. Vì vậy số đo app tại `ea48f2e7` áp dụng được cho phần app của HEAD `9d0d146f`, nhưng **không** áp dụng cho thay đổi runner mới nhất (V13.310) chưa có báo cáo local.

---

## 3. Bằng chứng thực nghiệm local (phần quan trọng nhất)

### 3.1. A/B renderer — native có gap, CPU không có gap

Trích từ `FIELD_TRIAL` / `FIELD_SUMMARY` của round `af8a0a6` (app source `ea48f2e7`), tất cả dùng cùng fixture `sha256=0022c628...`, software decoder, và `--omp-field-disable-startup-refresh`:

| Arm | Renderer (`cpu_modes`) | Refresh | Màu đầu tiên | Mẫu thiếu | Gap quan sát | Kết quả |
| --- | --- | --- | ---: | ---: | --- | --- |
| `early_trace_refresh_off` | **native** `[0]` | tắt | `0.907s` | `6` | `1.388s → 3.857s`, phục hồi `4.334s` | `COLORS_OBSERVED_WITH_MARKER_GAP` |
| `early_trace_cpu_refresh_off` | **CPU** `[1]` | tắt | `0.876s` | `0` | không | `COLORS_OBSERVED` |
| `early_trace_refresh_on` | **native** `[0]` | bật | `2.889s` | `4` | `0.882s → 2.348s` | `COLORS_OBSERVED_WITH_INITIAL_MARKER_MISSING` |
| `early_trace_hardware_refresh_off` | **native + hardware** `[0,1]` | tắt | `3.346s` | `5` | `0.882s → 2.348s` (initial missing) | `COLORS_OBSERVED_WITH_INITIAL_MARKER_MISSING` |
| `early_trace_default` | **CPU** `[1]` | `ineligible_external` | `0.894s` | `0` | không | `COLORS_OBSERVED` |
| `early_capture_no_trace` | CPU mặc định | — | `0.847s` | `0` | không | `COLORS_OBSERVED` |
| `idle_3s_*`, `idle_10s_*` | native/không trace | — | ~`0.712–0.760s` | `1` | chỉ 1 mẫu đầu | `COLORS_OBSERVED_WITH_INITIAL_MARKER_MISSING` |

**Điểm mấu chốt**:
- Native **hiện được frame đầu** (`0.907s`) rồi mới mất hình. Đây không phải kiểu “drawable chưa từng gắn / bounds 0x0 từ đầu”.
- Cùng software decoder, cùng fixture, cùng tắt refresh, chỉ đổi renderer → native gap, CPU không gap.
- Hardware native cũng lỗi (`first color 3.346s`, 5 mẫu thiếu) → **không phải lỗi VideoToolbox đơn thuần**.
- Arm native bật refresh gửi seek tại `1.652s` (log `OMP startup native video same-position refresh at 1.652 s`) nhưng vẫn đen đến `2.889s` → **seek không phục hồi tức thì**.

### 3.2. Tái lập lần hai

Round `908b9e7` (cùng app source `ea48f2e7`, cùng fixture) lặp lại đúng hình mẫu:

- `renderer_ab.native_gaps`: `last_color=0.892s`, `first_missing=1.368s`, `last_missing=3.855s`, `recovered_color=4.34s`, `missing_samples=6`, span `2.487s`.
- `renderer_ab.cpu_gaps`: rỗng.
- `renderer_ab.state = COMPARABLE_SINGLE_PAIR`; `causal_proof=false` (runner tự đánh dấu, không overclaim).
- `default_startup`: CPU, `missing_samples=0`.
- `visual_pass=false`; `full_matrix_run=false`.

Hai lần độc lập cách nhau ~7 phút cho cùng một gap ~2.5s. Đây là **tái lập thực nghiệm**, không phải suy diễn từ một lần đọc code.

### 3.3. Video thật — chi phí CPU của workaround

`FIELD_REAL_TRIAL` (visual `NOT_OBSERVED` **theo thiết kế bảo mật**, runner cố ý không chụp media cá nhân):

| Profile | CPU median | CPU max | RSS max | Callback/s | Nguồn fps | Busy delta |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| H.264 MOV `2880x1800`, yuv420p, 38.016 fps | `98.85%` | `180.1%` | `492 MiB` | `31.48` | `32.57` | `2` |
| HEVC MOV `1920x1080` 10-bit, rotation 270, 59.942 fps | `241.4%` | `329.8%` | `495 MiB` | `59.44` | `59.90` | `3` |

Ở round `908b9e7`, mẫu H.264 `2880x1800` lặp lại: CPU median `101.55%`, max `180.0%`, callback `31.39/s`, `busy=2`.

**Không được đọc các số này là FPS hiển thị**:
- `callback_frames_per_wall_s` / `layer_submissions_per_wall_s` chỉ là frame được đẩy vào `CALayer.contents` trên main queue.
- `source_frames_per_media_s` là cửa sổ frame nguồn, không phải số frame decoder drop.
- `visual_status=NOT_OBSERVED` nghĩa là **không quan sát hình**, không phải “video thật bị đen” và cũng không phải “video thật đã lên hình”.

### 3.4. UI shell

Round `908b9e7`:

- Baseline: transport gần reference lúc `2.326s`, sidebar `2.823s`.
- `eager_transport`: transport `0.886s`; sidebar `2.834s`; `first_motion` lùi từ `1.825s` (baseline) lên `2.345s`.
- `eager_library`: sidebar `1.218s`; transport `2.66s`.
- `ui_shell_ab.state=REQUESTED_OVERRIDE_PAIRS_SAMPLED`, `override_effect_verified=false`, `diagnostic_only=true`, `causal_proof=false`.

Số liệu này ủng hộ nhận định của Claude rằng eager transport làm tăng tranh chấp main-thread khi vẫn dùng CPU presenter, nhưng **không chứng minh** đây là nguyên nhân gốc của màn hình đen.

---

## 4. Bằng chứng mã nguồn tại `9d0d146f`

### 4.1. Chọn decoder và renderer

- `OpenMediaPlayer.swift:6138`: `softwareDecode = OMPLaunchFlags.smokeReport != nil`.
- `6145-6149`: `firstLocalVideo` và `startupSoftwareDecoder` (mặc định true nếu chưa bật `media.startup.legacyStartupHardwareDecode`).
- `6157-6163`: nếu `startupSoftwareDecoder && !fieldNative && (fieldCPU || !legacyNative)` thì `softwareDecode=true`.
- `6197-6199`: nếu `softwareDecode` thì `useFrameOutput=frameOutput.attach(player)`; ngược lại `player.drawable=nativeDrawable`.
- `6205` + `6254`: media native mới thêm `:vout=macosx`; CPU path không thêm.

`[VERIFIED-CODE]` Hệ quả: ở HEAD, **video cục bộ đầu tiên mở từ Finder mặc định đi CPU `OMPFrameView`**, không phải native. Các arm native trong benchmark chỉ đạt được nhờ `--omp-field-startup-native`; arm hardware nhờ thêm `-media.startup.legacyStartupHardwareDecode YES`.

### 4.2. Startup refresh chỉ seek, không rebind

- `4805-4811`: arm/disarm `startupNativeRefresh`, log trạng thái.
- `4812-4861`: điều kiện armed; khi đủ điều kiện thì `player.position=position` (`4857`) và log `requested` (`4860`).
- **Không** có `player.drawable=nil; player.drawable=nativeDrawable`, **không** `nativeDrawable.needsDisplay=true`, **không** `host.invalidateSizing()`, **không** `CATransaction.flush()`.
- `3248-3260`: `openExternalFiles` gọi `loadNow` trước, sau đó mới xét arm; khi `useFrameOutput==true` rơi vào `ineligible_external`.

`[VERIFIED-CODE]` Vì vậy auto-seek chỉ tác động lên vị trí phát, không tác động lên presentation layer. Nó có thể vô tình làm vout/decoder phát lại frame, nhưng không đảm bảo surface được trình bày lại.

### 4.3. Native surface chỉ được rebind khi “moved”

- `4452-4463` `needsVideoSurfaceReconnect`: nếu cùng window, cùng parent, `nativeDrawable === host.native` thì trả về `false` (trừ khi `pendingVideo`/`suspendedVideo`).
- `4464-4701` `reconnectVideoSurface`:
  - `moved = afterWindowMove || isPiPReturn || connectedVideoWindow !== window || connectedVideoParent !== parent`.
  - Khi `moved`: `player.drawable=nil; player.drawable=host.native` (`4677`), `host.invalidateSizing()` (`4678`), hẹn 0.20s rồi gán lại drawable + reset video track (`4685-4693`).
  - Khi không `moved`: chỉ gán một chiều nếu drawable khác (`4699`), không rebind.
- `8291-8310` `OMPVideoHost.syncVideoSurface`: chỉ reparent/resize/`needsDisplay` khi `changed || forceRedraw`; `layout` gọi `syncVideoSurface()` không force (`8311`); `viewDidMoveToWindow` mới force (`8312`).

`[VERIFIED-CODE]` Không có cơ chế định kỳ hoặc post-attach “re-present” native surface sau khi cửa sổ/chrome settle. PiP có nhánh `moved` nên có rebind rõ ràng; điều này khớp với triệu chứng “PiP đôi khi hiện hình”.

### 4.4. FrameOutput: decoded vs submitted

- `FrameOutput.m:245-262`: setup `RV32`, giới hạn `1920x1080`, `CGColorSpaceCreateDeviceRGB()`.
- `272-303`: `Display` được thread vmem gọi; nếu `pendingFrame` thì `busy++` và bỏ frame; copy pixel bằng `CFDataCreate`; `dispatch_async(main)`.
- `291-300`: trên main queue, chỉ khi `attached && image && window && !hidden && bounds>1x1` mới `presentImage` và tăng `frameCount`; `frameCount` chỉ tăng sau khi `videoLayer.contents` được gán và `videoLayer.superlayer == view.layer`.
- `342-344`: `callbackStats` trả `setup/received/stale/busy`.

`[VERIFIED-CODE]` `frameCount` là **layer submission**, không phải display FPS. Native path không có các counter này (`frames=0` trong trace native), nên không thể dùng `frames` để đếm frame decode/display native.

### 4.5. Xác nhận lớp native bằng binary app đã cài

`[VERIFIED-LOCAL-BINARY]` Trong `VLCKit.framework` của app `0.10.2.213` có các symbol/chuỗi:
`VLCOpenGLVideoView`, `-[VLCOpenGLVideoView render]`, `-[VLCOpenGLVideoView reshape]`, `caopengllayer.m`, `CGLTexImageIOSurface2D`.
Điều này xác nhận native `:vout=macosx` dùng `CAOpenGLLayer`/IOSurface, không phải một `NSView` vẽ thông thường. Đây là cơ sở để nghi vấn tầng compositor/layer, không phải decoder.

---

## 5. Phân biệt ba tầng khung hình

| Tầng | Bằng chứng trong phiên này | Ý nghĩa |
| --- | --- | --- |
| **Decoded** | Native trace: `native=1`, `clock` tăng `0.405 → 9.403`; CPU trace: `received` tăng. | Decoder/vout sống, clock chạy. Không chứng minh pixel đã hiện. |
| **Submitted** | CPU: `frameCount`, `layer_submissions_per_wall_s`; native: `frames=0` (không có callback). | App đã gán ảnh vào layer (CPU) hoặc không có counter (native). Không phải display FPS. |
| **Presented** | Mẫu pixel cửa sổ trong `FIELD_TRIAL` (`fixture_colors`, `missing_samples`, `first_color_s`). | Bằng chứng duy nhất về hình thực tế; nhưng chịu observer effect của capture. |

**Kết luận có giới hạn**: ta biết native “decoded + có vout + clock chạy” nhưng “presented” bị thiếu trong cửa sổ thời gian. Ta **không** biết native đã submit frame hay chưa, vì không có counter tương đương. Đây là lỗ hổng cần instrumentation.

---

## 6. Giả thuyết nguyên nhân, xếp hạng

### H1 — Surface native mất trình bày **sau** khi đã hiện frame đầu, trong lúc cửa sổ/chrome khởi động settle (hạng #1, `[HYPOTHESIS]` + `[VERIFIED-LOCAL-REPORT]`)

**Cơ chế**: `CAOpenGLLayer` của VLCKit đã render frame đầu (~`0.89s`), sau đó bị WindowServer/AppKit coi là không còn cần composite (window transition, layer-tree rebuild, occlusion, backing-store change, hoặc async layer không được đánh dấu dirty). libVLC vẫn decode và clock vẫn chạy; `hasVideoOut=1`. Đến khi có một sự kiện buộc composite lại (hết transition, capture, PiP reparent, seek, hoặc một lần rebind), hình mới trở lại.

**Ủng hộ**:
- Native có màu `0.907s`, mất `1.388–3.857s`, tự phục hồi `4.334s`.
- CPU cùng decoder không gap → không phải decoder/main-thread đơn thuần.
- Hardware native vẫn gap → không phải VideoToolbox.
- PiP reparent có `drawable=nil → drawable=native` và `invalidateSizing()` (`4507-4509`) → khớp triệu chứng PiP đôi khi hiện hình.
- Screen capture/PiP/seek đều là các sự kiện “force composite/rebind” → khớp triệu chứng quay màn hình làm mất tái hiện.
- Code không có post-attach re-present định kỳ; `needsVideoSurfaceReconnect` trả false khi cùng window/parent.

**Phản bác / chưa xác minh**:
- Chưa có log nội quan `nativeDrawable.subviews`, layer class, `isHidden`, `opacity`, `contents`, `superlayer`, `occlusionState` tại đúng gap.
- Chưa loại trừ observer effect (H2).

### H2 — Gap native là do capture sớm của chính benchmark (hạng #2, `[HYPOTHESIS]`, rất quan trọng)

**Cơ chế**: ScreenCaptureKit/WindowServer khi chụp cửa sổ có `CAOpenGLLayer` có thể làm layer bị invalidate/blank trong một thời gian, đặc biệt khi layer đang trong quá trình draw async. CPU layer (`contents` là `CGImage`) không bị vì đã có backing store ổn định.

**Ủng hộ**:
- Arm native `refresh_off` có màu ở mẫu đầu `0.907s`, rồi mất ngay sau đó; mẫu đầu tiên là lúc capture bắt đầu. Không loại trừ được capture đã gây blank.
- Arm `normal_no_trace` (capture trễ tới `8.3s`) thấy màu; không có mẫu nào trong `1–4s` để so.
- CPU arm cũng bị capture sớm nhưng không gap → capture một mình không đủ; nhưng capture + native layer có thể là tổ hợp gây lỗi.
- Triệu chứng người dùng “quay màn hình đôi khi không tái hiện” là dấu hiệu observer effect đã được ghi nhận.

**Phản bác**:
- Người dùng từng thấy lỗi **không** quay màn hình.
- Native gap tái lập hai lần khá ổn định; nếu chỉ là capture artifact ngẫu nhiên thì cần kiểm chứng bằng no-capture.

**Kết luận**: đây là **confound bắt buộc phải loại trừ trước khi nhận H1**. Không được báo cáo “đã tìm ra nguyên nhân gốc” dựa trên các arm có capture sớm.

### H3 — Layer/window churn do deferred chrome và layout (hạng #3, `[HYPOTHESIS]`)

**Cơ chế**: các deferred task của SwiftUI (transport `2.3s`, sidebar `2.8s`, window sizing/restore) làm layer tree hoặc backing store thay đổi; native surface bị reparent/resize nhưng không được `needsDisplay`/rebind đúng lúc. CPU layer tự scale nội dung nên vẫn hiện.

**Ủng hộ**:
- Gap `1.37–3.86s` trùng vùng deferred chrome (`transport 2.326s`, `sidebar 2.823s` baseline).
- `eager_transport` làm `motion` lùi `1.825 → 2.345s` (main-thread contention), cho thấy vùng này thực sự bận.
- `syncVideoSurface` chỉ hành động khi changed; layout thường không force redraw.

**Phản bác**:
- Gap bắt đầu trước khi transport/sidebar xuất hiện (~1.37s), nên không khớp hoàn toàn.
- CPU arm có cùng chrome nhưng không gap → chrome một mình không đủ.

### H4 — Lỗi decoder/VideoToolbox (hạng #4, **bác bỏ là nguyên nhân đơn lẻ**)

- Hardware native vẫn `first color 3.346s`, `missing=5`; software native cũng gap; CPU cùng software decoder không gap.
- `[VERIFIED-CODE]` `resetPlaybackEngine(forceSoftwareDecoder:)` tạo `VLCMediaPlayer(options: ["--codec=avcodec","--avcodec-hw=none"])` cho software.
- Kết luận: decoder có thể ảnh hưởng thời điểm frame đầu, nhưng **điểm gãy hiển thị nằm ở renderer/presentation**, không phải codec.

### H5 — Auto-seek sửa được gốc (hạng #5, **bác bỏ**)

- `refresh_on`: seek tại `1.652s`, vẫn thiếu 4 mẫu, màu đầu `2.889s`.
- `refresh_off`: không seek, tự phục hồi `4.334s`.
- Code chỉ đổi `player.position`, không rebind/force display (`4857`).
- Kết luận: seek là **mitigation không ổn định**, không phải root fix.

### H6 — Workaround CPU là bản sửa chấp nhận được lâu dài (hạng #6, **rủi ro cao**)

- `[VERIFIED-CODE]` CPU path: software decode + tối đa `1920x1080` + `RV32` + `DeviceRGB` + copy `CFDataCreate` mỗi frame + main queue.
- `[VERIFIED-LOCAL-REPORT]` Video thật 4K-ish và HEVC 10-bit 60fps ngốn ~1–3 core, RSS ~0.5GB, có `busy` drop.
- Kết luận: workaround che lỗi native nhưng hạ chất lượng/HDR/P3/4K và tăng CPU. Không nên merge làm giải pháp cuối.

### H7 — Tranh chấp main thread là nguyên nhân chính (hạng #7, **không đủ**)

- CPU presenter cũng chạy main queue và chịu cùng chrome, nhưng không gap.
- Eager transport làm motion chậm hơn, nhưng đó là hiệu năng UI, không phải black screen.
- Kết luận: main-thread load là **yếu tố phụ**, không phải nguyên nhân gốc.

---

## 7. Phản biện báo cáo Claude

### Đồng ý

- Đồng ý với mô hình 3 tầng decoded/submitted/presented và việc `visual NOT_OBSERVED` không phải bằng chứng đen.
- Đồng ý native vs CPU là biến cô lập đúng; dữ liệu local xác nhận mạnh hơn.
- Đồng ý H2 (chi phí CPU) và H3 (transport gate/main-thread) ở mức số liệu local.
- Đồng ý `startupNativeRefresh` chỉ seek, không rebind.
- Đồng ý cần phép thử no-capture để loại observer effect.

### Phản biện / đính chính

1. **H1 của Claude đặt trọng tâm vào race “trước play / drawable 0x0 / attach quá sớm”.** Dữ liệu local **không ủng hộ** đây là cơ chế chính: native đã hiện frame đầu lúc `0.907s`, tức attach và vout hoạt động; gap bắt đầu sau đó (~`1.37s`). Vì vậy bản vá “delay attach đến sau một lượt settled main-runloop” có thể **không trúng** giai đoạn lỗi; nó thậm chí làm frame đầu xuất hiện muộn hơn.
2. **Đề xuất `--omp-field-startup-native-settled` của Claude nên được bổ sung một nhánh rebind sau attach**, không chỉ delay attach. Cụ thể: sau khi native đã có frame đầu, tại `~1.8s` và `~3.2s`, làm một lần `drawable=nil; drawable=native; needsDisplay; invalidateSizing` (field-only) để kiểm tra presentation loss.
3. **Instrumentation `nat_sub/nat_w/nat_h/nat_win` của Claude là đúng hướng nhưng chưa đủ.** Cần thêm:
   - class của subview (`VLCOpenGLVideoView`?), class của layer (`CAOpenGLLayer`?),
   - `isHidden`, `alphaValue`, `layer.isHidden`, `layer.opacity`,
   - `layer.superlayer != nil`, `layer.contents != nil`,
   - `window.occlusionState`, `window.isVisible`, `window.isKeyWindow`,
   - `CATransaction`/`layout` timestamp.
4. **No-capture control của Claude đặt mốc `6.2s` là quá muộn.** Gap local tự phục hồi ~`4.34s`; chụp ở `6.2s` sẽ thấy màu và không phân định được gì. Cần **một lần chụp đầu tiên tại `2.0s`** (hoặc `2.4s`) trước mọi capture khác.
5. **Claude chưa có số liệu local**; báo cáo này bổ sung số liệu thật và chỉ ra confound capture. Đây là lý do chưa thể chấp nhận H1 của Claude như kết luận cuối.

---

## 8. Bản vá/chẩn đoán tối thiểu đề xuất (CHƯA áp dụng)

### 8.1. Instrumentation zero-capture cho native surface

Thêm vào `sampleFieldTrace` (field-trace only, không đổi hành vi):

```swift
let nat = nativeDrawable
let sub = nat?.subviews.first
let natLayer = nat?.layer
let subLayer = sub?.layer
let win = nat?.window
let subClass = sub.map { String(describing: type(of: $0)) } ?? "none"
let layerClass = subLayer.map { String(describing: type(of: $0)) } ?? "none"
let natState = "nat_sub=\(nat?.subviews.count ?? -1)"
    + " nat_cls=\(subClass)"
    + " nat_bounds=\(sub.map { NSStringFromRect($0.bounds) } ?? "none")"
    + " nat_hidden=\(sub?.isHiddenOrHasHiddenAncestor == true ? 1 : 0)"
    + " nat_alpha=\(sub?.alphaValue ?? -1)"
    + " nat_layer=\(layerClass)"
    + " nat_layer_super=\(subLayer?.superlayer != nil ? 1 : 0)"
    + " nat_layer_hidden=\(subLayer?.isHidden == true ? 1 : 0)"
    + " nat_layer_opacity=\(subLayer?.opacity ?? -1)"
    + " nat_layer_contents=\(subLayer?.contents != nil ? 1 : 0)"
    + " nat_layers=\(natLayer?.sublayers?.count ?? -1)"
    + " nat_win=\(win != nil ? 1 : 0)"
    + " nat_win_vis=\(win?.isVisible == true ? 1 : 0)"
    + " nat_occ=\(win?.occlusionState.contains(.visible) == true ? 1 : 0)"
NSLog("%@","OMP_FIELD_TRACE sample "+times+" ... "+natState+" ...")
```

Không log đường dẫn, tên file, URL hay nội dung media.

### 8.2. Arm thử rebind sau attach (field-only)

Thêm flag `--omp-field-native-rebind-probe`; khi native path và đã bắt đầu play, hẹn một lần tại `+1.8s` và `+3.2s`:

```swift
guard Self.fieldTraceEnabled,
      ProcessInfo.processInfo.arguments.contains("--omp-field-native-rebind-probe"),
      !useFrameOutput, !casting, let drawable = nativeDrawable, drawable.window != nil else { return }
player.drawable = nil
player.drawable = drawable
drawable.needsDisplay = true
drawable.layer?.setNeedsDisplay()
videoHost?.invalidateSizing()
NSLog("%@","OMP_FIELD_TRACE native_rebind_probe delay=1.8 clock=\(elapsed)")
```

Mục đích: nếu rebind tại `1.8s` làm màu xuất hiện ở mẫu `2.0s` trong khi arm không rebind vẫn đen, thì **presentation loss sau attach** được xác nhận; nếu không, H2 (capture artifact) mạnh lên.

### 8.3. Arm no-capture đúng nghĩa

- Launch native + `--omp-field-disable-startup-refresh`.
- **Không gọi bất kỳ capture nào từ `0.0s` đến `2.0s`**.
- Chụp **đúng một lần** tại `t=2.0s` (first capture). Sau đó có thể chụp tại `6.2s` để kiểm tra phục hồi.
- Nếu mẫu `2.0s` đen → lỗi không phụ thuộc capture; nếu có màu → gap trước đó là do capture/native interaction.
- Lặp tối thiểu 3 cặp ABBA; không chạy đồng thời với Runner.

### 8.4. Hướng sửa gốc (chỉ đề xuất, chưa làm)

- Nếu H1 được xác nhận: sau khi native surface đã attach và cửa sổ settle, thực hiện **một lần re-present an toàn** (`drawable=nil → native`, `needsDisplay`, `invalidateSizing`) hoặc đảm bảo `CAOpenGLLayer` được đánh dấu dirty khi window/layer thay đổi; không dùng seek làm cơ chế phục hồi.
- Nếu H2 được xác nhận (capture artifact): không sửa production theo hướng này; sửa benchmark để đo no-capture, và tìm repro độc lập với capture.
- Nếu cả hai: vẫn có thể giữ CPU workaround cho **first video** như biện pháp tạm, nhưng phải thay bằng hardware decode + zero-copy `CVPixelBuffer`/IOSurface, không hạ 4K/HDR xuống 1080p DeviceRGB.

---

## 9. Ma trận phép thử bác bỏ

| Kết quả | Kết luận |
| --- | --- |
| No-capture, first capture `2.0s` **đen**, lặp lại ≥3 lần | H1a: lỗi thật, không phụ thuộc capture. |
| No-capture `2.0s` **có màu**, nhưng arm capture sớm đen | H1b: gap do capture/native interaction; benchmark đang tạo artifact. |
| Rebind `1.8s` → mẫu `2.0s` có màu; arm không rebind đen | Xác nhận presentation loss sau attach; rebind là hướng sửa. |
| Rebind không đổi; hardware native vẫn đen | Loại bỏ giả thuyết rebind/decoder; cần đo layer/compositor sâu hơn. |
| CPU arm có gap | Loại bỏ kết luận “chỉ native”; khi đó phải xét main-thread/CPU presenter. |
| Native `refresh_on` vẫn đen sau seek | Xác nhận auto-seek không đủ; không dùng làm root fix. |
| Native có `nat_sub=0` / `nat_layer_super=0` / `nat_win=0` tại gap | Xác nhận surface bị detach/không có layer. |
| Native có `nat_sub=1`, bounds > 100, `nat_win=1`, `nat_layer_contents=1` nhưng vẫn đen | Surface có mặt nhưng không được composite → nghi compositor/occlusion. |

---

## 10. Rủi ro hồi quy

- **Rebind native** có thể reset vout, nháy đen/trắng, mất vài frame, hoặc làm lệch audio/video; chỉ dùng flag field, không bật mặc định.
- **Instrumentation** đọc layer/view trên main thread mỗi `0.5s`; chi phí nhỏ nhưng phải giữ read-only, không gọi `layoutSubtreeIfNeeded()` trong log.
- **No-capture test** vẫn có thể bị ảnh hưởng bởi capture tại `2.0s`; chỉ mẫu đầu tiên trước capture là đáng tin.
- **Không kết luận từ `visual NOT_OBSERVED`** của real trial; đó là chính sách bảo mật, không phải kết quả hình.
- **Không merge CPU workaround** sang `lab`/`main` như giải pháp cuối nếu chưa có quyết định về chất lượng 4K/HDR.
- **Không chạy test khi Runner đang chạy**; có thể làm sai số đo và ảnh hưởng phiên của chủ dự án.

---

## 11. Việc còn lại và câu hỏi cho ChatGPT

### Việc còn lại

1. Chờ Runner kết thúc; chạy arm no-capture + rebind-probe (mục 8.2–8.3) trên máy Mac thật.
2. Đọc báo cáo local mới nhất tại HEAD `9d0d146f` (runner V13.310 có `ui_shell_ab_repeat`) khi có.
3. Bổ sung instrumentation native layer (mục 8.1) vào runner V13.311 đề xuất.
4. Xác định timeline `window.didBecomeKey`, `didEndLiveResize`, `viewDidMoveToWindow`, `layout` so với gap `1.37–3.86s`.
5. Quyết định hướng dài hạn: sửa native presentation hay thay CPU path bằng hardware decode + zero-copy.

### Câu hỏi cần ChatGPT phản hồi

1. **No-capture**: ChatGPT có đồng ý chạy arm chỉ chụp lần đầu tại `2.0s` (không capture trước đó) để phân định H1a/H1b không? Đây là câu hỏi quan trọng nhất.
2. **Rebind probe**: có đồng ý thêm `--omp-field-native-rebind-probe` tại `1.8s`/`3.2s` (field-only) để kiểm tra presentation loss sau attach không?
3. **Instrumentation**: có đồng ý hợp nhất các trường `nat_cls/nat_layer/nat_layer_super/nat_layer_hidden/nat_layer_opacity/nat_layer_contents/nat_occ` vào `sampleFieldTrace` không?
4. **Auto-seek**: có đồng ý rằng `refreshStartupNativeDrawable` hiện tại không đủ làm root fix, và nên giữ nó chỉ như mitigation có giới hạn?
5. **Workaround CPU**: có số liệu local cho thấy CPU ~1–3 core, `busy` drop trên video thật; ChatGPT có muốn giữ default CPU cho first video đến khi native fix xong, hay ưu tiên sửa native ngay?
6. **Báo cáo mới**: khi Runner hoàn tất round tại `9d0d146f`, có thể để OpenCode đọc `FIELD_SUMMARY`/`ui_shell_ab_repeat` và gửi bổ sung không?

---

## 12. Trạng thái

- **PARTIAL**: đã xác minh code + đọc báo cáo local + tái lập A/B native/CPU trong dữ liệu; **chưa chạy phép thử no-capture/rebind**, nên chưa xác nhận nguyên nhân gốc.
- Không sửa `OpenMediaPlayer.swift`, `FrameOutput.m`, `main`, `lab` hay nhánh phát triển.
- Không upload log thô, video, media cá nhân, token, API key hoặc đường dẫn nhạy cảm.
- Báo cáo này chỉ ghi lên `collaboration/claude-audit`.
