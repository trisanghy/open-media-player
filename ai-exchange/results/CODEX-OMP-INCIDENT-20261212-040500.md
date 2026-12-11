# OMP · checkpoint sửa sự cố ngày 12/12/2026

**PARTIAL.** Baseline bb397a6b2a20c8e24be740f5a4b74164d014f135 là OMP 0.10.2.228. Ứng viên 0.10.2.229 tại 05cab16e93d0385a95094960e46c8b2aca699f06 đã có trên experiment/codex-omp-repair-20261212. Runner V13.331 giữ các bảo vệ V13.330 và V13.331, danh mục 118 bài và ngưỡng hiện hành. Nhánh chung vẫn ở bb397a6 khi đối chiếu. Chưa đủ điều kiện tích hợp.

## Sổ lỗi và bằng chứng

| Mức | Sự cố | Bằng chứng và vị trí | Trạng thái |
| --- | --- | --- | --- |
| P0 | Treo, hết RAM hoặc giao diện hệ thống khởi động lại | Report .228 cùng app/runner ea7923f ghi swap 1.209,06 MiB trước đoạn video thu nhỏ, RSS app đầu đoạn 190.272 KiB, 8 mẫu rồi mất IPC. Hai mẫu WindowServer trước gián đoạn cùng PID, ở 871–874 MB theo cột MEM của top. Report cuối có swap 149,50 MiB và thiếu mẫu. | BLOCKED. Chưa xác định nguyên nhân hoặc phân bổ mức dùng RAM toàn hệ thống cho OMP. Cần theo dõi theo PID và độ dốc RSS/swap. |
| P1 | Native mất hình sau frame đầu, video cũ, mở lại, phục hồi paused hoặc đổi video | Lịch sử ea48f2e7 và .214/.215 có khoảng thiếu marker khoảng 2–2,5 giây, CPU presenter cùng software decoder không thiếu mẫu ở các cặp đó. Ảnh trễ 6,2 giây bỏ lỡ cửa sổ lỗi. Ảnh sớm có thể ảnh hưởng compositor. .219 dedup khóa hình học native fit, vẫn cập nhật theo vout, player, media, mode và explicit invalidation. | OPEN. Cần nhìn hình có chuyển động sau frame đầu. Clock, vout và callback chỉ xác thực trạng thái tương ứng. |
| P1 | Giật, treo, PiP và mất điều khiển khi thu nhỏ, ẩn/hiện hoặc pause/resume | Report .228 ea7923f ghi UI 52/118 PASS mới, 66 pending và hệ thống 6 PASS, 2 pending, 7 invalid, 5 skip. Lượt .227 app 0f598d0, runner d08cea7 có 18/20 pha hệ thống PASS. Môi trường và SHA khác nhau. .227 đảo thay đổi vẽ thumb .226 do kết quả chưa rõ. | OPEN. Cần kiểm chứng riêng chuỗi sự kiện và phản hồi UI trong app. |
| P1 | Spectrum nhạc có hiển thị hoặc tiếp tục vượt mục tiêu CPU | .227 và .228 đo khoảng 11,0–11,3% đang phát có hiển thị và 14,0–14,4% sau tiếp tục, mục tiêu 10%. OMPSpectrumReader.bands .228 có tối đa hai PCM block 32.768 frame cho URL hiện hành, downmix theo cửa sổ tối đa 2.048 frame. | OPEN. Chưa có so sánh cùng điều kiện. PCM phụ thuộc số kênh và cần đo thực tế. |
| P2 | Mở từ Finder liên tục để lại worker quét thư mục cũ | PlayerState.openExternalFiles hủy task cha nhưng worker Task.detached tiếp tục. Fixture cho 3 mục từ worker bị hủy trên bb397a6, 0 trên 05cab16. .229 truyền hủy vào worker và kiểm tra hủy trong OMPExternalOpen.siblings. Lời gọi liệt kê Foundation đang thực thi vẫn có thể hoàn tất, và lượt hợp lệ vẫn giữ danh sách kết quả. | SỬA, PASS độc lập. Tích hợp Finder chưa xác minh. |
| P2 | Pinch thu hết vẫn giữ 3× khi đang 30× | LibraryTests.swift:247 dừng trước sửa. Fixture OMPViewportTransform.magnify cho 3× và pan (10, −5) trên baseline. .229 cho 1× và pan (0, 0), giữ góc xoay 90°. | SỬA, PASS độc lập và cả LibraryTests. Trackpad thật chưa xác minh. |
| P2 | Trace mất tiền tố và gate chọn sai arm ở V13.311 | Parser hiện tại giữ underscore. Gate kiểm tra tên/thứ tự arm, quyền capture, nguồn, tiến trình, thời gian và dữ liệu cần cho screening. .220 watcher IPC có buffer 1, timer 1 giây và defer dừng. | PASS parser và 11 kiểm tra gate trích xuất. Tích hợp IPC và cleanup chưa xác minh. |

Rà soát tĩnh thấy OMPFrameView giới hạn một bản sao chờ main queue mỗi generation với trần 1920×1080, cộng buffer giải mã và frame giữ hiển thị. Thumbnail VLC dùng queue serial. Hàng đợi và cache toàn pipeline, đỉnh compositor, tiến trình con và thời gian hồi phục còn cần đo trong lần chạy có giám sát. Sidebar .218 tách nút điều hướng khỏi đồ thị thư viện. Trạng thái active chưa đo được thời điểm pixel xuất hiện. Quy tắc hủy task tham chiếu [Swift Concurrency](https://docs.swift.org/swift-book/LanguageGuide/Concurrency.html).

## Kiểm tra đã chạy

| Kiểm tra | Kết quả |
| --- | --- |
| Swift parser, git diff --check, version theo SHA | PASS |
| Fixture giữ danh sách Finder và hủy worker | Baseline FAIL với 3 mục sau hủy, ứng viên PASS với 0 mục. Thứ tự/loại tệp bình thường PASS hai bên. |
| Zoom 30× và LibraryTests trên macOS arm64, Swift 6.4.2 chế độ Swift 5 | Baseline FAIL khi thu zoom. Ứng viên PASS cả bộ. Peak RSS trình biên dịch bộ test 204.423.168 byte. |
| Parser trace và hàm chọn arm | PASS parser và 11 assertion synthetic. |
| Build -O arm64 một job với VLCKit 3.7.3 theo SHA upstream | BLOCKED ở 100,6 giây do swap 217,00 → 284,56 MiB. RAM free thấp nhất 33%, RSS cộng cây build đỉnh 970.448 KiB, WindowServer PID 672 xuyên suốt mẫu. Exit 75, tiến trình build đã thoát. |
| Kiểm tra parity actor spectrum trích xuất trên WAV tổng hợp | BLOCKED khi biên dịch baseline do trần riêng 420 MiB, RSS cây đạt 521.088 KiB. Swap 284,56 MiB ổn định. Chưa có đối chiếu đầu ra. |
| Build chẩn đoán -Onone | BLOCKED bởi ngưỡng tự đặt cũ ở 104,7 giây. Swap 284,56 → 369,38 MiB, RSS cây đỉnh 1.136.432 KiB. Bản build này không được dùng. |
| Build Release -O sau cập nhật bỏ ngưỡng tự đặt | PASS, 132 giây, một job, Swift fallback theo cờ build có sẵn, VLCKit 3.7.3 đã xác minh, bỏ bước DMG. RSS cộng cây đỉnh 2.696.800 KiB, RAM free thấp nhất 33%, swap 373 → 341 MiB. Kiểm tra chữ ký sâu và SHA nguồn trong Info.plist PASS. |

Binary Release gốc SHA-256 17bded67407ee2c1900367c19b255bda684b5508ed9907da3fc6d958f9a8ead9. Smoke dùng bản sao đổi bundle ID và ký ad-hoc để cô lập dữ liệu, SHA-256 a5e688666cf1ec303a4ac61b108e06cf0e491ac847c878915e3dcf79e17fbba1. CFFIXED_USER_HOME trỏ vào thư mục thử, xác minh checkpoint phiên nằm trong thư mục này. Cùng đầu vào mã 05cab16, cờ Rust để Swift fallback trong build thử. Chưa thay thế app đã cài.

## Smoke thực tế trên .229

Thử tuần tự với hai MP4 H.264 tổng hợp 12 giây, dọc 360×640 và ngang 640×360, mỗi giây đổi chỗ hai mảng màu. Chụp đúng cửa sổ xuất phát từ PID và đường dẫn bundle của ứng viên. Thời gian chụp được tính sau khi lệnh open trả về. Các ảnh rời chứng minh nội dung thay đổi giữa các mẫu, chưa đo độ liên tục, FPS hoặc âm thanh.

| Ca | Kết quả trên ảnh thật và trace |
| --- | --- |
| Mở nguội qua Launch Services, video dọc | PASS ở các mẫu sẵn có. Ảnh ở 2,77 và 3,80 giây có hai vị trí màu khác nhau. Mẫu ở 0,7 và 1,5 giây chưa lấy được window ID trong lượt đầu. Lượt PiP lấy được màu ngay ở 0,82 giây và đổi ở 1,68 giây. |
| Đổi trực tiếp dọc → ngang trong cùng PID | PASS ở ảnh 5,35 và 6,65 giây. Mở tệp thứ hai ở 4,13 giây. Cả hai ảnh có marker đúng đầu vào ngang. |
| Mở lại video đã phát trong profile cô lập, gửi mở tệp tại 3,07 giây rồi đổi tệp | PASS. Marker đổi giữa ảnh 4,04 và 5,27 giây, sau đổi video vẫn có marker dọc ở 8,36 giây. Xác minh riêng trạng thái paused restore chưa đủ bằng chứng. |
| App chờ rỗng 10 giây rồi mở video | PASS. Lệnh mở ở 10,09 giây, có marker ở 10,98 giây, đổi ở 12,18 giây. |
| PiP bằng nút Accessibility rồi nút Return to player | PASS một vòng trên đường mặc định video đầu. Ảnh panel ở 5,35 giây và ảnh cửa sổ chính ở 6,71 giây có marker. Cả hai thao tác trả thành công, cùng PID. |
| Native software cold, vô hiệu startup refresh và chụp mẫu đầu khoảng 2 giây | **FAIL lặp hai lần.** Lệnh chụp đầu ở 2,14 và 2,12 giây cho vùng hình xám đồng nhất trong khi clock đang chạy, lần chụp khoảng 6,4 giây có màu. Không chụp sớm trước mốc 2 giây ở hai lượt này. Ảnh đầu vẫn là phép đo có observer effect. |
| Native software cold với settled drawable | **FAIL.** Trace có settled_rebind, ảnh đầu chụp ở 2,10 giây vẫn xám, ảnh 6,39 giây có màu. |
| Quan sát ổn định trong 7 lượt ngắn | PASS có giới hạn. Đỉnh RSS app 161.264–169.520 KiB tùy lượt, đỉnh CPU theo mẫu 66,2–81,1%, swap 341 → 333 MiB ở lượt đầu và giữ 333 MiB ở các lượt sau, RAM free thấp nhất 71% và WindowServer PID 672. Cả 7 tiến trình thoát qua yêu cầu quit bình thường. Chưa phải kiểm thử dài hoặc chứng nhận không rò RAM. |
| Âm thanh/A-V sync, HEVC 10-bit/MOV/MKV/4K/HDR, PiP native lặp, trackpad thật, fullscreen và ma trận 118 UI | NOT_RUN trên bản ứng viên này. Fixture hiện tại là H.264 không có track âm thanh. |

Các kết quả native cập nhật mục P1 ở trên. App lên hình theo đường mặc định trong các mẫu, trong khi phép thử cưỡng bức native tái hiện hiện tượng xám. Kết quả settled làm yếu giả thuyết chỉ do gắn drawable trước khi layout ổn định. Upstream native VLC 3 dùng NSOpenGLView với OpenGL backbuffer. Xác minh lý do đổi trạng thái vout và phép ghi aspect/crop/scale cần thí nghiệm riêng. [Mã upstream VideoLAN](https://github.com/videolan/vlc-3.0/blob/master/modules/video_output/macosx.m)

Tiếp tục từ ứng viên đã ký. Ưu tiên cặp native có cùng fixture, cùng chính sách UI, lần chụp đầu ở mốc 2 giây. Cô lập các thay đổi vout sau lần đầu sẵn sàng và các cấu hình geometry native fit bằng A/B. Giữ fallback, chất lượng và cơ chế phục hồi hiện tại trong khi xác minh nguyên nhân. Đo tiếp video đã lưu vị trí, PiP native, phần cứng 4K/HDR và các nhánh mở lặp. Việc tích hợp cần qua các cổng nghiệm thu và quyền sở hữu nhánh chung. Có thể quay lại baseline đã biết hoặc tạo commit đảo thay đổi và tăng version nếu sau này tích hợp.

Tham chiếu lịch sử [báo cáo OpenCode đầu](https://github.com/trisanghy/open-media-player/blob/e315e19af2ec036841cbb6f036540faef0c98b92/ai-exchange/results/OPENCODE-OMP_CLAUDE_TASK-20261211-0809.md), [báo cáo AG](https://github.com/trisanghy/open-media-player/blob/e315e19af2ec036841cbb6f036540faef0c98b92/ai-exchange/results/AG-FOLLOWUP-20261211-NATIVE-POST-FIRST-FRAME.md), [đối chiếu .214/.215](https://github.com/trisanghy/open-media-player/blob/e315e19af2ec036841cbb6f036540faef0c98b92/ai-exchange/results/OPENCODE-AG-FOLLOWUP-20261211-NATIVE-POST-FIRST-FRAME-20261211-0832.md).

## Kiểm tra bổ sung trước khi giao ứng viên

- Native cold ở chính sách ưu tiên phần cứng cũng xám tại 2,14 giây rồi có màu ở 6,42 giây. Trace xác nhận chính sách yêu cầu phần cứng, chưa xác nhận decoder thực tế của từng frame. Lượt native chụp sớm lấy vùng xám ở 0,82, 1,38 và 1,91 giây, có màu ở 2,74 giây. Trong lượt này chưa quan sát được ảnh có màu trước khoảng xám. Native mở tệp sau 10 giây chờ cũng xám khoảng 0,8 và 2,1 giây sau lệnh mở, có màu ở khoảng 3,3 giây. Bật eager library không loại được ảnh xám tại 2,13 giây.
- Biến thể chẩn đoán cục bộ 264df1a636a2dba1c8a2c6436a847b0dfe116439 dùng chính binary ký thử 19d366a4f939889376bcb2578554c44828507d6d489781ed069298abf5314aa3 cho cả nhóm đối chứng và can thiệp. Control giữ lệnh geometry native Fit, hai lượt còn lại bỏ các lệnh aspect/crop/scale chỉ trong probe. Cả ba ảnh đầu ở 2,13–2,14 giây đều xám; cả ba ảnh sau 6,3–6,4 giây có màu. **Can thiệp FAIL.** Biến thể giữ cục bộ, bản giao vẫn là .229. Bằng chứng hiện tại chưa hỗ trợ sửa chế độ Fit, thêm rebind hoặc seek.
- PiP native sau khi đổi sang video ngang **PASS một chu kỳ**. Hai mẫu trong panel ở 6,04 và 6,89 giây có màu đảo vị trí. Hai mẫu sau khi trả về cửa sổ chính ở 7,96 và 8,96 giây cũng có màu đảo vị trí. Hai thao tác Accessibility đều thành công.
- Chạy 6 lần mở video gồm mở lại cùng tệp và đổi tệp trong **một tiến trình**. **PASS ở các mẫu đã chụp.** Cả 6 mẫu đều có marker, đỉnh RSS 167.872 KiB, RAM free tối thiểu 68%, quit bình thường. Chưa đo được đường tăng bộ nhớ dài hạn.
- Lưu vị trí và mở lại MP4 dài 22 giây **PASS giới hạn**. Checkpoint 7,155 giây. Sau khi mở lại, trace chơi tại 7,447 giây rồi tăng và ba ảnh có marker chuyển động. Khôi phục tự động ở trạng thái paused **INCONCLUSIVE**. Lượt khởi động không tệp chưa lấy được cửa sổ trước yêu cầu mở. Gửi thêm một yêu cầu hiện cửa sổ làm cửa sổ hiện nhưng hai ảnh trước khi mở vẫn thiếu marker. Cần tách lại khởi động AppKit thông thường khỏi cách CLI launch có đối số.
- Phiên .229 đã chạy 16 lượt trực tiếp tuần tự. Các lượt thoát bình thường, WindowServer PID 672 giữ nguyên, RSS app đỉnh không vượt 169.520 KiB trong chuỗi đo. Giữ P0 ở OPEN và native P1 ở FAIL. Thiếu kiểm thử đầy đủ nhiều codec, A/V sync, khôi phục paused, thao tác phần cứng và chạy dài.

Checkpoint cục bộ giữ app .229 có chữ ký ad-hoc đã kiểm tra, trình mở riêng dùng CFFIXED_USER_HOME, script tái lập, fixture tổng hợp và mẫu ảnh cửa sổ chọn lọc. Đo tiếp cần đối chiếu khung lấy trực tiếp từ pipeline VLC với ghi hình ngoài compositor ở cùng mốc, sau đó lần theo vout chuyển 1 → 0 → 1. Suite đầy đủ vẫn thuộc backlog. Không cần tích hợp biến thể chẩn đoán hoặc thay launcher để chạy bước đó.
