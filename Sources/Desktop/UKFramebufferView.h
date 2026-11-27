// SPDX-License-Identifier: MIT
// Live Linux /dev/fb0 (kwfb) + Evdev Input (kwinput) Display Window

#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

@interface UKFramebufferView : UIView

@property (nonatomic, copy, nullable) void (^onLaunchGraphicalApp)(NSString *command);

- (void)updateFramebufferMode:(CGSize)size attached:(BOOL)attached;
- (void)updateInputStateKeyboard:(BOOL)kbOpen mouse:(BOOL)mouseOpen tablet:(BOOL)tabletOpen;

@end

NS_ASSUME_NONNULL_END
