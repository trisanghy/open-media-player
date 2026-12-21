<h1 align="center">Open Media Player</h1>
<p align="center"><strong>Nghe theo cách của bạn. Xem mọi thứ trong một ứng dụng.</strong></p>
<p align="center">macOS Apple Silicon · Windows x64 · SwiftUI / AppKit · WPF / .NET · libVLC</p>

**0.11.0.82 (`main`)** — bổ sung duyệt **USB & ổ gắn ngoài, ổ cứng máy, mạng LAN (SMB/AFP/NFS) và Thiết bị Android (MTP native qua IOKit)** với phát trực tiếp HTTP Range không cần tải về, tải thumbnail ảnh/video & filmstrip theo nhu cầu, tự nhận cắm/rút thiết bị, tối ưu trình chiếu & ghép ảnh dọc, đồng bộ giao diện minimalist, giữ nguyên macOS native fullscreen khi thao tác cử chỉ/Next ảnh và tự loại tệp không còn nguồn khỏi mục Vừa phát. Bản Stable đã phát hành gần nhất trên GitHub Releases: [**v0.10.2.259**](https://github.com/trisanghy/open-media-player/releases/tag/v0.10.2.259).

[**🇻🇳 Tiếng Việt**](README.md) · [🇬🇧 English](README.en.md) · [🇨🇳 简体中文](README.zh-CN.md) · [🇯🇵 日本語](README.ja.md) · [🇰🇷 한국어](README.ko.md) · [🇷🇺 Русский](README.ru.md) · [🇪🇸 Español](README.es.md) · [🇫🇷 Français](README.fr.md)

[![Version target](https://img.shields.io/badge/version-0.11.0.82-777)](https://github.com/trisanghy/open-media-player/releases) [![Build & test](https://github.com/trisanghy/open-media-player/actions/workflows/open-media-player.yml/badge.svg?branch=main)](https://github.com/trisanghy/open-media-player/actions/workflows/open-media-player.yml) [![Latest published release](https://img.shields.io/github/v/release/trisanghy/open-media-player)](https://github.com/trisanghy/open-media-player/releases/latest)

[**Tải bản phát hành**](https://github.com/trisanghy/open-media-player/releases) · [Kiểm tra build](https://github.com/trisanghy/open-media-player/actions) · [Nhật ký thay đổi](CHANGELOG.md) · [Báo lỗi](https://github.com/trisanghy/open-media-player/issues) · [Các dự án khác](https://trisanghy.github.io/)

Open Media Player kết hợp trình nghe nhạc, xem phim, duyệt ảnh, trình chiếu, IPTV/HLS và duyệt **Thiết bị & ổ đĩa ngoài (USB, ổ cứng, LAN, Thiết bị Android MTP)** trong một thư viện media thống nhất. Dựa trên libVLC, ứng dụng hướng đến khả năng tương thích codec rộng của VLC, đồng thời tập trung vào trải nghiệm quản lý nội dung, lời nhạc đồng bộ, hiệu ứng trực quan, điều khiển bằng cử chỉ và trình phát màn hình ngoài. Không cần mở bốn ứng dụng khác nhau để thưởng thức thư viện của mình.

Chỉ bản có trên GitHub Releases và đã vượt qua các kiểm tra phát hành mới được xem là Stable. Các tính năng mô tả bên dưới chủ yếu phản ánh bản macOS; Windows có một số khác biệt được ghi tại [bảng đối chiếu nền tảng](open-media-player/PARITY.md).

## Ảnh chụp ứng dụng thực tế

<!-- VERIFIED_SCREENSHOTS_BEGIN -->
**Ảnh chụp thực tế — 0.10.2.259** · Mã nguồn: `79baa87c` · [Kết quả kiểm thử](https://github.com/trisanghy/open-media-player/actions/runs/49225492092)

| Thư viện Mac | Video Mac |
|---|---|
| <img src="open-media-player/previews/79baa87c2fe99c8325165cd6bec6b117e4af8f6a/gallery/home-real.png" width="480" alt="Thư viện Mac"> | <img src="open-media-player/previews/79baa87c2fe99c8325165cd6bec6b117e4af8f6a/gallery/playback-real.png" width="480" alt="Video Mac"> |
| **Nhạc Mac** | **Xem ảnh Mac** |
| <img src="open-media-player/previews/79baa87c2fe99c8325165cd6bec6b117e4af8f6a/gallery/music-real.png" width="480" alt="Nhạc Mac"> | <img src="open-media-player/previews/79baa87c2fe99c8325165cd6bec6b117e4af8f6a/gallery/external-open-real.png" width="480" alt="Xem ảnh Mac"> |
| **Cài đặt Mac** | **Cửa sổ nhỏ Mac** |
| <img src="open-media-player/previews/79baa87c2fe99c8325165cd6bec6b117e4af8f6a/gallery/settings-real.png" width="480" alt="Cài đặt Mac"> | <img src="open-media-player/previews/79baa87c2fe99c8325165cd6bec6b117e4af8f6a/gallery/home-small-real.png" width="480" alt="Cửa sổ nhỏ Mac"> |
| **Thư viện Windows** | **Nhạc Windows** |
| <img src="open-media-player/previews/79baa87c2fe99c8325165cd6bec6b117e4af8f6a/gallery/home-win.png" width="480" alt="Thư viện Windows"> | <img src="open-media-player/previews/79baa87c2fe99c8325165cd6bec6b117e4af8f6a/gallery/music-win.png" width="480" alt="Nhạc Windows"> |
| **Nhạc toàn màn hình Windows** | **Ảnh Windows** |
| <img src="open-media-player/previews/79baa87c2fe99c8325165cd6bec6b117e4af8f6a/gallery/music-fullscreen-win.png" width="480" alt="Nhạc toàn màn hình Windows"> | <img src="open-media-player/previews/79baa87c2fe99c8325165cd6bec6b117e4af8f6a/gallery/photo-win.png" width="480" alt="Ảnh Windows"> |
<!-- VERIFIED_SCREENSHOTS_END -->

## Những điểm khác biệt nổi bật

| Trải nghiệm | Tính năng |
|---|---|
| Thiết bị & ổ đĩa ngoài (Mac & Windows) | Duyệt trực tiếp USB, ổ cứng ngoài, chia sẻ LAN (SMB/AFP/NFS/UNC) và Thiết bị Android (MTP native qua IOKit trên Mac & WPD MTP trên Windows); stream video trực tiếp, tự nhận cắm/rút và dùng đầy đủ cử chỉ/slideshow như thư mục nội bộ. |
| Nghe nhạc như một không gian riêng | Lời đồng bộ, bấm lời để tua, nền blur theo cover, đĩa than và nhiều kiểu spectrum. |
| Lướt media như trên điện thoại | Pinch, zoom bám con trỏ, pan, xoay, vuốt chuyển ảnh/video ở mép và giữ đúng lớp toàn màn hình macOS. |
| Slideshow có nhạc riêng | Tải trước ảnh kế tiếp, chọn nhạc nền độc lập, ghép hai ảnh dọc ổn định không nháy và tùy chỉnh hiệu ứng. |
| Trình phát TV riêng | Nút TV tự hiện khi có màn hình ngoài trên Mac; giao diện nghe nhạc, lyric và spectrum. |
| Công cụ lời và phụ đề | LRCLIB, chỉnh timestamp, xuất LRC/TXT, tạo prompt AI và dữ liệu phân tích âm thanh cục bộ. |
| Thư viện thông minh | Gợi ý Bayesian tại máy, tìm không dấu, cache ảnh, tự dọn mục không còn nguồn khỏi Vừa phát và bộ sưu tập đa loại media. |

## 1. Video — từ xem nhanh đến rạp phim tại nhà

- Phát video cục bộ và luồng mạng tương thích qua libVLC; điều chỉnh tốc độ, âm lượng, tua, lặp, chuyển tệp.
- Toàn màn hình thực sự, thanh điều khiển nổi tự ẩn khi không thao tác; tránh vùng tai thỏ trên Mac khi cần.
- Fit, Fill, Stretch và kích thước gốc 100%; zoom, xoay tự do/xoay 90°, pan và đặt lại góc nhìn.
- Zoom theo tiêu điểm chuột, pinch bằng trackpad; vuốt ngang chuyển video, kể cả khi đã zoom và kéo tới mép khung hình (Mac).
- PiP cửa sổ nhỏ độc lập, quay lại trình phát chính, tùy chọn PiP tự động; luôn nổi trên cửa sổ khác.
- Tìm phụ đề tự động hoặc thủ công theo ngôn ngữ, chọn bản phù hợp; nhập phụ đề từ tệp, hỗ trợ tạo prompt AI cho SRT.
- Tùy chỉnh kiểu chữ, kích thước, màu, độ đậm, nền và độ lệch thời gian phụ đề.
- Tiếp tục phim chưa xem hết, nhớ vị trí phát, ghim video phát khi khởi động.
- Cast tới thiết bị tương thích; phát video ra màn hình ngoài qua cửa sổ TV native trên Mac.

## 2. Âm nhạc — lossless, lời đồng bộ và không gian thưởng thức riêng

### Trình phát và chất lượng âm thanh
- Hỗ trợ thư viện nhạc lossless và nhiều định dạng audio; giải mã bằng libVLC. Phát tuần tự, ngẫu nhiên theo nhóm media, lặp một bài hoặc cả danh sách.
- Tìm và lưu ảnh bìa, metadata từ tag nhạc, tệp đi kèm và nguồn trực tuyến được bật; sửa tên bài, ca sĩ và ảnh bìa, tùy chọn nhúng metadata vào tệp hỗ trợ.
- Giao diện đĩa than và ảnh bìa, nền blur lấy màu từ cover, chế độ toàn màn hình tập trung vào âm nhạc, thu gọn hoặc mở rộng khung lời và danh sách.
- Spectrum phản ứng theo âm thanh với nhiều preset: cột, sóng, hiệu ứng phát sáng, kiểu tròn quanh đĩa than; có thể đổi kiểu hoặc tắt. Tối ưu tần số cập nhật theo màn hình Mac.
- Tải trước bài lân cận, cache ảnh bìa, metadata và lời, giảm độ trễ chuyển bài; chuyển tiếp ảnh và nền, vuốt ngang, hỗ trợ nhấn Next/Previous liên tục.
- Điều khiển nhạc qua phím media, menu bar/điều khiển hệ thống ở nơi hỗ trợ, Now Playing và ảnh bìa AirPlay khi thiết bị nhận hỗ trợ.

### Lời bài hát và công cụ dành cho người yêu nhạc
- Tìm lời qua LRCLIB, hỗ trợ bản có timestamp hoặc lời thường; dò tên có/không dấu, các phiên bản và ca sĩ khác nhau.
- Tự cuộn đồng bộ theo thời gian phát, làm nổi bật câu đang hát, chạm/bấm câu để tua đến đoạn đó; chỉnh độ lệch timestamp và lưu lựa chọn.
- Tùy chỉnh font, kích cỡ, độ đậm, khoảng cách dòng, căn giữa; thông số riêng cho cửa sổ và toàn màn hình. Làm mờ lời xung quanh, không đổi cỡ chữ gây nhảy dòng.
- Nhập TXT/LRC/SRT; xuất TXT hoặc LRC UTF-8, sửa lời và thời gian. Có thể dùng bản thu khác với lời thường nếu timestamp không tương thích.
- Tạo prompt AI kèm dữ liệu bài, lời hiện có và tệp nhạc khi người dùng yêu cầu; xuất TXT AI Free với dữ liệu phân tích tín hiệu tại máy (FFT, năng lượng, nhịp/onset). Không tự gửi audio lên AI hoặc khẳng định phân tích tín hiệu nhận dạng được từ.
- Chia sẻ lời tự nhập lên LRCLIB sau xác nhận, kiểm tra tên/ca sĩ/thời lượng, tránh ghi đè nhầm bản thu, kiểm tra timestamp và trạng thái xác minh bản ghi; chữ ký đóng góp tùy chọn. Chỉ chia sẻ nội dung có quyền.

## 3. Hình ảnh — thư viện, cử chỉ và slideshow

- Duyệt JPEG, PNG, HEIC/HEIF, GIF, TIFF, BMP, WebP và các định dạng được hệ điều hành hỗ trợ.
- Mở ảnh từ Finder, quét ảnh lân cận cùng thư mục, xem toàn màn hình, thanh filmstrip thu nhỏ hiện khi chuyển ảnh (Mac).
- Pinch-to-zoom bám con trỏ, pan, xoay tự do và bắt góc 90°, đặt lại góc nhìn; giữ phím trái/phải để lướt ảnh nhanh.
- Vuốt hai ngón giống Photos trên iPhone: kéo tới mép khi đang zoom rồi vuốt tiếp sang ảnh trước/sau; kéo ngược để hủy, không bắt buộc thu nhỏ.
- Slideshow theo thứ tự hoặc ngẫu nhiên, lặp, thời gian mỗi ảnh và thời lượng hiệu ứng tùy chỉnh, hiệu ứng chuyển cảnh, tự chạy khi mở ứng dụng nếu bật.
- Ghép hai ảnh dọc cạnh nhau để tận dụng màn hình ngang, điều chỉnh bo góc và màu nền.
- Phát nhạc nền độc lập khi duyệt ảnh hoặc slideshow; chọn nhiều bài từ thư viện, tạm dừng, chuyển bài và tua nhạc mà không làm mất ảnh đang xem.
- Sửa thông tin hiển thị ảnh, tùy chọn metadata nâng cao trên Mac; xem trình chiếu trên màn hình ngoài và đồng bộ zoom/xoay/pan.

## 4. IPTV / HLS — quản lý nguồn và kênh của bạn

- Nhập tệp M3U/M3U8, playlist từ URL HTTP(S), HLS hoặc luồng tương thích; phân biệt playlist media và manifest HLS.
- Xác nhận quyền sử dụng trước khi nhập nguồn hoặc phát URL chưa được chấp thuận.
- Quản lý nhiều nguồn, thư mục/nhóm kênh, đổi tên, làm mới, ẩn/hiện nguồn, nhóm và từng kênh; dữ liệu được lưu giữa các phiên.
- Tìm kiếm, sắp xếp, đánh dấu kênh yêu thích; danh sách/lưới, quản lý thứ tự và trạng thái mở nhóm.
- Tên kênh thực tế trên thanh phát thay vì tên nguồn; chuyển kênh theo danh sách, phát toàn màn hình và PiP ở nơi hỗ trợ.
- Cơ chế xử lý mở luồng, trạng thái chờ và phục hồi khi quá thời gian; khả năng phát tùy codec, URL và dịch vụ cung cấp.
- Cast hoặc trình phát trên TV native cho kênh tương thích. Ứng dụng không cung cấp kênh, tài khoản thuê bao, vượt DRM hoặc quyền truy cập trái phép.

## 5. Một thư viện dành cho mọi nội dung

- Quét thư mục do bạn chọn, thêm tệp/URL, kéo thả, tự quét lại; bộ chỉ mục lưu trên thiết bị và cache thumbnail giúp giảm tải khi cuộn.
- Hiển thị dạng danh sách hoặc lưới, điều chỉnh mật độ; lọc theo nhạc, video, ảnh, thư mục, yêu thích, lịch sử, danh sách phát.
- Tìm nhanh không dấu, tên gần đúng và từ khóa; sắp xếp theo tên, ngày, kích thước hoặc đề xuất; giữ vị trí cuộn và trạng thái thư viện khi quay lại.
- Bộ sưu tập trộn nhiều loại media, chọn nhiều tệp có sẵn, quản lý danh sách và xuất M3U khi phù hợp.
- Nhớ tệp phát gần nhất, vị trí xem, lịch sử và sở thích; mở file bằng ứng dụng mặc định sau khi người dùng đồng ý.
- **“Xem gì hôm nay?”**: gợi ý theo thói quen bằng mô hình Bayesian cục bộ, đổi nhóm nội dung hoặc làm mới đề xuất. Dữ liệu thói quen dùng cho mô hình này ở trên thiết bị, có thể xóa lịch sử và tắt nút đề xuất.

## 6. Trình phát TV, kết nối và tiện ích hệ thống

- Chromecast/DLNA hoặc VLC renderer tương thích tùy thiết bị và backend; AirPlay âm thanh, màn hình qua tính năng macOS.
- Nút phát TV tự xuất hiện khi macOS phát hiện màn hình ngoài có dây hoặc không dây; một chạm khi chỉ có một màn, lựa chọn khi có nhiều màn.
- Cửa sổ TV độc lập ở chế độ mở rộng, dùng bố cục nghe nhạc chung, cover, lời, spectrum và thanh thời gian; điều chỉnh lệch lời TV.
- Đồng bộ zoom, xoay, pan trên Mac và màn hình TV native. Phản chiếu màn hình dùng fullscreen; TV Receiver qua LAN là chế độ riêng, có địa chỉ/mã kết nối và không hỗ trợ đầy đủ mọi thao tác native.
- Hẹn giờ dừng phát, tắt màn hình hoặc tắt máy (tùy quyền hệ thống); tùy chọn giữ màn hình sáng.
- Phím tắt cấu hình được, phím media, ẩn con trỏ và thanh điều khiển khi toàn màn hình, hỗ trợ Reduce Motion; bật/tắt hiệu ứng.
- Theme, tùy chỉnh tỷ lệ nút và chiều cao thanh điều khiển riêng cho cửa sổ và fullscreen, menu ngữ cảnh, chẩn đoán/debug có thể bật/tắt.
- Cập nhật và chọn phiên bản từ mã nguồn/artifact đã kiểm tra; xem log và phiên bản hiện tại.

## Định dạng media

| Nhóm | Định dạng tiêu biểu được thư viện nhận diện |
|---|---|
| Lossless | FLAC, ALAC, WAV/PCM, AIFF, APE, WavPack, TTA; nhận diện thêm TAK, CAF, W64, AIFC, DSD DSF/DFF, TrueHD |
| Audio | MP3, AAC, M4A, OGG, Opus, WMA, MKA, MIDI |
| Video | MP4, MKV, MOV, AVI, WebM, M4V, TS/M2TS, MPEG, WMV, FLV, VOB, 3GP, OGV, ISO |
| Ảnh | JPEG, PNG, HEIC/HEIF, GIF, TIFF, BMP, WebP |
| Mạng | M3U, M3U8, HLS, URL luồng tương thích |

Danh sách trên mô tả nhận diện tệp, không bảo đảm giải mã mọi biến thể. Phụ thuộc libVLC, container, hệ điều hành, thiết bị và nguồn phát. Không khẳng định codec vượt VLC, đầu ra bit-perfect hoặc phát được nội dung bảo vệ DRM.

## Tải xuống, cài đặt và cập nhật

- **Bản Stable:** [GitHub Releases](https://github.com/trisanghy/open-media-player/releases/latest); kiểm tra SHA256SUMS.txt. Mac ARM64 DMG và Windows x64 ZIP độc lập. App Mac ký ad-hoc, chưa notarize; không tắt Gatekeeper toàn hệ thống.
- **Mac — cài bản mã nguồn Lab mới nhất** (Terminal, Apple Silicon):

```bash
/bin/bash -c 'set -e; p=$(mktemp); trap "rm -f \"$p\"" EXIT; curl -fsSL --retry 3 "https://raw.githubusercontent.com/trisanghy/open-media-player/experiment/open-media-player-lab/open-media-player/build-latest-mac.sh?ts=$(date +%s)" -o "$p"; /bin/bash "$p" install latest'
```

Đổi `install latest` thành `try latest` để mở bản tạm, hoặc chọn phiên bản từ trình cập nhật. Cần Command Line Tools/SDK Apple tương thích; trình cài đặt giữ ứng dụng tại `~/Applications`. [Hướng dẫn build](open-media-player/LOCAL-BUILD.md).

**Windows x64 — cài artifact Lab đã kiểm tra** (CMD/PowerShell):

```bat
powershell.exe -NoProfile -Command "& ([scriptblock]::Create((Invoke-WebRequest -UseBasicParsing 'https://raw.githubusercontent.com/trisanghy/open-media-player/experiment/open-media-player-lab/open-media-player/install-latest-windows.ps1').Content))"
```

Script xác minh SHA-256 artifact; có thể yêu cầu tải ZIP qua trình duyệt và nhập đường dẫn. Đây là bản Lab, không phải bản Stable.

| Nền tảng | Giao diện & engine | Lưu ý |
|---|---|---|
| macOS ARM64 | SwiftUI, AppKit, VLCKit/libVLC | macOS 13+ theo cấu hình build; cần thử trên hệ điều hành thực |
| Windows x64 | WPF, .NET 8, LibVLCSharp/libVLC | Một số cử chỉ trackpad, video transform, AirPlay/TV, phụ đề và slideshow khác Mac |

[Đối chiếu tính năng và kiểm thử](open-media-player/PARITY.md). Mac Intel, Windows ARM64/32-bit chưa xác minh. Ứng dụng có bộ chọn 8 ngôn ngữ: tiếng Việt, tiếng Anh, tiếng Trung giản thể, Nhật, Hàn, Nga, Tây Ban Nha và Pháp. Catalog Anh/Việt đầy đủ; sáu ngôn ngữ bổ sung đang ở Beta và dùng tiếng Anh cho phần chưa dịch. Bản dịch UI chưa được xác minh toàn bộ trên hai nền tảng.

## Quyền riêng tư, đóng góp và kiểm thử

Thư viện, gợi ý cục bộ và thiết lập lưu trên máy. Nếu bật/tự yêu cầu tra cứu online, dịch vụ ảnh bìa, lời, phụ đề có thể nhận metadata/từ khóa; việc chia sẻ LRCLIB cần xác nhận. TV LAN chỉ dùng mạng tin cậy. Không đăng URL riêng, token hoặc dữ liệu cá nhân trong issue. Tôn trọng quyền tác giả, điều khoản nhà cung cấp và giấy phép bên thứ ba.

[Changelog](CHANGELOG.md) · [Quy trình phát triển](DEVELOPMENT.md) · [Thư viện bên thứ ba](open-media-player/THIRD_PARTY.md) · [Kiểm thử CI](https://github.com/trisanghy/open-media-player/actions) · [Góp ý](https://github.com/trisanghy/open-media-player/issues).

Kiểm tra build Mac/Windows, playback, UI, bản dịch và checksum trước khi công bố Stable.

## Giấy phép mã nguồn mở

Mã nguồn dự án: [GPL-3.0-or-later](LICENSE). Giấy phép và bản quyền thư viện bên thứ ba: [Thông báo chung](open-media-player/THIRD_PARTY.md).

## Cài đặt Stable mới nhất — macOS / Windows

Chỉ cài bản phát hành Stable công khai; không chọn Lab, Preview hoặc artifact CI. Các trình cài kiểm tra SHA-256 trước khi thay thế ứng dụng. Thoát ứng dụng trước khi cài.

**macOS · Apple Silicon**

```bash
/bin/bash -c 'set -e; p=$(mktemp); trap "rm -f \"$p\"" EXIT; curl -fsSL https://raw.githubusercontent.com/trisanghy/open-media-player/main/open-media-player/install-mac-stable.sh -o "$p"; /bin/bash "$p"'
```

**Windows · x64 (CMD / PowerShell)**

```powershell
powershell.exe -NoProfile -Command "& ([scriptblock]::Create((Invoke-WebRequest -UseBasicParsing 'https://raw.githubusercontent.com/trisanghy/open-media-player/main/open-media-player/install-windows-stable.ps1').Content))"
```

[GitHub Releases](https://github.com/trisanghy/open-media-player/releases)

## Hệ sinh thái Trisanghy

- [Open Media Player](https://github.com/trisanghy/open-media-player) — Trình phát nhạc và quản lý thư viện
- [Open IPTV Pro](https://github.com/trisanghy/open-iptv-pro) — Xem truyền hình trực tuyến
- [Keep Screen On](https://github.com/trisanghy/keep-screen-on-apps-schedule) — Quản lý màn hình và lịch trình
- [UE BOOM Control](https://github.com/trisanghy/ue-boom-control) — Quản lý và điều khiển loa
- [Open Clipboard Pro](https://github.com/trisanghy/open-clipboard-pro) — Lịch sử và đồng bộ clipboard

[Danh mục lệnh cài Stable dùng chung](https://github.com/trisanghy/open-clipboard-pro/blob/main/docs/ecosystem-credits.json)
