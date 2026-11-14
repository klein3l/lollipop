// Copyright 2026 Lollipop contributors
// Licensed under GPLv3 or any later version.
// Refer to LICENSE.txt.

#import "LobbyRooms.h"
#import "Localization.h"
#import "LollipopBridge.h"

#include <algorithm>
#include <array>
#include <mutex>
#include <string>
#include <utility>
#include "core/core.h"
#include "core/hle/service/cfg/cfg.h"
#include "network/network.h"

namespace {
std::mutex console_mutex;
std::string console_hash;

class PrivateRoomVerification final : public Network::VerifyUser::Backend {
public:
    explicit PrivateRoomVerification(std::string host_token) : host_token(std::move(host_token)) {}

    Network::VerifyUser::UserData LoadUserData(const std::string&,
                                               const std::string& token) override {
        Network::VerifyUser::UserData user;
        user.moderator = token == host_token;
        return user;
    }

private:
    const std::string host_token;
};

NSString* String(const std::string& value) {
    return [NSString stringWithUTF8String:value.c_str()] ?: @"";
}

NSString* ChatPayload(NSString* sender, NSString* account, NSString* message) {
    NSData* data = [NSJSONSerialization
        dataWithJSONObject:@{@"sender" : sender, @"account" : account, @"message" : message}
                   options:0
                     error:nil];
    return [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
}

NSString* ErrorMessage(Network::RoomMember::Error error) {
    using Error = Network::RoomMember::Error;
    switch (error) {
    case Error::LostConnection:
        return LPLocalized(@"The connection to the room was lost.");
    case Error::HostKicked:
        return LPLocalized(@"The host removed you from the room.");
    case Error::NameCollision:
        return LPLocalized(@"Someone is already using that nickname.");
    case Error::ConsoleIdCollision:
        return LPLocalized(@"Another member has the same console ID.");
    case Error::WrongVersion:
        return LPLocalized(@"This room uses an incompatible multiplayer protocol.");
    case Error::WrongPassword:
        return LPLocalized(@"The room password was rejected.");
    case Error::CouldNotConnect:
        return LPLocalized(@"Could not reach the room. Check its address and port.");
    case Error::RoomIsFull:
        return LPLocalized(@"The room is full.");
    case Error::HostBanned:
        return LPLocalized(@"You are banned from this room.");
    case Error::PermissionDenied:
        return LPLocalized(@"You do not have permission to moderate this room.");
    case Error::NoSuchUser:
        return LPLocalized(@"That member has already left.");
    default:
        return LPLocalized(@"A multiplayer network error occurred.");
    }
}
} // namespace

void RefreshIOSConsoleHash() {
    std::scoped_lock lock(console_mutex);
    console_hash = Service::CFG::GetConsoleIdHash(Core::System::GetInstance());
}

@implementation LPNetplay {
    dispatch_queue_t _networkQueue;
    NSDictionary* _room;
    NSArray<NSString*>* _bans;
    BOOL _initialized;
}

+ (LPNetplay*)shared {
    static LPNetplay* instance;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
      instance = [LPNetplay new];
    });
    return instance;
}

- (instancetype)init {
    if (!(self = [super init])) {
        return nil;
    }
    _networkQueue =
        dispatch_queue_create("io.github.lollipopflac.lollipop.netplay", DISPATCH_QUEUE_SERIAL);
    _room = @{};
    _bans = @[];
    _initialized = Network::Init();
    if (auto member = Network::GetRoomMember().lock()) {
        __weak LPNetplay* weak = self;
        member->BindOnStateChanged([weak](const Network::RoomMember::State& state) {
            const auto current = state;
            dispatch_async(dispatch_get_main_queue(), ^{
              LPNetplay* self = weak;
              if (!self) {
                  return;
              }
              if (current == Network::RoomMember::State::Idle) {
                  self->_room = @{};
                  self->_bans = @[];
                  dispatch_async(self->_networkQueue, ^{
                    const auto member = Network::GetRoomMember().lock();
                    const auto room = Network::GetRoom().lock();
                    if (member && !member->IsConnected() && room &&
                        room->GetState() == Network::Room::State::Open) {
                        room->Destroy();
                    }
                  });
              }
              [self emit:@"state" message:@(Network::GetStateStr(current))];
            });
        });
        member->BindOnRoomInformationChanged([weak](const Network::RoomInformation& info) {
            NSMutableArray* members = [NSMutableArray array];
            if (auto room_member = Network::GetRoomMember().lock()) {
                for (const auto& peer : room_member->GetMemberInformation()) {
                    [members addObject:@{
                        @"nickname" : String(peer.nickname),
                        @"game" : String(peer.game_info.name)
                    }];
                }
            }
            NSDictionary* room = @{
                @"name" : String(info.name),
                @"description" : String(info.description),
                @"members" : members,
                @"capacity" : @(info.member_slots),
                @"port" : @(info.port),
                @"game" : String(info.preferred_game)
            };
            dispatch_async(dispatch_get_main_queue(), ^{
              LPNetplay* self = weak;
              if (self) {
                  self->_room = room;
                  [self emit:@"room" message:@""];
              }
            });
        });
        member->BindOnError([weak](const Network::RoomMember::Error& error) {
            [weak emit:@"error" message:ErrorMessage(error)];
        });
        member->BindOnChatMessageRecieved([weak](const Network::ChatEntry& chat) {
            @autoreleasepool {
                [weak emit:@"chat"
                    message:ChatPayload(String(chat.nickname), String(chat.username),
                                        String(chat.message))];
            }
        });
        member->BindOnStatusMessageReceived([weak](const Network::StatusMessageEntry& status) {
            NSString* format = LPLocalized(@"%@ updated the room");
            switch (status.type) {
            case Network::IdMemberJoin:
                format = LPLocalized(@"%@ joined");
                break;
            case Network::IdMemberLeave:
                format = LPLocalized(@"%@ left");
                break;
            case Network::IdMemberKicked:
                format = LPLocalized(@"%@ was kicked");
                break;
            case Network::IdMemberBanned:
                format = LPLocalized(@"%@ was banned");
                break;
            case Network::IdAddressUnbanned:
                format = LPLocalized(@"%@ was unbanned");
                break;
            default:
                break;
            }
            [weak emit:@"status"
                message:[NSString stringWithFormat:format, String(status.nickname)]];
        });
        member->BindOnBanListReceived([weak](const Network::Room::BanList& list) {
            NSMutableArray* items = [NSMutableArray array];
            for (const auto& username : list.first) {
                [items addObject:String(username)];
            }
            for (const auto& address : list.second) {
                [items addObject:String(address)];
            }
            dispatch_async(dispatch_get_main_queue(), ^{
              LPNetplay* self = weak;
              if (self) {
                  self->_bans = items;
                  [self emit:@"room" message:@""];
              }
            });
        });
    }
    return self;
}

- (void)emit:(NSString*)kind message:(NSString*)message {
    dispatch_async(dispatch_get_main_queue(), ^{
      if (self.onEvent) {
          self.onEvent(kind, message);
      }
    });
}

- (void)join:(NSString*)address
        port:(NSInteger)port
    nickname:(NSString*)nickname
    password:(NSString*)password {
    dispatch_async(_networkQueue, ^{
      [self joinOnQueue:address port:port nickname:nickname password:password token:@""];
    });
}

- (BOOL)joinOnQueue:(NSString*)address
               port:(NSInteger)port
           nickname:(NSString*)nickname
           password:(NSString*)password
              token:(NSString*)token {
    const auto member = Network::GetRoomMember().lock();
    if (!_initialized || !member) {
        [self emit:@"error" message:LPLocalized(@"Multiplayer could not initialize.")];
        return NO;
    }
    if (member->IsConnected()) {
        [self emit:@"error" message:LPLocalized(@"Leave the current room before joining another.")];
        return NO;
    }
    if (nickname.length < 2 || nickname.length > 20 || address.length == 0 || port < 1 ||
        port > 65535) {
        [self emit:@"error"
            message:LPLocalized(@"Enter a nickname, an address, and a port from 1 to 65535.")];
        return NO;
    }
    std::string hash;
    {
        std::scoped_lock lock(console_mutex);
        hash = console_hash;
    }
    member->Join(nickname.UTF8String, hash, address.UTF8String, static_cast<u16>(port), 0,
                 Network::NoPreferredMac, password.UTF8String, token.UTF8String);
    return member->IsConnected();
}

- (void)host:(NSString*)roomName
    nickname:(NSString*)nickname
        port:(NSInteger)port
    password:(NSString*)password
     players:(NSInteger)players
        game:(NSString*)game
     titleID:(uint64_t)titleID {
    dispatch_async(_networkQueue, ^{
      const auto member = Network::GetRoomMember().lock();
      const auto room = Network::GetRoom().lock();
      if (!member || !room || member->IsConnected() ||
          room->GetState() == Network::Room::State::Open) {
          [self emit:@"error" message:LPLocalized(@"Leave the current room before hosting.")];
          return;
      }
      if (roomName.length < 3 || roomName.length > 20 || port < 1 || port > 65535) {
          [self emit:@"error"
              message:LPLocalized(@"Use a room name of 3 to 20 characters and a valid port.")];
          return;
      }
      NSString* hostToken = NSUUID.UUID.UUIDString;
      if (!room->Create(roomName.UTF8String, "", "", static_cast<u16>(port), password.UTF8String,
                        static_cast<u32>(std::clamp<NSInteger>(players, 2, 16)), "",
                        game.UTF8String, titleID,
                        std::make_unique<PrivateRoomVerification>(hostToken.UTF8String))) {
          [self emit:@"error"
              message:LPLocalized(@"Could not host the room. The port may already be in use.")];
          return;
      }
      if (![self joinOnQueue:@"127.0.0.1"
                        port:port
                    nickname:nickname
                    password:password
                       token:hostToken]) {
          room->Destroy();
      }
    });
}

- (void)leave {
    dispatch_async(_networkQueue, ^{
      if (auto member = Network::GetRoomMember().lock(); member && member->IsConnected()) {
          member->Leave();
      }
      if (auto room = Network::GetRoom().lock();
          room && room->GetState() == Network::Room::State::Open) {
          room->Destroy();
      }
    });
}

- (void)send:(NSString*)message {
    dispatch_async(_networkQueue, ^{
      if (auto member = Network::GetRoomMember().lock();
          member && member->IsConnected() && message.length > 0) {
          member->SendChatMessage(message.UTF8String);
          [self emit:@"chat" message:ChatPayload(String(member->GetNickname()), @"", message)];
      }
    });
}

- (void)moderate:(NSString*)memberName action:(NSInteger)action {
    dispatch_async(_networkQueue, ^{
      constexpr std::array actions{Network::IdModKick, Network::IdModBan, Network::IdModUnban,
                                   Network::IdModGetBanList};
      if (auto member = Network::GetRoomMember().lock();
          member && member->GetState() == Network::RoomMember::State::Moderator && action >= 0 &&
          static_cast<size_t>(action) < actions.size()) {
          if (actions[action] == Network::IdModGetBanList) {
              member->RequestBanList();
          } else {
              member->SendModerationRequest(actions[action], memberName.UTF8String);
          }
      }
    });
}

- (void)roomInfo:(void (^)(NSDictionary<NSString*, id>*))completion {
    NSMutableDictionary* snapshot = [_room mutableCopy];
    snapshot[@"bans"] = _bans;
    if (auto member = Network::GetRoomMember().lock()) {
        const auto state = member->GetState();
        snapshot[@"state"] = @(Network::GetStateStr(state));
    }
    completion(snapshot);
}

- (void)rooms:(NSString*)server
         token:(__unused NSString*)token
    completion:(void (^)(NSArray<NSDictionary*>*, NSString*))completion {
#ifdef ENABLE_WEB_SERVICE
    NSURLComponents* components = [NSURLComponents componentsWithString:server];
    if (![components.scheme.lowercaseString isEqualToString:@"https"] || !components.host.length ||
        !components.URL || components.user || components.password || components.query ||
        components.fragment) {
        dispatch_async(dispatch_get_main_queue(), ^{
          completion(@[], LPLocalized(@"Set an HTTPS room list server URL in Network Settings."));
        });
        return;
    }
    NSURL* url = [components.URL URLByAppendingPathComponent:@"lobby"];
    NSMutableURLRequest* request =
        [NSMutableURLRequest requestWithURL:url
                                cachePolicy:NSURLRequestReloadIgnoringLocalCacheData
                            timeoutInterval:30];
    request.HTTPShouldHandleCookies = NO;
    [request setValue:@"application/json" forHTTPHeaderField:@"Accept"];
    [request setValue:@"1" forHTTPHeaderField:@"api-version"];
    // Lobby listing is anonymous. NSURLSession supplies system TLS trust rather
    // than the shared backend's plaintext host/port HTTP constructor.
    NSURLSession* session = [NSURLSession
        sessionWithConfiguration:NSURLSessionConfiguration.ephemeralSessionConfiguration];
    [[session dataTaskWithRequest:request
                completionHandler:^(NSData* data, NSURLResponse* response, NSError* error) {
                  @autoreleasepool {
                      NSString* failure = error.localizedDescription;
                      NSArray* rooms = @[];
                      if (!failure) {
                          NSHTTPURLResponse* http = [response isKindOfClass:NSHTTPURLResponse.class]
                                                        ? (NSHTTPURLResponse*)response
                                                        : nil;
                          if (!http || http.statusCode < 200 || http.statusCode >= 300) {
                              failure = [NSString
                                  stringWithFormat:LPLocalized(@"The lobby returned HTTP %ld."),
                                                   (long)http.statusCode];
                          } else {
                              rooms = ParseIOSLobbyRooms(data, &failure) ?: @[];
                          }
                      }
                      dispatch_async(dispatch_get_main_queue(), ^{
                        completion(rooms, failure);
                      });
                      [session finishTasksAndInvalidate];
                  }
                }] resume];
#else
    dispatch_async(dispatch_get_main_queue(), ^{
      completion(@[], LPLocalized(@"This build has web services disabled."));
    });
#endif
}
@end
