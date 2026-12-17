# Open Media Player — self-optimize branch

This branch is exclusively for OMP self-optimization in trisanghy/open-media-player, under open-media-player/. Do not edit lab, main, or the old player repository. A Codex candidate checkout is disposable: do not commit, push, install or run the app, access private files, or modify tests, thresholds, version, benchmark or runner. Follow the lead-engineer prompt supplied by codex-ui-review.sh. ChatGPT independently reviews any candidate before a fast-forward commit on this branch. Historical preview artifacts are indexed in archive/README.md; do not restore them into the source working set.

## Quy tắc bất biến chung — Research & Architecture V1 (Sang, 08/12/2026)

Áp dụng cho nghiên cứu, phát triển và tối ưu mọi sản phẩm/nhánh của Sang, trong phạm vi được giao. Chủ động tìm kiến trúc, thuật toán, engine, module, framework, ngôn ngữ và kỹ thuật mới mỗi vòng; ưu tiên tài liệu chính thức, mã nguồn upstream, release notes và benchmark độc lập. Không bị giới hạn bởi stack hiện tại: được đề xuất/thử nghiệm thay, tách, gộp engine, pipeline, renderer, UI, state, cache, dependency, build system, Rust/FFI, native hoặc hybrid nếu phù hợp. Lead engineer được tự quyết các thay đổi lớn trên nhánh thử nghiệm được phép, không cần hỏi lại từng vòng. Quyền này không mở rộng quyền của candidate agent hoặc vượt qua các hạn chế cụ thể về nhánh, dữ liệu, công cụ hay phát hành.

- Xếp ưu tiên theo điểm nghẽn thực tế, tác động kỳ vọng, độ tin cậy, rủi ro, giấy phép, bảo mật, khả năng bảo trì và chi phí; phân biệt giả thuyết với kết quả đo.
- Nếu 3 vòng hợp lệ liên tiếp không có tiến bộ đáng kể hoặc PASS mới (nếu có benchmark PASS), đổi hướng, nghiên cứu kiến trúc khác hoặc prototype A/B; không hạ ngưỡng để thoát bế tắc.
- So sánh baseline/ứng viên trong điều kiện tương đương; kiểm tra chức năng, hiệu năng, CPU/RAM/điện năng và hồi quy theo đặc thù sản phẩm. Lưu nguồn, SHA/version, chỉ số trước/sau, đánh đổi, lý do giữ/loại; không bịa kết quả, không coi PASS lịch sử là kiểm chứng hiện tại.
- Giữ tính năng, chất lượng, UX, dữ liệu, quyền riêng tư, chữ ký, tương thích nền tảng và giấy phép. Thử nghiệm thay engine phải có phương án rollback bằng commit mới; không force-push, không phá dữ liệu.
- Giữ quy tắc version, CI và phát hành hiện có; chỉ sửa nhánh được phép, không tự merge main/Stable hay công bố release thử nghiệm. Chính sách này không cấp quyền triển khai production.
- Tiếp tục tìm cơ hội cải thiện sau khi đạt mục tiêu, nhưng không đổi vô ích. Thực hiện nghiên cứu trong mỗi phiên/vòng runner thực tế, không giả định agent chạy ngầm ngoài phiên.


## Mandatory macOS DMG update workflow

Read and follow `.agents/skills/omp-dmg-update/SKILL.md` before providing any OMP Lab or Self Optimize install/update command. Never merely open a DMG in Finder or require manual drag-and-drop; one command must install and relaunch the verified application. This does not change branch permissions.
