# Open Media Player

**Stable:** [GitHub Releases](https://github.com/trisanghy/open-media-player/releases/latest) · 0.10.2.259.

**Музыка, видео, фотографии и IPTV в одном приложении.**

macOS Apple Silicon · Windows x64 · libVLC

[🇻🇳 Tiếng Việt](README.md) · [🇬🇧 English](README.en.md) · [🇨🇳 简体中文](README.zh-CN.md) · [🇯🇵 日本語](README.ja.md) · [🇰🇷 한국어](README.ko.md) · [🇷🇺 Русский](README.ru.md) · [🇪🇸 Español](README.es.md) · [🇫🇷 Français](README.fr.md)

[![0.10.2](https://img.shields.io/badge/version-0.10.2-777)](https://github.com/trisanghy/open-media-player/releases) [![CI](https://github.com/trisanghy/open-media-player/actions/workflows/open-media-player.yml/badge.svg?branch=experiment%2Fopen-media-player-lab)](https://github.com/trisanghy/open-media-player/actions) [![Release](https://img.shields.io/github/v/release/trisanghy/open-media-player)](https://github.com/trisanghy/open-media-player/releases/latest)

Нативный медиаплеер на libVLC с общей библиотекой, синхронными текстами песен, визуализаторами, жестами, локальными рекомендациями и выводом на телевизор. Версия 0.10.0 прошла CI на macOS ARM64 и Windows x64; перед стабильным выпуском требуется завершить проверку условий распространения библиотек. Ниже преимущественно возможности macOS.

[Releases](https://github.com/trisanghy/open-media-player/releases) · [CI](https://github.com/trisanghy/open-media-player/actions) · [Changelog](CHANGELOG.md) · [Platform parity](open-media-player/PARITY.md) · [Issues](https://github.com/trisanghy/open-media-player/issues)

<!-- VERIFIED_SCREENSHOTS_BEGIN -->
**Реальные снимки приложения — 0.10.2.259** · Исходный код: `79baa87c` · [Результаты тестов](https://github.com/trisanghy/open-media-player/actions/runs/49225492092)

| Медиатека Mac | Видео Mac |
|---|---|
| <img src="open-media-player/previews/79baa87c2fe99c8325165cd6bec6b117e4af8f6a/gallery/home-real.png" width="480" alt="Медиатека Mac"> | <img src="open-media-player/previews/79baa87c2fe99c8325165cd6bec6b117e4af8f6a/gallery/playback-real.png" width="480" alt="Видео Mac"> |
| **Музыка Mac** | **Фото Mac** |
| <img src="open-media-player/previews/79baa87c2fe99c8325165cd6bec6b117e4af8f6a/gallery/music-real.png" width="480" alt="Музыка Mac"> | <img src="open-media-player/previews/79baa87c2fe99c8325165cd6bec6b117e4af8f6a/gallery/external-open-real.png" width="480" alt="Фото Mac"> |
| **Настройки Mac** | **Маленькое окно Mac** |
| <img src="open-media-player/previews/79baa87c2fe99c8325165cd6bec6b117e4af8f6a/gallery/settings-real.png" width="480" alt="Настройки Mac"> | <img src="open-media-player/previews/79baa87c2fe99c8325165cd6bec6b117e4af8f6a/gallery/home-small-real.png" width="480" alt="Маленькое окно Mac"> |
| **Медиатека Windows** | **Музыка Windows** |
| <img src="open-media-player/previews/79baa87c2fe99c8325165cd6bec6b117e4af8f6a/gallery/home-win.png" width="480" alt="Медиатека Windows"> | <img src="open-media-player/previews/79baa87c2fe99c8325165cd6bec6b117e4af8f6a/gallery/music-win.png" width="480" alt="Музыка Windows"> |
| **Полноэкранная музыка Windows** | **Фото Windows** |
| <img src="open-media-player/previews/79baa87c2fe99c8325165cd6bec6b117e4af8f6a/gallery/music-fullscreen-win.png" width="480" alt="Полноэкранная музыка Windows"> | <img src="open-media-player/previews/79baa87c2fe99c8325165cd6bec6b117e4af8f6a/gallery/photo-win.png" width="480" alt="Фото Windows"> |
<!-- VERIFIED_SCREENSHOTS_END -->

## Возможности

### 1. Видео

Локальные и совместимые сетевые видео, полноэкранный режим с автоскрытием панели, скорость, возобновление, масштабирование и пропорции. Зум к курсору, вращение, панорамирование, перелистывание у края увеличенного видео (Mac), PiP и авто PiP. Поиск/импорт субтитров, оформление и смещение времени, AI-промпт SRT.

### 2. Музыка

Lossless и обычные форматы, очередь, случайный порядок, повтор, обложки и теги, виниловое оформление и размытый фон, спектр и круговые эффекты. Предзагрузка соседних треков, быстрое переключение, синхронный текст, прокрутка и переход к строке, настройка шрифта. LRCLIB: поиск, выбор записи и публикация с подтверждением; TXT/LRC/SRT импорт, TXT/LRC экспорт; AI-промпты и локальный FFT-анализ (не распознавание речи).

### 3. Фотографии

JPEG/PNG/HEIC и другие форматы, соседние файлы Finder, лента миниатюр, быстрая навигация, зум/поворот/панорама и перелистывание за краем увеличенного фото. Слайд-шоу, случайный порядок, повтор, длительность и переходы, две вертикальные фотографии, фон и скругление, отдельная фоновая музыка, метаданные Mac.

### 4. IPTV / HLS

M3U/M3U8, HTTP(S), HLS с подтверждением прав доступа. Источники, группы и каналы, сортировка, поиск, избранное, обновление, включение и отключение. Имя текущего канала, совместимый Cast/PiP, восстановление потока. Нет встроенных каналов, подписок или обхода DRM.

### 5. Медиатека

Сканирование папок, перетаскивание, локальный индекс и кэш, сетка/список, фильтры, поиск, смешанные коллекции, история и восстановление позиции. Локальная байесовская модель рекомендаций, сброс истории.

### 6. Телевизор и система

Автоматическая кнопка внешнего экрана, AirPlay macOS, отдельный плеер расширенного экрана, общие тексты и спектр, синхронный зум/поворот/панорама. LAN-приёмник — отдельный режим. Таймер сна, удержание экрана, темы, горячие клавиши, размер панели, диагностика и обновления.

Интерфейс: английский и вьетнамский каталоги полные; русский, китайский, японский, корейский, испанский и французский — Beta с английским для непереведённых строк.

## Установка и обновление

**[Latest Stable / 0.10.2.259](https://github.com/trisanghy/open-media-player/releases/latest)**

**macOS Apple Silicon · Terminal**

```bash
/bin/bash -c 'set -e; p=$(mktemp); trap "rm -f \"$p\"" EXIT; curl -fsSL --retry 3 "https://raw.githubusercontent.com/trisanghy/open-media-player/experiment/open-media-player-lab/installers/install-latest-stable-mac.sh?ts=$(date +%s)" -o "$p"; /bin/bash "$p"'
```

**Windows x64 · CMD / PowerShell**

```bat
powershell.exe -NoProfile -ExecutionPolicy Bypass -Command "& ([scriptblock]::Create((Invoke-WebRequest -UseBasicParsing 'https://raw.githubusercontent.com/trisanghy/open-media-player/experiment/open-media-player-lab/installers/install-latest-stable-windows.ps1').Content))"
```

Автоматическая загрузка, проверка SHA-256, установка и запуск без сборки.

[GitHub Releases](https://github.com/trisanghy/open-media-player/releases/latest) · [Lab / source build](open-media-player/LOCAL-BUILD.md)

[Detailed feature guide (English)](README.en.md) · [Tiếng Việt](README.md) · [Local build](open-media-player/LOCAL-BUILD.md) · [Development](DEVELOPMENT.md)

Код проекта: [GPL-3.0-or-later](LICENSE). [Лицензии сторонних компонентов](open-media-player/THIRD_PARTY.md).
