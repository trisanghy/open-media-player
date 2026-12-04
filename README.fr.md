# Open Media Player

**Tous vos médias dans une application. Nombreux codecs et musique sans perte.**

macOS Apple Silicon · Windows x64 · SwiftUI / WPF · libVLC

## 🌐 Languages / Ngôn ngữ

[**🇻🇳 Tiếng Việt**](README.md) · [**🇬🇧 English**](README.en.md) · [**🇨🇳 简体中文**](README.zh-CN.md) · [**🇯🇵 日本語**](README.ja.md) · [**🇰🇷 한국어**](README.ko.md) · [**🇷🇺 Русский**](README.ru.md) · [**🇪🇸 Español**](README.es.md) · [**🇫🇷 Français**](README.fr.md)

[![Preview CI](https://github.com/trisanghy/open-media-player/actions/workflows/open-media-player.yml/badge.svg)](https://github.com/trisanghy/open-media-player/actions) · [Changelog](CHANGELOG.md) · [Issues](https://github.com/trisanghy/open-media-player/issues)

> Version de développement Preview ; aucune version Stable pour le moment. Les fonctions et les tests peuvent varier entre macOS et Windows.

## Une médiathèque intuitive tout-en-un

Gérez musique, films, photos, listes et IPTV dans une seule interface. Analysez les dossiers, parcourez les fichiers, recherchez, triez, ajoutez aux favoris et reprenez la lecture sans changer d’application.

Les deux plateformes utilisent libVLC, le moteur de VLC Media Player, avec pour objectif une compatibilité de codecs aussi large. La gestion de fichiers, les paroles synchronisées, les pochettes et le spectre enrichissent l’expérience intégrée.

### Musique sans perte et audio multiformat

Audio sans perte et haute qualité : FLAC, ALAC, WAV/PCM, AIFF/AIF, APE, WavPack (WV), TTA. La médiathèque reconnaît également TAK, CAF, W64, AIFC, DSD (DSF/DFF), TrueHD (THD). Audio courant : MP3, AAC, M4A, OGG, Opus, WMA, MKA, MIDI.

Vidéo : MP4, MKV, MOV, AVI, WebM, M4V, TS/M2TS, MPEG, WMV, FLV, VOB, 3GP, OGV, ISO. Photos : JPEG, PNG, HEIC/HEIF, GIF, TIFF, BMP, WebP. IPTV : M3U/M3U8, HLS.

> Il s’agit des formats reconnus par la médiathèque, sans garantie de décodage de toutes les variantes. La prise en charge dépend de libVLC, du conteneur, du système et de l’appareil. Aucun test exhaustif ne démontre un décodage supérieur à VLC ou une sortie bit-perfect.

## Essayer ou installer en une commande

**macOS : essayer le code source le plus récent**

```bash
/bin/bash -c 'set -e; p=$(mktemp); trap "rm -f \"$p\"" EXIT; curl -fsSL "https://raw.githubusercontent.com/trisanghy/open-media-player/experiment/open-media-player-lab/open-media-player/build-latest-mac.sh?ts=$(date +%s)" -o "$p"; /bin/bash "$p" try'
```

**macOS : installer la dernière version Preview**

```bash
/bin/bash -c 'set -e; p=$(mktemp); trap "rm -f \"$p\"" EXIT; curl -fsSL "https://raw.githubusercontent.com/trisanghy/open-media-player/experiment/open-media-player-lab/open-media-player/build-latest-mac.sh?ts=$(date +%s)" -o "$p"; /bin/bash "$p" install'
```

Le script compile la dernière révision et vérifie la signature. Le mode try supprime l’application temporaire à la fermeture ; install la conserve dans `~/Applications`. Des outils Apple compatibles sont nécessaires ; le script peut demander leur installation et une confirmation système. [macOS](open-media-player/LOCAL-BUILD.md).

**Windows x64 · CMD / PowerShell — installer ou mettre à jour la dernière version Lab testée**

```bat
powershell.exe -NoProfile -Command "& ([scriptblock]::Create((Invoke-WebRequest -UseBasicParsing 'https://raw.githubusercontent.com/trisanghy/open-media-player/experiment/open-media-player-lab/open-media-player/install-latest-windows.ps1').Content))"
```

Le script sélectionne le dernier artefact Windows disponible, vérifie SHA-256, installe dans le dossier utilisateur et crée un raccourci. Sans GH_TOKEN/GITHUB_TOKEN, connectez-vous à GitHub dans le navigateur, téléchargez le ZIP et indiquez son chemin. Ce n’est pas une version Stable.

## Fonctionnalités

- **Musique** — Titres locaux, pochettes, paroles synchronisées, listes, lecture aléatoire, répétition et historique.
- **Vidéo** — Fichiers locaux et flux compatibles, recherche et import de sous-titres, plein écran et format d’image.
- **Photos** — Visionneuse, diaporama, zoom, déplacement et rotation ; gestes selon le système.
- **IPTV** — Sources M3U/HLS autorisées. Aucun canal ni abonnement fourni.
- **Bibliothèque** — Analyse des dossiers, visibilité des sources, actualisation, favoris, tri, sélection multiple et recherche sans diacritiques.
- **Lecture** — Navigation temporelle, changement de piste, reprise, touches multimédias et minuterie selon la plateforme.
- **Personnalisation** — Thèmes, typographie, animations et langue. Anglais et vietnamien actifs dans l’application.

### Musique et paroles

Cliquez sur une ligne synchronisée pour atteindre sa position et corrigez le décalage temporel. Personnalisez police, taille, graisse, interligne et alignement. Recherchez paroles et pochettes, importez TXT/LRC/SRT et exportez TXT/LRC. Copiez ensemble prompt IA, audio original et paroles disponibles ; le collage dépend de l’application destinataire. En plein écran Mac, les paroles restent au-dessus du spectre et des commandes, sans barre de défilement ; seule la luminosité de la ligne active change.

## Plateformes et limites

Mac : Apple Silicon ARM64, SwiftUI/AppKit, VLCKit, compilation source, vérification DMG et choix de version. Windows : x64, WPF/.NET 8, LibVLCSharp, ZIP autonome, sélection CI et validation locale. Mac Intel, Windows 32 bits et anciennes versions non vérifiés. PiP, Cast, AirPlay, gestes et transformations nécessitent des tests sur appareils ; pas d’émetteur AirPlay natif sous Windows. [Mac / Windows](open-media-player/PARITY.md).

## Captures réelles et tests

| macOS — Library | macOS — Playback |
|---|---|
| <img src="open-media-player/previews/600694044d78b82b4c11fe02099860dedadc7b75/home-real.png" width="430" alt="macOS library"> | <img src="open-media-player/previews/600694044d78b82b4c11fe02099860dedadc7b75/playback-real.png" width="430" alt="macOS playback"> |

Les images proviennent du CI Mac 0.9.211 avant migration, pas du HEAD actuel. Le premier CI indépendant (4434986) a réussi les contrôles de localisation, build/DMG/GUI Mac, lecture Windows et parité. Cela ne valide pas les commits ultérieurs ni toutes les interactions.

[CI](https://github.com/trisanghy/open-media-player/actions/runs/47273434295) · [Windows screenshots](https://github.com/trisanghy/open-media-player/actions/runs/47273434295/artifacts/15812735640) · [Mac screenshots](https://github.com/trisanghy/open-media-player/actions/runs/47273434295/artifacts/15812976962)

## Téléchargement et vérification

| OS | Preview |
|---|---|
| macOS ARM64 | [Source launcher](open-media-player/build-latest-mac.sh) · [Archive launcher](open-media-player/run-latest-mac.sh) |
| Windows x64 | [ZIP](open-media-player/install-latest-windows.ps1) |

Les artefacts GitHub expirent et peuvent nécessiter une connexion. Vérifiez le commit et les sommes disponibles. La version Mac archivée peut être antérieure au HEAD. Ne désactivez pas les protections système. [Actions](https://github.com/trisanghy/open-media-player/actions).

## Compiler depuis les sources

```bash
git clone -b experiment/open-media-player-lab https://github.com/trisanghy/open-media-player.git
cd open-media-player
bash open-media-player/build.sh
```

Mac nécessite Swift/Clang et un SDK macOS compatibles ; Windows nécessite le SDK .NET 8 et un environnement de compilation Windows. [CI](.github/workflows/open-media-player.yml).

## Confidentialité, droits et assistance

La bibliothèque et les réglages restent sur l’appareil. Les recherches en ligne de pochettes, paroles et sous-titres peuvent transmettre les termes et métadonnées à des services externes. Utilisez seulement des contenus autorisés ; ne publiez pas d’URL privées, de jetons, d’identifiants ou de fichiers personnels. Pour signaler un problème, indiquez OS, architecture, version, SHA, étapes et journaux anonymisés. La licence et la redistribution restent à examiner ; aucune publication Stable automatique.

[Issues](https://github.com/trisanghy/open-media-player/issues) · [Development](DEVELOPMENT.md) · [Third party](open-media-player/THIRD_PARTY.md) · [Migration](MIGRATION.md) · [Open Projects](https://trisanghy.github.io/)
