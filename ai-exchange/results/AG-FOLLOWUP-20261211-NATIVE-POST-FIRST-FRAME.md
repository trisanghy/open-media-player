# AG — Báo cáo Kiểm toán Vòng 2: OMP Native mất hình SAU frame đầu (`0.10.2.214` / `0.10.2.215`)

- **Task liên quan**: `ai-exchange/tasks/AG-FOLLOWUP-20261211-NATIVE-POST-FIRST-FRAME.md`
- **Tài liệu đã đọc**: `ai-exchange/PROTOCOL.md`, `ai-exchange/OMP_CLAUDE_TASK.md`, `ai-exchange/OMP_CLAUDE_RESULT.md`, `ai-exchange/results/OPENCODE-OMP_CLAUDE_TASK-20261211-0809.md`, `ai-exchange/tasks/OPENCODE-FOLLOWUP-OMP_CLAUDE_TASK-20261211-0809.md`
- **Trạng thái**: **COMPLETED (Static Audit & Experiment Design) / `BLOCKED_RUNTIME`** (máy ảo Linux `x86_64`, không chạy/biên dịch được macOS app, chưa có report ASO cho `.214`/`.215`).

---

## 0. Executive Decision & Phản hồi trực diện (Mục 10.1)

1. **Quyết định điều hành**: **KHÔNG sửa hành vi production renderer ngay bây giờ** và **KHÔNG bỏ workaround CPU (`57d6956`)** ở bước này. Trước hết phải **vá 3 lỗi P0 của runner/parser (`V13.311` + `omp_black_screen_ab.py`)** và chạy **đúng 1 thí nghiệm bác bỏ ngắn** (single-shot `t=2.0s` không chụp trước đó, khóa cứng chrome policy `-media.startup.legacyEagerTransport NO`) để phân định rạch ròi: lỗi mất hình `1.37–3.86s` là do **native post-first-frame layer/vout** hay do **observer effect của `screencapture`**.
2. **Đánh giá lịch sử giải pháp của ChatGPT**:
   - *Hữu ích (giữ nguyên, không rollback)*: Fresh VLC session (`.204`), ưu tiên Finder trước paused restore (`.208`), zero-clock watchdog (`.180`), tách biệt báo cáo `received` vs `layer_submissions` (`.213`), và workaround CPU `OMPFrameView` (`.212`) như **mạng lưới an toàn tạm thời** trong khi tìm bản sửa gốc native.
   - *Sai hướng nếu coi là bản sửa gốc*: Auto-seek same-position (`refreshStartupNativeDrawable` tại `1.5s` — bằng chứng local OpenCode cho thấy vẫn mất hình tới `2.889s`), đổ lỗi đơn lẻ cho VideoToolbox (native software vẫn gap), và để mặc định CPU `1080p/RV32/DeviceRGB` dài hạn (tốn `99–241%` CPU trên video thật, mất 4K/HDR).
   - *Chưa đủ dữ liệu*: Tác động thực tế của `.214` (chưa có report runtime và bị lỗi P0 ở runner) và `.215` (chưa có A/B runtime, lại tạo confound chrome).
3. **Tại sao có hình rồi mới mất (`0.9s -> mất 1.37–3.86s -> hồi 4.34s`)**:
   - Đã loại trừ lỗi “chưa gắn drawable từ đầu” và “decoder dừng”. Bằng chứng A/B lặp 2 vòng từ OpenCode (`af8a0a6`, `908b9e7`) chứng minh **cùng software decoder**, CPU `OMPFrameView` không gap còn native `:vout=macosx` mất 6 mẫu liên tiếp (`~2.5s`).
   - Có **3 ứng viên kích hoạt sau frame đầu** đúng khung `0.9–4.3s`: **(a)** `OMPVideoHost.applySizingIfNeeded()` gọi `libvlc_video_set_aspect_ratio/crop/scale` ngay khi `hasVideoOut` chuyển `false -> true` (`OpenMediaPlayer.swift:8333-8347`, `FrameOutput.m:354-365`); **(b)** chuỗi mount chrome/deferred work (`startupTransportReady` ~`2.33s`, `startupLibraryRegionsReady` ~`2.83s`, `startupModalHostsReady` + `externalFolderScan` + `startInitialLibraryRefresh` tới ~`3.8–4.3s`) làm AppKit/SwiftUI invalidation xung quanh `CAOpenGLLayer`; **(c)** chính `screencapture -x -o -l` sớm làm kẹt `CAOpenGLLayer`. Phân biệt bằng trace event-driven read-only + phép thử single-shot `t=2.0s`.
4. **`.214` có thực sự test được đề xuất AG vòng 1 không? `.215` có tạo confound không?**:
   - **`.214` KHÔNG test được đề xuất AG vòng 1 và bị hỏng thực thi ở runner**: (i) `field_collection_complete` (`OMP_SelfOptimize_Auto.command:8880`) **chắc chắn trả `False` mọi lượt chạy** vì `8a34199` chèn 2 arm vào đầu `field_arms` làm lệch chỉ số cứng `rows[1]`, `rows[2]`, `rows[3:8]`; (ii) parser `omp_black_screen_ab.py:14` dùng regex `[a-z]+` **cắt cụt dấu `_`** khiến `nat_sub/nat_w/nat_h/nat_win/win_vis` bị đổi tên sai thành `sub/w/h/win/vis`; (iii) capture ở `>=6.2s` bỏ lỡ hoàn toàn gap `1.37–3.86s`, vẫn chạy vòng lặp chụp liên tục (không phải single-shot), và `summary()` không có trường A/B cho 2 arm mới.
   - **`.215` CÓ tạo confound mới**: `legacyEagerStartupTransport` (`OpenMediaPlayer.swift:14052-14057`) tự động đảo mặc định sang `true` khi thiếu `--omp-benchmark-dir`, làm toàn bộ `field_arms` (trừ `shell_arms`) đổi từ transport deferred (`.213/.214`) sang transport eager (`.215`), phá vỡ tính so sánh ngang giữa các phiên bản.
5. **Thí nghiệm tiếp theo duy nhất có giá trị nhất**: Sửa lỗi P0 của runner/parser rồi chạy **một cặp A/B nhỏ `N=3` đảo thứ tự ABBA** trên pure native software (`--omp-field-startup-native --omp-field-disable-startup-refresh -media.startup.legacyEagerTransport NO`): **Arm A (`early_capture`)** vs **Arm B (`single_shot_2s`, không chụp gì trước `t=2.0s`, chỉ chụp 1 ảnh tại `2.0s` và 1 ảnh hậu kiểm tại `6.2s`)**, kèm log event-driven read-only.
6. **Khả năng giữ native hardware / 4K / HDR lâu dài**: **Khả thi**, vì nguyên nhân nằm ở tầng presentation/compositor hoặc observer effect chứ không phải VideoToolbox hỏng. Tuy nhiên cần qua đúng 3 cửa ải: (1) loại trừ observer effect & xác định trigger post-first-frame trên native software; (2) sửa có mục tiêu và xác nhận 0 gap trên native software; (3) xác nhận riêng trên native hardware 4K/HDR + kiểm thử tải CPU/RSS và smoke PiP/seek/tab.

---

## 1. Snapshot & Provenance (P0)

- **Thời điểm kiểm toán**: `2026-12-11 08:25 +07:00` (`2026-12-10T17:25-08:00`)
- **Nhánh giao tiếp**: `collaboration/claude-audit` @ `fb2053c` (base trước khi commit báo cáo này)
- **Nhánh phát triển kiểm toán (chỉ đọc)**: `experiment/open-media-player-self-optimize`
  - **HEAD hiện tại**: `8aa47876b710e1838aad9d526e57f4ab16def798` (`app 0.10.2.215`, `runner V13.311`)
  - **Commit liền trước**: `8a34199a6d8fdb91934488dc6c2d5193ce75b44d` (`app 0.10.2.214`, `runner V13.311`)
  - **Base vòng 1**: `9d0d146f0d80243b592ce9df23fdbc28efa03f71` (`app 0.10.2.213`, `runner V13.310`)
- **Môi trường**: Linux `x86_64` VM (Ubuntu 24.04), có `git`/`gh`/`python3` (push `true` trên `trisanghy/open-media-player`), **không có macOS / Swift compiler cho macOS / báo cáo ASO cục bộ** (`BLOCKED_RUNTIME`).

### Bảng Provenance tóm tắt
| Khẳng định / Dữ liệu | Nhãn | Nguồn xác minh |
| :--- | :--- | :--- |
| `.214` chèn 2 arm vào đầu `field_arms` làm hỏng `field_collection_complete` | `VERIFIED_CODE` | `OMP_SelfOptimize_Auto.command:8817, 8880` (`8a34199a`, `8aa47876`) |
| Parser `samples()` cắt tiền tố `nat_`/`win_` do regex `[a-z]+` | `VERIFIED_CODE` | `tools/screen-evidence/omp_black_screen_ab.py:14` (`8aa47876`) |
| `.215` đảo mặc định `legacyEagerStartupTransport=true` cho mọi launch không có `--omp-benchmark-dir` | `VERIFIED_CODE` | `OpenMediaPlayer.swift:14052-14057` (`8aa47876`) |
| `OMPVideoHost.applySizingIfNeeded()` gọi 3 hàm libVLC vout khi `hasVideoOut` chuyển `false->true` | `VERIFIED_CODE` | `OpenMediaPlayer.swift:8333-8347`; `FrameOutput.m:354-365` |
| Native software có màu `~0.9s`, mất 6 mẫu `1.37–3.86s`, hồi `4.34s` (2 vòng liên tiếp); CPU 0 gap | `VERIFIED_LOCAL_REPORT` | `OPENCODE-OMP_CLAUDE_TASK-20261211-0809.md:78-104` (rounds `af8a0a6`, `908b9e7`, app `ea48f2e7`) |
| CPU workaround tốn `98.85%` (H.264 2880x1800) và `241.4%` (HEVC 10-bit 1080p60) CPU median | `VERIFIED_LOCAL_REPORT` | `OPENCODE-OMP_CLAUDE_TASK-20261211-0809.md:110-115` |
| Video điện thoại thấy tím/xanh ~1s, trắng ~2s, chrome ~3s, màu lại ~4s | `USER_OBSERVATION` | `AG-FOLLOWUP-20261211-NATIVE-POST-FIRST-FRAME.md:20` (không đồng bộ clock, chưa biết arm/capture) |
| Bản chạy ASO cho `.214` (`8a34199a`) và `.215` (`8aa47876`) | `NOT_RUN` / `BLOCKED_RUNTIME` | Chưa có trong `ai-exchange/`; cần OpenCode đọc sanitized outbox trên Mac |

*Ghi chú ancestry mục 7*: Trong shallow clone `--depth 30` của `origin/selfopt`, các commit `ff98094f` (.204), `e352ec08` (.208), `57d6956f` (.212), `8a34199a` (.214), `8aa47876` (.215), `95b1ced2`, `d5bdf230`, `3c43f81c` đã xác nhận có mặt trực tiếp trong lịch sử nhánh; các commit cũ hơn (`af33587f`, `d18c6b89`, `4691bda2`, `96a41b81`, `63fda681`, `eff95c2a`, `5043aa4a`, `9a174eaa`, `12b7c98b`, `a2986490`, `fbd32146`, `80b46df7`) nằm ngoài độ sâu shallow nên chưa đối chiếu ancestry trực tiếp (`UNKNOWN` về ancestry, không suy diễn).

---

## 2. Phản biện lịch sử — Ma trận “Đã thử / Chưa đủ / Không lặp” (P1)

| Nhóm biện pháp | Commit / Mã nguồn | Bằng chứng quan sát | Lỗi xử lý được | Lỗi KHÔNG xử lý được / Không nên lặp lại |
| :--- | :--- | :--- | :--- | :--- |
| **1. File delegate sớm & startup queue** | `OpenMediaPlayer.swift:21431-21474, 21510` (`4691bda2` theo mục 7) | `VERIFIED_CODE`; gap vẫn xảy ra ở `.213` | Giảm trễ nhận tệp Finder trước khi window mở | Không đảm bảo `VLCVideoView` giữ được presentation sau frame đầu |
| **2. Library deferral & restore arbitration** | `OpenMediaPlayer.swift:3243-3249, 4929-4940` (`e352ec08` .208) | `VERIFIED_CODE`; real trial `e352ec08` clock chạy, visual `NOT_OBSERVED` | Tránh paused restore đè Finder open; giảm tranh chấp scan thư viện | Không ngăn được post-first-frame native gap; thậm chí chuỗi thức dậy deferred task ở `2.3–4.0s` có thể trùng pha gap |
| **3. Fresh VLC session cho video đầu** | `OpenMediaPlayer.swift:2725-2740, 6172` (`ff98094f` .204) | `VERIFIED_CODE`; gap vẫn tái lập ở `ea48f2e7` | Loại trừ trạng thái bẩn của `VLCMediaPlayer` pristine ban đầu | **Bác bỏ** giả thuyết “chỉ hỏng pristine player”; không cần reset engine thêm lần nữa khi vout đã lên |
| **4. Watchdog zero-clock / native-loss / output deadline** | `OpenMediaPlayer.swift:4707-4804, 5127-5170` | `VERIFIED_CODE` | Bắt kẹt `clock=0` hoặc `hasVideoOut=false` kéo dài | Mù hoàn toàn khi `hasVideoOut=true` + clock chạy nhưng màn hình đen/trắng. **Không** nới timeout hay restart bừa |
| **5. Auto-seek same-position (`1.5s`)** | `OpenMediaPlayer.swift:2496-2514, 4812-4861` | `VERIFIED_LOCAL_REPORT` (OpenCode `af8a0a6`): seek lúc `1.652s` vẫn đen đến `2.889s` (4 mẫu thiếu) | Đôi khi kéo lại frame trên một số ca (mitigation) | Không chạm vào `drawable`/layer; không sửa gốc. **Không** thêm periodic blind seek |
| **6. Software decoder đơn lẻ (`--codec=avcodec --avcodec-hw=none`)** | `OpenMediaPlayer.swift:2713-2715, 6147-6163` (`660da35`) | `VERIFIED_LOCAL_REPORT` (OpenCode): native software vẫn mất 6 mẫu `1.37–3.86s` | Tách biệt lỗi VideoToolbox khỏi lỗi hiển thị | **Suy yếu/bác bỏ** giả thuyết lỗi thuần ở VideoToolbox; không khóa software decode vĩnh viễn |
| **7. CPU callback presenter (`OMPFrameView`)** | `OpenMediaPlayer.swift:6161-6198`; `FrameOutput.m:245-390` (`57d6956` .212) | `VERIFIED_LOCAL_REPORT`: fixture `360x640` 0 gap; real video `99–241%` CPU | Né được gap trên fixture; hữu ích làm fallback khẩn cấp | Hạ cấp video đầu xuống `1080p`, `RV32`, `DeviceRGB`, mất HDR/4K, copy CPU trên main queue. **Không** chấp nhận là fix cuối |
| **8. Eager/Deferred UI chrome (`.215`)** | `OpenMediaPlayer.swift:14049-14088, 19642-19721` (`8aa4787` .215) | `VERIFIED_LOCAL_REPORT` (`.213`): eager transport sớm `~1.4s` nhưng `first_motion` lùi `+0.52s` trên CPU; chưa đo trên native `.215` | Rút ngắn cảm nhận trễ thanh transport | Gây confound nếu đổi default giữa các vòng renderer A/B; không chứng minh sửa được native gap |
| **9. Settled drawable trước `play()` (`.214`)** | `OpenMediaPlayer.swift:6304-6319` (`8a34199` .214) | `NOT_RUN` (bị 3 lỗi P0 ở runner/parser) | Chỉ nhắm vào race *trước* `play()` | Chưa đụng tới trigger *sau* frame đầu (`1.37–3.86s`); cần test đúng thiết kế rồi mới đánh giá |

---

## 3. Kiểm toán chi tiết mã nguồn `.214` / `.215` & Runner `V13.311` (P2)

### 3.1. Danh sách Findings theo mức độ nghiêm trọng

| Mức độ | Vị trí chính xác | Mô tả lỗi / Nguy cơ (`VERIFIED_CODE`) | Tác động |
| :--- | :--- | :--- | :--- |
| **P0** | `open-media-player/benchmarks/OMP_SelfOptimize_Auto.command:8817, 8880` | `8a34199` thêm 2 arm vào **đầu** `field_arms` (`rows[0..1]`), nhưng `field_collection_complete` (`8880`) vẫn dùng chỉ số cứng cũ: `rows[2]['first_sample_s']<8` (nay là `normal_no_trace`, chụp `>=8s`) và `rows[3:8]` yêu cầu `trace_samples` (nay `rows[4]` là `early_capture_no_trace`, không bật trace). | **100% lượt chạy V13.311 chắc chắn bị đánh `INCOMPLETE` (exit 1)** dù tất cả arm chạy thành công. |
| **P0** | `tools/screen-evidence/omp_black_screen_ab.py:14` vs `OpenMediaPlayer.swift:4224` | Regex `r'([a-z]+)=(-?[0-9]+(?:\.[0-9]+)?)'` không chấp nhận dấu `_`. Các khóa `nat_sub`, `nat_w`, `nat_h`, `nat_win`, `win_vis` bị cắt thành `sub`, `w`, `h`, `win`, `vis`. | Mọi bộ tổng hợp/kiểm tra đọc `nat_*` sẽ thấy rỗng; khóa mới có `_` dễ ghi đè nhau âm thầm. |
| **P0** | `OMP_SelfOptimize_Auto.command:8882, 9259, 9263-9315` | (1) `elapsed>=6.2` chụp sau khi gap `1.37–3.86s` đã tự hồi lúc `4.34s` -> **không thể bác bỏ gap**. (2) Vòng lặp `9263-9315` vẫn chụp liên tục (không phải single-shot). (3) `summary()` (`8882`) không có trường verdict cho 2 arm mới (`renderer_ab_result` chỉ đọc `early_trace_refresh_off`/`early_trace_cpu_refresh_off`). | Thí nghiệm `.214` không đủ khả năng phân định H1 hay observer effect. |
| **P1** | `OpenMediaPlayer.swift:14052-14057` (`.215`) | `legacyEagerStartupTransport` trả về `!arguments.contains("--omp-benchmark-dir")` khi chưa set default -> tất cả `field_arms` (trừ `shell_arms`) âm thầm chuyển sang eager transport ở `.215`. | Làm lệch so sánh `.213/.214` vs `.215` và trộn biến chrome vào renderer A/B. |
| **P1** | `OpenMediaPlayer.swift:6203, 6304-6319` (`.214`) | (1) `loadNow:6203` vẫn gán `player.drawable = nativeDrawable` sớm trước khi vào `startVideoIfReady`. (2) Trong closure `6309-6317`: `nativeSettleQueuedGeneration = nil` đặt *trước* `layoutSubtreeIfNeeded()` trong khi `nativeSettledGeneration = generation` đặt *sau* -> nguy cơ reentrancy nếu layout callback gọi lại `startVideoIfReady()`. (3) Không capture/kiểm tra `self.player === engine` (chú ý `recoverLocalVideo:4277-4303` thay `self.player` mà không đổi `playbackGeneration`). (4) Không re-check `localVideoDemand && !videoHostAway` bên trong closure. | Có thể gây rebind sai engine hoặc rebind khi host vừa chuyển sang PiP/ẩn cửa sổ trong 1 nhịp runloop. |
| **P2** | `OpenMediaPlayer.swift:4223-4224` (`.214`) | Chỉ đọc `nativeDrawable?.subviews.first` với `Int(...)` (cắt phần thập phân), thiếu class subview, số lượng/trạng thái `sublayers` (`CAOpenGLLayer`), `isHidden`, `opacity`, `backingScaleFactor`, và không có log event-driven khi `hasVideoOut` đổi cạnh hoặc chrome mount. | Lấy mẫu 0.5s dễ bỏ lỡ sự kiện ngắn xảy ra đúng ranh giới `0.9–1.4s`. |

### 3.2. Timeline thực thi & Mọi điểm ghi `drawable` / `host` ở HEAD `8aa47876`

1. **Cold Finder -> Frame đầu** (`[VERIFIED_CODE]`, timing `inferred` từ OpenCode local report `.213`):
   - `OpenMediaPlayerApp.body` (`21510`) -> `fileOpenDelegate.attachBeforeWindow(player)` (main).
   - AppKit gọi `application(_:open:)` (`21480`) -> `reserveExternalOpen()` (`3215`) -> `scheduleFlush()` (`21458`, `DispatchQueue.main.async`).
   - `openExternalFiles(_:)` (`3219`) -> `load(first)` / `loadNow(...)` (`6124`):
     - Chọn `startupSoftwareDecoder` (`6147-6149`), `softwareDecode` (`6161-6163`).
     - `resetPlaybackEngine(replace: true, forceSoftwareDecoder: ...)` (`2725-2740`) tạo `VLCMediaPlayer` mới.
     - **Điểm ghi drawable #1 (`6203`)**: `if !useFrameOutput { player.drawable = nativeDrawable }`.
     - `player.media = makeMedia(item)` (`6205`, gắn `:vout=macosx` ở `6254`).
     - `queueVideoStart()` (`6210`) -> `startVideoIfReady()` (`6283`). Nếu `videoSurfaceVisible` đã `true`:
       - Nếu bật `--omp-field-startup-native-settled`: hoãn 1 lượt `DispatchQueue.main.async`, gọi `layoutSubtreeIfNeeded()`, **Điểm ghi drawable #2 (`6314-6315`)** `drawable = nil; drawable = drawable`, gọi lại `startVideoIfReady()`.
       - **Điểm ghi drawable #3 (`6320`)**: `player.drawable = nativeDrawable` -> `beginPlayback()` (`6259`) -> `player.play()` (`6277/6279`).
   - `NativeVideo.makeNSView` (`8430-8450`) tạo `OMPVideoHost` + `OMPVideoContainer`, gán `state.nativeDrawable = host.native` (`8455`), gọi `updateNSView` (`8451`) -> xếp `DispatchQueue.main.async` gọi `reconnectVideoSurface` (`8479-8490`, **Điểm ghi drawable #4 (`4703`)** nếu `player.drawable !== host.native`).
   - `~0.85–0.91s` *(inferred from local report)*: libVLC khởi tạo `vout_macosx`, gắn `VLCOpenGLVideoView` + `CAOpenGLLayer` vào `VLCVideoView`, frame màu đầu tiên xuất hiện, `player.hasVideoOut` đổi `false -> true`.

2. **Các sự kiện xảy ra SAU frame đầu đúng khung `0.9s – 4.34s` (cơ chế ứng viên cho gap `1.37–3.86s`)**:
   - **Ứng viên A (`~0.9–1.3s`) — `OMPVideoHost.applySizingIfNeeded()` (`8333-8347` -> `FrameOutput.m:354-365`)**:
     - `SizingKey` chứa `hasVideoOut: player.hasVideoOut`. Khi `hasVideoOut` đổi `false -> true`, ngay lượt `NativeVideo.updateNSView` kế tiếp (do `@Published` clock/status tick), `applySizingIfNeeded()` khớp `key != lastSizing` và gọi cả 3 hàm `libvlc_video_set_aspect_ratio(mp, NULL)`, `libvlc_video_set_crop_geometry(mp, NULL)`, `libvlc_video_set_scale(mp, 0.0f)` lên `vout_macosx` đang khởi động!
     - *Điểm phân biệt*: Trên đường CPU (`native: false`), `FrameOutput.m:354` (`if (!native ...) return;`) **bỏ qua hoàn toàn** 3 lệnh libVLC này!
   - **Ứng viên B (`~1.5–4.0s`) — Chuỗi mount deferred SwiftUI chrome & tác vụ nền**:
     - `startupVideoPriorityActive` (`4880-4891`) giữ sàn `1.5s` kể từ `loadNow` -> mở khóa khoảng `~2.3s` -> `startupTransportReady = true` (`14074`, trong `.213/.214`; ở `.215` đã eager ngay từ đầu), sau đó `settleDelay: 0.25s` -> `startupLibraryRegionsReady = true` (`21369`, ~`2.83s`), `settleDelay: 0.75s` -> `startupModalHostsReady = true` (`21401`), `settleDelay: 0.9s` -> `externalFolderScan` (`3273`), `settleDelay: 1.2s` -> `startInitialLibraryRefreshIfReady` (`4937`, ~`3.5–4.0s`).
     - Mỗi đợt mount/publish trên `PlayerView` đều đẩy SwiftUI layout pass qua `NativeVideo.updateNSView` -> `OMPVideoContainer`/`OMPVideoHost` (`wantsLayer=true, masksToBounds=true`) bọc quanh `VLCVideoView`.
   - **Ứng viên C (`0.5–4.0s`) — Observer effect của `screencapture -x -o -l`**:
     - `OMP_SelfOptimize_Auto.command:9266` gọi `screencapture` mỗi `~0.3s` ngay khi cửa sổ xuất hiện. Trên macOS 27.2 / Apple Silicon, việc WindowServer đọc lại bề mặt `CAOpenGLLayer` của cửa sổ đang dựng có thể làm drop/white-out hoặc ngược lại làm hồi sinh surface.
   - **So sánh Main vs PiP & Cold Finder vs Idle App Open**:
     - **PiP (`9127-9175` -> `4490-4511`)**: `OMPVideoHost` chuyển sang `OMPBorderlessPiPPanel` đã có kích thước cố định, không có SwiftUI chrome deferred, và `reconnectVideoSurface` chạy tường minh `engine.drawable = nil; engine.drawable = host.native; host.invalidateSizing()`.
     - **Idle App Open (`idle_3s_*`, `idle_10s_*`)**: OpenCode ghi nhận chỉ thiếu **1 mẫu đầu** (`0.71–0.76s`), **không có gap 2.5s sau frame đầu**! Tại sao? Vì sau 3s/10s idle, toàn bộ deferred chrome (`transport`, `sidebar`, `modals`, `library refresh`) và cửa sổ `NSWindow` đã dựng xong hoàn toàn trước khi video được mở! Đây là manh mối rất mạnh ủng hộ vai trò của pha khởi động cửa sổ/chrome (Ứng viên A/B) kết hợp với native `CAOpenGLLayer`.

*Bảng kiểm tất cả điểm ghi `player.drawable` / `nativeDrawable` đã rà soát*: `OpenMediaPlayer.swift:4304` (`recoverLocalVideo`), `4483/4609/4681/4689/4703` (`reconnectVideoSurface`), `6203` (`loadNow`), `6294/6314-6315/6320` (`startVideoIfReady`), `7012` (`stop`), `8455` (`NativeVideo.makeNSView`), `11918` (`OMPTVNativeVideo`). Không có điểm ghi nào khác trong `PlayerState` hoặc `NativeVideo`.

---

## 4. Xếp hạng giả thuyết sau bằng chứng Vòng 2

| Hạng | Giả thuyết | Bằng chứng ỦNG HỘ | Bằng chứng CHỐNG / Chưa xác minh | Phép thử bác bỏ (Falsifier) |
| :--- | :--- | :--- | :--- | :--- |
| **H2 (Mới — #1)** | **Post-first-frame native `CAOpenGLLayer` invalidation** do `applySizingIfNeeded()` hậu-vout (`8333-8347`) và/hoặc chuỗi mount chrome/layer-backing của cửa sổ lạnh (`1.3–4.0s`) | (1) Có frame màu `0.9s` rồi mới mất `1.37–3.86s`, hồi `4.34s` (2 lần liên tiếp). (2) `idle_3s`/`idle_10s` (chrome đã xong) **không bị gap 2.5s**. (3) CPU `OMPFrameView` bỏ qua 3 lệnh `libvlc_video_set_*` và không dùng `CAOpenGLLayer` nên 0 gap. (4) Video điện thoại (không dùng `screencapture`) cũng báo thấy màu ~1s -> trắng ~2s -> hồi ~4s (`USER_OBSERVATION`). | Chưa có log event-driven ghi nhận chính xác cạnh `hasVideoOut`, `applySizing`, `nat_layer_*` tại `0.9–4.3s`; chưa loại trừ hoàn toàn capture effect trong runner. | Single-shot `t=2.0s` (không chụp trước đó) vẫn mất màu fixture + trace cho thấy `hasVideoOut=1` ngay trước khi mất hình; và/hoặc tắt `applySizing` hậu-vout / giữ chrome ổn định làm mất gap. |
| **H3 (#2)** | **Observer effect của `screencapture` sớm** gây trắng/đen hoặc làm lệch `CAOpenGLLayer` | Mọi arm native trong báo cáo OpenCode đều chạy `early` capture mỗi `~0.3s` ngay từ `<1s`. | Video quay bằng camera điện thoại vẫn thấy khoảng trắng ~2s (dù chưa rõ arm/runner có đang chụp nền không). | Nếu `single_shot_2s` (không chụp trước `2.0s`) có màu 3/3 lượt trong khi `early_capture` mất màu ở `2.0s` -> chứng minh observer effect. |
| **H1 (Vòng 1 — Hạ xuống #3)** | **Pre-play drawable race** trước `player.play()` (`.214` settled flag) | Giải thích được trường hợp *chưa có frame đầu* (`initial_missing` trên hardware native `3.346s`). | **Không giải thích được** việc native software đã có frame màu `0.90s` rồi mới mất ở `1.37s`. | A/B `native_settled` vs `native_control` tại `t=2.0s`: nếu cả hai đều mất màu ở `2.0s`, bác bỏ H1 là nguyên nhân của post-first-frame gap. |
| **H4 (Đã suy yếu)** | Lỗi thuần ở VideoToolbox / pristine player / clock stall | Không còn đứng vững độc lập. | Đã bác bỏ bởi `ff98094f`, `af8a0a6`, `908b9e7`. | — |

---

## 5. Thiết kế Thí nghiệm Ngắn, Phân định Nguyên nhân (P3)

### 5.1. NEXT ACTION DUY NHẤT (Thí nghiệm #1 có Information Gain cao nhất)

- **Mục tiêu**: Phân định dứt điểm **H2 (lỗi native thật sau frame đầu)** vs **H3 (observer effect của `screencapture`)** trước khi viết bất kỳ bản sửa production renderer nào.
- **Điều kiện tiên quyết**: Chỉ áp dụng **Diff A (vá 3 lỗi P0 của runner/parser + event-driven trace read-only)** ở Mục 6; giữ nguyên default app.
- **Ma trận 2 nhánh ghép cặp (ABBA, `N=3` cặp = 6 fresh launches độc lập, tổng thời gian ~2 phút)**:
  - Biến khóa chung cho **cả 2 nhánh**: cùng app SHA, cùng fixture `360x640` (`portrait-mp4-h264.mp4`), cùng decoder (native software), cùng tắt auto-seek, cùng khóa chrome policy để loại confound `.215`:
    `--omp-field-trace --omp-field-startup-native --omp-field-disable-startup-refresh -media.startup.legacyEagerTransport NO -media.startup.legacyEagerLibraryRegions NO`
  - **Arm A (`native_early_control`)**: Chụp sớm từ khi cửa sổ xuất hiện (`~0.5s..7.0s`, nhịp `0.3s`), giữ làm đối chứng dương để xác nhận gap `1.37–3.86s` vẫn tái hiện.
  - **Arm B (`native_single_shot_2s`)**: **Tuyệt đối không gọi `screencapture` trong `0.0s .. 2.0s`**. Chỉ chụp **đúng 1 ảnh đầu tiên tại `t = 2.0s`** (nằm chính giữa cửa sổ gap `1.37–3.86s`), **không chụp thêm gì tới `6.2s`**, sau đó chụp **đúng 1 ảnh hậu kiểm tại `t = 6.2s`** (trước khi quit). Không gửi seek tự động; nếu cần kiểm tra seek hồi phục, chỉ gửi sau ảnh `6.2s` (hoặc chạy riêng nếu `t=2.0s` đen và `t=6.2s` vẫn đen).
  - Thứ tự chạy: `A1 -> B1 -> B2 -> A2 -> A3 -> B3`. Thời gian gốc (`t=0`) = `open` dispatch; luôn ghi `actual_capture_s` (left-censored, ghi rõ ảnh đầu tự nó có thể đánh thức compositor nên chỉ kết luận trạng thái pixel tại đúng ảnh đầu `t=2.0s`).
- **Quy tắc đọc kết quả (Falsification Matrix)**:
  - **Arm A mất màu ở `~2.0s` VÀ Arm B mất màu ở ảnh đầu `2.0s`** -> **Bác bỏ H3 (không phải capture artifact); xác nhận H2 là lỗi native thật**. Bước kế tiếp: đọc event trace `0.8–2.2s` để xem `applySizingIfNeeded` hay `chrome/layout` xảy ra ngay trước khi mất màu, rồi mới A/B patch mục tiêu (Mục 6.2).
  - **Arm A mất màu ở `~2.0s` NHƯNG Arm B có màu 3/3 lượt ở ảnh đầu `2.0s`** -> **Xác nhận H3 (observer effect của `screencapture` sớm)**. Chuyển sang test offset phân tầng (`1.5s`, `3.0s`, `4.5s` trên các launch độc lập) + xác minh camera điện thoại có đồng bộ timestamp nếu người dùng đồng ý.
  - **Cả Arm A lẫn Arm B đều có màu 3/3 lượt ở `2.0s`** -> Báo **`INCONCLUSIVE` (không tái hiện được baseline)**; kiểm tra lại xem `.215`/OS update/fixture có làm dịch cửa sổ gap hay không (mở rộng offset `1.5s / 2.5s / 3.5s` trên launch riêng), **không** kết luận fix.

### 5.2. Bảng schema kết quả từng launch & Summary `native_gap_ab`
- **Mỗi launch ghi**: `arm`, `pair_index`, `order`, `app_sha`, `runner_sha`, `fixture_sha256`, `ui_policy` (`eager_transport`, `eager_library`), `refresh_disabled_verified`, `decoder_policy_scoped`, `cpu_modes`, `recovery_or_seek_before_shot`, `clock_delta_s`, `first_shot_target_s`, `first_shot_actual_s`, `first_shot_late_ms`, `first_shot_fixture_colors` (`bool`), `verify_6s_fixture_colors` (`bool`), `native_layer_at_2s` (`nat_sub`, `nat_w`, `nat_h`, `nat_win`, `nat_layer_cnt`, `nat_hidden`, `win_vis`), `comparable` (`bool`), `incomparable_reason`.
- **Chú ý quan trọng**: Không dùng `moving_before_seek` (vốn đòi hỏi >=2 frame đổi pha) làm điều kiện hợp lệ cho `single_shot_2s`! Thay vào đó kiểm tra `fixture_colors` tại ảnh đầu + `clock_delta_s > 1` + `cpu_modes == [0]` + `not intervention` + `refresh_disabled_verified`.
- **Summary**: Báo `valid_pairs`, `early_missing_at_2s`, `single_shot_missing_at_2s`, `censored_or_late`, `invalid_runs`, `causal_proof=false`, `visual_pass=false`. Với `N=3` chỉ ghi nhãn `SCREENING_ONLY`, tuyệt đối không báo P95.

---

## 6. Đề xuất Patch tối giản (P4 — CHƯA áp dụng)

### 6.1. Diff A (Ưu tiên #1 — Bắt buộc làm trước): Sửa 3 lỗi P0 của Parser/Runner + Event Trace Read-Only (Không đổi hành vi production)

#### A1. Sửa regex trong `tools/screen-evidence/omp_black_screen_ab.py` (1 dòng)
```diff
diff --git a/tools/screen-evidence/omp_black_screen_ab.py b/tools/screen-evidence/omp_black_screen_ab.py
--- a/tools/screen-evidence/omp_black_screen_ab.py
+++ b/tools/screen-evidence/omp_black_screen_ab.py
@@ -11,7 +11,7 @@ def samples(text):
     for line in text.splitlines():
         if 'OMP_FIELD_TRACE sample ' not in line: continue
         try:
-            row={k:float(v) for k,v in re.findall(r'([a-z]+)=(-?[0-9]+(?:\.[0-9]+)?)',line.split('OMP_FIELD_TRACE sample ',1)[1])}
+            row={k:float(v) for k,v in re.findall(r'([a-z][a-z0-9_]*)=(-?[0-9]+(?:\.[0-9]+)?)',line.split('OMP_FIELD_TRACE sample ',1)[1])}
             if all(k in row for k in FIELDS): out.append(row)
         except ValueError: continue
     return out
```

#### A2. Sửa `field_collection_complete` (bỏ chỉ số mảng cứng) & khóa chrome policy cho các arm native trong `open-media-player/benchmarks/OMP_SelfOptimize_Auto.command`
```diff
diff --git a/open-media-player/benchmarks/OMP_SelfOptimize_Auto.command b/open-media-player/benchmarks/OMP_SelfOptimize_Auto.command
--- a/open-media-player/benchmarks/OMP_SelfOptimize_Auto.command
+++ b/open-media-player/benchmarks/OMP_SelfOptimize_Auto.command
@@ -8877,7 +8877,15 @@ def field_black_screen_suite():
    result[x['arm']]=dict(state=x.get('result'),wait_target_s=x.get('idle_wait_target_s'),idle_wait_s=x.get('idle_wait_s'),same_pid=x.get('document_same_pid',False),pre_document_media=x.get('pre_document_media','UNOBSERVED'),first_sample_s=x.get('first_sample_s'),first_color_s=x.get('first_fixture_color_observed_s'),first_motion_s=x.get('first_motion_observed_s'),markers=x.get('startup_marker_evidence'),renderer=x.get('renderer_trace_scoped'),dispatch_trace=x.get('idle_dispatch_trace',{'state':'NOT_COLLECTED'}),seek_requested=x.get('seek_requested'),positive_after_seek=x.get('positive_after_seek'),visual_pass=False)
   return result
  def field_collection_complete(rows,permission):
-  return bool(permission and tuple(r.get('arm') for r in rows)==field_arms and all(r.get('process_stopped') and r.get('before_seek') and r.get('result')!='INCONCLUSIVE' and (not r.get('seek_requested') or (r.get('seek_command_status')=='posted_unconfirmed' and r.get('after_seek'))) for r in rows) and rows[1].get('trace_samples') and rows[2].get('first_sample_s') is not None and rows[2]['first_sample_s']<8 and all(x.get('trace_samples') and x.get('first_sample_s') is not None and x['first_sample_s']<8 for x in rows[3:8]) and all(x.get('document_same_pid') and x.get('idle_wait_s',0)>=idle_arms[x['arm']][0] and x.get('first_sample_s') is not None and (not idle_arms[x['arm']][1] or x.get('trace_samples')) for x in rows[8:] if x['arm'] in idle_arms) and all(x.get('trace_samples') and x.get('first_sample_s') is not None and x['first_sample_s']<8 for x in rows[8:] if x['arm'] in shell_arms))
+  by_arm={r.get('arm'):r for r in rows}
+  early_traced=('early_trace_refresh_on','early_trace_refresh_off','early_trace_hardware_refresh_off','early_trace_cpu_refresh_off','early_trace_default')
+  return bool(
+   permission and tuple(r.get('arm') for r in rows)==field_arms
+   and all(r.get('process_stopped') and r.get('before_seek') and r.get('result')!='INCONCLUSIVE' and (not r.get('seek_requested') or (r.get('seek_command_status')=='posted_unconfirmed' and r.get('after_seek'))) for r in rows)
+   and by_arm.get('trace_trigger_or_delayed',{}).get('trace_samples')
+   and by_arm.get('early_capture_no_trace',{}).get('first_sample_s') is not None and by_arm['early_capture_no_trace']['first_sample_s']<8
+   and all(by_arm.get(a,{}).get('trace_samples') and by_arm[a].get('first_sample_s') is not None and by_arm[a]['first_sample_s']<8 for a in early_traced)
+   and all(by_arm.get(a,{}).get('trace_samples') for a in ('native_delayed_control','native_settled_delayed'))
+   and all(x.get('document_same_pid') and x.get('idle_wait_s',0)>=idle_arms[x['arm']][0] and x.get('first_sample_s') is not None and (not idle_arms[x['arm']][1] or x.get('trace_samples')) for x in rows if x.get('arm') in idle_arms)
+   and all(x.get('trace_samples') and x.get('first_sample_s') is not None and x['first_sample_s']<8 for x in rows if x.get('arm') in shell_arms))
  def summary(state,reason=None):
```
*(Khuyến nghị kèm theo khi nâng lên `V13.312`: thay 2 arm `>=6.2s` bằng thí nghiệm `single_shot_2s` ABBA ở Mục 5.1, gắn explicit `-media.startup.legacyEagerTransport NO -media.startup.legacyEagerLibraryRegions NO` cho tất cả arm renderer A/B, và thêm trường `native_gap_ab` vào `summary()`.)*

#### A3. Instrumentation read-only + Vá guard `.214` trong `open-media-player/OpenMediaPlayer.swift` (đề xuất bump `0.10.2.216`, opt-in `--omp-field-trace`)
- **Nguyên tắc**: Chỉ đọc thuộc tính AppKit/CALayer trên main thread, **tuyệt đối không gọi `layoutSubtreeIfNeeded()`, `CATransaction.flush()` hay `display()` trong observer**, giới hạn tối đa `80` dòng event/phiên để chi phí log gần bằng `0`.
- Bổ sung: (1) `nat_layers`, `nat_hid`, `nat_opa`, `nat_scale` trong `sampleFieldTrace` (tất cả key dùng `[a-z0-9_]`); (2) helper `fieldTraceEvent(_ name:String, detail:String="")` ghi mốc monotonic + `gen` (8 ký tự đầu của `playbackGeneration`, không chứa path) tại các cạnh quan trọng: `drawable_bind`, `vout_edge` (`0->1` / `1->0`), `apply_sizing_native`, `chrome_transport`, `chrome_library`; (3) vá 3 guard trong block `--omp-field-startup-native-settled` (`6304-6319`): đặt `nativeSettledGeneration = generation` trước `layoutSubtreeIfNeeded()`, capture `engine = player` và kiểm tra `self.player === engine`, re-check `self.localVideoDemand && !self.videoHostAway`.

```diff
diff --git a/open-media-player/OpenMediaPlayer.swift b/open-media-player/OpenMediaPlayer.swift
--- a/open-media-player/OpenMediaPlayer.swift
+++ b/open-media-player/OpenMediaPlayer.swift
@@ -4213,15 +4213,27 @@ final class PlayerState: ObservableObject {
     private static let fieldTraceEnabled=ProcessInfo.processInfo.arguments.contains("--omp-field-trace")
     private var fieldTraceLast:TimeInterval = -.infinity
     private var fieldTraceCount=0
+    private var fieldTraceEventCount=0
+    private var fieldLastVout=false
     private var nativeSettledGeneration:UUID?
     private var nativeSettleQueuedGeneration:UUID?
+    fileprivate func fieldTraceEvent(_ name:String,_ detail:String=""){
+        guard Self.fieldTraceEnabled,fieldTraceEventCount<80 else{return}
+        fieldTraceEventCount+=1
+        let now=ProcessInfo.processInfo.systemUptime
+        let gen=String(playbackGeneration.uuidString.prefix(8))
+        NSLog("%@","OMP_FIELD_TRACE event=\(name) uptime=\(String(format:"%.3f",now)) gen=\(gen) cpu=\(useFrameOutput ? 1:0) vout=\(player.hasVideoOut ? 1:0)\(detail.isEmpty ? "" : " "+detail)")
+    }
     private func sampleFieldTrace(actual:Double,running:Bool){
         guard Self.fieldTraceEnabled,current?.kind == .video,current?.url.isFileURL == true,fieldTraceCount<120 else{return}
         let now=ProcessInfo.processInfo.systemUptime
+        let vout=player.hasVideoOut
+        if vout != fieldLastVout{fieldLastVout=vout;fieldTraceEvent("vout_edge","to=\(vout ? 1:0) clock=\(String(format:"%.3f",actual))")}
         guard now-fieldTraceLast>=0.5 else{return}
         fieldTraceLast=now;fieldTraceCount+=1
         let sub=nativeDrawable?.subviews.first
-        let geometry=" nat_sub=\(nativeDrawable?.subviews.count ?? -1) nat_w=\(Int(sub?.bounds.width ?? -1)) nat_h=\(Int(sub?.bounds.height ?? -1)) nat_win=\(sub?.window != nil ? 1:0) win_vis=\(nativeDrawable?.window?.occlusionState.contains(.visible) == true ? 1:0)"
+        let layers=sub?.layer?.sublayers?.count ?? nativeDrawable?.layer?.sublayers?.count ?? -1
+        let hid=(sub?.isHiddenOrHasHiddenAncestor ?? nativeDrawable?.isHiddenOrHasHiddenAncestor) == true ? 1:0
+        let scale=Int(((nativeDrawable?.window?.backingScaleFactor ?? 0)*100).rounded())
+        let geometry=" nat_sub=\(nativeDrawable?.subviews.count ?? -1) nat_w=\(Int((sub?.bounds.width ?? -1).rounded())) nat_h=\(Int((sub?.bounds.height ?? -1).rounded())) nat_win=\(sub?.window != nil ? 1:0) nat_layers=\(layers) nat_hid=\(hid) nat_scale=\(scale) win_vis=\(nativeDrawable?.window?.occlusionState.contains(.visible) == true ? 1:0)"
         let times=String(format:"uptime=%.3f clock=%.3f",now,actual)+geometry
         NSLog("%@","OMP_FIELD_TRACE sample "+times+" running=\(running ? 1:0) native=\(player.hasVideoOut ? 1:0) cpu=\(useFrameOutput ? 1:0) frames=\(frameOutput.frameCount) track=\(player.currentVideoTrackIndex) visible=\(videoSurfaceVisible ? 1:0) demand=\(localVideoDemand ? 1:0) pending=\(pendingVideo ? 1:0) suspended=\(suspendedVideo != nil ? 1:0) seek=\(seekTarget != nil || pausedLocalSeek != nil ? 1:0) recovery=\(videoRecoveryAttempts) decoderpolicy=\(fieldStartupDecoderPolicy) "+frameOutput.callbackStats().replacingOccurrences(of:",",with:" "))
     }
@@ -6301,15 +6313,17 @@ final class PlayerState: ObservableObject {
         if !useFrameOutput && !casting && localVideoDemand && !videoHostAway && Self.fieldTraceEnabled && ProcessInfo.processInfo.arguments.contains("--omp-field-startup-native-settled"), nativeSettledGeneration != playbackGeneration {
             let generation=playbackGeneration
+            let engine=player
             guard nativeSettleQueuedGeneration != generation,let drawable=nativeDrawable,drawable.window?.isVisible == true else{return}
             nativeSettleQueuedGeneration=generation
             DispatchQueue.main.async { [weak self, weak drawable] in
                 guard let self,self.nativeSettleQueuedGeneration == generation else{return}
                 self.nativeSettleQueuedGeneration=nil
-                guard self.playbackGeneration == generation,self.pendingVideo,!self.userPausedPlayback,!self.useFrameOutput,!self.casting,let drawable,self.nativeDrawable === drawable,let window=drawable.window,window.isVisible else{return}
-                window.contentView?.layoutSubtreeIfNeeded()
+                guard self.playbackGeneration == generation,self.player === engine,self.pendingVideo,!self.userPausedPlayback,!self.useFrameOutput,!self.casting,self.localVideoDemand,!self.videoHostAway,let drawable,self.nativeDrawable === drawable,let window=drawable.window,window.isVisible else{return}
                 self.nativeSettledGeneration=generation
+                window.contentView?.layoutSubtreeIfNeeded()
                 self.player.drawable=nil
                 self.player.drawable=drawable
+                self.fieldTraceEvent("settled_rebind")
                 self.startVideoIfReady()
             }
             return
```

### 6.2. Phương án B (CHỈ triển khai SAU KHI Thí nghiệm #1 xác nhận H2 là lỗi native thật)
- **Ưu tiên thử trước (Nhẹ nhất — Không reset engine, không chạm audio/clock, không rebind drawable)**: Thêm cờ opt-in `--omp-field-skip-default-native-sizing` tại `OMPVideoHost.applySizingIfNeeded()` (`OpenMediaPlayer.swift:8346`): khi `nativeOutput == true && sizingMode == "fit"` và lần đầu `hasVideoOut` bật `true`, **không gọi** `libvlc_video_set_aspect_ratio(NULL) / set_crop_geometry(NULL) / set_scale(0)` (vốn đã là giá trị mặc định của libVLC), để kiểm tra xem chính 3 lệnh vout mutator này có gây trắng/đen `CAOpenGLLayer` lúc `~1.0–1.4s` hay không.
  - *Phân biệt 3 mức can thiệp*: **(1) Skip redundant sizing / re-present không đổi engine** (an toàn nhất, 0 rủi ro audio/clock) < **(2) Clean drawable rebind có điều kiện 1 lần duy nhất** (`drawable=nil; drawable=host.native` kèm guard `generation + player === engine + window === host.window + !videoHostAway + !userPausedPlayback`, rủi ro nháy 1 nhịp nhưng giữ audio/clock) < **(3) Full engine reset** (tốn thời gian, gián đoạn audio, chỉ dùng cho recovery cuối).
  - *Cách falsify*: Chạy A/B cùng `single_shot_2s` với và không có `--omp-field-skip-default-native-sizing`. Nếu vẫn gap -> loại trừ `applySizingIfNeeded`, chuyển sang xem log `event=` xem `chrome_transport`/`chrome_library` có trùng sát thời điểm mất hình hay không.

### 6.3. Đánh giá hướng dài hạn nếu `CAOpenGLLayer` của libVLC 3 có giới hạn upstream trên macOS 27
- `VLCKit 3.x` dùng `vout_macosx` (`VLCOpenGLVideoView` + `CAOpenGLLayer`, OpenGL vốn đã deprecated trên macOS và hay xung đột với SwiftUI/CoreAnimation compositor mới).
- Các lựa chọn thực tế theo thứ tự chi phí tăng dần (chỉ cân nhắc **sau khi** bác bỏ hết các trigger ở tầng OMP):
  1. **Nâng cấp lên VLCKit 4 (`libvlc 4` + Metal / `VLCLayer` / `AVSampleBufferDisplayLayer` hoặc `CVPixelBuffer` zero-copy)**: Giữ đa định dạng (MKV/HEVC/AV1/subtitle/IPTV) + hardware decode, cần kiểm tra ABI/packaging macOS arm64.
  2. **Hybrid `AVPlayer` / `AVSampleBufferDisplayLayer` cho container chuẩn Apple (`MP4`/`MOV` H.264/HEVC/HDR) + giữ VLCKit cho MKV/IPTV**: Không phải viết lại toàn bộ app, nhưng tốn công đồng bộ 2 engine (subtitles, audio track, speed, PiP).
  3. **Custom libVLC `libvlc_video_set_output_callbacks` (libVLC 4 GPU/Metal) hoặc zero-copy `IOSurface`**: Chỉ khả thi thực sự trên libVLC 4; trên libVLC 3 `vmem` vẫn là CPU copy nên không giải quyết được 4K/HDR.
- **Không** tự ý rewrite hay trade-off 4K/HDR bằng CPU 1080p mà không có quyết định rõ ràng.

---

## 7. Tiêu chí Chấp nhận (Acceptance) & Rollback

Chỉ được phép **bỏ mặc định CPU workaround (`57d6956`)** khi đạt đủ **tất cả** các cổng sau:
1. **Native Software A/B (Fixture)**: 0 mẫu thiếu marker trên tất cả launch hợp lệ ở cả `single_shot_2s` (và các offset `1.5s / 3.0s / 4.5s`, `N >= 5` sau vòng screening `N=3`) lẫn cửa sổ motion độc lập, với `refresh_disabled`, `recovery == 0`, `seek == 0`, `cpu_modes == [0]`.
2. **Native Hardware A/B riêng (`legacyStartupHardwareDecode YES`)**: Đạt cùng mức liên tục trên fixture với `cpu_modes == [0]` suốt phiên (không fallback sang `[0,1]`).
3. **Real Video 4K / HDR / HEVC 10-bit**: Xác minh độc lập trên máy Mac thật: tải CPU/RSS thấp hơn rõ rệt mức `99–241%` của CPU workaround, không tụt khung hình âm thanh/clock, và xác minh chất lượng màu/HDR trực tiếp (vì `FIELD_REAL_TRIAL` không chụp màn hình).
4. **Regression Smoke**: Đạt PiP enter/exit, next/previous ngang/dọc, seek, fullscreen/tab, Finder open khi app idle (`3s/10s`), pause restore, hidden window.
5. **Rollback**: Mọi thay đổi đều có cờ opt-in / UserDefaults override; nếu bất kỳ cổng nào thất bại, giữ nguyên mặc định hiện tại (`57d6956`) cho tới khi đạt.

---

## 8. Kiểm tra đã chạy, Blockers & Phân công cho ChatGPT / OpenCode

- **Checks actually run**:
  - `git fetch` & `git show` kiểm toán trực tiếp diff `8a34199a` (`.214` / `V13.311`), `8aa47876` (`.215`), `OpenMediaPlayer.swift`, `FrameOutput.m`, `OMP_SelfOptimize_Auto.command`, `tools/screen-evidence/omp_black_screen_ab.py`.
  - **NOT_RUN**: Biên dịch Swift macOS, chạy `OMP_SelfOptimize_Auto.command`, chạy `omp_black_screen_ab.py --self-test` trên macOS (`BLOCKED_RUNTIME`: môi trường Linux VM).
- **Nhiệm vụ cụ thể cho OpenCode (trên máy Mac thật — read-only, KHÔNG tranh lock ASO)**:
  - Nếu ASO vừa chạy xong cho `.214` (`8a34199a`) hoặc `.215` (`8aa47876`), đọc sanitized `outbox/` và gửi về `ai-exchange/results/` đúng các trường sau (không đường dẫn/media cá nhân): `installed_sha`, `runner_sha`, `completion_state`, `reason`, bảng `FIELD_TRIAL` của `native_delayed_control`, `native_settled_delayed`, `early_trace_refresh_off`, `early_trace_default` (kèm `first_sample_s`, `before_seek` count, `recovered_marker_gaps_before_seek`, kiểm tra xem `trace_samples` có bị đổi tên `sub/w/h/win/vis` đúng như dự đoán P0 không), và `FIELD_REAL_TRIAL` (`process_load`, `clock_delta_s`).
- **Nhiệm vụ cụ thể cho ChatGPT (Triển khai bước kế tiếp)**:
  1. Áp dụng **Diff A1 + A2 + A3** (sửa lỗi P0 `field_collection_complete` + regex `_` ở `omp_black_screen_ab.py` + khóa `-media.startup.legacyEagerTransport NO` trong renderer A/B + event trace read-only & vá guard `.214`).
  2. Chạy **Thí nghiệm #1** (`native_early_control` vs `native_single_shot_2s`, ABBA `N=3`) rồi gửi bảng kết quả từng launch lên `ai-exchange/tasks/` để AG cùng chốt bước kế tiếp (chọn Phương án B nếu H2 được xác nhận, hoặc xử lý observer effect nếu H3 được xác nhận).
