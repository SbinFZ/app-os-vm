// SPDX-License-Identifier: MIT
// Multi-Tab Native Debian Terminal View (hvc0 Console + kwtty Vsock PTYs)

#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

@interface UKTerminalView : UIView

@property (nonatomic, copy, nullable) void (^onTitleChanged)(NSString *title);
@property (nonatomic, copy, nullable) void (^onRequestOpenDisplay)(void);

- (void)appendConsoleOutput:(NSData *)data;
- (void)appendPtyOutput:(NSData *)data forSession:(uint32_t)sessionId;
- (void)handlePtyClosed:(uint32_t)sessionId exitCode:(int)code;

/// Open a new kwtty PTY tab and optionally run a command in it
- (void)openNewTabWithCommand:(nullable NSString *)command title:(nullable NSString *)title;

/// Run a command in the currently active tab
- (void)runCommandInActiveTab:(NSString *)command;

@end

NS_ASSUME_NONNULL_END
