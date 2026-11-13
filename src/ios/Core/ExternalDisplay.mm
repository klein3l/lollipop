// Copyright 2026 Lollipop contributors
// Licensed under GPLv3 or any later version.
// Refer to LICENSE.txt.

#import <UIKit/UIKit.h>
#import "LollipopBridge.h"

@interface LPExternalMetalView : UIView
@end

@implementation LPExternalMetalView {
    CGSize _lastSize;
}

+ (Class)layerClass {
    return CAMetalLayer.class;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    if (!self.window) {
        return;
    }
    const CGFloat scale = self.window.traitCollection.displayScale;
    const CGSize size =
        CGSizeMake(round(self.bounds.size.width * scale), round(self.bounds.size.height * scale));
    if (size.width <= 0 || size.height <= 0 || CGSizeEqualToSize(size, _lastSize)) {
        return;
    }
    _lastSize = size;
    CAMetalLayer* layer = (CAMetalLayer*)self.layer;
    layer.framebufferOnly = NO;
    layer.contentsScale = scale;
    layer.drawableSize = size;
    [LPCore.shared setExternalLayer:layer size:size];
}
@end

@interface LPExternalScene : UIResponder <UIWindowSceneDelegate>
@property(nonatomic, strong, nullable) UIWindow* window;
@property(nonatomic, weak, nullable) UIWindowScene* scene;
- (void)updateWindow;
@end

namespace {
BOOL legacyDisplayEnabled = NO;
NSHashTable<LPExternalScene*>* LegacyScenes() {
    static NSHashTable<LPExternalScene*>* scenes;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
      scenes = [NSHashTable weakObjectsHashTable];
    });
    return scenes;
}
} // namespace

@implementation LPExternalScene
- (void)scene:(UIScene*)scene
    willConnectToSession:(UISceneSession*)session
                 options:(UISceneConnectionOptions*)options {
    if (![scene isKindOfClass:UIWindowScene.class]) {
        return;
    }
    self.scene = (UIWindowScene*)scene;
    [LegacyScenes() addObject:self];
    [self updateWindow];
}

- (void)updateWindow {
    BOOL enabled = legacyDisplayEnabled;
#if __IPHONE_OS_VERSION_MAX_ALLOWED >= 270000
    if (@available(iOS 27.0, *)) {
        enabled = YES; // The scene accessory controls this scene's lifetime.
    }
#endif
    if (!enabled || !self.scene) {
        if (self.window) {
            [LPCore.shared setExternalLayer:nil size:CGSizeZero];
            self.window.hidden = YES;
            self.window = nil;
        }
        return;
    }
    if (self.window) {
        return;
    }
    UIViewController* viewController = [UIViewController new];
    LPExternalMetalView* surface = [LPExternalMetalView new];
    surface.backgroundColor = UIColor.blackColor;
    viewController.view = surface;
    self.window = [[UIWindow alloc] initWithWindowScene:self.scene];
    self.window.rootViewController = viewController;
    self.window.hidden = NO;
}

- (void)sceneDidDisconnect:(UIScene*)scene {
    if (self.window) {
        [LPCore.shared setExternalLayer:nil size:CGSizeZero];
    }
    self.window = nil;
    self.scene = nil;
    [LegacyScenes() removeObject:self];
}
@end

@implementation LPExternalDisplayController {
#if __IPHONE_OS_VERSION_MAX_ALLOWED >= 270000
    UISceneAccessoryRegistration* _registration API_AVAILABLE(ios(27.0));
#endif
}

+ (BOOL)supportsSeparateDisplay {
    return YES;
}

- (void)loadView {
    self.view = [UIView new];
    self.view.userInteractionEnabled = NO;
}

- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    [self updateRegistration];
}

- (void)setExternalDisplayEnabled:(BOOL)enabled {
    _externalDisplayEnabled = enabled;
    [self updateRegistration];
}

- (void)updateRegistration {
#if __IPHONE_OS_VERSION_MAX_ALLOWED >= 270000
    if (@available(iOS 27.0, *)) {
        if (!_externalDisplayEnabled && _registration) {
            [self unregisterSceneAccessory:_registration];
            _registration = nil;
        } else if (_externalDisplayEnabled && !_registration && self.viewIfLoaded.window) {
            UISceneConfiguration* configuration = [[UISceneConfiguration alloc]
                initWithName:@"Lollipop External Display"
                 sessionRole:UIWindowSceneSessionRoleExternalDisplayNonInteractive];
            configuration.sceneClass = UIWindowScene.class;
            configuration.delegateClass = LPExternalScene.class;
            _registration =
                [self registerSceneAccessory:
                          [UISceneAccessory
                              externalNonInteractiveSceneAccessoryWithConfiguration:configuration]];
            _registration.enabled = YES;
        }
        return;
    }
#endif
    // iOS 26 connects the declared external scene automatically. Providing no
    // window leaves system mirroring available while separate output is disabled.
    legacyDisplayEnabled = _externalDisplayEnabled;
    for (LPExternalScene* scene in LegacyScenes().allObjects) {
        [scene updateWindow];
    }
}
@end
