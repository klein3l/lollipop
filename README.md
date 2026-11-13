# Lollipop for iPhone and iPad

Lollipop is a native SwiftUI Nintendo 3DS emulator frontend built on the Azahar/Citra engine. It uses Vulkan through Metal and the fast ARM interpreter. CPU JIT, shader JIT, GDB, and the scripting RPC server are excluded from the iOS application.

This repository retains the upstream engine and its copyright and license notices. Lollipop is not affiliated with Nintendo. No games, system software, decryption keys, or console data are bundled.

## Build

Use macOS, Xcode 26 or newer, CMake 3.25 or newer, Ninja, Python 3, and initialized Git submodules:

```sh
git submodule update --init --recursive
cmake -S . -B build-ios -G Ninja \
  -DCMAKE_SYSTEM_NAME=iOS -DCMAKE_OSX_SYSROOT=iphoneos \
  -DCMAKE_OSX_ARCHITECTURES=arm64 -DCMAKE_BUILD_TYPE=Release \
  -DENABLE_LTO=OFF -DCITRA_USE_PRECOMPILED_HEADERS=OFF \
  -DCITRA_WARNINGS_AS_ERRORS=OFF
cmake --build build-ios --target lollipop-ios
python3 tools/ios/package.py build-ios/bin/Release/Lollipop.app \
  --sdk iphoneos --channel stable --version 0.2.1 --output artifacts
```

For Simulator, select `iphonesimulator` in a separate build directory. The minimum deployment target is iOS/iPadOS 26.

The stable bundle ID defaults to `io.github.lollipopflac.lollipop`. Set `LOLLIPOP_IOS_CHANNEL=nightly` for the separate `io.github.lollipopflac.lollipop.nightly` app, labeled **Lollipop Nightly**. Both identities are configurable with `LOLLIPOP_IOS_BASE_BUNDLE_ID`. Marketing version defaults come from [src/ios/VERSION](src/ios/VERSION).

## Features

- Thirteen color themes with immediate light/dark and accent switching; original Azahar logo artwork.
- Game imports, linked Files folders, installed titles, CIA updates/DLC, compression, favorites, search, and play-time tracking.
- Live in-game controls plus separate global and per-game settings; CPU/system changes use Restart Game.
- Portrait, landscape, custom, and separate external-display layouts; AirPlay uses iOS Control Center.
- Game Controller mappings and configurable modifier hotkeys; touch, motion, haptics, individual control sizes, visibility, placement, and face-button sliding.
- Save-state slots, quick save/load, screenshots, cheats, amiibo, system keyboard/Mii applets, console profile, Artic Base, and system-file import.
- Multiplayer lobby, direct/private rooms, chat filtering/blocking, a shareable room report, host moderation, and bans.

Full Android/iOS setting coverage is checked with `python3 tools/ios/audit_parity.py`. Platform-specific driver/APK/USB tools and JIT have deliberate iOS policies; this is feature mapping, not a claim that every Android device integration exists on iOS.

## CI and releases

Only iOS workflows remain:

- **Lollipop iOS Build** builds device and Simulator variants on pushes and pull requests, and runs Swift style/settings checks.
- **Lollipop iOS Nightly** checks daily at 03:00 UTC. It builds and releases only when the exact commit has no successful nightly run. Unchanged commits skip both macOS builds and release publication; failed or cancelled runs can retry. Manual nightly dispatch uses the same check. Releases use unique `lollipop-ios-nightly-YYYYMMDD-RUN-ATTEMPT` tags and the separate nightly app ID/label.
- **Release Lollipop iOS Stable** is manually dispatched with a version such as `0.2.0`. It rejects tag reuse and publishes `lollipop-ios-v0.2.0` only after builds succeed.

GitHub release IPAs are unsigned. Releases attach checksums and source archives, including pinned MoltenVK sources. Scheduled workflows must be enabled on the fork's default branch; the local changes do not push commits or activate remote Actions.

Configure repository variables `LOLLIPOP_BUNDLE_ID` (optional override), `LOLLIPOP_SUPPORT_URL`, and `LOLLIPOP_PRIVACY_URL`. The source URL is set to the repository running the workflow.

## App Store preparation

[docs/ios-app-store.md](docs/ios-app-store.md) lists the automated checks and the publisher steps that cannot be completed by a source edit. A signed archive helper is provided:

```sh
export DEVELOPMENT_TEAM=YOUR_TEAM_ID
export LOLLIPOP_BUILD_NUMBER=1
export LOLLIPOP_SOURCE_URL=https://github.com/YOUR_ACCOUNT/YOUR_REPOSITORY
export LOLLIPOP_SUPPORT_URL=https://YOUR_SITE/support
export LOLLIPOP_PRIVACY_URL=https://YOUR_SITE/privacy
bash tools/ios/archive.sh
```

The helper requires real publisher metadata and an existing Xcode signing setup. It does not upload or submit the app.

Existing older app installations use a different bundle ID. Export saves and emulator data through Files and import them into Lollipop; a differently signed app cannot read another app's container.

## License

GPL-3.0-or-later. See [LICENSE.txt](LICENSE.txt), bundled third-party notices, and [the upstream Azahar project](https://github.com/azahar-emu/azahar). Submitting changes upstream must follow its AI policy; no upstream submission is made by this work.
