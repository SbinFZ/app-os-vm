// SPDX-License-Identifier: MIT
// Native Floating & Tiled Window Frame for Debian Desktop OS on iOS

#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

@class UKWindowView;

@protocol UKWindowViewDelegate <NSObject>
- (void)windowDidRequestFocus:(UKWindowView *)window;
- (void)windowDidRequestClose:(UKWindowView *)window;
- (void)windowDidRequestMinimize:(UKWindowView *)window;
- (void)windowDidToggleMaximize:(UKWindowView *)window;
@end

@interface UKWindowView : UIView

@property (nonatomic, copy) NSString *windowId;
@property (nonatomic, copy) NSString *title;
@property (nonatomic, copy) NSString *iconSymbol;
@property (nonatomic, strong, readonly) UIView *contentContainer;
@property (nonatomic, weak, nullable) id<UKWindowViewDelegate> delegate;

@property (nonatomic, assign) BOOL isFocusedWindow;
@property (nonatomic, assign) BOOL isMaximized;
@property (nonatomic, assign) BOOL isMinimized;
@property (nonatomic, assign) CGRect restoredFrame;

- (instancetype)initWithWindowId:(NSString *)windowId
                           title:(NSString *)title
                      iconSymbol:(NSString *)iconSymbol
                           frame:(CGRect)frame;

@end

NS_ASSUME_NONNULL_END
