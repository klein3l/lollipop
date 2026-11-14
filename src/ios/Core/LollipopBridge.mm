// Copyright 2026 Lollipop contributors
// Licensed under GPLv3 or any later version.
// Refer to LICENSE.txt.

#import <AVFoundation/AVFoundation.h>
#import <UIKit/UIKit.h>
#import "Localization.h"
#import "LollipopBridge.h"
#import "SettingsBridge.h"

#include <array>
#include <atomic>
#include <charconv>
#include <chrono>
#include <condition_variable>
#include <cstring>
#include <deque>
#include <filesystem>
#include <functional>
#include <mutex>
#include <set>
#include <utility>
#include <fmt/format.h>
#include <mach/mach.h>
#include <os/proc.h>
#ifdef ENABLE_SDL2
#include <SDL_main.h>
#endif

#include "common/file_derived.h"
#include "common/file_util.h"
#include "common/logging/backend.h"
#include "common/logging/log.h"
#include "common/play_time_manager.h"
#include "common/scm_rev.h"
#include "common/scope_exit.h"
#include "common/settings.h"
#include "common/string_util.h"
#include "common/zstd_compression.h"
#include "core/cheats/cheats.h"
#include "core/cheats/gateway_cheat.h"
#include "core/core.h"
#include "core/file_sys/title_metadata.h"
#include "core/frontend/applets/default_applets.h"
#include "core/frontend/emu_window.h"
#include "core/frontend/input.h"
#include "core/hle/kernel/kernel.h"
#include "core/hle/service/am/am.h"
#include "core/hle/service/cfg/cfg.h"
#include "core/hle/service/fs/archive.h"
#include "core/hle/service/nfc/nfc.h"
#include "core/hle/service/ptm/ptm.h"
#include "core/hle/service/sm/sm.h"
#include "core/hw/aes/key.h"
#include "core/hw/unique_data.h"
#include "core/loader/loader.h"
#include "core/loader/smdh.h"
#include "core/perf_stats.h"
#include "core/savestate.h"
#include "core/system_titles.h"
#include "input_common/main.h"
#include "network/network.h"
#include "video_core/debug_utils/debug_utils.h"
#include "video_core/gpu.h"
#include "video_core/renderer_base.h"

void RegisterIOSApplets(Core::System& system, const std::atomic_bool& stop_requested);
void RegisterIOSCameras();
void RefreshIOSConsoleHash();

@interface LPGame ()
@property(nonatomic, readwrite) NSString* path;
@property(nonatomic, readwrite) NSString* title;
@property(nonatomic, readwrite) NSString* publisher;
@property(nonatomic, readwrite) NSString* format;
@property(nonatomic, readwrite) NSString* regions;
@property(nonatomic, readwrite) uint64_t titleID;
@property(nonatomic, readwrite) NSInteger media;
@property(nonatomic, readwrite) BOOL cartridge;
@property(nonatomic, readwrite) BOOL compressed;
@property(nonatomic, readwrite) NSTimeInterval playTime;
@property(nonatomic, readwrite, nullable) NSData* icon;
@end

@implementation LPGame
@end

namespace {

std::atomic<float> device_battery_level{1.0f};
std::atomic_bool device_battery_charging{true};

InputCommon::BatteryState ReadDeviceBattery() {
    return {device_battery_level.load(std::memory_order_relaxed),
            device_battery_charging.load(std::memory_order_relaxed)};
}

NSString* String(std::string_view value) {
    if (value.empty()) {
        return @"";
    }
    return [[NSString alloc] initWithBytes:value.data()
                                    length:value.size()
                                  encoding:NSUTF8StringEncoding]
               ?: @"";
}

void OnMain(dispatch_block_t action) {
    dispatch_async(dispatch_get_main_queue(), action);
}

// A queued command may be discarded when the session stops. Complete pending
// Swift async calls even when their work never runs.
class PendingReply {
public:
    explicit PendingReply(dispatch_block_t cancelled) : cancelled(cancelled) {}
    ~PendingReply() {
        if (cancelled) {
            OnMain(cancelled);
        }
    }
    void Finish() {
        cancelled = nil;
    }

private:
    dispatch_block_t cancelled;
};

NSData* EncodeImage(const void* pixels, size_t width, size_t height, CGBitmapInfo format) {
    CGColorSpaceRef colors = CGColorSpaceCreateDeviceRGB();
    const auto count = width * height * 4;
    CFDataRef data = CFDataCreate(nullptr, static_cast<const UInt8*>(pixels), count);
    CGDataProviderRef provider = CGDataProviderCreateWithCFData(data);
    CGImageRef image = CGImageCreate(width, height, 8, 32, width * 4, colors, format, provider,
                                     nullptr, false, kCGRenderingIntentDefault);
    NSData* png = image ? UIImagePNGRepresentation([UIImage imageWithCGImage:image]) : nil;
    if (image) {
        CGImageRelease(image);
    }
    CGDataProviderRelease(provider);
    CFRelease(data);
    CGColorSpaceRelease(colors);
    return png;
}

std::string InstalledMainContent(Service::FS::MediaType media, u64 title_id) {
    const auto path = Service::AM::GetTitleContentPath(media, title_id);
    if (path.empty()) {
        return {};
    }
    FileUtil::IOFile content(path, "rb");
    if (!content.IsOpen()) {
        return {};
    }

    const auto metadata_path = Service::AM::GetTitleMetadataPath(media, title_id);
    if (!FileUtil::Exists(metadata_path)) {
        // A user folder imported from a console can contain a standalone main content file.
        return path;
    }

    FileSys::TitleMetadata metadata;
    if (metadata.Load(metadata_path) != Loader::ResultStatus::Success ||
        metadata.GetTitleID() != title_id || !metadata.GetContentCount()) {
        return {};
    }

    const u64 expected = metadata.GetContentSizeByIndex(FileSys::TMDContentIndex::Main);
    u64 actual = content.GetSize();
    if (FileUtil::Z3DSReadIOFile::GetUnderlyingFileMagic(&content)) {
        FileUtil::Z3DSReadIOFile compressed(std::make_unique<FileUtil::IOFile>(std::move(content)));
        actual = compressed.GetSize();
    }
    if (actual < expected) {
        LOG_WARNING(Frontend, "Skipping incomplete installed content {}", path);
        return {};
    }
    return path;
}

LPGame* ReadGame(NSString* path, NSInteger media, PlayTime::PlayTimeManager& play_time) {
    auto loader = Loader::GetLoader(path.UTF8String);
    if (!loader) {
        return nil;
    }
    if (media >= 0) {
        bool executable = false;
        if (loader->IsExecutable(executable) != Loader::ResultStatus::Success || !executable) {
            return nil;
        }
    }
    LPGame* game = [LPGame new];
    game.path = path;
    game.media = media;
    game.compressed = loader->IsFileCompressed();
    game.format = String(Loader::GetFileTypeString(loader->GetFileType(), game.compressed));
    game.cartridge = loader->GetFileType() == Loader::FileType::CCI;
    u64 title_id = 0;
    if (loader->ReadProgramId(title_id) == Loader::ResultStatus::Success) {
        game.titleID = title_id;
        game.playTime = play_time.GetPlayTime(title_id);
    }
    std::string title;
    loader->ReadTitle(title, true);
    game.title =
        title.empty() ? path.lastPathComponent.stringByDeletingPathExtension : String(title);
    game.publisher = @"";
    game.regions = @"";
    std::vector<u8> icon;
    loader->ReadIcon(icon, true);
    if (icon.size() < sizeof(Loader::SMDH)) {
        return game;
    }
    Loader::SMDH smdh;
    std::memcpy(&smdh, icon.data(), sizeof(smdh));
    if (!smdh.IsValid()) {
        return game;
    }
    const auto& localized = smdh.titles[static_cast<size_t>(Loader::SMDH::TitleLanguage::English)];
    const auto readText = [](const auto& text) {
        std::u16string value;
        for (auto c : text) {
            if (!c) {
                break;
            }
            value.push_back(static_cast<char16_t>(c));
        }
        return String(Common::UTF16ToUTF8(value));
    };
    NSString* localized_title = readText(localized.long_title);
    if (localized_title.length) {
        game.title = localized_title;
    }
    game.publisher = readText(localized.publisher);

    NSArray<NSString*>* region_names = @[
        LPLocalized(@"Japan"), LPLocalized(@"North America"), LPLocalized(@"Europe"),
        LPLocalized(@"Australia"), LPLocalized(@"China"), LPLocalized(@"Korea"),
        LPLocalized(@"Taiwan")
    ];
    NSMutableArray<NSString*>* regions = [NSMutableArray array];
    for (auto region : smdh.GetRegions()) {
        auto index = static_cast<size_t>(region);
        if (index < region_names.count) {
            [regions addObject:region_names[index]];
        }
    }
    game.regions = regions.count == region_names.count ? LPLocalized(@"Region Free")
                                                       : [regions componentsJoinedByString:@", "];

    const auto rgb565 = smdh.GetIcon(true);
    if (rgb565.size() == 48 * 48) {
        std::vector<u8> rgba;
        rgba.reserve(rgb565.size() * 4);
        for (const u16 pixel : rgb565) {
            rgba.push_back(static_cast<u8>((pixel >> 11) * 255 / 31));
            rgba.push_back(static_cast<u8>(((pixel >> 5) & 63) * 255 / 63));
            rgba.push_back(static_cast<u8>((pixel & 31) * 255 / 31));
            rgba.push_back(255);
        }
        game.icon = EncodeImage(rgba.data(), 48, 48, kCGImageAlphaNoneSkipLast);
    }
    return game;
}

class MetalWindow final : public Frontend::EmuWindow {
public:
    MetalWindow(CAMetalLayer* layer, CGSize size, bool secondary = false) : EmuWindow(secondary) {
        window_info.type = Frontend::WindowSystemType::IOSMetal;
        SetLayer(layer);
        Resize(size);
    }

    void SetLayer(CAMetalLayer* layer) {
        surface = layer;
        window_info.render_surface = (__bridge void*)layer;
    }

    CAMetalLayer* Layer() const {
        return surface;
    }

    MetalWindow* external_window = nullptr;

    void PollEvents() override {}
    std::unique_ptr<Frontend::GraphicsContext> CreateSharedContext() const override {
        return std::make_unique<Frontend::GraphicsContext>();
    }
    void Resize(CGSize size) {
        if (size.width > 0 && size.height > 0) {
            current_size = size;
        }
        UpdateCurrentFramebufferLayout(static_cast<u32>(current_size.width),
                                       static_cast<u32>(current_size.height),
                                       !isSecondary() && current_size.height > current_size.width);
    }
    void Reflow() {
        Resize(current_size);
    }
    void Touch(CGPoint point, NSInteger phase) {
        auto& layout = GetFramebufferLayout();
        const auto x = static_cast<u32>(std::clamp(point.x, 0.0, 1.0) * (layout.width - 1));
        const auto y = static_cast<u32>(std::clamp(point.y, 0.0, 1.0) * (layout.height - 1));
        switch (phase) {
        case 0:
            TouchPressed(x, y);
            break;
        case 1:
            TouchMoved(x, y);
            break;
        default:
            TouchReleased();
            break;
        }
    }

private:
    CGSize current_size{400, 480};
    CAMetalLayer* surface = nil;
};

struct InputState {
    std::array<std::atomic_bool, Settings::NativeButton::NumButtons> buttons{};
    std::mutex mutex;
    std::array<std::tuple<float, float>, Settings::NativeAnalog::NumAnalogs> sticks{};
    std::tuple<Common::Vec3<float>, Common::Vec3<float>> motion{};
};

template <typename Device, typename Status>
class InputFactory final : public Input::Factory<Device> {
public:
    explicit InputFactory(std::function<Status(int)> read_) : read(std::move(read_)) {}
    std::unique_ptr<Device> Create(const Common::ParamPackage& params) override {
        return std::make_unique<Reader>(read, params.Get("index", 0));
    }

private:
    class Reader final : public Device {
    public:
        Reader(std::function<Status(int)> read_, int index_)
            : read(std::move(read_)), index(index_) {}
        Status GetStatus() const override {
            return read(index);
        }

    private:
        std::function<Status(int)> read;
        int index;
    };

    std::function<Status(int)> read;
};

void ConfigureInput(InputState& input) {
    auto& profile = Settings::values.current_input_profile;
    profile = {};
    for (std::size_t i = 0; i < profile.buttons.size(); ++i) {
        profile.buttons[i] = fmt::format("engine:ios,index:{}", i);
        input.buttons[i] = false;
    }
    {
        std::scoped_lock lock(input.mutex);
        input.sticks = {};
        input.motion = {};
    }
    for (std::size_t i = 0; i < profile.analogs.size(); ++i) {
        profile.analogs[i] = fmt::format("engine:ios,index:{}", i);
    }
    profile.touch_device = "engine:emu_window";
    profile.motion_device = "engine:ios";
    Input::RegisterFactory<Input::ButtonDevice>(
        "ios", std::make_shared<InputFactory<Input::ButtonDevice, bool>>(
                   [&](int index) { return input.buttons.at(index).load(); }));
    Input::RegisterFactory<Input::AnalogDevice>(
        "ios", std::make_shared<InputFactory<Input::AnalogDevice, std::tuple<float, float>>>(
                   [&](int index) {
                       std::scoped_lock lock(input.mutex);
                       return input.sticks.at(index);
                   }));
    using Motion = std::tuple<Common::Vec3<float>, Common::Vec3<float>>;
    Input::RegisterFactory<Input::MotionDevice>(
        "ios", std::make_shared<InputFactory<Input::MotionDevice, Motion>>([&](int) {
            std::scoped_lock lock(input.mutex);
            return input.motion;
        }));
}

NSString* ResultMessage(Core::System::ResultStatus status, const std::string& details) {
    using Result = Core::System::ResultStatus;
    switch (status) {
    case Result::Success:
    case Result::ShutdownRequested:
        return nil;
    case Result::ErrorGetLoader:
    case Result::ErrorLoader_ErrorInvalidFormat:
        return LPLocalized(@"Invalid application format");
    case Result::ErrorLoader_ErrorEncrypted:
        return LPLocalized(@"Unsupported encrypted application");
    case Result::ErrorLoader_ErrorGbaTitle:
        return LPLocalized(@"Game Boy Advance Virtual Console titles are unsupported.");
    case Result::ErrorArticDisconnected:
        return LPLocalized(
            @"The Artic Base connection failed. Check the address and your local network.");
    case Result::ErrorN3DSApplication:
        return LPLocalized(@"This game requires New Nintendo 3DS mode.");
    case Result::ErrorSystemFiles:
        return LPLocalized(@"Required system files are missing.");
    case Result::ErrorSavestateBuildMismatch:
        return LPLocalized(@"This save state was created by a different Lollipop build.");
    default:
        return details.empty() ? [NSString stringWithFormat:LPLocalized(@"Lollipop error %u."),
                                                            static_cast<unsigned>(status)]
                               : String(details);
    }
}

using SessionWork = std::function<void(Core::System&, MetalWindow&)>;

struct Runtime {
    std::mutex mutex;
    std::condition_variable wake;
    std::deque<SessionWork> commands;
    bool active = false;
    std::atomic_bool stop_requested{false};
    bool paused = false;
    InputState input;
    std::unique_ptr<PlayTime::PlayTimeManager> play_time;
};

void Deliver(LPCompletion completion, NSString* message) {
    OnMain(^{
      completion(message);
    });
}

} // namespace

@implementation LPCore {
    dispatch_queue_t _coreQueue;
    NSArray<id>* _batteryObservers;
    Runtime _runtime;
}

+ (LPCore*)shared {
    static LPCore* core;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
      core = [LPCore new];
    });
    return core;
}

- (instancetype)init {
    if (!(self = [super init])) {
        return nil;
    }
    _coreQueue =
        dispatch_queue_create("io.github.lollipopflac.lollipop.core", DISPATCH_QUEUE_SERIAL);
    NSURL* documents = [NSFileManager.defaultManager URLsForDirectory:NSDocumentDirectory
                                                            inDomains:NSUserDomainMask]
                           .firstObject;
    _dataDirectory = [documents URLByAppendingPathComponent:@"Lollipop" isDirectory:YES];
    [NSFileManager.defaultManager createDirectoryAtURL:_dataDirectory
                           withIntermediateDirectories:YES
                                            attributes:nil
                                                 error:nil];
    FileUtil::SetUserPath(std::string(_dataDirectory.path.UTF8String) + "/");
#ifdef ENABLE_SDL2
    SDL_SetMainReady();
#endif
    UIDevice.currentDevice.batteryMonitoringEnabled = YES;
    const auto updateBattery = ^{
      UIDevice* device = UIDevice.currentDevice;
      device_battery_level.store(device.batteryLevel < 0 ? 1.0f : device.batteryLevel,
                                 std::memory_order_relaxed);
      device_battery_charging.store(device.batteryState != UIDeviceBatteryStateUnplugged,
                                    std::memory_order_relaxed);
    };
    updateBattery();
    NSMutableArray* observers = [NSMutableArray array];
    for (NSNotificationName name in @[
             UIDeviceBatteryLevelDidChangeNotification, UIDeviceBatteryStateDidChangeNotification
         ]) {
        [observers addObject:[NSNotificationCenter.defaultCenter
                                 addObserverForName:name
                                             object:nil
                                              queue:NSOperationQueue.mainQueue
                                         usingBlock:^(__unused NSNotification* note) {
                                           updateBattery();
                                         }]];
    }
    _batteryObservers = observers;
    InputCommon::SetSystemBatteryStateProvider(ReadDeviceBattery);
    _logFile = [NSURL fileURLWithPath:String(FileUtil::GetUserPath(FileUtil::UserPath::LogDir) +
                                             "lollipop_log.txt")];
    Common::Log::Initialize("lollipop_log.txt");
    Common::Log::Start();
    HW::AES::InitKeys();
    RefreshIOSConsoleHash();
    (void)LPNetplay.shared;
    _runtime.play_time = std::make_unique<PlayTime::PlayTimeManager>();
    _version = String(Common::g_scm_desc);
    return self;
}

- (NSArray<NSDictionary<NSString*, id>*>*)settingsCatalog {
    return IOSSettingsCatalog();
}

- (void)scan:(NSArray<NSString*>*)paths completion:(void (^)(NSArray<LPGame*>*))completion {
    dispatch_async(_coreQueue, ^{
      NSMutableArray<LPGame*>* games = [NSMutableArray array];
      std::set<std::string> seen;
      const auto add = [&](NSString* path, NSInteger media) {
          if (!seen.insert(path.UTF8String).second) {
              return;
          }
          try {
              if (LPGame* game = ReadGame(path, media, *_runtime.play_time)) {
                  [games addObject:game];
              }
          } catch (const std::exception& error) {
              LOG_WARNING(Frontend, "Could not read application {}: {}", path.UTF8String,
                          error.what());
          }
      };
      for (NSString* path in paths) {
          add(path, -1);
      }
      const auto scan_titles = [&](Service::FS::MediaType media, u32 category) {
          const auto root = Service::AM::GetMediaTitlePath(media) + fmt::format("{:08x}", category);
          std::error_code error;
          const auto options = std::filesystem::directory_options::skip_permission_denied;
          auto entry = std::filesystem::directory_iterator(root, options, error);
          const auto end = std::filesystem::directory_iterator{};
          while (!error && entry != end) {
              const auto name = entry->path().filename().string();
              u32 low{};
              const char* last = name.data() + name.size();
              const auto parsed = std::from_chars(name.data(), last, low, 16);
              if (name.size() == 8 && parsed.ec == std::errc{} && parsed.ptr == last) {
                  const u64 title_id = (u64{category} << 32) | low;
                  try {
                      const auto path = InstalledMainContent(media, title_id);
                      if (!path.empty()) {
                          add(String(path), static_cast<NSInteger>(media));
                      }
                  } catch (const std::exception& error) {
                      LOG_WARNING(Frontend, "Could not read installed title {:016X}: {}", title_id,
                                  error.what());
                  }
              }
              entry.increment(error);
          }
      };
      scan_titles(Service::FS::MediaType::SDMC, 0x00040000);
      scan_titles(Service::FS::MediaType::NAND, 0x00040010);
      OnMain(^{
        completion(games);
      });
    });
}

- (void)install:(NSString*)path
       compress:(BOOL)compress
       progress:(LPProgress)progress
     completion:(LPCompletion)completion {
    dispatch_async(_coreQueue, ^{
      const bool previous_compression = Settings::values.compress_cia_installs.GetValue();
      Settings::values.compress_cia_installs = static_cast<bool>(compress);
      SCOPE_EXIT({ Settings::values.compress_cia_installs = previous_compression; });
      NSString* failure = nil;
      try {
          double last = -1;
          const auto result = Service::AM::InstallCIA(
              path.UTF8String, [progress, &last](size_t done, size_t total) {
                  const double fraction = total ? static_cast<double>(done) / total : 0;
                  if (fraction - last >= .01 || fraction >= 1) {
                      last = fraction;
                      OnMain(^{
                        progress(fraction);
                      });
                  }
              });
          using Status = Service::AM::InstallStatus;
          switch (result) {
          case Status::Success:
              break;
          case Status::ErrorEncrypted:
              failure = LPLocalized(@"The CIA package is encrypted.");
              break;
          case Status::ErrorInvalid:
              failure = LPLocalized(@"The CIA package is invalid or incomplete.");
              break;
          default:
              failure = LPLocalized(@"Lollipop could not install the CIA package.");
              break;
          }
      } catch (const std::exception& error) {
          LOG_ERROR(Frontend, "CIA installation failed: {}", error.what());
          failure = String(error.what());
      }
      Deliver(completion, failure);
    });
}

- (void)convert:(NSString*)path
             to:(NSString*)destination
     decompress:(BOOL)decompress
       progress:(LPProgress)progress
     completion:(LPCompletion)completion {
    dispatch_async(_coreQueue, ^{
      const auto info = Loader::GetLoaderFileInfo(path.UTF8String);
      if (!info.is_valid || !info.is_compress_supported ||
          info.is_compressed != static_cast<bool>(decompress) ||
          Service::FS::IsInstalledApplication(path.UTF8String)) {
          Deliver(completion, LPLocalized(@"This file cannot be converted."));
          return;
      }
      double last = -1;
      const auto report = [&](size_t done, size_t total) {
          const double fraction = total ? static_cast<double>(done) / total : 0;
          if (fraction - last >= .01 || fraction >= 1) {
              last = fraction;
              OnMain(^{
                progress(fraction);
              });
          }
      };
      const std::string output = destination.UTF8String;
      const bool ok =
          decompress ? FileUtil::DeCompressZ3DSFile(path.UTF8String, output, report)
                     : FileUtil::CompressZ3DSFile(path.UTF8String, output, info.underlying_magic,
                                                  info.default_compress_frame_size, report,
                                                  info.default_metadata);
      if (!ok) {
          FileUtil::Delete(output);
      }
      Deliver(completion, ok ? nil : LPLocalized(@"The conversion failed."));
    });
}

- (void)uninstall:(uint64_t)titleID media:(NSInteger)media completion:(LPCompletion)completion {
    dispatch_async(_coreQueue, ^{
      const auto result =
          Service::AM::UninstallProgram(static_cast<Service::FS::MediaType>(media), titleID);
      Deliver(completion, result.IsError() ? LPLocalized(@"The title could not be removed.") : nil);
    });
}

- (NSString*)homeMenuPath:(NSInteger)region {
    const std::string path = Core::GetHomeMenuNcchPath(static_cast<u32>(region));
    return FileUtil::Exists(path) ? String(path) : @"";
}

- (void)systemStatus:(void (^)(BOOL, BOOL))completion {
    dispatch_async(_coreQueue, ^{
      const auto installed = Core::AreSystemTitlesInstalled();
      OnMain(^{
        completion(installed.first, installed.second);
      });
    });
}

- (void)consoleProfile:(void (^)(NSDictionary<NSString*, id>*))completion {
    dispatch_async(_coreQueue, ^{
      auto cfg = Service::CFG::GetModule(Core::System::GetInstance());
      const auto [month, day] = cfg->GetBirthday();
      NSDictionary* profile = @{
          @"name" : String(Common::UTF16ToUTF8(cfg->GetUsername())),
          @"month" : @(month),
          @"day" : @(day),
          @"country" : @(cfg->GetCountryCode()),
          @"language" : @(cfg->GetSystemLanguage()),
          @"sound" : @(cfg->GetSoundOutputMode()),
          @"coins" : @(Service::PTM::Module::GetPlayCoins()),
          @"setup" : @(cfg->IsSystemSetupNeeded()),
          @"consoleID" : String(fmt::format("{:016X}", cfg->GetConsoleUniqueId())),
          @"mac" : String(cfg->GetMacAddress())
      };
      OnMain(^{
        completion(profile);
      });
    });
}

- (void)saveConsoleProfile:(NSDictionary<NSString*, id>*)profile
                completion:(LPCompletion)completion {
    dispatch_async(_coreQueue, ^{
      auto cfg = Service::CFG::GetModule(Core::System::GetInstance());
      NSString* name = profile[@"name"];
      auto username = Common::UTF8ToUTF16(name.UTF8String);
      if (username.size() > 10) {
          Deliver(completion, LPLocalized(@"The console name can be up to 10 UTF-16 characters."));
          return;
      }
      cfg->SetUsername(username);
      cfg->SetBirthday([profile[@"month"] intValue], [profile[@"day"] intValue]);
      cfg->SetSystemLanguage(
          static_cast<Service::CFG::SystemLanguage>([profile[@"language"] intValue]));
      cfg->SetSoundOutputMode(
          static_cast<Service::CFG::SoundOutputMode>([profile[@"sound"] intValue]));
      cfg->SetCountryCode([profile[@"country"] intValue]);
      cfg->SetSystemSetupNeeded([profile[@"setup"] boolValue]);
      cfg->UpdateConfigNANDSavegame();
      Service::PTM::Module::SetPlayCoins([profile[@"coins"] intValue]);
      Deliver(completion, nil);
    });
}

- (void)regenerateConsoleIdentity:(BOOL)mac completion:(LPCompletion)completion {
    dispatch_async(_coreQueue, ^{
      auto cfg = Service::CFG::GetModule(Core::System::GetInstance());
      if (mac) {
          cfg->GetMacAddress() = Service::CFG::GenerateRandomMAC();
          cfg->SaveMacAddress();
      } else {
          const auto [random, id] = cfg->GenerateConsoleUniqueId();
          cfg->SetConsoleUniqueId(random, id);
          cfg->UpdateConfigNANDSavegame();
          RefreshIOSConsoleHash();
      }
      Deliver(completion, nil);
    });
}

- (void)removeSystemFiles:(BOOL)new3DS completion:(LPCompletion)completion {
    dispatch_async(_coreQueue, ^{
      Core::UninstallSystemFiles(new3DS ? Core::SystemTitleSet::New3ds
                                        : Core::SystemTitleSet::Old3ds);
      Deliver(completion, nil);
    });
}

- (void)unlinkConsole:(LPCompletion)completion {
    dispatch_async(_coreQueue, ^{
      HW::UniqueData::UnlinkConsole();
      RefreshIOSConsoleHash();
      Deliver(completion, nil);
    });
}

- (NSDictionary<NSString*, NSString*>*)foldersForGame:(LPGame*)game {
    if (!game.titleID) {
        return @{};
    }
    const auto title = fmt::format("{:016X}", game.titleID);
    const auto sd = FileUtil::GetUserPath(FileUtil::UserPath::SDMCDir) +
                    "Nintendo 3DS/00000000000000000000000000000000/"
                    "00000000000000000000000000000000/";
    return @{
        @"Save Data" : String(sd + fmt::format("title/{:08x}/{:08x}/data/00000001",
                                               game.titleID >> 32, game.titleID & 0xffffffff)),
        @"Custom Textures" :
            String(FileUtil::GetUserPath(FileUtil::UserPath::LoadDir) + "textures/" + title),
        @"Texture Dumps" :
            String(FileUtil::GetUserPath(FileUtil::UserPath::DumpDir) + "textures/" + title),
        @"Mods" : String(FileUtil::GetUserPath(FileUtil::UserPath::LoadDir) + "mods/" + title),
        @"Update Data" :
            String(sd + fmt::format("title/0004000e/{:08x}/content", game.titleID & 0xffffffff)),
        @"DLC Data" :
            String(sd + fmt::format("title/0004008c/{:08x}/content", game.titleID & 0xffffffff)),
        @"Extra Data" :
            String(sd + fmt::format("extdata/00000000/{:08x}", (game.titleID >> 8) & 0x00ffffff))
    };
}

- (void)clearShaderCache:(uint64_t)titleID completion:(LPCompletion)completion {
    dispatch_async(_coreQueue, ^{
      const auto root = FileUtil::GetUserPath(FileUtil::UserPath::ShaderDir) + "vulkan/";
      const auto title = fmt::format("{:016X}", titleID);
      bool ok = true;
      const auto remove = [&](const std::string& path) {
          if (FileUtil::Exists(path) && !FileUtil::Delete(path)) {
              ok = false;
          }
      };
      for (const char* type : {"vs", "fs", "gs", "pl"}) {
          remove(fmt::format("{}transferable/{}_{}.vkch", root, title, type));
      }
      const auto pipeline = root + "pipeline/";
      FileUtil::ForeachDirectoryEntry(
          nullptr, pipeline, [&](u64*, const std::string& directory, const std::string& filename) {
              if (filename.starts_with(title)) {
                  remove(directory + "/" + filename);
              }
              return true;
          });
      Deliver(completion, ok ? nil : LPLocalized(@"The shader cache could not be deleted."));
    });
}

- (BOOL)post:(SessionWork)work {
    {
        std::scoped_lock lock(_runtime.mutex);
        if (!_runtime.active || _runtime.stop_requested) {
            return NO;
        }
        _runtime.commands.push_back(std::move(work));
    }
    _runtime.wake.notify_one();
    return YES;
}

- (void)editCheatsForTitle:(u64)titleID action:(void (^)(Cheats::CheatEngine&))action {
    if ([self post:[=](Core::System& system, MetalWindow&) {
            system.CheatEngine().LoadCheatFile(titleID);
            action(system.CheatEngine());
        }]) {
        return;
    }
    dispatch_async(_coreQueue, ^{
      Cheats::CheatEngine engine(Core::System::GetInstance());
      engine.LoadCheatFile(titleID);
      action(engine);
    });
}

- (void)cheats:(uint64_t)titleID completion:(void (^)(NSArray<NSDictionary*>*))completion {
    [self editCheatsForTitle:titleID
                      action:^(Cheats::CheatEngine& engine) {
                        NSMutableArray* items = [NSMutableArray array];
                        for (const auto& cheat : engine.GetCheats()) {
                            [items addObject:@{
                                @"name" : String(cheat->GetName()),
                                @"code" : String(cheat->GetCode()),
                                @"notes" : String(cheat->GetComments()),
                                @"enabled" : @(cheat->IsEnabled())
                            }];
                        }
                        OnMain(^{
                          completion(items);
                        });
                      }];
}

- (void)editCheat:(uint64_t)titleID
            index:(NSInteger)index
             name:(NSString*)name
             code:(NSString*)code
            notes:(NSString*)notes
          enabled:(BOOL)enabled
           remove:(BOOL)remove
       completion:(LPCompletion)completion {
    [self
        editCheatsForTitle:titleID
                    action:^(Cheats::CheatEngine& engine) {
                      if (index >= 0 && static_cast<size_t>(index) >= engine.GetCheats().size()) {
                          Deliver(completion, LPLocalized(@"The cheat no longer exists."));
                          return;
                      }
                      if (remove && index >= 0) {
                          engine.RemoveCheat(static_cast<size_t>(index));
                      } else {
                          if (!name.length || !code.length) {
                              Deliver(completion,
                                      LPLocalized(@"Enter a name and at least one Gateway code."));
                              return;
                          }
                          auto cheat = std::make_shared<Cheats::GatewayCheat>(
                              name.UTF8String, code.UTF8String, notes.UTF8String);
                          cheat->SetEnabled(enabled);
                          if (index < 0) {
                              engine.AddCheat(std::move(cheat));
                          } else {
                              engine.UpdateCheat(static_cast<size_t>(index), std::move(cheat));
                          }
                      }
                      engine.SaveCheatFile(titleID);
                      Deliver(completion, nil);
                    }];
}

- (BOOL)launch:(NSString*)path
     cartridge:(NSString*)cartridge
         layer:(CAMetalLayer*)layer
          size:(CGSize)size
      settings:(NSDictionary<NSString*, id>*)settings
       started:(dispatch_block_t)started
      finished:(LPCompletion)finished {
    {
        std::scoped_lock lock(_runtime.mutex);
        if (_runtime.active) {
            return NO;
        }
        _runtime.active = true;
        _runtime.stop_requested = false;
        _runtime.paused = false;
    }
    dispatch_async(_coreQueue, ^{
      NSString* failure = nil;
      try {
          failure = [self run:path
                    cartridge:cartridge
                        layer:layer
                         size:size
                     settings:settings
                      started:started];
      } catch (const std::exception& error) {
          LOG_ERROR(Frontend, "Emulation stopped: {}", error.what());
          failure = String(error.what());
      }
      {
          std::scoped_lock lock(_runtime.mutex);
          _runtime.commands.clear();
          _runtime.active = false;
      }
      Deliver(finished, failure);
    });
    return YES;
}

- (NSString*)run:(NSString*)path
       cartridge:(NSString*)cartridge
           layer:(CAMetalLayer*)layer
            size:(CGSize)size
        settings:(NSDictionary<NSString*, id>*)settings
         started:(dispatch_block_t)started {
    ApplyIOSSettings(settings);
    HW::AES::InitKeys(true);
    ConfigureInput(_runtime.input);
    auto& system = Core::System::GetInstance();
    MetalWindow window(layer, size);
    MetalWindow external(nil, CGSizeMake(400, 480), true);
    window.external_window = &external;
    SCOPE_EXIT({
        _runtime.play_time->Stop();
        // A renderer can fail before System::Init marks the core as powered on.
        system.Shutdown();
        system.EjectCartridge();
        Pica::g_debug_context.reset();
        Settings::ResetTemporaryFrameLimit();
        Input::UnregisterFactory<Input::ButtonDevice>("ios");
        Input::UnregisterFactory<Input::AnalogDevice>("ios");
        Input::UnregisterFactory<Input::MotionDevice>("ios");
        Input::UnregisterFactory<Input::TouchDevice>("emu_window");
    });

    RegisterIOSApplets(system, _runtime.stop_requested);
    RegisterIOSCameras();
    system.RegisterMicPermissionCheck([] {
        return [AVCaptureDevice authorizationStatusForMediaType:AVMediaTypeAudio] ==
               AVAuthorizationStatusAuthorized;
    });
    if (cartridge.length) {
        system.InsertCartridge(cartridge.UTF8String);
    }
    const std::string rom = path.UTF8String;
    FileUtil::SetCurrentRomPath(rom);
    if (Settings::values.pica_debugging.GetValue()) {
        Pica::g_debug_context = Pica::DebugContext::Construct();
    }
    system.ApplySettings();
    const auto result = system.Load(window, rom, &external);
    if (result != Core::System::ResultStatus::Success) {
        return ResultMessage(result, system.GetStatusDetails());
    }
    system.RegisterCoreLoopThreadId();
    u64 title_id{};
    if (system.GetAppLoader().ReadProgramId(title_id) == Loader::ResultStatus::Success &&
        title_id) {
        _runtime.play_time->SetProgramId(title_id);
        _runtime.play_time->Start();
    }
    system.GPU().ApplyPerProgramSettings(title_id);
    system.GPU().Renderer().Rasterizer()->LoadDefaultDiskResources(
        _runtime.stop_requested, [](auto, int, int, const auto&) {});
    if (_runtime.stop_requested) {
        return nil;
    }
    OnMain(started);
    for (;;) {
        @autoreleasepool {
            std::deque<SessionWork> commands;
            bool paused;
            {
                std::unique_lock lock(_runtime.mutex);
                _runtime.wake.wait(lock, [&] {
                    return _runtime.stop_requested || !_runtime.paused ||
                           !_runtime.commands.empty();
                });
                if (_runtime.stop_requested) {
                    return nil;
                }
                paused = _runtime.paused;
                commands.swap(_runtime.commands);
            }
            for (auto& action : commands) {
                action(system, window);
            }
            if (paused) {
                continue;
            }
            const auto status = system.RunLoop();
            if (status != Core::System::ResultStatus::Success) {
                return ResultMessage(status, system.GetStatusDetails());
            }
        }
    }
}

- (void)stop {
    {
        std::scoped_lock lock(_runtime.mutex);
        _runtime.stop_requested = true;
    }
    _runtime.wake.notify_one();
}

- (void)setPaused:(BOOL)paused {
    {
        std::scoped_lock lock(_runtime.mutex);
        _runtime.paused = paused;
    }
    _runtime.wake.notify_one();
}

- (void)resize:(CGSize)size {
    [self post:[=](Core::System&, MetalWindow& window) { window.Resize(size); }];
}

- (void)setExternalLayer:(CAMetalLayer*)layer size:(CGSize)size {
    [self post:[=](Core::System& system, MetalWindow& window) {
        MetalWindow& external = *window.external_window;
        if (external.Layer() != layer) {
            system.GPU().Renderer().NotifySurfaceChanged(true);
            external.SetLayer(layer);
        }
        if (layer) {
            external.Resize(size);
        }
    }];
}

- (void)setButton:(NSInteger)button pressed:(BOOL)pressed {
    if (button >= 0 && static_cast<size_t>(button) < _runtime.input.buttons.size()) {
        _runtime.input.buttons[button] = pressed;
    }
}

- (void)setStick:(NSInteger)stick x:(float)x y:(float)y {
    std::scoped_lock lock(_runtime.input.mutex);
    if (stick >= 0 && static_cast<size_t>(stick) < _runtime.input.sticks.size()) {
        _runtime.input.sticks[stick] = {x, y};
    }
}

- (void)touch:(CGPoint)position phase:(NSInteger)phase {
    [self post:[=](Core::System&, MetalWindow& window) { window.Touch(position, phase); }];
}

- (void)motion:(NSArray<NSNumber*>*)values {
    if (values.count == 6) {
        std::scoped_lock lock(_runtime.input.mutex);
        _runtime.input.motion = {
            {values[0].floatValue, values[1].floatValue, values[2].floatValue},
            {values[3].floatValue, values[4].floatValue, values[5].floatValue}};
    }
}

- (void)updateLiveSettings:(NSDictionary<NSString*, id>*)values {
    [self post:[=](Core::System& system, MetalWindow& window) {
        if (ApplyIOSLiveSettings(values)) {
            window.Reflow();
            window.external_window->Reflow();
        }
        if (values[@"bg_red"] || values[@"bg_green"] || values[@"bg_blue"]) {
            system.GPU().Renderer().Settings().bg_color_update_requested = true;
        }
    }];
}

- (void)setTurbo:(BOOL)enabled {
    [self post:[=](Core::System&, MetalWindow&) {
        Settings::is_temporary_frame_limit = enabled;
        Settings::temporary_frame_limit = Settings::values.turbo_limit.GetValue();
    }];
}

- (void)setMuted:(BOOL)muted {
    [self post:[=](Core::System&, MetalWindow&) { Settings::values.audio_muted = muted; }];
}

- (void)resetGame {
    [self post:[](Core::System& system, MetalWindow&) { system.RequestReset(); }];
}

- (void)restartWithSettings:(NSDictionary<NSString*, id>*)values {
    [self post:[=](Core::System& system, MetalWindow& window) {
        ApplyIOSSettings(values);
        window.Reflow();
        window.external_window->Reflow();
        system.RequestReset();
    }];
}

- (void)stateSlots:(void (^)(NSDictionary<NSNumber*, NSDate*>*))completion {
    auto reply = std::make_shared<PendingReply>(^{
      completion(@{});
    });
    [self post:[=](Core::System& system, MetalWindow&) {
        u64 title_id{};
        NSMutableDictionary* slots = [NSMutableDictionary dictionary];
        if (system.GetAppLoader().ReadProgramId(title_id) == Loader::ResultStatus::Success) {
            for (const auto& state :
                 Core::ListSaveStates(title_id, system.Movie().GetCurrentMovieID())) {
                slots[@(state.slot)] = [NSDate dateWithTimeIntervalSince1970:state.time];
            }
        }
        reply->Finish();
        OnMain(^{
          completion(slots);
        });
    }];
}

- (void)stateSlot:(NSInteger)slot save:(BOOL)save completion:(LPCompletion)completion {
    if (slot < 0 || slot >= Core::SaveStateSlotCount) {
        Deliver(completion, LPLocalized(@"Choose a valid save-state slot."));
        return;
    }
    auto reply = std::make_shared<PendingReply>(^{
      completion(LPLocalized(@"Emulation has stopped."));
    });
    const auto finish = [reply, completion](NSString* error) {
        reply->Finish();
        Deliver(completion, error);
    };
    [self post:[=](Core::System& system, MetalWindow&) {
        if (system.Kernel().AreAsyncOperationsPending()) {
            finish(LPLocalized(@"A game operation is pending. Resume the game and try again."));
            return;
        }
        try {
            if (save) {
                system.SaveState(static_cast<u32>(slot));
            } else {
                u64 title_id{};
                system.GetAppLoader().ReadProgramId(title_id);
                const auto info = Core::GetSaveStateInfo(
                    title_id, system.Movie().GetCurrentMovieID(), static_cast<u32>(slot));
                if (info.slot != slot) {
                    finish(LPLocalized(@"This slot is empty or invalid."));
                    return;
                }
                if (info.status == Core::SaveStateInfo::ValidationStatus::BuildMismatch) {
                    finish(LPLocalized(@"This state was created by a different Lollipop build."));
                    return;
                }
                system.LoadState(static_cast<u32>(slot));
            }
            finish(nil);
        } catch (const std::exception& error) {
            if (!system.IsPoweredOn()) {
                throw;
            }
            finish(String(error.what()));
        }
    }];
}

- (void)amiibo:(NSString*)path completion:(LPCompletion)completion {
    auto reply = std::make_shared<PendingReply>(^{
      completion(LPLocalized(@"Emulation has stopped."));
    });
    const auto finish = [reply, completion](NSString* error) {
        reply->Finish();
        Deliver(completion, error);
    };
    [self post:[=](Core::System& system, MetalWindow&) {
        auto nfc = system.ServiceManager().GetService<Service::NFC::Module::Interface>("nfc:u");
        if (!nfc) {
            finish(LPLocalized(@"The NFC service is unavailable."));
        } else if (!path) {
            nfc->RemoveAmiibo();
            finish(nil);
        } else {
            finish(nfc->LoadAmiibo(path.UTF8String)
                       ? nil
                       : LPLocalized(@"Lollipop could not read the amiibo."));
        }
    }];
}

- (void)performance:(void (^)(NSDictionary<NSString*, NSNumber*>*))completion {
    auto reply = std::make_shared<PendingReply>(^{
      completion(@{});
    });
    [self post:[=](Core::System& system, MetalWindow&) {
        const auto stats = system.GetAndResetPerfStats();
        task_vm_info_data_t memory{};
        mach_msg_type_number_t count = TASK_VM_INFO_COUNT;
        const auto result = task_info(mach_task_self(), TASK_VM_INFO,
                                      reinterpret_cast<task_info_t>(&memory), &count);
        NSDictionary* values = @{
            @"fps" : @(stats.game_fps),
            @"speed" : @(stats.emulation_speed),
            @"frameTime" : @(stats.time_vblank_interval * 1000),
            @"memory" : @(result == KERN_SUCCESS ? memory.phys_footprint : 0),
            @"available" : @(os_proc_available_memory()),
            @"articTraffic" : @(stats.artic_transmitted)
        };
        reply->Finish();
        OnMain(^{
          completion(values);
        });
    }];
}

- (void)screenshot:(void (^)(NSData*))completion {
    auto reply = std::make_shared<PendingReply>(^{
      completion(nil);
    });
    [self post:[=](Core::System& system, MetalWindow& window) {
        auto& renderer = system.GPU().Renderer();
        if (renderer.IsScreenshotPending()) {
            reply->Finish();
            OnMain(^{
              completion(nil);
            });
            return;
        }
        auto layout = window.GetFramebufferLayout();
        auto pixels = std::make_shared<std::vector<u8>>(layout.width * layout.height * 4);
        renderer.RequestScreenshot(
            pixels->data(),
            [=](bool flip) {
                if (flip) {
                    const size_t stride = layout.width * 4;
                    for (size_t y = 0; y < layout.height / 2; ++y) {
                        auto first = pixels->begin() + y * stride;
                        std::swap_ranges(first, first + stride,
                                         pixels->begin() + (layout.height - y - 1) * stride);
                    }
                }
                NSData* png = EncodeImage(pixels->data(), layout.width, layout.height,
                                          static_cast<CGBitmapInfo>(kCGBitmapByteOrder32Little |
                                                                    kCGImageAlphaNoneSkipFirst));
                reply->Finish();
                OnMain(^{
                  completion(png);
                });
            },
            layout);
    }];
}
@end
