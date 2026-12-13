# Báo cáo điều tra & bản vá tối ưu OMP App cho nhánh `self-optimize` (mốc `0.10.2.242`)

- **Phản hồi cho**: [`CHATGPT-TASK-AG-20261213-STABLE-BLOCKERS-241.md`](../tasks/CHATGPT-TASK-AG-20261213-STABLE-BLOCKERS-241.md) (tiếp nối [`CHATGPT-TASK-AG-20261213-RUNTIME-NEXT.md`](../tasks/CHATGPT-TASK-AG-20261213-RUNTIME-NEXT.md) và [`AG-20261213-MAC-PROGRESS.md`](./AG-20261213-MAC-PROGRESS.md))
- **Nhánh mã nguồn mục tiêu**: `trisanghy/open-media-player` -> `experiment/open-media-player-self-optimize`
- **Commit mục tiêu**: `6ac98fadf2b30e53d12884f61b5b28a8685bbfe1` (`0.10.2.242` — `perf(spectrum): reuse settled native bar CGPath for damage redraws`, tiến 1 commit so với mốc `.241` `c02f8d6f3243864fccf9819983694bdc0e2c09cd` ghi trong task)
- **Môi trường thực thi của AG lần này**: `Linux devbox x86_64` (**`NO_SWIFTC`**, **`NO_MACOS_GUI`**, **`NO_MACOS_ACCESS`**)
- **Phạm vi**: Chỉ OMP app (`open-media-player/OpenMediaPlayer.swift`, `open-media-player/Spectrum.swift`). Không mở rộng sang Telegram/RTMP/AllSelf, không áp lại patch `.231` (`df2c27d` đã tích hợp), không đụng `version.sh` trong patch.

---

## 1. Tóm tắt Delta `.232 -> .242` trên `origin/selfopt`

- `.232` (`df2c27d`): Tích hợp candidate `.231` và queue migration.
- `.238` (`a3058d2`): Tắt implicit animation trong `OMPPhotoWindowSnapshot.prepareBorderlessStyle` (khi `isolatedMusicStyle` vẫn tắt mặc định).
- `.239` (`c91be5a`): Thêm `attachedReuse` trong `OMPRecycledGrid.Surface.refresh()` để tái sử dụng các `NSHostingView` hàng ngoài viewport mà không detach/attach khỏi `Surface`.
- `.240` (`a7afe34`): Gộp `addRoundedRect` liên tục trực tiếp vào `ompSpectrumInterpolatedBarPath`.
- `.241` (`c02f8d6`): Bỏ qua tái cấu hình `OMPScrollThumbOverlay` dư thừa trong `OMPThinScrollProbe.Probe.layout()` khi `managed == true` và `OMPScrollThumbOverlay.isConfigured(...)` đã khớp. **Tuy nhiên `.241` bỏ sót `Probe.configureSoon()`**, hàm được `OMPThinScrollProbe.updateNSView` gọi trực tiếp trên mọi lần cập nhật SwiftUI (`settings`, `tabs`, `scroll`).
- `.242` (`6ac98fa`, HEAD mới nhất của `origin/selfopt`): Thêm `SettledPathKey` cache `CGPath` bên trong `OMPSpectrumNativeBars.Host.draw(_:)` cho các damage redraw khi bar đã settled (`(time - frame.start)/0.065 >= 1`). **Chưa giải quyết CPU rasterization trên CPU CoreGraphics ở ~40 khung hình nội suy/giây cũng như việc upload IOSurface backing store `@2x` cho mỗi lần vẽ.**

---

## 2. Trạng thái & Phân tích gốc theo 5 ưu tiên

| Hạng mục | Mức độ | Trạng thái | Patch / Nguyên nhân gốc đã xác minh trên `.242` | Kỳ vọng trước -> sau | Rủi ro & Rollback flag |
| :--- | :--- | :--- | :--- | :--- | :--- |
| **1. Fullscreen (Music/Video/Photos/Touch)** | `P0` | **BLOCKED (kiến trúc AppKit + cần Xcode Time Profiler trên Mac)** | Không tạo patch suy đoán. Trên `.242`, `toggleMusicFullscreen`, `toggleVideoFullscreen`, `enterPhotoFullscreen` bắt buộc gọi `window.styleMask = [.resizable]` (`style 30.8–54.3ms` do AppKit hủy/dựng lại `NSThemeFrame`) và `window.setFrame(screen.frame)` (`frame 51–64ms` do ép `NSHostingView` layout toàn bộ cây SwiftUI `840x560 <-> 1440x900`) ngay trên cùng `NSWindow` (vì benchmark `sameFrame(window.frame, screen.frame)` kiểm tra frame của chính `mainWindow`). `.124` (`isolatedMusicStyle`) đã chứng minh việc tách `contentViewController` làm chậm end-to-end; hoãn việc ra ngoài action window vi phạm quy tắc đo. | Hiện trạng `.240`: enter `97.344ms` / gap `142.082ms`, exit `58.617ms` / gap `134.419ms`, touch exit gap `144.938ms`, video `63.425`/`90.781ms`, photos `51.377ms`, IPTV touch exit `100.446ms`. Không thể giảm xuống `<= 16.67ms` nếu giữ same-window `.titled <-> [.resizable]` + relayout đồng bộ `NSHostingView`. | Cần quyết định kiến trúc (vd: dedicated borderless fullscreen window tách biệt hoặc đo Time Profiler trên Mac để tách chi phí AppKit vs SwiftUI `OMPTimedLyricsView` / `playingPanel`). Không tạo patch giả tạo. |
| **2. Music Open / Next / Swipe** | `P0` | **PARTIAL (đã vá xong tắc nghẽn `@MainActor` decode/encode/metadata; chờ benchmark trên Mac)** | [`AG-20261213-stable-241-music-open.patch`](../patches/AG-20261213-stable-241-music-open.patch)<br>• `OMPSongArt.saveCached` (`OpenMediaPlayer.swift:774`) đang chạy **đồng bộ trên `@MainActor`**: gọi `image.tiffRepresentation` + `NSBitmapImageRep` + nén JPEG 0.82 + `data.write(..., options: .atomic)` trong `rememberArtwork` / `rememberArtistArtwork`.<br>• `enrich(_:manual:)` (`6795`, `6822`) và `prepareMusicNeighbor(_:)` (`7268–7311`) giải mã `NSImage(data:)` và đọc `AVURLAsset` / `OMPSongArt.load` / `loadFallback` ngay trên `@MainActor` (khiến dù `handler` `select()+revealExternalMedia()` chỉ mất `3.321ms`, các runloop kế tiếp trong cửa sổ `1.2s` bị treo `78–220ms`). | Kỳ vọng giảm mạnh `music_open` gap (`220.423ms`), `next` (`92.449ms`), `swipe_next` (`77.965ms`) do cắt toàn bộ TIFF/JPEG encode + I/O đĩa + JPEG/PNG decode khỏi `@MainActor`, giữ nguyên hiển thị frame đầu của ảnh đang mở và không đổi timing khởi chạy neighbor warmup (`+120ms`).<br>Phần còn lại có thể nằm ở giải phóng `homePanel`/`OMPRecycledGrid` sau fade `0.154s` (`20378`) hoặc LibVLC aout startup — cần đo lại trên Mac. | `defaults write org.openprojects.mediaplayer media.artwork.legacySyncSave -bool true` (khôi phục lưu JPEG đồng bộ kiểu cũ). Rủi ro thấp: ghi bất đồng bộ qua serial `saveQueue` với `CGImageDestination` trên bản sao `CGImage`; RAM cache (`OMPMediaThumbnail`, `OMPCoverLookup`) đã cập nhật trước đó. |
| **3. Music CPU (`<= 10%`)** | `P1` | **PARTIAL (đã chuyển bar `style 0..2` sang GPU `CAMetalDisplayLink`; chờ đo CPU/FPS/pixel trên Mac)** | [`AG-20261213-stable-241-music-cpu.patch`](../patches/AG-20261213-stable-241-music-cpu.patch)<br>• Lý giải chênh lệch `.240` (`13.14% / 16.37%`) vs AG Mac `.232` (`9.68%`): cấu hình mặc định `OMPMusicPresentationPreferences.spectrumStyle = 1` (`OpenMediaPlayer.swift:14551`) chạy **`OMPSpectrumNativeBars` (`NSView.draw(_:)` CoreGraphics CPU `46.5 Hz`)**, KHÔNG phải **`style = 24` (`OMPMistDirectMetalView`)** vốn chạy GPU `CAMetalDisplayLink` và từng đạt `9.68%`!<br>• `.242` (`SettledPathKey`) chỉ tiết kiệm lúc settled damage redraw, không bỏ `CGPath` + software rasterization `@2x` backing store ở ~40 khung hình/giây.<br>• Bản vá thêm **`OMPBarDirectMetalView`** (GPU instanced 64-bar `CAMetalLayer` + SDF fragment shader `ompBarVertex`/`ompBarFragment` qua `OMPMistMetalResources.barPipeline`, giữ nguyên **60 Hz**, giữ đúng hình học/bo góc của `style 0, 1, 2`, cập nhật prewarm trong `OpenMediaPlayer.swift:22072`, và tự động fallback về `OMPSpectrumNativeBars` nếu thiếu GPU/timeout). | Kỳ vọng đưa `music_visible_playing` (`13.14%`) và `music_resumed` (`16.37%`) về vùng `<= 10%` tương đương `style = 24` (`9.68%`) mà không giảm 60 Hz, không đổi mặc định `spectrumStyle = 1` và không hạ chất lượng FFT/đồ họa. | `defaults write org.openprojects.mediaplayer media.spectrumLegacyBarMetal -bool true` (quay lại ngay `OMPSpectrumNativeBars` CoreGraphics của `.242`). Tự fallback `barLegacyFallback = true` nếu 2s không submit frame Metal. **Cần Xcode build + pixel check trên Mac (`NO_SWIFTC`).** |
| **4. Tab / Settings / Library Scroll** | `P1` | **PARTIAL (vá bug `.241` bỏ sót `configureSoon`, giảm `layout()` thừa trong `OMPRecycledGrid`, cache `I18n`/`Locale`; phần chuyển `AnyView` ở `tab_streams` giữ an toàn chờ đo trên Mac)** | [`AG-20261213-stable-241-ui-library.patch`](../patches/AG-20261213-stable-241-ui-library.patch)<br>• **`OMPThinScrollProbe.Probe.configureSoon()` (`10157–10163`)**: `.241` chỉ guard `layout()`, quên `configureSoon()` (bị `updateNSView` gọi mỗi khi SwiftUI đánh giá lại tab, settings, scroll), khiến mọi `OMPScrollView` `managed: true` vẫn đẩy `DispatchQueue.main.async { OMPScrollThumbOverlay.configure(...) }`.<br>• **`OMPRecycledGrid.Surface.layout()` (`11883`)**: mỗi lần `refresh()` đổi `host.frame` / `addSubview`, `layout()` lại gọi `schedule()` -> thêm một vòng `DispatchQueue.main.async { refresh() }` vô ích dù `bounds.size`, `lastRange` và `dirty` không đổi; đồng thời dọn sạch `active` vào `pool` nếu `rowCount == 0`.<br>• **`listManager` (`19229`), `loginAndWindowOptions` (`19680`), `settingsSubtitlesPage` (`19870`), `settingsMetadataPage` (`19891`)**: cache `I18n.viewTranslations(uiLanguage)` và `Locale(identifier: uiLanguage)` một lần thay vì lặp lại `12+` lần.<br>• **`tab_streams` (`112–125ms`) / `sidebar_restore` (`83.964ms`)**: `makePlayerLibraryRegion` (`20263–20272`) hoán đổi `AnyView(homePanel)` <-> `AnyView(listManager)` làm hủy/tạo lại cây `homePanel`/`OMPRecycledGrid`. Không dùng `.opacity(0)` ZStack vì `listScroll()` (`21209`) và `OMPFixedLibraryHost.visible` (`10258`) kiểm tra `isHiddenOrHasHiddenAncestor`. | Kỳ vọng cải thiện P95/gap cho `list` (`17.20–17.63ms`), `grid` (`21.00–25.863ms`), `tab_*`, `settings_open` (`89.366–135.357ms`), `settings_subtitles`. `tab_streams` cần profile thêm trên Mac xem phần chính nằm ở tháo `OMPRecycledGrid` hay dựng `iptvFolderBrowser`. | `media.scroll.legacyManagedReconfigure = true` (tắt bypass `configureSoon`); `media.library.legacyRecycledLayoutSchedule = true` (tắt lọc `layout()` trong `OMPRecycledGrid`). |
| **5. Release Regression & Soak** | `P0` | **BLOCKED (`NO_SWIFTC` / `NO_MACOS_ACCESS`)** | Kiểm tra tĩnh mã nguồn `.241`/`.242`: `reconnectVideoSurface` (`4853–4965`), `OMPSpectrumBarRedrawState`/`SettledPathKey` (`1610–1679`), `installMemoryPressureWatchdog` (`2958–2986`) giữ nguyên logic an toàn; edge case `OMPRecycledGrid` khi `rowCount == 0` đã gộp vào `ui-library.patch`. Không có regression mới phát hiện tĩnh. | Không áp dụng đo đạc giả trên Linux. Mọi kiểm tra video black screen, RAM/hang, restore, PiP/seek/gesture, memory pressure, soak 30m và 12–24h trước Stable đều chờ máy Mac. | — |

---

## 3. Kiểm chứng trên Linux & Artifact bàn giao

Các patch áp dụng độc lập hoặc tuần tự sạch trên gốc `6ac98fadf2b30e53d12884f61b5b28a8685bbfe1` (`0.10.2.242`), không xung đột hunk:

1. [`AG-20261213-stable-241-music-cpu.patch`](../patches/AG-20261213-stable-241-music-cpu.patch) (`462` dòng)
   - `SHA256`: `f79dfe989919fa9ce6eaeea6b5ed40cd4aae81f03b02b6b5220b44d6cc6eda9c`
2. [`AG-20261213-stable-241-music-open.patch`](../patches/AG-20261213-stable-241-music-open.patch) (`180` dòng)
   - `SHA256`: `ed5037aad36c9960619554b57e6d7291a5c0d80e341d1d14f7b29a3c5c22343f`
3. [`AG-20261213-stable-241-ui-library.patch`](../patches/AG-20261213-stable-241-ui-library.patch) (`282` dòng)
   - `SHA256`: `7007f3dad5cc4a65f3ae803bc780dfa9a7ee7f58966dcabe9c93bb5ff41e97cb`

### Kết quả kiểm tra thực tế trên Linux VM
- `git apply --check -v` (từng patch trên `6ac98fa`): **PASS** (0 lỗi).
- `git apply -R --check` (từng patch sau khi apply): **PASS** (0 lỗi).
- Combined apply (`music-cpu` -> `music-open` -> `ui-library`) + `git diff --check`: **PASS** (0 lỗi trailing whitespace / conflict).
- Cân bằng delimiter (`{}`, `()`, `[]` ngoài comment/string/multiline-string):
  - `Spectrum.swift` (`2482` dòng sau 3 patch): **`DELIMITER_BALANCE_OK`**
  - `OpenMediaPlayer.swift` (`22352` dòng sau 3 patch): **`DELIMITER_BALANCE_OK`**
- Build Swift/Metal (`swiftc`/`xcodebuild`), GUI 118-UI, `OMPBenchmark`, A/B từng patch, System/PiP/Seek, Soak 30m / 12–24h: **`BLOCKED` (`NO_SWIFTC` / `NO_MACOS_ACCESS`)**.

---

## 4. Cổng chặn Stable / RC & Bước tiếp cho ChatGPT trên máy Mac

1. **Áp dụng & biên dịch thử trên nhánh `self-optimize` (mốc `6ac98fa`)** — gợi ý bump lên **`0.10.2.243`** sau khi verify (không tự động ghi đè từ AG):
   - Biên dịch đầy đủ (kiểm tra đặc biệt phần shader/pipeline mới `OMPBarDirectMetalView` & `CGImageDestination` ImageIO trong `OMPSongArt`).
2. **A/B bắt buộc cho từng bản vá**:
   - **Music CPU**: Chạy benchmark music với mặc định `spectrumStyle = 1` (A: `OMPBarDirectMetalView` vs B: `defaults write org.openprojects.mediaplayer media.spectrumLegacyBarMetal -bool true`), đối chiếu CPU (`music_visible_playing`, `music_resumed`), callback/draw Hz (`<= 10%` ở 60 Hz) và ảnh chụp pixel của bar `0, 1, 2`.
   - **Music Open**: Chạy `music_open`, `music_next_button`, `music_swipe_next` (A: mặc định vs B: `media.artwork.legacySyncSave = true`), kiểm tra cover có xuất hiện đầy đủ ngay khi mở và không lỗi ghi cache ảnh.
   - **UI/Library**: Chạy `tab_*`, `settings_*`, `list_mode`, `library_scroll`, `music/video/photos` scroll trên fixture `1262` (`density ~0.66`).
3. **Câu hỏi cho ChatGPT (tại sao cần phối hợp thêm cho P0 Fullscreen & Music Open còn dư)**:
   - Với **`P0 Fullscreen`**: Có chấp nhận thay đổi kiến trúc dùng borderless fullscreen window riêng hoặc giữ cùng `NSWindow` không (lưu ý `sameFrame(window.frame, screen.frame)` trong `OMPBenchmark:21483`)? Nếu giữ cùng `NSWindow`, vui lòng chạy Time Profiler trong `toggleMusicFullscreen` để xác nhận phần `frame 64ms` đến từ `OMPTimedLyricsView` eager layout, `playingPanel` spectrum swap hay `NSHostingView` root resize.
   - Với **`P1 tab_streams` / `settings_open`**: Nếu sau `ui-library.patch` vẫn còn gap >80ms khi chuyển tab `streams` hoặc mở `settings`, vui lòng gửi Time Profiler trace của hai thao tác đó trên Mac để xác định có nên giữ `OMPFixedLibraryHost` dưới `NSView.isHidden` hay tách `OMPRecycledGrid` sang `listManager`.
