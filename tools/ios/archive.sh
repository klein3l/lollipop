#!/usr/bin/env bash
# Produce a signed archive using the publisher's configured Xcode identities.
set -euo pipefail
repo="$(cd "$(dirname "$0")/../.." && pwd)"
cd "$repo"
: "${DEVELOPMENT_TEAM:?Set your Apple Developer Team ID}"
: "${LOLLIPOP_SOURCE_URL:?Set the public URL of the complete corresponding source}"
: "${LOLLIPOP_SUPPORT_URL:?Set a public support and reporting URL}"
: "${LOLLIPOP_PRIVACY_URL:?Set a public privacy policy URL}"
: "${LOLLIPOP_BUILD_NUMBER:?Set a unique numeric App Store build number}"
cmake -S . -B build-ios-store -G Xcode \
  -DCMAKE_SYSTEM_NAME=iOS -DCMAKE_OSX_SYSROOT=iphoneos -DCMAKE_OSX_ARCHITECTURES=arm64 \
  -DENABLE_LTO=OFF -DCITRA_USE_PRECOMPILED_HEADERS=OFF -DCITRA_WARNINGS_AS_ERRORS=OFF \
  -DLOLLIPOP_APP_STORE_VALIDATION=ON -DLOLLIPOP_IOS_CHANNEL=stable \
  -DLOLLIPOP_IOS_VERSION="${LOLLIPOP_VERSION:-$(cat src/ios/VERSION)}" \
  -DLOLLIPOP_IOS_BUILD_NUMBER="$LOLLIPOP_BUILD_NUMBER" \
  -DLOLLIPOP_IOS_BASE_BUNDLE_ID="${LOLLIPOP_BUNDLE_ID:-io.github.lollipopflac.lollipop}" \
  -DLOLLIPOP_SOURCE_URL="$LOLLIPOP_SOURCE_URL" -DLOLLIPOP_SUPPORT_URL="$LOLLIPOP_SUPPORT_URL" \
  -DLOLLIPOP_PRIVACY_URL="$LOLLIPOP_PRIVACY_URL" \
  -DCMAKE_XCODE_ATTRIBUTE_DEVELOPMENT_TEAM="$DEVELOPMENT_TEAM"
xcodebuild -project build-ios-store/citra.xcodeproj -scheme lollipop-ios \
  -configuration Release -destination 'generic/platform=iOS' \
  -archivePath "$repo/artifacts/Lollipop.xcarchive" archive
echo "Open artifacts/Lollipop.xcarchive in Xcode Organizer to validate and export for App Store Connect."
