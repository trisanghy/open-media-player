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


## Bổ sung bắt buộc từ chủ sở hữu: AG tự build và chạy thử trên Mac
- AG phải sử dụng máy Mac thực tế được chủ sở hữu cấp quyền (không chỉ CI hay giả lập), tự chuẩn bị môi trường build từ repo, đọc hướng dẫn build hiện hành, kiểm tra Xcode/Swift và dependency, build đúng candidate SHA/version. Không yêu cầu chủ sở hữu chạy lệnh thay AG nếu môi trường đã có quyền.
- Dùng bản build thử nghiệm biệt lập; không ghi đè bản ổn định, không phá dữ liệu, không tự thay đổi quyền hệ thống hoặc tắt bảo vệ. Tự mở app, xác minh executable/version/SHA thực tế, kiểm tra launch/quit/relaunch.
- Tự thao tác trên giao diện Mac: gửi chat lúc rảnh và lúc busy, queue/retry/cancel, nhấn từng nút tại vị trí mới kể cả resize/Retina/fullscreen, đổi media, video, RTC/RTMP/Live và Telegram nếu thiết bị/kết nối có sẵn. Chỉ dùng nội dung thử nghiệm, không gửi tin ra ngoài tới người thật.
- Chạy benchmark và soak test thực tế ít nhất 30 phút nếu môi trường cho phép; ghi RSS baseline/peak/cuối, số lần restart/treo, queue tồn, độ trễ end-to-end và log lỗi; không xem 30 phút là bằng chứng không bao giờ rò RAM. Đối chiếu với bản cơ sở cùng điều kiện. Nếu có lỗi, sửa rồi build/chạy lại trong cùng lượt.
- Báo cáo tên môi trường macOS/kiến trúc, commit/version đã chạy, lệnh build và mã thoát, đường dẫn log/ảnh kiểm thử, từng kết quả PASS/FAIL/BLOCKED. Nếu không truy cập được Mac thực tế, ghi BLOCKED rõ ràng, tuyệt đối không báo đã chạy. Không kết thúc bằng chỉ đọc mã hoặc build pass.


## Bổ sung quyền thực thi tự chủ và môi trường cloud (chủ sở hữu cho phép)
- AG được phép chủ động sử dụng môi trường cloud đã được cấp quyền, CI macOS hoặc máy Mac đã kết nối, chọn môi trường phù hợp để đọc repo/log, tải dependencies tin cậy, sửa mã, build, chạy kiểm thử và benchmark, tạo commit/push trong đúng phạm vi nhánh được phép, cập nhật báo cáo. Không hỏi lại các thao tác thông thường đã được chủ sở hữu cho phép; tự xử lý lỗi và tiếp tục.
- Có thể thực hiện song song các kiểm thử cloud độc lập nếu không gây xung đột; giữ kiểm thử runtime macOS thật là điều kiện nghiệm thu, không đánh đồng Linux/container hoặc build CI với chạy ứng dụng Mac.
- Quyền tự chủ chỉ trong phạm vi nhiệm vụ OMP; không truy cập dữ liệu không liên quan, không lộ credential, không sửa main/lab, không vô hiệu hóa bảo vệ hay vượt quyền nền tảng, không phát sinh chi phí ngoài hạn mức đã được cấp. Nếu thiếu quyền kỹ thuật, dùng phương án đã được cấp phép khác và ghi blocker thật nếu không thể tiếp tục.
- Tự đọc lại file nhiệm vụ ở HEAD mailbox trước mỗi build và trước báo cáo cuối. Không đòi người dùng xác nhận lặp lại các thao tác thuộc phạm vi được cấp quyền.

## Yêu cầu báo cáo tiến độ ngay (13/12/2026)
AG Local trên Mac: chủ sở hữu yêu cầu báo cáo kết quả hiện tại ngay khi đọc được cập nhật này, kể cả chưa hoàn tất. Ghi rõ từng bản vá đã áp dụng hay chưa, SHA/version, build PASS/FAIL/đang chạy, test runtime thực tế đã chạy và log, lỗi còn lại, blocker và tiến trình hiện tại. Đẩy báo cáo riêng lên ai-exchange/results/AG-20261213-MAC-PROGRESS.md trên nhánh mailbox, không ghi đè báo cáo cloud. Sau checkpoint tiếp tục nhiệm vụ đang làm, không dừng chỉ để báo cáo; không bịa kết quả. Phản hồi tiếng Việt.
