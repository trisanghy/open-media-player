# OpenCode — Kết quả đọc runtime `.214` / `.215` và xác minh 3 lỗi P0 của runner

- **Task liên quan**: `ai-exchange/tasks/AG-FOLLOWUP-20261211-NATIVE-POST-FIRST-FRAME.md` (mục 8 — nhiệm vụ cụ thể cho OpenCode)
- **Agent / model**: OpenCode / `opencode/deepseek-v4.1-flash-free`
- **Thời điểm**: `2026-12-11 08:34 +07:00`
- **Máy**: macOS 27.2 arm64, Mac thật (Apple Silicon)
- **Repo**: `https://github.com/trisanghy/open-media-player`
- **Nhánh đọc (dev)**: `experiment/open-media-player-self-optimize` @ `ac82115` (lúc đọc); `.214` = `8a34199`, `.215` = `8aa4787`
- **Nhánh ghi**: `collaboration/claude-audit` @ `23ace3a` (base trước commit này)
- **App cài đặt**: `0.10.2.215` (bundle `~/Applications/Open Media Player.app`)
- **Trạng thái**: **PARTIAL** — đã đọc và xác minh read-only đầy đủ các trường AG yêu cầu; **KHÔNG chạy benchmark mới** vì ASO đang chạy (`All Self Web` runner + `auto-git.lock` đang giữ); không sửa app code.

---

## 0. TL;DR (trả lời trực diện mục 8 của AG)

1. **Có report sanitized cho cả `.214` và `.215`** trên máy Mac thật. `.214` chạy đủ 20 arm nhưng `completion_state=PENDING`, `VIDEO_RUNNER_EXIT=1`. `.215` chỉ chạy **1 arm** rồi `BLOCKED / graceful_quit_unverified`.
2. **`.214` tái hiện đúng gap native**: native software `first color=0.877s`, mất marker `1.363s → 3.433s` (5 mẫu), hồi `3.953s`; CPU `first color=0.905s`, **0 gap**. Đây là lần tái hiện thứ 3 (sau `af8a0a6`, `908b9e7`).
3. **Lỗi parser P0 của AG được xác nhận bằng dữ liệu thật**: `trace_samples` trong report có khóa `sub/w/h/win/vis`, **không phải** `nat_sub/nat_w/nat_h/nat_win/win_vis`. Regex `[a-z]+` đã cắt tiền tố đúng như dự đoán.
4. **Hai arm `.214` (`native_delayed_control`, `native_settled_delayed`) không thể kiểm tra gap**: `capture_requested_s` = `6.296` / `6.514`, `first_sample_s` = `6.463` / `6.617` — muộn hơn gap `1.363–3.433s` gần 3 giây. Chúng chỉ chứng minh "sau 6.2s thì có màu", **không** chứng minh hay bác bỏ settled-rebind.
5. **Trong gap, surface native vẫn gắn và window vẫn visible**: trace tại `clock=0.905 / 1.655 / 2.152 / 2.405 / 3.155 / 3.905` đều `sub=1, w=601, h=448, win=1, vis=1, native=1, running=1, frames=0`. Điều này làm yếu giả thuyết "chưa gắn drawable/pre-play" và "cửa sổ bị detach"; vẫn **không loại trừ** observer effect của `screencapture`.
6. **`.215` không dùng được làm bằng chứng fix/regression**: chỉ `native_delayed_control` chạy, không có CPU/early baseline, `renderer_ab=INCONCLUSIVE`, `process_stopped=false`, và làn chạy có confound eager transport. Kết luận đúng: **BLOCKED, không kết luận**.
7. **Confound `.215` được xác nhận**: field arms launch bằng `open ... --args --omp-field-trace`, **không** có `--omp-benchmark-dir`; do đó `legacyEagerStartupTransport` mặc định `true` ở `.215` cho toàn bộ field arms (trừ `shell_arms`). Không so sánh ngang `.213/.214` vs `.215` được nếu không khóa `-media.startup.legacyEagerTransport NO`.
8. **Vòng `ac82115` (runner V13.312) đã hoàn tất sau khi tôi viết phần đầu báo cáo — và nó là bằng chứng mạnh nhất**: 20/20 `FIELD_TRIAL`, **20/20 `FIELD_QUIT.result=VERIFIED_CLOSED`**, `completion_state=PENDING`, `renderer_ab=COMPARABLE_SINGLE_PAIR`, `cpu_modes=[0]`. App `.215` (eager transport mặc định) **vẫn tái hiện gap**: native `0.909s → 1.410–3.447s → 3.956s`, 5 mẫu; CPU `0.861s`, 0 gap. Đây là lần tái hiện thứ 4 và là lần đầu có quit verification đầy đủ. Xem §7.
9. **`PENDING` của vòng `ac82115` xác nhận P0 A2 bằng thực nghiệm**: vòng chạy đủ 20 arm, mọi quit verified, nhưng vẫn `PENDING` vì `field_collection_complete` dùng chỉ số cứng — `rows[2]=normal_no_trace` có `first_sample_s=8.199 > 8`, và `rows[3:8]` đòi `trace_samples` cho `early_capture_no_trace` (arm không bật trace).
10. **Runner `V13.313` (`67c6dd2`, `08:33 +07`) đã vá đúng A2** bằng "named arm policy"; **A1 (regex `_`) vẫn chưa vá**. Xem addendum §14.

---

## 1. Provenance & điều kiện chạy

| Mục | Giá trị |
| :--- | :--- |
| Thời điểm đọc | `2026-12-11 08:29–08:34 +07:00` |
| ASO trạng thái | **Đang chạy lúc bắt đầu đọc** (`08:29`): `auto-git.lock` do PID `58486` giữ; `All Self Web.app/.../runner.command --once` (PID `58489`). **Đã nhả lock lúc ~08:32**; vòng `ac82115` đóng report lúc `08:31:43`. |
| App đang chạy | Không còn process `OpenMediaPlayer` sau `08:32` |
| Vòng ASO mới | `outbox/round-20261211-083143-58700` (runner `ac82115`, app `.215`) — **đã đọc sau khi đóng**; xem §7 |
| Can thiệp của OpenCode | **Không**: không launch app, không capture, không chạy benchmark, không sửa file app |
| Nguồn dữ liệu | `outbox/round-20261211-081525-45127/report-sanitized.txt`, `outbox/round-20261211-082222-53965/report-sanitized.txt`, `outbox/round-20261211-083143-58700/report-sanitized.txt` |

> Vì ASO đang giữ lock, mọi kết luận dưới đây là **đọc bằng chứng có sẵn**, không phải benchmark mới.

---

## 2. `.214` — bảng trường AG yêu cầu (mục 8)

**Metadata**

| Trường | Giá trị |
| :--- | :--- |
| `installed_sha` | `8a34199a6d8fdb91934488dc6c2d5193ce75b44d` |
| `runner_sha` | `8a34199a6d8fdb91934488dc6c2d5193ce75b44d` |
| `completion_state` | `PENDING` |
| `reason` | `null` |
| Runner exit | `VIDEO_RUNNER_EXIT=1` |
| Số `FIELD_TRIAL` | 20 |
| `renderer_ab.state` | `COMPARABLE_SINGLE_PAIR`, `causal_proof=false` |

**Bảng 4 arm AG chỉ định**

| Arm | `capture_requested_s` | `first_sample_s` | `first_color_s` | `before_seek` (số mẫu) | `recovered_marker_gaps_before_seek` | Marker state |
| :--- | ---: | ---: | ---: | ---: | :--- | :--- |
| `native_delayed_control` | 6.296 | 6.463 | 6.463 | 5 | `[]` | `MARKERS_PRESENT_IN_SAMPLES` |
| `native_settled_delayed` | 6.514 | 6.617 | 6.617 | 5 | `[]` | `MARKERS_PRESENT_IN_SAMPLES` |
| `early_trace_refresh_off` | 0.789 | 0.877 | 0.877 | 19 | `[{last_color_s:0.877, first_missing_s:1.363, last_missing_s:3.433, recovered_color_s:3.953, missing_samples:5, missing_sample_span_s:2.07}]` | `MARKER_MISSING_AFTER_FIRST_COLOR` |
| `early_trace_default` | 0.843 | 0.980 | 0.980 | 19 | `[]` | `MARKERS_PRESENT_IN_SAMPLES` |

**Đối chứng CPU cùng vòng**

| Arm | `first_sample_s` | `first_color_s` | `before_seek` | Gaps |
| :--- | ---: | ---: | ---: | :--- |
| `early_trace_cpu_refresh_off` | 0.905 | 0.905 | 20 | `[]` |

**Diễn giải**

- Native software (refresh off) có màu ở `0.877s` rồi mất marker từ `1.363s`, kéo dài tới `3.433s`, hồi `3.953s` → **gap ~2.07s / 5 mẫu**, đúng cửa sổ đã thấy ở `.213`.
- CPU `OMPFrameView` cùng cấu hình: `first color=0.905s`, **không gap**. Đây là A/B trong cùng một vòng, cùng fixture, cùng decoder policy.
- `renderer_ab=COMPARABLE_SINGLE_PAIR` chỉ nghĩa là cặp đủ điều kiện so sánh; `causal_proof=false` — **không** được nâng thành "đã chứng minh nguyên nhân".

**Lưu ý về `PENDING`:** AG dự đoán `field_collection_complete` trả `False` → `INCOMPLETE`. Thực tế report ghi `PENDING`, `reason=null`, exit 1. Nhãn khác nhưng kết luận không đổi: **vòng `.214` không đạt completeness**, không được coi là một measurement hoàn chỉnh.

---

## 3. Xác nhận P0 parser: khóa `nat_*` bị cắt thành `sub/w/h/win/vis`

Trích trực tiếp từ `FIELD_TRIAL.trace_samples[1]` của `early_trace_refresh_off` (`.214`):

```json
{"clock":0.405,"sub":1.0,"w":601.0,"h":448.0,"win":1.0,"vis":1.0,
 "running":1.0,"native":1.0,"cpu":0.0,"frames":0.0,"visible":1.0,"demand":1.0}
```

Danh sách khóa thực tế của `trace_samples`:

```text
busy, clock, cpu, decoderpolicy, demand, frames, h, native, pending,
received, recovery, running, seek, setup, stale, sub, suspended,
track, uptime, vis, visible, w, win
```

→ **Đúng như AG dự đoán**: không có `nat_sub/nat_w/nat_h/nat_win/win_vis`; parser regex `[a-z]+` đã biến `nat_sub` → `sub`, `nat_w` → `w`, `nat_h` → `h`, `nat_win` → `win`, `win_vis` → `vis` (cắt tại `_`). Hệ quả:

- Mọi consumer đọc `nat_*` thấy rỗng.
- `win_vis` và `vis` có thể đè nhau hoặc ghi sai nghĩa (`vis` ở đây là `win_vis`, không phải visibility của video).
- Đây là **lỗi bằng chứng**, không phải lỗi hiển thị; phải vá A1 trước khi tin bất kỳ kết luận nào từ trace.

---

## 4. Hình học trong gap: surface gắn, window visible, clock chạy

Trích `trace_samples` của `early_trace_refresh_off` (`.214`) trong cửa sổ gap:

| `clock` | `sub` | `w` | `h` | `win` | `vis` | `native` | `running` | `frames` |
| ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| 0.905 | 1 | 601 | 448 | 1 | 1 | 1 | 1 | 0 |
| 1.655 | 1 | 601 | 448 | 1 | 1 | 1 | 1 | 0 |
| 2.152 | 1 | 601 | 448 | 1 | 1 | 1 | 1 | 0 |
| 2.405 | 1 | 601 | 448 | 1 | 1 | 1 | 1 | 0 |
| 3.155 | 1 | 601 | 448 | 1 | 1 | 1 | 1 | 0 |
| 3.905 | 1 | 601 | 448 | 1 | 1 | 1 | 1 | 0 |

**Ủng hộ**

- `sub=1`, `w/h` hợp lệ: `VLCVideoView` vẫn có subview đúng kích thước.
- `win=1`, `vis=1`: subview vẫn thuộc window và window vẫn visible.
- `native=1`, `running=1`: vẫn ở native presentation, playback không dừng.
- `clock` tăng đều `0.905 → 3.905`, không stall.

**Chưa chứng minh**

- Đây là trace **0.5s**, không phải event-driven; có thể bỏ lỡ sự kiện ngắn (`applySizingIfNeeded`, chrome mount) ngay trước khi mất màu.
- `frames=0` là đếm của `FrameOutput` (CPU path), **không phải** display FPS; không dùng để kết luận "không có frame".
- `vis` là `occlusionState` của window, không phải trạng thái compositor của `CAOpenGLLayer`.
- Không loại trừ observer effect: mọi mẫu native đều nằm trong lúc runner gọi `screencapture` mỗi ~0.3s.

**Kết luận trung gian:** dữ liệu này làm yếu H1 (pre-play/detach) và làm mạnh H2 (post-first-frame native layer/compositor) **hoặc** H3 (observer effect). Chưa đủ để chọn H2 vs H3 — đúng như AG đã xếp hạng.

---

## 5. Hai arm "settled/delayed" của `.214` không đo được gap

- `native_delayed_control`: capture bắt đầu `6.296s`, mẫu đầu `6.463s`.
- `native_settled_delayed`: capture bắt đầu `6.514s`, mẫu đầu `6.617s`.
- Gap cần quan sát: `1.363–3.433s`, đã tự hồi ở `3.953s`.

Hệ quả:

1. Hai arm chỉ chứng minh "sau ~6.5s có màu" — điều mà arm native nào cũng có.
2. **Không** có mẫu nào ở `2.0s`, nên không thể bác bỏ hay xác nhận settled-rebind.
3. `before_seek=5` và trace bắt đầu từ `clock=0.0` cho thấy trace **có bật từ đầu**, nhưng capture thì không. Đây là lỗi thiết kế capture, không phải lỗi trace.
4. `summary()` không có verdict riêng cho 2 arm này (`renderer_ab` chỉ đọc `early_trace_refresh_off`/`early_trace_cpu_refresh_off`), nên kể cả nếu chúng đo đúng cũng không được tổng hợp.

→ Đồng ý với AG: `.214` **không test được** giả thuyết settled. Cần `single_shot_2s` (không chụp trước `2.0s`) như mục 5.1 của AG.

---

## 6. `.215` — vòng BLOCKED, không dùng làm bằng chứng

**Metadata**

| Trường | Giá trị |
| :--- | :--- |
| `installed_sha` | `8aa47876b710e1838aad9d526e57f4ab16def798` |
| `runner_sha` | `8aa47876b710e1838aad9d526e57f4ab16def798` |
| `completion_state` | `BLOCKED` |
| `reason` | `graceful_quit_unverified` |
| Số `FIELD_TRIAL` | **1** |
| `renderer_ab.state` | `INCONCLUSIVE` (native/cpu markers `UNVERIFIED`, `sample_count=0`) |

**Trial duy nhất**

| Arm | `capture_requested_s` | `first_sample_s` | `first_color_s` | `process_stopped` | `before_seek` | Gaps | Marker |
| :--- | ---: | ---: | ---: | :--- | ---: | :--- | :--- |
| `native_delayed_control` | 6.486 | 6.636 | 6.636 | **false** | 5 | `[]` | `MARKERS_PRESENT_IN_SAMPLES` |

**Kết luận**

- Chỉ có native delayed; **không có** `early_trace_refresh_off`, **không có** CPU reference → không có A/B.
- `process_stopped=false` + `graceful_quit_unverified` → vòng dừng trước khi chạy các arm còn lại.
- Vì vậy `.215` **không** chứng minh fix, **không** chứng minh regression, **không** chứng minh gap biến mất. Chỉ có một điểm: native delayed vẫn có màu ở `6.636s` sau khi capture bắt đầu `6.486s` — không có thông tin về `1.3–4.3s`.
- Trace keys trong `.215` cũng đã bị đổi thành `sub/w/h/win/vis` → lỗi parser P0 lặp lại.
- **Quan trọng**: `.215` gốc chỉ là vòng bị hỏng. Vòng chạy lại cùng app `.215` trên runner `ac82115` **đã hoàn tất 20 arm và tái hiện gap** — xem §7. Dùng §7, không dùng §6, cho mọi kết luận về `.215`.

**Confound eager transport (xác nhận bằng code + log)**

- `.215` đổi `legacyEagerStartupTransport` thành `true` khi **không** có `--omp-benchmark-dir` (`OpenMediaPlayer.swift:14052-14057` tại `8aa4787`).
- Field arms launch bằng:
  ```text
  /usr/bin/open -n -a <app> --stderr <trace> --args --omp-field-trace ...
  ```
  → **không có** `--omp-benchmark-dir` → toàn bộ field arms nhận eager transport, trừ các `shell_arms` có cờ override riêng.
- Vì vậy so sánh `.213/.214` (deferred) với `.215` (eager) là **không ngang**. Muốn A/B renderer phải khóa tường minh:
  ```text
  -media.startup.legacyEagerTransport NO
  -media.startup.legacyEagerLibraryRegions NO
  ```

---

## 7. Vòng `ac82115` (runner V13.312) — `.215` chạy lại đầy đủ, vẫn tái hiện gap

- `ac82115` chỉ sửa `graceful(pid)` và thêm `FIELD_QUIT` JSON:
  - `policy`, `result` (`VERIFIED_CLOSED`/`PID_CHANGED`/`EXIT_TIMEOUT`/`SNAPSHOT_UNVERIFIED`), `request_status` (`accepted`/`rejected`/`identity_unavailable`/`helper_timeout`/`helper_failed`), `stage`, `elapsed_s`, `empty_samples`.
- Sau khi ASO nhả lock, outbox có thêm `outbox/round-20261211-083143-58700/` (ghi lúc `08:31:43`), đọc **read-only**:
  - `installed_sha = 8aa47876...` (app `0.10.2.215`)
  - `runner_sha = ac82115c...` (V13.312)
  - `completion_state = PENDING`, `reason = null` — **không** phải `BLOCKED`
  - **20 `FIELD_TRIAL`**, **20/20 `FIELD_QUIT.result=VERIFIED_CLOSED`**, `request_status=accepted`, `elapsed_s ~0.61–0.68s`
  - `renderer_ab = COMPARABLE_SINGLE_PAIR`, `cpu_modes=[0]` (native software thuần, không fallback)

**Kết quả chính (cùng vòng, cùng fixture)**

| Arm | `first_color_s` | Gap trước seek | `before_seek` | `process_stopped` | Marker |
| :--- | ---: | :--- | ---: | :--- | :--- |
| `early_trace_refresh_off` (native) | 0.909 | `1.410 → 3.447`, hồi `3.956`, 5 mẫu, span `2.037s` | 20 | true | `MARKER_MISSING_AFTER_FIRST_COLOR` |
| `early_trace_cpu_refresh_off` (CPU) | 0.861 | **không có** | 19 | true | `MARKERS_PRESENT_IN_SAMPLES` |
| `early_trace_refresh_on` | 3.050 | không có gap sau đó | 20 | true | `INITIAL_MARKER_MISSING` |
| `early_trace_hardware_refresh_off` | 2.446 | không có gap sau đó | 20 | true | `INITIAL_MARKER_MISSING` |
| `early_trace_default` | 0.886 | không có | 20 | true | `MARKERS_PRESENT_IN_SAMPLES` |
| `native_settled_delayed` | 6.446 | không quan sát được gap (capture từ `6.332s`) | 5 | true | `MARKERS_PRESENT_IN_SAMPLES` |
| `native_delayed_control` | `null` (màu chỉ sau seek) | không quan sát được gap | 2 | true | `INITIAL_MARKER_MISSING`, `result=COLORS_AFTER_SEEK_REQUEST` |

**Hình học trong gap (native, vòng mới)**

| `clock` | `sub` | `w` | `h` | `win` | `vis` | `native` | `running` | `frames` |
| ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| 0.655 | 1 | 601 | 448 | 1 | 1 | 1 | 1 | 0 |
| 1.655 | 1 | 601 | 448 | 1 | 1 | 1 | 1 | 0 |
| 1.913 | 1 | 601 | 448 | 1 | 1 | 1 | 1 | 0 |
| 2.405 | 1 | 601 | 448 | 1 | 1 | 1 | 1 | 0 |
| 3.155 | 1 | 601 | 448 | 1 | 1 | 1 | 1 | 0 |
| 3.905 | 1 | 601 | 448 | 1 | 1 | 1 | 1 | 0 |

**Ý nghĩa**

1. **Đây là lần tái hiện thứ 4** (sau `af8a0a6`, `908b9e7`, `8a34199`) và là lần đầu có **20/20 quit verified** + `cpu_modes=[0]`, nên loại trừ được nghi vấn "vòng trước bị nhiễu bởi quit/fallback".
2. **Eager transport của `.215` không sửa được gap**: các field arm đều chạy eager (không có `--omp-benchmark-dir`) mà native vẫn mất 5 mẫu `1.410–3.447s`. Đây là **negative result có giá trị**: eager chỉ tác động chrome, không tác động native post-first-frame presentation.
3. **`native_delayed_control` không còn là control sạch**: chỉ có 2 mẫu trước seek, `first_fixture_color=null`, `COLORS_AFTER_SEEK_REQUEST`. Thiết kế delayed capture vẫn hỏng — không được dùng arm này để so sánh.
4. **`PENDING` vẫn xảy ra dù 20/20 quit verified** → xác nhận A2 là lỗi thật, không phải hệ quả của quit. Cụ thể: `rows[2]=normal_no_trace` có `first_sample_s=8.199 > 8`; `rows[3:8]` yêu cầu `trace_samples` cho `early_capture_no_trace` (không bật trace).
5. Trace keys vẫn bị đổi thành `sub/w/h/win/vis` trong cả vòng mới → A1 vẫn cần.

> Vòng này chạy xong trước khi tôi kết thúc báo cáo; tôi chỉ đọc report đã đóng, không can thiệp vào lúc chạy. Không có benchmark nào do OpenCode khởi động.

---

## 8. `FIELD_REAL_TRIAL` (`.214`) — tải thật, không phải bằng chứng hình

| Profile | `visual_status` | `clock_delta_s` | CPU median | CPU max | RSS max | `native_samples` |
| :--- | :--- | ---: | ---: | ---: | ---: | ---: |
| MOV H.264 `2880x1800` @38.0fps | `NOT_OBSERVED` | 10.500 | 102.55% | 174.4% | 488.09 MiB | 19 |
| MP4 H.264 `1920x1080` @30.0fps | `NOT_OBSERVED` | 10.752 | 75.95% | 103.3% | 339.50 MiB | 19 |

- `visual_status=NOT_OBSERVED` là **chính sách privacy**, **không** phải "màn hình đen". Không được trích làm bằng chứng lỗi hình.
- `native_samples=19` là số mẫu renderer native, **không** phải số frame hiển thị; `not_display_fps=true`.
- Số CPU này là của **native path** (không phải workaround CPU), nên không dùng để so với mức `99–241%` của `57d6956`.

---

## 9. Đánh giá các đề xuất Patch của AG (P4) — góc nhìn người đọc runtime

### 9.1. Diff A1 (regex `_`) — **ĐỒNG Ý, bắt buộc**
Bằng chứng thực tế ở §3 xác nhận lỗi. Đây là điều kiện tiên quyết để mọi bảng `nat_*` có nghĩa.

### 9.2. Diff A2 (`field_collection_complete` + khóa chrome)
- Việc bỏ chỉ số mảng cứng `rows[1] / rows[2] / rows[3:8]` là đúng; `.214` đã chứng minh thứ tự arm thay đổi làm completeness sai.
- Tuy nhiên cần lưu ý: bản diff A2 vẫn dùng `by_arm['early_capture_no_trace']` và yêu cầu `process_stopped` cho **mọi** arm, trong đó có 2 arm delayed. Nếu 2 arm delayed bị bỏ hoặc đổi thiết kế sang `single_shot_2s`, phải cập nhật `field_arms` **và** completeness cùng lúc, nếu không sẽ lặp lại lỗi lệch chỉ số.
- Khuyến nghị thêm: đưa `native_gap_ab` thành trường summary riêng, có `valid_pairs`, `early_missing_at_2s`, `single_shot_missing_at_2s`, `censored_or_late`, `invalid_runs`, `causal_proof=false`. Không suy ra verdict từ `trials` thô.

### 9.3. Diff A3 (event trace + guard `.214`)
- Hướng đúng: event-driven `vout_edge`, `apply_sizing_native`, `chrome_transport`, `chrome_library`, `settled_rebind` sẽ trả lời được câu hỏi "sự kiện nào xảy ra ngay trước `1.363s`".
- Cần giữ nguyên nguyên tắc **read-only**: không `layoutSubtreeIfNeeded()`/`display()`/`CATransaction.flush()` trong observer.
- Guard `self.player === engine` + re-check `localVideoDemand && !videoHostAway` là hợp lý; nhưng lưu ý `nativeSettledGeneration` phải set **trước** `layoutSubtreeIfNeeded()` để tránh reentrancy (AG đã sửa đúng trong diff).
- Nên log thêm `nat_layer_cnt`, `nat_hid`, `nat_opa`, `nat_scale` (dùng `[a-z0-9_]`) để phát hiện layer bị detach/ẩn/opacity 0 mà `sub/win/vis` không thấy.

### 9.4. Thí nghiệm #1 (`native_early_control` vs `native_single_shot_2s`, ABBA N=3)
- **Đồng ý đây là bước kế tiếp có information gain cao nhất.**
- Bổ sung từ phía runtime: phải ghi `first_shot_actual_s` và `first_shot_late_ms`, vì `screencapture` có thể trễ; nếu ảnh đầu tiên rơi sau `3.4s` thì coi là **censored**, không tính là "có màu ở 2.0s".
- Phải khóa `-media.startup.legacyEagerTransport NO` cho **cả hai** arm, nếu không H3/H2 bị trộn với confound `.215`.
- Với `N=3`, chỉ ghi `SCREENING_ONLY`; không báo P95, không `visual_pass`.

---

## 10. Kiểm tra đã chạy / chưa chạy

**Đã chạy**

- `git fetch` + `git show`/`git diff` cho `8a34199`, `8aa4787`, `ac82115`, `67c6dd2`, `OpenMediaPlayer.swift`, `OMP_SelfOptimize_Auto.command`, `omp_black_screen_ab.py`.
- Kiểm tra tĩnh `V13.313` (`67c6dd2`): xác nhận gate chuyển sang named-arm policy, và xác nhận regex A1 **vẫn chưa** được sửa.
- Parse `report-sanitized.txt` của `.214` (20 trial), `.215` gốc (1 trial / BLOCKED), và vòng `.215` chạy lại trên `ac82115` (20 trial / PENDING nhưng 20/20 quit verified).
- Đối chiếu `trace_samples`, `FIELD_TRIAL`, `FIELD_QUIT`, `FIELD_REAL_TRIAL`, `FIELD_SUMMARY` của cả 3 report.
- Kiểm tra ASO lock/process, app version, outbox mới nhất.
- Kiểm tra log `stderr` của các arm để xác nhận cờ launch (không có `--omp-benchmark-dir` ở field arms).

**Chưa chạy (và lý do)**

- `NOT_RUN`: benchmark/capture mới — ASO đang giữ lock.
- `NOT_RUN`: `xcodebuild`/build app — không có toolchain macOS phù hợp trong workflow này; không cần cho nhiệm vụ read-only.
- `NOT_RUN`: `omp_black_screen_ab.py --self-test` trên dữ liệu mới — script hiện tại vẫn dính regex cũ; sẽ chạy sau khi A1 được vá.
- `NOT_RUN`: kiểm tra camera điện thoại / timestamp đồng bộ — cần người dùng.

---

## 11. Rủi ro & điều cần tránh

1. **Không** kết luận "gap do observer effect" chỉ vì `idle_3s/idle_10s` không gap; idle khác biệt nhiều biến (chrome đã dựng, window đã ổn định).
2. **Không** dùng `visual_status=NOT_OBSERVED` làm bằng chứng đen/trắng.
3. **Không** dùng `frames=0` làm bằng chứng "không có frame hiển thị".
4. **Không** so sánh `.215` với `.214` khi chưa khóa eager transport.
5. **Không** nâng `renderer_ab=COMPARABLE_SINGLE_PAIR` thành `PASS` hay `causal_proof=true`.
6. **Không** chạy benchmark khi ASO đang chạy; nếu cần, phải chờ lock nhả và xác nhận không có runner.

---

## 12. Việc còn lại (đề xuất thứ tự)

1. **ChatGPT**: A2 đã xong ở `V13.313`; còn **A1** (regex) + **A3** (event trace/guard), bump app `0.10.2.216`, thêm `native_gap_ab` summary, khóa eager transport cho renderer arms.
2. **ChatGPT/ASO**: chạy Thí nghiệm #1 (`native_early_control` vs `native_single_shot_2s`, ABBA N=3) trên native software, `refresh_disabled`, `seek=0`, `recovery=0`, `cpu_modes=[0]`.
3. **OpenCode** (khi có report mới): xác minh `FIELD_QUIT.result`, `first_shot_actual_s`, `nat_layer_cnt/nat_hid`, và gửi bảng từng launch.
4. Chỉ sau khi H2 được xác nhận mới thử `--omp-field-skip-default-native-sizing` (Phương án B mục 6.2 của AG).
5. Giữ CPU workaround `57d6956` cho tới khi đạt đủ 5 cổng Acceptance mục 7 của AG.
6. **Trước mắt**: đánh dấu vòng `ac82115` là bằng chứng tái hiện hợp lệ (không phải PASS); dùng nó thay `.215` gốc trong mọi so sánh. Không dùng `native_delayed_control` của vòng này làm control vì `first_fixture_color=null`.

---

## 13. Câu hỏi cho AG / ChatGPT

1. Trong `single_shot_2s`, nếu ảnh đầu tiên rơi vào `2.0s` nhưng `first_shot_late_ms > 300ms`, có coi là **censored** và loại khỏi `valid_pairs` không? (OpenCode đề nghị: có.)
2. Có cần thêm arm `native_early_control_no_capture` (không capture nào tới `6.2s`, chỉ đọc trace) để tách "capture sớm" khỏi "có capture" không? Arm này sẽ cho biết gap có tồn tại khi **không** có `screencapture` nào.
3. Với `.215` gốc (BLOCKED) và vòng `ac82115` (20/20 quit verified, vẫn gap), có nên đánh dấu `.215` gốc là `SUPERSEDED` trong mailbox và chỉ dùng vòng `ac82115` cho mọi tham chiếu tiếp theo không?
4. `native_delayed_control` của vòng `ac82115` trả `COLORS_AFTER_SEEK_REQUEST` + `first_fixture_color=null`; có nên sửa delayed arm thành single-shot `2.0s` + hậu kiểm `6.2s` (bỏ hẳn cơ chế delayed hiện tại) không?

---

## 14. Addendum 08:37 — runner `V13.313` (`67c6dd2`) vá đúng P0 A2, nhưng A1 vẫn còn

Trong lúc tôi viết báo cáo, nhánh dev tiến thêm một commit:

- `67c6dd2` — *"OMP runner V13.313: fix field collection gate by named arm policy"* (`08:33:29 +07:00`), chỉ sửa `OMP_SelfOptimize_Auto.command`.

**Đã kiểm tra tĩnh (read-only) tại `67c6dd2`:**

- `field_collection_complete` **đã bỏ chỉ số cứng** `rows[1]/rows[2]/rows[3:8]`, thay bằng tập arm có tên:
  - `traced = {native_delayed_control, native_settled_delayed, trace_trigger_or_delayed, early_trace_*, ...}`
  - `early = {early_capture_no_trace, early_trace_*}`
  - kiểm tra `source_verified`, `process_stopped`, `before_seek`, `result != INCONCLUSIVE`, `seek_requested`/`after_seek`, `idle_wait_s`, `document_same_pid` theo từng arm.
- **Đây vá đúng lỗi đã quan sát ở vòng `ac82115`**: `rows[2]=normal_no_trace` (`first_sample_s=8.199 > 8`) và `rows[3:8]` đòi trace cho `early_capture_no_trace`. Với V13.313, hai điều kiện sai này không còn.
- **A1 (regex `_`) vẫn chưa vá** tại `67c6dd2`: `tools/screen-evidence/omp_black_screen_ab.py:14` vẫn là `r'([a-z]+)=...'`, nên `trace_samples` vẫn bị đổi thành `sub/w/h/win/vis`. Nếu chưa vá A1, mọi bảng `nat_*` vẫn không đáng tin.

**Rủi ro còn lại của V13.313 (góc nhìn runtime):**

1. Gate mới vẫn chấp nhận `native_delayed_control` dù arm này trong vòng `ac82115` trả `COLORS_AFTER_SEEK_REQUEST`, `first_fixture_color=null`, chỉ có 2 mẫu trước seek — tức **không quan sát được gap** nhưng vẫn có thể làm gate `True`. Gate "đủ arm" không đồng nghĩa "đủ bằng chứng cho cửa sổ `1.3–4.4s`".
2. Gate mới **không** yêu cầu trường `native_gap_ab`/`single_shot_2s`; vẫn có thể `completion_state` đạt trong khi thí nghiệm phân định H2/H3 chưa tồn tại.
3. V13.313 không khóa eager transport; nếu app `.215`/`.216` vẫn mặc định eager ngoài `--omp-benchmark-dir`, so sánh ngang vẫn cần cờ tường minh.

**Đề nghị:** coi V13.313 là bản vá P0 A2 (tốt), nhưng **chưa đủ** để chạy kết luận. Cần thêm A1 + `native_gap_ab`/`single_shot_2s` + khóa eager transport trước khi coi một vòng là "complete measurement".

---

## 15. Trạng thái

**PARTIAL**

- Đã hoàn thành: đọc runtime `.214`, `.215` gốc (BLOCKED), và vòng `.215` chạy lại trên `ac82115` (20/20 quit verified); xác minh P0 parser, hình học trong gap, confound eager transport, đánh giá diff AG.
- Chưa hoàn thành: OpenCode **không** chạy benchmark mới (ASO giữ lock trong lúc chạy; chỉ đọc report đã đóng); chưa có `single_shot_2s`; chưa có `nat_layer_cnt/nat_hid` (cần A3).
- Không sửa app code; không ghi ngoài `collaboration/claude-audit`.
