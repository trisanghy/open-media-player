# Open Media Player

**所有媒体，一个应用。广泛的编解码支持与无损音乐。**

macOS Apple Silicon · Windows x64 · SwiftUI / WPF · libVLC

## 🌐 Languages / Ngôn ngữ

[**🇻🇳 Tiếng Việt**](README.md) · [**🇬🇧 English**](README.en.md) · [**🇨🇳 简体中文**](README.zh-CN.md) · [**🇯🇵 日本語**](README.ja.md) · [**🇰🇷 한국어**](README.ko.md) · [**🇷🇺 Русский**](README.ru.md) · [**🇪🇸 Español**](README.es.md) · [**🇫🇷 Français**](README.fr.md)

[![Preview CI](https://github.com/trisanghy/open-media-player/actions/workflows/open-media-player.yml/badge.svg)](https://github.com/trisanghy/open-media-player/actions) · [Changelog](CHANGELOG.md) · [Issues](https://github.com/trisanghy/open-media-player/issues)

> 开发预览版，尚无 Stable 正式版。macOS 和 Windows 的功能及验证范围可能不同。

## 直观的一体化媒体库

在同一界面管理音乐、影片、照片、播放列表与 IPTV。扫描文件夹、浏览、搜索、排序、收藏，无需切换应用即可切换媒体并恢复播放。

Mac 和 Windows 均采用 VLC Media Player 的 libVLC 播放引擎，力求提供同等广泛的编解码兼容性，并扩展文件管理、同步歌词、封面和频谱体验。

### 无损音乐与多格式音频

无损及高质量音频：FLAC、ALAC、WAV/PCM、AIFF/AIF、APE、WavPack (WV)、TTA。另识别 TAK、CAF、W64、AIFC、DSD (DSF/DFF)、TrueHD (THD)。常用音频：MP3、AAC、M4A、OGG、Opus、WMA、MKA、MIDI。

视频：MP4、MKV、MOV、AVI、WebM、M4V、TS/M2TS、MPEG、WMV、FLV、VOB、3GP、OGV、ISO。图片：JPEG、PNG、HEIC/HEIF、GIF、TIFF、BMP、WebP。IPTV：M3U/M3U8、HLS。

> 以上为媒体库识别的格式，并不保证所有变体均可解码。实际支持取决于 libVLC 版本、容器、系统与设备；尚无全面测试证明解码能力超过 VLC 或实现 bit-perfect 输出。

## 一键体验或安装

**macOS：试用最新源码**

```bash
/bin/bash -c 'set -e; p=$(mktemp); trap "rm -f \"$p\"" EXIT; curl -fsSL "https://raw.githubusercontent.com/trisanghy/open-media-player/experiment/open-media-player-lab/open-media-player/build-latest-mac.sh?ts=$(date +%s)" -o "$p"; /bin/bash "$p" try'
```

**macOS：安装最新预览版**

```bash
/bin/bash -c 'set -e; p=$(mktemp); trap "rm -f \"$p\"" EXIT; curl -fsSL "https://raw.githubusercontent.com/trisanghy/open-media-player/experiment/open-media-player-lab/open-media-player/build-latest-mac.sh?ts=$(date +%s)" -o "$p"; /bin/bash "$p" install'
```

脚本编译开发分支最新源码并验证应用签名。试用模式退出后清理临时应用；安装模式保留在 `~/Applications`。需要兼容的 Apple 开发工具，缺少时可请求安装；系统可能要求确认。 [macOS](open-media-player/LOCAL-BUILD.md).

**Windows x64 · CMD / PowerShell — 安装或更新最新已测试 Lab 版本**

```bat
powershell.exe -NoProfile -Command "& ([scriptblock]::Create((Invoke-WebRequest -UseBasicParsing 'https://raw.githubusercontent.com/trisanghy/open-media-player/experiment/open-media-player-lab/open-media-player/install-latest-windows.ps1').Content))"
```

脚本选择最新有效的 Windows 构建，验证 SHA-256，安装到用户目录并创建快捷方式。没有 GH_TOKEN/GITHUB_TOKEN 时，通过浏览器登录 GitHub、下载 ZIP 并输入路径。非 Stable 版本。

## 主要功能

- **音乐** — 本地歌曲、封面、同步歌词、播放列表、随机播放、循环及历史。
- **视频** — 本地文件、兼容网络流、字幕搜索与导入、全屏和画面比例。
- **照片** — 浏览、幻灯片、缩放、平移和旋转；手势支持因系统而异。
- **IPTV** — 管理获授权的 M3U/HLS 来源；不提供频道或订阅。
- **媒体库** — 扫描文件夹、隐藏或显示来源、刷新、收藏、排序、多选及忽略重音符号的搜索。
- **播放控制** — 定位、切换曲目、恢复播放、媒体键及受支持的睡眠定时。
- **个性化** — 主题、字体、动效；应用当前启用英语和越南语。

### 音乐与歌词

点击同步歌词可定位播放，支持调整时间偏移、字体、字号、字重、行距和对齐。查找封面与不同歌词版本，导入 TXT/LRC/SRT，导出 TXT/LRC。可一起复制 AI 提示词、音频及现有歌词文件，粘贴取决于接收应用。Mac 全屏歌词位于频谱和控制栏上方，隐藏滚动条，当前行仅改变亮度。

## 支持平台与限制

Mac：Apple Silicon ARM64、SwiftUI/AppKit、VLCKit，源码构建、DMG 验证和源码版本选择。Windows：x64、WPF/.NET 8、LibVLCSharp，独立 ZIP、CI 版本选择及本地验证。Intel Mac、32 位与旧版 Windows 尚未验证。PiP、Cast、AirPlay、触控板和图片变换需实机确认；Windows 未实现原生 AirPlay 发送。 [Mac / Windows](open-media-player/PARITY.md).

## 真实截图与测试

| macOS — Library | macOS — Playback |
|---|---|
| <img src="open-media-player/previews/600694044d78b82b4c11fe02099860dedadc7b75/home-real.png" width="430" alt="macOS library"> | <img src="open-media-player/previews/600694044d78b82b4c11fe02099860dedadc7b75/playback-real.png" width="430" alt="macOS playback"> |

下图为迁移前 Mac 0.9.211 的真实 CI 截图，不代表当前 HEAD。独立仓库首次 CI（4434986）通过语言检查、Mac 构建/DMG/GUI、Windows 播放及平台一致性检查；不代表后续提交或所有操作均已验证。

[CI](https://github.com/trisanghy/open-media-player/actions/runs/47273434295) · [Windows screenshots](https://github.com/trisanghy/open-media-player/actions/runs/47273434295/artifacts/15812735640) · [Mac screenshots](https://github.com/trisanghy/open-media-player/actions/runs/47273434295/artifacts/15812976962)

## 下载与验证

| OS | Preview |
|---|---|
| macOS ARM64 | [Source launcher](open-media-player/build-latest-mac.sh) · [Archive launcher](open-media-player/run-latest-mac.sh) |
| Windows x64 | [ZIP](open-media-player/install-latest-windows.ps1) |

GitHub artifact 有有效期，可能需要登录。检查提交与可用校验和。归档 Mac 版本可能落后于 HEAD。不要关闭系统安全机制。 [Actions](https://github.com/trisanghy/open-media-player/actions).

## 从源码构建

```bash
git clone -b experiment/open-media-player-lab https://github.com/trisanghy/open-media-player.git
cd open-media-player
bash open-media-player/build.sh
```

Mac 需要兼容 Swift/Clang 和 macOS SDK；Windows 需要 .NET 8 SDK 和 Windows 构建环境。 [CI](.github/workflows/open-media-player.yml).

## 隐私、版权与支持

媒体库与设置保存在设备上。在线封面、歌词及字幕搜索可能向外部服务传输关键词和媒体元数据。仅使用获授权内容，不公开私有 URL、令牌、账户或个人文件。报错时提供系统、架构、版本、SHA、重现步骤及脱敏日志。源码许可和第三方再分发义务仍待审查，不自动发布 Stable。

[Issues](https://github.com/trisanghy/open-media-player/issues) · [Development](DEVELOPMENT.md) · [Third party](open-media-player/THIRD_PARTY.md) · [Migration](MIGRATION.md) · [Open Projects](https://trisanghy.github.io/)
