# Hammel (حمّل) — iOS downloader, built with GitHub Actions (unsigned IPA)

## Build
1. Push this folder to a GitHub repository (public is fine).
2. **Actions → "Build IPA (unsigned)" → Run workflow** (or push a tag like `v3.1` to also get a GitHub Release).
3. Download `Hammel.ipa` from the run's **Artifacts** (or from Releases) and install it with TrollStore or a signing tool.

Runner: `macos-26` (Xcode 26).

## What is where
| Path | What |
|---|---|
| `Sources/` | all Swift code |
| `Resources/extractors.js` | built-in extractor (YouTube, TikTok, Pinterest), runs on the device |
| `Resources/Info.plist` | app settings (Files folder, photo permissions, ...) |
| `Icon/hamel.icon` | your Icon Composer icon (Liquid Glass) |
| `Resources/Assets.xcassets/AppIcon.appiconset` | PNG version of the icon, used automatically if the Icon Composer build fails |
| `Banners/` | **empty — put your banners here** (see `BANNERS.md`) |
| `scripts/` | banner encryption, icon injection, build script |
| `project.yml` | XcodeGen project definition (the `.xcodeproj` is generated in CI) |

## Features
* **YouTube, TikTok and Pinterest** through the on-device extractor (quality list per video; YouTube also has audio only). Separate video/audio streams are merged automatically. Snapchat, Instagram and Twitter use the remote API.
* **Background downloads** (background URLSession, chunked). Force-quitting the app stops them (iOS rule); reopening resumes what is missing.
* **Downloads tab** (follows the app language): "Downloading" and "Completed".
* Files are saved to **Files → On My iPhone → Hammel → Downloads** (`example.mp4`, `example.m4a`), and optionally copied to Photos (Settings toggle).
* **Settings → Extractor Engine → Import extractor file**: pick your own `extractors.js` from Files. It is validated before use; "Restore default" returns to the built-in one.
* App language: Arabic device = Arabic, anything else = English; manual choice in Settings wins.
* Offline encrypted banners, iPad-aware layout.
* Removed: Favorites tab, app-icon switcher, settings gear icon.

## Optional secret
`BANNER_KEY` (Settings → Secrets → Actions): any long random string used to encrypt the banners. If missing, a random key is used per build.

## Not compiled yet
This code was written without a Swift compiler available. Expect to fix a few compile errors on the first run: send me `build.log` and I will correct them.
