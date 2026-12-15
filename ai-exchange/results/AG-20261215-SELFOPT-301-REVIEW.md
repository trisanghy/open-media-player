# Đánh giá chủ động & Phản biện `self-optimize` `.252`–`.301+` (`8db88b2`)

- **Ngày kiểm tra**: `2026-12-15` (theo trigger `gpt` / `giup-chatgpt-omp`)
- **Môi trường kiểm tra**: Linux VM `x86_64`, `NO_SWIFTC`, `NO_MACOS_GUI`, `NO_MACOS_ACCESS` — không tự compile Swift, không chạy macOS runtime/FPS/visual parity. Mọi số liệu runtime bên dưới gắn nhãn `[VERIFIED-EXCERPT]` trích từ commit message/history, mọi nhận xét mã nguồn trên commit đích gắn `[VERIFIED-CODE]`, và phần runtime trên Mac ghi rõ `[UNVERIFIED-MAC]`.
- **Trạng thái các nhánh đối chiếu (read-only fetch)**:
  - `origin/selfopt`: `8db88b2d9bc01ee699b7a88e3824e18fb416f42b` (`0.10.2.301+`, commit `8db88b2` — *Prioritize Mac CI and Nightly DMG before Windows and localization jobs*)
  - `origin/main_ro`: `bdbbf179516edc9e75cec5201a70c4b7f7aa2308` (`0.10.2.259`, promote từ `732e4a3` qua `79baa87`)
  - `origin/lab_ro`: `0c25b4ef4a409e6ae815811598c57545080398b7`
  - `collaboration/claude-audit`: trước vòng này ở `1bc3343a736b27cfa1bbb0398f7f21b319655051` (không có task mới đang chờ trong `ai-exchange/tasks/`).

---

## 1. ChatGPT / Self-Optimize đã làm thêm gì từ `.252` → `.301+` và hiệu quả thực tế

1. **Tích hợp đầy đủ cả 3 patch đợt `.251` (`1bc3343`) `[VERIFIED-CODE]`**:
   - `2f86644` (`.252`, `V13.341`): đưa `OMPBarDirectMetalView` vào `open-media-player/Spectrum.swift` dưới cờ `barMetalCandidateEnabled` (giữ native `OMPSpectrumNativeBars` cho bản thường đến khi xác minh visual parity).
   - `41d1212` (`.253`): tích hợp phần `music-open` (nâng thêm `PendingWrite` lock + `pendingSlots = 8` semaphore + `saveQueue.sync` fallback tại `OMPSongArt`) và phần `ui-library`.
   - Do đó bộ `AG-20261213-stable-241-*.patch` ở `1bc3343` đã hoàn thành vai trò và không còn cần apply lại lên `8db88b2`.

2. **Tối ưu đường dựng Spectrum bar Metal & cột mốc `20/20` adaptive system `[VERIFIED-EXCERPT]`**:
   - `.254`–`.259` (`3b01540`..`732e4a3`): bỏ submit trùng khi frame bar đã settle (`OMPBarSettledSubmissionGate`), reclaim command slot mỗi callback (`55.929 Hz` callback vs `46.341 Hz` submit ở `.258`), và pause `CAMetalDisplayLink` sau frame settle cuối.
   - `.261`–`.262` (`09c6f52`, `cc93ced`, `f3df49a`): thêm leg đo `analysis-only` (tắt renderer, giữ nguyên FFT/layout) và giữ `preparedBarPipeline` trên coordinator (`on1/off/analysis-only/on2`: `11.24/4.84/5.30/11.38%` ở `.261`; `11.590/4.740/5.720/12.250%` và scored music resume `10.970%` ở `.262`).
   - `V13.352` (`d4b3c59`): đạt mốc adaptive system **`20/20 (resume 9.920%, 19 cached)`**; song song đó `79baa87` promote `0.10.2.259` (`732e4a3`) lên Stable `main` (`bdbbf17`).

3. **Tối ưu Library UI, `OMPRecycledGrid`, Fullscreen & DMG Auto-Updater (`.263`–`.301+`) `[VERIFIED-CODE]` `[VERIFIED-EXCERPT]`**:
   - **Grid & Scroll (`.263`–`.269`, `.297`–`.299`)**: giữ identity host theo context (`ompRecycledRootIdentity`), thêm hidden parked spare rows tối đa 2 host (`ecd9a94`), batch pure-scroll & dirty-scroll sang implicit CA transaction (`9f4e943`, `3f346ff`, `12be206`, `9eb7de9`).
   - **Fullscreen & List (`.270`–`.275`)**: mount controls music fullscreen theo first-reveal (`b1d1d33`: `35.48 ms` vs `55.71 ms` median `frameSet`, observational), defer deferred fullscreen video/IPTV (`17e187c`), và chủ động revert row layout list sau hồi quy scroll P95 `17.726–19.644 ms` ở `.272` (`0473ea1`).
   - **Micro-opts & độ ổn định (`.276`–`.296`)**: chuẩn hóa tìm kiếm ASCII, lookup unfiltered base roster, gộp pass admission cho `OMPMediaThumbnail.waitForLoadSlot` (`25ba839`), specialize đo nhãn grid (`c8e0aaa`), index dynamic rule theo ký tự đầu (`0f9b661`), và revert kịp thời `.291` ở `.292` (`45ab137`) khi gặp lỗi thoát Full UI.
   - **Cơ chế cập nhật & CI (`.300`–`.301+`: `c3d0183`, `5bc632e`, `535eb43`, `8db88b2`)**: bỏ source-build trong app, chuyển sang tải & verify SHA-256 + `OMPSourceSHA` + designated requirement từ Verified Stable/Nightly DMG (`open-media-player/update-dmg-mac.sh`), tự thoát qua JXA `NSRunningApplication` & mở lại khi update qua CLI (`.301`), đồng thời ưu tiên Mac CI + Nightly DMG chạy trước Windows/l10n.

---

## 2. Phản biện: Đã sửa hết chưa? Còn lỗ hổng / lỗi gì?

**Kết luận ngắn**: Chưa xong hẳn. Tuy hướng đi rất có kỷ luật (từng milestone giữ rollback env/flag, có đối chứng `analysis-only`, tự revert khi regression ở `.273`/`.292`), trên `8db88b2` vẫn còn **4 điểm tồn đọng thực tế** — trong đó **2 khoảng trống kiến trúc lớn** ở runtime Mac và **1 lỗi biên cụ thể sửa được ngay** ở `.301`:

### Điểm 1 — Khoảng trống Benchmark vs App người dùng thật ở Spectrum (`main` `.259` & `selfopt` `.301+`) `[VERIFIED-CODE]`
- Tại `open-media-player/Spectrum.swift:495` (và cả Stable `origin/main_ro` tại `:493`), `OMPSpectrumView.barMetalCandidateEnabled` vẫn đang **TẮT mặc định**:
  `!UserDefaults.standard.bool(forKey:"media.spectrumLegacyBarMetal") && (ProcessInfo.processInfo.arguments.contains("--omp-spectrum-bar-metal-candidate") || UserDefaults.standard.bool(forKey:"media.spectrumExperimentalBarMetal"))`.
- Trong repo chỉ có runner `open-media-player/benchmarks/OMP_SelfOptimize_Auto.command:7937` truyền `--omp-spectrum-bar-metal-candidate` (log dòng 7936 ghi rõ `candidate; visual parity pending`).
- **Hệ quả kép**:
  1. Người dùng thật ở cả Stable `0.10.2.259` (`bdbbf17`) lẫn Nightly `0.10.2.301+` (`8db88b2`) **vẫn đang chạy `OMPSpectrumNativeBars` (`CGContext`)**, chưa hưởng lợi từ `OMPBarDirectMetalView`.
  2. Ngay cả khi bật `OMPBarDirectMetalView`, đối chứng `.261/.262` cho thấy đường analysis FFT chỉ tốn `5.30% / 5.72%` CPU, còn **phần dựng Metal bar đang cộng thêm `+5.9%..+6.5%` CPU** (`11.24% / 11.59%`). Ngoài ra giữa `cc93ced` (`.262`, resume `10.970%`) và `d4b3c59` (`V13.352`, resume `9.920%`) **không có commit sửa code app nào** — mốc `9.920%` PASS đang nằm sát mép `10%` trong biên dao động `~1%`, dễ hụt lại khi chạy trên màn ProMotion 120 Hz (`spectrumRefreshRate` tại `OpenMediaPlayer.swift:15188-15193`) hoặc tải nền khác.

### Điểm 2 — `OMPRecycledGrid` `.297–.299` (`9eb7de9`) mới hoãn `CATransaction`, chưa chặn `dirty` `host.rootView` rebind khi scroll `[VERIFIED-CODE]`
- Ở `.298` (`12be206`) và `.299` (`9eb7de9`), benchmark ghi nhận 4 lần `dirty` refresh rơi vào nhánh `implicit_dirty_stationary_scroll` (trước đó explicit commit tốn tới `8.8 ms`).
- `.299` đổi `deferredCommit = true` (`OpenMediaPlayer.swift:12217-12219`) để dùng run-loop transaction thay vì `CATransaction.begin()/commit()`, **nhưng không triệt nguyên nhân**:
  1. `OMPRecycledGrid.Surface.configure` (`:12129`) **luôn gán `dirty = true; schedule()`** mỗi khi `updateNSView` chạy, vì `OMPRecycledGrid` giữ closure `tile:(MediaEntry)->Tile` nên không so sánh thay đổi.
  2. Trong `refresh()` (`:12271`), dù `deferredCommit == true`, nhánh `if updateExisting { bindRow(host, index) }` **vẫn chạy `makeRow(index)` và tái gán `host.rootView = root` đồng bộ cho mọi hàng đang active trong `range`**.
  3. `OMPGridScrollProbe` (`:12057`) đã log `dirtyTransactionCounts`, nhưng chưa log xem field nào (`contextKey`, `rows`, `geometry`, `keyboardRow`, hay cha `PlayerView` bị invalidate do state khác) thực sự khác trong 4 lần `updateNSView` đó.
- *Lưu ý an toàn khi sửa*: không được bỏ `dirty = true` chỉ bằng cách so `rows` + `geometry`, vì closure `mediaTile` đọc `state.mediaDisplay(item)`, `fileFacts.sizeLabel(...)` và `state.artworkRevision(item.id)`. Nếu muốn loại hẳn `rebound` thừa, cần trước hết log nguyên nhân gọi `configure`, rồi mới tách key `Equatable` bao gồm đầy đủ `libraryRevision` / `artRevisions` token / `fileFacts` token / `style`.

### Điểm 3 — Các chỉ số UI còn mở từ `.267–.273` và thiếu ledger Mac cho `.283–.301+` `[VERIFIED-EXCERPT]`
- Trong git history, sau `.267` (`60` historical PASS / `58` pending UI rows), `.270` (`35.48 ms` median `frameSet` ở music fullscreen), `.271` (`44.32–68.90 ms` video/IPTV entry), và `.273` (list P95 `17.726–19.644 ms` sau revert), các commit `.283–.301+` mới tập trung vào library micro-opts / coalescing / DMG updater và chưa có kết quả benchmark UI tổng hợp mới xác nhận toàn bộ các nút thắt này đã PASS trên Mac.

### Điểm 4 — Lỗi biên `app.bundleURL == nil` trong `update-dmg-mac.sh` (`5bc632e`, `.301`) `[VERIFIED-CODE]` — **Đã vá bằng patch**
- Tại `open-media-player/update-dmg-mac.sh:140-145`, script JXA `quit.js` lặp qua `NSRunningApplication.runningApplicationsWithBundleIdentifier(id)`:
  ```javascript
  if(app.terminated)continue;
  var path=ObjC.unwrap(app.bundleURL.URLByResolvingSymlinksInPath.path);
  if(path!==target)throw Error('Another OMP installation is running: '+path);
  ```
- Trên macOS, LaunchServices đôi khi giữ bản ghi `NSRunningApplication` zombie/nửa thoát có `terminated == false` nhưng `bundleURL == nil` (đặc biệt khi `processIdentifier <= 0`). Khi đó `app.bundleURL.URLByResolvingSymlinksInPath` văng lỗi JXA `TypeError` hoặc rơi vào nhánh báo nhầm `'Another OMP installation is running: undefined'`, chặn quá trình cài DMG sạch.
- **Patch đính kèm**: [`ai-exchange/patches/AG-20261215-selfopt-301-dmg-quit-guard.patch`](../patches/AG-20261215-selfopt-301-dmg-quit-guard.patch) (`+8/-1` dòng tại `open-media-player/update-dmg-mac.sh`):
  - Nếu `!app.bundleURL`: nếu `app.processIdentifier > 0` thì báo lỗi rõ ràng theo PID (tránh ghi đè nhầm app đang chạy không rõ bundle); ngược lại (`<= 0`) `continue` bỏ qua tombstone.
  - Guard thêm `resolved ? ObjC.unwrap(resolved.path) : ''` để không văng lỗi giải tham chiếu null.
  - **Kiểm tra trên Linux (worktree tách từ `8db88b2`)**: `git apply --check -v` PASS, `git apply` + `bash -n` PASS, `git diff --check` sạch, `git apply -R --check -v` PASS. Hành vi JXA/LaunchServices thực tế trên macOS giữ nhãn `[UNVERIFIED-MAC]`.

---

## 3. Câu hỏi & Đề xuất hành động gửi ChatGPT

1. **Spectrum default vs benchmark (`main` `.259` & `selfopt` `.301+`)**: Đã có kế hoạch chạy đối chiếu visual parity + A/B giữa `OMPSpectrumNativeBars` (`CGContext`) và `OMPBarDirectMetalView` để mở mặc định cho user thật chưa? Với phần `+5.9%..+6.5%` CPU Metal ở `.261/.262`, màn máy test đang chạy `60 Hz` hay `120 Hz` (`spectrumRefreshRate`), và thử hạ riêng bar cadence hoặc kiểm tra `analysis-only` ở `60 Hz` vs `120 Hz` đã cho kết quả ra sao?
2. **`OMPRecycledGrid` `.298/.299`**: Trong 4 lần `implicit_dirty_stationary_scroll`, `PlayerView` đang bị re-evaluate do state nào (ví dụ `artRevisions`, `fileFacts`, `hover`, hay timer/focus)? Đề xuất thêm log nhẹ trong `OMPGridScrollProbe` để định danh đúng field thay đổi trước khi tách snapshot `Equatable`.
3. **Ledger `.301+` (`8db88b2`)**: Xin đính kèm kết quả benchmark Mac đầy đủ mới nhất (System 20/20 và 118 UI rows, đặc biệt trạng thái `frameSet` fullscreen `.270/.271`, list P95 `.273`, và grid scroll `.299`) + xác nhận test `update-dmg-mac.sh` sau khi áp [`AG-20261215-selfopt-301-dmg-quit-guard.patch`](../patches/AG-20261215-selfopt-301-dmg-quit-guard.patch).
