# Open Media Player

**Stable:** [GitHub Releases](https://github.com/trisanghy/open-media-player/releases/latest) · 0.10.2.259.

**Musique, vidéos, photos et IPTV dans une seule application.**

macOS Apple Silicon · Windows x64 · libVLC

[🇻🇳 Tiếng Việt](README.md) · [🇬🇧 English](README.en.md) · [🇨🇳 简体中文](README.zh-CN.md) · [🇯🇵 日本語](README.ja.md) · [🇰🇷 한국어](README.ko.md) · [🇷🇺 Русский](README.ru.md) · [🇪🇸 Español](README.es.md) · [🇫🇷 Français](README.fr.md)

[![0.10.2](https://img.shields.io/badge/version-0.10.2-777)](https://github.com/trisanghy/open-media-player/releases) [![CI](https://github.com/trisanghy/open-media-player/actions/workflows/open-media-player.yml/badge.svg?branch=experiment%2Fopen-media-player-lab)](https://github.com/trisanghy/open-media-player/actions) [![Release](https://img.shields.io/github/v/release/trisanghy/open-media-player)](https://github.com/trisanghy/open-media-player/releases/latest)

Lecteur natif basé sur libVLC avec médiathèque unifiée, paroles synchronisées, visualiseurs, gestes, recommandations locales et sortie TV. La version 0.10.0 a réussi les tests CI sur macOS ARM64 et Windows x64 ; la vérification des droits de redistribution reste nécessaire avant la publication Stable. Les fonctions décrites concernent principalement macOS.

[Releases](https://github.com/trisanghy/open-media-player/releases) · [CI](https://github.com/trisanghy/open-media-player/actions) · [Changelog](CHANGELOG.md) · [Platform parity](open-media-player/PARITY.md) · [Issues](https://github.com/trisanghy/open-media-player/issues)

<!-- VERIFIED_SCREENSHOTS_BEGIN -->
**Captures réelles — 0.10.2.259** · Source: `79baa87c` · [Tests](https://github.com/trisanghy/open-media-player/actions/runs/49225492092)

| Médiathèque Mac | Vidéo Mac |
|---|---|
| <img src="open-media-player/previews/79baa87c2fe99c8325165cd6bec6b117e4af8f6a/gallery/home-real.png" width="480" alt="Médiathèque Mac"> | <img src="open-media-player/previews/79baa87c2fe99c8325165cd6bec6b117e4af8f6a/gallery/playback-real.png" width="480" alt="Vidéo Mac"> |
| **Musique Mac** | **Photos Mac** |
| <img src="open-media-player/previews/79baa87c2fe99c8325165cd6bec6b117e4af8f6a/gallery/music-real.png" width="480" alt="Musique Mac"> | <img src="open-media-player/previews/79baa87c2fe99c8325165cd6bec6b117e4af8f6a/gallery/external-open-real.png" width="480" alt="Photos Mac"> |
| **Paramètres Mac** | **Petite fenêtre Mac** |
| <img src="open-media-player/previews/79baa87c2fe99c8325165cd6bec6b117e4af8f6a/gallery/settings-real.png" width="480" alt="Paramètres Mac"> | <img src="open-media-player/previews/79baa87c2fe99c8325165cd6bec6b117e4af8f6a/gallery/home-small-real.png" width="480" alt="Petite fenêtre Mac"> |
| **Médiathèque Windows** | **Musique Windows** |
| <img src="open-media-player/previews/79baa87c2fe99c8325165cd6bec6b117e4af8f6a/gallery/home-win.png" width="480" alt="Médiathèque Windows"> | <img src="open-media-player/previews/79baa87c2fe99c8325165cd6bec6b117e4af8f6a/gallery/music-win.png" width="480" alt="Musique Windows"> |
| **Musique plein écran Windows** | **Photos Windows** |
| <img src="open-media-player/previews/79baa87c2fe99c8325165cd6bec6b117e4af8f6a/gallery/music-fullscreen-win.png" width="480" alt="Musique plein écran Windows"> | <img src="open-media-player/previews/79baa87c2fe99c8325165cd6bec6b117e4af8f6a/gallery/photo-win.png" width="480" alt="Photos Windows"> |
<!-- VERIFIED_SCREENSHOTS_END -->

## Fonctionnalités

### 1. Vidéo

Lecture locale et réseau compatible, plein écran avec barre masquée automatiquement, vitesse, reprise, ajustement/remplissage/étirement/taille réelle. Zoom centré sur le pointeur, rotation, déplacement, navigation au bord en zoom (Mac), PiP et PiP automatique. Recherche/import de sous-titres, style, décalage et prompt IA SRT.

### 2. Musique

Formats sans perte et courants, lecture séquentielle/aléatoire/répétée, pochettes et tags, disque et arrière-plan flou, spectres en barres/ondes/circulaires. Préchargement des titres voisins et changement rapide, paroles synchronisées, défilement, accès par ligne, police et espacement indépendants. LRCLIB recherche et contribution confirmée, import TXT/LRC/SRT, export TXT/LRC, prompts IA et export d'analyse FFT locale (pas de reconnaissance vocale).

### 3. Photos

JPEG/PNG/HEIC, fichiers voisins Finder, bande de miniatures, navigation rapide, zoom/rotation/déplacement et changement au bord en zoom. Diaporama, aléatoire/boucle, durée et transitions, deux portraits côte à côte, coins et fond, musique de fond indépendante, métadonnées Mac.

### 4. IPTV / HLS

M3U/M3U8, HTTP(S), HLS avec confirmation des droits. Sources, groupes, chaînes, recherche, tri, favoris, actualisation et activation individuelle. Nom de chaîne réel, Cast/PiP compatibles et récupération de flux. Aucune chaîne, abonnement ou contournement DRM fourni.

### 5. Médiathèque

Analyse des dossiers, glisser-déposer, index et cache locaux, grille/liste, filtres, recherche, collections mixtes, historique, reprise et position de défilement. Recommandations par modèle bayésien local et effacement de l'historique.

### 6. TV et système

Bouton TV automatique pour écran externe, AirPlay macOS, lecteur indépendant sur écran étendu, paroles/spectre et zoom/rotation/déplacement synchronisés. Récepteur LAN distinct. Minuteur de veille, maintien de l'écran, thèmes, raccourcis, taille des commandes, diagnostic et mises à jour.

Interface : catalogues anglais et vietnamien complets ; français, chinois, japonais, coréen, russe et espagnol en Beta avec repli anglais pour les textes non traduits.

## Installation et mise à jour

**[Latest Stable / 0.10.2.259](https://github.com/trisanghy/open-media-player/releases/latest)**

**macOS Apple Silicon · Terminal**

```bash
/bin/bash -c 'set -e; p=$(mktemp); trap "rm -f \"$p\"" EXIT; curl -fsSL --retry 3 "https://raw.githubusercontent.com/trisanghy/open-media-player/experiment/open-media-player-lab/installers/install-latest-stable-mac.sh?ts=$(date +%s)" -o "$p"; /bin/bash "$p"'
```

**Windows x64 · CMD / PowerShell**

```bat
powershell.exe -NoProfile -ExecutionPolicy Bypass -Command "& ([scriptblock]::Create((Invoke-WebRequest -UseBasicParsing 'https://raw.githubusercontent.com/trisanghy/open-media-player/experiment/open-media-player-lab/installers/install-latest-stable-windows.ps1').Content))"
```

Téléchargement, vérification SHA-256, installation et lancement automatiques, sans compilation.

[GitHub Releases](https://github.com/trisanghy/open-media-player/releases/latest) · [Lab / source build](open-media-player/LOCAL-BUILD.md)

[Detailed feature guide (English)](README.en.md) · [Tiếng Việt](README.md) · [Local build](open-media-player/LOCAL-BUILD.md) · [Development](DEVELOPMENT.md)

Code du projet : [GPL-3.0-or-later](LICENSE). [Mentions des tiers](open-media-player/THIRD_PARTY.md).
