# Open Media Player

**Stable:** [GitHub Releases](https://github.com/trisanghy/open-media-player/releases/latest) · 0.10.2.259.

**音乐、视频、照片、IPTV — 一个原生桌面播放器。**

macOS Apple Silicon · Windows x64 · libVLC

[🇻🇳 Tiếng Việt](README.md) · [🇬🇧 English](README.en.md) · [🇨🇳 简体中文](README.zh-CN.md) · [🇯🇵 日本語](README.ja.md) · [🇰🇷 한국어](README.ko.md) · [🇷🇺 Русский](README.ru.md) · [🇪🇸 Español](README.es.md) · [🇫🇷 Français](README.fr.md)

[![0.10.2](https://img.shields.io/badge/version-0.10.2-777)](https://github.com/trisanghy/open-media-player/releases) [![CI](https://github.com/trisanghy/open-media-player/actions/workflows/open-media-player.yml/badge.svg?branch=experiment%2Fopen-media-player-lab)](https://github.com/trisanghy/open-media-player/actions) [![Release](https://img.shields.io/github/v/release/trisanghy/open-media-player)](https://github.com/trisanghy/open-media-player/releases/latest)

基于 libVLC，统一管理本地媒体，提供同步歌词、音频频谱、手势浏览、设备内推荐以及外接电视播放器。0.10.0 已通过 macOS ARM64 与 Windows x64 的 CI 测试；Stable 发布前仍需完成第三方库再分发许可审查。详细功能主要对应 macOS；Windows 差异见平台对照。

[Releases](https://github.com/trisanghy/open-media-player/releases) · [CI](https://github.com/trisanghy/open-media-player/actions) · [Changelog](CHANGELOG.md) · [Platform parity](open-media-player/PARITY.md) · [Issues](https://github.com/trisanghy/open-media-player/issues)

<!-- VERIFIED_SCREENSHOTS_BEGIN -->
**真实应用截图 — 0.10.2.259** · 源代码: `79baa87c` · [测试结果](https://github.com/trisanghy/open-media-player/actions/runs/49225492092)

| Mac 媒体库 | Mac 视频 |
|---|---|
| <img src="open-media-player/previews/79baa87c2fe99c8325165cd6bec6b117e4af8f6a/gallery/home-real.png" width="480" alt="Mac 媒体库"> | <img src="open-media-player/previews/79baa87c2fe99c8325165cd6bec6b117e4af8f6a/gallery/playback-real.png" width="480" alt="Mac 视频"> |
| **Mac 音乐** | **Mac 照片** |
| <img src="open-media-player/previews/79baa87c2fe99c8325165cd6bec6b117e4af8f6a/gallery/music-real.png" width="480" alt="Mac 音乐"> | <img src="open-media-player/previews/79baa87c2fe99c8325165cd6bec6b117e4af8f6a/gallery/external-open-real.png" width="480" alt="Mac 照片"> |
| **Mac 设置** | **Mac 紧凑窗口** |
| <img src="open-media-player/previews/79baa87c2fe99c8325165cd6bec6b117e4af8f6a/gallery/settings-real.png" width="480" alt="Mac 设置"> | <img src="open-media-player/previews/79baa87c2fe99c8325165cd6bec6b117e4af8f6a/gallery/home-small-real.png" width="480" alt="Mac 紧凑窗口"> |
| **Windows 媒体库** | **Windows 音乐** |
| <img src="open-media-player/previews/79baa87c2fe99c8325165cd6bec6b117e4af8f6a/gallery/home-win.png" width="480" alt="Windows 媒体库"> | <img src="open-media-player/previews/79baa87c2fe99c8325165cd6bec6b117e4af8f6a/gallery/music-win.png" width="480" alt="Windows 音乐"> |
| **Windows 全屏音乐** | **Windows 照片** |
| <img src="open-media-player/previews/79baa87c2fe99c8325165cd6bec6b117e4af8f6a/gallery/music-fullscreen-win.png" width="480" alt="Windows 全屏音乐"> | <img src="open-media-player/previews/79baa87c2fe99c8325165cd6bec6b117e4af8f6a/gallery/photo-win.png" width="480" alt="Windows 照片"> |
<!-- VERIFIED_SCREENSHOTS_END -->

## 功能

### 1. 视频

播放本地和兼容网络视频；全屏、自动隐藏控制栏、倍速、进度恢复、Fit/Fill/Stretch、原始尺寸、PiP 与自动 PiP。鼠标焦点缩放、双指旋转与平移、放大后边缘滑动切换视频（Mac）。自动/手动字幕搜索、导入、字幕外观与时间偏移、AI SRT 提示词。

### 2. 音乐

无损与常见音频、顺序/随机/单曲或全部循环、封面和标签编辑、唱片式封面及模糊背景、多款频谱和环形效果。预加载相邻歌曲、快速切歌、同步歌词自动滚动、点击跳转、独立全屏字体与行距、LRCLIB 搜索及经确认分享、TXT/LRC/SRT 导入和 TXT/LRC 导出。AI 提示词和本地 FFT 分析 TXT 导出；不等同于语音识别。

### 3. 照片

JPEG、PNG、HEIC 等；Finder 相邻文件发现、缩略图胶片条、快速键盘浏览、缩放旋转平移、放大后从边缘滑动切换照片。幻灯片、随机/循环、可调时间和过渡、双竖图并排、圆角背景、独立背景音乐、Mac 照片元数据编辑。

### 4. IPTV / HLS

M3U/M3U8、HTTP(S) 播放列表、HLS；导入前确认使用权限。管理来源、组和频道、排序、搜索、收藏、启停、刷新，控制栏显示当前频道。兼容投屏、PiP 和流恢复；不提供频道或订阅，不绕过 DRM。

### 5. 媒体库

自动扫描、拖放、持久索引及缩略图缓存、网格/列表、分类过滤、模糊搜索、混合媒体收藏集、历史、恢复滚动位置和播放进度。基于设备内 Bayesian 模型的“今天看什么？”推荐，可关闭及清除历史。

### 6. 电视与系统

外接屏自动显示 TV 快捷按钮；Mac AirPlay 音频/屏幕、独立扩展屏窗口、共享歌词与频谱、同步缩放旋转平移。LAN 接收器为独立模式。睡眠定时器、保持屏幕唤醒、主题、快捷键、可调控制栏、日志与版本更新。

界面：英语、越南语目录完整；简体中文、西班牙语、日语、韩语、俄语、法语为 Beta，未翻译文本回退到英语。

## 安装与更新

**[Latest Stable / 0.10.2.259](https://github.com/trisanghy/open-media-player/releases/latest)**

**macOS Apple Silicon · Terminal**

```bash
/bin/bash -c 'set -e; p=$(mktemp); trap "rm -f \"$p\"" EXIT; curl -fsSL --retry 3 "https://raw.githubusercontent.com/trisanghy/open-media-player/experiment/open-media-player-lab/installers/install-latest-stable-mac.sh?ts=$(date +%s)" -o "$p"; /bin/bash "$p"'
```

**Windows x64 · CMD / PowerShell**

```bat
powershell.exe -NoProfile -ExecutionPolicy Bypass -Command "& ([scriptblock]::Create((Invoke-WebRequest -UseBasicParsing 'https://raw.githubusercontent.com/trisanghy/open-media-player/experiment/open-media-player-lab/installers/install-latest-stable-windows.ps1').Content))"
```

自动下载、校验 SHA-256、安装并启动，无需编译源码。

[GitHub Releases](https://github.com/trisanghy/open-media-player/releases/latest) · [Lab / source build](open-media-player/LOCAL-BUILD.md)

[Detailed feature guide (English)](README.en.md) · [Tiếng Việt](README.md) · [Local build](open-media-player/LOCAL-BUILD.md) · [Development](DEVELOPMENT.md)

项目源代码：[GPL-3.0-or-later](LICENSE)。[第三方许可与版权声明](open-media-player/THIRD_PARTY.md)。
