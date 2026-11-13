// Copyright 2026 Lollipop contributors
// Licensed under GPLv3 or any later version.
// Refer to LICENSE.txt.

#import <Foundation/Foundation.h>

NSArray<NSDictionary<NSString*, id>*>* IOSSettingsCatalog();
void ApplyIOSSettings(NSDictionary<NSString*, id>* values);
bool ApplyIOSLiveSettings(NSDictionary<NSString*, id>* values);
