#!/usr/bin/env python3
"""Validate and package an interpreter-only Lollipop iOS bundle."""
import argparse
import plistlib
import shutil
import subprocess
import tempfile
from pathlib import Path


def run(*args):
    return subprocess.check_output([str(arg) for arg in args], text=True, stderr=subprocess.STDOUT)


def validate(app, sdk, channel, version):
    info = plistlib.loads((app / "Info.plist").read_bytes())
    expected_name = "Lollipop Nightly" if channel == "nightly" else "Lollipop"
    assert info["CFBundleDisplayName"] == expected_name
    assert info["CFBundleShortVersionString"] == version
    assert info["CFBundleExecutable"] == "Lollipop"
    assert info["UIDeviceFamily"] == [1, 2]
    assert info["CFBundleIdentifier"].endswith(".nightly") == (channel == "nightly")
    assert info["LollipopChannel"] == channel
    assert not info.get("NSAppTransportSecurity", {}).get("NSAllowsArbitraryLoads", False)
    for key in ["NSCameraUsageDescription", "NSMicrophoneUsageDescription", "NSLocalNetworkUsageDescription"]:
        assert info[key]
    for name in ["Assets.car", "azahar.png", "LICENSE.txt", "ThirdPartyNotices.txt", "Privacy.txt", "PrivacyInfo.xcprivacy",
                 "en.lproj/Localizable.strings", "en.lproj/InfoPlist.strings"]:
        assert (app / name).stat().st_size > 0, name
    original_logo = Path(__file__).resolve().parents[2] / "dist/azahar.png"
    assert (app / "azahar.png").read_bytes() == original_logo.read_bytes(), "Expected the original Azahar artwork"
    privacy = plistlib.loads((app / "PrivacyInfo.xcprivacy").read_bytes())
    assert privacy["NSPrivacyTracking"] is False
    reasons = {item["NSPrivacyAccessedAPIType"] for item in privacy["NSPrivacyAccessedAPITypes"]}
    assert len(reasons) == 4
    executable = app / "Lollipop"
    run("xcrun", "lipo", "-verify_arch", "arm64", executable)
    expected_platform = "IOSSIMULATOR" if sdk == "iphonesimulator" else "IOS"
    assert f"platform {expected_platform}" in run("xcrun", "vtool", "-show-build", executable)
    libraries = run("xcrun", "otool", "-L", executable)
    assert not any(line.strip().startswith(("/Users/", "/opt/homebrew/")) for line in libraries.splitlines()[1:])
    symbols = run("xcrun", "nm", "-m", executable)
    for forbidden in ["_ptrace", "_task_for_pid", "_csops", "_MGCopyAnswer", "_pthread_jit_write_protect_np",
                      "ARM_Dynarmic", "DynarmicExclusiveMonitor", "JitEngine", "GDBStub", "RPC6Server",
                      "default_keys_enc"]:
        assert forbidden not in symbols, f"Forbidden native symbol: {forbidden}"
    return info


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("app", type=Path)
    parser.add_argument("--sdk", choices=["iphoneos", "iphonesimulator"], required=True)
    parser.add_argument("--channel", choices=["stable", "nightly"], required=True)
    parser.add_argument("--version", required=True)
    parser.add_argument("--output", type=Path, required=True)
    args = parser.parse_args()
    validate(args.app, args.sdk, args.channel, args.version)
    args.output.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory() as temp:
        stage = Path(temp)
        simulator = args.sdk == "iphonesimulator"
        parent = stage if simulator else stage / "Payload"
        app = parent / "Lollipop.app"
        shutil.copytree(args.app, app)
        (app / "lollipop.png").unlink(missing_ok=True)
        (app / "Privacy.md").unlink(missing_ok=True)
        (app / "AppIconInfo.plist").unlink(missing_ok=True)
        if simulator:
            run("codesign", "--force", "--sign", "-", app)
            run("codesign", "--verify", "--strict", app)
        elif (app / "_CodeSignature").exists():
            raise RuntimeError("Expected an unsigned device build")
        name = f"Lollipop-{args.channel}-{args.version}-{'Simulator.zip' if simulator else 'Unsigned.ipa'}"
        archive = args.output / name
        run("ditto", "-c", "-k", "--norsrc", "--keepParent", app if simulator else parent, archive)
        run("unzip", "-tq", archive)
        print(f"Verified and packaged {archive}")


if __name__ == "__main__":
    main()
