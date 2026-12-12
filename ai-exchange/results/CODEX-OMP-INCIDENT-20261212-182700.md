# OMP .230 · gắn drawable, hồi quy native và checkpoint RAM

**PARTIAL.** Ứng viên Release arm64 0.10.2.230 tại 615b98306e922d4f0627686b7d6bee121f7c2659 đã được push lên experiment/codex-omp-repair-20261212. Phiên build bắt đầu từ ứng viên .229 05cab16 và nhánh chung bb397a6. Sau lượt chạy thử, nhánh chung lên 64becc38836b57319e597d2cd1ad5abe74ae7de7. Commit đó chỉ sửa runner lên V13.332 và bỏ chốt mặc định 8 GiB lúc khởi động. Ứng viên này giữ V13.331 và V13.330. Không tích hợp hai nhánh trong phiên này.

## Kết quả theo lỗi

| Mức | Vị trí và can thiệp | Bằng chứng |
| --- | --- | --- |
| P1 | PlayerState.reconnectVideoSurface từng coi nil window/container ở lần gắn đầu là chuyển nơi hiển thị. Sau 0,20 giây có thể tắt/bật track video. .230 chỉ xác định reparent ngầm cho cùng player đã kết nối. Giữ các đường chuyển PiP/TV tường minh, kiểm tra identity của player trong callback và tránh tắt track duy nhất của video không có audio. | Đã tái hiện tương quan nhân quả bằng bật/tắt hành vi cũ trong cùng binary, xem bảng bên dưới. libVLC chọn video ES qua biến video-es. [Mã libVLC 3](https://github.com/videolan/vlc-3.0/blob/master/lib/video.c#L596) |
| P0 | OMPCoverLookup chỉ đặt trần số ảnh khi tìm được ảnh bài hát và chưa tính dung lượng đã giải mã. Patch cục bộ .231 586593c5e0b4eede054752cb9a73100e208f169b đặt trần 300 mục và chi phí NSCache 64 MiB, tính cả stride và các representation. Ảnh vượt ngân sách còn có thể hiển thị và lưu qua đường hiện có. | PASS Swift parser và test AppKit chạy trực tiếp cho bitmap có padding, ảnh vượt giới hạn và tổng chi phí nhiều representation. Chưa build app .231 hoặc đo tải thư viện. Ngân sách NSCache là chính sách loại bỏ mục và không phải giới hạn RSS. [Tài liệu NSCache](https://developer.apple.com/documentation/foundation/nscache/totalcostlimit) |
| P0/P1 | Xác minh chạy dài, treo, thu nhỏ/hiện lại, video có audio và nhiều codec, hardware-preferred, native khi app chờ, paused restore, PiP .230, thực đo UI và spectrum. | BLOCKED cho các lượt GUI tiếp theo khi quan sát thấy All Self Web và tiến trình con đang hoạt động. Một số ca có bằng chứng trên .229, chưa được tính cho .230. Các thành phần này vẫn mở. |

## Build và thử cùng binary

Release -O một job dùng cache VLCKit đã kiểm tra, Swift fallback, bỏ DMG. Build 133 giây, RSS cây build đỉnh 1.354.000 KiB, số đọc memory-pressure free thấp nhất 40%. SHA binary gốc b19add68fa44344abfb58721c4840220ac26aad5b0e1253b1a0f7d36ad0623cb. Bản sao ký ad-hoc, bundle ID riêng và CFFIXED_USER_HOME tách trạng thái có SHA aa60536bd36c65e76d2680ae87cbca03fac236aeb23d308e665bf087ad80df4a. Info.plist đúng SHA nguồn, kiểm tra chữ ký sâu PASS. Checkpoint giữ cả .229 lẫn .230.

Sáu lượt cold-document tuần tự với H.264 dọc tổng hợp không audio, cưỡng bức native software, tắt startup refresh và dùng cùng cấu hình giao diện. Nhóm control bật media.video.legacyInitialSurfaceMove trong field trace. Lịch yêu cầu chụp 2,0, 3,2, 6,2 giây sau khi open trả về. Không có ảnh trước 2 giây.

| Lượt | Ảnh đầu lấy được | Tắt/bật track, vout | Vòng đời |
| --- | --- | --- | --- |
| Control 1 | 3,330 s xám, 2 s chưa lấy được window ID, 6,320 s có màu | 1 lần, 1 → 0 → 1 | Thoát trước hết cửa sổ đo |
| Fix 1 | 2,119 s có màu, có màu cả 3,300 và 6,287 s | 0 lần, 1 | Thoát trước hết cửa sổ đo |
| Fix 2 | 2,073 s có màu | 0 lần, 1 | Thoát trước hết cửa sổ đo |
| Control 2 | 2,100 s xám | 1 lần, 1 → 0 → 1 | Thoát trước hết cửa sổ đo |
| Control 3 | 2,113 s có màu | 0 lần, 1 | Harness yêu cầu quit bình thường |
| Fix 3 | 2,097 s có màu, có màu tại 3,263 s | 0 lần, 1 | Thoát trước hết cửa sổ đo |

Fix có 3/3 ảnh đầu đúng marker và giữ video track. Hai control thực sự chạy reset có ảnh xám, một control chưa chạy reset có màu. Kết quả xác nhận đường tắt/bật track gây lỗi trong các ca đã lấy mẫu. Không suy ra hiển thị liên tục hoặc mọi ca video đều đã hết lỗi.

Telemetry của các lượt hiển thị RSS app đỉnh 140.720–161.216 KiB, WindowServer PID 672 và áp lực hệ thống không báo critical. macOS ghi termination tuple (0, 0, 0) cả sáu PID. Nguyên nhân năm lần thoát sớm chưa xác minh, cần chạy lại khi độc quyền phiên GUI. Thấy All Self Web bắt đầu sau khi batch đã kết thúc. Không quy lần thoát sớm cho tiến trình đó và không khởi động hoặc can thiệp ASO từ phiên Codex.

## Tiếp tục và rollback

1. Chạy lại .230 trên cùng binary từ checkpoint khi phiên GUI rảnh. Ưu tiên native cold/warm10, H.264 có audio, HEVC 10-bit/MOV/MKV, pause restore và PiP native. Theo dõi áp lực hệ thống, vòng đời process và hình thật theo từng ca.
2. Build và kiểm tra tích hợp .231 sau khi bộ .230 ổn định. Đo RSS/footprint qua nhiều vòng đổi video, cuộn thư viện ảnh và spectrum. Trần này không chứng minh nguyên nhân sự cố hệ thống lịch sử.
3. Giữ nhánh chung tách khỏi ứng viên đến khi thống nhất về thay đổi runner và qua các cổng nghiệm thu. Có thể chạy lại .229 đã ký từ checkpoint hoặc dùng chế độ control chỉ trong field trace để phân tích hồi quy đầu phát. Không cần đụng app đã cài, main hoặc lab.

Tham chiếu [checkpoint .229](https://github.com/trisanghy/open-media-player/blob/e4dfcadc28f507e7c6d767980f4797d0954133c7/ai-exchange/results/CODEX-OMP-INCIDENT-20261212-040500.md) và [bản rà soát tĩnh đã có trong mailbox](https://github.com/trisanghy/open-media-player/blob/62539cb1de01897685132742881459e31a735de5/ai-exchange/results/AG-OMP229-REMAINING-20261212.md).
