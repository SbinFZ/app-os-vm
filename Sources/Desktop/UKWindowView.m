// SPDX-License-Identifier: MIT
// Native Floating & Tiled Window Frame for Debian Desktop OS on iOS

#import "UKWindowView.h"

@interface UKWindowView ()
@property (nonatomic, strong) UIView *titleBar;
@property (nonatomic, strong) UILabel *titleLabel;
@property (nonatomic, strong) UIImageView *iconView;
@property (nonatomic, strong) UIButton *closeButton;
@property (nonatomic, strong) UIButton *minimizeButton;
@property (nonatomic, strong) UIButton *maximizeButton;
@property (nonatomic, strong, readwrite) UIView *contentContainer;
@property (nonatomic, strong) UIView *resizeGrip;
@property (nonatomic, assign) CGPoint dragStartOrigin;
@property (nonatomic, assign) CGRect resizeStartFrame;
@end

@implementation UKWindowView

- (instancetype)initWithWindowId:(NSString *)windowId
                           title:(NSString *)title
                      iconSymbol:(NSString *)iconSymbol
                           frame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        _windowId = [windowId copy];
        _title = [title copy];
        _iconSymbol = [iconSymbol copy];
        _restoredFrame = frame;

        self.backgroundColor = [UIColor colorWithRed:0.06 green:0.07 blue:0.10 alpha:0.98];
        self.layer.cornerRadius = 11.0;
        self.layer.borderWidth = 1.0;
        self.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.16].CGColor;
        self.layer.shadowColor = [UIColor blackColor].CGColor;
        self.layer.shadowOpacity = 0.55;
        self.layer.shadowRadius = 18.0;
        self.layer.shadowOffset = CGSizeMake(0, 8);
        self.clipsToBounds = NO;

        [self setupChrome];
    }
    return self;
}

- (void)setupChrome {
    UIView *clipWrapper = [[UIView alloc] initWithFrame:self.bounds];
    clipWrapper.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    clipWrapper.layer.cornerRadius = 11.0;
    clipWrapper.clipsToBounds = YES;
    [self addSubview:clipWrapper];

    _titleBar = [[UIView alloc] init];
    _titleBar.translatesAutoresizingMaskIntoConstraints = NO;
    _titleBar.backgroundColor = [UIColor colorWithRed:0.09 green:0.105 blue:0.145 alpha:1.0];
    [clipWrapper addSubview:_titleBar];

    UIPanGestureRecognizer *dragPan = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(handleTitleDrag:)];
    [_titleBar addGestureRecognizer:dragPan];

    UITapGestureRecognizer *doubleTap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(handleMaximizeTap)];
    doubleTap.numberOfTapsRequired = 2;
    [_titleBar addGestureRecognizer:doubleTap];

    // Window traffic-light buttons (macOS / unkernel style)
    _closeButton = [self makeDotButtonWithColor:[UIColor colorWithRed:0.95 green:0.35 blue:0.35 alpha:1.0] symbol:@"xmark" action:@selector(handleCloseTap)];
    _minimizeButton = [self makeDotButtonWithColor:[UIColor colorWithRed:0.96 green:0.74 blue:0.25 alpha:1.0] symbol:@"minus" action:@selector(handleMinimizeTap)];
    _maximizeButton = [self makeDotButtonWithColor:[UIColor colorWithRed:0.22 green:0.80 blue:0.42 alpha:1.0] symbol:@"arrow.up.left.and.arrow.down.right" action:@selector(handleMaximizeTap)];

    UIStackView *trafficStack = [[UIStackView alloc] initWithArrangedSubviews:@[_closeButton, _minimizeButton, _maximizeButton]];
    trafficStack.translatesAutoresizingMaskIntoConstraints = NO;
    trafficStack.axis = UILayoutConstraintAxisHorizontal;
    trafficStack.spacing = 7;
    trafficStack.alignment = UIStackViewAlignmentCenter;
    [_titleBar addSubview:trafficStack];

    _iconView = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:_iconSymbol]];
    _iconView.translatesAutoresizingMaskIntoConstraints = NO;
    _iconView.tintColor = [UIColor colorWithRed:0.38 green:0.78 blue:0.98 alpha:1.0];
    _iconView.contentMode = UIViewContentModeScaleAspectFit;
    [_titleBar addSubview:_iconView];

    _titleLabel = [[UILabel alloc] init];
    _titleLabel.translatesAutoresizingMaskIntoConstraints = NO;
    _titleLabel.text = _title;
    _titleLabel.font = [UIFont systemFontOfSize:12.5 weight:UIFontWeightSemibold];
    _titleLabel.textColor = [UIColor colorWithWhite:0.92 alpha:1.0];
    _titleLabel.lineBreakMode = NSLineBreakByTruncatingTail;
    [_titleBar addSubview:_titleLabel];

    UIView *divider = [[UIView alloc] init];
    divider.translatesAutoresizingMaskIntoConstraints = NO;
    divider.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.08];
    [_titleBar addSubview:divider];

    _contentContainer = [[UIView alloc] init];
    _contentContainer.translatesAutoresizingMaskIntoConstraints = NO;
    _contentContainer.backgroundColor = [UIColor clearColor];
    [clipWrapper addSubview:_contentContainer];

    // Bottom-right resize handle
    _resizeGrip = [[UIView alloc] init];
    _resizeGrip.translatesAutoresizingMaskIntoConstraints = NO;
    _resizeGrip.backgroundColor = [UIColor clearColor];
    [clipWrapper addSubview:_resizeGrip];

    UIPanGestureRecognizer *resizePan = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(handleResizePan:)];
    [_resizeGrip addGestureRecognizer:resizePan];

    [NSLayoutConstraint activateConstraints:@[
        [_titleBar.topAnchor constraintEqualToAnchor:clipWrapper.topAnchor],
        [_titleBar.leadingAnchor constraintEqualToAnchor:clipWrapper.leadingAnchor],
        [_titleBar.trailingAnchor constraintEqualToAnchor:clipWrapper.trailingAnchor],
        [_titleBar.heightAnchor constraintEqualToConstant:34],

        [trafficStack.leadingAnchor constraintEqualToAnchor:_titleBar.leadingAnchor constant:11],
        [trafficStack.centerYAnchor constraintEqualToAnchor:_titleBar.centerYAnchor],

        [_iconView.leadingAnchor constraintEqualToAnchor:trafficStack.trailingAnchor constant:10],
        [_iconView.centerYAnchor constraintEqualToAnchor:_titleBar.centerYAnchor],
        [_iconView.widthAnchor constraintEqualToConstant:15],
        [_iconView.heightAnchor constraintEqualToConstant:15],

        [_titleLabel.leadingAnchor constraintEqualToAnchor:_iconView.trailingAnchor constant:6],
        [_titleLabel.trailingAnchor constraintEqualToAnchor:_titleBar.trailingAnchor constant:-12],
        [_titleLabel.centerYAnchor constraintEqualToAnchor:_titleBar.centerYAnchor],

        [divider.leadingAnchor constraintEqualToAnchor:_titleBar.leadingAnchor],
        [divider.trailingAnchor constraintEqualToAnchor:_titleBar.trailingAnchor],
        [divider.bottomAnchor constraintEqualToAnchor:_titleBar.bottomAnchor],
        [divider.heightAnchor constraintEqualToConstant:1],

        [_contentContainer.topAnchor constraintEqualToAnchor:_titleBar.bottomAnchor],
        [_contentContainer.leadingAnchor constraintEqualToAnchor:clipWrapper.leadingAnchor],
        [_contentContainer.trailingAnchor constraintEqualToAnchor:clipWrapper.trailingAnchor],
        [_contentContainer.bottomAnchor constraintEqualToAnchor:clipWrapper.bottomAnchor],

        [_resizeGrip.trailingAnchor constraintEqualToAnchor:clipWrapper.trailingAnchor],
        [_resizeGrip.bottomAnchor constraintEqualToAnchor:clipWrapper.bottomAnchor],
        [_resizeGrip.widthAnchor constraintEqualToConstant:26],
        [_resizeGrip.heightAnchor constraintEqualToConstant:26]
    ]];
}

- (UIButton *)makeDotButtonWithColor:(UIColor *)color symbol:(NSString *)symbol action:(SEL)action {
    UIButton *btn = [UIButton buttonWithType:UIButtonTypeCustom];
    btn.translatesAutoresizingMaskIntoConstraints = NO;
    btn.backgroundColor = color;
    btn.layer.cornerRadius = 6.5;
    UIImageSymbolConfiguration *cfg = [UIImageSymbolConfiguration configurationWithPointSize:7.5 weight:UIFontWeightBold];
    [btn setImage:[UIImage systemImageNamed:symbol withConfiguration:cfg] forState:UIControlStateNormal];
    btn.tintColor = [UIColor colorWithWhite:0.08 alpha:0.85];
    [btn addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
    [NSLayoutConstraint activateConstraints:@[
        [btn.widthAnchor constraintEqualToConstant:13],
        [btn.heightAnchor constraintEqualToConstant:13]
    ]];
    return btn;
}

- (void)setTitle:(NSString *)title {
    _title = [title copy];
    _titleLabel.text = title;
}

- (void)setIsFocusedWindow:(BOOL)isFocusedWindow {
    _isFocusedWindow = isFocusedWindow;
    if (isFocusedWindow) {
        self.layer.borderColor = [UIColor colorWithRed:0.25 green:0.68 blue:0.98 alpha:0.65].CGColor;
        _titleBar.backgroundColor = [UIColor colorWithRed:0.11 green:0.135 blue:0.19 alpha:1.0];
    } else {
        self.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.12].CGColor;
        _titleBar.backgroundColor = [UIColor colorWithRed:0.075 green:0.085 blue:0.115 alpha:1.0];
    }
}

- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    UIView *v = [super hitTest:point withEvent:event];
    if (v && !self.isFocusedWindow) {
        [self.delegate windowDidRequestFocus:self];
    }
    return v;
}

- (void)handleCloseTap {
    [self.delegate windowDidRequestClose:self];
}

- (void)handleMinimizeTap {
    [self.delegate windowDidRequestMinimize:self];
}

- (void)handleMaximizeTap {
    [self.delegate windowDidToggleMaximize:self];
}

- (void)handleTitleDrag:(UIPanGestureRecognizer *)pan {
    if (self.isMaximized) return;
    [self.delegate windowDidRequestFocus:self];
    if (pan.state == UIGestureRecognizerStateBegan) {
        _dragStartOrigin = self.frame.origin;
    } else if (pan.state == UIGestureRecognizerStateChanged) {
        CGPoint d = [pan translationInView:self.superview];
        CGRect f = self.frame;
        CGFloat maxX = MAX(0, self.superview.bounds.size.width - 120);
        CGFloat maxY = MAX(0, self.superview.bounds.size.height - 60);
        f.origin.x = MAX(-40, MIN(maxX, _dragStartOrigin.x + d.x));
        f.origin.y = MAX(0, MIN(maxY, _dragStartOrigin.y + d.y));
        self.frame = f;
        _restoredFrame = f;
    }
}

- (void)handleResizePan:(UIPanGestureRecognizer *)pan {
    if (self.isMaximized) return;
    [self.delegate windowDidRequestFocus:self];
    if (pan.state == UIGestureRecognizerStateBegan) {
        _resizeStartFrame = self.frame;
    } else if (pan.state == UIGestureRecognizerStateChanged) {
        CGPoint d = [pan translationInView:self.superview];
        CGRect f = _resizeStartFrame;
        f.size.width = MAX(280, MIN(self.superview.bounds.size.width - f.origin.x, _resizeStartFrame.size.width + d.x));
        f.size.height = MAX(200, MIN(self.superview.bounds.size.height - f.origin.y, _resizeStartFrame.size.height + d.y));
        self.frame = f;
        _restoredFrame = f;
    }
}

@end
