#include <cstdlib>
#include <filesystem>
#include <fstream>
#include <iostream>
#include <string>
#include "common/file_derived.h"
#include "common/file_util.h"
#include "common/logging/backend.h"
#include "common/settings.h"
#include "core/hle/service/am/am.h"
#include "core/hle/service/fs/archive.h"
#include "core/loader/loader.h"

using Service::AM::InstallStatus;
void check(bool condition, const char* message) {
    if (!condition) {
        std::cerr << "FAIL: " << message << '\n';
        std::exit(1);
    }
    std::cout << "PASS: " << message << '\n';
}

int main(int argc, char** argv) {
    if (argc != 2)
        return 2;
    const std::string folder = argv[1];
    FileUtil::SetUserPath(folder + "/userdata/");
    Common::Log::Initialize("install-check.log");
    Common::Log::Start();
    check(Loader::GuessFromExtension(".3DS") == Loader::FileType::CCI,
          "uppercase .3DS resolves to cartridge");
    const auto cartridge = Loader::GetLoader(folder + "/cartridge.3DS");
    check(cartridge && cartridge->GetFileType() == Loader::FileType::CCI,
          "uppercase .3DS cartridge opens through the loader");
    check(Loader::GuessFromExtension(".z3dsx") == Loader::FileType::THREEDSX,
          "compressed 3DSX resolves");
    check(Service::AM::InstallCIA(folder + "/invalid-ticket.cia", {}) ==
              InstallStatus::ErrorInvalid,
          "out-of-bounds ticket rejected");

    constexpr u64 id = 0x0004000000CAFE00ULL;
    std::size_t written = 0;
    check(Service::AM::InstallCIA(folder + "/valid.cia",
                                  [&](std::size_t done, std::size_t total) {
                                      check(done > written && done <= total,
                                            "install progress advances within bounds");
                                      written = done;
                                  }) == InstallStatus::Success,
          "complete synthetic CIA installed");
    check(written == FileUtil::GetSize(folder + "/valid.cia"),
          "install progress reaches file size");
    const auto installed = Service::AM::GetTitleContentPath(Service::FS::MediaType::SDMC, id);
    std::string before, after;
    FileUtil::ReadFileToString(true, installed, before);
    check(before.size() == 0x10000, "installed main content has expected size");
    const auto bad_metadata = std::filesystem::path(installed).parent_path() / "invalid-name.tmd";
    std::ofstream(bad_metadata).put('x');
    check(Service::AM::GetTitleContentPath(Service::FS::MediaType::SDMC, id) == installed,
          "unrelated malformed metadata filename is ignored");
    check(Service::AM::InstallCIA(folder + "/truncated.cia", {}) == InstallStatus::ErrorInvalid,
          "truncated replacement rejected");
    FileUtil::ReadFileToString(true, installed, after);
    check(before == after, "truncated replacement leaves installed content intact");
    Settings::values.compress_cia_installs = true;
    check(Service::AM::InstallCIA(folder + "/valid.cia", {}) == InstallStatus::Success,
          "complete CIA also installs with compression enabled");
    auto output = std::make_unique<FileUtil::IOFile>(installed, "rb");
    check(FileUtil::Z3DSReadIOFile::GetUnderlyingFileMagic(output.get()).has_value(),
          "compressed content is identifiable");
    FileUtil::Z3DSReadIOFile compressed(std::move(output));
    check(compressed.IsOpen() && compressed.GetSize() == before.size(),
          "compressed content stream is finalized and readable");
    check(Service::AM::InstallCIA(folder + "/valid.bcia", {}) == InstallStatus::Success,
          "bundled synthetic CIA installs through the validated import path");
    Common::Log::Stop();
}
