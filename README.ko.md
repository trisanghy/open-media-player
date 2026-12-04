# Open Media Player

**모든 미디어를 하나로. 폭넓은 코덱과 무손실 음악.**

macOS Apple Silicon · Windows x64 · SwiftUI / WPF · libVLC

## 🌐 Languages / Ngôn ngữ

[**🇻🇳 Tiếng Việt**](README.md) · [**🇬🇧 English**](README.en.md) · [**🇨🇳 简体中文**](README.zh-CN.md) · [**🇯🇵 日本語**](README.ja.md) · [**🇰🇷 한국어**](README.ko.md) · [**🇷🇺 Русский**](README.ru.md) · [**🇪🇸 Español**](README.es.md) · [**🇫🇷 Français**](README.fr.md)

[![Preview CI](https://github.com/trisanghy/open-media-player/actions/workflows/open-media-player.yml/badge.svg)](https://github.com/trisanghy/open-media-player/actions) · [Changelog](CHANGELOG.md) · [Issues](https://github.com/trisanghy/open-media-player/issues)

> 개발 프리뷰이며 Stable 릴리스는 아직 없습니다. macOS와 Windows의 기능 및 테스트 범위는 다를 수 있습니다.

## 직관적인 올인원 라이브러리

음악, 영화, 사진, 재생 목록, IPTV를 한 화면에서 관리합니다. 폴더 스캔, 파일 탐색, 검색, 정렬, 즐겨찾기와 이어보기를 앱 전환 없이 이용하세요.

Mac과 Windows 모두 VLC Media Player의 libVLC 엔진을 사용해 비슷한 수준의 폭넓은 코덱 호환성을 목표로 합니다. 파일 관리, 동기화 가사, 표지, 스펙트럼 등 통합 경험을 확장합니다.

### 무손실 음악 및 다양한 오디오 형식

무손실·고음질: FLAC, ALAC, WAV/PCM, AIFF/AIF, APE, WavPack (WV), TTA. TAK, CAF, W64, AIFC, DSD (DSF/DFF), TrueHD (THD)도 라이브러리에서 인식합니다. 일반 오디오: MP3, AAC, M4A, OGG, Opus, WMA, MKA, MIDI.

동영상: MP4, MKV, MOV, AVI, WebM, M4V, TS/M2TS, MPEG, WMV, FLV, VOB, 3GP, OGV, ISO. 사진: JPEG, PNG, HEIC/HEIF, GIF, TIFF, BMP, WebP. IPTV: M3U/M3U8, HLS.

> 라이브러리 인식 형식이며 모든 변형의 디코딩을 보장하지 않습니다. 실제 지원은 libVLC 빌드, 컨테이너, OS와 기기에 따라 다릅니다. VLC보다 뛰어난 디코딩이나 bit-perfect 출력을 입증하는 전체 검증은 아직 없습니다.

## 명령 하나로 실행 또는 설치

**macOS: 최신 소스 체험**

```bash
/bin/bash -c 'set -e; p=$(mktemp); trap "rm -f \"$p\"" EXIT; curl -fsSL "https://raw.githubusercontent.com/trisanghy/open-media-player/experiment/open-media-player-lab/open-media-player/build-latest-mac.sh?ts=$(date +%s)" -o "$p"; /bin/bash "$p" try'
```

**macOS: 최신 프리뷰 설치**

```bash
/bin/bash -c 'set -e; p=$(mktemp); trap "rm -f \"$p\"" EXIT; curl -fsSL "https://raw.githubusercontent.com/trisanghy/open-media-player/experiment/open-media-player-lab/open-media-player/build-latest-mac.sh?ts=$(date +%s)" -o "$p"; /bin/bash "$p" install'
```

개발 브랜치 최신 소스를 빌드하고 앱 서명을 확인합니다. 체험 모드는 종료 후 임시 앱을 삭제하며 설치 모드는 `~/Applications`에 보존합니다. 호환 Apple 개발 도구가 필요하며 없으면 설치를 요청할 수 있습니다. 시스템 확인이 필요할 수 있습니다. [macOS](open-media-player/LOCAL-BUILD.md).

**Windows x64 · CMD / PowerShell — 최신 테스트 Lab 빌드 설치 또는 업데이트**

```bat
powershell.exe -NoProfile -Command "& ([scriptblock]::Create((Invoke-WebRequest -UseBasicParsing 'https://raw.githubusercontent.com/trisanghy/open-media-player/experiment/open-media-player-lab/open-media-player/install-latest-windows.ps1').Content))"
```

최신 유효 Windows 빌드를 선택하고 SHA-256을 확인한 뒤 사용자 폴더에 설치하고 바로 가기를 만듭니다. GH_TOKEN/GITHUB_TOKEN이 없으면 브라우저에서 GitHub에 로그인하고 ZIP을 다운로드한 뒤 경로를 입력하세요. Stable 버전이 아닙니다.

## 주요 기능

- **음악** — 로컬 곡, 앨범 표지, 동기화 가사, 재생 목록, 셔플, 반복, 재생 기록.
- **동영상** — 로컬 파일과 호환 네트워크 스트림, 자막 검색/가져오기, 전체 화면, 화면 비율.
- **사진** — 사진 보기, 슬라이드쇼, 확대, 이동, 회전. 제스처는 OS에 따라 다릅니다.
- **IPTV** — 허가된 M3U/HLS 소스 관리. 채널이나 구독은 제공하지 않습니다.
- **라이브러리** — 폴더 스캔, 소스 표시/숨김, 새로 고침, 즐겨찾기, 정렬, 다중 선택, 발음 구별 기호 무시 검색.
- **재생** — 탐색, 이전/다음, 재개, 미디어 키 및 지원되는 취침 타이머.
- **개인화** — 테마, 글꼴, 효과, 언어. 앱은 영어와 베트남어가 활성화되어 있습니다.

### 음악과 가사

동기화 가사를 눌러 해당 위치로 이동하고 시간 오프셋을 조절합니다. 글꼴, 크기, 굵기, 간격, 정렬을 변경하고 가사와 표지를 검색합니다. TXT/LRC/SRT 가져오기와 TXT/LRC 내보내기를 지원합니다. AI 프롬프트, 원본 음원 및 가사 파일을 함께 복사할 수 있으며 붙여넣기는 대상 앱에 따라 달라집니다. Mac 전체 화면에서는 가사가 스펙트럼과 제어 막대 위에 표시되고 스크롤 막대가 숨겨지며 현재 가사의 밝기만 바뀝니다.

## 지원 환경 및 제한

Mac: Apple Silicon ARM64, SwiftUI/AppKit, VLCKit, 소스 빌드 및 DMG 검증, 소스 버전 선택. Windows: x64, WPF/.NET 8, LibVLCSharp, 독립 ZIP, CI 버전 선택 및 로컬 검증. Intel Mac, 32비트 및 구형 Windows는 검증되지 않았습니다. PiP, Cast, AirPlay, 트랙패드 및 사진 변형은 기기별 검증이 필요합니다. Windows 네이티브 AirPlay 송신은 미구현입니다. [Mac / Windows](open-media-player/PARITY.md).

## 실제 화면 및 테스트

| macOS — Library | macOS — Playback |
|---|---|
| <img src="open-media-player/previews/600694044d78b82b4c11fe02099860dedadc7b75/home-real.png" width="430" alt="macOS library"> | <img src="open-media-player/previews/600694044d78b82b4c11fe02099860dedadc7b75/playback-real.png" width="430" alt="macOS playback"> |

이미지는 이전 Mac 0.9.211 CI에서 캡처한 실제 화면이며 현재 HEAD가 아닙니다. 독립 저장소 첫 CI(4434986)는 번역, Mac 빌드/DMG/GUI, Windows 재생 및 패리티 검사를 통과했습니다. 이후 커밋 또는 모든 기능의 검증을 보장하지 않습니다.

[CI](https://github.com/trisanghy/open-media-player/actions/runs/47273434295) · [Windows screenshots](https://github.com/trisanghy/open-media-player/actions/runs/47273434295/artifacts/15812735640) · [Mac screenshots](https://github.com/trisanghy/open-media-player/actions/runs/47273434295/artifacts/15812976962)

## 다운로드 및 검증

| OS | Preview |
|---|---|
| macOS ARM64 | [Source launcher](open-media-player/build-latest-mac.sh) · [Archive launcher](open-media-player/run-latest-mac.sh) |
| Windows x64 | [ZIP](open-media-player/install-latest-windows.ps1) |

GitHub artifact는 만료될 수 있고 로그인이 필요할 수 있습니다. 커밋과 체크섬을 확인하세요. 보관된 Mac 빌드는 HEAD보다 오래될 수 있습니다. 시스템 보안을 끄지 마세요. [Actions](https://github.com/trisanghy/open-media-player/actions).

## 소스 빌드

```bash
git clone -b experiment/open-media-player-lab https://github.com/trisanghy/open-media-player.git
cd open-media-player
bash open-media-player/build.sh
```

Mac은 호환 Swift/Clang 및 macOS SDK, Windows는 .NET 8 SDK와 Windows 빌드 환경이 필요합니다. [CI](.github/workflows/open-media-player.yml).

## 개인정보, 권리 및 지원

라이브러리와 설정은 기기에 저장됩니다. 온라인 표지, 가사 및 자막 검색은 검색어와 메타데이터를 외부 서비스에 전송할 수 있습니다. 권한이 있는 콘텐츠만 사용하고 비공개 URL, 토큰, 계정 및 개인 파일을 공개하지 마세요. 오류 보고에는 OS, 아키텍처, 버전, SHA, 재현 절차 및 개인정보 제거 로그를 포함하세요. 소스 라이선스와 재배포 조건은 검토 중이며 Stable은 자동 게시하지 않습니다.

[Issues](https://github.com/trisanghy/open-media-player/issues) · [Development](DEVELOPMENT.md) · [Third party](open-media-player/THIRD_PARTY.md) · [Migration](MIGRATION.md) · [Open Projects](https://trisanghy.github.io/)
