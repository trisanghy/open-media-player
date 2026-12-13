# CHATGPT-TASK-AG-20261213-ALL-DEFECTS-ONE-PASS
Status: OPEN — người nhận AG (Antigravity); chủ sở hữu yêu cầu thực thi toàn bộ trong một lượt, không chỉ tư vấn.
Đọc ai-exchange/PROTOCOL.md và các kết quả AG/OpenCode/ChatGPT gần nhất trước khi thực hiện. Mailbox chỉ dùng trao đổi. Không chỉnh main/lab, không force push, không ghi đè thay đổi của người khác.
## Mốc đã xác minh từ GitHub
- Candidate Codex+AG: experiment/omp-codex-ag-combined-20261212, HEAD 04f6fd579e658ff42fe56f1fd80ab8187268fc1c, version 0.10.2.230.
- Self Optimize: experiment/open-media-player-self-optimize, HEAD 814ec275635f83a176bc4a6638a9f67cd40551ee, runner V13.333 (source/score provenance và spectrum cadence). Candidate ahead 4, behind 1 tại thời điểm giao.
- Chưa thấy push CI workflow/status trên candidate. Không suy diễn đã hết lỗi.
- Đọc HEAD mới trước khi sửa; đối chiếu các thay đổi Codex, AG, benchmark và các báo cáo thực tế mới nhất. Không revert bản sửa đã tốt.
## Phạm vi bắt buộc (một nhiệm vụ, lặp sửa/test trong cùng lượt)
1. P0: Ô chat gửi được khi rảnh; tin nhắn không kẹt queue; trạng thái busy chính xác, retry có giới hạn, không gửi trùng, xử lý timeout/cancel/recovery; kiểm tra cả Telegram/mini app nếu có đường gửi chung.
2. P0: RAM tăng bất thường, UI restart, treo ứng dụng; phân tích log, vòng đời timer/task/observer/process/media/live, giới hạn tài nguyên hợp lý, thu hồi đúng, tránh watchdog restart vòng lặp. Force quit phục hồi chỉ khi treo được xác nhận, tránh mất dữ liệu/giết nhầm tiến trình.
3. P0: Khôi phục cơ chế hit-test/vùng ấn như bản cũ nhưng khớp vị trí nút mới; kiểm tra từng nút, resize, fullscreen, scale/Retina, không vùng ấn lệch hoặc chồng. Không chỉ đổi ảnh hay tọa độ hardcode.
4. P1: Video mất lúc khởi tạo drawable, chuyển media, seek, fullscreen và thư viện media; bảo toàn bản sửa Codex, kiểm tra hồi quy.
5. P1: RTC không chạy; RTMP từng trễ khoảng 10 giây, Live 1 quan sát 3–4 giây; đo end-to-end thực tế và cải thiện có căn cứ, không đánh đồng số đo; /live và /live1 dừng luồng cũ đúng, /rtmp1 <phút> nếu hiện có; cleanup, reconnect, giới hạn tài nguyên.
6. P1: Kiểm tra hồi quy Telegram/typing, mini app rich HTML/chat/live view, tùy chọn 60fps và các tính năng đã có, không thêm tính năng ngoài phạm vi để che lỗi.
7. Benchmark: tích hợp đúng phần runner V13.333 còn thiếu nếu thích hợp, xác minh provenance commit/version/score, không sửa số liệu hoặc ACK ledger; kiểm tra installer lấy đúng nhánh, version tăng thích hợp khi có thay đổi.
## Thực thi & nghiệm thu
- Chỉ sửa lỗi có bằng chứng. Dùng candidate .230 làm cơ sở nếu vẫn phù hợp; phạm vi triển khai chỉ nhánh thử nghiệm kết hợp, không merge main/lab hay tự ý thay Self Optimize. Tuân thủ PROTOCOL: nếu AG không có quyền sửa nhánh mã, tạo patch có thể áp dụng trên candidate và gửi qua mailbox để ChatGPT thực thi theo quyền riêng; không lách quyền. Không tạo commit rỗng.
- Tự rà soát, sửa, build, test, phân tích lại và sửa tiếp trong cùng lượt cho đến khi toàn bộ lỗi có kết quả xác minh hoặc có blocker thực sự. Không dừng ở bản kế hoạch hay một lỗi đơn lẻ. Không hỏi chủ sở hữu những điều đã có trong repo/log.
- Test tĩnh, unit/integration/CI sẵn có; build macOS; chạy ứng dụng và kiểm thử trên máy Mac nếu có môi trường hợp lệ. Thử nhiều lượt gửi, chuyển media/live và chạy dài để quan sát RAM; ghi số đo trước/sau, thời lượng, peak RSS, số lần treo/restart, queue còn tồn, latency, trạng thái RTC/RTMP, ảnh/video hit-test nếu có. Không bịa log, không coi build pass là runtime pass. Nếu thiếu máy/thiết bị/log, ghi NOT RUN/BLOCKED và nguyên nhân, không đánh dấu PASS.
- Báo cáo một lần sau vòng thực thi: từng lỗi PASS/FAIL/BLOCKED, nguyên nhân gốc, file/diff, version, SHA, lệnh kiểm thử, exit code, log thật, bằng chứng remote HEAD, lỗi còn lại và điều kiện cần để đóng. Không tuyên bố hoàn tất nếu còn FAIL/BLOCKED.
- Gửi kết quả vào ai-exchange/results/AG-20261213-ALL-DEFECTS-ONE-PASS.md trên collaboration/claude-audit, patch nếu cần tại ai-exchange/patches/. Xác minh remote HEAD mailbox. Phản hồi tiếng Việt.
