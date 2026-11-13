#!/usr/bin/env bash
# Run synthetic import/boot regressions with a headless macOS core.
set -euo pipefail
repo="$(cd "$(dirname "$0")/../.." && pwd)"
cd "$repo"
build="${LOLLIPOP_CORE_TEST_BUILD:-build-ios-core-tests}"
cmake -S . -B "$build" -G Ninja -DCMAKE_BUILD_TYPE=Release \
  -DCMAKE_PROJECT_citra_INCLUDE="$repo/tools/ios/tests/core-check.cmake" \
  -DENABLE_QT=OFF -DENABLE_QT_TRANSLATION=OFF -DENABLE_SDL2="${LOLLIPOP_CORE_TEST_SDL2:-OFF}" \
  -DENABLE_CUBEB=OFF -DENABLE_OPENAL=OFF -DENABLE_LIBUSB=OFF \
  -DENABLE_VULKAN=OFF -DENABLE_OPENGL=OFF -DENABLE_SOFTWARE_RENDERER=ON \
  -DENABLE_DYNARMIC=OFF -DENABLE_SCRIPTING=OFF -DENABLE_GDBSTUB=OFF \
  -DENABLE_BUILTIN_KEYBLOB=OFF \
  -DENABLE_WEB_SERVICE=OFF -DENABLE_ROOM_STANDALONE=OFF -DENABLE_TESTS=OFF \
  -DENABLE_LTO=OFF -DCITRA_USE_PRECOMPILED_HEADERS=OFF -DCITRA_WARNINGS_AS_ERRORS=OFF
cmake --build "$build" --target lollipop-core-import lollipop-core-smoke
temp="$(mktemp -d)"
trap 'rm -rf "$temp"' EXIT
cp -R tools/ios/tests/fixtures "$temp/fixtures"
"$build/bin/Release/lollipop-core-import" "$temp/fixtures"
"$build/bin/Release/lollipop-core-smoke" "$temp/fixtures/boot.3dsx" "$temp/userdata"
