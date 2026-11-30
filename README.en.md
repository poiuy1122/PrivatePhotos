# PrivatePhotos

**English** | [简体中文](README.md)

A local Android gallery app: no cloud service, and the only network requirement is when you actively download AI models.

## Screenshots

| Timeline | Albums & on-device AI |
| :---: | :---: |
| <img src="docs/screenshots/timeline.jpg" width="320" alt="Timeline"> | <img src="docs/screenshots/albums.jpg" width="320" alt="Albums and on-device AI"> |

## Positioning

A privacy-focused gallery with a UI-first design. "Private" here only means the media is not readable by the system gallery — it is kept separate from it. There are no advanced editing features (the system gallery can fully replace them); only cropping is included.

## Features

- **On-device AI** — device-side Gemma embeddings powered by `flutter_edge_ai` + LiteRT-LM, enabling natural-language search, similar-photo detection, and smart organization into albums. All inference runs locally. Choose AI features carefully based on your device's performance.
- **Appearance** — Material 3 + liquid glass; multiple atmosphere themes can be layered (snow, moonlight, meteor, thunderstorm).

## Notes

- AI was used during the development of this project.
- This is an open-source project. The app is provided "as is"; the author assumes no liability for any loss or damage caused during use.

## Download

Currently Android only. Download and install the appropriate package from Releases.

## Other

- Issues are welcome.
- This project is developed in spare time. If you are interested, you may fork the repository to build your own project, provided you comply with the MIT license.

## Tech Stack

| Module | Implementation |
| --- | --- |
| Framework | Flutter stable (Dart SDK ≥ 3.13.4), Material 3, provider |
| Native bridge | Kotlin `MediaStoreHelper` + `MethodChannel("gallery/native")` |
| AI | `flutter_edge_ai` / `flutter_edge_ai_litertlm` |
| Media | `video_player`, `image` (re-encoding in an isolate), Media3 Transformer (video trimming) |
| Theme | GLSL fragment shaders (Impeller), shared Ticker |
| Storage | `index.json` + `shared_preferences` |

## Requirements

- Flutter stable (Dart SDK ≥ 3.13.4; development environment Flutter 3.50.0)
- Android SDK: minSdk 30 (Android 11+), JDK 17
- The bundled LiteRT-LM native library is **android_arm64**

## Quick Start

```bash
# 1. Download Dart dependencies.
flutter pub get

# 2. Install the bundled LiteRT-LM Android native library into the plugin cache
#    (avoids accessing GitHub during the build on restricted networks).
#    Skip this step if you don't use it.
dart run tool/setup_litertlm_android.dart

# 3. Run or build
flutter run                  # or flutter build apk --release
```

Steps 1 and 2 write to different caches and cannot replace each other.

## Directory Structure

```
lib/
  main.dart / app.dart   Entry point and Provider tree
  pages/                 Pages: timeline, albums, viewer, editor, AI, settings, stats…
  services/              Album repository, system gallery bridge, AI embeddings and indexing
  theme/                 Color palettes, liquid glass, atmosphere layers (snow / moonlight / meteor / thunderstorm)
  widgets/               Grids, app bars, bulk actions, AI components
  l10n/                  Chinese / English strings
  utils/                 Layout, sorting, gestures, image editing utilities
android/                 Kotlin native side (MediaStore)
shaders/                 GLSL fragment shaders
third_party/litertlm/    LiteRT-LM native library archive and notes
tool/                    Build helper scripts
test/                    Unit / widget / integration tests
```

## License

[MIT](LICENSE)

Licenses for third-party dependencies and assets are listed on the in-app credits page.
