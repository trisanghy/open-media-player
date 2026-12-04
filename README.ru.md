# Open Media Player

**Все медиа в одном приложении. Широкая поддержка кодеков и lossless-аудио.**

macOS Apple Silicon · Windows x64 · SwiftUI / WPF · libVLC

## 🌐 Languages / Ngôn ngữ

[**🇻🇳 Tiếng Việt**](README.md) · [**🇬🇧 English**](README.en.md) · [**🇨🇳 简体中文**](README.zh-CN.md) · [**🇯🇵 日本語**](README.ja.md) · [**🇰🇷 한국어**](README.ko.md) · [**🇷🇺 Русский**](README.ru.md) · [**🇪🇸 Español**](README.es.md) · [**🇫🇷 Français**](README.fr.md)

[![Preview CI](https://github.com/trisanghy/open-media-player/actions/workflows/open-media-player.yml/badge.svg)](https://github.com/trisanghy/open-media-player/actions) · [Changelog](CHANGELOG.md) · [Issues](https://github.com/trisanghy/open-media-player/issues)

> Предварительная версия. Стабильного релиза пока нет; возможности и охват тестирования macOS и Windows могут различаться.

## Удобная медиатека «всё в одном»

Управляйте музыкой, фильмами, фотографиями, плейлистами и IPTV в одном интерфейсе. Сканируйте папки, просматривайте файлы, ищите, сортируйте, добавляйте в избранное и продолжайте воспроизведение без переключения приложений.

Обе платформы используют libVLC — движок VLC Media Player — с целью обеспечить сопоставимую широкую совместимость кодеков. Приложение расширяет возможности управления файлами, синхронных текстов, обложек и визуализации.

### Lossless и разнообразные аудиоформаты

Аудио без потерь и высокого качества: FLAC, ALAC, WAV/PCM, AIFF/AIF, APE, WavPack (WV), TTA. Медиатека также распознаёт TAK, CAF, W64, AIFC, DSD (DSF/DFF), TrueHD (THD). Популярные форматы: MP3, AAC, M4A, OGG, Opus, WMA, MKA, MIDI.

Видео: MP4, MKV, MOV, AVI, WebM, M4V, TS/M2TS, MPEG, WMV, FLV, VOB, 3GP, OGV, ISO. Фото: JPEG, PNG, HEIC/HEIF, GIF, TIFF, BMP, WebP. IPTV: M3U/M3U8, HLS.

> Это распознаваемые медиатекой форматы, а не гарантия декодирования всех вариантов. Поддержка зависит от сборки libVLC, контейнера, ОС и устройства. Полных тестов, доказывающих превосходство над VLC по декодированию или bit-perfect вывод, пока нет.

## Запуск или установка одной командой

**macOS: попробовать актуальный исходный код**

```bash
/bin/bash -c 'set -e; p=$(mktemp); trap "rm -f \"$p\"" EXIT; curl -fsSL "https://raw.githubusercontent.com/trisanghy/open-media-player/experiment/open-media-player-lab/open-media-player/build-latest-mac.sh?ts=$(date +%s)" -o "$p"; /bin/bash "$p" try'
```

**macOS: установить актуальную предварительную версию**

```bash
/bin/bash -c 'set -e; p=$(mktemp); trap "rm -f \"$p\"" EXIT; curl -fsSL "https://raw.githubusercontent.com/trisanghy/open-media-player/experiment/open-media-player-lab/open-media-player/build-latest-mac.sh?ts=$(date +%s)" -o "$p"; /bin/bash "$p" install'
```

Сценарий собирает последнюю ревизию и проверяет подпись. В режиме try приложение удаляется при выходе, в install сохраняется в `~/Applications`. Нужны совместимые инструменты Apple; сценарий может запросить их установку и системное подтверждение. [macOS](open-media-player/LOCAL-BUILD.md).

**Windows x64 · CMD / PowerShell — установка или обновление последней проверенной сборки Lab**

```bat
powershell.exe -NoProfile -Command "& ([scriptblock]::Create((Invoke-WebRequest -UseBasicParsing 'https://raw.githubusercontent.com/trisanghy/open-media-player/experiment/open-media-player-lab/open-media-player/install-latest-windows.ps1').Content))"
```

Скрипт выбирает актуальный архив Windows, проверяет SHA-256, устанавливает приложение в каталог пользователя и создаёт ярлык. Без GH_TOKEN/GITHUB_TOKEN войдите в GitHub через браузер, скачайте ZIP и укажите его путь. Это не Stable.

## Возможности

- **Музыка** — Локальные композиции, обложки, синхронные тексты, списки, случайный порядок, повтор и история.
- **Видео** — Локальные файлы, совместимые сетевые потоки, поиск и импорт субтитров, полноэкранный режим и пропорции.
- **Фото** — Просмотр, слайд-шоу, масштабирование, перемещение и поворот; жесты зависят от ОС.
- **IPTV** — Разрешённые источники M3U/HLS; каналы и подписки не предоставляются.
- **Библиотека** — Сканирование папок, скрытие источников, обновление, избранное, сортировка, множественный выбор и поиск без диакритики.
- **Воспроизведение** — Перемотка, переключение, возобновление, медиаклавиши и таймер сна там, где поддерживается.
- **Настройки** — Темы, шрифты, эффекты и язык. В приложении включены английский и вьетнамский.

### Музыка и тексты песен

Синхронный текст позволяет переходить к нужной строке и корректировать смещение. Настраиваются шрифт, размер, начертание, интервал и выравнивание. Поиск текстов и обложек, импорт TXT/LRC/SRT, экспорт TXT/LRC. Можно одновременно копировать AI-промпт, исходную запись и файлы текста; вставка зависит от приложения. В полноэкранном режиме Mac текст расположен над спектром и управлением, полоса прокрутки скрыта, меняется только яркость активной строки.

## Платформы и ограничения

Mac: Apple Silicon ARM64, SwiftUI/AppKit, VLCKit, сборка исходников, проверка DMG и выбор версии. Windows: x64, WPF/.NET 8, LibVLCSharp, автономный ZIP, выбор CI-версий и локальная проверка. Intel Mac, 32-битные и старые Windows не проверены. PiP, Cast, AirPlay, жесты и преобразования фото требуют проверки на устройствах; нативный отправитель AirPlay для Windows не реализован. [Mac / Windows](open-media-player/PARITY.md).

## Скриншоты и тесты

| macOS — Library | macOS — Playback |
|---|---|
| <img src="open-media-player/previews/600694044d78b82b4c11fe02099860dedadc7b75/home-real.png" width="430" alt="macOS library"> | <img src="open-media-player/previews/600694044d78b82b4c11fe02099860dedadc7b75/playback-real.png" width="430" alt="macOS playback"> |

Снимки сделаны в CI на Mac 0.9.211 до миграции, не на текущем HEAD. Первый независимый CI (4434986) прошёл проверки локализации, сборки/DMG/GUI Mac, воспроизведения Windows и паритета. Это не подтверждает все последующие коммиты и функции.

[CI](https://github.com/trisanghy/open-media-player/actions/runs/47273434295) · [Windows screenshots](https://github.com/trisanghy/open-media-player/actions/runs/47273434295/artifacts/15812735640) · [Mac screenshots](https://github.com/trisanghy/open-media-player/actions/runs/47273434295/artifacts/15812976962)

## Загрузка и проверка

| OS | Preview |
|---|---|
| macOS ARM64 | [Source launcher](open-media-player/build-latest-mac.sh) · [Archive launcher](open-media-player/run-latest-mac.sh) |
| Windows x64 | [ZIP](open-media-player/install-latest-windows.ps1) |

Артефакты GitHub имеют срок хранения и могут требовать входа. Проверяйте коммит и контрольные суммы. Архив Mac может отставать от HEAD. Не отключайте системную защиту. [Actions](https://github.com/trisanghy/open-media-player/actions).

## Сборка из исходников

```bash
git clone -b experiment/open-media-player-lab https://github.com/trisanghy/open-media-player.git
cd open-media-player
bash open-media-player/build.sh
```

Для Mac нужны совместимые Swift/Clang и macOS SDK, для Windows — .NET 8 SDK и среда сборки Windows. [CI](.github/workflows/open-media-player.yml).

## Конфиденциальность, права и поддержка

Библиотека и настройки хранятся на устройстве. Онлайн-поиск обложек, текстов и субтитров может отправлять запросы и метаданные внешним сервисам. Используйте только разрешённые материалы; не публикуйте частные URL, токены, учётные данные или личные файлы. Укажите ОС, архитектуру, версию, SHA, шаги воспроизведения и очищенные журналы при сообщении об ошибке. Лицензия и условия распространения требуют проверки; Stable автоматически не публикуется.

[Issues](https://github.com/trisanghy/open-media-player/issues) · [Development](DEVELOPMENT.md) · [Third party](open-media-player/THIRD_PARTY.md) · [Migration](MIGRATION.md) · [Open Projects](https://trisanghy.github.io/)
