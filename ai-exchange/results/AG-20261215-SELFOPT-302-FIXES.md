# Kiểm tra `.302` (`ae2bf46`) & Bổ sung vá lỗi còn tồn đọng

- **Ngày cập nhật**: `2026-12-15` (tiếp nối [`AG-20261215-SELFOPT-301-FIXES.md`](AG-20261215-SELFOPT-301-FIXES.md))
- **Commit mục tiêu**: `origin/selfopt = ae2bf464a8a15bcb16c2f560beacb0e984cfbc48` (`0.10.2.302` — `Fix stale music cover during horizontal swipe (0.10.2.302)`)
- **Giới hạn môi trường**: Linux VM `x86_64`, `NO_SWIFTC`, `NO_MACOS_GUI`, `NO_MACOS_ACCESS`. Mọi kiểm chứng cú pháp shell/script/patch chạy trên worktree tách từ `ae2bf46`; compile `swiftc` và đo runtime/UI/FPS trên macOS giữ nhãn `[UNVERIFIED-MAC]`.

---

## 1. Đánh giá commit `.302` (`ae2bf46`) & trạng thái bộ patch `.301` `[VERIFIED-CODE]`

1. **Hiệu quả của `.302` (`ae2bf46`)**: Đã xử lý đúng điểm nghẽn lệch bìa album khi vuốt ngang đổi bài bằng cách cập nhật `OMPAlbumCoverReader` (`skipTrackCrossfade ? model.image : observedImage`), `OMPAlbumArtwork` (`directArtwork = preview || skipTrackCrossfade || reduceMotion`), và truyền trạng thái đồng bộ vào `OMPSwipePreview` (`songID: item.id`, `artworkPending: initialImage == nil && image == nil`).
2. **Trạng thái 2 patch `.301`**:
   - [`AG-20261215-selfopt-301-dmg-quit-guard.patch`](../patches/AG-20261215-selfopt-301-dmg-quit-guard.patch)
   - [`AG-20261215-selfopt-301-recycled-grid-empty-and-probe.patch`](../patches/AG-20261215-selfopt-301-recycled-grid-empty-and-probe.patch)
   - Cả hai patch **chưa được gộp** vào `ae2bf46` và vẫn áp sạch đồng thời với patch `.302` mới bên dưới.

---

## 2. Patch mới trên `ae2bf46` — [`AG-20261215-selfopt-302-backdrop-swipe-and-mp3-lyrics.patch`](../patches/AG-20261215-selfopt-302-backdrop-swipe-and-mp3-lyrics.patch) `[VERIFIED-CODE]`

1. **Đồng bộ `OMPCoverBackdropReader` khi vuốt ngang đổi bài (`open-media-player/OpenMediaPlayer.swift:2258-2277`, `:20927-20928`)**:
   - **Nguyên nhân**: `.302` mới chỉ bổ sung `skipTrackCrossfade` cho `OMPAlbumCoverReader`, còn `OMPCoverBackdropReader` vẫn chỉ đọc `@OMPState private var image: NSImage?`. Khi vuốt ngang hoàn tất và đổi sang bài mới (`songID`), `OMPCoverBackdrop` nhận `songID` mới nhưng vẫn kèm `cover` của bài cũ cho đến khi `.onReceive(model.images)` kịp cập nhật, gây lóe nền mờ/màu bài trước.
   - **Cách sửa**:
     - Thêm `var skipTrackCrossfade = false` vào `OMPCoverBackdropReader` (tham số `init` mặc định `= false` để giữ nguyên call site TV tại `12872`, và đưa vào `Equatable`).
     - Trong `body`, truyền `cover: skipTrackCrossfade ? model.image : image`.
     - Tại `PlayerView` (`20927-20928`), truyền `skipTrackCrossfade: state.musicSwipePresentationID != nil && state.musicSwipePresentationID == state.current?.id` (tránh `nil == nil` trả về `true` khi `current == nil`).
2. **Chống race ghi đè lời bài hát MP3 & ghi `@Published` thừa trong `PlayerState.enrich` (`open-media-player/OpenMediaPlayer.swift:6972-6977`)**:
   - **Nguyên nhân**: Sau `await Task.detached(priority: .utility) { OMPMusicFileTags.readLyrics(item.url) }.value`, hàm chỉ kiểm tra `guard !Task.isCancelled, self.current?.id == id else { return }` rồi gán thẳng `self.lyrics = embedded.timed; self.plainLyrics = embedded.plain`. Nếu người dùng chọn lời thủ công (`selectedLyrics[id]`) hoặc lời đã được nạp trong lúc I/O đọc tag MP3 chạy nền, lời hiện có sẽ bị ghi đè; đồng thời mọi file MP3 không có tag lời (`embedded.timed.isEmpty && embedded.plain.isEmpty`) vẫn gán lại 2 mảng rỗng vào thuộc tính `@Published`.
   - **Cách sửa**: Giữ nguyên phần enrichment metadata/online phía sau (không `return` sớm), chỉ gán `embedded` khi `self.selectedLyrics[id] == nil`, `self.lyrics.isEmpty`, `self.plainLyrics.isEmpty`, và `!embedded.timed.isEmpty || !embedded.plain.isEmpty`.

---

## 3. Các hạng mục giữ nguyên trạng thái chờ macOS / quyết định thiết kế

- Cơ chế kiểm tra chữ ký ad-hoc / TCC trong `update-dmg-mac.sh`, việc bật mặc định `OMPBarDirectMetalView` (`Spectrum`), và profiling P95 list scroll / Fullscreen `frameSet` vẫn cần đối chứng trực tiếp trên macOS thật (`[UNVERIFIED-MAC]`).

---

## 4. Kiểm chứng đã chạy trên worktree tách từ `ae2bf46`

- Áp đồng thời cả 3 patch (`AG-20261215-selfopt-301-dmg-quit-guard.patch`, `AG-20261215-selfopt-301-recycled-grid-empty-and-probe.patch`, `AG-20261215-selfopt-302-backdrop-swipe-and-mp3-lyrics.patch`): `git apply --check -v` PASS, `git diff --check` PASS, `git apply -R --check -v` PASS.
- `bash -n open-media-player/update-dmg-mac.sh` PASS.
- `python3 open-media-player/localization/check.py` PASS (`en: 709/709 complete`, `vi: 709/709 complete`; `es`/`zh-CN` `218/709`, `ja`/`ko`/`ru`/`fr` `205/709`, `pt-BR`/`th`/`lo`/`km` `46/709`).
- `python3 open-media-player/benchmarks/test_pip_frame_trace.py` PASS (`8/8 trace regression checks passed`).
- Compile Swift (`swiftc`) & runtime/UI trên macOS: `[UNVERIFIED-MAC]` (`NO_SWIFTC`, `NO_MACOS_GUI`, `NO_MACOS_ACCESS`).
