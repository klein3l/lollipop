// Copyright 2026 Lollipop contributors
// Licensed under GPLv3 or any later version.
// Refer to LICENSE.txt.

#import "Localization.h"
#import "SettingsBridge.h"

#include <algorithm>
#include <cmath>
#include <limits>
#include <type_traits>
#include "common/logging/backend.h"
#include "common/logging/filter.h"
#include "common/settings.h"
#include "core/hle/service/service.h"

namespace {
template <typename T>
id Box(const T& value) {
    if constexpr (std::is_same_v<T, std::string>) {
        return [NSString stringWithUTF8String:value.c_str()];
    } else if constexpr (std::is_enum_v<T>) {
        return @(static_cast<std::underlying_type_t<T>>(value));
    } else {
        return @(value);
    }
}

template <typename S>
void Read(S& setting, id value, bool reset) {
    using T = std::remove_cvref_t<decltype(setting.GetDefault())>;
    if (reset) {
        setting.SetValue(setting.GetDefault());
    }
    if constexpr (std::is_same_v<T, std::string>) {
        if ([value isKindOfClass:NSString.class]) {
            setting.SetValue([(NSString*)value UTF8String]);
        }
    } else if ([value isKindOfClass:NSNumber.class]) {
        NSNumber* number = value;
        if constexpr (std::is_floating_point_v<T>) {
            setting.SetValue(static_cast<T>(number.doubleValue));
        } else if constexpr (std::is_integral_v<T> && std::is_unsigned_v<T>) {
            const auto sanitized = number.doubleValue < 0 ? 0 : number.unsignedLongLongValue;
            setting.SetValue(static_cast<T>(
                std::min<unsigned long long>(sanitized, std::numeric_limits<T>::max())));
        } else {
            setting.SetValue(static_cast<T>(number.longLongValue));
        }
    }
}

void ClampBackground() {
    auto& settings = Settings::values;
    for (auto* channel : {&settings.bg_red, &settings.bg_green, &settings.bg_blue}) {
        const float value = channel->GetValue();
        channel->SetValue(std::isfinite(value) ? std::clamp(value, 0.0f, 1.0f) : 0.0f);
    }
}

NSDictionary* Choices(std::initializer_list<const char*> labels, NSInteger first = 0) {
    NSMutableDictionary* items = [NSMutableDictionary dictionary];
    for (const char* label : labels) {
        items[@(first++)] = [NSString stringWithUTF8String:label];
    }
    return items;
}

NSDictionary* SettingChoices(NSString* key) {
    if ([key isEqualToString:@"antialiasing"])
        return Choices({"Off", "MSAA 2×", "MSAA 4×", "MSAA 8×", "MSAA 16×"});
    if ([key isEqualToString:@"battery_state_source"])
        return Choices({"Device Battery", "Fixed"});
    if ([key isEqualToString:@"battery_level"])
        return Choices({"Critical", "Low", "Half Full", "Mostly Full", "Full"});
    if ([key isEqualToString:@"resolution_factor"]) {
        NSMutableDictionary* choices = [@{@0 : @"Automatic", @1 : @"1× (Native)"} mutableCopy];
        for (int scale = 2; scale <= 18; ++scale) {
            choices[@(scale)] = [NSString stringWithFormat:@"%d×", scale];
        }
        return choices;
    }
    if ([key isEqualToString:@"layout_option"]) {
        return @{
            @0 : @"Stacked",
            @1 : @"Single Screen",
            @2 : @"Large Screen",
            @3 : @"Side by Side",
            @5 : @"Hybrid",
            @6 : @"Custom"
        };
    }
    if ([key isEqualToString:@"portrait_layout_option"])
        return Choices({"Top Screen Full Width", "Custom", "Stacked"});
    if ([key isEqualToString:@"secondary_display_layout"])
        return Choices({"Mirror Device", "Top Screen", "Bottom Screen", "Side by Side",
                        "Opposite Screen", "Stacked", "Hybrid", "Large Screen"});
    if ([key isEqualToString:@"small_screen_position"])
        return Choices({"Top Right", "Middle Right", "Bottom Right", "Top Left", "Middle Left",
                        "Bottom Left", "Above", "Below"});
    if ([key isEqualToString:@"texture_filter"])
        return @{@0 : @"Off", @2 : @"Bicubic", @3 : @"ScaleForce", @4 : @"xBRZ", @5 : @"MMPX"};
    if ([key isEqualToString:@"texture_sampling"])
        return Choices({"Game Controlled", "Nearest Neighbor", "Linear"});
    if ([key isEqualToString:@"aspect_ratio"])
        return Choices({"Original", "16:9", "4:3", "21:9", "16:10", "Stretch"});
    if ([key isEqualToString:@"render_3d"])
        return Choices({"Off", "Side by Side", "Full Side by Side", "Anaglyph", "Interlaced",
                        "Reverse Interlaced", "Cardboard"});
    if ([key isEqualToString:@"render_3d_which_display"])
        return Choices({"Disabled", "Both Displays", "Device Only", "External Display Only"});
    if ([key isEqualToString:@"audio_emulation"])
        return Choices({"HLE (Fast)", "LLE (Accurate)", "LLE Multithreaded"});
    if ([key isEqualToString:@"output_type"]) {
        return @{@0 : @"Automatic", @1 : @"Disabled", @4 : @"SDL"};
    }
    if ([key isEqualToString:@"input_type"]) {
        return
            @{@0 : @"Automatic",
              @1 : @"Disabled",
              @2 : @"Static Noise",
              @6 : @"Device Microphone"};
    }
    if ([key isEqualToString:@"region_value"])
        return Choices(
            {"Auto", "Japan", "North America", "Europe", "Australia", "China", "Korea", "Taiwan"},
            -1);
    if ([key isEqualToString:@"init_clock"])
        return Choices({"System Time", "Fixed Time"});
    if ([key isEqualToString:@"init_ticks_type"])
        return Choices({"Random", "Fixed"});
    return @{};
}

template <typename T>
NSDictionary* Describe(NSString* group, NSString* key, NSString* title, const T& value) {
    NSString* kind = @"number";
    if constexpr (std::is_same_v<T, std::string>) {
        kind = @"text";
    } else if constexpr (std::is_same_v<T, bool>) {
        kind = @"toggle";
    } else if constexpr (std::is_floating_point_v<T>) {
        kind = @"decimal";
    }
    return @{
        @"key" : key,
        @"group" : group,
        @"title" : LPLocalized(title),
        @"kind" : kind,
        @"value" : [key isEqualToString:@"input_type"]      ? @1
        : [key isEqualToString:@"secondary_display_layout"] ? @0
        : [key isEqualToString:@"render_3d_which_display"]  ? @1
                                                            : Box(value),
        @"choices" : [&] {
            NSMutableDictionary* choices = [SettingChoices(key) mutableCopy];
            for (NSNumber* choice in choices.allKeys) {
                choices[choice] = LPLocalized(choices[choice]);
            }
            return choices;
        }()
    };
}
} // namespace

NSArray<NSDictionary<NSString*, id>*>* IOSSettingsCatalog() {
    NSMutableArray* items = [NSMutableArray array];
#define IOS_SETTING(group, key, title)                                                             \
    [items addObject:Describe(@group, @ #key, @title, Settings::values.key.GetDefault())];
#include "SettingsCatalog.inc"
#undef IOS_SETTING
    for (const auto& module : Service::service_module_map) {
        NSString* name = [NSString stringWithUTF8String:module.name.c_str()];
        [items addObject:Describe(@"System Services", [@"lle_" stringByAppendingString:name], name,
                                  false)];
    }
    return items;
}

void ApplyIOSSettings(NSDictionary<NSString*, id>* values) {
#define IOS_SETTING(group, key, title) Read(Settings::values.key, values[@ #key], true);
#include "SettingsCatalog.inc"
#undef IOS_SETTING
    auto& settings = Settings::values;
    for (const auto& module : Service::service_module_map) {
        NSString* key =
            [@"lle_" stringByAppendingString:[NSString stringWithUTF8String:module.name.c_str()]];
        settings.lle_modules.insert_or_assign(module.name, [values[key] boolValue] == YES);
    }
    ClampBackground();
    settings.graphics_api = Settings::GraphicsAPI::Vulkan;
    settings.use_cpu_jit = false;
    settings.use_fastinterp = true;
    settings.use_shader_jit = false;
    if (!values[@"input_type"]) {
        settings.input_type = AudioCore::InputType::Null;
    }
    if ([values[@"use_frame_limit"] isEqual:@NO]) {
        settings.frame_limit = 0;
    }
    settings.audio_muted = false;
    Common::Log::Filter filter;
    filter.ParseFilterString(settings.log_filter.GetValue());
    Common::Log::SetGlobalFilter(filter);
    Common::Log::SetRegexFilter(settings.log_regex_filter.GetValue());
    settings.record_frame_times = [values[@"record_frame_times"] boolValue];
    settings.camera_name.fill("blank");
    settings.camera_config.fill({});
    settings.camera_flip.fill(0);
    for (std::size_t i = 0; i < settings.camera_name.size(); ++i) {
        NSString* prefix = [NSString stringWithFormat:@"camera_%zu_", i];
        NSString* mode = values[[prefix stringByAppendingString:@"mode"]];
        NSString* path = values[[prefix stringByAppendingString:@"image"]];
        if ([mode isEqualToString:@"image"] && path.length) {
            settings.camera_name[i] = "image";
            settings.camera_config[i] = path.UTF8String;
        } else if ([mode isEqualToString:@"front"] || [mode isEqualToString:@"back"]) {
            settings.camera_name[i] = "ios_camera";
            settings.camera_config[i] = mode.UTF8String;
        }
        settings.camera_flip[i] = [values[[prefix stringByAppendingString:@"flip"]] intValue];
    }
}

bool ApplyIOSLiveSettings(NSDictionary<NSString*, id>* values) {
    bool reflow = false;
#define IOS_SETTING(group, key, title)                                                             \
    if ([@group isEqualToString:@"Screen Layout"] && values[@ #key]) {                             \
        Read(Settings::values.key, values[@ #key], false);                                         \
        reflow = true;                                                                             \
    }
#include "SettingsCatalog.inc"
#undef IOS_SETTING
    auto& settings = Settings::values;
    Read(settings.resolution_factor, values[@"resolution_factor"], false);
    Read(settings.filter_mode, values[@"filter_mode"], false);
    Read(settings.use_integer_scaling, values[@"use_integer_scaling"], false);
    reflow |= values[@"use_integer_scaling"] != nil;
    Read(settings.volume, values[@"volume"], false);
    Read(settings.turbo_limit, values[@"turbo_limit"], false);
    if (values[@"record_frame_times"]) {
        settings.record_frame_times = [values[@"record_frame_times"] boolValue];
    }
    Read(settings.bg_red, values[@"bg_red"], false);
    Read(settings.bg_green, values[@"bg_green"], false);
    Read(settings.bg_blue, values[@"bg_blue"], false);
    if (values[@"bg_red"] || values[@"bg_green"] || values[@"bg_blue"]) {
        ClampBackground();
    }
    if ([values[@"use_frame_limit"] isEqual:@NO]) {
        settings.frame_limit = 0;
    } else {
        Read(settings.frame_limit, values[@"frame_limit"], false);
    }
    return reflow;
}
