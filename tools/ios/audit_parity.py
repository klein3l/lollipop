#!/usr/bin/env python3
"""Fail CI when an Android core setting has no deliberate iOS mapping or policy."""
import json
import re
from pathlib import Path

root = Path(__file__).resolve().parents[2]
android = (root / "src/android/app/src/main/jni/config.cpp").read_text()
catalog = (root / "src/ios/Core/SettingsCatalog.inc").read_text()
android_fields = set(re.findall(r"Settings::values\.([a-zA-Z0-9_]+)", android))
ios_fields = set(re.findall(r"IOS_SETTING\([^,]+,\s*(\w+)", catalog))
native = {
    "camera_name": "Camera source controls",
    "camera_config": "Camera image and front/back source controls",
    "camera_flip": "Camera flip controls",
    "current_input_profile": "Game Controller mapping, sticks, touch, motion, and hotkey settings",
    "lle_modules": "System Services toggles",
    "record_frame_times": "Performance Overlay controls",
}
policy = {
    "graphics_api": "Vulkan through Metal; iOS has no selectable GPU driver",
    "use_gles": "OpenGL ES is not used",
    "use_cpu_jit": "Excluded from the iOS binary",
    "use_shader_jit": "Excluded from the iOS binary",
    "use_fastinterp": "Always enabled",
}
unmapped = android_fields - ios_fields - native.keys() - policy.keys()
if unmapped:
    raise SystemExit("Unmapped Android fields: " + ", ".join(sorted(unmapped)))
print(json.dumps({
    "android_fields_reviewed": len(android_fields),
    "shared_catalog_fields": sorted(android_fields & ios_fields),
    "native_mappings": native,
    "platform_policies": policy,
}, indent=2))
