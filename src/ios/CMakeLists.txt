if (NOT ENABLE_VULKAN OR NOT ENABLE_SDL2)
    message(FATAL_ERROR "Lollipop iOS requires Vulkan with MoltenVK and SDL2")
endif()

set(LOLLIPOP_IOS_CHANNEL "stable" CACHE STRING "stable or nightly")
set_property(CACHE LOLLIPOP_IOS_CHANNEL PROPERTY STRINGS stable nightly)
file(READ "${CMAKE_CURRENT_SOURCE_DIR}/VERSION" lollipop_default_version)
string(STRIP "${lollipop_default_version}" lollipop_default_version)
set(LOLLIPOP_IOS_VERSION "${lollipop_default_version}" CACHE STRING "App marketing version")
set(LOLLIPOP_IOS_BUILD_NUMBER "1" CACHE STRING "App build number")
set(LOLLIPOP_IOS_BASE_BUNDLE_ID "io.github.lollipopflac.lollipop" CACHE STRING "Stable app bundle ID")
set(LOLLIPOP_SOURCE_URL "" CACHE STRING "Public URL of this fork's complete source")
set(LOLLIPOP_SUPPORT_URL "" CACHE STRING "Publisher support and reporting URL")
set(LOLLIPOP_PRIVACY_URL "" CACHE STRING "Publisher privacy policy URL")
option(LOLLIPOP_APP_STORE_VALIDATION "Require publisher metadata for an App Store archive" OFF)
if (NOT LOLLIPOP_IOS_CHANNEL MATCHES "^(stable|nightly)$")
    message(FATAL_ERROR "LOLLIPOP_IOS_CHANNEL must be stable or nightly")
endif()
if (NOT LOLLIPOP_IOS_VERSION MATCHES "^[0-9]+\\.[0-9]+\\.[0-9]+$" OR
    NOT LOLLIPOP_IOS_BUILD_NUMBER MATCHES "^[1-9][0-9]*$")
    message(FATAL_ERROR "Use a three-component version and a positive integer build number")
endif()
if (NOT LOLLIPOP_IOS_BASE_BUNDLE_ID MATCHES "^[A-Za-z0-9-]+(\\.[A-Za-z0-9-]+)+$")
    message(FATAL_ERROR "Invalid Lollipop bundle ID")
endif()
foreach(url_var LOLLIPOP_SOURCE_URL LOLLIPOP_SUPPORT_URL LOLLIPOP_PRIVACY_URL)
    if (${url_var} AND (NOT "${${url_var}}" MATCHES "^https://" OR "${${url_var}}" MATCHES "[<>&\"]"))
        message(FATAL_ERROR "${url_var} must be an HTTPS URL without XML metacharacters")
    endif()
endforeach()
if (LOLLIPOP_APP_STORE_VALIDATION)
    foreach(url_var LOLLIPOP_SOURCE_URL LOLLIPOP_SUPPORT_URL LOLLIPOP_PRIVACY_URL)
        if (NOT ${url_var})
            message(FATAL_ERROR "${url_var} is required for an App Store archive")
        endif()
    endforeach()
endif()
set(lollipop_bundle_id "${LOLLIPOP_IOS_BASE_BUNDLE_ID}")
set(lollipop_display_name "Lollipop")
if (LOLLIPOP_IOS_CHANNEL STREQUAL "nightly")
    string(APPEND lollipop_bundle_id ".nightly")
    set(lollipop_display_name "Lollipop Nightly")
endif()

if (NOT CMAKE_OSX_ARCHITECTURES)
    set(CMAKE_OSX_ARCHITECTURES arm64)
endif()
list(LENGTH CMAKE_OSX_ARCHITECTURES arch_count)
if (NOT arch_count EQUAL 1)
    message(FATAL_ERROR "Build one iOS architecture at a time")
endif()

if (CMAKE_OSX_SYSROOT MATCHES "[Ss]imulator")
    set(ios_sdk iphonesimulator)
    set(swift_platform_suffix -simulator)
else()
    set(ios_sdk iphoneos)
    set(swift_platform_suffix "")
endif()

execute_process(COMMAND xcrun --sdk ${ios_sdk} --find swiftc
    OUTPUT_VARIABLE swiftc OUTPUT_STRIP_TRAILING_WHITESPACE COMMAND_ERROR_IS_FATAL ANY)
execute_process(COMMAND xcrun --sdk ${ios_sdk} --show-sdk-path
    OUTPUT_VARIABLE ios_sdk_path OUTPUT_STRIP_TRAILING_WHITESPACE COMMAND_ERROR_IS_FATAL ANY)
get_filename_component(swift_bin_dir "${swiftc}" DIRECTORY)
get_filename_component(swift_lib_dir "${swift_bin_dir}/../lib/swift/${ios_sdk}" ABSOLUTE)
set(swift_target "${CMAKE_OSX_ARCHITECTURES}-apple-ios${CMAKE_OSX_DEPLOYMENT_TARGET}${swift_platform_suffix}")

file(GLOB_RECURSE swift_sources CONFIGURE_DEPENDS "${CMAKE_CURRENT_SOURCE_DIR}/*.swift")
set(bridge "${CMAKE_CURRENT_SOURCE_DIR}/Core/LollipopBridge.h")
file(GLOB bridge_headers CONFIGURE_DEPENDS "${CMAKE_CURRENT_SOURCE_DIR}/Core/*.h")
set(swift_object "${CMAKE_CURRENT_BINARY_DIR}/$<CONFIG>/LollipopUI.o")
set(LOLLIPOP_IOS_SWIFT_FLAGS "" CACHE STRING "Additional swiftc flags for the iOS frontend")
add_custom_command(OUTPUT "${swift_object}"
    COMMAND "${CMAKE_COMMAND}" -E make_directory "${CMAKE_CURRENT_BINARY_DIR}/$<CONFIG>"
    COMMAND "${swiftc}" ${LOLLIPOP_IOS_SWIFT_FLAGS} -parse-as-library -whole-module-optimization
        "$<IF:$<CONFIG:Debug>,-Onone,-O>" -module-name Lollipop
        -target "${swift_target}" -sdk "${ios_sdk_path}"
        -module-cache-path "${CMAKE_CURRENT_BINARY_DIR}/SwiftModuleCache"
        -import-objc-header "${bridge}" -emit-object -o "${swift_object}" ${swift_sources}
    DEPENDS ${swift_sources} ${bridge_headers}
    VERBATIM)
add_custom_target(lollipop-ios-ui DEPENDS "${swift_object}")
set_source_files_properties("${swift_object}" PROPERTIES EXTERNAL_OBJECT TRUE GENERATED TRUE)
set(brand "${CMAKE_CURRENT_SOURCE_DIR}/Resources/azahar.png")
set(license "${PROJECT_SOURCE_DIR}/LICENSE.txt")
set(privacy "${CMAKE_CURRENT_SOURCE_DIR}/Resources/PrivacyInfo.xcprivacy")
set(privacy_policy "${CMAKE_CURRENT_SOURCE_DIR}/Resources/Privacy.txt")
find_package(Python3 REQUIRED COMPONENTS Interpreter)
set(notices "${CMAKE_CURRENT_BINARY_DIR}/ThirdPartyNotices.txt")
set(moltenvk_license "${CMAKE_BINARY_DIR}/externals/MoltenVK/LICENSE")
if (EXISTS "${moltenvk_license}")
    set(extra_licenses "${moltenvk_license}")
endif()
set_property(DIRECTORY APPEND PROPERTY CMAKE_CONFIGURE_DEPENDS
    "${PROJECT_SOURCE_DIR}/tools/ios/collect_licenses.py" "${license}" ${extra_licenses})
execute_process(COMMAND "${Python3_EXECUTABLE}" "${PROJECT_SOURCE_DIR}/tools/ios/collect_licenses.py"
    "${PROJECT_SOURCE_DIR}" "${notices}" ${extra_licenses} COMMAND_ERROR_IS_FATAL ANY)
set_source_files_properties("${brand}" "${license}" "${privacy}" "${privacy_policy}" "${notices}"
    PROPERTIES MACOSX_PACKAGE_LOCATION Resources)
file(GLOB_RECURSE localized_resources CONFIGURE_DEPENDS
    "${CMAKE_CURRENT_SOURCE_DIR}/Resources/Localization/*.strings"
    "${CMAKE_CURRENT_SOURCE_DIR}/Resources/Localization/*.stringsdict")
foreach(resource IN LISTS localized_resources)
    get_filename_component(locale_dir "${resource}" DIRECTORY)
    get_filename_component(locale "${locale_dir}" NAME)
    set_source_files_properties("${resource}" PROPERTIES
        MACOSX_PACKAGE_LOCATION "Resources/${locale}")
endforeach()
set(asset_output "${CMAKE_CURRENT_BINARY_DIR}/CompiledAssets")
set(asset_catalog "${CMAKE_CURRENT_SOURCE_DIR}/Resources/Assets.xcassets")
file(GLOB_RECURSE asset_sources CONFIGURE_DEPENDS "${asset_catalog}/*")
add_custom_command(OUTPUT "${asset_output}/Assets.car"
    COMMAND "${CMAKE_COMMAND}" -E make_directory "${asset_output}"
    COMMAND xcrun actool --compile "${asset_output}" --platform ${ios_sdk}
        --minimum-deployment-target "${CMAKE_OSX_DEPLOYMENT_TARGET}"
        --target-device iphone --target-device ipad --app-icon AppIcon
        --output-partial-info-plist "${asset_output}/AppIconInfo.plist" "${asset_catalog}"
    DEPENDS ${asset_sources} VERBATIM)
add_custom_target(lollipop-ios-assets DEPENDS "${asset_output}/Assets.car")

add_executable(lollipop-ios MACOSX_BUNDLE
    Core/LollipopBridge.h Core/LollipopBridge.mm Core/SettingsBridge.h Core/SettingsBridge.mm
    Core/SettingsCatalog.inc Core/Applets.mm Core/Camera.mm Core/NetplayBridge.mm
    Core/LobbyRooms.h Core/LobbyRooms.mm
    Core/ExternalDisplay.mm
    "${swift_object}" "${brand}" "${license}" "${privacy}" "${privacy_policy}" "${notices}"
    ${localized_resources})
add_dependencies(lollipop-ios lollipop-ios-assets)
set_target_properties(lollipop-ios PROPERTIES
    OUTPUT_NAME Lollipop
    MACOSX_BUNDLE_INFO_PLIST "${CMAKE_CURRENT_SOURCE_DIR}/Resources/Info.plist.in"
    MACOSX_BUNDLE_GUI_IDENTIFIER "${lollipop_bundle_id}"
    MACOSX_BUNDLE_BUNDLE_NAME "${lollipop_display_name}"
    MACOSX_BUNDLE_BUNDLE_VERSION "${LOLLIPOP_IOS_BUILD_NUMBER}"
    MACOSX_BUNDLE_SHORT_VERSION_STRING "${LOLLIPOP_IOS_VERSION}"
    BUILD_WITH_INSTALL_RPATH TRUE
    INSTALL_RPATH "@executable_path/Frameworks;/usr/lib/swift"
    XCODE_ATTRIBUTE_TARGETED_DEVICE_FAMILY "1,2")
set_target_properties(lollipop-ios PROPERTIES
    XCODE_GENERATE_SCHEME TRUE
    XCODE_ATTRIBUTE_SKIP_INSTALL NO
    XCODE_ATTRIBUTE_INSTALL_PATH "$(LOCAL_APPS_DIR)"
    XCODE_ATTRIBUTE_PRODUCT_BUNDLE_IDENTIFIER "${lollipop_bundle_id}")
target_compile_options(lollipop-ios PRIVATE -fobjc-arc)
target_link_directories(lollipop-ios PRIVATE "${swift_lib_dir}")
target_link_options(lollipop-ios PRIVATE "LINKER:-dead_strip")
target_link_libraries(lollipop-ios PRIVATE citra_core video_core network fmt Boost::boost SDL2::SDL2
    ${PLATFORM_LIBRARIES}
    "-framework UIKit" "-framework SwiftUI" "-framework AVFoundation"
    "-framework GameController" "-framework CoreMotion" "-framework CoreImage"
    "-framework CoreMedia" "-framework CoreVideo" "-framework VideoToolbox"
    "-framework Metal" "-framework QuartzCore" "-framework CoreGraphics" "-framework Security")
add_custom_command(TARGET lollipop-ios POST_BUILD
    COMMAND "${CMAKE_COMMAND}" -E rm -f "$<TARGET_BUNDLE_DIR:lollipop-ios>/lollipop.png"
    COMMAND "${CMAKE_COMMAND}" -E copy_directory "${asset_output}" "$<TARGET_BUNDLE_DIR:lollipop-ios>"
    VERBATIM)
if (ENABLE_WEB_SERVICE)
    target_compile_definitions(lollipop-ios PRIVATE ENABLE_WEB_SERVICE)
    target_link_libraries(lollipop-ios PRIVATE web_service)
endif()
