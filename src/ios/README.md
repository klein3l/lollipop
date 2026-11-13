# Lollipop iOS frontend

See the repository README for build instructions, release channels, app identity, and data migration. App Store preparation is documented in docs/ios-app-store.md.

The SwiftUI frontend lives here. Objective-C++ bridges serialize emulator work on one core queue and deliver UI completions on the main queue. Input events use Game Controller, Core Motion, and UIKit; Vulkan presents through Metal. Separate external displays use declared external scenes on iOS 26 and public scene accessories on iOS 27 when compiled with a matching SDK. Control Center manages AirPlay connections.

The action menu is isolated from performance polling so telemetry refreshes do not rebuild its content. Quick Settings contains session controls and explicit save actions. Global and per-game settings live in the in-game More menu. Android core fields are either exposed directly, mapped to native controls, or deliberately fixed by platform policy; tools/ios/audit_parity.py detects unmapped fields.

No native CPU/shader JIT is compiled into the iOS app. Low-level system-service overrides require the corresponding user-supplied system content and take effect after restart. Keys, games, and system software are not bundled.

Run `bash tools/ios/test.sh` on macOS for settings, credentials, and hotkey regressions. `bash tools/ios/test-core.sh` additionally builds a headless interpreter core and tests synthetic CIA import, truncated-package rejection, two consecutive homebrew boots, live settings, and reset. Its fixtures contain synthetic data only. `CMAKE_BUILD_PARALLEL_LEVEL` controls build parallelism.

Appearance preferences are observed by the root view and modal roots, so selecting a theme updates the active settings screen immediately without replacing its navigation state. The thirteen accent choices retain the original preference keys. Toolbar buttons have explicit 48pt targets; their measured rectangles are excluded from the Metal surface's native touch handling. The original Azahar artwork is copied unchanged for in-app branding, and `xcrun swift tools/ios/make_icon.swift .` resizes the upstream ICNS into opaque iOS app icons.
