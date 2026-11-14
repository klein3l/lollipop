// Copyright 2026 Lollipop contributors
// Licensed under GPLv3 or any later version.
// Refer to LICENSE.txt.

#import <UIKit/UIKit.h>

#include <algorithm>
#include <atomic>
#include <chrono>
#include <thread>
#import "Localization.h"
#include "common/string_util.h"
#include "core/core.h"
#include "core/frontend/applets/mii_selector.h"
#include "core/frontend/applets/swkbd.h"

namespace {
NSString* String(const std::string& value) {
    return [NSString stringWithUTF8String:value.c_str()] ?: @"";
}

UIViewController* Presenter() {
    for (UIScene* scene in UIApplication.sharedApplication.connectedScenes) {
        if (![scene isKindOfClass:UIWindowScene.class] ||
            scene.activationState == UISceneActivationStateUnattached) {
            continue;
        }
        UIWindow* window = [(UIWindowScene*)scene keyWindow];
        if (!window.isKeyWindow) {
            continue;
        }
        UIViewController* current = window.rootViewController;
        while (current.presentedViewController) {
            current = current.presentedViewController;
        }
        return current;
    }
    return nil;
}

class Keyboard final : public Frontend::SoftwareKeyboard {
public:
    explicit Keyboard(const std::atomic_bool& stopped) : stopped(stopped) {}
    void Execute(const Frontend::KeyboardConfig& request) override {
        SoftwareKeyboard::Execute(request);
        const auto config = request;
        const auto* stop = &stopped;
        auto done = dispatch_semaphore_create(0);
        __block UIAlertController* presented = nil;
        __block NSString* text = @"";
        __block u8 selected = 0;
        __block BOOL offered = NO;
        const auto show = ^(NSString* message, NSString* initial) {
          if (stop->load()) {
              dispatch_semaphore_signal(done);
              return;
          }
          UIViewController* presenter = Presenter();
          if (!presenter) {
              dispatch_semaphore_signal(done);
              return;
          }
          auto alert =
              [UIAlertController alertControllerWithTitle:LPLocalized(@"Nintendo 3DS Keyboard")
                                                  message:message
                                           preferredStyle:UIAlertControllerStyleAlert];
          [alert addTextFieldWithConfigurationHandler:^(UITextField* field) {
            field.placeholder = String(config.hint_text);
            field.text = initial;
            switch (config.type) {
            case Frontend::KeyboardType::NumPad:
                field.keyboardType = UIKeyboardTypeNumberPad;
                break;
            case Frontend::KeyboardType::QWERTY:
            case Frontend::KeyboardType::Western:
                field.keyboardType = UIKeyboardTypeASCIICapable;
                break;
            default:
                field.keyboardType = UIKeyboardTypeDefault;
                break;
            }
          }];
          NSArray<NSString*>* labels;
          switch (config.button_config) {
          case Frontend::ButtonConfig::Dual:
              labels = @[ LPLocalized(@"Cancel"), LPLocalized(@"OK") ];
              break;
          case Frontend::ButtonConfig::Triple:
              labels = @[ LPLocalized(@"Cancel"), LPLocalized(@"I Forgot"), LPLocalized(@"OK") ];
              break;
          default:
              labels = @[ LPLocalized(@"OK") ];
              break;
          }
          for (NSUInteger i = 0; i < labels.count; ++i) {
              NSString* label = labels[i];
              if (i < config.button_text.size() && !config.button_text[i].empty()) {
                  label = String(config.button_text[i]);
              }
              UIAlertActionStyle style = (i == 0 && labels.count > 1) ? UIAlertActionStyleCancel
                                                                      : UIAlertActionStyleDefault;
              [alert addAction:[UIAlertAction actionWithTitle:label
                                                        style:style
                                                      handler:^(__unused UIAlertAction* action) {
                                                        text = alert.textFields.firstObject.text
                                                                   ?: @"";
                                                        selected = static_cast<u8>(i);
                                                        offered = YES;
                                                        dispatch_semaphore_signal(done);
                                                      }]];
          }
          presented = alert;
          [presenter presentViewController:alert animated:YES completion:nil];
        };

        NSString* message = String(request.hint_text);
        NSString* initial = @"";
        for (;;) {
            dispatch_async(dispatch_get_main_queue(), ^{
              show(message, initial);
            });
            while (dispatch_semaphore_wait(done,
                                           dispatch_time(DISPATCH_TIME_NOW, 100 * NSEC_PER_MSEC))) {
                if (stopped.load()) {
                    dispatch_async(dispatch_get_main_queue(), ^{
                      [presented dismissViewControllerAnimated:NO completion:nil];
                    });
                    data_ready = true;
                    data = {};
                    return;
                }
            }
            if (!offered) {
                data_ready = true;
                data = {};
                return;
            }
            if (Finalize(text.UTF8String, selected) == Frontend::ValidationError::None) {
                return;
            }
            offered = NO;
            initial = text;
            message =
                [NSString stringWithFormat:LPLocalized(@"Enter valid text up to %u characters."),
                                           request.max_text_length];
            // Let the previous alert finish dismissing before presenting validation feedback.
            std::this_thread::sleep_for(std::chrono::milliseconds(350));
        }
    }

    void ShowError(const std::string& error) override {
        NSString* message = String(error);
        dispatch_async(dispatch_get_main_queue(), ^{
          auto alert =
              [UIAlertController alertControllerWithTitle:LPLocalized(@"Nintendo 3DS Keyboard")
                                                  message:message
                                           preferredStyle:UIAlertControllerStyleAlert];
          [alert addAction:[UIAlertAction actionWithTitle:LPLocalized(@"OK")
                                                    style:UIAlertActionStyleDefault
                                                  handler:nil]];
          [Presenter() presentViewController:alert animated:YES completion:nil];
        });
    }

private:
    const std::atomic_bool& stopped;
};

class MiiPicker final : public Frontend::MiiSelector {
public:
    explicit MiiPicker(const std::atomic_bool& stopped) : stopped(stopped) {}
    void Setup(const Frontend::MiiSelectorConfig& request) override {
        MiiSelector::Setup(request);
        const auto config = request;
        auto miis = Frontend::LoadMiis();
        NSMutableArray<NSString*>* names =
            [NSMutableArray arrayWithObject:LPLocalized(@"Standard Mii")];
        for (const auto& mii : miis) {
            [names addObject:String(Common::UTF16BufferToUTF8(mii.mii_name))];
        }
        auto done = dispatch_semaphore_create(0);
        const auto* stop = &stopped;
        __block UIAlertController* presented = nil;
        __block NSInteger selected =
            std::min<NSUInteger>(request.initially_selected_mii_index, names.count - 1);
        dispatch_async(dispatch_get_main_queue(), ^{
          if (stop->load()) {
              dispatch_semaphore_signal(done);
              return;
          }
          UIViewController* presenter = Presenter();
          if (!presenter) {
              dispatch_semaphore_signal(done);
              return;
          }
          auto alert = [UIAlertController alertControllerWithTitle:String(config.title)
                                                           message:nil
                                                    preferredStyle:UIAlertControllerStyleAlert];
          for (NSUInteger i = 0; i < names.count; ++i) {
              [alert addAction:[UIAlertAction actionWithTitle:names[i]
                                                        style:UIAlertActionStyleDefault
                                                      handler:^(__unused UIAlertAction* action) {
                                                        selected = i;
                                                        dispatch_semaphore_signal(done);
                                                      }]];
          }
          if (config.enable_cancel_button) {
              [alert addAction:[UIAlertAction actionWithTitle:LPLocalized(@"Cancel")
                                                        style:UIAlertActionStyleCancel
                                                      handler:^(__unused UIAlertAction* action) {
                                                        selected = -1;
                                                        dispatch_semaphore_signal(done);
                                                      }]];
          }
          presented = alert;
          [presenter presentViewController:alert animated:YES completion:nil];
        });
        while (
            dispatch_semaphore_wait(done, dispatch_time(DISPATCH_TIME_NOW, 100 * NSEC_PER_MSEC))) {
            if (stopped.load()) {
                dispatch_async(dispatch_get_main_queue(), ^{
                  [presented dismissViewControllerAnimated:NO completion:nil];
                });
                Finalize(1, {});
                return;
            }
        }
        if (selected < 0) {
            Finalize(1, {});
        } else if (selected == 0) {
            Finalize(0, HLE::Applets::MiiSelector::GetStandardMiiResult().selected_mii_data);
        } else {
            Finalize(0, miis.at(static_cast<size_t>(selected - 1)));
        }
    }

private:
    const std::atomic_bool& stopped;
};
} // namespace

void RegisterIOSApplets(Core::System& system, const std::atomic_bool& stop_requested) {
    system.RegisterSoftwareKeyboard(std::make_shared<Keyboard>(stop_requested));
    system.RegisterMiiSelector(std::make_shared<MiiPicker>(stop_requested));
}
