// SPDX-License-Identifier: MIT
// Native Debian File Manager Window (Live Linux Filesystem via kwtty)

#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

@interface UKFileManagerView : UIView

@property (nonatomic, copy, nullable) void (^onOpenPathInTerminal)(NSString *path);

- (void)navigateToPath:(NSString *)path;
- (void)refreshCurrentDirectory;

@end

NS_ASSUME_NONNULL_END
