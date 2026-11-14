#!/usr/bin/env bash
set -euo pipefail
repo="$(cd "$(dirname "$0")/../.." && pwd)"
temp="$(mktemp -d)"
trap 'rm -rf "$temp"' EXIT
compiler_flags=()
if [[ "${LOLLIPOP_SWIFT_DISABLE_PLUGIN_SANDBOX:-0}" == 1 ]]; then
  compiler_flags=(-Xfrontend -disable-sandbox)
fi
for table in "$repo"/src/ios/Resources/Localization/*.lproj/*.strings; do
  plutil -lint -s "$table"
done
xcrun swiftc -module-cache-path "$temp/modules" \
  "$repo/src/ios/Localization.swift" "$repo/tools/ios/tests/LocalizationTests.swift" \
  -o "$temp/localization-tests"
"$temp/localization-tests" "$repo/src/ios/Resources/Localization"
xcrun swiftc "${compiler_flags[@]}" -module-cache-path "$temp/modules" \
  "$repo/src/ios/Localization.swift" \
  "$repo/src/ios/Settings/SettingsStore.swift" \
  "$repo/src/ios/Settings/KeychainCredentials.swift" \
  "$repo/src/ios/Settings/AppAppearance.swift" \
  "$repo/src/ios/Emulation/ControllerHotkeys.swift" \
  "$repo/tools/ios/tests/SettingsTests.swift" -o "$temp/settings-tests"
"$temp/settings-tests"
xcrun clang++ -std=c++20 -fobjc-arc -framework Foundation \
  -fmodules-cache-path="$temp/modules" -I "$repo/src/ios/Core" \
  "$repo/src/ios/Core/LobbyRooms.mm" "$repo/tools/ios/tests/LobbyTests.mm" \
  -o "$temp/lobby-tests"
"$temp/lobby-tests"
