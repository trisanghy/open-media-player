# Open Media Player

**Stable:** [GitHub Releases](https://github.com/trisanghy/open-media-player/releases/latest) · 0.10.2.259.

**음악, 동영상, 사진, IPTV를 한 앱에서.**

macOS Apple Silicon · Windows x64 · libVLC

[🇻🇳 Tiếng Việt](README.md) · [🇬🇧 English](README.en.md) · [🇨🇳 简体中文](README.zh-CN.md) · [🇯🇵 日本語](README.ja.md) · [🇰🇷 한국어](README.ko.md) · [🇷🇺 Русский](README.ru.md) · [🇪🇸 Español](README.es.md) · [🇫🇷 Français](README.fr.md)

[![0.10.2](https://img.shields.io/badge/version-0.10.2-777)](https://github.com/trisanghy/open-media-player/releases) [![CI](https://github.com/trisanghy/open-media-player/actions/workflows/open-media-player.yml/badge.svg?branch=experiment%2Fopen-media-player-lab)](https://github.com/trisanghy/open-media-player/actions) [![Release](https://img.shields.io/github/v/release/trisanghy/open-media-player)](https://github.com/trisanghy/open-media-player/releases/latest)

libVLC 기반의 네이티브 미디어 플레이어로 동기화 가사, 스펙트럼, 제스처, 로컬 추천 및 외부 화면을 통합합니다. 0.10.0은 macOS ARM64 및 Windows x64 CI를 통과했으며, Stable 출시 전 라이브러리 재배포 검토가 남아 있습니다. 아래 기능은 주로 macOS 기준입니다.

[Releases](https://github.com/trisanghy/open-media-player/releases) · [CI](https://github.com/trisanghy/open-media-player/actions) · [Changelog](CHANGELOG.md) · [Platform parity](open-media-player/PARITY.md) · [Issues](https://github.com/trisanghy/open-media-player/issues)

<!-- VERIFIED_SCREENSHOTS_BEGIN -->
**실제 앱 스크린샷 — 0.10.2.259** · 소스: `79baa87c` · [테스트 결과](https://github.com/trisanghy/open-media-player/actions/runs/49225492092)

| Mac 라이브러리 | Mac 동영상 |
|---|---|
| <img src="open-media-player/previews/79baa87c2fe99c8325165cd6bec6b117e4af8f6a/gallery/home-real.png" width="480" alt="Mac 라이브러리"> | <img src="open-media-player/previews/79baa87c2fe99c8325165cd6bec6b117e4af8f6a/gallery/playback-real.png" width="480" alt="Mac 동영상"> |
| **Mac 음악** | **Mac 사진** |
| <img src="open-media-player/previews/79baa87c2fe99c8325165cd6bec6b117e4af8f6a/gallery/music-real.png" width="480" alt="Mac 음악"> | <img src="open-media-player/previews/79baa87c2fe99c8325165cd6bec6b117e4af8f6a/gallery/external-open-real.png" width="480" alt="Mac 사진"> |
| **Mac 설정** | **Mac 작은 창** |
| <img src="open-media-player/previews/79baa87c2fe99c8325165cd6bec6b117e4af8f6a/gallery/settings-real.png" width="480" alt="Mac 설정"> | <img src="open-media-player/previews/79baa87c2fe99c8325165cd6bec6b117e4af8f6a/gallery/home-small-real.png" width="480" alt="Mac 작은 창"> |
| **Windows 라이브러리** | **Windows 음악** |
| <img src="open-media-player/previews/79baa87c2fe99c8325165cd6bec6b117e4af8f6a/gallery/home-win.png" width="480" alt="Windows 라이브러리"> | <img src="open-media-player/previews/79baa87c2fe99c8325165cd6bec6b117e4af8f6a/gallery/music-win.png" width="480" alt="Windows 음악"> |
| **Windows 전체 화면 음악** | **Windows 사진** |
| <img src="open-media-player/previews/79baa87c2fe99c8325165cd6bec6b117e4af8f6a/gallery/music-fullscreen-win.png" width="480" alt="Windows 전체 화면 음악"> | <img src="open-media-player/previews/79baa87c2fe99c8325165cd6bec6b117e4af8f6a/gallery/photo-win.png" width="480" alt="Windows 사진"> |
<!-- VERIFIED_SCREENSHOTS_END -->

## 기능

### 1. 동영상

로컬 및 호환 네트워크 영상, 전체 화면, 자동 숨김 도구 모음, 배속, 이어보기, 맞춤/채우기/늘이기/원본 크기. 커서 중심 확대, 회전, 이동, 확대 상태 가장자리 스와이프 전환(Mac), PiP 및 자동 PiP. 자막 검색·가져오기·스타일·시간 조절, AI SRT 프롬프트.

### 2. 음악

무손실 및 일반 오디오, 순차/셔플/반복, 커버와 태그 편집, 레코드와 흐림 배경, 다양한 스펙트럼과 원형 효과. 인접 곡 미리 로드, 빠른 전환, 동기 가사 자동 스크롤·클릭 탐색·시간 조정·독립 전체 화면 글꼴. LRCLIB 검색 및 확인 후 공유, TXT/LRC/SRT 가져오기, TXT/LRC 내보내기, AI 프롬프트와 로컬 신호 분석 TXT(음성 인식 아님).

### 3. 사진

JPEG/PNG/HEIC, Finder 인접 파일, 필름스트립, 빠른 방향키 탐색, 확대/회전/이동, 확대 중 가장자리 스와이프 및 취소. 슬라이드 쇼, 무작위/반복, 시간·전환 효과, 세로 사진 두 장 배치, 모서리/배경, 독립 배경 음악, Mac 메타데이터 편집.

### 4. IPTV / HLS

M3U/M3U8, HTTP(S), HLS 및 이용 권한 확인. 소스·그룹·채널 관리, 검색, 정렬, 즐겨찾기, 갱신 및 활성화. 실제 채널 이름 표시, 호환 Cast/PiP, 스트림 복구. 채널 또는 구독을 제공하지 않습니다.

### 5. 라이브러리

폴더 검색, 드래그 앤 드롭, 로컬 인덱스/썸네일, 목록/격자, 필터, 혼합 컬렉션, 검색, 기록 및 재생/스크롤 위치 복원. 기기 내 Bayesian 모델 추천 및 기록 초기화.

### 6. TV 및 시스템

외부 디스플레이 자동 감지 TV 버튼, Mac AirPlay, 독립 확장 화면, 가사/스펙트럼, 확대/회전/이동 동기화. LAN 수신기는 별도 모드. 취침 타이머, 화면 유지, 테마, 단축키, 조절 가능한 도구 모음, 로그와 업데이트.

UI: 영어·베트남어 카탈로그 완성. 한국어, 중국어, 일본어, 러시아어, 스페인어, 프랑스어는 Beta이며 미번역 문구는 영어로 표시됩니다.

## 설치 및 업데이트

**[Latest Stable / 0.10.2.259](https://github.com/trisanghy/open-media-player/releases/latest)**

**macOS Apple Silicon · Terminal**

```bash
/bin/bash -c 'set -e; p=$(mktemp); trap "rm -f \"$p\"" EXIT; curl -fsSL --retry 3 "https://raw.githubusercontent.com/trisanghy/open-media-player/experiment/open-media-player-lab/installers/install-latest-stable-mac.sh?ts=$(date +%s)" -o "$p"; /bin/bash "$p"'
```

**Windows x64 · CMD / PowerShell**

```bat
powershell.exe -NoProfile -ExecutionPolicy Bypass -Command "& ([scriptblock]::Create((Invoke-WebRequest -UseBasicParsing 'https://raw.githubusercontent.com/trisanghy/open-media-player/experiment/open-media-player-lab/installers/install-latest-stable-windows.ps1').Content))"
```

자동 다운로드, SHA-256 검증, 설치 및 실행. 소스 빌드 불필요.

[GitHub Releases](https://github.com/trisanghy/open-media-player/releases/latest) · [Lab / source build](open-media-player/LOCAL-BUILD.md)

[Detailed feature guide (English)](README.en.md) · [Tiếng Việt](README.md) · [Local build](open-media-player/LOCAL-BUILD.md) · [Development](DEVELOPMENT.md)

프로젝트 소스: [GPL-3.0-or-later](LICENSE). [제3자 라이선스 및 저작권](open-media-player/THIRD_PARTY.md).
