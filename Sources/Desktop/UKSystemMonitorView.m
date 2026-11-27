// SPDX-License-Identifier: MIT
// Live Linux 7.3.4 & Debian 13 System Monitor Window

#import "UKSystemMonitorView.h"
#import "../Core/UKKernelBridge.h"

@interface UKSystemMonitorView ()
@property (nonatomic, strong) UILabel *bannerLabel;
@property (nonatomic, strong) UILabel *metricsGridLabel;
@property (nonatomic, strong) UITextView *procTextView;
@property (nonatomic, strong) NSTimer *pollTimer;
@end

@implementation UKSystemMonitorView

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        self.backgroundColor = [UIColor colorWithRed:0.05 green:0.06 blue:0.09 alpha:1.0];
        [self setupUI];
        _pollTimer = [NSTimer scheduledTimerWithTimeInterval:2.0
                                                      target:self
                                                    selector:@selector(refreshTelemetry)
                                                    userInfo:nil
                                                     repeats:YES];
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1000 * NSEC_PER_MSEC)), dispatch_get_main_queue(), ^{
            [self refreshTelemetry];
        });
    }
    return self;
}

- (void)dealloc {
    [_pollTimer invalidate];
}

- (void)setupUI {
    _bannerLabel = [[UILabel alloc] init];
    _bannerLabel.translatesAutoresizingMaskIntoConstraints = NO;
    _bannerLabel.font = [UIFont monospacedSystemFontOfSize:11.0 weight:UIFontWeightBold];
    _bannerLabel.textColor = [UIColor colorWithRed:0.35 green:0.86 blue:0.60 alpha:1.0];
    _bannerLabel.numberOfLines = 2;
    _bannerLabel.text = @"Linux 7.3.4+ (unkernel wasm2c static Mach-O · ARM64 Coroutines · jit=0)";
    [self addSubview:_bannerLabel];

    _metricsGridLabel = [[UILabel alloc] init];
    _metricsGridLabel.translatesAutoresizingMaskIntoConstraints = NO;
    _metricsGridLabel.font = [UIFont monospacedSystemFontOfSize:11.0 weight:UIFontWeightRegular];
    _metricsGridLabel.textColor = [UIColor colorWithWhite:0.90 alpha:1.0];
    _metricsGridLabel.numberOfLines = 0;
    _metricsGridLabel.backgroundColor = [UIColor colorWithRed:0.08 green:0.095 blue:0.14 alpha:1.0];
    _metricsGridLabel.layer.cornerRadius = 7;
    _metricsGridLabel.clipsToBounds = YES;
    [self addSubview:_metricsGridLabel];

    UIButton *syncBtn = [UIButton buttonWithType:UIButtonTypeSystem];
    syncBtn.translatesAutoresizingMaskIntoConstraints = NO;
    [syncBtn setTitle:@"💾 同步持久化盘 (/data)" forState:UIControlStateNormal];
    syncBtn.titleLabel.font = [UIFont systemFontOfSize:11.5 weight:UIFontWeightSemibold];
    [syncBtn setTitleColor:[UIColor colorWithRed:0.38 green:0.82 blue:0.98 alpha:1.0] forState:UIControlStateNormal];
    syncBtn.backgroundColor = [UIColor colorWithRed:0.12 green:0.18 blue:0.28 alpha:1.0];
    syncBtn.layer.cornerRadius = 6;
    syncBtn.contentEdgeInsets = UIEdgeInsetsMake(5, 10, 5, 10);
    [syncBtn addTarget:self action:@selector(handleSyncDisk) forControlEvents:UIControlEventTouchUpInside];
    [self addSubview:syncBtn];

    UIButton *refreshBtn = [UIButton buttonWithType:UIButtonTypeSystem];
    refreshBtn.translatesAutoresizingMaskIntoConstraints = NO;
    [refreshBtn setTitle:@"🔄 立即刷新进程表" forState:UIControlStateNormal];
    refreshBtn.titleLabel.font = [UIFont systemFontOfSize:11.5 weight:UIFontWeightSemibold];
    [refreshBtn setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    refreshBtn.backgroundColor = [UIColor colorWithRed:0.16 green:0.18 blue:0.25 alpha:1.0];
    refreshBtn.layer.cornerRadius = 6;
    refreshBtn.contentEdgeInsets = UIEdgeInsetsMake(5, 10, 5, 10);
    [refreshBtn addTarget:self action:@selector(refreshTelemetry) forControlEvents:UIControlEventTouchUpInside];
    [self addSubview:refreshBtn];

    _procTextView = [[UITextView alloc] init];
    _procTextView.translatesAutoresizingMaskIntoConstraints = NO;
    _procTextView.backgroundColor = [UIColor colorWithRed:0.035 green:0.045 blue:0.07 alpha:1.0];
    _procTextView.editable = NO;
    _procTextView.font = [UIFont monospacedSystemFontOfSize:11.0 weight:UIFontWeightRegular];
    _procTextView.textColor = [UIColor colorWithRed:0.82 green:0.88 blue:0.96 alpha:1.0];
    _procTextView.layer.cornerRadius = 7;
    [self addSubview:_procTextView];

    [NSLayoutConstraint activateConstraints:@[
        [_bannerLabel.topAnchor constraintEqualToAnchor:self.topAnchor constant:8],
        [_bannerLabel.leadingAnchor constraintEqualToAnchor:self.leadingAnchor constant:10],
        [_bannerLabel.trailingAnchor constraintEqualToAnchor:self.trailingAnchor constant:-10],

        [_metricsGridLabel.topAnchor constraintEqualToAnchor:_bannerLabel.bottomAnchor constant:6],
        [_metricsGridLabel.leadingAnchor constraintEqualToAnchor:self.leadingAnchor constant:10],
        [_metricsGridLabel.trailingAnchor constraintEqualToAnchor:self.trailingAnchor constant:-10],

        [syncBtn.topAnchor constraintEqualToAnchor:_metricsGridLabel.bottomAnchor constant:8],
        [syncBtn.leadingAnchor constraintEqualToAnchor:self.leadingAnchor constant:10],

        [refreshBtn.centerYAnchor constraintEqualToAnchor:syncBtn.centerYAnchor],
        [refreshBtn.leadingAnchor constraintEqualToAnchor:syncBtn.trailingAnchor constant:8],

        [_procTextView.topAnchor constraintEqualToAnchor:syncBtn.bottomAnchor constant:8],
        [_procTextView.leadingAnchor constraintEqualToAnchor:self.leadingAnchor constant:10],
        [_procTextView.trailingAnchor constraintEqualToAnchor:self.trailingAnchor constant:-10],
        [_procTextView.bottomAnchor constraintEqualToAnchor:self.bottomAnchor constant:-8]
    ]];
}

- (void)handleSyncDisk {
    [[UKKernelBridge sharedBridge] syncDisks];
    [self refreshTelemetry];
}

- (void)refreshTelemetry {
    if (self.hidden || !self.superview || self.superview.hidden) return;
    UKKernelMetrics m = [[UKKernelBridge sharedBridge] currentMetrics];
    _bannerLabel.text = [UKKernelBridge sharedBridge].kernelBanner;
    _metricsGridLabel.text = [NSString stringWithFormat:
        @"  Engine: wasm2c Static Mach-O + ARM64 Coroutines (jit=0)   Boot: %.0f ms\n"
        @"  Task Switches: %llu   Active Tasks: %u   WASI Idles: %llu\n"
        @"  kwblk Reads: %llu (%.1f MB)   Writes: %llu   COW 4K Blocks: %u\n"
        @"  kwvsock TX: %llu pkts   RX: %llu pkts   Uptime: %.1f s",
        m.bootPromptMs,
        m.switches, m.activeCoroutines, m.idles,
        m.blockReads, m.bytesRead / 1048576.0, m.blockWrites, m.cowBlocksModified,
        m.vsockTxPackets, m.vsockRxPackets, m.uptimeMs / 1000.0
    ];

    NSString *cmd = @"echo '=== MEMORY (/proc/meminfo) ==='; free -m; echo ''; echo '=== STORAGE (df -h) ==='; df -h / /data 2>/dev/null; echo ''; echo '=== PROCESSES (ps -ef) ==='; ps -eo pid,user,vsz,stat,args";
    [[UKKernelBridge sharedBridge] execCommand:cmd completion:^(NSString *stdoutText, NSString *stderrText, int exitCode) {
        if (stdoutText.length > 0) {
            self->_procTextView.text = stdoutText;
        }
    }];
}

@end
