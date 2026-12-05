<h1 align="center">Open Media Player</h1>
<p align="center"><strong>Tất cả media, một ứng dụng. Phát đa codec, tận hưởng nhạc lossless.</strong></p>
<p align="center">macOS Apple Silicon · Windows x64 · SwiftUI / WPF · libVLC</p>

## 🌐 Languages / Ngôn ngữ

[**🇻🇳 Tiếng Việt**](README.md) · [**🇬🇧 English**](README.en.md) · [**🇨🇳 简体中文**](README.zh-CN.md) · [**🇯🇵 日本語**](README.ja.md) · [**🇰🇷 한국어**](README.ko.md) · [**🇷🇺 Русский**](README.ru.md) · [**🇪🇸 Español**](README.es.md) · [**🇫🇷 Français**](README.fr.md)

[![Preview CI](https://github.com/trisanghy/open-media-player/actions/workflows/open-media-player.yml/badge.svg?branch=experiment%2Fopen-media-player-lab)](https://github.com/trisanghy/open-media-player/actions/workflows/open-media-player.yml) [![Stable release](https://img.shields.io/github/v/release/trisanghy/open-media-player)](https://github.com/trisanghy/open-media-player/releases/latest) [![Platforms](https://img.shields.io/badge/platform-macOS%20%7C%20Windows-555)](https://github.com/trisanghy/open-media-player)

<p align="center"><a href="https://github.com/trisanghy/open-media-player/actions">Bản thử nghiệm</a> · <a href="CHANGELOG.md">Changelog</a> · <a href="https://github.com/trisanghy/open-media-player/issues">Báo lỗi</a> · <a href="https://trisanghy.github.io/">Các dự án khác</a></p>

> **Đang phát triển — chưa có Stable.** Mac và Windows có thể khác nhau về tính năng và kết quả kiểm thử.

## Một thư viện trực quan, một trình phát mạnh mẽ

**Không chỉ là trình phát.** Quản lý nhạc, phim, ảnh, playlist và IPTV trong cùng một giao diện. Quét thư mục, duyệt tệp, tìm kiếm thông minh, sắp xếp, yêu thích và chuyển nội dung liền mạch mà không phải đổi ứng dụng. Mở tệp từ hệ điều hành hoặc từ thư viện; tiếp tục phiên phát trước đó.

**Sức mạnh giải mã của VLC, trải nghiệm thư viện được mở rộng.** Cả Mac và Windows đều sử dụng libVLC — nền tảng giải mã của VLC Media Player — để hướng tới khả năng tương thích đa codec rộng tương đương VLC. Open Media Player tập trung vượt lên ở trải nghiệm quản lý tệp, lời đồng bộ, ảnh bìa, Spectrum và các tiện ích tích hợp, thay vì chỉ phát từng tệp.

### Nhạc lossless và audio đa định dạng

**Lossless / âm thanh chất lượng cao:** FLAC, ALAC, WAV/PCM, AIFF/AIF, APE, WavPack (WV), TTA. Thư viện còn nhận diện TAK, CAF, W64, AIFC, DSD (DSF/DFF), TrueHD (THD). **Nhạc phổ biến:** MP3, AAC, M4A, OGG, Opus, WMA, MKA, MIDI.

**Video:** MP4, MKV, MOV, AVI, WebM, M4V, TS/M2TS, MPEG, WMV, FLV, VOB, 3GP, OGV, ISO. **Ảnh:** JPEG, PNG, HEIC/HEIF, GIF, TIFF, BMP, WebP. **IPTV:** M3U/M3U8, HLS.

> Đây là danh sách định dạng thư viện nhận diện, không phải cam kết giải mã mọi biến thể. Codec thực tế phụ thuộc bản libVLC, container, hệ điều hành và thiết bị; chưa có benchmark toàn bộ codec chứng minh khả năng giải mã vượt VLC hoặc đầu ra bit-perfect.

## Mở hoặc cài đặt bằng một lệnh

**macOS · Terminal — trải nghiệm mã nguồn mới nhất**

```bash
/bin/bash -c 'set -e; p=$(mktemp); trap "rm -f \"$p\"" EXIT; curl -fsSL "https://raw.githubusercontent.com/trisanghy/open-media-player/experiment/open-media-player-lab/open-media-player/build-latest-mac.sh?ts=$(date +%s)" -o "$p"; /bin/bash "$p" try'
```

**macOS · Terminal — cài bản thử nghiệm mới nhất vào máy**

```bash
/bin/bash -c 'set -e; p=$(mktemp); trap "rm -f \"$p\"" EXIT; curl -fsSL "https://raw.githubusercontent.com/trisanghy/open-media-player/experiment/open-media-player-lab/open-media-player/build-latest-mac.sh?ts=$(date +%s)" -o "$p"; /bin/bash "$p" install'
```

Script lấy HEAD mới nhất của nhánh phát triển, build, kiểm tra chữ ký ứng dụng và mở trình phát. Chế độ thử tự dọn ứng dụng tạm khi thoát; chế độ cài đặt giữ app trong `~/Applications`. Cần bộ công cụ phát triển tương thích của Apple; script hỗ trợ yêu cầu cài khi thiếu. Có thể cần xác nhận quyền hệ thống. [Hướng dẫn chi tiết](open-media-player/LOCAL-BUILD.md).

**Windows x64 · CMD / PowerShell — cài hoặc cập nhật bản Lab mới nhất đã qua kiểm thử Windows**

```bat
powershell.exe -NoProfile -Command "& ([scriptblock]::Create((Invoke-WebRequest -UseBasicParsing 'https://raw.githubusercontent.com/trisanghy/open-media-player/experiment/open-media-player-lab/open-media-player/install-latest-windows.ps1').Content))"
```

Script chọn artifact Windows mới nhất còn hạn, kiểm tra SHA-256, cài vào thư mục người dùng, tạo shortcut và mở ứng dụng. Nếu không có GH_TOKEN/GITHUB_TOKEN, đăng nhập GitHub trong trình duyệt, tải ZIP và nhập đường dẫn. Không cần cài công cụ phụ; đây không phải Stable.

## Một nơi dành cho thư viện media của bạn

Thay vì mở nhiều phần mềm để nghe nhạc, xem phim và duyệt ảnh, bạn có thể quản lý các nội dung này trong Open Media Player, chuyển nhanh giữa các chế độ phát và tiếp tục phiên đang xem. Ứng dụng cũng hỗ trợ nguồn IPTV mà bạn có quyền truy cập. Giao diện Mac sử dụng SwiftUI/AppKit, Windows sử dụng WPF; cả hai dựa trên libVLC.

<p align="center"><img src="open-media-player/previews/600694044d78b82b4c11fe02099860dedadc7b75/home-real.png" width="880" alt="Ảnh chụp thật thư viện Open Media Player trên Mac"></p>

*Ảnh CI Mac lưu từ bản 0.9.211 trước khi tách repo; không phải ảnh của HEAD hiện tại.*

## Tính năng nổi bật

| Nhóm tính năng | Trải nghiệm |
|---|---|
| Nghe nhạc | Nhạc cục bộ, ảnh bìa, lời đồng bộ, playlist, phát ngẫu nhiên, lặp một bài hoặc toàn bộ và lịch sử phát. |
| Xem video | Tệp cục bộ, nguồn mạng tương thích, tìm/nhập phụ đề, điều khiển toàn màn hình và tùy chỉnh tỷ lệ hình ảnh. |
| Xem ảnh | Duyệt ảnh, trình chiếu, phóng to, di chuyển và xoay ảnh; thao tác cử chỉ tùy hệ điều hành. |
| IPTV | Nhập và quản lý M3U/HLS hợp pháp, tách nguồn IPTV khỏi bộ sưu tập cục bộ. Ứng dụng không cung cấp kênh hoặc tài khoản thuê bao. |
| Thư viện | Quét thư mục, ẩn/hiện nguồn, quét lại, yêu thích, sắp xếp, chọn nhiều tệp và tìm kiếm không dấu. |
| Điều khiển phát | Tua, chuyển bài, tùy chọn khôi phục phiên, phím multimedia và hẹn giờ ở nơi hỗ trợ. |
| Cá nhân hóa | Giao diện, kiểu chữ, hiệu ứng và ngôn ngữ; tiếng Anh và tiếng Việt đã bật, các bản dịch nháp khác chưa bật. |

### Nghe nhạc theo cách bạn thích

- Lời tự cuộn theo bài đang phát; bấm vào câu để tua tới đoạn tương ứng, chỉnh độ lệch thời gian khi cần.
- Tùy chỉnh font, cỡ chữ, độ đậm, căn lề và khoảng cách dòng. Trên Mac, câu đang hát chỉ thay đổi độ sáng, không làm chữ nhảy dòng.
- Tìm lời theo nhiều phiên bản, tìm ảnh bìa, nhập TXT/LRC/SRT và xuất TXT/LRC.
- Sao chép chung prompt AI, nhạc gốc và tệp lời hiện có ở nơi hỗ trợ. Khả năng dán phụ thuộc ứng dụng nhận clipboard.
- Spectrum phản ứng với âm thanh, nhiều kiểu hiển thị; trên Mac toàn màn hình, lời nằm phía trên Spectrum và thanh điều khiển, thanh cuộn được ẩn.

### Xem phim, duyệt ảnh và IPTV

Mở video, chọn phụ đề, điều khiển phát ngay trên khung trình phát hoặc tổ chức các nguồn M3U/HLS hợp pháp. Toàn màn hình, PiP, Cast, AirPlay, cử chỉ trackpad và thao tác ảnh phụ thuộc nền tảng, cần kiểm thử thêm trên thiết bị thật. Windows chưa có cơ chế gửi AirPlay native.

## Nền tảng hỗ trợ

| | macOS | Windows |
|---|---|---|
| Kiến trúc | Apple Silicon (ARM64) | x64 |
| Giao diện | SwiftUI / AppKit | WPF / .NET 8 |
| Bộ phát | VLCKit / libVLC | LibVLCSharp / libVLC |
| Bản thử nghiệm | Build từ nguồn; CI kiểm tra DMG và lưu gói app | ZIP độc lập |
| Cập nhật trong app | Chọn phiên bản mã nguồn và thay thế sau kiểm tra | Chọn artifact CI, kiểm tra ZIP cục bộ và mở bản riêng |
| Tải bản chính thức | [GitHub Releases](https://github.com/trisanghy/open-media-player/releases) | [GitHub Releases](https://github.com/trisanghy/open-media-player/releases) |

Mac Intel, Windows 32-bit và Windows đời cũ chưa được xác minh. Khả năng phát codec, luồng mạng, phụ đề và thiết bị Cast tùy thuộc nội dung và môi trường. [Đối chiếu tính năng Mac/Windows](open-media-player/PARITY.md).

## Ảnh giao diện và kiểm thử

| Thư viện — Mac | Trình phát — Mac |
|---|---|
| <img src="open-media-player/previews/600694044d78b82b4c11fe02099860dedadc7b75/home-real.png" width="430" alt="Ảnh thư viện Mac"> | <img src="open-media-player/previews/600694044d78b82b4c11fe02099860dedadc7b75/playback-real.png" width="430" alt="Ảnh phát video Mac"> |

[Ảnh cài đặt](open-media-player/previews/600694044d78b82b4c11fe02099860dedadc7b75/settings-real.png) · [Ảnh thật và log Windows](https://github.com/trisanghy/open-media-player/actions/runs/47273434295/artifacts/15812735640) · [Ảnh và log Mac](https://github.com/trisanghy/open-media-player/actions/runs/47273434295/artifacts/15812976962)

Hai ảnh hiển thị là ảnh lịch sử Mac 0.9.211. Các artifact liên kết lấy từ lần CI đầu tiên của repo độc lập, mã nguồn `4434986`, đã đạt kiểm tra đa ngôn ngữ, build/DMG/GUI Mac, smoke playback Windows và parity gate. [Xem kết quả](https://github.com/trisanghy/open-media-player/actions/runs/47273434295). Không dùng kết quả này để khẳng định mọi commit mới hoặc toàn bộ chức năng đã đạt.

## Tải xuống và xác minh

| Hệ điều hành | Bản thử nghiệm |
|---|---|
| Mac ARM64 | [Build từ nguồn](open-media-player/build-latest-mac.sh) · [Mở bản preview lưu trữ](open-media-player/run-latest-mac.sh) |
| Windows x64 | [ZIP đã qua CI](open-media-player/install-latest-windows.ps1) · [Bằng chứng kiểm thử](https://github.com/trisanghy/open-media-player/actions/runs/47273434295/artifacts/15812735640) |
| Tiến độ mới nhất | [GitHub Actions](https://github.com/trisanghy/open-media-player/actions) · [Changelog](CHANGELOG.md) |

Artifact có thời hạn lưu và có thể yêu cầu đăng nhập. Kiểm tra commit, checksum nếu có và nguồn tải trước khi mở. Bản Mac đã lưu có thể cũ hơn HEAD. Không tắt cơ chế bảo mật toàn hệ thống để chạy ứng dụng chưa xác minh.

## Build từ mã nguồn

```bash
git clone -b experiment/open-media-player-lab https://github.com/trisanghy/open-media-player.git
cd open-media-player
bash open-media-player/build.sh
```

Mac cần Swift/Clang và SDK macOS tương thích. Windows cần .NET 8 SDK và môi trường build Windows; xem [workflow](.github/workflows/open-media-player.yml). [Hướng dẫn build Mac](open-media-player/LOCAL-BUILD.md) · [Kiểm tra bản dịch](open-media-player/localization/check.py).

## Quyền riêng tư, bản quyền và hỗ trợ

Thư viện cục bộ và tùy chọn được quản lý trên thiết bị. Khi bật hoặc yêu cầu tìm ảnh bìa, lời hay phụ đề trực tuyến, dịch vụ bên ngoài có thể nhận từ khóa và metadata. Chỉ sử dụng media và nguồn phát mà bạn có quyền truy cập. Không gửi URL riêng, tài khoản, token hay tệp media cá nhân vào issue công khai.

Khi báo lỗi, ghi hệ điều hành, kiến trúc, phiên bản app, commit, các bước tái hiện và ảnh hoặc log đã loại thông tin riêng. [Báo lỗi](https://github.com/trisanghy/open-media-player/issues) · [Quy trình phát triển](DEVELOPMENT.md) · [Thư viện bên thứ ba](open-media-player/THIRD_PARTY.md) · [Nguồn gốc dự án](MIGRATION.md).

Giấy phép mã nguồn và điều kiện phân phối thư viện vẫn cần rà soát. Không tự động phát hành Stable.
