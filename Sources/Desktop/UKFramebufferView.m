// SPDX-License-Identifier: MIT
// Live Linux /dev/fb0 (kwfb) + 1:1 Pixel-Accurate Evdev Input (kwinput) Display Window

#import "UKFramebufferView.h"
#import "../Core/UKKernelBridge.h"
#include <math.h>

@interface UKFramebufferView ()
@property (nonatomic, strong) UIImageView *screenImageView;
@property (nonatomic, strong) UIView *emptyOverlay;
@property (nonatomic, strong) UILabel *statusBadge;
@property (nonatomic, strong) CADisplayLink *displayLink;
@property (nonatomic, assign) BOOL fbAttached;
@property (nonatomic, assign) CGSize fbSize;
@property (nonatomic, assign) BOOL pointerDown;
@end

@implementation UKFramebufferView

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        self.backgroundColor = [UIColor colorWithRed:0.04 green:0.08 blue:0.16 alpha:1.0];
        self.multipleTouchEnabled = NO;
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
    _screenImageView.backgroundColor = [UIColor colorWithRed:0.04 green:0.08 blue:0.16 alpha:1.0];
    _screenImageView.userInteractionEnabled = NO;
    _screenImageView.layer.magnificationFilter = kCAFilterTrilinear;
    _screenImageView.layer.minificationFilter = kCAFilterTrilinear;
    [self addSubview:_screenImageView];

    _statusBadge = [[UILabel alloc] init];
    _statusBadge.translatesAutoresizingMaskIntoConstraints = NO;
    _statusBadge.text = @" /dev/fb0 (kwfb) · Standby ";
    _statusBadge.font = [UIFont monospacedSystemFontOfSize:10.5 weight:UIFontWeightSemibold];
    _statusBadge.textColor = [UIColor colorWithWhite:0.88 alpha:1.0];
    _statusBadge.backgroundColor = [UIColor colorWithWhite:0.08 alpha:0.80];
    _statusBadge.layer.cornerRadius = 5;
    _statusBadge.clipsToBounds = YES;
    _statusBadge.userInteractionEnabled = NO;
    [self addSubview:_statusBadge];

    _emptyOverlay = [[UIView alloc] init];
    _emptyOverlay.translatesAutoresizingMaskIntoConstraints = NO;
    _emptyOverlay.backgroundColor = [UIColor colorWithRed:0.04 green:0.05 blue:0.08 alpha:0.92];
    [self addSubview:_emptyOverlay];

    UILabel *titleLbl = [[UILabel alloc] init];
    titleLbl.translatesAutoresizingMaskIntoConstraints = NO;
    titleLbl.text = @"Debian 13 (/dev/fb0) 图形桌面显示器";
    titleLbl.font = [UIFont systemFontOfSize:15 weight:UIFontWeightBold];
    titleLbl.textColor = [UIColor whiteColor];
    [_emptyOverlay addSubview:titleLbl];

    UILabel *descLbl = [[UILabel alloc] init];
    descLbl.translatesAutoresizingMaskIntoConstraints = NO;
    descLbl.text = @"直接映射内核物理内存 (32bpp XRGB8888) + 1:1 绝对坐标触控/鼠标驱动";
    descLbl.font = [UIFont systemFontOfSize:12 weight:UIFontWeightRegular];
    descLbl.textColor = [UIColor colorWithWhite:0.68 alpha:1.0];
    descLbl.numberOfLines = 0;
    descLbl.textAlignment = NSTextAlignmentCenter;
    [_emptyOverlay addSubview:descLbl];

    UIButton *launchDesktopBtn = [UIButton buttonWithType:UIButtonTypeSystem];
    launchDesktopBtn.translatesAutoresizingMaskIntoConstraints = NO;
    [launchDesktopBtn setTitle:@"🖥 启动 Debian 13 图形桌面 (Applications / 文件管理 / 终端 / 2048)" forState:UIControlStateNormal];
    launchDesktopBtn.titleLabel.font = [UIFont systemFontOfSize:13 weight:UIFontWeightBold];
    [launchDesktopBtn setTitleColor:[UIColor colorWithRed:0.05 green:0.07 blue:0.10 alpha:1.0] forState:UIControlStateNormal];
    launchDesktopBtn.backgroundColor = [UIColor colorWithRed:0.25 green:0.78 blue:0.98 alpha:1.0];
    launchDesktopBtn.layer.cornerRadius = 8;
    launchDesktopBtn.contentEdgeInsets = UIEdgeInsetsMake(8, 16, 8, 16);
    [launchDesktopBtn addTarget:self action:@selector(launchDebianDesktop) forControlEvents:UIControlEventTouchUpInside];
    [_emptyOverlay addSubview:launchDesktopBtn];

    UIButton *launchGlimmerBtn = [UIButton buttonWithType:UIButtonTypeSystem];
    launchGlimmerBtn.translatesAutoresizingMaskIntoConstraints = NO;
    [launchGlimmerBtn setTitle:@"🎮 启动 Glimmer Meadow (/dev/fb0 帧缓冲游戏)" forState:UIControlStateNormal];
    launchGlimmerBtn.titleLabel.font = [UIFont systemFontOfSize:12.5 weight:UIFontWeightSemibold];
    [launchGlimmerBtn setTitleColor:[UIColor colorWithRed:0.45 green:0.85 blue:0.98 alpha:1.0] forState:UIControlStateNormal];
    launchGlimmerBtn.backgroundColor = [UIColor colorWithRed:0.12 green:0.18 blue:0.28 alpha:1.0];
    launchGlimmerBtn.layer.cornerRadius = 8;
    launchGlimmerBtn.contentEdgeInsets = UIEdgeInsetsMake(7, 14, 7, 14);
    [launchGlimmerBtn addTarget:self action:@selector(launchGlimmerGame) forControlEvents:UIControlEventTouchUpInside];
    [_emptyOverlay addSubview:launchGlimmerBtn];

    [NSLayoutConstraint activateConstraints:@[
        [_screenImageView.topAnchor constraintEqualToAnchor:self.topAnchor],
        [_screenImageView.leadingAnchor constraintEqualToAnchor:self.leadingAnchor],
        [_screenImageView.trailingAnchor constraintEqualToAnchor:self.trailingAnchor],
        [_screenImageView.bottomAnchor constraintEqualToAnchor:self.bottomAnchor],

        [_statusBadge.bottomAnchor constraintEqualToAnchor:self.bottomAnchor constant:-6],
        [_statusBadge.trailingAnchor constraintEqualToAnchor:self.trailingAnchor constant:-8],
        [_statusBadge.heightAnchor constraintEqualToConstant:18],

        [_emptyOverlay.topAnchor constraintEqualToAnchor:self.topAnchor],
        [_emptyOverlay.leadingAnchor constraintEqualToAnchor:self.leadingAnchor],
        [_emptyOverlay.trailingAnchor constraintEqualToAnchor:self.trailingAnchor],
        [_emptyOverlay.bottomAnchor constraintEqualToAnchor:self.bottomAnchor],

        [titleLbl.centerXAnchor constraintEqualToAnchor:_emptyOverlay.centerXAnchor],
        [titleLbl.centerYAnchor constraintEqualToAnchor:_emptyOverlay.centerYAnchor constant:-44],

        [descLbl.topAnchor constraintEqualToAnchor:titleLbl.bottomAnchor constant:8],
        [descLbl.leadingAnchor constraintEqualToAnchor:_emptyOverlay.leadingAnchor constant:20],
        [descLbl.trailingAnchor constraintEqualToAnchor:_emptyOverlay.trailingAnchor constant:-20],

        [launchDesktopBtn.topAnchor constraintEqualToAnchor:descLbl.bottomAnchor constant:14],
        [launchDesktopBtn.centerXAnchor constraintEqualToAnchor:_emptyOverlay.centerXAnchor],

        [launchGlimmerBtn.topAnchor constraintEqualToAnchor:launchDesktopBtn.bottomAnchor constant:10],
        [launchGlimmerBtn.centerXAnchor constraintEqualToAnchor:_emptyOverlay.centerXAnchor]
    ]];
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGSize b = self.bounds.size;
    if (b.width >= 160 && b.height >= 120) {
        // Offer a crisp resolution with the exact aspect ratio of this view (at most ~600k pixels)
        CGFloat scale = 1.65;
        CGFloat w = round(b.width * scale);
        CGFloat h = round(b.height * scale);
        while (w * h > 640000.0 && scale > 1.0) {
            scale -= 0.15;
            w = round(b.width * scale);
            h = round(b.height * scale);
        }
        int iw = ((int)w / 8) * 8;
        int ih = ((int)h / 8) * 8;
        if (iw >= 320 && ih >= 240) {
            [[UKKernelBridge sharedBridge] setPreferredDisplaySize:CGSizeMake(iw, ih)];
        }
    }
}

- (void)launchDebianDesktop {
    [self setNeedsLayout];
    [self layoutIfNeeded];
    [[UKKernelBridge sharedBridge] execCommand:@"killall glimmer 2>/dev/null; killall uk-fb-desktop 2>/dev/null; nohup /usr/local/bin/uk-fb-desktop >/dev/null 2>&1 &" completion:^(NSString *out, NSString *err, int code) {}];
}

- (void)launchGlimmerGame {
    [[UKKernelBridge sharedBridge] execCommand:@"killall uk-fb-desktop 2>/dev/null; nohup glimmer --no-sound >/dev/null 2>&1 &" completion:^(NSString *out, NSString *err, int code) {}];
}

// Computes the exact on-screen rectangle where _screenImageView draws the framebuffer image
- (CGRect)displayedImageRect {
    CGRect bounds = _screenImageView.bounds;
    CGSize fb = _fbSize;
    if (fb.width <= 0 || fb.height <= 0) {
        fb = [UKKernelBridge sharedBridge].framebufferSize;
    }
    if (bounds.size.width <= 0 || bounds.size.height <= 0 || fb.width <= 0 || fb.height <= 0) {
        return bounds;
    }
    CGFloat scale = MIN(bounds.size.width / fb.width, bounds.size.height / fb.height);
    CGFloat w = fb.width * scale;
    CGFloat h = fb.height * scale;
    CGFloat x = (bounds.size.width - w) * 0.5;
    CGFloat y = (bounds.size.height - h) * 0.5;
    return CGRectMake(x, y, w, h);
}

// Maps any touch point in self to the exact pixel center (0..1) of the guest /dev/fb0 framebuffer
- (CGPoint)normalizedFramebufferPointForTouch:(UITouch *)touch {
    CGPoint pt = [touch locationInView:_screenImageView];
    CGRect imgRect = [self displayedImageRect];
    CGSize fb = (_fbSize.width > 0 && _fbSize.height > 0) ? _fbSize : [UKKernelBridge sharedBridge].framebufferSize;
    if (imgRect.size.width <= 1.0 || imgRect.size.height <= 1.0 || fb.width <= 1.0 || fb.height <= 1.0) {
        return CGPointMake(0.5, 0.5);
    }
    CGFloat rx = (pt.x - imgRect.origin.x) / imgRect.size.width;
    CGFloat ry = (pt.y - imgRect.origin.y) / imgRect.size.height;
    rx = MAX(0.0, MIN(1.0, rx));
    ry = MAX(0.0, MIN(1.0, ry));

    // Snap to the exact center of the guest pixel (px + 0.5) / width so guest integer rounding never shifts by 1px
    CGFloat px = MIN(fb.width - 1.0, MAX(0.0, floor(rx * fb.width)));
    CGFloat py = MIN(fb.height - 1.0, MAX(0.0, floor(ry * fb.height)));
    return CGPointMake((px + 0.5) / fb.width, (py + 0.5) / fb.height);
}

- (void)touchesBegan:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    UITouch *touch = [touches anyObject];
    if (!touch || !_emptyOverlay.hidden) return;
    CGPoint norm = [self normalizedFramebufferPointForTouch:touch];
    _pointerDown = YES;
    [[UKKernelBridge sharedBridge] sendTabletMoveNormalizedX:norm.x normalizedY:norm.y];
    [[UKKernelBridge sharedBridge] sendTabletButton:0x110 pressed:YES];
}

- (void)touchesMoved:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    UITouch *touch = [touches anyObject];
    if (!touch || !_pointerDown) return;
    CGPoint norm = [self normalizedFramebufferPointForTouch:touch];
    [[UKKernelBridge sharedBridge] sendTabletMoveNormalizedX:norm.x normalizedY:norm.y];
}

- (void)touchesEnded:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    UITouch *touch = [touches anyObject];
    if (touch && _pointerDown) {
        CGPoint norm = [self normalizedFramebufferPointForTouch:touch];
        [[UKKernelBridge sharedBridge] sendTabletMoveNormalizedX:norm.x normalizedY:norm.y];
    }
    if (_pointerDown) {
        _pointerDown = NO;
        [[UKKernelBridge sharedBridge] sendTabletButton:0x110 pressed:NO];
    }
}

- (void)touchesCancelled:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    if (_pointerDown) {
        _pointerDown = NO;
        [[UKKernelBridge sharedBridge] sendTabletButton:0x110 pressed:NO];
    }
}

- (void)updateFramebufferMode:(CGSize)size attached:(BOOL)attached {
    _fbAttached = attached;
    _fbSize = size;
    _emptyOverlay.hidden = attached;
    _statusBadge.hidden = attached;
}

- (void)updateInputStateKeyboard:(BOOL)kbOpen mouse:(BOOL)mouseOpen tablet:(BOOL)tabletOpen {
}

- (void)renderTick {
    if (!_fbAttached && ![UKKernelBridge sharedBridge].isFramebufferAttached) return;
    CGSize curSz = [UKKernelBridge sharedBridge].framebufferSize;
    if (curSz.width > 0 && curSz.height > 0) {
        _fbSize = curSz;
    }
    CGImageRef img = [[UKKernelBridge sharedBridge] copyCurrentFramebufferImage];
    if (img) {
        _emptyOverlay.hidden = YES;
        _statusBadge.hidden = YES;
        _screenImageView.image = [UIImage imageWithCGImage:img];
        CGImageRelease(img);
    }
}

@end
