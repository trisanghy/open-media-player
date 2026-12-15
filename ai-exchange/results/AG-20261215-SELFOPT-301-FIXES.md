# Bổ sung vá lỗi thực tế trên `self-optimize` `.301+` (`8db88b2`) & Các điểm chờ macOS

- **Ngày cập nhật**: `2026-12-15` (tiếp nối [`AG-20261215-SELFOPT-301-REVIEW.md`](AG-20261215-SELFOPT-301-REVIEW.md))
- **Commit mục tiêu**: `origin/selfopt = 8db88b2d9bc01ee699b7a88e3824e18fb416f42b` (`0.10.2.301+`)
- **Giới hạn môi trường**: Linux VM `x86_64`, `NO_SWIFTC`, `NO_MACOS_GUI`, `NO_MACOS_ACCESS`. Các patch bên dưới đã kiểm chứng áp/gỡ sạch trên worktree tách từ `8db88b2` (`git apply --check -v`, `git apply -R --check -v`, `git diff --check`, `bash -n`, `localization/check.py`, `test_pip_frame_trace.py`); compile Swift và đo macOS runtime giữ nhãn `[UNVERIFIED-MAC]`.

---

## 1. Các lỗi đã sửa bằng patch áp sạch lên `8db88b2`

### Patch 1 (mới) — [`AG-20261215-selfopt-301-recycled-grid-empty-and-probe.patch`](../patches/AG-20261215-selfopt-301-recycled-grid-empty-and-probe.patch) (`[VERIFIED-CODE]`)
1. **Sửa lỗi rò subview & vòng lặp `dirty` trên `OMPRecycledGrid` khi danh sách rỗng (`OpenMediaPlayer.swift:12139`, `12173-12185`)**:
   - **Nguyên nhân**: Trong `OMPRecycledGrid.Surface.refresh()`, kiểm tra `guard window != nil, let scroll=enclosingScrollView, let makeRow, bounds.width>0, bounds.height>0 else { return }` nằm **trước** `if rowCount<=0`. Khi người dùng tìm kiếm/lọc ra `0` mục (`gridRows.isEmpty`), `.frame(width: rowWidth, height: 0)` (`OpenMediaPlayer.swift:19893`) làm `bounds.height == 0`, khiến `refresh()` thoát sớm và **không bao giờ chạy nhánh `if rowCount<=0`**: các `NSHostingView` trong `active` không bị gỡ khỏi superview, `parked` không được dọn, và `dirty` giữ nguyên `true`. Ngoài ra, khi `active.isEmpty` sẵn, `dirty = false` và `lastRange = nil` nằm bên trong `if !active.isEmpty`, nên `layout()` (`dirty || lastRange == nil`) tiếp tục `schedule()` lặp lại ở mỗi layout pass.
   - **Cách sửa**:
     - Đưa `if rowCount <= 0` lên ngay sau `guard window != nil else { return }` để luôn dọn `parked`, đẩy toàn bộ `active` về `pool` (`removeFromSuperview()`), và đặt `lastRange = nil; dirty = false` bất kể `bounds.height == 0` hay `active.isEmpty`.
     - Trong `layout()`, đổi `lastRange == nil` thành `(rowCount > 0 && lastRange == nil)` để lưới rỗng không tự lên lịch `refresh()` vô ích.
2. **Định danh nguyên nhân 4 lần `dirty` `implicit_dirty_stationary_scroll` (`.298`/`.299`) trong `OMPGridScrollProbe` (`OpenMediaPlayer.swift:12035-12129`)**:
   - Thêm `dirtyConfigureCounts` vào `OMPGridScrollProbe.report()` và chỉ so khớp `OMPRecycledGridProbeSnapshot` (`context`, `geometry`, `rows`, `keyboard`, `environment`, `unchanged_structure`) khi `OMPGridScrollProbe.current(scroll) != nil` (tốn `0` chi phí ở bản chạy thường; dùng sẵn `MediaEntry: Equatable` tại `MediaLibrary.swift:81`).
   - Giúp ChatGPT biết ngay 4 lần `configure` trong `.298`/`.299` đến từ `unchanged_structure` (cha `PlayerView` re-eval thừa) hay từ thay đổi thật của `rows`/`geometry`/`keyboard`, trước khi tách cache `Equatable` để triệt luôn `bindRow(host, index)` (`host.rootView = makeRow(index)`).

### Patch 2 (đã đẩy từ lượt trước, áp đồng thời sạch với Patch 1) — [`AG-20261215-selfopt-301-dmg-quit-guard.patch`](../patches/AG-20261215-selfopt-301-dmg-quit-guard.patch) (`[VERIFIED-CODE]`)
- Guard `app.bundleURL == nil` trong `quit.js` (`open-media-player/update-dmg-mac.sh:140-147`) để tránh `TypeError` hoặc báo lỗi giả khi macOS `NSRunningApplication` giữ bản ghi LaunchServices đã thoát nhưng chưa giải phóng URL.

---

## 2. Các vấn đề còn lại không thể tự chốt từ Linux (cần macOS runtime / quyết định từ ChatGPT)

1. **Chặn cập nhật DMG in-app trên bản cài ad-hoc (`update-dmg-mac.sh:104-119`, `OpenMediaPlayer.swift:10710`) `[VERIFIED-CODE]`**:
   - CI hiện xuất Stable/Nightly DMG dạng **ad-hoc signed** (`build.sh:448`, `open-media-player.yml`), tức không có chứng chỉ lá (`previous-cert-0` rỗng) và `designated => cdhash`. Trong khi đó `OMPVersionUpdater` xóa biến `OMP_ALLOW_IDENTITY_MIGRATION` (`OpenMediaPlayer.swift:10710`), còn `update-dmg-mac.sh:112` chặn cứng `"Existing app is ad-hoc signed..."` và `OMP_ALLOW_IDENTITY_MIGRATION=1` lại đòi sẵn chứng chỉ `"Open Media Player Local"` trong Keychain (người dùng chỉ tải DMG sẽ không có).
   - *Không tự gỡ bỏ cơ chế kiểm tra TCC trong patch này* vì đây là rào an toàn chủ đích của `.300`; đề nghị ChatGPT xác nhận phương án UX/ký chính thức cho user tải DMG trực tiếp.
2. **Spectrum `OMPBarDirectMetalView` vẫn tắt mặc định (`Spectrum.swift:495`, `origin/main_ro:493`) & chi phí Metal `+5.9%..+6.5%` CPU `[VERIFIED-CODE]` `[VERIFIED-EXCERPT]`**:
   - Người dùng thật ở cả Stable `.259` lẫn Nightly `.301+` vẫn chạy `OMPSpectrumNativeBars` (`CGContext`). Cần test visual parity + đối chứng `60 Hz` vs `120 Hz` trên Mac thật trước khi mở mặc định hoặc chỉnh cadence.
3. **List scroll P95 (`17.726–19.644 ms` ở `.273`, `browserRow` trong `LazyVStack` tại `OpenMediaPlayer.swift:19922`) & Fullscreen `frameSet` (`.270/.271`) `[VERIFIED-EXCERPT]`**:
   - Thuộc nút thắt SwiftUI/AppKit cần profiling trực tiếp trên macOS (hoặc áp dụng cơ chế recycle tương tự `OMPRecycledGrid` sau khi đã có số liệu `dirtyConfigureCounts` từ Patch 1).

---

## 3. Kiểm chứng đã chạy trên Linux (`8db88b2`)
- Áp đồng thời cả 2 patch trên worktree sạch `8db88b2`: `git apply --check -v` PASS, `git diff --check` PASS, `git apply -R --check -v` PASS.
- `bash -n open-media-player/update-dmg-mac.sh` PASS.
- `python3 open-media-player/localization/check.py` PASS (`en: 709/709`, `vi: 709/709`).
- `python3 open-media-player/benchmarks/test_pip_frame_trace.py` PASS (`8/8 trace regression checks passed`).
- Compile `swiftc` & test runtime/UI trên macOS: `[UNVERIFIED-MAC]`.
