// SPDX-License-Identifier: MIT
// Root Debian 13 Desktop OS View Controller (Landscape & Portrait Support)

#import "UKDesktopViewController.h"
#import "UKWindowView.h"
#import "UKFramebufferView.h"
#import "UKFileManagerView.h"
#import "UKSystemMonitorView.h"
#import "../Terminal/UKTerminalView.h"
#import "../Core/UKKernelBridge.h"

@interface UKWallpaperView : UIView
@end

@implementation UKWallpaperView

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        self.contentMode = UIViewContentModeRedraw;
    }
    return self;
}

- (void)drawRect:(CGRect)rect {
    CGContextRef ctx = UIGraphicsGetCurrentContext();
    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();

    // Debian 13 Trixie Cerulean / Deep Space Gradient
    CGFloat colors[] = {
        0.035, 0.055, 0.110, 1.0,
        0.055, 0.110, 0.210, 1.0,
        0.025, 0.040, 0.075, 1.0
    };
    CGGradientRef grad = CGGradientCreateWithColorComponents(cs, colors, NULL, 3);
    CGContextDrawLinearGradient(ctx, grad, CGPointMake(0, 0), CGPointMake(rect.size.width, rect.size.height), 0);
    CGGradientRelease(grad);

    // Subtle geometric grid lines
    CGContextSetStrokeColorWithColor(ctx, [UIColor colorWithWhite:1.0 alpha:0.03].CGColor);
    CGContextSetLineWidth(ctx, 1.0);
    CGFloat step = 48.0;
    for (CGFloat x = 0; x < rect.size.width; x += step) {
        CGContextMoveToPoint(ctx, x, 0);
        CGContextAddLineToPoint(ctx, x, rect.size.height);
    }
    for (CGFloat y = 0; y < rect.size.height; y += step) {
        CGContextMoveToPoint(ctx, 0, y);
        CGContextAddLineToPoint(ctx, rect.size.width, y);
    }
    CGContextStrokePath(ctx);

    // Subtle glowing radial accents
    CGFloat glowColors[] = {
        0.84, 0.04, 0.33, 0.14,
        0.84, 0.04, 0.33, 0.0
    };
    CGGradientRef glowGrad = CGGradientCreateWithColorComponents(cs, glowColors, NULL, 2);
    CGPoint center = CGPointMake(rect.size.width * 0.78, rect.size.height * 0.26);
    CGContextDrawRadialGradient(ctx, glowGrad, center, 10, center, MIN(rect.size.width, rect.size.height) * 0.48, 0);
    CGGradientRelease(glowGrad);
    CGColorSpaceRelease(cs);

    NSString *badge = @"Debian GNU/Linux 13 (trixie) · unkernel 7.3.4+ aarch64";
    NSDictionary *attrs = @{
        NSFontAttributeName: [UIFont monospacedSystemFontOfSize:11.0 weight:UIFontWeightMedium],
        NSForegroundColorAttributeName: [UIColor colorWithWhite:1.0 alpha:0.18]
    };
    CGSize sz = [badge sizeWithAttributes:attrs];
    [badge drawAtPoint:CGPointMake(rect.size.width - sz.width - 18, rect.size.height - sz.height - 64) withAttributes:attrs];
}

@end

@interface UKDesktopViewController () <UKKernelBridgeDelegate, UKWindowViewDelegate>
@property (nonatomic, strong) UKWallpaperView *wallpaperView;
@property (nonatomic, strong) UIView *topBar;
@property (nonatomic, strong) UILabel *bootStatusLabel;
@property (nonatomic, strong) UILabel *telemetryLabel;
@property (nonatomic, strong) UIButton *rotateButton;
@property (nonatomic, strong) UIButton *tileButton;
@property (nonatomic, strong) UIButton *quadDesktopButton;
@property (nonatomic, strong) UIButton *showDesktopButton;
@property (nonatomic, assign) BOOL showingCleanDesktop;

@property (nonatomic, strong) UIView *workspaceView;
@property (nonatomic, strong) UIStackView *desktopIconsStack;
@property (nonatomic, strong) UIView *dockPill;
@property (nonatomic, strong) UIScrollView *dockScroll;
@property (nonatomic, strong) UIStackView *dockStack;
@property (nonatomic, strong) UIView *launcherOverlay;
@property (nonatomic, strong) UIView *bootSplashOverlay;
@property (nonatomic, strong) UIProgressView *bootProgressView;
@property (nonatomic, strong) UILabel *bootSplashStageLabel;

@property (nonatomic, strong) UKWindowView *terminalWindow;
@property (nonatomic, strong) UKTerminalView *terminalView;

@property (nonatomic, strong) UKWindowView *displayWindow;
@property (nonatomic, strong) UKFramebufferView *framebufferView;

@property (nonatomic, strong) UKWindowView *filesWindow;
@property (nonatomic, strong) UKFileManagerView *fileManagerView;

@property (nonatomic, strong) UKWindowView *monitorWindow;
@property (nonatomic, strong) UKSystemMonitorView *systemMonitorView;

@property (nonatomic, strong) NSArray<UKWindowView *> *allWindows;
@property (nonatomic, strong) NSTimer *statusTimer;
@property (nonatomic, assign) BOOL didInitialLayout;
@property (nonatomic, assign) BOOL didRunBootHook;
@property (nonatomic, assign) BOOL simulatedLandscapeMode;
@end

@implementation UKDesktopViewController

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = [UIColor blackColor];

    [self setupDesktopChrome];
    [self setupDesktopWindows];
    [self setupBootSplashOverlay];

    [UKKernelBridge sharedBridge].delegate = self;
    [[UKKernelBridge sharedBridge] startKernelWithMemoryMiB:512];

    _statusTimer = [NSTimer scheduledTimerWithTimeInterval:1.0
                                                    target:self
                                                  selector:@selector(updateTopBarTelemetry)
                                                  userInfo:nil
                                                   repeats:YES];

    NSArray<NSString *> *args = [NSProcessInfo processInfo].arguments;
    if ([args containsObject:@"--landscape"]) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(300 * NSEC_PER_MSEC)), dispatch_get_main_queue(), ^{
            [self toggleOrientation];
        });
    }
}

- (UIStatusBarStyle)preferredStatusBarStyle {
    return UIStatusBarStyleLightContent;
}

- (UIInterfaceOrientationMask)supportedInterfaceOrientations {
    return UIInterfaceOrientationMaskAll;
}

- (void)setupDesktopChrome {
    _wallpaperView = [[UKWallpaperView alloc] initWithFrame:self.view.bounds];
    _wallpaperView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [self.view addSubview:_wallpaperView];

    // Top Bar (#topbar)
    _topBar = [[UIView alloc] init];
    _topBar.translatesAutoresizingMaskIntoConstraints = NO;
    _topBar.backgroundColor = [UIColor colorWithRed:0.04 green:0.05 blue:0.075 alpha:0.90];
    [self.view addSubview:_topBar];

    UIView *topBarBorder = [[UIView alloc] init];
    topBarBorder.translatesAutoresizingMaskIntoConstraints = NO;
    topBarBorder.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.10];
    [_topBar addSubview:topBarBorder];

    UILabel *brandLabel = [[UILabel alloc] init];
    brandLabel.translatesAutoresizingMaskIntoConstraints = NO;
    brandLabel.text = @"🌀 Debian 13";
    brandLabel.font = [UIFont systemFontOfSize:12.5 weight:UIFontWeightBold];
    brandLabel.textColor = [UIColor whiteColor];
    [brandLabel setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    [_topBar addSubview:brandLabel];

    _bootStatusLabel = [[UILabel alloc] init];
    _bootStatusLabel.translatesAutoresizingMaskIntoConstraints = NO;
    _bootStatusLabel.text = @"▶ Starting Linux 7.3.4+...";
    _bootStatusLabel.font = [UIFont monospacedSystemFontOfSize:11.0 weight:UIFontWeightSemibold];
    _bootStatusLabel.textColor = [UIColor colorWithRed:0.35 green:0.88 blue:0.60 alpha:1.0];
    _bootStatusLabel.lineBreakMode = NSLineBreakByTruncatingTail;
    [_bootStatusLabel setContentCompressionResistancePriority:UILayoutPriorityDefaultLow forAxis:UILayoutConstraintAxisHorizontal];
    [_topBar addSubview:_bootStatusLabel];

    _telemetryLabel = [[UILabel alloc] init];
    _telemetryLabel.translatesAutoresizingMaskIntoConstraints = NO;
    _telemetryLabel.text = @"RAM 512M · aarch64";
    _telemetryLabel.font = [UIFont monospacedSystemFontOfSize:10.5 weight:UIFontWeightRegular];
    _telemetryLabel.textColor = [UIColor colorWithWhite:0.70 alpha:1.0];
    [_telemetryLabel setContentCompressionResistancePriority:UILayoutPriorityDefaultLow forAxis:UILayoutConstraintAxisHorizontal];
    [_topBar addSubview:_telemetryLabel];

    _showDesktopButton = [UIButton buttonWithType:UIButtonTypeSystem];
    _showDesktopButton.translatesAutoresizingMaskIntoConstraints = NO;
    [_showDesktopButton setTitle:@"🏠 桌面" forState:UIControlStateNormal];
    _showDesktopButton.titleLabel.font = [UIFont systemFontOfSize:11.0 weight:UIFontWeightSemibold];
    [_showDesktopButton setTitleColor:[UIColor colorWithRed:0.98 green:0.82 blue:0.35 alpha:1.0] forState:UIControlStateNormal];
    _showDesktopButton.backgroundColor = [UIColor colorWithRed:0.24 green:0.18 blue:0.08 alpha:1.0];
    _showDesktopButton.layer.cornerRadius = 5;
    _showDesktopButton.contentEdgeInsets = UIEdgeInsetsMake(3, 7, 3, 7);
    [_showDesktopButton setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    [_showDesktopButton addTarget:self action:@selector(toggleShowDesktop) forControlEvents:UIControlEventTouchUpInside];
    [_topBar addSubview:_showDesktopButton];

    _quadDesktopButton = [UIButton buttonWithType:UIButtonTypeSystem];
    _quadDesktopButton.translatesAutoresizingMaskIntoConstraints = NO;
    [_quadDesktopButton setTitle:@"❖ 四窗" forState:UIControlStateNormal];
    _quadDesktopButton.titleLabel.font = [UIFont systemFontOfSize:11.0 weight:UIFontWeightSemibold];
    [_quadDesktopButton setTitleColor:[UIColor colorWithRed:0.45 green:0.90 blue:0.68 alpha:1.0] forState:UIControlStateNormal];
    _quadDesktopButton.backgroundColor = [UIColor colorWithRed:0.10 green:0.22 blue:0.18 alpha:1.0];
    _quadDesktopButton.layer.cornerRadius = 5;
    _quadDesktopButton.contentEdgeInsets = UIEdgeInsetsMake(3, 7, 3, 7);
    [_quadDesktopButton setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    [_quadDesktopButton addTarget:self action:@selector(openQuadWorkspace) forControlEvents:UIControlEventTouchUpInside];
    [_topBar addSubview:_quadDesktopButton];

    _tileButton = [UIButton buttonWithType:UIButtonTypeSystem];
    _tileButton.translatesAutoresizingMaskIntoConstraints = NO;
    [_tileButton setTitle:@"⊞ 分屏" forState:UIControlStateNormal];
    _tileButton.titleLabel.font = [UIFont systemFontOfSize:11.0 weight:UIFontWeightSemibold];
    [_tileButton setTitleColor:[UIColor colorWithWhite:0.92 alpha:1.0] forState:UIControlStateNormal];
    _tileButton.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.10];
    _tileButton.layer.cornerRadius = 5;
    _tileButton.contentEdgeInsets = UIEdgeInsetsMake(3, 7, 3, 7);
    [_tileButton setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    [_tileButton addTarget:self action:@selector(tileVisibleWindows) forControlEvents:UIControlEventTouchUpInside];
    [_topBar addSubview:_tileButton];

    _rotateButton = [UIButton buttonWithType:UIButtonTypeSystem];
    _rotateButton.translatesAutoresizingMaskIntoConstraints = NO;
    [_rotateButton setTitle:@"⟳ 横竖屏" forState:UIControlStateNormal];
    _rotateButton.titleLabel.font = [UIFont systemFontOfSize:11.0 weight:UIFontWeightSemibold];
    [_rotateButton setTitleColor:[UIColor colorWithRed:0.35 green:0.82 blue:0.98 alpha:1.0] forState:UIControlStateNormal];
    _rotateButton.backgroundColor = [UIColor colorWithRed:0.12 green:0.20 blue:0.30 alpha:1.0];
    _rotateButton.layer.cornerRadius = 5;
    _rotateButton.contentEdgeInsets = UIEdgeInsetsMake(3, 7, 3, 7);
    [_rotateButton setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    [_rotateButton addTarget:self action:@selector(toggleOrientation) forControlEvents:UIControlEventTouchUpInside];
    [_topBar addSubview:_rotateButton];

    // Workspace area (#workspace)
    _workspaceView = [[UIView alloc] init];
    _workspaceView.translatesAutoresizingMaskIntoConstraints = NO;
    _workspaceView.backgroundColor = [UIColor clearColor];
    [self.view addSubview:_workspaceView];

    // Desktop Shortcut Icons on the left side of the wallpaper
    _desktopIconsStack = [[UIStackView alloc] init];
    _desktopIconsStack.translatesAutoresizingMaskIntoConstraints = NO;
    _desktopIconsStack.axis = UILayoutConstraintAxisVertical;
    _desktopIconsStack.spacing = 12;
    _desktopIconsStack.alignment = UIStackViewAlignmentCenter;
    [_workspaceView addSubview:_desktopIconsStack];

    NSArray<NSDictionary *> *desktopShortcuts = @[
        @{@"title": @"GUI 桌面", @"symbol": @"display", @"color": [UIColor colorWithRed:0.65 green:0.45 blue:0.98 alpha:1.0], @"act": @"app:fbdesktop"},
        @{@"title": @"终端 CLI", @"symbol": @"terminal.fill", @"color": [UIColor colorWithRed:0.20 green:0.75 blue:0.95 alpha:1.0], @"act": @"win:terminal"},
        @{@"title": @"文件管理", @"symbol": @"folder.fill", @"color": [UIColor colorWithRed:0.25 green:0.82 blue:0.62 alpha:1.0], @"act": @"win:files"},
        @{@"title": @"系统监控", @"symbol": @"waveform.path.ecg", @"color": [UIColor colorWithRed:0.96 green:0.62 blue:0.25 alpha:1.0], @"act": @"win:monitor"},
        @{@"title": @"BusyBox", @"symbol": @"shippingbox.fill", @"color": [UIColor colorWithRed:0.98 green:0.78 blue:0.22 alpha:1.0], @"act": @"app:busybox"},
        @{@"title": @"应用中心", @"symbol": @"square.grid.2x2.fill", @"color": [UIColor colorWithRed:0.35 green:0.85 blue:0.98 alpha:1.0], @"act": @"launcher"},
        @{@"title": @"Glimmer", @"symbol": @"gamecontroller.fill", @"color": [UIColor colorWithRed:0.95 green:0.38 blue:0.58 alpha:1.0], @"act": @"app:glimmer"},
        @{@"title": @"htop", @"symbol": @"chart.bar.xaxis", @"color": [UIColor colorWithRed:0.40 green:0.88 blue:0.45 alpha:1.0], @"act": @"app:htop"}
    ];

    for (NSDictionary *sc in desktopShortcuts) {
        UIControl *tile = [self createDesktopShortcutWithTitle:sc[@"title"] symbol:sc[@"symbol"] tint:sc[@"color"] actionId:sc[@"act"]];
        [_desktopIconsStack addArrangedSubview:tile];
    }

    // Bottom Dock (#dock) wrapped in UIScrollView so it fits narrow portrait & wide landscape
    _dockPill = [[UIView alloc] init];
    _dockPill.translatesAutoresizingMaskIntoConstraints = NO;
    _dockPill.backgroundColor = [UIColor colorWithRed:0.07 green:0.085 blue:0.125 alpha:0.94];
    _dockPill.layer.cornerRadius = 15;
    _dockPill.layer.borderWidth = 1.0;
    _dockPill.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.14].CGColor;
    _dockPill.clipsToBounds = YES;
    [self.view addSubview:_dockPill];

    _dockScroll = [[UIScrollView alloc] init];
    _dockScroll.translatesAutoresizingMaskIntoConstraints = NO;
    _dockScroll.showsHorizontalScrollIndicator = NO;
    [_dockPill addSubview:_dockScroll];

    _dockStack = [[UIStackView alloc] init];
    _dockStack.translatesAutoresizingMaskIntoConstraints = NO;
    _dockStack.axis = UILayoutConstraintAxisHorizontal;
    _dockStack.spacing = 6;
    _dockStack.alignment = UIStackViewAlignmentCenter;
    [_dockScroll addSubview:_dockStack];

    NSArray<NSDictionary *> *dockItems = @[
        @{@"title": @"Apps", @"symbol": @"square.grid.3x3.fill", @"act": @"launcher"},
        @{@"title": @"Terminal", @"symbol": @"terminal.fill", @"act": @"win:terminal"},
        @{@"title": @"Display", @"symbol": @"display", @"act": @"win:display"},
        @{@"title": @"Files", @"symbol": @"folder.fill", @"act": @"win:files"},
        @{@"title": @"htop", @"symbol": @"chart.bar.fill", @"act": @"app:htop"},
        @{@"title": @"System", @"symbol": @"cpu.fill", @"act": @"win:monitor"}
    ];

    for (NSDictionary *di in dockItems) {
        UIButton *btn = [UIButton buttonWithType:UIButtonTypeSystem];
        btn.translatesAutoresizingMaskIntoConstraints = NO;
        UIImageSymbolConfiguration *cfg = [UIImageSymbolConfiguration configurationWithPointSize:13 weight:UIFontWeightSemibold];
        [btn setImage:[UIImage systemImageNamed:di[@"symbol"] withConfiguration:cfg] forState:UIControlStateNormal];
        [btn setTitle:[NSString stringWithFormat:@" %@", di[@"title"]] forState:UIControlStateNormal];
        btn.titleLabel.font = [UIFont systemFontOfSize:11.0 weight:UIFontWeightSemibold];
        btn.tintColor = [UIColor colorWithWhite:0.94 alpha:1.0];
        btn.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.07];
        btn.layer.cornerRadius = 9;
        btn.contentEdgeInsets = UIEdgeInsetsMake(5, 8, 5, 8);
        btn.accessibilityIdentifier = di[@"act"];
        [btn addTarget:self action:@selector(handleShortcutAction:) forControlEvents:UIControlEventTouchUpInside];
        [_dockStack addArrangedSubview:btn];
    }

    UILayoutGuide *safe = self.view.safeAreaLayoutGuide;
    NSLayoutConstraint *dockWidthMatch = [_dockPill.widthAnchor constraintEqualToAnchor:_dockStack.widthAnchor constant:16];
    dockWidthMatch.priority = UILayoutPriorityDefaultHigh;

    [NSLayoutConstraint activateConstraints:@[
        [_topBar.topAnchor constraintEqualToAnchor:safe.topAnchor],
        [_topBar.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [_topBar.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
        [_topBar.heightAnchor constraintEqualToConstant:32],

        [topBarBorder.leadingAnchor constraintEqualToAnchor:_topBar.leadingAnchor],
        [topBarBorder.trailingAnchor constraintEqualToAnchor:_topBar.trailingAnchor],
        [topBarBorder.bottomAnchor constraintEqualToAnchor:_topBar.bottomAnchor],
        [topBarBorder.heightAnchor constraintEqualToConstant:1],

        [brandLabel.leadingAnchor constraintEqualToAnchor:_topBar.leadingAnchor constant:10],
        [brandLabel.centerYAnchor constraintEqualToAnchor:_topBar.centerYAnchor],

        [_bootStatusLabel.leadingAnchor constraintEqualToAnchor:brandLabel.trailingAnchor constant:8],
        [_bootStatusLabel.centerYAnchor constraintEqualToAnchor:_topBar.centerYAnchor],
        [_bootStatusLabel.trailingAnchor constraintLessThanOrEqualToAnchor:_showDesktopButton.leadingAnchor constant:-6],
        [_showDesktopButton.trailingAnchor constraintEqualToAnchor:_quadDesktopButton.leadingAnchor constant:-5],
        [_showDesktopButton.centerYAnchor constraintEqualToAnchor:_topBar.centerYAnchor],

        [_rotateButton.trailingAnchor constraintEqualToAnchor:_topBar.trailingAnchor constant:-8],
        [_rotateButton.centerYAnchor constraintEqualToAnchor:_topBar.centerYAnchor],

        [_tileButton.trailingAnchor constraintEqualToAnchor:_rotateButton.leadingAnchor constant:-5],
        [_tileButton.centerYAnchor constraintEqualToAnchor:_topBar.centerYAnchor],

        [_quadDesktopButton.trailingAnchor constraintEqualToAnchor:_tileButton.leadingAnchor constant:-5],
        [_quadDesktopButton.centerYAnchor constraintEqualToAnchor:_topBar.centerYAnchor],

        [_telemetryLabel.trailingAnchor constraintEqualToAnchor:_showDesktopButton.leadingAnchor constant:-8],
        [_telemetryLabel.centerYAnchor constraintEqualToAnchor:_topBar.centerYAnchor],

        [_workspaceView.topAnchor constraintEqualToAnchor:_topBar.bottomAnchor],
        [_workspaceView.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor],
        [_workspaceView.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor],
        [_workspaceView.bottomAnchor constraintEqualToAnchor:_dockPill.topAnchor constant:-4],

        [_desktopIconsStack.topAnchor constraintEqualToAnchor:_workspaceView.topAnchor constant:12],
        [_desktopIconsStack.leadingAnchor constraintEqualToAnchor:_workspaceView.leadingAnchor constant:10],
        [_desktopIconsStack.widthAnchor constraintEqualToConstant:68],

        [_dockPill.centerXAnchor constraintEqualToAnchor:self.view.centerXAnchor],
        [_dockPill.leadingAnchor constraintGreaterThanOrEqualToAnchor:safe.leadingAnchor constant:8],
        [_dockPill.trailingAnchor constraintLessThanOrEqualToAnchor:safe.trailingAnchor constant:-8],
        dockWidthMatch,
        [_dockPill.bottomAnchor constraintEqualToAnchor:safe.bottomAnchor constant:-4],
        [_dockPill.heightAnchor constraintEqualToConstant:42],

        [_dockScroll.topAnchor constraintEqualToAnchor:_dockPill.topAnchor],
        [_dockScroll.bottomAnchor constraintEqualToAnchor:_dockPill.bottomAnchor],
        [_dockScroll.leadingAnchor constraintEqualToAnchor:_dockPill.leadingAnchor constant:8],
        [_dockScroll.trailingAnchor constraintEqualToAnchor:_dockPill.trailingAnchor constant:-8],

        [_dockStack.leadingAnchor constraintEqualToAnchor:_dockScroll.leadingAnchor],
        [_dockStack.trailingAnchor constraintEqualToAnchor:_dockScroll.trailingAnchor],
        [_dockStack.centerYAnchor constraintEqualToAnchor:_dockScroll.centerYAnchor],
        [_dockStack.heightAnchor constraintEqualToAnchor:_dockScroll.heightAnchor]
    ]];
}

- (UIControl *)createDesktopShortcutWithTitle:(NSString *)title symbol:(NSString *)symbol tint:(UIColor *)tint actionId:(NSString *)actionId {
    UIControl *ctrl = [[UIControl alloc] init];
    ctrl.translatesAutoresizingMaskIntoConstraints = NO;
    ctrl.accessibilityIdentifier = actionId;
    [ctrl addTarget:self action:@selector(handleShortcutAction:) forControlEvents:UIControlEventTouchUpInside];

    UIView *iconBox = [[UIView alloc] init];
    iconBox.translatesAutoresizingMaskIntoConstraints = NO;
    iconBox.backgroundColor = [UIColor colorWithRed:0.09 green:0.11 blue:0.16 alpha:0.88];
    iconBox.layer.cornerRadius = 11;
    iconBox.layer.borderWidth = 1.0;
    iconBox.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.14].CGColor;
    iconBox.userInteractionEnabled = NO;
    [ctrl addSubview:iconBox];

    UIImageView *iv = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:symbol]];
    iv.translatesAutoresizingMaskIntoConstraints = NO;
    iv.tintColor = tint;
    iv.contentMode = UIViewContentModeScaleAspectFit;
    [iconBox addSubview:iv];

    UILabel *lbl = [[UILabel alloc] init];
    lbl.translatesAutoresizingMaskIntoConstraints = NO;
    lbl.text = title;
    lbl.font = [UIFont systemFontOfSize:10.0 weight:UIFontWeightMedium];
    lbl.textColor = [UIColor colorWithWhite:0.92 alpha:1.0];
    lbl.textAlignment = NSTextAlignmentCenter;
    [ctrl addSubview:lbl];

    [NSLayoutConstraint activateConstraints:@[
        [ctrl.widthAnchor constraintEqualToConstant:64],
        [ctrl.heightAnchor constraintEqualToConstant:58],
        [iconBox.topAnchor constraintEqualToAnchor:ctrl.topAnchor],
        [iconBox.centerXAnchor constraintEqualToAnchor:ctrl.centerXAnchor],
        [iconBox.widthAnchor constraintEqualToConstant:38],
        [iconBox.heightAnchor constraintEqualToConstant:38],
        [iv.centerXAnchor constraintEqualToAnchor:iconBox.centerXAnchor],
        [iv.centerYAnchor constraintEqualToAnchor:iconBox.centerYAnchor],
        [iv.widthAnchor constraintEqualToConstant:20],
        [iv.heightAnchor constraintEqualToConstant:20],
        [lbl.topAnchor constraintEqualToAnchor:iconBox.bottomAnchor constant:3],
        [lbl.leadingAnchor constraintEqualToAnchor:ctrl.leadingAnchor],
        [lbl.trailingAnchor constraintEqualToAnchor:ctrl.trailingAnchor]
    ]];
    return ctrl;
}

- (void)setupDesktopWindows {
    __weak typeof(self) weakSelf = self;

    // 1. Terminal Window (Open by default)
    _terminalWindow = [[UKWindowView alloc] initWithWindowId:@"terminal"
                                                       title:@"Debian Terminal — user@unkernel: ~"
                                                  iconSymbol:@"terminal.fill"
                                                       frame:CGRectMake(84, 12, 680, 420)];
    _terminalWindow.delegate = self;
    _terminalView = [[UKTerminalView alloc] initWithFrame:_terminalWindow.contentContainer.bounds];
    _terminalView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    _terminalView.onTitleChanged = ^(NSString *title) {
        weakSelf.terminalWindow.title = [NSString stringWithFormat:@"Debian Terminal — %@", title];
    };
    _terminalView.onRequestOpenDisplay = ^{
        [weakSelf showAndFocusWindow:weakSelf.displayWindow];
    };
    [_terminalWindow.contentContainer addSubview:_terminalView];
    [_workspaceView addSubview:_terminalWindow];

    // 2. Linux Framebuffer Display Window (/dev/fb0)
    _displayWindow = [[UKWindowView alloc] initWithWindowId:@"display"
                                                      title:@"Linux Display (/dev/fb0 · kwfb + kwinput)"
                                                 iconSymbol:@"display"
                                                      frame:CGRectMake(140, 40, 560, 390)];
    _displayWindow.delegate = self;
    _displayWindow.hidden = NO;
    _framebufferView = [[UKFramebufferView alloc] initWithFrame:_displayWindow.contentContainer.bounds];
    _framebufferView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [_displayWindow.contentContainer addSubview:_framebufferView];
    [_workspaceView addSubview:_displayWindow];

    // 3. Debian File Manager Window
    _filesWindow = [[UKWindowView alloc] initWithWindowId:@"files"
                                                    title:@"Debian Files — /home/user"
                                               iconSymbol:@"folder.fill"
                                                    frame:CGRectMake(110, 30, 540, 380)];
    _filesWindow.delegate = self;
    _filesWindow.hidden = YES;
    _fileManagerView = [[UKFileManagerView alloc] initWithFrame:_filesWindow.contentContainer.bounds];
    _fileManagerView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [_filesWindow.contentContainer addSubview:_fileManagerView];
    [_workspaceView addSubview:_filesWindow];

    // 4. Linux System Monitor Window
    _monitorWindow = [[UKWindowView alloc] initWithWindowId:@"monitor"
                                                      title:@"System Monitor — Linux 7.3.4+ (wasm2c)"
                                                 iconSymbol:@"waveform.path.ecg"
                                                      frame:CGRectMake(130, 50, 560, 380)];
    _monitorWindow.delegate = self;
    _monitorWindow.hidden = YES;
    _systemMonitorView = [[UKSystemMonitorView alloc] initWithFrame:_monitorWindow.contentContainer.bounds];
    _systemMonitorView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [_monitorWindow.contentContainer addSubview:_systemMonitorView];
    [_workspaceView addSubview:_monitorWindow];

    _terminalWindow.hidden = YES;
    _allWindows = @[_displayWindow, _terminalWindow, _filesWindow, _monitorWindow];
    [self showAndFocusWindow:_displayWindow];
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    CGSize ws = _workspaceView.bounds.size;
    if (ws.width < 100 || ws.height < 100) return;

    BOOL isWide = (ws.width >= 600);
    _telemetryLabel.hidden = (ws.width < 780);

    if (!_didInitialLayout) {
        _didInitialLayout = YES;
        [self adaptWindowsToWorkspaceSize:ws isLandscape:isWide];
    }
}

- (void)viewWillTransitionToSize:(CGSize)size withTransitionCoordinator:(id<UIViewControllerTransitionCoordinator>)coordinator {
    [super viewWillTransitionToSize:size withTransitionCoordinator:coordinator];
    [coordinator animateAlongsideTransition:^(id<UIViewControllerTransitionCoordinatorContext> context) {
        [self.view layoutIfNeeded];
        [self.wallpaperView setNeedsDisplay];
        CGSize ws = self.workspaceView.bounds.size;
        BOOL isWide = (ws.width >= 600);
        [self adaptWindowsToWorkspaceSize:ws isLandscape:isWide];
    } completion:nil];
}

- (void)adaptWindowsToWorkspaceSize:(CGSize)ws isLandscape:(BOOL)isLandscape {
    // Keep the workspace clean so the Debian 13 (/dev/fb0) Graphical Desktop fills the screen with 1:1 touch precision
    _desktopIconsStack.hidden = YES;
    CGFloat availW = MAX(260.0, ws.width - 8.0);
    CGFloat availH = MAX(220.0, ws.height - 8.0);

    _displayWindow.frame = CGRectMake(4, 4, availW, availH);
    _displayWindow.isMaximized = YES;

    if (isLandscape) {
        _terminalWindow.frame = CGRectMake(48, 24, availW * 0.82, availH * 0.84);
        _filesWindow.frame    = CGRectMake(64, 32, availW * 0.80, availH * 0.82);
        _monitorWindow.frame  = CGRectMake(80, 40, availW * 0.80, availH * 0.82);
    } else {
        _terminalWindow.frame = CGRectMake(8, 28, availW - 8, availH * 0.78);
        _filesWindow.frame    = CGRectMake(8, 36, availW - 8, availH * 0.78);
        _monitorWindow.frame  = CGRectMake(8, 44, availW - 8, availH * 0.78);
    }
    for (UKWindowView *win in _allWindows) {
        win.restoredFrame = win.frame;
    }
}

- (void)toggleShowDesktop {
    _terminalWindow.hidden = YES;
    _filesWindow.hidden = YES;
    _monitorWindow.hidden = YES;
    [self showAndFocusWindow:_displayWindow];
    CGSize ws = _workspaceView.bounds.size;
    _displayWindow.frame = CGRectMake(4, 4, ws.width - 8, ws.height - 8);
    _displayWindow.isMaximized = YES;
}

- (void)openQuadWorkspace {
    for (UKWindowView *w in _allWindows) {
        w.hidden = NO;
        w.isMinimized = NO;
        w.isMaximized = NO;
    }
    [_fileManagerView refreshCurrentDirectory];
    [_systemMonitorView refreshTelemetry];
    if (![UKKernelBridge sharedBridge].isFramebufferAttached) {
        [[UKKernelBridge sharedBridge] execCommand:@"glimmer --no-sound" completion:^(NSString *o, NSString *e, int c) {}];
    }

    CGSize ws = _workspaceView.bounds.size;
    BOOL isWide = (ws.width >= 600);
    CGFloat leftPad = isWide ? 82.0 : 6.0;
    CGFloat availW = ws.width - leftPad - 8.0;
    CGFloat availH = ws.height - 12.0;

    [UIView animateWithDuration:0.25 animations:^{
        if (isWide) {
            CGFloat colW = (availW - 8.0) / 2.0;
            CGFloat rowH = (availH - 8.0) / 2.0;
            self.terminalWindow.frame = CGRectMake(leftPad, 4, colW, rowH);
            self.displayWindow.frame  = CGRectMake(leftPad + colW + 8.0, 4, colW, rowH);
            self.filesWindow.frame    = CGRectMake(leftPad, 4 + rowH + 8.0, colW, rowH);
            self.monitorWindow.frame  = CGRectMake(leftPad + colW + 8.0, 4 + rowH + 8.0, colW, rowH);
        } else {
            CGFloat rowH = (availH - 12.0) / 3.0;
            self.terminalWindow.frame = CGRectMake(6, 4, availW, rowH);
            self.displayWindow.frame  = CGRectMake(6, 4 + rowH + 6.0, availW, rowH);
            self.filesWindow.frame    = CGRectMake(6, 4 + (rowH + 6.0) * 2.0, availW, rowH);
            self.monitorWindow.hidden = YES;
        }
        for (UKWindowView *w in self.allWindows) {
            w.restoredFrame = w.frame;
        }
    }];
}

- (void)tileVisibleWindows {
    NSMutableArray<UKWindowView *> *vis = [NSMutableArray array];
    for (UKWindowView *w in _allWindows) {
        if (!w.hidden && !w.isMinimized) [vis addObject:w];
    }
    if (vis.count <= 1) {
        _filesWindow.hidden = NO;
        _filesWindow.isMinimized = NO;
        [_fileManagerView refreshCurrentDirectory];
        if (![vis containsObject:_filesWindow]) [vis addObject:_filesWindow];
    }

    CGSize ws = _workspaceView.bounds.size;
    BOOL isLandscape = (ws.width > ws.height);
    CGFloat leftPad = (ws.width >= 600) ? 82.0 : 6.0;
    CGFloat availW = ws.width - leftPad - 8.0;
    CGFloat availH = ws.height - 12.0;

    [UIView animateWithDuration:0.22 animations:^{
        if (isLandscape) {
            CGFloat sliceW = (availW - 8.0 * (vis.count - 1)) / vis.count;
            for (NSUInteger i = 0; i < vis.count; i++) {
                UKWindowView *w = vis[i];
                w.isMaximized = NO;
                w.frame = CGRectMake(leftPad + i * (sliceW + 8.0), 6.0, sliceW, availH);
                w.restoredFrame = w.frame;
            }
        } else {
            CGFloat sliceH = (availH - 8.0 * (vis.count - 1)) / vis.count;
            for (NSUInteger i = 0; i < vis.count; i++) {
                UKWindowView *w = vis[i];
                w.isMaximized = NO;
                w.frame = CGRectMake(6.0, 6.0 + i * (sliceH + 8.0), availW, sliceH);
                w.restoredFrame = w.frame;
            }
        }
    }];
}

- (void)toggleOrientation {
    UIWindowScene *scene = self.view.window.windowScene;
    BOOL currentlyLandscape = (self.view.bounds.size.width > self.view.bounds.size.height);
    if (scene && @available(iOS 16.0, *)) {
        UIInterfaceOrientationMask targetMask = currentlyLandscape
            ? UIInterfaceOrientationMaskPortrait
            : UIInterfaceOrientationMaskLandscapeRight;
        UIWindowSceneGeometryPreferencesIOS *prefs = [[UIWindowSceneGeometryPreferencesIOS alloc] initWithInterfaceOrientations:targetMask];
        [scene requestGeometryUpdateWithPreferences:prefs errorHandler:^(NSError *error) {}];
    }
}

- (void)handleShortcutAction:(UIControl *)sender {
    NSString *act = sender.accessibilityIdentifier;
    if ([act isEqualToString:@"win:terminal"]) {
        [self showAndFocusWindow:_terminalWindow];
    } else if ([act isEqualToString:@"win:display"]) {
        [self showAndFocusWindow:_displayWindow];
    } else if ([act isEqualToString:@"win:files"]) {
        [self showAndFocusWindow:_filesWindow];
        [_fileManagerView refreshCurrentDirectory];
    } else if ([act isEqualToString:@"win:monitor"]) {
        [self showAndFocusWindow:_monitorWindow];
        [_systemMonitorView refreshTelemetry];
    } else if ([act isEqualToString:@"app:fbdesktop"]) {
        _showingCleanDesktop = NO;
        [self showAndFocusWindow:_displayWindow];
        [[UKKernelBridge sharedBridge] execCommand:@"killall glimmer 2>/dev/null; pgrep -x uk-fb-desktop >/dev/null || (nohup /usr/local/bin/uk-fb-desktop >/dev/null 2>&1 &)" completion:^(NSString *o, NSString *e, int c) {}];
    } else if ([act isEqualToString:@"app:busybox"]) {
        _showingCleanDesktop = NO;
        [self showAndFocusWindow:_terminalWindow];
        [_terminalView runCommandInActiveTab:@"busybox | head -n 18 && echo '=== BusyBox 305 Applets Ready ===' && busybox --list | paste - - - - - - | head -n 12"];
    } else if ([act isEqualToString:@"app:glimmer"]) {
        _showingCleanDesktop = NO;
        [self showAndFocusWindow:_displayWindow];
        [[UKKernelBridge sharedBridge] execCommand:@"killall uk-fb-desktop 2>/dev/null; nohup glimmer --no-sound >/dev/null 2>&1 &" completion:^(NSString *o, NSString *e, int c) {}];
    } else if ([act isEqualToString:@"app:htop"]) {
        [self showAndFocusWindow:_terminalWindow];
        [_terminalView openNewTabWithCommand:@"htop" title:@"htop"];
    } else if ([act isEqualToString:@"launcher"]) {
        [self toggleAppLauncherOverlay];
    }
}

- (void)toggleAppLauncherOverlay {
    if (_launcherOverlay) {
        [_launcherOverlay removeFromSuperview];
        _launcherOverlay = nil;
        return;
    }

    UIView *overlay = [[UIView alloc] initWithFrame:_workspaceView.bounds];
    overlay.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    overlay.backgroundColor = [UIColor colorWithRed:0.03 green:0.04 blue:0.07 alpha:0.92];
    [_workspaceView addSubview:overlay];
    _launcherOverlay = overlay;

    UILabel *header = [[UILabel alloc] init];
    header.translatesAutoresizingMaskIntoConstraints = NO;
    header.text = @"Debian 13 (Trixie) 应用启动器";
    header.font = [UIFont systemFontOfSize:17 weight:UIFontWeightBold];
    header.textColor = [UIColor whiteColor];
    [overlay addSubview:header];

    UIStackView *grid = [[UIStackView alloc] init];
    grid.translatesAutoresizingMaskIntoConstraints = NO;
    grid.axis = UILayoutConstraintAxisVertical;
    grid.spacing = 10;
    [overlay addSubview:grid];

    NSArray<NSDictionary *> *apps = @[
        @{@"title": @"🖥 Debian 13 图形桌面环境 (系统仪表盘 / 2048游戏 / 触控画板 / 计算器)", @"cmd": @"app:fbdesktop"},
        @{@"title": @"🧰 BusyBox 全家桶 (305 个内置 Linux 工具 + tree / bc / xxd / vi)", @"cmd": @"app:busybox"},
        @{@"title": @"🌀 Neofetch 系统全景信息 & 硬件概览", @"cmd": @"pty:neofetch && exec bash"},
        @{@"title": @"📦 Pkg 应用包管理器 (查看内置软件 & 在线 apt 安装)", @"cmd": @"pty:pkg list && exec bash"},
        @{@"title": @"🚀 Sysbench-Lite 处理器与内存带宽基准测试", @"cmd": @"pty:sysbench-lite && exec bash"},
        @{@"title": @"🌐 虚拟网卡 eth0 (SLIRP NAT) 连通性与 Ping 测试", @"cmd": @"pty:ip -4 addr show eth0 && ping -c 3 10.0.2.2 && exec bash"},
        @{@"title": @"🎮 Glimmer Meadow (/dev/fb0 帧缓冲 3D 游戏)", @"cmd": @"app:glimmer"},
        @{@"title": @"📂 Debian 文件管理器 (实时浏览修改根文件系统与 /data)", @"cmd": @"win:files"},
        @{@"title": @"📊 htop 交互式进程监控器 (新终端标签页)", @"cmd": @"app:htop"},
        @{@"title": @"🔬 Linux 7.3.4 内核与协程监控面板", @"cmd": @"win:monitor"}
    ];

    for (NSDictionary *app in apps) {
        UIButton *b = [UIButton buttonWithType:UIButtonTypeSystem];
        [b setTitle:app[@"title"] forState:UIControlStateNormal];
        b.titleLabel.font = [UIFont systemFontOfSize:13.5 weight:UIFontWeightSemibold];
        b.contentHorizontalAlignment = UIControlContentHorizontalAlignmentLeft;
        [b setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
        b.backgroundColor = [UIColor colorWithRed:0.11 green:0.14 blue:0.20 alpha:1.0];
        b.layer.cornerRadius = 9;
        b.contentEdgeInsets = UIEdgeInsetsMake(10, 14, 10, 14);
        b.accessibilityIdentifier = app[@"cmd"];
        [b addTarget:self action:@selector(handleLauncherItemTap:) forControlEvents:UIControlEventTouchUpInside];
        [grid addArrangedSubview:b];
    }

    [NSLayoutConstraint activateConstraints:@[
        [header.topAnchor constraintEqualToAnchor:overlay.topAnchor constant:22],
        [header.centerXAnchor constraintEqualToAnchor:overlay.centerXAnchor],
        [grid.topAnchor constraintEqualToAnchor:header.bottomAnchor constant:16],
        [grid.centerXAnchor constraintEqualToAnchor:overlay.centerXAnchor],
        [grid.widthAnchor constraintLessThanOrEqualToAnchor:overlay.widthAnchor constant:-32]
    ]];
}

- (void)handleLauncherItemTap:(UIButton *)sender {
    NSString *cmd = sender.accessibilityIdentifier;
    [_launcherOverlay removeFromSuperview];
    _launcherOverlay = nil;

    if ([cmd hasPrefix:@"pty:"]) {
        NSString *shellCmd = [cmd substringFromIndex:4];
        [self showAndFocusWindow:_terminalWindow];
        [_terminalView openNewTabWithCommand:shellCmd title:shellCmd];
    } else {
        sender.accessibilityIdentifier = cmd;
        [self handleShortcutAction:sender];
    }
}

- (void)showAndFocusWindow:(UKWindowView *)window {
    window.hidden = NO;
    window.isMinimized = NO;
    [_workspaceView bringSubviewToFront:window];
    for (UKWindowView *w in _allWindows) {
        w.isFocusedWindow = (w == window);
    }
}

// --- UKWindowViewDelegate ---

- (void)windowDidRequestFocus:(UKWindowView *)window {
    [self showAndFocusWindow:window];
}

- (void)windowDidRequestClose:(UKWindowView *)window {
    window.isMinimized = YES;
    window.hidden = YES;
}

- (void)windowDidRequestMinimize:(UKWindowView *)window {
    window.isMinimized = YES;
    window.hidden = YES;
}

- (void)windowDidToggleMaximize:(UKWindowView *)window {
    CGSize ws = _workspaceView.bounds.size;
    [UIView animateWithDuration:0.2 animations:^{
        if (window.isMaximized) {
            window.isMaximized = NO;
            window.frame = window.restoredFrame;
        } else {
            window.restoredFrame = window.frame;
            window.isMaximized = YES;
            window.frame = CGRectMake(4, 4, ws.width - 8, ws.height - 8);
        }
    }];
}

// --- UKKernelBridgeDelegate ---


- (void)setupBootSplashOverlay {
    _bootSplashOverlay = [[UIView alloc] initWithFrame:self.view.bounds];
    _bootSplashOverlay.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    _bootSplashOverlay.backgroundColor = [UIColor blackColor];
    [self.view addSubview:_bootSplashOverlay];

    UIImageView *bgIv = [[UIImageView alloc] initWithImage:[UIImage imageNamed:@"BootSplash"]];
    bgIv.frame = _bootSplashOverlay.bounds;
    bgIv.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    bgIv.contentMode = UIViewContentModeScaleAspectFill;
    bgIv.clipsToBounds = YES;
    [_bootSplashOverlay addSubview:bgIv];

    UIView *card = [[UIView alloc] init];
    card.translatesAutoresizingMaskIntoConstraints = NO;
    card.backgroundColor = [UIColor colorWithRed:0.04 green:0.06 blue:0.10 alpha:0.86];
    card.layer.cornerRadius = 16.0;
    card.layer.borderWidth = 1.0;
    card.layer.borderColor = [UIColor colorWithRed:0.25 green:0.78 blue:0.98 alpha:0.35].CGColor;
    [_bootSplashOverlay addSubview:card];

    UILabel *titleLbl = [[UILabel alloc] init];
    titleLbl.translatesAutoresizingMaskIntoConstraints = NO;
    titleLbl.text = @"Debian GNU/Linux 13 (trixie)";
    titleLbl.font = [UIFont systemFontOfSize:17.0 weight:UIFontWeightBold];
    titleLbl.textColor = [UIColor whiteColor];
    titleLbl.textAlignment = NSTextAlignmentCenter;
    [card addSubview:titleLbl];

    _bootSplashStageLabel = [[UILabel alloc] init];
    _bootSplashStageLabel.translatesAutoresizingMaskIntoConstraints = NO;
    _bootSplashStageLabel.text = @"Initializing Unkernel 7.3.4+ (wasm2c Static Mach-O · ARM64 Coroutines)...";
    _bootSplashStageLabel.font = [UIFont monospacedSystemFontOfSize:11.0 weight:UIFontWeightMedium];
    _bootSplashStageLabel.textColor = [UIColor colorWithRed:0.42 green:0.84 blue:0.98 alpha:1.0];
    _bootSplashStageLabel.textAlignment = NSTextAlignmentCenter;
    _bootSplashStageLabel.numberOfLines = 2;
    [card addSubview:_bootSplashStageLabel];

    _bootProgressView = [[UIProgressView alloc] initWithProgressViewStyle:UIProgressViewStyleBar];
    _bootProgressView.translatesAutoresizingMaskIntoConstraints = NO;
    _bootProgressView.progressTintColor = [UIColor colorWithRed:0.92 green:0.18 blue:0.44 alpha:1.0];
    _bootProgressView.trackTintColor = [UIColor colorWithWhite:1.0 alpha:0.14];
    _bootProgressView.layer.cornerRadius = 3.0;
    _bootProgressView.clipsToBounds = YES;
    _bootProgressView.progress = 0.20;
    [card addSubview:_bootProgressView];

    [NSLayoutConstraint activateConstraints:@[
        [card.centerXAnchor constraintEqualToAnchor:_bootSplashOverlay.centerXAnchor],
        [card.bottomAnchor constraintEqualToAnchor:_bootSplashOverlay.safeAreaLayoutGuide.bottomAnchor constant:-36],
        [card.widthAnchor constraintLessThanOrEqualToAnchor:_bootSplashOverlay.widthAnchor constant:-36],
        [card.widthAnchor constraintGreaterThanOrEqualToConstant:300],

        [titleLbl.topAnchor constraintEqualToAnchor:card.topAnchor constant:16],
        [titleLbl.leadingAnchor constraintEqualToAnchor:card.leadingAnchor constant:18],
        [titleLbl.trailingAnchor constraintEqualToAnchor:card.trailingAnchor constant:-18],

        [_bootSplashStageLabel.topAnchor constraintEqualToAnchor:titleLbl.bottomAnchor constant:6],
        [_bootSplashStageLabel.leadingAnchor constraintEqualToAnchor:card.leadingAnchor constant:16],
        [_bootSplashStageLabel.trailingAnchor constraintEqualToAnchor:card.trailingAnchor constant:-16],

        [_bootProgressView.topAnchor constraintEqualToAnchor:_bootSplashStageLabel.bottomAnchor constant:12],
        [_bootProgressView.leadingAnchor constraintEqualToAnchor:card.leadingAnchor constant:20],
        [_bootProgressView.trailingAnchor constraintEqualToAnchor:card.trailingAnchor constant:-20],
        [_bootProgressView.heightAnchor constraintEqualToConstant:6],
        [_bootProgressView.bottomAnchor constraintEqualToAnchor:card.bottomAnchor constant:-16]
    ]];

    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(300 * NSEC_PER_MSEC)), dispatch_get_main_queue(), ^{
        [self.bootProgressView setProgress:0.65 animated:YES];
        self.bootSplashStageLabel.text = @"Mounting /dev/wda (debian.erofs) & /dev/wdb (4GB ext4 COW)...";
    });
}

- (void)dismissBootSplashOverlayIfNeeded {
    if (!_bootSplashOverlay) return;
    [_bootProgressView setProgress:1.0 animated:YES];
    _bootSplashStageLabel.text = @"Debian 13 Desktop Ready · Starting X/Terminal Session...";
    NSArray<NSString *> *args = [NSProcessInfo processInfo].arguments;
    NSTimeInterval holdDelay = [args containsObject:@"--show-splash"] ? 4.0 : 1.1;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(holdDelay * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        UIView *splash = self.bootSplashOverlay;
        self.bootSplashOverlay = nil;
        [UIView animateWithDuration:0.45 delay:0 options:UIViewAnimationOptionCurveEaseInOut animations:^{
            splash.alpha = 0.0;
            splash.transform = CGAffineTransformMakeScale(1.04, 1.04);
        } completion:^(BOOL finished) {
            [splash removeFromSuperview];
        }];
    });
}

- (void)kernelDidUpdateState:(UKKernelState)state statusMessage:(NSString *)message {
    _bootStatusLabel.text = [NSString stringWithFormat:@"▶ %@", message];
    if (state == UKKernelStateRunning && !_didRunBootHook) {
        _didRunBootHook = YES;
        [self dismissBootSplashOverlayIfNeeded];

        // 1. Auto-launch the /dev/fb0 graphical desktop environment (uk-fb-desktop)
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(250 * NSEC_PER_MSEC)), dispatch_get_main_queue(), ^{
            [[UKKernelBridge sharedBridge] execCommand:@"nohup /usr/local/bin/uk-fb-desktop >/dev/null 2>&1 &" completion:^(NSString *o, NSString *e, int c) {}];
            [self.terminalView runCommandInActiveTab:@"neofetch"];
        });

        // 2. Run automated verification suite when --autotest is passed (or UK_AUTOTEST=1)
        NSArray<NSString *> *bootArgs = [NSProcessInfo processInfo].arguments;
        NSDictionary<NSString *, NSString *> *env = [NSProcessInfo processInfo].environment;
        if ([bootArgs containsObject:@"--autotest"] || [env[@"UK_AUTOTEST"] isEqualToString:@"1"]) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1800 * NSEC_PER_MSEC)), dispatch_get_main_queue(), ^{
            NSString *verifyCmd =
                @"echo '=== AUTOTEST START ===' && "
                 "uname -a && "
                 "echo 'BUSYBOX_PATH='$(which busybox) && "
                 "echo 'BUSYBOX_APPLETS='$(busybox --list | wc -l) && "
                 "echo 'BC_TEST='$(echo '6*7' | busybox bc) && "
                 "sysbench-lite && "
                 "pkg list | head -n 5 && "
                 "ip -4 addr show eth0 && "
                 "ping -c 1 -W 1 10.0.2.2 && "
                 "echo 'FB_DESKTOP_PID='$(pgrep -x uk-fb-desktop) && "
                 "echo '=== AUTOTEST PASS ==='";
            [[UKKernelBridge sharedBridge] execCommand:verifyCmd completion:^(NSString *stdoutText, NSString *stderrText, int exitCode) {
                BOOL fbAttached = [UKKernelBridge sharedBridge].isFramebufferAttached;
                CGSize fbSz = [UKKernelBridge sharedBridge].framebufferSize;
                NSString *report = [NSString stringWithFormat:@"EXIT_CODE=%d\nFB_ATTACHED=%d (%.0fx%.0f)\n%@\n%@\n",
                                    exitCode, fbAttached ? 1 : 0, fbSz.width, fbSz.height, stdoutText ?: @"", stderrText ?: @""];
                NSString *docDir = NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES).firstObject;
                NSString *reportPath = [docDir stringByAppendingPathComponent:@"autotest_report.txt"];
                [report writeToFile:reportPath atomically:YES encoding:NSUTF8StringEncoding error:nil];
            }];
        });
        }

        NSArray<NSString *> *args = [NSProcessInfo processInfo].arguments;
        if ([args containsObject:@"--demo-commands"]) {
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(400 * NSEC_PER_MSEC)), dispatch_get_main_queue(), ^{
                [self.terminalView runCommandInActiveTab:@"uname -a && cat /etc/os-release | head -n 5 && df -h / /data && ls -la"];
            });
        } else if ([args containsObject:@"--demo-quad"]) {
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(400 * NSEC_PER_MSEC)), dispatch_get_main_queue(), ^{
                [self.terminalView runCommandInActiveTab:@"uname -a && free -m && df -h / /data"];
                [self openQuadWorkspace];
            });
        }
    }
}

- (void)kernelDidOutputConsoleData:(NSData *)data {
    [_terminalView appendConsoleOutput:data];
}

- (void)kernelDidOutputPtySession:(uint32_t)sessionId data:(NSData *)data {
    [_terminalView appendPtyOutput:data forSession:sessionId];
}

- (void)kernelDidClosePtySession:(uint32_t)sessionId exitCode:(int)code {
    [_terminalView handlePtyClosed:sessionId exitCode:code];
}

- (void)kernelDidChangeFramebufferMode:(CGSize)size attached:(BOOL)attached {
    [_framebufferView updateFramebufferMode:size attached:attached];
    if (attached && _displayWindow.hidden) {
        [self showAndFocusWindow:_displayWindow];
    }
}

- (void)kernelDidUpdateInputStateKeyboard:(BOOL)kbOpen mouse:(BOOL)mouseOpen tablet:(BOOL)tabletOpen {
    [_framebufferView updateInputStateKeyboard:kbOpen mouse:mouseOpen tablet:tabletOpen];
}

- (void)updateTopBarTelemetry {
    UKKernelMetrics m = [[UKKernelBridge sharedBridge] currentMetrics];
    _telemetryLabel.text = [NSString stringWithFormat:@"RAM 512M · tasks:%u · sw:%llu · disk:+%u blk",
                            m.activeCoroutines, m.switches, m.cowBlocksModified];
}

@end
