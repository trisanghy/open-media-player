# Open Media Player

**すべてのメディアを一つに。幅広いコーデックとロスレス音楽。**

macOS Apple Silicon · Windows x64 · SwiftUI / WPF · libVLC

## 🌐 Languages / Ngôn ngữ

[**🇻🇳 Tiếng Việt**](README.md) · [**🇬🇧 English**](README.en.md) · [**🇨🇳 简体中文**](README.zh-CN.md) · [**🇯🇵 日本語**](README.ja.md) · [**🇰🇷 한국어**](README.ko.md) · [**🇷🇺 Русский**](README.ru.md) · [**🇪🇸 Español**](README.es.md) · [**🇫🇷 Français**](README.fr.md)

[![Preview CI](https://github.com/trisanghy/open-media-player/actions/workflows/open-media-player.yml/badge.svg)](https://github.com/trisanghy/open-media-player/actions) · [Changelog](CHANGELOG.md) · [Issues](https://github.com/trisanghy/open-media-player/issues)

> 開発プレビューです。Stable 版は未公開です。macOS と Windows の機能や検証範囲は異なります。

## 直感的なオールインワン・ライブラリ

音楽、映画、写真、プレイリスト、IPTV を一つの画面で管理。フォルダーのスキャン、ファイル閲覧、検索、並べ替え、お気に入り、再開をアプリ切替なしで利用できます。

両 OS は VLC Media Player の libVLC エンジンを採用し、同等に幅広い互換性を目指します。ファイル管理、同期歌詞、ジャケット、スペクトラムなどの体験を拡張します。

### ロスレス音楽と多彩な音声形式

ロスレス・高品質音声：FLAC、ALAC、WAV/PCM、AIFF/AIF、APE、WavPack (WV)、TTA。TAK、CAF、W64、AIFC、DSD (DSF/DFF)、TrueHD (THD) も認識。一般的な音声：MP3、AAC、M4A、OGG、Opus、WMA、MKA、MIDI。

動画：MP4、MKV、MOV、AVI、WebM、M4V、TS/M2TS、MPEG、WMV、FLV、VOB、3GP、OGV、ISO。写真：JPEG、PNG、HEIC/HEIF、GIF、TIFF、BMP、WebP。IPTV：M3U/M3U8、HLS。

> ライブラリが認識する形式であり、すべての変種のデコードを保証するものではありません。実際の対応は libVLC、コンテナ、OS、機器に依存します。VLC を上回るデコード性能や bit-perfect 出力を証明する網羅的な検証は未実施です。

## コマンドひとつで試用・インストール

**macOS：最新ソースを試す**

```bash
/bin/bash -c 'set -e; p=$(mktemp); trap "rm -f \"$p\"" EXIT; curl -fsSL "https://raw.githubusercontent.com/trisanghy/open-media-player/experiment/open-media-player-lab/open-media-player/build-latest-mac.sh?ts=$(date +%s)" -o "$p"; /bin/bash "$p" try'
```

**macOS：最新プレビューをインストール**

```bash
/bin/bash -c 'set -e; p=$(mktemp); trap "rm -f \"$p\"" EXIT; curl -fsSL "https://raw.githubusercontent.com/trisanghy/open-media-player/experiment/open-media-player-lab/open-media-player/build-latest-mac.sh?ts=$(date +%s)" -o "$p"; /bin/bash "$p" install'
```

開発ブランチの最新ソースをビルドし、アプリの署名を検証します。試用モードでは終了時に一時アプリを削除し、インストールモードでは `~/Applications` に保存します。対応する Apple 開発ツールが必要で、不足時はインストールを要求できます。システム確認が必要な場合があります。 [macOS](open-media-player/LOCAL-BUILD.md).

**Windows x64 · CMD / PowerShell — 最新のテスト済み Lab 版をインストール・更新**

```bat
powershell.exe -NoProfile -Command "& ([scriptblock]::Create((Invoke-WebRequest -UseBasicParsing 'https://raw.githubusercontent.com/trisanghy/open-media-player/experiment/open-media-player-lab/open-media-player/install-latest-windows.ps1').Content))"
```

最新の有効な Windows ビルドを選び、SHA-256 を検証してユーザー領域にインストールし、ショートカットを作成します。GH_TOKEN/GITHUB_TOKEN がない場合はブラウザーで GitHub にログインし、ZIP をダウンロードしてパスを入力します。Stable 版ではありません。

## 主な機能

- **音楽** — ローカル楽曲、ジャケット、同期歌詞、プレイリスト、シャッフル、リピート、履歴。
- **動画** — ローカル・対応ネットワーク動画、字幕の検索と読み込み、全画面、アスペクト比。
- **写真** — 閲覧、スライドショー、拡大、移動、回転。ジェスチャーは OS に依存します。
- **IPTV** — 許可された M3U/HLS ソースを管理。チャンネルや契約は提供しません。
- **ライブラリ** — フォルダーのスキャン、表示切替、更新、お気に入り、並べ替え、複数選択、アクセント記号を無視する検索。
- **再生操作** — シーク、曲送り、再開、メディアキー、対応するスリープタイマー。
- **カスタマイズ** — テーマ、文字、アニメーション、言語。アプリは英語とベトナム語が有効です。

### 音楽と歌詞

同期歌詞をクリックしてシークし、時間のずれを調整できます。書体、サイズ、太さ、行間、配置を変更し、歌詞やジャケットを検索できます。TXT/LRC/SRT の読み込み、TXT/LRC の書き出しに対応。AI プロンプト、音源、歌詞ファイルをまとめてコピーでき、貼り付けは受信アプリに依存します。Mac の全画面では歌詞はスペクトラムと操作バーの上に表示され、スクロールバーを隠し、行の明るさだけが変化します。

## 対応環境と制限

Mac は Apple Silicon ARM64、SwiftUI/AppKit、VLCKit、ソースビルドと DMG 検証、ソース版選択。Windows は x64、WPF/.NET 8、LibVLCSharp、自己完結 ZIP と CI 版選択・ローカル検証。Intel Mac、32 ビットおよび旧 Windows は未検証。PiP、Cast、AirPlay、トラックパッド、写真の変形は実機確認が必要です。Windows のネイティブ AirPlay 送信は未実装です。 [Mac / Windows](open-media-player/PARITY.md).

## 実際の画面とテスト

| macOS — Library | macOS — Playback |
|---|---|
| <img src="open-media-player/previews/600694044d78b82b4c11fe02099860dedadc7b75/home-real.png" width="430" alt="macOS library"> | <img src="open-media-player/previews/600694044d78b82b4c11fe02099860dedadc7b75/playback-real.png" width="430" alt="macOS playback"> |

画像は移行前 Mac 0.9.211 の実 CI キャプチャです。現在の HEAD ではありません。独立リポジトリ初回 CI（4434986）は翻訳、Mac ビルド/DMG/GUI、Windows 再生、パリティチェックに合格しました。後続コミットや全操作の保証ではありません。

[CI](https://github.com/trisanghy/open-media-player/actions/runs/47273434295) · [Windows screenshots](https://github.com/trisanghy/open-media-player/actions/runs/47273434295/artifacts/15812735640) · [Mac screenshots](https://github.com/trisanghy/open-media-player/actions/runs/47273434295/artifacts/15812976962)

## ダウンロードと検証

| OS | Preview |
|---|---|
| macOS ARM64 | [Source launcher](open-media-player/build-latest-mac.sh) · [Archive launcher](open-media-player/run-latest-mac.sh) |
| Windows x64 | [ZIP](open-media-player/install-latest-windows.ps1) |

GitHub artifact には有効期限があり、ログインが必要な場合があります。コミットとチェックサムを確認してください。アーカイブ版 Mac は HEAD より古い場合があります。OS のセキュリティを無効化しないでください。 [Actions](https://github.com/trisanghy/open-media-player/actions).

## ソースからビルド

```bash
git clone -b experiment/open-media-player-lab https://github.com/trisanghy/open-media-player.git
cd open-media-player
bash open-media-player/build.sh
```

Mac は対応する Swift/Clang と macOS SDK、Windows は .NET 8 SDK と Windows ビルド環境が必要です。 [CI](.github/workflows/open-media-player.yml).

## プライバシー・権利・サポート

ライブラリと設定は端末に保存されます。オンラインの画像・歌詞・字幕検索は検索語やメタデータを外部に送信する場合があります。権利のあるメディアのみ利用し、非公開 URL、トークン、認証情報、個人ファイルを公開しないでください。不具合報告には OS、アーキテクチャ、バージョン、SHA、再現手順、個人情報を除いたログを添えてください。ライセンスと再配布条件は審査中です。Stable は自動公開しません。

[Issues](https://github.com/trisanghy/open-media-player/issues) · [Development](DEVELOPMENT.md) · [Third party](open-media-player/THIRD_PARTY.md) · [Migration](MIGRATION.md) · [Open Projects](https://trisanghy.github.io/)
