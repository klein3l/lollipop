// Copyright 2026 Lollipop contributors
// Licensed under GPLv3 or any later version.
// Refer to LICENSE.txt.

#pragma once

#import <Foundation/Foundation.h>

// Keep protocol identifiers, paths, and stored settings in their original form.
// Only call this for text presented to the user; missing translations use English.
static inline NSString* LPLocalized(NSString* key) {
    return [NSBundle.mainBundle localizedStringForKey:key value:key table:@"Localizable"];
}
