#import "SettingsViewController.h"

#import "LauncherPaths.h"

@interface SettingsViewController ()
@property(nonatomic, strong) UITextView *summaryView;
@end

@implementation SettingsViewController

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"状态";
    self.view.backgroundColor = [UIColor systemBackgroundColor];
    [self buildInterface];
    [self refreshSummary];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self refreshSummary];
}

- (void)buildInterface {
    _summaryView = [[UITextView alloc] init];
    _summaryView.editable = NO;
    _summaryView.selectable = YES;
    _summaryView.font = [UIFont monospacedSystemFontOfSize:13.0 weight:UIFontWeightRegular];
    _summaryView.backgroundColor = [UIColor secondarySystemBackgroundColor];
    _summaryView.layer.cornerRadius = 8.0;
    _summaryView.textContainerInset = UIEdgeInsetsMake(12, 12, 12, 12);
    _summaryView.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:_summaryView];

    UILayoutGuide *safe = self.view.safeAreaLayoutGuide;
    [NSLayoutConstraint activateConstraints:@[
        [_summaryView.topAnchor constraintEqualToAnchor:safe.topAnchor constant:16.0],
        [_summaryView.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor constant:20.0],
        [_summaryView.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor constant:-20.0],
        [_summaryView.bottomAnchor constraintEqualToAnchor:safe.bottomAnchor constant:-16.0],
    ]];
}

- (void)refreshSummary {
    NSMutableString *summary = [NSMutableString string];
    NSFileManager *fm = [NSFileManager defaultManager];

    [summary appendString:@"--- 数据包 ---\n"];
    NSData *packData = [NSData dataWithContentsOfURL:LauncherPaths.packStateFile];
    NSDictionary *packState = [NSJSONSerialization JSONObjectWithData:packData options:0 error:nil];
    if ([packState isKindOfClass:[NSDictionary class]]) {
        [summary appendFormat:@"build: %@\n",
            [packState[@"build"] description] ?: @"未知"];
        [summary appendFormat:@"files: %@\n", packState[@"files"] ?: @"0"];
        unsigned long long bytes = [packState[@"bytes"] isKindOfClass:[NSNumber class]]
            ? [packState[@"bytes"] unsignedLongLongValue]
            : 0;
        [summary appendFormat:@"size: %@\n",
            [NSByteCountFormatter stringFromByteCount:(long long)bytes
                countStyle:NSByteCountFormatterCountStyleFile]];
    } else {
        [summary appendString:@"(未导入)\n"];
    }

    [summary appendString:@"\n--- 账号 ---\n"];
    NSData *accountData = [NSData dataWithContentsOfURL:LauncherPaths.accountFile];
    NSDictionary *account = [NSJSONSerialization JSONObjectWithData:accountData options:0 error:nil];
    NSString *steamID = [account isKindOfClass:[NSDictionary class]]
        ? [account[@"steam_id64"] description]
        : nil;
    [summary appendFormat:@"steam: %@\n",
        steamID.length > 0 ? steamID : @"(未登录)"];

    [summary appendString:@"\n--- 房间 ---\n"];
    NSData *roomsData = [NSData dataWithContentsOfURL:LauncherPaths.roomsFile];
    NSDictionary *roomsState = [NSJSONSerialization JSONObjectWithData:roomsData options:0 error:nil];
    if ([roomsState isKindOfClass:[NSDictionary class]] &&
        [roomsState[@"rooms"] isKindOfClass:[NSArray class]]) {
        NSUInteger count = [(NSArray *)roomsState[@"rooms"] count];
        NSString *selected = [roomsState[@"selected"] isKindOfClass:[NSString class]]
            ? roomsState[@"selected"]
            : @"";
        [summary appendFormat:@"total: %lu\n", (unsigned long)count];
        [summary appendFormat:@"selected: %@\n",
            selected.length > 0 ? selected : @"(无)"];
    } else {
        [summary appendString:@"total: 0\n"];
    }

    [summary appendString:@"\n--- 模组 ---\n"];
    NSURL *modsDirectory = [LauncherPaths.stateDirectory
        URLByAppendingPathComponent:@"mods" isDirectory:YES];
    NSUInteger modCount = 0;
    NSUInteger enabledCount = 0;
    NSData *enabledData = [NSData dataWithContentsOfURL:
        [LauncherPaths.stateDirectory URLByAppendingPathComponent:@"mods-enabled.json"]];
    NSDictionary *enabledState = [NSJSONSerialization JSONObjectWithData:enabledData options:0 error:nil];
    NSArray *enabledList = [enabledState isKindOfClass:[NSDictionary class]]
        && [enabledState[@"enabled"] isKindOfClass:[NSArray class]]
        ? enabledState[@"enabled"]
        : nil;
    if ([fm fileExistsAtPath:modsDirectory.path]) {
        for (NSURL *child in [fm contentsOfDirectoryAtURL:modsDirectory
            includingPropertiesForKeys:nil
            options:0
            error:nil]) {
            if ([[child URLByAppendingPathComponent:@"modinfo.lua"]
                    checkResourceIsReachableAndReturnError:nil]) {
                modCount++;
                if ([enabledList isKindOfClass:[NSArray class]] &&
                    [enabledList containsObject:child.lastPathComponent]) {
                    enabledCount++;
                }
            }
        }
    }
    [summary appendFormat:@"total: %lu\nenabled: %lu\n", (unsigned long)modCount, (unsigned long)enabledCount];

    [summary appendString:@"\n--- 版本 ---\n"];
    NSString *versionText = [NSString stringWithContentsOfURL:LauncherPaths.versionTextFile
              encoding:NSUTF8StringEncoding
                 error:nil];
    [summary appendFormat:@"pc_version: %@\n",
        versionText.length > 0
            ? [versionText stringByTrimmingCharactersInSet:
                  [NSCharacterSet whitespaceAndNewlineCharacterSet]]
            : @"(未知)"];

    self.summaryView.text = summary;
}

@end
