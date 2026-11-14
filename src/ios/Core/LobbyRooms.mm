// Copyright 2026 Lollipop contributors
// Licensed under GPLv3 or any later version.
// Refer to LICENSE.txt.

#include <cmath>
#import "LobbyRooms.h"
#import "Localization.h"

namespace {
NSString* Text(id value) {
    return [value isKindOfClass:NSString.class] ? value : @"";
}
} // namespace

NSArray<NSDictionary<NSString*, id>*>* ParseIOSLobbyRooms(NSData* data, NSString** failure) {
    if (!data || data.length > 5 * 1024 * 1024) {
        if (failure)
            *failure = LPLocalized(@"The lobby response is empty or too large.");
        return nil;
    }
    NSError* error = nil;
    id json = [NSJSONSerialization JSONObjectWithData:data options:0 error:&error];
    if (![json isKindOfClass:NSDictionary.class] || ![json[@"rooms"] isKindOfClass:NSArray.class]) {
        if (failure)
            *failure = LPLocalized(@"The server did not return a valid room list.");
        return nil;
    }
    NSMutableArray* rooms = [NSMutableArray array];
    for (id item in json[@"rooms"]) {
        if (![item isKindOfClass:NSDictionary.class])
            continue;
        NSString* name = Text(item[@"name"]);
        NSString* address = Text(item[@"address"]);
        id port = item[@"port"];
        if (!name.length || !address.length || ![port isKindOfClass:NSNumber.class])
            continue;
        const double number = [port doubleValue];
        if (!std::isfinite(number) || number != std::floor(number) || number < 1 || number > 65535)
            continue;
        id capacity = item[@"maxPlayers"];
        id players = item[@"players"];
        id password = item[@"hasPassword"];
        NSString* identifier = Text(item[@"id"]);
        if (!identifier.length)
            identifier = [NSString stringWithFormat:@"%@:%d/%@", address, [port intValue], name];
        [rooms addObject:@{
            @"name" : name,
            @"address" : address,
            @"port" : @([port intValue]),
            @"id" : identifier,
            @"description" : Text(item[@"description"]),
            @"game" : Text(item[@"preferredGameName"]),
            @"password" : @([password isKindOfClass:NSNumber.class] && [password boolValue]),
            @"players" : @([players isKindOfClass:NSArray.class] ? [players count] : 0),
            @"capacity" :
                @([capacity isKindOfClass:NSNumber.class] ? MAX(0, [capacity integerValue]) : 0)
        }];
    }
    if (failure)
        *failure = nil;
    return rooms;
}
