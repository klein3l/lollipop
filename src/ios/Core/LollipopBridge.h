// Copyright 2026 Lollipop contributors
// Licensed under GPLv3 or any later version.
// Refer to LICENSE.txt.

#import <Foundation/Foundation.h>
#import <QuartzCore/CAMetalLayer.h>
#import <UIKit/UIViewController.h>

NS_ASSUME_NONNULL_BEGIN

@interface LPGame : NSObject
@property(nonatomic, readonly) NSString* path;
@property(nonatomic, readonly) NSString* title;
@property(nonatomic, readonly) NSString* publisher;
@property(nonatomic, readonly) NSString* format;
@property(nonatomic, readonly) NSString* regions;
@property(nonatomic, readonly) uint64_t titleID;
@property(nonatomic, readonly) NSInteger media;
@property(nonatomic, readonly) BOOL cartridge;
@property(nonatomic, readonly) BOOL compressed;
@property(nonatomic, readonly) NSTimeInterval playTime;
@property(nonatomic, readonly, nullable) NSData* icon;
@end

typedef void (^LPCompletion)(NSString* _Nullable failure);
typedef void (^LPProgress)(double progress);

@interface LPCore : NSObject
@property(class, nonatomic, readonly) LPCore* shared;
@property(nonatomic, readonly) NSURL* dataDirectory;
@property(nonatomic, readonly) NSURL* logFile;
@property(nonatomic, readonly) NSString* version;

- (NSArray<NSDictionary<NSString*, id>*>*)settingsCatalog;
- (void)scan:(NSArray<NSString*>*)paths completion:(void (^)(NSArray<LPGame*>*))completion;
- (void)install:(NSString*)path
       compress:(BOOL)compress
       progress:(LPProgress)progress
     completion:(LPCompletion)completion;
- (void)convert:(NSString*)path
             to:(NSString*)destination
     decompress:(BOOL)decompress
       progress:(LPProgress)progress
     completion:(LPCompletion)completion;
- (void)uninstall:(uint64_t)titleID media:(NSInteger)media completion:(LPCompletion)completion;
- (NSString*)homeMenuPath:(NSInteger)region;
- (void)systemStatus:(void (^)(BOOL, BOOL))completion;
- (void)consoleProfile:(void (^)(NSDictionary<NSString*, id>*))completion;
- (void)saveConsoleProfile:(NSDictionary<NSString*, id>*)profile
                completion:(LPCompletion)completion;
- (void)regenerateConsoleIdentity:(BOOL)mac completion:(LPCompletion)completion;
- (void)removeSystemFiles:(BOOL)new3DS completion:(LPCompletion)completion;
- (void)unlinkConsole:(LPCompletion)completion;
- (NSDictionary<NSString*, NSString*>*)foldersForGame:(LPGame*)game;
- (void)clearShaderCache:(uint64_t)titleID completion:(LPCompletion)completion;
- (void)cheats:(uint64_t)titleID completion:(void (^)(NSArray<NSDictionary*>*))completion;
- (void)editCheat:(uint64_t)titleID
            index:(NSInteger)index
             name:(NSString*)name
             code:(NSString*)code
            notes:(NSString*)notes
          enabled:(BOOL)enabled
           remove:(BOOL)remove
       completion:(LPCompletion)completion;

- (BOOL)launch:(NSString*)path
     cartridge:(nullable NSString*)cartridge
         layer:(CAMetalLayer*)layer
          size:(CGSize)size
      settings:(NSDictionary<NSString*, id>*)settings
       started:(dispatch_block_t)started
      finished:(LPCompletion)finished;
- (void)stop;
- (void)setPaused:(BOOL)paused;
- (void)resize:(CGSize)size;
- (void)setExternalLayer:(nullable CAMetalLayer*)layer size:(CGSize)size;
- (void)setButton:(NSInteger)button pressed:(BOOL)pressed;
- (void)setStick:(NSInteger)stick x:(float)x y:(float)y;
- (void)touch:(CGPoint)position phase:(NSInteger)phase;
- (void)motion:(NSArray<NSNumber*>*)values;
- (void)updateLiveSettings:(NSDictionary<NSString*, id>*)values;
- (void)setTurbo:(BOOL)enabled;
- (void)setMuted:(BOOL)muted;
- (void)resetGame;
- (void)restartWithSettings:(NSDictionary<NSString*, id>*)values;
- (void)stateSlots:(void (^)(NSDictionary<NSNumber*, NSDate*>*))completion;
- (void)stateSlot:(NSInteger)slot save:(BOOL)save completion:(LPCompletion)completion;
- (void)amiibo:(nullable NSString*)path completion:(LPCompletion)completion;
- (void)performance:(void (^)(NSDictionary<NSString*, NSNumber*>*))completion;
- (void)screenshot:(void (^)(NSData* _Nullable))completion;
@end

@interface LPNetplay : NSObject
@property(class, nonatomic, readonly) LPNetplay* shared;
@property(nonatomic, copy, nullable) void (^onEvent)(NSString* kind, NSString* message);
- (void)join:(NSString*)address
        port:(NSInteger)port
    nickname:(NSString*)nickname
    password:(NSString*)password;
- (void)host:(NSString*)room
    nickname:(NSString*)nickname
        port:(NSInteger)port
    password:(NSString*)password
     players:(NSInteger)players
        game:(NSString*)game
     titleID:(uint64_t)titleID;
- (void)leave;
- (void)send:(NSString*)message;
- (void)moderate:(NSString*)member action:(NSInteger)action;
- (void)roomInfo:(void (^)(NSDictionary<NSString*, id>*))completion;
- (void)rooms:(NSString*)server
         token:(NSString*)token
    completion:(void (^)(NSArray<NSDictionary*>*, NSString* _Nullable))completion;
@end

@interface LPExternalDisplayController : UIViewController
@property(class, nonatomic, readonly) BOOL supportsSeparateDisplay;
@property(nonatomic) BOOL externalDisplayEnabled;
@end

NS_ASSUME_NONNULL_END
