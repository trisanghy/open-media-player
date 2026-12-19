# Open Media Player

**Stable:** [GitHub Releases](https://github.com/trisanghy/open-media-player/releases/latest) · 0.10.2.259.

**Música, vídeo, fotos e IPTV en una sola aplicación.**

macOS Apple Silicon · Windows x64 · libVLC

[🇻🇳 Tiếng Việt](README.md) · [🇬🇧 English](README.en.md) · [🇨🇳 简体中文](README.zh-CN.md) · [🇯🇵 日本語](README.ja.md) · [🇰🇷 한국어](README.ko.md) · [🇷🇺 Русский](README.ru.md) · [🇪🇸 Español](README.es.md) · [🇫🇷 Français](README.fr.md)

[![0.10.2](https://img.shields.io/badge/version-0.10.2-777)](https://github.com/trisanghy/open-media-player/releases) [![CI](https://github.com/trisanghy/open-media-player/actions/workflows/open-media-player.yml/badge.svg?branch=experiment%2Fopen-media-player-lab)](https://github.com/trisanghy/open-media-player/actions) [![Release](https://img.shields.io/github/v/release/trisanghy/open-media-player)](https://github.com/trisanghy/open-media-player/releases/latest)

Reproductor nativo basado en libVLC con una biblioteca unificada, letras sincronizadas, visualizadores, gestos, recomendaciones locales y salida a TV. La versión 0.10.0 ha superado las pruebas CI de macOS ARM64 y Windows x64; la revisión de redistribución de bibliotecas sigue pendiente antes de publicar Stable. Las funciones detalladas corresponden principalmente a macOS.

[Releases](https://github.com/trisanghy/open-media-player/releases) · [CI](https://github.com/trisanghy/open-media-player/actions) · [Changelog](CHANGELOG.md) · [Platform parity](open-media-player/PARITY.md) · [Issues](https://github.com/trisanghy/open-media-player/issues)

<!-- VERIFIED_SCREENSHOTS_BEGIN -->
**Capturas reales — 0.10.2.259** · Código fuente: `79baa87c` · [Pruebas](https://github.com/trisanghy/open-media-player/actions/runs/49225492092)

| Biblioteca Mac | Vídeo Mac |
|---|---|
| <img src="open-media-player/previews/79baa87c2fe99c8325165cd6bec6b117e4af8f6a/gallery/home-real.png" width="480" alt="Biblioteca Mac"> | <img src="open-media-player/previews/79baa87c2fe99c8325165cd6bec6b117e4af8f6a/gallery/playback-real.png" width="480" alt="Vídeo Mac"> |
| **Música Mac** | **Fotos Mac** |
| <img src="open-media-player/previews/79baa87c2fe99c8325165cd6bec6b117e4af8f6a/gallery/music-real.png" width="480" alt="Música Mac"> | <img src="open-media-player/previews/79baa87c2fe99c8325165cd6bec6b117e4af8f6a/gallery/external-open-real.png" width="480" alt="Fotos Mac"> |
| **Configuración Mac** | **Ventana pequeña Mac** |
| <img src="open-media-player/previews/79baa87c2fe99c8325165cd6bec6b117e4af8f6a/gallery/settings-real.png" width="480" alt="Configuración Mac"> | <img src="open-media-player/previews/79baa87c2fe99c8325165cd6bec6b117e4af8f6a/gallery/home-small-real.png" width="480" alt="Ventana pequeña Mac"> |
| **Biblioteca Windows** | **Música Windows** |
| <img src="open-media-player/previews/79baa87c2fe99c8325165cd6bec6b117e4af8f6a/gallery/home-win.png" width="480" alt="Biblioteca Windows"> | <img src="open-media-player/previews/79baa87c2fe99c8325165cd6bec6b117e4af8f6a/gallery/music-win.png" width="480" alt="Música Windows"> |
| **Música a pantalla completa Windows** | **Fotos Windows** |
| <img src="open-media-player/previews/79baa87c2fe99c8325165cd6bec6b117e4af8f6a/gallery/music-fullscreen-win.png" width="480" alt="Música a pantalla completa Windows"> | <img src="open-media-player/previews/79baa87c2fe99c8325165cd6bec6b117e4af8f6a/gallery/photo-win.png" width="480" alt="Fotos Windows"> |
<!-- VERIFIED_SCREENSHOTS_END -->

## Funciones

### 1. Vídeo

Reproducción local y de red compatible, pantalla completa con controles ocultables, velocidad, reanudación, ajuste/relleno/estiramiento/tamaño original. Zoom centrado en el cursor, rotación, desplazamiento y cambio al llegar al borde con zoom (Mac), PiP y PiP automático. Búsqueda/importación de subtítulos, estilo, desfase y prompt AI SRT.

### 2. Música

Formatos sin pérdida y comunes, reproducción secuencial, aleatoria y repetición, carátulas y etiquetas, disco y fondo difuminado, espectros de barras/ondas/circulares. Precarga de pistas, cambio rápido, letras sincronizadas con desplazamiento y salto por línea, fuente y espaciado independientes. LRCLIB búsqueda y publicación confirmada, importación TXT/LRC/SRT, exportación TXT/LRC, prompts AI y análisis local FFT en TXT (no reconocimiento de voz).

### 3. Fotos

JPEG/PNG/HEIC, archivos vecinos desde Finder, tira de miniaturas, navegación rápida, zoom/rotación/desplazamiento, paso al borde con zoom y cancelación. Diapositivas, aleatorio/bucle, tiempos y transiciones, dos retratos juntos, esquinas y fondo, música independiente, metadatos de foto en Mac.

### 4. IPTV / HLS

M3U/M3U8, HTTP(S), HLS; confirmación de derechos. Fuentes, grupos y canales, búsqueda, orden, favoritos, actualización y activación individual. Nombre real del canal, Cast/PiP compatibles y recuperación de flujo. Sin canales, suscripciones ni evasión de DRM incluidos.

### 5. Biblioteca

Escaneo, arrastrar archivos, índice y caché locales, vista lista/cuadrícula, filtros, búsqueda, colecciones mixtas, historial y restauración de posición y desplazamiento. Recomendaciones del modelo bayesiano local con opción de borrar historial.

### 6. TV y sistema

Botón TV automático al conectar pantalla, AirPlay en macOS, ventana independiente extendida, letras/espectro y zoom/rotación/desplazamiento sincronizados. Receptor LAN separado. Temporizador, mantener pantalla activa, temas, atajos, tamaño de controles, diagnóstico y versiones.

Interfaz: catálogos completos en inglés y vietnamita; español, chino, japonés, coreano, ruso y francés en Beta con inglés para textos pendientes.

## Instalar y actualizar

**[Latest Stable / 0.10.2.259](https://github.com/trisanghy/open-media-player/releases/latest)**

**macOS Apple Silicon · Terminal**

```bash
/bin/bash -c 'set -e; p=$(mktemp); trap "rm -f \"$p\"" EXIT; curl -fsSL --retry 3 "https://raw.githubusercontent.com/trisanghy/open-media-player/experiment/open-media-player-lab/installers/install-latest-stable-mac.sh?ts=$(date +%s)" -o "$p"; /bin/bash "$p"'
```

**Windows x64 · CMD / PowerShell**

```bat
powershell.exe -NoProfile -ExecutionPolicy Bypass -Command "& ([scriptblock]::Create((Invoke-WebRequest -UseBasicParsing 'https://raw.githubusercontent.com/trisanghy/open-media-player/experiment/open-media-player-lab/installers/install-latest-stable-windows.ps1').Content))"
```

Descarga, verificación SHA-256, instalación y arranque automáticos, sin compilar.

[GitHub Releases](https://github.com/trisanghy/open-media-player/releases/latest) · [Lab / source build](open-media-player/LOCAL-BUILD.md)

[Detailed feature guide (English)](README.en.md) · [Tiếng Việt](README.md) · [Local build](open-media-player/LOCAL-BUILD.md) · [Development](DEVELOPMENT.md)

Código del proyecto: [GPL-3.0-or-later](LICENSE). [Avisos de terceros](open-media-player/THIRD_PARTY.md).
