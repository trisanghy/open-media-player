# ChromeGPT Bridge API — hồ sơ nghiên cứu All Self Web

- Ngày tổng hợp: 17/12/2026
- Phiên bản tài liệu: 0.1
- Trạng thái: đặc tả nghiên cứu, chưa build API hoàn chỉnh.
- Nguồn: bản tổng hợp nghiên cứu do người dùng cung cấp, tham chiếu HTML “Xây dựng API dò nút Chrome” ngày 17/12/2026 và script V15–V17. Các kết quả dưới đây là kết quả được báo cáo; chưa được chạy lại trong lần lưu này.

## 1. Mục tiêu

Hợp nhất kết quả nghiên cứu điều khiển ChatGPT trên Chrome thành một bridge cục bộ, độc lập, có phiên bản riêng, dùng chung cho All Self Web, OMP, Codex và các ứng dụng macOS, Windows, Web. Không phải API chính thức của OpenAI; không dùng để vượt qua giới hạn truy cập hoặc cơ chế bảo vệ dịch vụ. Chỉ thao tác trên phiên và dữ liệu được người dùng cho phép.

## 2. Cơ chế đã kiểm chứng theo bản tổng hợp

| Chức năng | Kết quả được báo cáo |
| --- | --- |
| Xác định cuộc trò chuyện | URL chính xác |
| Dò ô nhập | Selector hoạt động; chưa có giá trị selector cụ thể trong bản tổng hợp |
| Focus ô nhập | JavaScript |
| Nhập nội dung dài | Clipboard và Cmd+V |
| Gửi tin nhắn | Enter |
| Bảo vệ bản nháp | Kiểm tra ô nhập trước khi dán |
| Tránh gửi nhầm chat | Kiểm tra URL trước và sau khi dán |
| Gửi log dài | Xử lý trường hợp ChatGPT tự chuyển nội dung thành tệp đính kèm |
| Dò tệp tải xuống | Tìm theo tên trong DOM |
| Nhấn tải xuống | Click chuột thực qua CoreGraphics trên macOS |
| Kiểm tra tệp | SHA-256 |

**Bất biến:** SEND_REQUESTED chỉ biểu thị đã phát yêu cầu gửi. Không được coi là đã nhận tin nhắn. Cần có bằng chứng xác nhận từ giao diện; khi không chắc chắn, không tự gửi lại. SHA-256 chỉ xác minh tính toàn vẹn so với digest đáng tin cậy, không tự chứng minh nguồn gốc.

## 3. Kiến trúc đề xuất

Ứng dụng bên ngoài → ChromeGPT Bridge API (REST / WebSocket / hàng đợi) → Google Chrome / ChatGPT Web.

Thành phần:
- DOM Scanner: khám phá thành phần giao diện, kiểm tra selector, phát hiện thay đổi.
- Message Controller: focus, bảo vệ bản nháp, nhập, gửi và xác nhận.
- File Controller: đính kèm, phát hiện và tải tệp; kiểm tra tính toàn vẹn.
- Response Monitor: đọc, theo dõi trạng thái và streaming.
- Session Manager: định danh đúng tab, URL, phiên; hỗ trợ cuộc chat thường và Project.
- Error Recovery: phân loại lỗi, khôi phục có giới hạn và tránh gửi lặp.

## 4. Danh sách endpoint đề xuất

| Endpoint | Chức năng |
| --- | --- |
| /health | Kiểm tra hoạt động |
| /chrome/tabs | Danh sách tab |
| /chrome/scan | Dò nút và thành phần giao diện |
| /chat/list | Danh sách cuộc trò chuyện |
| /chat/current | Cuộc trò chuyện hiện tại |
| /chat/open | Mở cuộc trò chuyện |
| /chat/new | Tạo cuộc trò chuyện |
| /chat/send | Gửi tin nhắn |
| /chat/read | Đọc phản hồi |
| /chat/stream | Nhận phản hồi liên tục |
| /chat/status | Trạng thái trả lời |
| /chat/stop | Dừng trả lời |
| /chat/regenerate | Tạo lại câu trả lời |
| /chat/edit | Sửa tin nhắn |
| /model/list | Dò danh sách model |
| /model/select | Chọn model |
| /file/upload | Đính kèm tệp |
| /file/list | Dò tệp trong cuộc chat |
| /file/download | Tải tệp |
| /voice/start | Bật Voice |
| /voice/stop | Tắt Voice |
| /queue/status | Quản lý hàng đợi |
| /diagnostics | Chẩn đoán lỗi |

Tất cả endpoint là đề xuất cho bridge riêng; chưa có bằng chứng đã triển khai thành công.

## 5. Nguyên tắc chống lỗi và bảo mật

- Không phụ thuộc hoàn toàn vào tọa độ màn hình; dò lại selector nếu giao diện thay đổi.
- Hỗ trợ chat thường và Project; xác nhận tab/URL trước thao tác có tác động.
- Không gửi trùng hoặc ghi đè bản nháp; tránh retry tự động khi trạng thái gửi chưa rõ.
- Ưu tiên sự kiện thay đổi DOM thay vì polling liên tục gây lag.
- Không tự reload khi đang sinh phản hồi.
- Không thu thập cookie hoặc token đăng nhập; không thực thi mã tùy ý từ phản hồi.
- Bridge chạy độc lập, xác thực client và có hàng đợi riêng, không làm treo ứng dụng chính.
- Đề xuất bổ sung: mặc định chỉ bind loopback; không ghi nội dung chat/clipboard/tệp nhạy cảm vào log; tôn trọng quyền truy cập, giới hạn và điều khoản của dịch vụ.
- CoreGraphics/Cmd+V là cơ chế riêng macOS; Windows/Web cần adapter và bài test riêng.

## 6. Bộ công cụ kiểm thử cần hợp nhất

| Tên công cụ đề xuất | Nhiệm vụ |
| --- | --- |
| ChromeGPT_Scan.command | Dò toàn bộ giao diện |
| ChromeGPT_Test.command | Kiểm thử chức năng |
| ChromeGPT_Benchmark.command | Đo tốc độ, độ trễ, CPU, RAM |
| ChromeGPT_Server.command | Khởi chạy API |
| ChromeGPT_Doctor.command | Phát hiện/chẩn đoán lỗi |

Chưa xác nhận các file trên đã tồn tại hoặc đã chạy.

## 7. Trạng thái và bước triển khai

- Lưu giữ script V15–V17 và bản HTML gốc riêng nếu truy cập được; đối chiếu selector, log và phiên bản Chrome.
- Ưu tiên hợp nhất phần đã kiểm chứng (định danh chat, composer, gửi an toàn, download) thành thư viện độc lập.
- Bổ sung xác nhận gửi thực tế, chống trùng, lỗi đổi tab và bản nháp; đo hiệu năng trước/sau.
- Đọc phản hồi, streaming, chọn model và Voice: chưa có đầy đủ kết quả test mới nhất; phải giữ trạng thái CHƯA XÁC MINH.
- Các endpoint khác ngoài những cơ chế được báo cáo ở mục 2 cũng chưa được xác nhận ở cấp API.
- Chỉ công bố trạng thái hỗ trợ sau khi có log test, môi trường, phiên bản, tiêu chí đạt và kết quả.
- Tài liệu này không phải API đã build/chạy. Không thay đổi mã nguồn OMP, installer hoặc ứng dụng đã cài trong lần lưu hồ sơ này.
