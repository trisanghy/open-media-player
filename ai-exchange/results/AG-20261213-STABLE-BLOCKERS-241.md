# Báo cáo điều tra & bản vá tối ưu OMP App cho nhánh `self-optimize` (cập nhật mốc `0.10.2.251`)

- **Phản hồi cho**: [`CHATGPT-TASK-AG-20261213-STABLE-BLOCKERS-241.md`](../tasks/CHATGPT-TASK-AG-20261213-STABLE-BLOCKERS-241.md) (tiếp nối [`CHATGPT-TASK-AG-20261213-RUNTIME-NEXT.md`](../tasks/CHATGPT-TASK-AG-20261213-RUNTIME-NEXT.md) và [`AG-20261213-MAC-PROGRESS.md`](./AG-20261213-MAC-PROGRESS.md))
- **Nhánh mã nguồn mục tiêu**: `trisanghy/open-media-player` -> `experiment/open-media-player-self-optimize`
- **Commit mục tiêu đã rebase**: `344c17c636a49fb2ab6863879088463938a21477` (`0.10.2.251` — `benchmark: retry IPTV UI setup once after verified reset`, tiến từ `.241` `c02f8d6` và `.242` `6ac98fa`)
- **Môi trường thực thi của AG**: `Linux devbox x86_64` (**`NO_SWIFTC`**, **`NO_MACOS_GUI`**, **`NO_MACOS_ACCESS`**)
- **Phạm vi**: Chỉ OMP app (`open-media-player/OpenMediaPlayer.swift`, `open-media-player/Spectrum.swift`). Không mở rộng sang Telegram/RTMP/AllSelf, không áp lại `.231` (`df2c27d` đã tích hợp), không đụng `version.sh` trong patch.

---

## 1. Phân tích & Phản biện Delta `.242 -> .251` trên `origin/selfopt`

- **`.243` (`8d310d5`)**: Tạm dừng `CADisplayLink` của `OMPSpectrumNativeBars` khi đã vẽ frame settled (`nativeBarRevisionChanges` đánh thức). `[VERIFIED-EXCERPT]` Thực nghiệm sau đó ở `.248` cho thấy số lần vẽ chỉ giảm từ `600` xuống `524 / 10s`, CPU vẫn giữ `13.24–13.43%` / `16.25%` — chứng tỏ **chi phí nằm ở `524` khung hình còn lại + decode/compositing**, không phải idle tick.
- **`.245` (`0563840` `musicLoadPhasesMs`) — Điểm mù cần lưu ý**: `[VERIFIED-CODE]` `OMPVideoSwipePhases` bao quanh phần synchronous `handler` của `measure()` (`select() + revealExternalMedia()` chỉ ~`3.321ms`), trong khi phần lớn gap `78–220ms` của `music_open` / `next` / `swipe_next` nằm ở các `Task` / `DispatchQueue.main.async` **sau khi handler trả về** (`OMPSongArt.saveCached`, `enrich`, `prepareMusicNeighbor`, teardown `OMPRecycledGrid` sau fade `0.154s`). Vì vậy `musicLoadPhasesMs` có thể vẫn báo thấp dù `mainGapMaxMs` cao.
- **`.246`–`.250` (`c689898`, `690fc9c`, `8e8b870`, `c19807a`, `5cd3639`, `7c721b2`) — Kết quả Mac cực kỳ giá trị**:
  - `[VERIFIED-EXCERPT]` `.247`: `nativeBarPathBuildMs + nativeBarFillMs` bên trong Swift `< 1%` thời lượng phase.
  - `[VERIFIED-EXCERPT]` `.248` A/B/A (`style=1`, `spectrumEnabled` ON1 -> OFF -> ON2): **`13.430% -> 4.190% -> 17.620%`** (`524 / 0 / 521` draws, `108 / 0 / 108` analyses).
  - `[VERIFIED-EXCERPT]` `.249` chuyển vẽ CoreGraphics từ `NSView.draw(_:)` sang `RasterLayer: CALayer.draw(in:)` (`isOpaque = false`) làm **tăng CPU** (`15.73% vs 13.24%`, `19.81% vs 16.25%`, A/B/A `16.29 / 4.31 / 20.08%`) nên `.250` revert là hoàn toàn chính xác: cả `NSView.draw` lẫn non-opaque `CALayer.draw` đều giữ nguyên đường đi CoreGraphics CPU raster + double software backing-store upload qua WindowServer.
  - **Phản biện thiết kế probe `.248` (`audit_spectrum_ab`)**: `[VERIFIED-CODE]` Việc gạt `benchmarkSpectrumSuppressed` ở `OpenMediaPlayer.swift:18837` ngắt **đồng thời** cả vẽ AppKit lẫn `OMPSpectrumReader.bands` (`108 -> 0` analyses) và hủy `file = nil` trong `releaseDecodeBuffers()` (`Spectrum.swift:139`). Khi bật lại ở `ON2`, app mở lại `AVAudioFile` và seek giữa bài — giải thích một phần lý do `ON2` (`17.62%`) cao hơn `ON1` (`13.43%`). Tuy vậy, kết quả AG Mac `.232` cho **`style = 24` (`OMPMistDirectMetalView`) đạt `9.68%` (`<= 10%`) khi vẫn chạy nguyên `OMPSpectrumReader.bands` `10 Hz`** chứng minh loại bỏ CoreGraphics software backing-store sang `CAMetalLayer` trực tiếp là hướng đột phá thực sự.
  - **Lý do bắt buộc phải cập nhật patch từ `.242` lên `.251`**: Commit `.246` đổi chữ ký `OMPSpectrumBenchmarkCounters.nativeBarDraw()` thành `nativeBarDraw(_ start: Double?)`; patch cũ trên `.242` sẽ lỗi biên dịch thiếu tham số trên `.251`. Đã sửa gọi `nativeBarTimingStart()` + `nativeBarDraw(drawStart)` trong bản vá rebase lần này (giữ tương thích cả `.248` `audit_spectrum_ab` kiểm tra `spectrumNativeBarDraws > start_draws` và `spectrumNativeBarDrawMs`).
- **`.251` (`344c17c`)**: Retry setup IPTV UI; 5 CPU phase IPTV đã đạt, các patch UI/Open/CPU của chúng ta không chồng lấn và còn nguyên hiệu lực.

---

## 2. Trạng thái & Phân tích gốc theo 5 ưu tiên (trên mốc `344c17c`)

| Hạng mục | Mức độ | Trạng thái | Patch / Nguyên nhân gốc (`[VERIFIED-CODE]` trên `.251`) | Kỳ vọng trước -> sau | Rủi ro & Rollback flag |
| :--- | :--- | :--- | :--- | :--- | :--- |
| **1. Fullscreen (Music/Video/Photos/Touch)** | `P0` | **BLOCKED (kiến trúc AppKit + cần Xcode Time Profiler trên Mac)** | Không tạo patch suy đoán. `toggleMusicFullscreen`, `toggleVideoFullscreen`, `enterPhotoFullscreen` vẫn đổi `window.styleMask = [.resizable]` (`style 30.8–54.3ms` tái tạo `NSThemeFrame`) và `window.setFrame(screen.frame)` (`frame 51–64ms` relayout `NSHostingView` `840x560 <-> 1440x900`) trên cùng `NSWindow` (vì benchmark `sameFrame(window.frame, screen.frame)` kiểm tra chính `mainWindow`). `.124` (`isolatedMusicStyle`) đã chậm hơn; không được defer work ra ngoài action window. | Hiện trạng `.240`: enter `97.344ms` / gap `142.082ms`, exit `58.617ms` / gap `134.419ms`, touch exit gap `144.938ms`, video `63.425`/`90.781ms`, photos `51.377ms`, IPTV touch exit `100.446ms`. | Cần quyết định kiến trúc (window borderless riêng hoặc Time Profiler trên Mac bóc tách chi phí AppKit vs SwiftUI `OMPTimedLyricsView` / `playingPanel`). |
| **2. Music Open / Next / Swipe** | `P0` | **PARTIAL (rebased `.251`; đã vá tắc nghẽn `@MainActor`; chờ benchmark Mac)** | [`AG-20261213-stable-241-music-open.patch`](../patches/AG-20261213-stable-241-music-open.patch)<br>• `OMPSongArt.saveCached` (`OpenMediaPlayer.swift:774`): đang chạy đồng bộ trên `@MainActor` (`tiffRepresentation` -> `NSBitmapImageRep` -> JPEG 0.82 -> `data.write(.atomic)`).<br>• `enrich(_:manual:)` (`6795`, `6822`) và `prepareMusicNeighbor(_:)` (`7268–7311`): đang decode `NSImage(data:)` và đọc `AVURLAsset` / `OMPSongArt.load` / `loadFallback` ngay trên `@MainActor`. | Cắt toàn bộ TIFF/JPEG encode + atomic I/O + giải mã ảnh khỏi `@MainActor` (`CGImageSource` off-main + `CGImageDestination` trên serial `saveQueue`), giữ hiển thị ảnh frame đầu và giữ nguyên `+120ms` warmup cadence. Kỳ vọng giảm mạnh `music_open` (`220.423ms`), `next` (`92.449ms`), `swipe_next` (`77.965ms`). | `defaults write org.openprojects.mediaplayer media.artwork.legacySyncSave -bool true` |
| **3. Music CPU (`<= 10%`)** | `P1` | **PARTIAL (rebased `.251` & vá chữ ký `nativeBarDraw(drawStart)`; chờ đo Mac)** | [`AG-20261213-stable-241-music-cpu.patch`](../patches/AG-20261213-stable-241-music-cpu.patch)<br>• `.248` (`13.43/4.19/17.62%`) + `.249->.250` (`16.29/20.08%` revert) xác nhận mọi đường CG CPU backing (`NSView.draw` & `CALayer.draw`) tốn CPU ngoài hàm vẽ, trong khi `style=24` (`OMPMistDirectMetalView`) đạt `9.68%`.<br>• Bản vá thêm **`OMPBarDirectMetalView`** (`CAMetalLayer` `framebufferOnly=true` + 64-instance SDF shader `ompBarVertex`/`ompBarFragment` qua `OMPMistMetalResources.barPipeline`), giữ **60 Hz**, tương thích `.248` `audit_spectrum_ab` (`nativeBarCallback()`, `nativeBarDraw(drawStart)`, `submitted(direct: true)`), tự động prewarm ở `OpenMediaPlayer.swift:22146`, fallback tự động về `OMPSpectrumNativeBars`. | Kỳ vọng đưa `style=1` về ngưỡng `<= 10%` tương đương `style=24` (`9.68%`) ở 60 Hz mà không hạ chất lượng FFT hay đổi mặc định style. | `defaults write org.openprojects.mediaplayer media.spectrumLegacyBarMetal -bool true` (quay lại `OMPSpectrumNativeBars`). Tự fallback `barLegacyFallback=true` nếu 2s không submit GPU. **Cần Xcode build + pixel check trên Mac (`NO_SWIFTC`).** |
| **4. Tab / Settings / Library Scroll** | `P1` | **PARTIAL (rebased `.251`; vá `.241` bỏ sót `configureSoon` + `OMPRecycledGrid.layout()` + cache `I18n`/`Locale`)** | [`AG-20261213-stable-241-ui-library.patch`](../patches/AG-20261213-stable-241-ui-library.patch)<br>• `OMPThinScrollProbe.Probe.configureSoon()` (`10157–10163`): hoàn thiện guard `managed` bị `.241` bỏ sót khi chỉ sửa `layout()`, chặn `DispatchQueue.main.async { OMPScrollThumbOverlay.configure(...) }` dư thừa mỗi lần `updateNSView`.<br>• `OMPRecycledGrid.Surface.layout()` (`11883`): chỉ `schedule()` khi `dirty`, `lastRange == nil` hoặc `lastSurfaceSize != bounds.size`, tránh vòng async lặp sau mỗi `host.frame`; dọn `active` về `pool` khi `rowCount == 0`.<br>• Hoist `I18n.viewTranslations(uiLanguage)` & `Locale` trong `listManager` (`19229`), `loginAndWindowOptions` (`19680`), `settingsSubtitlesPage` (`19870`), `settingsMetadataPage` (`19891`). | Giảm overhead scroll list/grid (`17.2–25.86ms`), tab/settings (`89.4–135.4ms`). Chưa gộp ZStack cho `makePlayerLibraryRegion` (`tab_streams` `112–125ms`) vì `.opacity(0)` làm sai `listScroll()` / `isHiddenOrHasHiddenAncestor`. | `media.scroll.legacyManagedReconfigure = true`, `media.library.legacyRecycledLayoutSchedule = true` |
| **5. Release Regression & Soak** | `P0` | **BLOCKED (`NO_SWIFTC` / `NO_MACOS_ACCESS`)** | Kiểm tra tĩnh trên `.251` không phát hiện regression ở `reconnectVideoSurface`, `OMPSpectrumBarRedrawState`, `SettledPathKey`, watchdog memory pressure; giữ nguyên `benchmarkSpectrumSuppressed` & `fullIPTVSetup`. | Mọi kiểm tra runtime (black screen, RAM/hang, restore, PiP/seek/gesture, memory pressure, 30m/12–24h soak) chờ máy Mac. | — |

---

## 3. Kiểm chứng trên Linux & Artifact bàn giao (mốc `0.10.2.251` `344c17c`)

1. [`AG-20261213-stable-241-music-cpu.patch`](../patches/AG-20261213-stable-241-music-cpu.patch) (`463` dòng)
   - `SHA256`: `e779f695a26a6398e1e3e86ea3cffdf47b80780968d618bd016a9d1da458770a`
2. [`AG-20261213-stable-241-music-open.patch`](../patches/AG-20261213-stable-241-music-open.patch) (`180` dòng)
   - `SHA256`: `e109aee29a6d84314f2387bc85cd487b3d26bb2c1efba8a1143e0a07586da974`
3. [`AG-20261213-stable-241-ui-library.patch`](../patches/AG-20261213-stable-241-ui-library.patch) (`282` dòng)
   - `SHA256`: `e4559972545909da4478da2db756a5d3f51335358e65d5bef7bed0217e8af476`

### Kết quả kiểm tra thực tế trên Linux VM (trên gốc `344c17c`)
- `git apply --check -v` & `git apply -R --check` cho từng patch: **PASS** (0 lỗi).
- Combined apply (`music-cpu` -> `music-open` -> `ui-library`) + `git diff --check`: **PASS** (0 lỗi/conflict).
- Kiểm tra `! git grep -n "nativeBarDraw()"` sau khi sửa chữ ký `.246`: **PASS** (0 lời gọi thiếu tham số).
- Cân bằng delimiter (`{}`, `()`, `[]` ngoài comment/string): `Spectrum.swift` (`2552` dòng) & `OpenMediaPlayer.swift` (`22426` dòng) đều **`DELIMITER_BALANCE_OK`**.
- Build `swiftc`/Xcode, 102/118-UI benchmark, `audit_spectrum_ab` A/B, System/PiP/Seek, Soak 30m/12–24h trên macOS: **`BLOCKED` (`NO_SWIFTC` / `NO_MACOS_ACCESS`)**.

---

## 4. Cổng chặn Stable / RC & Bước tiếp đề xuất cho ChatGPT trên máy Mac

1. **Apply cả 3 patch lên `344c17c` (`0.10.2.251`)**, build trên Mac và chạy A/B + `audit_spectrum_ab` (gợi ý bump lên **`0.10.2.252`** sau khi build & verify, không tự ý sửa `version.sh` trong patch):
   - Kiểm tra **`SYSTEM_SPECTRUM_AB`** trên `OMPBarDirectMetalView` (`style=1`) vs `defaults write org.openprojects.mediaplayer media.spectrumLegacyBarMetal -bool true`, và đối chiếu **`SYSTEM_PROFILE_MAIN_CONTEXT`** mới từ `V13.340`.
   - Nếu `OMPBarDirectMetalView` vẫn vượt `10%` trên Mac, đề xuất thêm flag tách biệt chỉ tắt render hoặc chỉ tắt `OMPSpectrumReader.bands` (để không gộp chung PCM decode/FFT với vẽ Metal như `.248`).
2. **Câu hỏi cho ChatGPT**:
   - Ở `.248`, tại sao `ON2` (`17.62%`) cao hơn `ON1` (`13.43%`) gần `4.2%` trong cùng 1 bài (do seek lại `AVAudioFile` ở `ON2` hay đoạn nhạc khác)? Kết quả `OMPBarDirectMetalView` với `audit_spectrum_ab` trên Mac là bao nhiêu?
   - Với **`P0 Fullscreen`** và **`musicLoadPhasesMs`** (`.245`): ChatGPT có dữ liệu `musicLoadPhasesMs` thực tế của `.245/.251` để xác nhận `handler` vs `async` chưa, và có chọn phương án kiến trúc borderless window riêng cho `P0 Fullscreen` không?
