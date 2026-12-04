# Open Media Player

**Tu música, vídeos, fotos e IPTV en un solo reproductor.**

macOS Apple Silicon · Windows x64 · SwiftUI / WPF · libVLC

## 🌐 Languages / Ngôn ngữ

[**🇻🇳 Tiếng Việt**](README.md) · [**🇬🇧 English**](README.en.md) · [**🇨🇳 简体中文**](README.zh-CN.md) · [**🇯🇵 日本語**](README.ja.md) · [**🇰🇷 한국어**](README.ko.md) · [**🇷🇺 Русский**](README.ru.md) · [**🇪🇸 Español**](README.es.md) · [**🇫🇷 Français**](README.fr.md)

[![Preview CI](https://github.com/trisanghy/open-media-player/actions/workflows/open-media-player.yml/badge.svg)](https://github.com/trisanghy/open-media-player/actions) · [Changelog](CHANGELOG.md) · [Issues](https://github.com/trisanghy/open-media-player/issues)

> Versión preliminar en desarrollo; aún no hay Stable. Las funciones y las pruebas pueden variar entre macOS y Windows.

## Probar o instalar con un comando

**macOS: probar el código más reciente**

```bash
/bin/bash -c 'set -e; p=$(mktemp); trap "rm -f \"$p\"" EXIT; curl -fsSL "https://raw.githubusercontent.com/trisanghy/open-media-player/experiment/open-media-player-demo/open-media-player/build-latest-mac.sh?ts=$(date +%s)" -o "$p"; /bin/bash "$p" try'
```

**macOS: instalar la versión preliminar más reciente**

```bash
/bin/bash -c 'set -e; p=$(mktemp); trap "rm -f \"$p\"" EXIT; curl -fsSL "https://raw.githubusercontent.com/trisanghy/open-media-player/experiment/open-media-player-demo/open-media-player/build-latest-mac.sh?ts=$(date +%s)" -o "$p"; /bin/bash "$p" install'
```

El script compila la última revisión de desarrollo y comprueba la firma. El modo try elimina la aplicación temporal al salir; install la conserva en `~/Applications`. Se necesitan herramientas compatibles de Apple; el script puede solicitar su instalación y confirmación del sistema. [macOS](open-media-player/LOCAL-BUILD.md).

**Windows x64: abrir la descarga preliminar verificada**

```bat
powershell.exe -NoProfile -Command "Start-Process 'https://github.com/trisanghy/open-media-player/actions/runs/47273434295/artifacts/15812361648'"
```

Inicia sesión en GitHub si es necesario, descarga y extrae el ZIP y ejecuta OpenMediaPlayer.exe. Incluye el runtime de .NET y VLC. El comando abre la página de descarga; no es un instalador automático.

## Funciones destacadas

- **Música** — Pistas locales, carátulas, letras sincronizadas, listas, reproducción aleatoria, repetición e historial.
- **Vídeo** — Archivos y flujos de red compatibles, búsqueda e importación de subtítulos, pantalla completa y relación de aspecto.
- **Fotos** — Visor, presentación, zoom, desplazamiento y rotación; los gestos dependen del sistema.
- **IPTV** — Fuentes M3U/HLS autorizadas. No incluye canales ni suscripciones.
- **Biblioteca** — Escaneo de carpetas, visibilidad de fuentes, actualización, favoritos, ordenación, selección múltiple y búsqueda sin diacríticos.
- **Reproducción** — Búsqueda temporal, cambio de pista, reanudación, teclas multimedia y temporizador donde sea compatible.
- **Personalización** — Temas, tipografía, efectos e idioma. Inglés y vietnamita activos en la aplicación.

### Música y letras

Pulsa una línea sincronizada para ir a su posición y ajusta el desfase temporal. Personaliza fuente, tamaño, peso, interlineado y alineación. Busca letras y carátulas, importa TXT/LRC/SRT y exporta TXT/LRC. Copia juntos el prompt de IA, audio original y letras disponibles; el pegado depende de la aplicación receptora. En pantalla completa de Mac, las letras quedan por encima del espectro y controles, sin barra de desplazamiento; solo cambia el brillo de la línea activa.

## Plataformas y límites

Mac: Apple Silicon ARM64, SwiftUI/AppKit, VLCKit, compilación de código, verificación DMG y selección de versión. Windows: x64, WPF/.NET 8, LibVLCSharp, ZIP autónomo, selección CI y validación local. Mac Intel, Windows de 32 bits y versiones antiguas no verificados. PiP, Cast, AirPlay, gestos y transformaciones requieren pruebas en dispositivos; no hay emisor AirPlay nativo en Windows. [Mac / Windows](open-media-player/PARITY.md).

## Capturas reales y pruebas

| macOS — Library | macOS — Playback |
|---|---|
| <img src="open-media-player/previews/600694044d78b82b4c11fe02099860dedadc7b75/home-real.png" width="430" alt="macOS library"> | <img src="open-media-player/previews/600694044d78b82b4c11fe02099860dedadc7b75/playback-real.png" width="430" alt="macOS playback"> |

Las imágenes son capturas CI de Mac 0.9.211 previas a la migración, no del HEAD actual. El primer CI independiente (4434986) superó localización, compilación/DMG/GUI Mac, reproducción Windows y paridad. No certifica todos los cambios posteriores ni todas las interacciones.

[CI](https://github.com/trisanghy/open-media-player/actions/runs/47273434295) · [Windows screenshots](https://github.com/trisanghy/open-media-player/actions/runs/47273434295/artifacts/15812735640) · [Mac screenshots](https://github.com/trisanghy/open-media-player/actions/runs/47273434295/artifacts/15812976962)

## Descargas y verificación

| OS | Preview |
|---|---|
| macOS ARM64 | [Source launcher](open-media-player/build-latest-mac.sh) · [Archive launcher](open-media-player/run-latest-mac.sh) |
| Windows x64 | [ZIP](https://github.com/trisanghy/open-media-player/actions/runs/47273434295/artifacts/15812361648) |

Los artefactos de GitHub caducan y pueden exigir autenticación. Comprueba el commit y las sumas disponibles. La versión archivada de Mac puede ser anterior a HEAD. No desactives la seguridad del sistema. [Actions](https://github.com/trisanghy/open-media-player/actions).

## Compilar desde el código fuente

```bash
git clone -b experiment/open-media-player-demo https://github.com/trisanghy/open-media-player.git
cd open-media-player
bash open-media-player/build.sh
```

Mac necesita Swift/Clang y SDK de macOS compatibles; Windows requiere SDK .NET 8 y entorno Windows. [CI](.github/workflows/open-media-player.yml).

## Privacidad, derechos y soporte

La biblioteca y los ajustes se guardan en el dispositivo. Las búsquedas en línea de carátulas, letras y subtítulos pueden enviar términos y metadatos a terceros. Usa solo contenidos autorizados y no publiques URL privadas, tokens, credenciales ni archivos personales. Al informar de errores incluye sistema, arquitectura, versión, SHA, pasos y registros sin datos privados. La licencia y la redistribución están pendientes de revisión; no se publica Stable automáticamente.

[Issues](https://github.com/trisanghy/open-media-player/issues) · [Development](DEVELOPMENT.md) · [Third party](open-media-player/THIRD_PARTY.md) · [Migration](MIGRATION.md) · [Open Projects](https://trisanghy.github.io/)
