#!/usr/bin/env bash
set -euo pipefail

repo="$(cd "$(dirname "$0")/.." && pwd)"
cd "$repo"
sdk="${IOS_SDK:-iphoneos}"
channel="${LOLLIPOP_CHANNEL:-stable}"
version="${LOLLIPOP_VERSION:-$(cat src/ios/VERSION)}"
build_number="${LOLLIPOP_BUILD_NUMBER:-1}"
case "$sdk" in iphoneos|iphonesimulator) ;; *) echo "Unsupported iOS SDK" >&2; exit 1 ;; esac
case "$channel" in stable|nightly) ;; *) echo "Unsupported release channel" >&2; exit 1 ;; esac
build="build-ios-$sdk-$channel"
cmake -S . -B "$build" -G Ninja \
  -DCMAKE_BUILD_TYPE=Release -DCMAKE_SYSTEM_NAME=iOS \
  -DCMAKE_OSX_SYSROOT="$sdk" -DCMAKE_OSX_ARCHITECTURES=arm64 \
  -DENABLE_LTO=OFF -DCITRA_USE_PRECOMPILED_HEADERS=OFF \
  -DCITRA_WARNINGS_AS_ERRORS=OFF -DENABLE_QT_TRANSLATION=OFF \
  -DLOLLIPOP_IOS_CHANNEL="$channel" -DLOLLIPOP_IOS_VERSION="$version" \
  -DLOLLIPOP_IOS_BUILD_NUMBER="$build_number" \
  -DLOLLIPOP_IOS_BASE_BUNDLE_ID="${LOLLIPOP_BUNDLE_ID:-io.github.lollipopflac.lollipop}" \
  -DLOLLIPOP_SOURCE_URL="${LOLLIPOP_SOURCE_URL:-}" \
  -DLOLLIPOP_SUPPORT_URL="${LOLLIPOP_SUPPORT_URL:-}" \
  -DLOLLIPOP_PRIVACY_URL="${LOLLIPOP_PRIVACY_URL:-}"
cmake --build "$build" --target lollipop-ios-ui
cmake --build "$build" --target lollipop-ios
python3 tools/ios/package.py "$build/bin/Release/Lollipop.app" \
  --sdk "$sdk" --channel "$channel" --version "$version" --output artifacts
if [[ "$sdk" == iphoneos ]]; then
  dependency_source="$build/corresponding-source"
  mkdir -p "$dependency_source"
  git clone --depth 1 --branch v1.4.1 --recurse-submodules --shallow-submodules \
    https://github.com/KhronosGroup/MoltenVK.git "$dependency_source/MoltenVK"
  tar --exclude='.git' -cJf "artifacts/Lollipop-$channel-$version-MoltenVK-Source.tar.xz" \
    -C "$dependency_source" MoltenVK
  tar --exclude='.git' --exclude='.DS_Store' --exclude='build-ios-*' --exclude='artifacts' \
    --exclude='.cache' -cJf "artifacts/Lollipop-$channel-$version-Source.tar.xz" .
fi
for artifact in artifacts/*; do
  [[ -f "$artifact" && "$artifact" != *.sha256 ]] || continue
  name="${artifact##*/}"
  (cd artifacts && shasum -a 256 -- "$name") > "$artifact.sha256"
done
