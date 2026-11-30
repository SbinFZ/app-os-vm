// SPDX-License-Identifier: MIT
// Live Linux /dev/fb0 (kwfb) + Evdev Input (kwinput) Display Window

#import "UKFramebufferView.h"
#import "../Core/UKKernelBridge.h"

@interface UKFramebufferView ()
@property (nonatomic, strong) UIImageView *screenImageView;
@property (nonatomic, strong) UIView *emptyOverlay;
@property (nonatomic, strong) UILabel *statusBadge;
@property (nonatomic, strong) UIView *gamepadBar;
@property (nonatomic, strong) CADisplayLink *displayLink;
@property (nonatomic, assign) BOOL fbAttached;
@property (nonatomic, assign) CGSize fbSize;
@end

@implementation UKFramebufferView

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        self.backgroundColor = [UIColor colorWithRed:0.03 green:0.035 blue:0.05 alpha:1.0];
        [self setupUI];
        _displayLink = [CADisplayLink displayLinkWithTarget:self selector:@selector(renderTick)];
        _displayLink.preferredFramesPerSecond = 30;
        [_displayLink addToRunLoop:[NSRunLoop mainRunLoop] forMode:NSRunLoopCommonModes];
    }
    return self;
}

- (void)dealloc {
    [_displayLink invalidate];
}

- (void)setupUI {
    _screenImageView = [[UIImageView alloc] init];
    _screenImageView.translatesAutoresizingMaskIntoConstraints = NO;
    _screenImageView.contentMode = UIViewContentModeScaleAspectFit;
    _screenImageView.backgroundColor = [UIColor blackColor];
    _screenImageView.userInteractionEnabled = YES;
    _screenImageView.layer.magnificationFilter = kCAFilterNearest;
    [self addSubview:_screenImageView];

    UIPanGestureRecognizer *pan = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(handleScreenPan:)];
    [_screenImageView addGestureRecognizer:pan];

    UITapGestureRecognizer *tap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(handleScreenTap:)];
    [_screenImageView addGestureRecognizer:tap];

    _statusBadge = [[UILabel alloc] init];
    _statusBadge.translatesAutoresizingMaskIntoConstraints = NO;
    _statusBadge.text = @" /dev/fb0 (kwfb) · Standby ";
    _statusBadge.font = [UIFont monospacedSystemFontOfSize:10.5 weight:UIFontWeightSemibold];
    _statusBadge.textColor = [UIColor colorWithWhite:0.88 alpha:1.0];
    _statusBadge.backgroundColor = [UIColor colorWithWhite:0.08 alpha:0.80];
    _statusBadge.layer.cornerRadius = 5;
    _statusBadge.clipsToBounds = YES;
    [self addSubview:_statusBadge];

    // Standby overlay with 1-tap launch buttons for /dev/fb0 graphical apps
    _emptyOverlay = [[UIView alloc] init];
    _emptyOverlay.translatesAutoresizingMaskIntoConstraints = NO;
    _emptyOverlay.backgroundColor = [UIColor colorWithRed:0.04 green:0.05 blue:0.08 alpha:0.92];
    [self addSubview:_emptyOverlay];

    UILabel *titleLbl = [[UILabel alloc] init];
    titleLbl.translatesAutoresizingMaskIntoConstraints = NO;
    titleLbl.text = @"Linux /dev/fb0 帧缓冲图形显示器";
    titleLbl.font = [UIFont systemFontOfSize:15 weight:UIFontWeightBold];
    titleLbl.textColor = [UIColor whiteColor];
    [_emptyOverlay addSubview:titleLbl];

    UILabel *descLbl = [[UILabel alloc] init];
    descLbl.translatesAutoresizingMaskIntoConstraints = NO;
    descLbl.text = @"直接映射内核物理内存 (32bpp XRGB8888) + kwinput 触控/键鼠驱动\n点击下方按钮立即在 /dev/fb0 启动图形程序：";
    descLbl.font = [UIFont systemFontOfSize:12 weight:UIFontWeightRegular];
    descLbl.textColor = [UIColor colorWithWhite:0.68 alpha:1.0];
    descLbl.numberOfLines = 0;
    descLbl.textAlignment = NSTextAlignmentCenter;
    [_emptyOverlay addSubview:descLbl];

    UIButton *launchGlimmerBtn = [UIButton buttonWithType:UIButtonTypeSystem];
    launchGlimmerBtn.translatesAutoresizingMaskIntoConstraints = NO;
    [launchGlimmerBtn setTitle:@"🖥 启动 Debian 图形桌面 (Monitor / 2048 / 画板 / 计算器)" forState:UIControlStateNormal];
    launchGlimmerBtn.titleLabel.font = [UIFont systemFontOfSize:13 weight:UIFontWeightBold];
    [launchGlimmerBtn setTitleColor:[UIColor colorWithRed:0.05 green:0.07 blue:0.10 alpha:1.0] forState:UIControlStateNormal];
    launchGlimmerBtn.backgroundColor = [UIColor colorWithRed:0.25 green:0.78 blue:0.98 alpha:1.0];
    launchGlimmerBtn.layer.cornerRadius = 8;
    launchGlimmerBtn.contentEdgeInsets = UIEdgeInsetsMake(8, 16, 8, 16);
    [launchGlimmerBtn addTarget:self action:@selector(launchGlimmer) forControlEvents:UIControlEventTouchUpInside];
    [_emptyOverlay addSubview:launchGlimmerBtn];

    UIButton *launchPatternBtn = [UIButton buttonWithType:UIButtonTypeSystem];
    launchPatternBtn.translatesAutoresizingMaskIntoConstraints = NO;
    [launchPatternBtn setTitle:@"🎮 启动 Glimmer 3D 渲染器 (/dev/fb0)" forState:UIControlStateNormal];
    launchPatternBtn.titleLabel.font = [UIFont systemFontOfSize:12.5 weight:UIFontWeightSemibold];
    [launchPatternBtn setTitleColor:[UIColor colorWithRed:0.45 green:0.85 blue:0.98 alpha:1.0] forState:UIControlStateNormal];
    launchPatternBtn.backgroundColor = [UIColor colorWithRed:0.12 green:0.18 blue:0.28 alpha:1.0];
    launchPatternBtn.layer.cornerRadius = 8;
    launchPatternBtn.contentEdgeInsets = UIEdgeInsetsMake(7, 14, 7, 14);
    [launchPatternBtn addTarget:self action:@selector(launchTestPattern) forControlEvents:UIControlEventTouchUpInside];
    [_emptyOverlay addSubview:launchPatternBtn];

    // Bottom Evdev Touch Gamepad / Control Bar
    _gamepadBar = [[UIView alloc] init];
    _gamepadBar.translatesAutoresizingMaskIntoConstraints = NO;
    _gamepadBar.backgroundColor = [UIColor colorWithRed:0.08 green:0.095 blue:0.13 alpha:1.0];
    [self addSubview:_gamepadBar];

    UIStackView *padStack = [[UIStackView alloc] init];
    padStack.translatesAutoresizingMaskIntoConstraints = NO;
    padStack.axis = UILayoutConstraintAxisHorizontal;
    padStack.spacing = 6;
    padStack.distribution = UIStackViewDistributionFillEqually;
    [_gamepadBar addSubview:padStack];

    // Linux input keycodes: Left=105, Up=103, Down=108, Right=106, Space=57, Enter=28, Esc=1
    NSArray<NSDictionary *> *padKeys = @[
        @{@"title": @"◀", @"code": @(105)},
        @{@"title": @"▲", @"code": @(103)},
        @{@"title": @"▼", @"code": @(108)},
        @{@"title": @"▶", @"code": @(106)},
        @{@"title": @"SPACE (Bloom)", @"code": @(57)},
        @{@"title": @"ENTER (Start)", @"code": @(28)},
        @{@"title": @"ESC", @"code": @(1)}
    ];
    for (NSDictionary *pk in padKeys) {
        UIButton *b = [UIButton buttonWithType:UIButtonTypeSystem];
        [b setTitle:pk[@"title"] forState:UIControlStateNormal];
        b.titleLabel.font = [UIFont monospacedSystemFontOfSize:11.0 weight:UIFontWeightBold];
        [b setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
        b.backgroundColor = [UIColor colorWithRed:0.16 green:0.20 blue:0.28 alpha:1.0];
        b.layer.cornerRadius = 6;
        b.tag = [pk[@"code"] integerValue];
        [b addTarget:self action:@selector(padButtonDown:) forControlEvents:UIControlEventTouchDown];
        [b addTarget:self action:@selector(padButtonUp:) forControlEvents:UIControlEventTouchUpInside | UIControlEventTouchUpOutside | UIControlEventTouchCancel];
        [padStack addArrangedSubview:b];
    }

    [NSLayoutConstraint activateConstraints:@[
        [_screenImageView.topAnchor constraintEqualToAnchor:self.topAnchor],
        [_screenImageView.leadingAnchor constraintEqualToAnchor:self.leadingAnchor],
        [_screenImageView.trailingAnchor constraintEqualToAnchor:self.trailingAnchor],
        [_screenImageView.bottomAnchor constraintEqualToAnchor:_gamepadBar.topAnchor],

        [_statusBadge.topAnchor constraintEqualToAnchor:self.topAnchor constant:8],
        [_statusBadge.leadingAnchor constraintEqualToAnchor:self.leadingAnchor constant:10],
        [_statusBadge.heightAnchor constraintEqualToConstant:20],

        [_emptyOverlay.topAnchor constraintEqualToAnchor:_screenImageView.topAnchor],
        [_emptyOverlay.leadingAnchor constraintEqualToAnchor:_screenImageView.leadingAnchor],
        [_emptyOverlay.trailingAnchor constraintEqualToAnchor:_screenImageView.trailingAnchor],
        [_emptyOverlay.bottomAnchor constraintEqualToAnchor:_screenImageView.bottomAnchor],

        [titleLbl.centerXAnchor constraintEqualToAnchor:_emptyOverlay.centerXAnchor],
        [titleLbl.centerYAnchor constraintEqualToAnchor:_emptyOverlay.centerYAnchor constant:-54],

        [descLbl.topAnchor constraintEqualToAnchor:titleLbl.bottomAnchor constant:8],
        [descLbl.leadingAnchor constraintEqualToAnchor:_emptyOverlay.leadingAnchor constant:20],
        [descLbl.trailingAnchor constraintEqualToAnchor:_emptyOverlay.trailingAnchor constant:-20],

        [launchGlimmerBtn.topAnchor constraintEqualToAnchor:descLbl.bottomAnchor constant:14],
        [launchGlimmerBtn.centerXAnchor constraintEqualToAnchor:_emptyOverlay.centerXAnchor],

        [launchPatternBtn.topAnchor constraintEqualToAnchor:launchGlimmerBtn.bottomAnchor constant:10],
        [launchPatternBtn.centerXAnchor constraintEqualToAnchor:_emptyOverlay.centerXAnchor],

        [_gamepadBar.leadingAnchor constraintEqualToAnchor:self.leadingAnchor],
        [_gamepadBar.trailingAnchor constraintEqualToAnchor:self.trailingAnchor],
        [_gamepadBar.bottomAnchor constraintEqualToAnchor:self.bottomAnchor],
        [_gamepadBar.heightAnchor constraintEqualToConstant:38],

        [padStack.leadingAnchor constraintEqualToAnchor:_gamepadBar.leadingAnchor constant:8],
        [padStack.trailingAnchor constraintEqualToAnchor:_gamepadBar.trailingAnchor constant:-8],
        [padStack.topAnchor constraintEqualToAnchor:_gamepadBar.topAnchor constant:5],
        [padStack.bottomAnchor constraintEqualToAnchor:_gamepadBar.bottomAnchor constant:-5]
    ]];
}

- (void)launchGlimmer {
    [[UKKernelBridge sharedBridge] execCommand:@"killall glimmer 2>/dev/null; pgrep -x uk-fb-desktop >/dev/null || (nohup /usr/local/bin/uk-fb-desktop >/dev/null 2>&1 &)" completion:^(NSString *out, NSString *err, int code) {}];
}

- (void)launchTestPattern {
    [[UKKernelBridge sharedBridge] execCommand:@"killall uk-fb-desktop 2>/dev/null; nohup glimmer --no-sound >/dev/null 2>&1 &" completion:^(NSString *out, NSString *err, int code) {}];
}

- (void)padButtonDown:(UIButton *)sender {
    [[UKKernelBridge sharedBridge] sendKeyCode:(uint16_t)sender.tag pressed:YES];
}

- (void)padButtonUp:(UIButton *)sender {
    [[UKKernelBridge sharedBridge] sendKeyCode:(uint16_t)sender.tag pressed:NO];
}

- (void)handleScreenTap:(UITapGestureRecognizer *)tap {
    CGPoint pt = [tap locationInView:_screenImageView];
    CGSize bounds = _screenImageView.bounds.size;
    if (bounds.width > 0 && bounds.height > 0) {
        [[UKKernelBridge sharedBridge] sendTabletMoveNormalizedX:(pt.x / bounds.width) normalizedY:(pt.y / bounds.height)];
        [[UKKernelBridge sharedBridge] sendTabletButton:0x110 pressed:YES]; // BTN_LEFT
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(50 * NSEC_PER_MSEC)), dispatch_get_main_queue(), ^{
            [[UKKernelBridge sharedBridge] sendTabletButton:0x110 pressed:NO];
        });
    }
}

- (void)handleScreenPan:(UIPanGestureRecognizer *)pan {
    CGPoint pt = [pan locationInView:_screenImageView];
    CGSize bounds = _screenImageView.bounds.size;
    if (bounds.width <= 0 || bounds.height <= 0) return;
    [[UKKernelBridge sharedBridge] sendTabletMoveNormalizedX:(pt.x / bounds.width) normalizedY:(pt.y / bounds.height)];
    if (pan.state == UIGestureRecognizerStateBegan) {
        [[UKKernelBridge sharedBridge] sendTabletButton:0x110 pressed:YES];
    } else if (pan.state == UIGestureRecognizerStateEnded || pan.state == UIGestureRecognizerStateCancelled) {
        [[UKKernelBridge sharedBridge] sendTabletButton:0x110 pressed:NO];
    }
}

- (void)updateFramebufferMode:(CGSize)size attached:(BOOL)attached {
    _fbAttached = attached;
    _fbSize = size;
    _emptyOverlay.hidden = attached;
    if (attached) {
        _statusBadge.text = [NSString stringWithFormat:@" /dev/fb0 · %.0fx%.0f XRGB8888 · Live ", size.width, size.height];
    } else {
        _statusBadge.text = @" /dev/fb0 (kwfb) · Standby ";
    }
}

- (void)updateInputStateKeyboard:(BOOL)kbOpen mouse:(BOOL)mouseOpen tablet:(BOOL)tabletOpen {
    if (_fbAttached) {
        _statusBadge.text = [NSString stringWithFormat:@" /dev/fb0 %.0fx%.0f · evdev[kbd:%d abs:%d] ",
                             _fbSize.width, _fbSize.height, kbOpen ? 1 : 0, tabletOpen ? 1 : 0];
    }
}

- (void)renderTick {
    if (!_fbAttached && ![UKKernelBridge sharedBridge].isFramebufferAttached) return;
    CGImageRef img = [[UKKernelBridge sharedBridge] copyCurrentFramebufferImage];
    if (img) {
        _emptyOverlay.hidden = YES;
        _screenImageView.image = [UIImage imageWithCGImage:img];
        CGImageRelease(img);
    }
}

@end
