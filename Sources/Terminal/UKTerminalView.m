// SPDX-License-Identifier: MIT
// Multi-Tab Native Debian Terminal View (hvc0 Console + kwtty Vsock PTYs)

#import "UKTerminalView.h"
#import "UKVT100Screen.h"
#import "../Core/UKKernelBridge.h"

@interface UKTerminalSessionItem : NSObject
@property (nonatomic, assign) uint32_t sessionId; // 0 = hvc0 console, >0 = kwtty vsock pty
@property (nonatomic, copy) NSString *title;
@property (nonatomic, strong) UKVT100Screen *screen;
@property (nonatomic, assign) BOOL exited;
@end

@implementation UKTerminalSessionItem
@end

@interface UKTerminalView () <UITextFieldDelegate>
@property (nonatomic, strong) NSMutableArray<UKTerminalSessionItem *> *sessions;
@property (nonatomic, assign) NSInteger activeIndex;

@property (nonatomic, strong) UIScrollView *tabBarScroll;
@property (nonatomic, strong) UIStackView *tabStack;
@property (nonatomic, strong) UITextView *terminalTextView;
@property (nonatomic, strong) UIScrollView *keyBarScroll;
@property (nonatomic, strong) UIView *inputBar;
@property (nonatomic, strong) UILabel *promptBadge;
@property (nonatomic, strong) UITextField *commandField;
@property (nonatomic, strong) UIButton *sendButton;
@property (nonatomic, strong) UIButton *hideKeyboardButton;
@property (nonatomic, strong) NSLayoutConstraint *inputBarBottomConstraint;

@property (nonatomic, strong) UIFont *monoFont;
@property (nonatomic, assign) BOOL renderPending;
@property (nonatomic, assign) CGSize lastGridPixelSize;
@end

@implementation UKTerminalView

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        self.backgroundColor = [UIColor colorWithRed:0.047 green:0.055 blue:0.078 alpha:1.0];
        _monoFont = [UIFont monospacedSystemFontOfSize:12.5 weight:UIFontWeightRegular];
        _sessions = [NSMutableArray array];

        UKTerminalSessionItem *consoleItem = [[UKTerminalSessionItem alloc] init];
        consoleItem.sessionId = 0;
        consoleItem.title = @"tty0 · hvc0 (console)";
        consoleItem.screen = [[UKVT100Screen alloc] initWithRows:28 cols:92];
        [_sessions addObject:consoleItem];
        _activeIndex = 0;

        [self setupSubviews];
        [self rebuildTabs];
        [self scheduleRender];

        [[NSNotificationCenter defaultCenter] addObserver:self
                                                 selector:@selector(handleKeyboardNotification:)
                                                     name:UIKeyboardWillChangeFrameNotification
                                                   object:nil];
        [[NSNotificationCenter defaultCenter] addObserver:self
                                                 selector:@selector(handleKeyboardWillHide:)
                                                     name:UIKeyboardWillHideNotification
                                                   object:nil];
    }
    return self;
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

- (UIView *)buildKeyboardAccessoryToolbar {
    UIView *bar = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 320, 40)];
    bar.backgroundColor = [UIColor colorWithRed:0.09 green:0.11 blue:0.15 alpha:0.98];

    UIView *topLine = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 320, 1)];
    topLine.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    topLine.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.12];
    [bar addSubview:topLine];

    UIStackView *leftStack = [[UIStackView alloc] init];
    leftStack.translatesAutoresizingMaskIntoConstraints = NO;
    leftStack.axis = UILayoutConstraintAxisHorizontal;
    leftStack.spacing = 6;
    leftStack.alignment = UIStackViewAlignmentCenter;
    [bar addSubview:leftStack];

    NSArray<NSDictionary *> *accKeys = @[
        @{@"label": @"ESC", @"act": @"esc"},
        @{@"label": @"TAB", @"act": @"tab"},
        @{@"label": @"CTRL+C", @"act": @"ctrlc"},
        @{@"label": @"↑", @"act": @"up"},
        @{@"label": @"↓", @"act": @"down"},
        @{@"label": @"/", @"act": @"slash"},
        @{@"label": @"-", @"act": @"dash"}
    ];
    for (NSDictionary *k in accKeys) {
        UIButton *b = [UIButton buttonWithType:UIButtonTypeSystem];
        [b setTitle:k[@"label"] forState:UIControlStateNormal];
        b.titleLabel.font = [UIFont monospacedSystemFontOfSize:11.5 weight:UIFontWeightSemibold];
        [b setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
        b.backgroundColor = [UIColor colorWithRed:0.18 green:0.21 blue:0.28 alpha:1.0];
        b.layer.cornerRadius = 5;
        b.contentEdgeInsets = UIEdgeInsetsMake(4, 8, 4, 8);
        b.accessibilityIdentifier = k[@"act"];
        [b addTarget:self action:@selector(handleKeyBarButton:) forControlEvents:UIControlEventTouchUpInside];
        [leftStack addArrangedSubview:b];
    }

    UIButton *dismissBtn = [UIButton buttonWithType:UIButtonTypeSystem];
    dismissBtn.translatesAutoresizingMaskIntoConstraints = NO;
    [dismissBtn setTitle:@"⌨️ 收起键盘 ▾" forState:UIControlStateNormal];
    dismissBtn.titleLabel.font = [UIFont systemFontOfSize:12.5 weight:UIFontWeightBold];
    [dismissBtn setTitleColor:[UIColor colorWithRed:0.35 green:0.85 blue:0.98 alpha:1.0] forState:UIControlStateNormal];
    dismissBtn.backgroundColor = [UIColor colorWithRed:0.12 green:0.22 blue:0.34 alpha:1.0];
    dismissBtn.layer.cornerRadius = 6;
    dismissBtn.contentEdgeInsets = UIEdgeInsetsMake(5, 10, 5, 10);
    [dismissBtn addTarget:self action:@selector(dismissKeyboard) forControlEvents:UIControlEventTouchUpInside];
    [bar addSubview:dismissBtn];

    [NSLayoutConstraint activateConstraints:@[
        [leftStack.leadingAnchor constraintEqualToAnchor:bar.leadingAnchor constant:8],
        [leftStack.centerYAnchor constraintEqualToAnchor:bar.centerYAnchor],
        [dismissBtn.trailingAnchor constraintEqualToAnchor:bar.trailingAnchor constant:-8],
        [dismissBtn.centerYAnchor constraintEqualToAnchor:bar.centerYAnchor]
    ]];
    return bar;
}

- (void)setupSubviews {
    // 1. Top Terminal Tab Bar + Quick Actions
    _tabBarScroll = [[UIScrollView alloc] init];
    _tabBarScroll.translatesAutoresizingMaskIntoConstraints = NO;
    _tabBarScroll.showsHorizontalScrollIndicator = NO;
    _tabBarScroll.backgroundColor = [UIColor colorWithRed:0.07 green:0.08 blue:0.11 alpha:1.0];
    [self addSubview:_tabBarScroll];

    _tabStack = [[UIStackView alloc] init];
    _tabStack.translatesAutoresizingMaskIntoConstraints = NO;
    _tabStack.axis = UILayoutConstraintAxisHorizontal;
    _tabStack.spacing = 6;
    _tabStack.alignment = UIStackViewAlignmentCenter;
    [_tabBarScroll addSubview:_tabStack];

    // 2. Terminal Screen Output View (Tap or drag dismisses keyboard!)
    _terminalTextView = [[UITextView alloc] init];
    _terminalTextView.translatesAutoresizingMaskIntoConstraints = NO;
    _terminalTextView.backgroundColor = [UIColor colorWithRed:0.047 green:0.055 blue:0.078 alpha:1.0];
    _terminalTextView.editable = NO;
    _terminalTextView.selectable = NO;
    _terminalTextView.showsVerticalScrollIndicator = YES;
    _terminalTextView.keyboardDismissMode = UIScrollViewKeyboardDismissModeInteractive;
    _terminalTextView.textContainerInset = UIEdgeInsetsMake(8, 8, 8, 8);
    _terminalTextView.textContainer.lineFragmentPadding = 0;
    _terminalTextView.font = _monoFont;
    UITapGestureRecognizer *tap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(dismissKeyboard)];
    tap.cancelsTouchesInView = NO;
    [_terminalTextView addGestureRecognizer:tap];
    [self addSubview:_terminalTextView];

    // 3. Touch Keybar (Special keys + One-tap Debian utilities)
    _keyBarScroll = [[UIScrollView alloc] init];
    _keyBarScroll.translatesAutoresizingMaskIntoConstraints = NO;
    _keyBarScroll.showsHorizontalScrollIndicator = NO;
    _keyBarScroll.backgroundColor = [UIColor colorWithRed:0.08 green:0.095 blue:0.13 alpha:1.0];
    [self addSubview:_keyBarScroll];

    UIStackView *keyStack = [[UIStackView alloc] init];
    keyStack.translatesAutoresizingMaskIntoConstraints = NO;
    keyStack.axis = UILayoutConstraintAxisHorizontal;
    keyStack.spacing = 5;
    keyStack.alignment = UIStackViewAlignmentCenter;
    [_keyBarScroll addSubview:keyStack];

    NSArray<NSDictionary *> *keys = @[
        @{@"label": @"⌨️▾", @"act": @"hidekb"},
        @{@"label": @"ESC", @"act": @"esc"},
        @{@"label": @"TAB", @"act": @"tab"},
        @{@"label": @"CTRL+C", @"act": @"ctrlc"},
        @{@"label": @"CTRL+D", @"act": @"ctrld"},
        @{@"label": @"CTRL+L", @"act": @"ctrll"},
        @{@"label": @"↑", @"act": @"up"},
        @{@"label": @"↓", @"act": @"down"},
        @{@"label": @"←", @"act": @"left"},
        @{@"label": @"→", @"act": @"right"},
        @{@"label": @"q", @"act": @"q"},
        @{@"label": @"|", @"act": @"pipe"},
        @{@"label": @"/", @"act": @"slash"},
        @{@"label": @"-", @"act": @"dash"},
        @{@"label": @"~", @"act": @"tilde"},
        @{@"label": @"🌀 neofetch", @"act": @"cmd:neofetch"},
        @{@"label": @"🧰 busybox", @"act": @"cmd:busybox | head -n 18 && echo 'Applets:' $(busybox --list | wc -l)"},
        @{@"label": @"📦 pkg list", @"act": @"cmd:pkg list"},
        @{@"label": @"🚀 benchmark", @"act": @"cmd:sysbench-lite"},
        @{@"label": @"🌐 ip & ping", @"act": @"cmd:ip -4 addr show eth0 && ping -c 2 10.0.2.2"},
        @{@"label": @"📊 htop", @"act": @"cmd:htop"},
        @{@"label": @"🎮 glimmer (fb0)", @"act": @"glimmer"},
        @{@"label": @"💾 df -h", @"act": @"cmd:df -h && free -m"}
    ];

    for (NSDictionary *k in keys) {
        UIButton *btn = [UIButton buttonWithType:UIButtonTypeSystem];
        [btn setTitle:k[@"label"] forState:UIControlStateNormal];
        btn.titleLabel.font = [UIFont monospacedSystemFontOfSize:11.5 weight:UIFontWeightSemibold];
        BOOL isQuickCmd = [k[@"act"] hasPrefix:@"cmd:"] || [k[@"act"] isEqualToString:@"glimmer"] || [k[@"act"] isEqualToString:@"hidekb"];
        [btn setTitleColor:(isQuickCmd ? [UIColor colorWithRed:0.35 green:0.82 blue:0.98 alpha:1.0] : [UIColor colorWithWhite:0.92 alpha:1.0])
                  forState:UIControlStateNormal];
        btn.backgroundColor = isQuickCmd
            ? [UIColor colorWithRed:0.10 green:0.20 blue:0.30 alpha:1.0]
            : [UIColor colorWithRed:0.15 green:0.17 blue:0.22 alpha:1.0];
        btn.layer.cornerRadius = 5;
        btn.contentEdgeInsets = UIEdgeInsetsMake(4, 8, 4, 8);
        btn.accessibilityIdentifier = k[@"act"];
        [btn addTarget:self action:@selector(handleKeyBarButton:) forControlEvents:UIControlEventTouchUpInside];
        [keyStack addArrangedSubview:btn];
    }

    // 4. Command Input Bar
    _inputBar = [[UIView alloc] init];
    _inputBar.translatesAutoresizingMaskIntoConstraints = NO;
    _inputBar.backgroundColor = [UIColor colorWithRed:0.06 green:0.07 blue:0.10 alpha:1.0];
    [self addSubview:_inputBar];

    _promptBadge = [[UILabel alloc] init];
    _promptBadge.translatesAutoresizingMaskIntoConstraints = NO;
    _promptBadge.text = @"user@debian:~$";
    _promptBadge.font = [UIFont monospacedSystemFontOfSize:12.0 weight:UIFontWeightBold];
    _promptBadge.textColor = [UIColor colorWithRed:0.35 green:0.88 blue:0.55 alpha:1.0];
    [_promptBadge setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    [_inputBar addSubview:_promptBadge];

    _commandField = [[UITextField alloc] init];
    _commandField.translatesAutoresizingMaskIntoConstraints = NO;
    _commandField.font = [UIFont monospacedSystemFontOfSize:13.0 weight:UIFontWeightRegular];
    _commandField.textColor = [UIColor whiteColor];
    _commandField.tintColor = [UIColor colorWithRed:0.22 green:0.74 blue:0.97 alpha:1.0];
    _commandField.attributedPlaceholder = [[NSAttributedString alloc] initWithString:@"输入终端命令..."
                                                                          attributes:@{NSForegroundColorAttributeName: [UIColor colorWithWhite:0.45 alpha:1.0]}];
    _commandField.autocapitalizationType = UITextAutocapitalizationTypeNone;
    _commandField.autocorrectionType = UITextAutocorrectionTypeNo;
    _commandField.smartQuotesType = UITextSmartQuotesTypeNo;
    _commandField.smartDashesType = UITextSmartDashesTypeNo;
    _commandField.returnKeyType = UIReturnKeySend;
    _commandField.clearButtonMode = UITextFieldViewModeWhileEditing;
    _commandField.inputAccessoryView = [self buildKeyboardAccessoryToolbar];
    _commandField.delegate = self;
    [_inputBar addSubview:_commandField];

    _hideKeyboardButton = [UIButton buttonWithType:UIButtonTypeSystem];
    _hideKeyboardButton.translatesAutoresizingMaskIntoConstraints = NO;
    [_hideKeyboardButton setTitle:@"⌨️▾" forState:UIControlStateNormal];
    _hideKeyboardButton.titleLabel.font = [UIFont systemFontOfSize:12.0 weight:UIFontWeightBold];
    [_hideKeyboardButton setTitleColor:[UIColor colorWithWhite:0.88 alpha:1.0] forState:UIControlStateNormal];
    _hideKeyboardButton.backgroundColor = [UIColor colorWithRed:0.16 green:0.19 blue:0.26 alpha:1.0];
    _hideKeyboardButton.layer.cornerRadius = 6;
    [_hideKeyboardButton addTarget:self action:@selector(dismissKeyboard) forControlEvents:UIControlEventTouchUpInside];
    [_inputBar addSubview:_hideKeyboardButton];

    _sendButton = [UIButton buttonWithType:UIButtonTypeSystem];
    _sendButton.translatesAutoresizingMaskIntoConstraints = NO;
    [_sendButton setTitle:@"Run ⏎" forState:UIControlStateNormal];
    _sendButton.titleLabel.font = [UIFont systemFontOfSize:12.5 weight:UIFontWeightBold];
    [_sendButton setTitleColor:[UIColor colorWithRed:0.05 green:0.07 blue:0.10 alpha:1.0] forState:UIControlStateNormal];
    _sendButton.backgroundColor = [UIColor colorWithRed:0.22 green:0.74 blue:0.97 alpha:1.0];
    _sendButton.layer.cornerRadius = 6;
    [_sendButton addTarget:self action:@selector(sendCommandLine) forControlEvents:UIControlEventTouchUpInside];
    [_inputBar addSubview:_sendButton];

    _inputBarBottomConstraint = [_inputBar.bottomAnchor constraintEqualToAnchor:self.bottomAnchor];

    [NSLayoutConstraint activateConstraints:@[
        [_tabBarScroll.topAnchor constraintEqualToAnchor:self.topAnchor],
        [_tabBarScroll.leadingAnchor constraintEqualToAnchor:self.leadingAnchor],
        [_tabBarScroll.trailingAnchor constraintEqualToAnchor:self.trailingAnchor],
        [_tabBarScroll.heightAnchor constraintEqualToConstant:32],

        [_tabStack.leadingAnchor constraintEqualToAnchor:_tabBarScroll.leadingAnchor constant:8],
        [_tabStack.trailingAnchor constraintEqualToAnchor:_tabBarScroll.trailingAnchor constant:-8],
        [_tabStack.centerYAnchor constraintEqualToAnchor:_tabBarScroll.centerYAnchor],
        [_tabStack.heightAnchor constraintEqualToConstant:26],

        [_terminalTextView.topAnchor constraintEqualToAnchor:_tabBarScroll.bottomAnchor],
        [_terminalTextView.leadingAnchor constraintEqualToAnchor:self.leadingAnchor],
        [_terminalTextView.trailingAnchor constraintEqualToAnchor:self.trailingAnchor],
        [_terminalTextView.bottomAnchor constraintEqualToAnchor:_keyBarScroll.topAnchor],

        [_keyBarScroll.leadingAnchor constraintEqualToAnchor:self.leadingAnchor],
        [_keyBarScroll.trailingAnchor constraintEqualToAnchor:self.trailingAnchor],
        [_keyBarScroll.bottomAnchor constraintEqualToAnchor:_inputBar.topAnchor],
        [_keyBarScroll.heightAnchor constraintEqualToConstant:34],

        [keyStack.leadingAnchor constraintEqualToAnchor:_keyBarScroll.leadingAnchor constant:8],
        [keyStack.trailingAnchor constraintEqualToAnchor:_keyBarScroll.trailingAnchor constant:-8],
        [keyStack.centerYAnchor constraintEqualToAnchor:_keyBarScroll.centerYAnchor],

        [_inputBar.leadingAnchor constraintEqualToAnchor:self.leadingAnchor],
        [_inputBar.trailingAnchor constraintEqualToAnchor:self.trailingAnchor],
        _inputBarBottomConstraint,
        [_inputBar.heightAnchor constraintEqualToConstant:38],

        [_promptBadge.leadingAnchor constraintEqualToAnchor:_inputBar.leadingAnchor constant:8],
        [_promptBadge.centerYAnchor constraintEqualToAnchor:_inputBar.centerYAnchor],

        [_commandField.leadingAnchor constraintEqualToAnchor:_promptBadge.trailingAnchor constant:6],
        [_commandField.centerYAnchor constraintEqualToAnchor:_inputBar.centerYAnchor],
        [_commandField.heightAnchor constraintEqualToConstant:30],

        [_hideKeyboardButton.leadingAnchor constraintEqualToAnchor:_commandField.trailingAnchor constant:6],
        [_hideKeyboardButton.centerYAnchor constraintEqualToAnchor:_inputBar.centerYAnchor],
        [_hideKeyboardButton.widthAnchor constraintEqualToConstant:38],
        [_hideKeyboardButton.heightAnchor constraintEqualToConstant:28],

        [_sendButton.leadingAnchor constraintEqualToAnchor:_hideKeyboardButton.trailingAnchor constant:6],
        [_sendButton.trailingAnchor constraintEqualToAnchor:_inputBar.trailingAnchor constant:-8],
        [_sendButton.centerYAnchor constraintEqualToAnchor:_inputBar.centerYAnchor],
        [_sendButton.widthAnchor constraintEqualToConstant:58],
        [_sendButton.heightAnchor constraintEqualToConstant:28]
    ]];
}

- (void)handleKeyboardNotification:(NSNotification *)note {
    if (!self.window) return;
    CGRect endFrame = [note.userInfo[UIKeyboardFrameEndUserInfoKey] CGRectValue];
    CGRect localEnd = [self convertRect:endFrame fromView:nil];
    CGFloat overlap = MAX(0.0, self.bounds.size.height - localEnd.origin.y);
    NSTimeInterval dur = [note.userInfo[UIKeyboardAnimationDurationUserInfoKey] doubleValue];
    _inputBarBottomConstraint.constant = -overlap;
    [UIView animateWithDuration:(dur > 0 ? dur : 0.25) animations:^{
        [self layoutIfNeeded];
    }];
}

- (void)handleKeyboardWillHide:(NSNotification *)note {
    NSTimeInterval dur = [note.userInfo[UIKeyboardAnimationDurationUserInfoKey] doubleValue];
    _inputBarBottomConstraint.constant = 0.0;
    [UIView animateWithDuration:(dur > 0 ? dur : 0.25) animations:^{
        [self layoutIfNeeded];
    }];
}

- (void)dismissKeyboard {
    [_commandField resignFirstResponder];
    [self endEditing:YES];
    [self.window endEditing:YES];
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGSize sz = _terminalTextView.bounds.size;
    if (sz.width > 100 && sz.height > 60 && !CGSizeEqualToSize(sz, _lastGridPixelSize)) {
        _lastGridPixelSize = sz;
        CGFloat charW = 7.6;
        CGFloat lineH = 15.2;
        NSInteger cols = MAX(40, MIN(160, (NSInteger)((sz.width - 18) / charW)));
        NSInteger rows = MAX(12, MIN(60, (NSInteger)((sz.height - 16) / lineH)));
        for (UKTerminalSessionItem *item in _sessions) {
            [item.screen resizeWithRows:rows cols:cols];
            if (item.sessionId == 0) {
                [[UKKernelBridge sharedBridge] setConsoleColumns:(uint16_t)cols rows:(uint16_t)rows];
            } else if (!item.exited) {
                [[UKKernelBridge sharedBridge] resizePtySession:item.sessionId rows:(uint16_t)rows cols:(uint16_t)cols];
            }
        }
        [self scheduleRender];
    }
}

- (void)rebuildTabs {
    for (UIView *sub in _tabStack.arrangedSubviews) {
        [_tabStack removeArrangedSubview:sub];
        [sub removeFromSuperview];
    }

    for (NSInteger i = 0; i < (NSInteger)_sessions.count; i++) {
        UKTerminalSessionItem *item = _sessions[(NSUInteger)i];
        BOOL active = (i == _activeIndex);
        UIButton *tabBtn = [UIButton buttonWithType:UIButtonTypeSystem];
        [tabBtn setTitle:item.title forState:UIControlStateNormal];
        tabBtn.titleLabel.font = [UIFont monospacedSystemFontOfSize:11.0 weight:(active ? UIFontWeightBold : UIFontWeightMedium)];
        [tabBtn setTitleColor:(active ? [UIColor whiteColor] : [UIColor colorWithWhite:0.62 alpha:1.0]) forState:UIControlStateNormal];
        tabBtn.backgroundColor = active
            ? [UIColor colorWithRed:0.16 green:0.22 blue:0.32 alpha:1.0]
            : [UIColor colorWithRed:0.10 green:0.12 blue:0.16 alpha:1.0];
        tabBtn.layer.cornerRadius = 5;
        tabBtn.contentEdgeInsets = UIEdgeInsetsMake(3, 10, 3, 10);
        tabBtn.tag = i;
        [tabBtn addTarget:self action:@selector(selectTabButton:) forControlEvents:UIControlEventTouchUpInside];
        [_tabStack addArrangedSubview:tabBtn];
    }

    UIButton *addBtn = [UIButton buttonWithType:UIButtonTypeSystem];
    [addBtn setTitle:@"+ 新终端 (vsock PTY)" forState:UIControlStateNormal];
    addBtn.titleLabel.font = [UIFont systemFontOfSize:11.0 weight:UIFontWeightSemibold];
    [addBtn setTitleColor:[UIColor colorWithRed:0.35 green:0.82 blue:0.98 alpha:1.0] forState:UIControlStateNormal];
    addBtn.backgroundColor = [UIColor colorWithRed:0.10 green:0.16 blue:0.24 alpha:1.0];
    addBtn.layer.cornerRadius = 5;
    addBtn.contentEdgeInsets = UIEdgeInsetsMake(3, 8, 3, 8);
    [addBtn addTarget:self action:@selector(handleNewTabButton) forControlEvents:UIControlEventTouchUpInside];
    [_tabStack addArrangedSubview:addBtn];
}

- (void)selectTabButton:(UIButton *)sender {
    NSInteger idx = sender.tag;
    if (idx >= 0 && idx < (NSInteger)_sessions.count) {
        _activeIndex = idx;
        [self rebuildTabs];
        [self scheduleRender];
    }
}

- (void)handleNewTabButton {
    [self openNewTabWithCommand:nil title:nil];
}

- (void)openNewTabWithCommand:(nullable NSString *)command title:(nullable NSString *)title {
    UKTerminalSessionItem *cur = _sessions[(NSUInteger)_activeIndex];
    NSInteger rows = cur.screen.rows;
    NSInteger cols = cur.screen.cols;

    uint32_t sid = [[UKKernelBridge sharedBridge] spawnPtySessionWithRows:(uint16_t)rows cols:(uint16_t)cols command:command];
    if (sid == 0) return;

    UKTerminalSessionItem *item = [[UKTerminalSessionItem alloc] init];
    item.sessionId = sid;
    item.title = title ?: [NSString stringWithFormat:@"tty%u · pts/%u", sid, sid - 1];
    item.screen = [[UKVT100Screen alloc] initWithRows:rows cols:cols];
    [_sessions addObject:item];
    _activeIndex = (NSInteger)_sessions.count - 1;
    [self rebuildTabs];
    [self scheduleRender];
}

- (void)sendRawBytesToActiveSession:(const void *)bytes length:(NSUInteger)len {
    if (_activeIndex < 0 || _activeIndex >= (NSInteger)_sessions.count) return;
    UKTerminalSessionItem *item = _sessions[(NSUInteger)_activeIndex];
    NSData *d = [NSData dataWithBytes:bytes length:len];
    if (item.sessionId == 0) {
        [[UKKernelBridge sharedBridge] sendConsoleInput:d];
    } else if (!item.exited) {
        [[UKKernelBridge sharedBridge] sendPtyInput:d session:item.sessionId];
    }
}

- (void)runCommandInActiveTab:(NSString *)command {
    NSString *withNewline = [command hasSuffix:@"\n"] ? command : [command stringByAppendingString:@"\n"];
    NSData *d = [withNewline dataUsingEncoding:NSUTF8StringEncoding];
    if (d) {
        [self sendRawBytesToActiveSession:d.bytes length:d.length];
    }
}

- (void)handleKeyBarButton:(UIButton *)sender {
    NSString *act = sender.accessibilityIdentifier;
    if ([act isEqualToString:@"hidekb"]) {
        [self dismissKeyboard];
    } else if ([act isEqualToString:@"esc"]) {
        const uint8_t b = 0x1B;
        [self sendRawBytesToActiveSession:&b length:1];
    } else if ([act isEqualToString:@"tab"]) {
        if (_commandField.text.length > 0) {
            NSString *cur = _commandField.text;
            _commandField.text = @"";
            NSString *payload = [cur stringByAppendingString:@"\t"];
            NSData *d = [payload dataUsingEncoding:NSUTF8StringEncoding];
            [self sendRawBytesToActiveSession:d.bytes length:d.length];
        } else {
            const uint8_t b = '\t';
            [self sendRawBytesToActiveSession:&b length:1];
        }
    } else if ([act isEqualToString:@"ctrlc"]) {
        const uint8_t b = 0x03;
        [self sendRawBytesToActiveSession:&b length:1];
    } else if ([act isEqualToString:@"ctrld"]) {
        const uint8_t b = 0x04;
        [self sendRawBytesToActiveSession:&b length:1];
    } else if ([act isEqualToString:@"ctrll"]) {
        const uint8_t b = 0x0C;
        [self sendRawBytesToActiveSession:&b length:1];
    } else if ([act isEqualToString:@"up"]) {
        const char *seq = "\x1b[A";
        [self sendRawBytesToActiveSession:seq length:3];
    } else if ([act isEqualToString:@"down"]) {
        const char *seq = "\x1b[B";
        [self sendRawBytesToActiveSession:seq length:3];
    } else if ([act isEqualToString:@"right"]) {
        const char *seq = "\x1b[C";
        [self sendRawBytesToActiveSession:seq length:3];
    } else if ([act isEqualToString:@"left"]) {
        const char *seq = "\x1b[D";
        [self sendRawBytesToActiveSession:seq length:3];
    } else if ([act isEqualToString:@"q"]) {
        const char *seq = "q";
        [self sendRawBytesToActiveSession:seq length:1];
    } else if ([act isEqualToString:@"pipe"]) {
        _commandField.text = [(_commandField.text ?: @"") stringByAppendingString:@" | "];
    } else if ([act isEqualToString:@"slash"]) {
        _commandField.text = [(_commandField.text ?: @"") stringByAppendingString:@"/"];
    } else if ([act isEqualToString:@"dash"]) {
        _commandField.text = [(_commandField.text ?: @"") stringByAppendingString:@"-"];
    } else if ([act isEqualToString:@"tilde"]) {
        _commandField.text = [(_commandField.text ?: @"") stringByAppendingString:@"~"];
    } else if ([act isEqualToString:@"glimmer"]) {
        [self dismissKeyboard];
        if (self.onRequestOpenDisplay) {
            self.onRequestOpenDisplay();
        }
        [self runCommandInActiveTab:@"glimmer --no-sound &"];
    } else if ([act hasPrefix:@"cmd:"]) {
        NSString *cmd = [act substringFromIndex:4];
        [self runCommandInActiveTab:cmd];
    }
}

- (void)sendCommandLine {
    NSString *cmd = _commandField.text ?: @"";
    _commandField.text = @"";
    [self runCommandInActiveTab:cmd];
    [self dismissKeyboard];
}

- (BOOL)textFieldShouldReturn:(UITextField *)textField {
    [self sendCommandLine];
    return YES;
}

- (void)appendConsoleOutput:(NSData *)data {
    UKTerminalSessionItem *consoleItem = _sessions.firstObject;
    [consoleItem.screen feedData:data];
    if (_activeIndex == 0) {
        [self scheduleRender];
    }
}

- (void)appendPtyOutput:(NSData *)data forSession:(uint32_t)sessionId {
    for (NSInteger i = 0; i < (NSInteger)_sessions.count; i++) {
        UKTerminalSessionItem *item = _sessions[(NSUInteger)i];
        if (item.sessionId == sessionId) {
            [item.screen feedData:data];
            if (i == _activeIndex) {
                [self scheduleRender];
            }
            break;
        }
    }
}

- (void)handlePtyClosed:(uint32_t)sessionId exitCode:(int)code {
    for (NSInteger i = 0; i < (NSInteger)_sessions.count; i++) {
        UKTerminalSessionItem *item = _sessions[(NSUInteger)i];
        if (item.sessionId == sessionId) {
            item.exited = YES;
            NSString *msg = [NSString stringWithFormat:@"\r\n\x1b[33m[Session exited with status %d]\x1b[0m\r\n", code];
            [item.screen feedData:[msg dataUsingEncoding:NSUTF8StringEncoding]];
            if (i == _activeIndex) {
                [self scheduleRender];
            }
            break;
        }
    }
}

- (void)scheduleRender {
    if (_renderPending) return;
    _renderPending = YES;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(16 * NSEC_PER_MSEC)), dispatch_get_main_queue(), ^{
        self->_renderPending = NO;
        [self renderActiveScreen];
    });
}

- (void)renderActiveScreen {
    if (_activeIndex < 0 || _activeIndex >= (NSInteger)_sessions.count) return;
    UKTerminalSessionItem *item = _sessions[(NSUInteger)_activeIndex];
    NSAttributedString *attr = [item.screen renderAttributedStringWithFont:_monoFont showCursor:YES];
    _terminalTextView.attributedText = attr;
    if (attr.length > 0) {
        [_terminalTextView scrollRangeToVisible:NSMakeRange(attr.length - 1, 1)];
    }
    if (self.onTitleChanged && item.screen.windowTitle.length > 0) {
        self.onTitleChanged(item.screen.windowTitle);
    }
}

@end
