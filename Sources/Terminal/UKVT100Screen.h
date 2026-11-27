// SPDX-License-Identifier: MIT
// VT100 / xterm-256color Terminal Screen Buffer for Debian Terminal Windows

#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

@interface UKVT100Screen : NSObject

@property (nonatomic, readonly) NSInteger rows;
@property (nonatomic, readonly) NSInteger cols;
@property (nonatomic, readonly) NSInteger cursorRow;
@property (nonatomic, readonly) NSInteger cursorCol;
@property (nonatomic, readonly, copy) NSString *windowTitle;

- (instancetype)initWithRows:(NSInteger)rows cols:(NSInteger)cols;
- (void)resizeWithRows:(NSInteger)rows cols:(NSInteger)cols;
- (void)feedData:(NSData *)data;
- (void)clearScreen;
- (NSAttributedString *)renderAttributedStringWithFont:(UIFont *)font showCursor:(BOOL)showCursor;
- (NSString *)plainTextSnapshot;

@end

NS_ASSUME_NONNULL_END
