# Open Media Player

**[🇺🇸 English](README.md) · [🇻🇳 Tiếng Việt](README.vi.md)**

Một ứng dụng để nghe nhạc, xem video, duyệt ảnh và phát IPTV. Open Media Player sử dụng libVLC, giao diện SwiftUI/AppKit trên Mac Apple Silicon và WPF trên Windows x64.

> Đây là bản thử nghiệm, chưa phải Stable. Mức độ hoàn thiện và kết quả kiểm thử giữa hai nền tảng có thể khác nhau.

## Trải nghiệm phiên bản mới nhất

[Build và ảnh kiểm thử](https://github.com/trisanghy/open-media-player/actions) · [Nhật ký thay đổi](CHANGELOG.md) · [Báo lỗi](https://github.com/trisanghy/open-media-player/issues)

### macOS (Apple Silicon)

Dán lệnh sau vào Terminal để biên dịch và mở mã nguồn mới nhất, không cần cài ứng dụng lâu dài. Cần bộ công cụ phát triển tương thích của Apple; script hỗ trợ yêu cầu cài khi thiếu. macOS có thể yêu cầu xác nhận.

```bash
/bin/bash -c 'set -e; p=$(mktemp); trap "rm -f \"$p\"" EXIT; curl -fsSL "https://raw.githubusercontent.com/trisanghy/open-media-player/experiment/open-media-player-demo/open-media-player/build-latest-mac.sh?ts=$(date +%s)" -o "$p"; /bin/bash "$p" try'
```

Muốn cài bản thử nghiệm lâu dài, thay `try` cuối lệnh bằng `install`. [Hướng dẫn build và cập nhật](open-media-player/LOCAL-BUILD.md).

### Windows x64

Mở [GitHub Actions](https://github.com/trisanghy/open-media-player/actions), chọn lượt chạy thành công trên nhánh phát triển, tải ZIP Windows, giải nén và mở chương trình. GitHub có thể yêu cầu đăng nhập khi tải artifact. Chưa có bộ cài Stable được xác minh.

## Tính năng

- Quản lý thư viện, thư mục, danh sách yêu thích và playlist; tìm kiếm không dấu.
- Nghe nhạc, xem video, duyệt ảnh và nhập nguồn M3U/HLS mà bạn có quyền truy cập.
- Tìm ảnh bìa, tìm lời, nhập/xuất lời, chỉnh thời gian đồng bộ và kiểu chữ.
- Spectrum, điều khiển phát và giao diện toàn màn hình.

Xem [bảng đối chiếu Mac/Windows](open-media-player/PARITY.md) để biết tính năng còn thiếu và những mục chưa kiểm thử thực tế. Không coi việc đã triển khai mã nguồn là bằng chứng kiểm thử thành công.

## Thông tin dự án

[Nguồn gốc mã nguồn](MIGRATION.md) · [Thư viện bên thứ ba](open-media-player/THIRD_PARTY.md) · [Quy trình phát triển](DEVELOPMENT.md)

Cần rà soát giấy phép mã nguồn và điều kiện phân phối thư viện trước khi phát hành binary công khai. Không tự động phát hành Stable.
