// Copyright 2026 Lollipop contributors
// Licensed under GPLv3 or any later version.
// Refer to LICENSE.txt.

#include <cstdlib>
#include <iostream>
#import <Foundation/Foundation.h>
#import "LobbyRooms.h"

void Check(bool result) {
    if (!result)
        std::exit(1);
}

int main() {
    @autoreleasepool {
        NSString* failure = nil;
        NSDictionary* room = @{
            @"id" : @"room-id",
            @"name" : @"Test Room",
            @"address" : @"127.0.0.1",
            @"port" : @24872,
            @"maxPlayers" : @8,
            @"hasPassword" : @YES,
            @"players" : @[ @{} ],
            @"description" : NSNull.null,
            @"preferredGameName" : @"Synthetic"
        };
        NSData* data = [NSJSONSerialization dataWithJSONObject:@{
            @"rooms" : @[ room, NSNull.null ]
        }
                                                       options:0
                                                         error:nil];
        NSArray* rooms = ParseIOSLobbyRooms(data, &failure);
        Check(rooms.count == 1 && !failure);
        Check([rooms[0][@"id"] isEqual:@"room-id"] && [rooms[0][@"players"] isEqual:@1]);
        Check([rooms[0][@"description"] isEqual:@""] && [rooms[0][@"password"] boolValue]);
        NSMutableDictionary* invalid = [room mutableCopy];
        invalid[@"port"] = @65536;
        data = [NSJSONSerialization dataWithJSONObject:@{
            @"rooms" : @[ invalid ]
        }
                                               options:0
                                                 error:nil];
        Check(ParseIOSLobbyRooms(data, &failure).count == 0 && !failure);
        data = [@"{broken" dataUsingEncoding:NSUTF8StringEncoding];
        Check(!ParseIOSLobbyRooms(data, &failure) && failure.length);
        data = [@"{\"rooms\":{}}" dataUsingEncoding:NSUTF8StringEncoding];
        Check(!ParseIOSLobbyRooms(data, &failure) && failure.length);
        Check(!ParseIOSLobbyRooms([NSMutableData dataWithLength:5 * 1024 * 1024 + 1], &failure));
        std::cout << "PASS: lobby JSON schema, optional values, invalid ports, malformed and "
                     "oversized responses\n";
    }
}
