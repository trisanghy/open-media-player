# Open Media Player

**音楽、動画、写真、IPTV をひとつのアプリで。**

macOS Apple Silicon · Windows x64 · libVLC

[🇻🇳 Tiếng Việt](README.md) · [🇬🇧 English](README.en.md) · [🇨🇳 简体中文](README.zh-CN.md) · [🇯🇵 日本語](README.ja.md) · [🇰🇷 한국어](README.ko.md) · [🇷🇺 Русский](README.ru.md) · [🇪🇸 Español](README.es.md) · [🇫🇷 Français](README.fr.md)

[![0.10.0](https://img.shields.io/badge/version-0.10.0-777)](https://github.com/trisanghy/open-media-player/releases) [![CI](https://github.com/trisanghy/open-media-player/actions/workflows/open-media-player.yml/badge.svg?branch=experiment%2Fopen-media-player-lab)](https://github.com/trisanghy/open-media-player/actions) [![Release](https://img.shields.io/github/v/release/trisanghy/open-media-player)](https://github.com/trisanghy/open-media-player/releases/latest)

libVLC を基盤としたネイティブプレーヤーです。同期歌詞、オーディオビジュアライザー、ジェスチャー、ローカル推薦、外部画面を統合します。0.10.0 は検証対象であり、正式な公開状況は GitHub Releases を確認してください。以下は主に macOS の機能です。

[Releases](https://github.com/trisanghy/open-media-player/releases) · [CI](https://github.com/trisanghy/open-media-player/actions) · [Changelog](CHANGELOG.md) · [Platform parity](open-media-player/PARITY.md) · [Issues](https://github.com/trisanghy/open-media-player/issues)

<!-- VERIFIED_SCREENSHOTS_BEGIN -->
**macOS 0.10.0 実際のスクリーンショット** · [`cb6a98b3`](https://github.com/trisanghy/open-media-player/commit/cb6a98b37ddc7b887a142a5564e79f8ea7885066) · [CI #47495066527](https://github.com/trisanghy/open-media-player/actions/runs/47495066527)

Mac のビルド、DMG、再生テストは成功。Windows のビルドは成功しましたが回帰テストは中断されました。

| ライブラリ | 動画 |
|---|---|
| <img src="open-media-player/previews/cb6a98b37ddc7b887a142a5564e79f8ea7885066/home-real.png" width="480" alt="ライブラリ"> | <img src="open-media-player/previews/cb6a98b37ddc7b887a142a5564e79f8ea7885066/playback-real.png" width="480" alt="動画"> |
| **音楽** | **Finder から開く** |
| <img src="open-media-player/previews/cb6a98b37ddc7b887a142a5564e79f8ea7885066/music-real.png" width="480" alt="音楽"> | <img src="open-media-player/previews/cb6a98b37ddc7b887a142a5564e79f8ea7885066/external-open-real.png" width="480" alt="Finder から開く"> |
| **設定** | **小型ウィンドウ** |
| <img src="open-media-player/previews/cb6a98b37ddc7b887a142a5564e79f8ea7885066/settings-real.png" width="480" alt="設定"> | <img src="open-media-player/previews/cb6a98b37ddc7b887a142a5564e79f8ea7885066/home-small-real.png" width="480" alt="小型ウィンドウ"> |
<!-- VERIFIED_SCREENSHOTS_END -->

## 機能

### 1. 動画

ローカル・対応ネットワーク動画、全画面、自動非表示の操作バー、速度、再開、Fit/Fill/Stretch、原寸。カーソル中心の拡大、回転、パン、拡大中の端からのページ切替（Mac）、PiP/自動PiP。字幕検索・読込・外観・タイミング調整、AI SRT プロンプト。

### 2. 音楽

ロスレス音源、順次・シャッフル・リピート、カバーとタグ編集、レコード表示とぼかし背景、複数のスペクトラムと円形表示。前後の曲の事前読込と高速切替、同期歌詞・自動スクロール・歌詞からシーク、字体/行間/全画面個別設定。LRCLIB 検索・確認付き投稿、TXT/LRC/SRT 読込、TXT/LRC 出力、AI プロンプトとローカル信号解析 TXT（音声認識ではない）。

### 3. 写真

JPEG/PNG/HEIC 等、Finder の隣接ファイル、フィルムストリップ、キー操作、拡大/回転/パン。拡大したまま端を越えてスワイプし、逆方向で取消。スライドショー、ランダム・ループ、時間と効果、縦写真の並列表示、角丸・背景、独立BGM、Mac メタデータ編集。

### 4. IPTV / HLS

M3U/M3U8、HTTP(S)、HLS、利用権限の確認。ソース・グループ・チャンネル管理、検索、並べ替え、更新、個別有効化、お気に入り。再生中のチャンネル名、対応Cast/PiP、ストリーム復旧。チャンネルや契約は提供しません。

### 5. ライブラリ

フォルダスキャン、ドラッグ＆ドロップ、ローカル索引・サムネイル、一覧/グリッド、検索・フィルタ・混合コレクション、履歴・再生位置・スクロール復元。端末内 Bayesian モデルの「今日は何を見る？」推薦、履歴リセット。

### 6. テレビ・システム

外部画面の自動検出とTVボタン、Mac AirPlay、拡張画面の独立プレーヤー、歌詞・スペクトラム、ズーム/回転/パン同期。LANレシーバーは別方式。スリープタイマー、画面維持、テーマ、ショートカット、操作バーサイズ、ログ、バージョン選択。

UI：英語・ベトナム語のカタログは完全。日本語、中国語、韓国語、ロシア語、スペイン語、フランス語は Beta（未翻訳は英語）。

## インストールと更新

**macOS · Terminal (Lab)**

```bash
/bin/bash -c 'set -e; p=$(mktemp); trap "rm -f \"$p\"" EXIT; curl -fsSL --retry 3 "https://raw.githubusercontent.com/trisanghy/open-media-player/experiment/open-media-player-lab/open-media-player/build-latest-mac.sh?ts=$(date +%s)" -o "$p"; /bin/bash "$p" install latest'
```

**Windows x64 · CMD / PowerShell (Lab)**

```bat
powershell.exe -NoProfile -Command "& ([scriptblock]::Create((Invoke-WebRequest -UseBasicParsing 'https://raw.githubusercontent.com/trisanghy/open-media-player/experiment/open-media-player-lab/open-media-player/install-latest-windows.ps1').Content))"
```

Mac は Apple Silicon と開発ツールが必要。Windows Lab は検証済みアーティファクトを使用し、ログインが必要な場合があります。Stable ではありません。再生は libVLC、環境、形式に依存します。

[Detailed feature guide (English)](README.en.md) · [Tiếng Việt](README.md) · [Local build](open-media-player/LOCAL-BUILD.md) · [Third-party components](open-media-player/THIRD_PARTY.md) · [Development](DEVELOPMENT.md)
