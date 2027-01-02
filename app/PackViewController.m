#import "PackViewController.h"

#import "AccountViewController.h"
#import "RoomViewController.h"

#import "ModsViewController.h"

#import "TunnelViewController.h"
#import "SettingsViewController.h"

#import "LauncherPaths.h"

#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>

#import "DSTMZipReader.h"

static NSString *const kDSTMPackType = @"com.dstmlite.dstpack";

@interface PackViewController () <UIDocumentPickerDelegate>

@property(nonatomic, strong) UILabel *statusLabel;
@property(nonatomic, strong) UILabel *detailLabel;
@property(nonatomic, strong) UIButton *importButton;
@property(nonatomic, strong) UIProgressView *progressView;
@property(nonatomic, strong) UILabel *progressLabel;
@property(nonatomic, strong) UITextView *logView;

@property(nonatomic, assign) BOOL importing;
@property(nonatomic, copy) NSMutableDictionary<NSString *, NSString *> *computedHashes;
@property(nonatomic, copy) NSMutableDictionary<NSString *, NSString *> *manifestHashes;

@end

@implementation PackViewController

- (void)viewDidLoad {
    [super viewDidLoad];

    self.title = @"数据包";
    self.view.backgroundColor = [UIColor systemBackgroundColor];

    [self buildInterface];
    [self refreshStatus];
}

- (void)buildInterface {
    _statusLabel = [[UILabel alloc] init];
    _statusLabel.font = [UIFont preferredFontForTextStyle:UIFontTextStyleTitle2];
    _statusLabel.textColor = [UIColor labelColor];
    _statusLabel.numberOfLines = 0;
    _statusLabel.text = @"尚未导入数据包";

    _detailLabel = [[UILabel alloc] init];
    _detailLabel.font = [UIFont preferredFontForTextStyle:UIFontTextStyleFootnote];
    _detailLabel.textColor = [UIColor secondaryLabelColor];
    _detailLabel.numberOfLines = 0;

    UIButtonConfiguration *config = [UIButtonConfiguration filledButtonConfiguration];
    config.title = @"导入 .dstpack";
    config.contentInsets = NSDirectionalEdgeInsetsMake(14, 20, 14, 20);
    config.cornerStyle = UIButtonConfigurationCornerStyleMedium;

    _importButton = [UIButton buttonWithConfiguration:config primaryAction:nil];
    [_importButton addTarget:self
                      action:@selector(importTapped)
            forControlEvents:UIControlEventTouchUpInside];

    _progressView = [[UIProgressView alloc] initWithProgressViewStyle:UIProgressViewStyleDefault];
    _progressView.hidden = YES;

    _progressLabel = [[UILabel alloc] init];
    _progressLabel.font = [UIFont preferredFontForTextStyle:UIFontTextStyleCaption1];
    _progressLabel.textColor = [UIColor secondaryLabelColor];
    _progressLabel.hidden = YES;
    _progressLabel.text = @"准备中…";

    _logView = [[UITextView alloc] init];
    _logView.editable = NO;
    _logView.selectable = YES;
    _logView.font = [UIFont monospacedSystemFontOfSize:11.0 weight:UIFontWeightRegular];
    _logView.backgroundColor = [UIColor secondarySystemBackgroundColor];
    _logView.layer.cornerRadius = 6.0;
    _logView.text = @"";
    _logView.textContainerInset = UIEdgeInsetsMake(8, 8, 8, 8);

    UIBarButtonItem *accountItem = [[UIBarButtonItem alloc] initWithImage:
        [UIImage systemImageNamed:@"person.crop.circle"]
                                style:UIBarButtonItemStylePlain
                               target:self
                               action:@selector(showAccount)];
    UIBarButtonItem *roomItem = [[UIBarButtonItem alloc] initWithImage:
        [UIImage systemImageNamed:@"server.rack"]
                                style:UIBarButtonItemStylePlain
                               target:self
                               action:@selector(showRooms)];
    UIBarButtonItem *modItem = [[UIBarButtonItem alloc] initWithImage:
        [UIImage systemImageNamed:@"puzzlepiece.extension"]
                                style:UIBarButtonItemStylePlain
                               target:self
                               action:@selector(showMods)];
    UIBarButtonItem *tunnelItem = [[UIBarButtonItem alloc] initWithImage:
        [UIImage systemImageNamed:@"network"]
                                style:UIBarButtonItemStylePlain
                               target:self
                               action:@selector(showTunnel)];
    UIBarButtonItem *settingsItem = [[UIBarButtonItem alloc] initWithImage:
        [UIImage systemImageNamed:@"gearshape"]
                                style:UIBarButtonItemStylePlain
                               target:self
                               action:@selector(showSettings)];
    self.navigationItem.rightBarButtonItems =
        @[settingsItem, tunnelItem, modItem, roomItem, accountItem];

    UIStackView *stack = [[UIStackView alloc] initWithArrangedSubviews:@[
        _statusLabel, _detailLabel, _importButton, _progressView, _progressLabel, _logView
    ]];
    stack.axis = UILayoutConstraintAxisVertical;
    stack.spacing = 14.0;
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:stack];

    _importButton.translatesAutoresizingMaskIntoConstraints = NO;
    [_importButton.heightAnchor constraintEqualToConstant:48.0].active = YES;

    UILayoutGuide *safe = self.view.safeAreaLayoutGuide;
    [NSLayoutConstraint activateConstraints:@[
        [stack.topAnchor constraintEqualToAnchor:safe.topAnchor constant:20.0],
        [stack.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor constant:20.0],
        [stack.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor constant:-20.0],
        [stack.bottomAnchor constraintLessThanOrEqualToAnchor:safe.bottomAnchor constant:-20.0],
    ]];
}

- (void)showAccount {
    [self.navigationController pushViewController:[[AccountViewController alloc] init]
                                         animated:YES];
}

- (void)showRooms {
    [self.navigationController pushViewController:[[RoomViewController alloc] init]
                                         animated:YES];
}

- (void)showMods {
    [self.navigationController pushViewController:[[ModsViewController alloc] init]
                                         animated:YES];
}

- (void)showTunnel {
    [self.navigationController pushViewController:[[TunnelViewController alloc] init]
                                         animated:YES];
}

- (void)showSettings {
    [self.navigationController pushViewController:[[SettingsViewController alloc] init]
                                         animated:YES];
}

- (void)appendLog:(NSString *)line {
    dispatch_async(dispatch_get_main_queue(), ^{
        NSString *stamp = [self timestamp];
        self.logView.text =
            [self.logView.text stringByAppendingFormat:@"%@  %@\n", stamp, line];
        [self.logView scrollRangeToVisible:
            NSMakeRange(self.logView.text.length, 0)];
    });
}

- (NSString *)timestamp {
    static NSDateFormatter *formatter = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        formatter = [[NSDateFormatter alloc] init];
        formatter.dateFormat = @"HH:mm:ss";
    });
    return [formatter stringFromDate:[NSDate date]];
}

- (NSURL *)dataDirectory {
    return LauncherPaths.dataDirectory;
}

- (NSURL *)stateURL {
    return LauncherPaths.packStateFile;
}

- (void)refreshStatus {
    NSData *data = [NSData dataWithContentsOfURL:[self stateURL]];
    if (data == nil) {
        self.statusLabel.text = @"尚未导入数据包";
        self.detailLabel.text = @"导入后保留 ZIP 包并在启动时挂载";
        return;
    }

    NSDictionary *state = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
    if (![state isKindOfClass:[NSDictionary class]]) {
        return;
    }

    NSString *build = state[@"build"] ?: @"未知";
    NSNumber *files = state[@"files"];
    NSNumber *bytes = state[@"bytes"];

    self.statusLabel.text = [NSString stringWithFormat:@"已导入  build %@", build];
    self.detailLabel.text = [NSString stringWithFormat:@"%@ 个文件，%@",
                             files,
                             [NSByteCountFormatter stringFromByteCount:bytes.longLongValue
                                                            countStyle:NSByteCountFormatterCountStyleFile]];
}

- (void)saveStateWithBuild:(NSString *)build files:(NSUInteger)files bytes:(unsigned long long)bytes {
    NSDictionary *state = @{
        @"build" : build,
        @"files" : @(files),
        @"bytes" : @(bytes),
        @"importedAt" : [[NSDate date] description],
    };
    NSData *data = [NSJSONSerialization dataWithJSONObject:state
                                                   options:NSJSONWritingPrettyPrinted
                                                     error:nil];
    [data writeToURL:[self stateURL] atomically:YES];

    NSDictionary *version = @{
        @"pc_version" : build ?: @"0",
        @"pack_name" : @"",
        @"pack_sha256" : @"",
        @"updated_at" : [[NSDate date] description] ?: @"",
    };
    NSData *versionJSON = [NSJSONSerialization dataWithJSONObject:version
                                                          options:NSJSONWritingPrettyPrinted
                                                            error:nil];
    [versionJSON writeToURL:LauncherPaths.versionFile atomically:YES];
    [[NSString stringWithFormat:@"%@\n", build ?: @"0"]
        writeToURL:LauncherPaths.versionTextFile
        atomically:YES encoding:NSUTF8StringEncoding error:nil];
    [[NSString stringWithFormat:
        @"return {\n    pc_version = \"%@\",\n    pack_name = \"\",\n}\n",
        build ?: @"0"]
        writeToURL:LauncherPaths.versionLuaFile
        atomically:YES encoding:NSUTF8StringEncoding error:nil];
}

- (void)importTapped {
    if (self.importing) {
        return;
    }
    if (self.presentedViewController != nil) {
        return;
    }

    UIDocumentPickerViewController *picker =
        [[UIDocumentPickerViewController alloc] initWithDocumentTypes:@[ @"public.zip-archive" ]
                                                               inMode:UIDocumentPickerModeImport];
    picker.delegate = self;
    picker.allowsMultipleSelection = NO;
    UIViewController *host = self;
    while (host.presentedViewController != nil) {
        host = host.presentedViewController;
    }
    [host presentViewController:picker animated:YES completion:nil];
}

- (void)documentPickerWasCancelled:(UIDocumentPickerViewController *)controller {
    [self dismissViewControllerAnimated:YES completion:nil];
}

- (void)documentPicker:(UIDocumentPickerViewController *)controller
    didPickDocumentsAtURLs:(NSArray<NSURL *> *)urls {
    [self dismissViewControllerAnimated:YES completion:nil];

    if (urls.count == 0) {
        return;
    }
    [self importPackAtURL:urls.firstObject];
}

- (void)setImporting:(BOOL)importing {
    _importing = importing;
    dispatch_async(dispatch_get_main_queue(), ^{
        self.importButton.enabled = !importing;
        self.progressView.hidden = !importing;
        self.progressLabel.hidden = !importing;
        self.progressView.progress = 0.0;
    });
}

- (void)importPackAtURL:(NSURL *)url {
    if (self.importing) {
        return;
    }
    self.importing = YES;

    NSString *name = url.lastPathComponent ?: @"pack";
    [self appendLog:[NSString stringWithFormat:@"开始导入 %@", name]];

    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        BOOL scoped = [url startAccessingSecurityScopedResource];

        NSError *error = nil;
        DSTMZipReader *reader = [[DSTMZipReader alloc] initWithURL:url error:&error];
        if (reader == nil) {
            [self finishImportWithError:error ?: [NSError errorWithDomain:@"dstmlite"
                                                                     code:1
                                                                 userInfo:@{
                NSLocalizedDescriptionKey : @"无法打开数据包"
            }]];
            if (scoped) {
                [url stopAccessingSecurityScopedResource];
            }
            return;
        }

        NSString *build = [self readBuildFromReader:reader];
        [self appendLog:[NSString stringWithFormat:@"包内 %@ 个条目", @(reader.entries.count)]];

        self.computedHashes = [NSMutableDictionary dictionary];
        self.manifestHashes = [self loadManifestHashes:reader];
        reader.verifySHA256 = self.manifestHashes.count > 0;
        if (reader.verifySHA256) {
            reader.sha256Result = ^(NSString *path, NSString *hash) {
                self.computedHashes[path] = hash;
            };
            [self appendLog:@"检测到 manifest.json，导入后将校验 SHA-256"];
        }

        NSURL *destination = [self dataDirectory];
        unsigned long long totalBytes = 0;
        NSUInteger extracted = 0;
        NSUInteger failed = 0;

        reader.progress = ^(unsigned long long done, unsigned long long total) {
            if (total > 0) {
                dispatch_async(dispatch_get_main_queue(), ^{
                    self.progressLabel.text =
                        [NSString stringWithFormat:@"%@ / %@",
                         [NSByteCountFormatter stringFromByteCount:(long long)done
                                                        countStyle:NSByteCountFormatterCountStyleFile],
                         [NSByteCountFormatter stringFromByteCount:(long long)total
                                                        countStyle:NSByteCountFormatterCountStyleFile]];
                });
            }
        };

        for (DSTMZipEntry *entry in reader.entries) {
            unsigned long long written = 0;
            NSError *entryError = nil;
            if ([reader extractEntry:entry
                        toDirectory:destination
                       bytesWritten:&written
                              error:&entryError]) {
                extracted++;
                totalBytes += written;
            } else {
                failed++;
                [self appendLog:[NSString stringWithFormat:@"跳过 %@：%@",
                                 entry.path,
                                 entryError.localizedDescription ?: @"未知错误"]];
            }

            if (extracted % 250 == 0) {
                NSUInteger done = extracted;
                NSUInteger total = reader.entries.count;
                dispatch_async(dispatch_get_main_queue(), ^{
                    self.progressView.progress = total ? (float)done / (float)total : 0.0f;
                });
            }
        }

        if (scoped) {
            [url stopAccessingSecurityScopedResource];
        }

        [self saveStateWithBuild:build files:extracted bytes:totalBytes];

        NSUInteger verified = 0;
        NSUInteger mismatched = 0;
        if (self.manifestHashes.count > 0) {
            for (NSString *path in self.manifestHashes.allKeys) {
                NSString *expected = self.manifestHashes[path];
                NSString *actual = self.computedHashes[path];
                if (actual == nil) {
                    continue;
                }
                if ([actual isEqualToString:expected]) {
                    verified++;
                } else {
                    mismatched++;
                    [self appendLog:[NSString stringWithFormat:@"SHA-256 不匹配：%@", path]];
                }
            }
        }

        dispatch_async(dispatch_get_main_queue(), ^{
            self.progressView.progress = 1.0f;
            if (self.manifestHashes.count > 0) {
                self.progressLabel.text = [NSString stringWithFormat:
                    @"完成（%@ 校验通过，%@ 校验失败）",
                    @(verified),
                    @(mismatched)];
            } else {
                self.progressLabel.text = @"完成（仅 CRC 校验）";
            }
            [self refreshStatus];
            self.importing = NO;
        });

        if (self.manifestHashes.count > 0) {
            [self appendLog:[NSString stringWithFormat:@"SHA-256 校验：%lu 个通过，%lu 个不匹配",
                             (unsigned long)verified,
                             (unsigned long)mismatched]];
        }

        [self appendLog:[NSString stringWithFormat:@"完成：%lu 个文件，%@",
                         (unsigned long)extracted,
                         [NSByteCountFormatter stringFromByteCount:(long long)totalBytes
                                                        countStyle:NSByteCountFormatterCountStyleFile]]];
        if (failed > 0) {
            [self appendLog:[NSString stringWithFormat:@"%lu 个条目失败",
                             (unsigned long)failed]];
        }
    });
}

- (NSString *)readBuildFromReader:(DSTMZipReader *)reader {
    DSTMZipEntry *manifest = [reader entryAtPath:@"manifest.json"];
    if (manifest == nil) {
        return @"无清单";
    }

    NSData *data = [reader dataForEntry:manifest error:nil];
    if (data == nil) {
        return @"无清单";
    }

    NSDictionary *object = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
    if (![object isKindOfClass:[NSDictionary class]]) {
        return @"无清单";
    }
    return [object[@"build"] description] ?: @"无清单";
}

- (NSMutableDictionary<NSString *, NSString *> *)loadManifestHashes:(DSTMZipReader *)reader {
    NSMutableDictionary<NSString *, NSString *> *hashes = [NSMutableDictionary dictionary];
    DSTMZipEntry *manifest = [reader entryAtPath:@"manifest.json"];
    if (manifest == nil) {
        return hashes;
    }

    NSData *data = [reader dataForEntry:manifest error:nil];
    if (data == nil) {
        return hashes;
    }

    NSDictionary *object = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
    if (![object isKindOfClass:[NSDictionary class]]) {
        return hashes;
    }

    NSArray *files = object[@"files"];
    if (![files isKindOfClass:[NSArray class]]) {
        return hashes;
    }

    for (NSDictionary *file in files) {
        if (![file isKindOfClass:[NSDictionary class]]) {
            continue;
        }
        NSString *path = [file[@"path"] isKindOfClass:[NSString class]]
            ? file[@"path"]
            : nil;
        NSString *sha = [file[@"sha256"] isKindOfClass:[NSString class]]
            ? file[@"sha256"]
            : nil;
        if (path.length > 0 && sha.length == 64) {
            hashes[path] = sha.lowercaseString;
        }
    }
    return hashes;
}

- (void)finishImportWithError:(NSError *)error {
    [self appendLog:[NSString stringWithFormat:@"失败：%@", error.localizedDescription]];
    dispatch_async(dispatch_get_main_queue(), ^{
        self.importing = NO;
    });
}

@end
