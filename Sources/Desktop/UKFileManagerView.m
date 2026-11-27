// SPDX-License-Identifier: MIT
// Native Debian File Manager Window (Live Linux Filesystem via kwtty)

#import "UKFileManagerView.h"
#import "../Core/UKKernelBridge.h"

@interface UKFileEntry : NSObject
@property (nonatomic, copy) NSString *name;
@property (nonatomic, copy) NSString *permissions;
@property (nonatomic, copy) NSString *sizeText;
@property (nonatomic, assign) BOOL isDirectory;
@property (nonatomic, assign) BOOL isSymlink;
@end

@implementation UKFileEntry
@end

@interface UKFileManagerView () <UITableViewDataSource, UITableViewDelegate>
@property (nonatomic, copy) NSString *currentPath;
@property (nonatomic, strong) NSMutableArray<UKFileEntry *> *entries;
@property (nonatomic, strong) UILabel *pathLabel;
@property (nonatomic, strong) UITableView *tableView;
@property (nonatomic, strong) UITextView *previewTextView;
@property (nonatomic, strong) UILabel *previewHeaderLabel;
@end

@implementation UKFileManagerView

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        _currentPath = @"/home/user";
        _entries = [NSMutableArray array];
        self.backgroundColor = [UIColor colorWithRed:0.055 green:0.065 blue:0.095 alpha:1.0];
        [self setupUI];
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(900 * NSEC_PER_MSEC)), dispatch_get_main_queue(), ^{
            [self refreshCurrentDirectory];
        });
    }
    return self;
}

- (void)setupUI {
    UIView *toolbar = [[UIView alloc] init];
    toolbar.translatesAutoresizingMaskIntoConstraints = NO;
    toolbar.backgroundColor = [UIColor colorWithRed:0.08 green:0.095 blue:0.135 alpha:1.0];
    [self addSubview:toolbar];

    UIScrollView *crumbScroll = [[UIScrollView alloc] init];
    crumbScroll.translatesAutoresizingMaskIntoConstraints = NO;
    crumbScroll.showsHorizontalScrollIndicator = NO;
    [toolbar addSubview:crumbScroll];

    UIStackView *crumbStack = [[UIStackView alloc] init];
    crumbStack.translatesAutoresizingMaskIntoConstraints = NO;
    crumbStack.axis = UILayoutConstraintAxisHorizontal;
    crumbStack.spacing = 6;
    [crumbScroll addSubview:crumbStack];

    NSArray<NSDictionary *> *bookmarks = @[
        @{@"title": @"⬆ 上级", @"path": @".."},
        @{@"title": @"🏠 ~", @"path": @"/home/user"},
        @{@"title": @"💿 /", @"path": @"/"},
        @{@"title": @"⚙ /etc", @"path": @"/etc"},
        @{@"title": @"🧰 /usr/bin", @"path": @"/usr/bin"},
        @{@"title": @"💾 /data", @"path": @"/data"},
        @{@"title": @"🔬 /proc", @"path": @"/proc"},
        @{@"title": @"➕ 新建脚本", @"path": @"__new__"},
        @{@"title": @"🔄 刷新", @"path": @"__refresh__"}
    ];

    for (NSDictionary *bm in bookmarks) {
        UIButton *b = [UIButton buttonWithType:UIButtonTypeSystem];
        [b setTitle:bm[@"title"] forState:UIControlStateNormal];
        b.titleLabel.font = [UIFont systemFontOfSize:11.5 weight:UIFontWeightSemibold];
        [b setTitleColor:[UIColor colorWithWhite:0.92 alpha:1.0] forState:UIControlStateNormal];
        b.backgroundColor = [UIColor colorWithRed:0.14 green:0.17 blue:0.24 alpha:1.0];
        b.layer.cornerRadius = 5;
        b.contentEdgeInsets = UIEdgeInsetsMake(4, 8, 4, 8);
        b.accessibilityIdentifier = bm[@"path"];
        [b addTarget:self action:@selector(handleBookmarkTap:) forControlEvents:UIControlEventTouchUpInside];
        [crumbStack addArrangedSubview:b];
    }

    _pathLabel = [[UILabel alloc] init];
    _pathLabel.translatesAutoresizingMaskIntoConstraints = NO;
    _pathLabel.text = @" 📂 /home/user";
    _pathLabel.font = [UIFont monospacedSystemFontOfSize:11.5 weight:UIFontWeightBold];
    _pathLabel.textColor = [UIColor colorWithRed:0.38 green:0.78 blue:0.98 alpha:1.0];
    _pathLabel.backgroundColor = [UIColor colorWithRed:0.06 green:0.075 blue:0.11 alpha:1.0];
    [self addSubview:_pathLabel];

    _tableView = [[UITableView alloc] initWithFrame:CGRectZero style:UITableViewStylePlain];
    _tableView.translatesAutoresizingMaskIntoConstraints = NO;
    _tableView.backgroundColor = [UIColor clearColor];
    _tableView.separatorColor = [UIColor colorWithWhite:1.0 alpha:0.07];
    _tableView.rowHeight = 34;
    _tableView.dataSource = self;
    _tableView.delegate = self;
    [self addSubview:_tableView];

    UIView *previewBox = [[UIView alloc] init];
    previewBox.translatesAutoresizingMaskIntoConstraints = NO;
    previewBox.backgroundColor = [UIColor colorWithRed:0.04 green:0.05 blue:0.075 alpha:1.0];
    [self addSubview:previewBox];

    _previewHeaderLabel = [[UILabel alloc] init];
    _previewHeaderLabel.translatesAutoresizingMaskIntoConstraints = NO;
    _previewHeaderLabel.text = @"📄 文件内容预览 (点击任意文件直接读取 Debian 磁盘)";
    _previewHeaderLabel.font = [UIFont systemFontOfSize:11.0 weight:UIFontWeightSemibold];
    _previewHeaderLabel.textColor = [UIColor colorWithWhite:0.65 alpha:1.0];
    [previewBox addSubview:_previewHeaderLabel];

    _previewTextView = [[UITextView alloc] init];
    _previewTextView.translatesAutoresizingMaskIntoConstraints = NO;
    _previewTextView.backgroundColor = [UIColor clearColor];
    _previewTextView.editable = NO;
    _previewTextView.font = [UIFont monospacedSystemFontOfSize:11.0 weight:UIFontWeightRegular];
    _previewTextView.textColor = [UIColor colorWithWhite:0.88 alpha:1.0];
    [previewBox addSubview:_previewTextView];

    [NSLayoutConstraint activateConstraints:@[
        [toolbar.topAnchor constraintEqualToAnchor:self.topAnchor],
        [toolbar.leadingAnchor constraintEqualToAnchor:self.leadingAnchor],
        [toolbar.trailingAnchor constraintEqualToAnchor:self.trailingAnchor],
        [toolbar.heightAnchor constraintEqualToConstant:34],

        [crumbScroll.leadingAnchor constraintEqualToAnchor:toolbar.leadingAnchor constant:6],
        [crumbScroll.trailingAnchor constraintEqualToAnchor:toolbar.trailingAnchor constant:-6],
        [crumbScroll.centerYAnchor constraintEqualToAnchor:toolbar.centerYAnchor],
        [crumbScroll.heightAnchor constraintEqualToConstant:28],

        [crumbStack.leadingAnchor constraintEqualToAnchor:crumbScroll.leadingAnchor],
        [crumbStack.trailingAnchor constraintEqualToAnchor:crumbScroll.trailingAnchor],
        [crumbStack.centerYAnchor constraintEqualToAnchor:crumbScroll.centerYAnchor],

        [_pathLabel.topAnchor constraintEqualToAnchor:toolbar.bottomAnchor],
        [_pathLabel.leadingAnchor constraintEqualToAnchor:self.leadingAnchor],
        [_pathLabel.trailingAnchor constraintEqualToAnchor:self.trailingAnchor],
        [_pathLabel.heightAnchor constraintEqualToConstant:24],

        [_tableView.topAnchor constraintEqualToAnchor:_pathLabel.bottomAnchor],
        [_tableView.leadingAnchor constraintEqualToAnchor:self.leadingAnchor],
        [_tableView.trailingAnchor constraintEqualToAnchor:self.trailingAnchor],
        [_tableView.bottomAnchor constraintEqualToAnchor:previewBox.topAnchor],

        [previewBox.leadingAnchor constraintEqualToAnchor:self.leadingAnchor],
        [previewBox.trailingAnchor constraintEqualToAnchor:self.trailingAnchor],
        [previewBox.bottomAnchor constraintEqualToAnchor:self.bottomAnchor],
        [previewBox.heightAnchor constraintEqualToAnchor:self.heightAnchor multiplier:0.36],

        [_previewHeaderLabel.topAnchor constraintEqualToAnchor:previewBox.topAnchor constant:4],
        [_previewHeaderLabel.leadingAnchor constraintEqualToAnchor:previewBox.leadingAnchor constant:8],
        [_previewHeaderLabel.trailingAnchor constraintEqualToAnchor:previewBox.trailingAnchor constant:-8],
        [_previewHeaderLabel.heightAnchor constraintEqualToConstant:18],

        [_previewTextView.topAnchor constraintEqualToAnchor:_previewHeaderLabel.bottomAnchor],
        [_previewTextView.leadingAnchor constraintEqualToAnchor:previewBox.leadingAnchor constant:4],
        [_previewTextView.trailingAnchor constraintEqualToAnchor:previewBox.trailingAnchor constant:-4],
        [_previewTextView.bottomAnchor constraintEqualToAnchor:previewBox.bottomAnchor]
    ]];
}

- (void)handleBookmarkTap:(UIButton *)sender {
    NSString *target = sender.accessibilityIdentifier;
    if ([target isEqualToString:@"__refresh__"]) {
        [self refreshCurrentDirectory];
    } else if ([target isEqualToString:@"__new__"]) {
        NSString *cmd = [NSString stringWithFormat:@"cat << 'EOS' > '%@/hello_debian.sh' && chmod +x '%@/hello_debian.sh'\n#!/bin/bash\necho \"Hello from Debian 13 (Trixie) on iOS!\"\nuname -a\nEOS", _currentPath, _currentPath];
        [[UKKernelBridge sharedBridge] execCommand:cmd completion:^(NSString *out, NSString *err, int code) {
            [[UKKernelBridge sharedBridge] syncDisks];
            [self refreshCurrentDirectory];
        }];
    } else if ([target isEqualToString:@".."]) {
        if (![_currentPath isEqualToString:@"/"]) {
            NSString *parent = [_currentPath stringByDeletingLastPathComponent];
            [self navigateToPath:(parent.length ? parent : @"/")];
        }
    } else {
        [self navigateToPath:target];
    }
}

- (void)navigateToPath:(NSString *)path {
    _currentPath = [path copy];
    _pathLabel.text = [NSString stringWithFormat:@" 📂 %@", _currentPath];
    [self refreshCurrentDirectory];
}

- (void)refreshCurrentDirectory {
    NSString *cmd = [NSString stringWithFormat:@"ls -la --time-style=+%%s '%@' 2>/dev/null", _currentPath];
    [[UKKernelBridge sharedBridge] execCommand:cmd completion:^(NSString *stdoutText, NSString *stderrText, int exitCode) {
        [self parseLsOutput:stdoutText];
    }];
}

- (void)parseLsOutput:(NSString *)output {
    [_entries removeAllObjects];
    NSArray<NSString *> *lines = [output componentsSeparatedByCharactersInSet:[NSCharacterSet newlineCharacterSet]];
    for (NSString *line in lines) {
        if (line.length == 0 || [line hasPrefix:@"total "]) continue;
        NSArray<NSString *> *parts = [line componentsSeparatedByCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
        NSMutableArray<NSString *> *tokens = [NSMutableArray array];
        for (NSString *p in parts) {
            if (p.length > 0) [tokens addObject:p];
        }
        if (tokens.count < 7) continue;
        NSString *perms = tokens[0];
        NSString *sizeStr = tokens[4];
        NSString *name = [[tokens subarrayWithRange:NSMakeRange(6, tokens.count - 6)] componentsJoinedByString:@" "];
        if ([name isEqualToString:@"."] || [name isEqualToString:@".."]) continue;
        NSRange arrowRange = [name rangeOfString:@" -> "];
        if (arrowRange.location != NSNotFound) {
            name = [name substringToIndex:arrowRange.location];
        }
        UKFileEntry *entry = [[UKFileEntry alloc] init];
        entry.name = name;
        entry.permissions = perms;
        entry.sizeText = sizeStr;
        entry.isDirectory = [perms hasPrefix:@"d"];
        entry.isSymlink = [perms hasPrefix:@"l"];
        [_entries addObject:entry];
    }
    [_tableView reloadData];
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return (NSInteger)_entries.count;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"FileCell"];
    if (!cell) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:@"FileCell"];
        cell.backgroundColor = [UIColor clearColor];
        cell.textLabel.font = [UIFont monospacedSystemFontOfSize:12.0 weight:UIFontWeightMedium];
        cell.detailTextLabel.font = [UIFont monospacedSystemFontOfSize:10.5 weight:UIFontWeightRegular];
    }
    UKFileEntry *e = _entries[(NSUInteger)indexPath.row];
    NSString *icon = e.isDirectory ? @"📁" : (e.isSymlink ? @"🔗" : @"📄");
    cell.textLabel.text = [NSString stringWithFormat:@"%@ %@", icon, e.name];
    cell.textLabel.textColor = e.isDirectory
        ? [UIColor colorWithRed:0.38 green:0.78 blue:0.98 alpha:1.0]
        : [UIColor colorWithWhite:0.92 alpha:1.0];
    cell.detailTextLabel.text = [NSString stringWithFormat:@"%@ · %@ B", e.permissions, e.sizeText];
    cell.detailTextLabel.textColor = [UIColor colorWithWhite:0.55 alpha:1.0];
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    UKFileEntry *e = _entries[(NSUInteger)indexPath.row];
    NSString *fullPath = [_currentPath isEqualToString:@"/"]
        ? [NSString stringWithFormat:@"/%@", e.name]
        : [NSString stringWithFormat:@"%@/%@", _currentPath, e.name];
    if (e.isDirectory) {
        [self navigateToPath:fullPath];
    } else {
        _previewHeaderLabel.text = [NSString stringWithFormat:@"📄 %@", fullPath];
        NSString *cmd = [NSString stringWithFormat:@"head -c 4096 '%@' 2>&1", fullPath];
        [[UKKernelBridge sharedBridge] execCommand:cmd completion:^(NSString *stdoutText, NSString *stderrText, int exitCode) {
            self->_previewTextView.text = stdoutText.length ? stdoutText : (stderrText.length ? stderrText : @"(空文件或二进制文件)");
        }];
    }
}

@end
