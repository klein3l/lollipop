#include <atomic>
#include <cmath>
#include <filesystem>
#include <iostream>
#include <stdexcept>
#include "SettingsBridge.h"
#include "audio_core/sink_details.h"
#include "common/file_util.h"
#include "common/logging/backend.h"
#include "common/settings.h"
#include "common/zstd_compression.h"
#include "core/arm/fastinterp/fastinterp.h"
#include "core/core.h"
#include "core/frontend/applets/default_applets.h"
#include "core/frontend/emu_window.h"
#include "core/loader/loader.h"
#include "input_common/main.h"

std::atomic_int battery_reads{0};
InputCommon::BatteryState TestBattery() {
    ++battery_reads;
    return {0.42f, false};
}

class TestWindow final : public Frontend::EmuWindow {
public:
    void PollEvents() override {}
};

int main(int argc, char** argv) {
    @autoreleasepool {
        if (argc != 3)
            return 2;
        const std::string data = std::string(argv[2]) + "/";
        std::filesystem::create_directories(data);
        FileUtil::SetUserPath(data);
        Common::Log::Initialize("boot.log");
        Common::Log::Start();
        // Native frontends need battery reporting before any SDL input factory exists.
        const auto fallback = InputCommon::GetSystemBatteryState();
        if (fallback.percentage != 1.0f || !fallback.charging)
            return 4;
        InputCommon::SetSystemBatteryStateProvider(TestBattery);
        const auto battery = InputCommon::GetSystemBatteryState();
        if (battery.percentage != 0.42f || battery.charging)
            return 5;
        battery_reads = 0;

        const auto info = Loader::GetLoaderFileInfo(argv[1]);
        const auto compressed = data + "fixture.z3dsx";
        const auto unpacked = data + "fixture.3dsx";
        const auto progress = [](std::size_t, std::size_t) {};
        if (!info.is_valid || !info.is_compress_supported || info.is_compressed ||
            !FileUtil::CompressZ3DSFile(argv[1], compressed, info.underlying_magic,
                                        info.default_compress_frame_size, progress,
                                        info.default_metadata) ||
            !FileUtil::DeCompressZ3DSFile(compressed, unpacked, progress))
            return 6;
        std::string original, restored;
        if (!FileUtil::ReadFileToString(true, argv[1], original) ||
            !FileUtil::ReadFileToString(true, unpacked, restored) || original != restored)
            return 7;
        std::cout << "PASS: frontend loader metadata and compression round trip" << std::endl;
        for (NSDictionary* row in IOSSettingsCatalog()) {
            if ([row[@"key"] isEqualToString:@"resolution_factor"]) {
                NSDictionary* choices = row[@"choices"];
                if (choices.count != 19 || ![row[@"value"] isEqual:@1] || !choices[@0] ||
                    !choices[@18])
                    return 3;
            }
        }
        auto& system = Core::System::GetInstance();
        TestWindow window;
        try {
            for (int launch = 1; launch <= 2; ++launch) {
                ApplyIOSSettings(@{
                    @"resolution_factor" : @(launch),
                    @"bg_red" : @0.25,
                    @"bg_green" : @(-0.5),
                    @"bg_blue" : @(NAN)
                });
                auto& prefs = Settings::values;
                if (prefs.use_cpu_jit.GetValue() || !prefs.use_fastinterp.GetValue() ||
                    prefs.resolution_factor.GetValue() != launch ||
                    prefs.bg_red.GetValue() != 0.25f || prefs.bg_green.GetValue() != 0.0f ||
                    prefs.bg_blue.GetValue() != 0.0f)
                    throw std::runtime_error("unexpected graphics or CPU settings");
                prefs.graphics_api = Settings::GraphicsAPI::Software;
                prefs.output_type = AudioCore::SinkType::Null;
                Frontend::RegisterDefaultApplets(system);
                system.ApplySettings();
                if (system.Load(window, argv[1]) != Core::System::ResultStatus::Success)
                    throw std::runtime_error("core failed to load fixture");
                if (!dynamic_cast<Core::FastInterp::ARM_FastInterp*>(&system.GetRunningCore()))
                    throw std::runtime_error("FastInterp was not selected");
                system.RegisterCoreLoopThreadId();
                const bool reflow = ApplyIOSLiveSettings(@{
                    @"upright_screen" : @YES,
                    @"swap_screen" : @YES,
                    @"volume" : @0.5,
                    @"resolution_factor" : @3,
                    @"filter_mode" : @NO,
                    @"bg_blue" : @0.75,
                    @"use_frame_limit" : @NO,
                    @"frame_limit" : @125,
                    @"use_cpu_jit" : @YES,
                    @"use_integer_scaling" : @YES,
                    @"turbo_limit" : @250,
                    @"record_frame_times" : @YES
                });
                if (!reflow || !prefs.upright_screen.GetValue() || !prefs.swap_screen.GetValue() ||
                    prefs.volume.GetValue() != 0.5f || prefs.bg_blue.GetValue() != 0.75f ||
                    prefs.resolution_factor.GetValue() != 3 || prefs.filter_mode.GetValue() ||
                    prefs.frame_limit.GetValue() != 0 || prefs.use_cpu_jit.GetValue() ||
                    !prefs.use_integer_scaling.GetValue() || prefs.turbo_limit.GetValue() != 250 ||
                    !prefs.record_frame_times)
                    throw std::runtime_error("live settings were not applied as expected");
                if (ApplyIOSLiveSettings(
                        @{@"use_frame_limit" : @YES,
                          @"frame_limit" : @125}) ||
                    prefs.frame_limit.GetValue() != 125)
                    throw std::runtime_error(
                        "re-enabling the limiter did not restore the configured speed");
                prefs.frame_limit = 0;
                for (int step = 0; step < 10; ++step) {
                    if (system.RunLoop() != Core::System::ResultStatus::Success)
                        throw std::runtime_error("core failed to execute fixture");
                }
                ApplyIOSSettings(@{@"resolution_factor" : @2, @"volume" : @0.6});
                prefs.graphics_api = Settings::GraphicsAPI::Software;
                prefs.output_type = AudioCore::SinkType::Null;
                prefs.frame_limit = 0;
                system.RequestReset();
                if (system.RunLoop() != Core::System::ResultStatus::Success ||
                    !system.IsPoweredOn() || prefs.resolution_factor.GetValue() != 2 ||
                    std::abs(prefs.volume.GetValue() - 0.6f) > 0.001f)
                    throw std::runtime_error("restart did not apply saved settings");
                system.Shutdown();
                std::cout << "PASS: live graphics, layout, and speed settings during no-JIT boot "
                          << launch << std::endl;
            }
            if (!battery_reads)
                throw std::runtime_error("core did not use native battery reporting");
            std::cout << "PASS: battery reporting before SDL initialization and during core boot"
                      << std::endl;
        } catch (const std::exception& error) {
            system.Shutdown();
            Common::Log::Stop();
            std::cerr << "Boot stopped: " << error.what() << '\n';
            return 1;
        }
        InputCommon::SetSystemBatteryStateProvider(nullptr);
        Common::Log::Stop();
    }
}
