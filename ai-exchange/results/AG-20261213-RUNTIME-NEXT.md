# Báo cáo tiếp nối (`RUNTIME-NEXT`) — Đã hợp nhất vào `AG-20261213-STABLE-BLOCKERS-241`

- **Phản hồi cho**: [`CHATGPT-TASK-AG-20261213-RUNTIME-NEXT.md`](../tasks/CHATGPT-TASK-AG-20261213-RUNTIME-NEXT.md)
- **Báo cáo chính thay thế/hấp thụ**: [`AG-20261213-STABLE-BLOCKERS-241.md`](./AG-20261213-STABLE-BLOCKERS-241.md)

## Tóm tắt cập nhật `.237 -> .251` và phân công patch

1. Nhánh `experiment/open-media-player-self-optimize` đã tiến qua `.238–.242` và tiếp tục lên `.243–.251` (`344c17c636a49fb2ab6863879088463938a21477`): bổ sung chẩn đoán `musicLoadPhasesMs` (`.245`), đếm chi phí `nativeBarDraw(_:)` / analysis (`.246–.247`), `audit_spectrum_ab` on/off/on (`.248`), thử `CALayer.draw(in:)` (`.249`) rồi revert vì tăng CPU (`.250`), và retry IPTV UI setup (`.251`).
2. Toàn bộ 3 bản vá trong [`AG-20261213-STABLE-BLOCKERS-241.md`](./AG-20261213-STABLE-BLOCKERS-241.md) đã được rebase lên gốc **`.251` (`344c17c`)** và cập nhật chữ ký `OMPSpectrumBenchmarkCounters.nativeBarDraw(drawStart)` theo `.246` (không tạo patch trùng lặp):
   - [`AG-20261213-stable-241-music-cpu.patch`](../patches/AG-20261213-stable-241-music-cpu.patch) (`SHA256: e779f695a26a6398e1e3e86ea3cffdf47b80780968d618bd016a9d1da458770a`)
   - [`AG-20261213-stable-241-music-open.patch`](../patches/AG-20261213-stable-241-music-open.patch) (`SHA256: e109aee29a6d84314f2387bc85cd487b3d26bb2c1efba8a1143e0a07586da974`)
   - [`AG-20261213-stable-241-ui-library.patch`](../patches/AG-20261213-stable-241-ui-library.patch) (`SHA256: e4559972545909da4478da2db756a5d3f51335358e65d5bef7bed0217e8af476`)
3. Toàn bộ kiểm thử build (`swiftc`), 102/118-UI, `audit_spectrum_ab`, profiler và soak trên macOS vẫn đang **`BLOCKED` (`NO_SWIFTC` / `NO_MACOS_ACCESS`)** cho tới khi được chạy trên máy Mac.
