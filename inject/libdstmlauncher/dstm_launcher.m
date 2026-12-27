/*
 * dstm_launcher.m - dstmlite runtime.
 *
 * Responsibilities:
 *   1. read version / room state written by the desktop toolchain;
 *   2. materialise dstm_auto_join.lua next to the engine's mod directory;
 *   3. show a minimal overlay so the user can see launcher state.
 *
 * The overlay deliberately stays out of the way: it is a single translucent
 * strip at the top of the key window and removes itself after a few seconds.
 */

#import "dstm_launcher.h"

#import "dstm_pack_importer.h"

#import <UIKit/UIKit.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>

static NSString *const kDSTMVersionJSON = @"version.json";
static NSString *const kDSTMRoomsJSON = @"rooms.json";
static NSString *const kDSTMAutoJoinLua = @"dstm_auto_join.lua";
static NSString *const kDSTMAppGroup = @"group.com.dstmlite.shared";

// Redeclare the readonly properties as readwrite so the loader can populate them.
@interface DSTMLauncherVersion ()
@property(nonatomic, copy) NSString *pcVersion;
@property(nonatomic, copy) NSString *packName;
@property(nonatomic, copy) NSString *packSHA256;
@property(nonatomic, copy) NSString *updatedAt;
@end

@interface DSTMLauncherRoom ()
@property(nonatomic, copy) NSString *identifier;
@property(nonatomic, copy) NSString *address;
@property(nonatomic, assign) uint16_t port;
@property(nonatomic, copy) NSString *password;
@property(nonatomic, copy) NSString *tunnelHost;
@property(nonatomic, assign) uint16_t tunnelPort;
@end

#pragma mark - DSTMLauncherVersion

@implementation DSTMLauncherVersion

+ (instancetype)readFromDirectory:(NSString *)directory {
    NSString *path = [directory stringByAppendingPathComponent:kDSTMVersionJSON];
    NSData *data = [NSData dataWithContentsOfFile:path];
    if (data == nil) {
        return nil;
    }
    NSError *error = nil;
    id object = [NSJSONSerialization JSONObjectWithData:data options:0 error:&error];
    if (![object isKindOfClass:[NSDictionary class]]) {
        return nil;
    }
    NSDictionary *dict = object;

    DSTMLauncherVersion *version = [[self alloc] init];
    version.pcVersion = [dict[@"pc_version"] copy] ?: @"0";
    version.packName = [dict[@"pack_name"] copy] ?: @"";
    version.packSHA256 = [dict[@"pack_sha256"] copy] ?: @"";
    version.updatedAt = [dict[@"updated_at"] copy] ?: @"";
    return version;
}

@end

#pragma mark - DSTMLauncherRoom

@implementation DSTMLauncherRoom

- (NSString *)connectHost {
    return _tunnelHost.length > 0 ? _tunnelHost : _address;
}

- (uint16_t)connectPort {
    return _tunnelPort != 0 ? _tunnelPort : _port;
}

@end

#pragma mark - Room loading

static NSArray<DSTMLauncherRoom *> *DSTMLoadRooms(NSString *directory) {
    NSString *path = [directory stringByAppendingPathComponent:kDSTMRoomsJSON];
    NSData *data = [NSData dataWithContentsOfFile:path];
    if (data == nil) {
        return @[];
    }

    id object = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
    if (![object isKindOfClass:[NSDictionary class]]) {
        return @[];
    }

    NSArray *raw = ((NSDictionary *)object)[@"rooms"];
    if (![raw isKindOfClass:[NSArray class]]) {
        return @[];
    }

    NSMutableArray<DSTMLauncherRoom *> *rooms = [NSMutableArray array];
    for (id entry in raw) {
        if (![entry isKindOfClass:[NSDictionary class]]) {
            continue;
        }
        NSDictionary *dict = entry;
        DSTMLauncherRoom *room = [[DSTMLauncherRoom alloc] init];
        room.identifier = [dict[@"id"] copy] ?: @"";
        room.address = [dict[@"ip"] copy] ?: @"";
        room.port = (uint16_t)[dict[@"port"] unsignedShortValue];
        room.password = [dict[@"password"] copy] ?: @"";
        room.tunnelHost = [dict[@"tunnel_host"] copy] ?: @"";
        room.tunnelPort = (uint16_t)[dict[@"tunnel_port"] unsignedShortValue];
        [rooms addObject:room];
    }
    return rooms;
}

#pragma mark - Lua escaping

static NSString *DSTMLuaQuote(NSString *value) {
    NSMutableString *out = [NSMutableString stringWithString:@"\""];
    [value enumerateSubstringsInRange:NSMakeRange(0, value.length)
                             options:NSStringEnumerationByComposedCharacterSequences
                          usingBlock:^(NSString *substring, NSRange substringRange,
                                       NSRange enclosingRange, BOOL *stop) {
                              if ([substring isEqualToString:@"\""]) {
                                  [out appendString:@"\\\""];
                              } else if ([substring isEqualToString:@"\\"]) {
                                  [out appendString:@"\\\\"];
                              } else if ([substring isEqualToString:@"\n"]) {
                                  [out appendString:@"\\n"];
                              } else if ([substring isEqualToString:@"\r"]) {
                                  [out appendString:@"\\r"];
                              } else if ([substring isEqualToString:@"\t"]) {
                                  [out appendString:@"\\t"];
                              } else {
                                  [out appendString:substring];
                              }
                          }];
    [out appendString:@"\""];
    return out;
}

static NSString *DSTMRandomNonce(void) {
    static const char hex[] = "0123456789abcdef";
    unsigned char bytes[16];
    arc4random_buf(bytes, sizeof(bytes));

    NSMutableString *nonce = [NSMutableString stringWithCapacity:32];
    for (size_t i = 0; i < sizeof(bytes); i++) {
        [nonce appendFormat:@"%c%c", hex[bytes[i] >> 4], hex[bytes[i] & 0x0F]];
    }
    return nonce;
}

#pragma mark - DSTMAutoJoinWriter

@implementation DSTMAutoJoinWriter

+ (BOOL)writeRoom:(DSTMLauncherRoom *)room
            toPath:(NSString *)path
             error:(NSError * _Nullable * _Nullable)error {
    if (room == nil || path.length == 0) {
        if (error) {
            *error = [NSError errorWithDomain:@"dstmlite"
                                         code:1
                                     userInfo:@{NSLocalizedDescriptionKey: @"room and path required"}];
        }
        return NO;
    }

    NSTimeInterval ts = [[NSDate date] timeIntervalSince1970];
    NSString *lua = [NSString stringWithFormat:
                     @"return { ip=%@, port=%d, password=%@, ts=%lld, nonce=%@ }\n",
                     DSTMLuaQuote(room.connectHost),
                     room.connectPort,
                     DSTMLuaQuote(room.password),
                     (long long)ts,
                     DSTMLuaQuote(DSTMRandomNonce())];

    NSFileManager *fm = [NSFileManager defaultManager];
    NSString *parent = [path stringByDeletingLastPathComponent];
    if (parent.length > 0 && ![fm fileExistsAtPath:parent]) {
        [fm createDirectoryAtPath:parent withIntermediateDirectories:YES attributes:nil error:nil];
    }
    return [lua writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:error];
}

@end

#pragma mark - Overlay

static UIWindow *DSTMKeyWindow(void) {
    for (UIScene *scene in [UIApplication sharedApplication].connectedScenes) {
        if (![scene isKindOfClass:[UIWindowScene class]]) {
            continue;
        }
        for (UIWindow *candidate in ((UIWindowScene *)scene).windows) {
            if (candidate.isKeyWindow) {
                return candidate;
            }
        }
    }
    return nil;
}

@interface DSTMOverlayView : UIView
@property(nonatomic, strong) UILabel *label;
@end

@implementation DSTMOverlayView

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        self.backgroundColor = [UIColor colorWithWhite:0.0 alpha:0.65];
        self.layer.cornerRadius = 6.0;
        self.autoresizingMask = UIViewAutoresizingFlexibleWidth;

        _label = [[UILabel alloc] init];
        _label.textColor = [UIColor whiteColor];
        _label.font = [UIFont systemFontOfSize:13.0];
        _label.numberOfLines = 0;
        _label.translatesAutoresizingMaskIntoConstraints = NO;
        [self addSubview:_label];

        [NSLayoutConstraint activateConstraints:@[
            [_label.topAnchor constraintEqualToAnchor:self.topAnchor constant:8.0],
            [_label.bottomAnchor constraintEqualToAnchor:self.bottomAnchor constant:-8.0],
            [_label.leadingAnchor constraintEqualToAnchor:self.leadingAnchor constant:12.0],
            [_label.trailingAnchor constraintEqualToAnchor:self.trailingAnchor constant:-12.0],
        ]];
    }
    return self;
}

@end

static void DSTMShowOverlay(NSString *message) {
    dispatch_async(dispatch_get_main_queue(), ^{
        UIWindow *window = DSTMKeyWindow();
        if (window == nil) {
            return;
        }

        CGRect bounds = window.bounds;
        DSTMOverlayView *overlay = [[DSTMOverlayView alloc]
            initWithFrame:CGRectMake(16.0, 52.0, bounds.size.width - 32.0, 44.0)];
        overlay.label.text = message;
        [window addSubview:overlay];

        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 5 * NSEC_PER_SEC),
                       dispatch_get_main_queue(), ^{
                           [UIView animateWithDuration:0.3
                                            animations:^{
                                                overlay.alpha = 0.0;
                                            }
                                            completion:^(BOOL finished) {
                                                [overlay removeFromSuperview];
                                            }];
                       });
    });
}

#pragma mark - Control panel

@interface DSTMPanelView : UIView
@property(nonatomic, copy) void (^onImportTapped)(void);
@property(nonatomic, strong) UILabel *titleLabel;
@property(nonatomic, strong) UILabel *detailLabel;
@property(nonatomic, strong) UIProgressView *progressView;
@property(nonatomic, strong) UIButton *importButton;
@property(nonatomic, strong) UIButton *toggleButton;
@property(nonatomic, copy) UIButtonConfiguration *toggleConfiguration;
@property(nonatomic, assign) BOOL expanded;
- (void)applyLayout;
@end

@implementation DSTMPanelView

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        self.backgroundColor = [UIColor colorWithWhite:0.0 alpha:0.72];
        self.layer.cornerRadius = 10.0;
        self.autoresizingMask = UIViewAutoresizingFlexibleWidth;

        _titleLabel = [[UILabel alloc] initWithFrame:CGRectMake(0, 0, 0, 0)];
        _titleLabel.textColor = [UIColor whiteColor];
        _titleLabel.font = [UIFont systemFontOfSize:13.0];
        _titleLabel.numberOfLines = 1;
        _titleLabel.translatesAutoresizingMaskIntoConstraints = NO;
        [self addSubview:_titleLabel];

        _detailLabel = [[UILabel alloc] initWithFrame:CGRectMake(0, 0, 0, 0)];
        _detailLabel.textColor = [UIColor colorWithWhite:1.0 alpha:0.75];
        _detailLabel.font = [UIFont systemFontOfSize:12.0];
        _detailLabel.numberOfLines = 2;
        _detailLabel.translatesAutoresizingMaskIntoConstraints = NO;
        [self addSubview:_detailLabel];

        _progressView = [[UIProgressView alloc]
            initWithProgressViewStyle:UIProgressViewStyleDefault];
        _progressView.hidden = YES;
        _progressView.translatesAutoresizingMaskIntoConstraints = NO;
        [self addSubview:_progressView];

        UIButtonConfiguration *importConfig =
            [UIButtonConfiguration filledButtonConfiguration];
        importConfig.title = @"导入资源包";
        importConfig.image = [UIImage systemImageNamed:@"square.and.arrow.down"];
        _importButton = [UIButton buttonWithConfiguration:importConfig
                                           primaryAction:nil];
        [_importButton addTarget:self
                          action:@selector(importTapped)
                forControlEvents:UIControlEventTouchUpInside];
        [self addSubview:_importButton];

        _toggleConfiguration = [UIButtonConfiguration tintedButtonConfiguration];
        _toggleConfiguration.image = [UIImage systemImageNamed:@"chevron.down"];
        _toggleButton = [UIButton buttonWithConfiguration:_toggleConfiguration
                                           primaryAction:nil];
        [_toggleButton addTarget:self
                          action:@selector(toggleTapped)
                forControlEvents:UIControlEventTouchUpInside];
        [self addSubview:_toggleButton];

        [self applyLayout];
    }
    return self;
}

- (void)applyLayout {
    CGFloat width = self.frame.size.width;
    CGRect frame = self.frame;

    frame.size.height = self.expanded ? 128.0 : 44.0;
    self.frame = frame;

    _titleLabel.frame = CGRectMake(12.0, 10.0, width - 64.0, 20.0);
    _toggleButton.frame = CGRectMake(width - 46.0, 6.0, 34.0, 32.0);
    _importButton.frame = CGRectMake(12.0, 38.0, width - 24.0, 36.0);
    _progressView.frame = CGRectMake(12.0, 80.0, width - 24.0, 4.0);
    _detailLabel.frame = CGRectMake(12.0, 88.0, width - 24.0, 32.0);

    _importButton.hidden = !self.expanded;
    _progressView.hidden = !self.expanded;
    _detailLabel.hidden = !self.expanded;
    _toggleConfiguration.image = [UIImage systemImageNamed:
        self.expanded ? @"chevron.up" : @"chevron.down"];
    _toggleButton.configuration = _toggleConfiguration;
}

- (void)toggleTapped {
    self.expanded = !self.expanded;
    [self applyLayout];
}

- (void)importTapped {
    if (self.onImportTapped != nil) {
        self.onImportTapped();
    }
}

@end

@interface DSTMPanelController : NSObject <UIDocumentPickerDelegate>
@property(nonatomic, strong) DSTMPanelView *panel;
@property(nonatomic, strong) UIDocumentPickerViewController *picker;
@property(nonatomic, strong) UIWindow *pickerWindow;
@property(nonatomic, assign) BOOL importing;
+ (instancetype)sharedController;
- (void)mountInKeyWindow;
- (void)refreshWithVersion:(DSTMLauncherVersion *)version
                     rooms:(NSUInteger)roomCount;
+ (UIViewController *)topViewController;
@end

static DSTMPanelController *gPanelController = nil;

@implementation DSTMPanelController

+ (instancetype)sharedController {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        gPanelController = [[self alloc] init];
    });
    return gPanelController;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _panel = [[DSTMPanelView alloc]
            initWithFrame:CGRectMake(16.0, 52.0, 200.0, 44.0)];
        _panel.hidden = YES;
        __weak typeof(self) weakSelf = self;
        _panel.onImportTapped = ^{
            [weakSelf presentPackPicker];
        };
    }
    return self;
}

+ (UIViewController *)topViewController {
    UIWindow *window = DSTMKeyWindow();
    UIViewController *root = window.rootViewController;
    while (root.presentedViewController != nil) {
        root = root.presentedViewController;
    }
    return root;
}

- (void)mountInKeyWindow {
    [self mountInKeyWindowWithRetry:10];
}

- (void)mountInKeyWindowWithRetry:(NSInteger)remaining {
    dispatch_async(dispatch_get_main_queue(), ^{
        UIWindow *window = DSTMKeyWindow();
        if (window != nil) {
            if (self.panel.superview == nil) {
                CGRect frame = self.panel.frame;
                frame.size.width = window.bounds.size.width - 32.0;
                self.panel.frame = frame;
                [self.panel applyLayout];
                [window addSubview:self.panel];
                self.panel.hidden = NO;
            }
        } else if (remaining > 0) {
            dispatch_after(
                dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1 * NSEC_PER_SEC)),
                dispatch_get_main_queue(), ^{
                    [self mountInKeyWindowWithRetry:remaining - 1];
                });
        }
    });
}

- (void)refreshWithVersion:(DSTMLauncherVersion *)version
                     rooms:(NSUInteger)roomCount {
    NSString *title;
    NSString *detail;

    if (version != nil && version.pcVersion.length > 0 &&
        ![version.pcVersion isEqualToString:@"0"]) {
        title = [NSString stringWithFormat:@"DSTMLite · PC 构建 %@",
            version.pcVersion];
        detail = [NSString stringWithFormat:@"资源包：%@ · 房间：%lu",
            version.packName, (unsigned long)roomCount];
    } else {
        title = @"DSTMLite · 未导入 PC 资源包";
        detail = @"选择 .dstpack 或 zip 资源包后自动解包加载";
    }
    self.panel.titleLabel.text = title;
    self.panel.detailLabel.text = detail;
}

- (void)presentPackPicker {
    UIViewController *top;
    NSMutableArray<UTType *> *types;
    UTType *zipType;
    UTType *packType;

    if (self.importing) {
        return;
    }
    top = [DSTMPanelController topViewController];
    if (top == nil) {
        DSTMShowOverlay(@"无法打开文件选择器");
        return;
    }
    types = [NSMutableArray array];
    zipType = [UTType typeWithIdentifier:@"public.zip-archive"];
    packType = [UTType typeWithFilenameExtension:@"dstpack"];
    if (zipType != nil) {
        [types addObject:zipType];
    }
    if (packType != nil) {
        [types addObject:packType];
    }
    if (types.count == 0) {
        [types addObject:[UTType typeWithIdentifier:@"public.data"]];
    }
    self.picker = [[UIDocumentPickerViewController alloc]
        initForOpeningContentTypes:types asCopy:NO];
    self.picker.allowsMultipleSelection = NO;
    self.picker.delegate = self;
    if (self.pickerWindow == nil) {
        UIWindowScene *scene = nil;
        for (UIScene *candidate in
            [UIApplication sharedApplication].connectedScenes) {
            if ([candidate isKindOfClass:[UIWindowScene class]]) {
                scene = (UIWindowScene *)candidate;
                break;
            }
        }
        if (scene != nil) {
            self.pickerWindow = [[UIWindow alloc] initWithWindowScene:scene];
        } else {
            self.pickerWindow = [[UIWindow alloc]
                initWithFrame:DSTMKeyWindow().bounds];
        }
        self.pickerWindow.windowLevel = UIWindowLevelAlert + 100.0;
        self.pickerWindow.rootViewController = [[UIViewController alloc] init];
        self.pickerWindow.hidden = NO;
    }
    [self.pickerWindow makeKeyAndVisible];
    [self.pickerWindow.rootViewController presentViewController:self.picker
                                                      animated:YES
                                                    completion:nil];
}

- (void)documentPicker:(UIDocumentPickerViewController *)controller
didPickDocumentsAtURLs:(NSArray<NSURL *> *)urls {
    [self.picker dismissViewControllerAnimated:YES completion:^{
        self.pickerWindow.hidden = YES;
    }];
    self.picker = nil;
    NSURL *url = urls.firstObject;
    if (url != nil) {
        [self startImport:url];
    }
}

- (void)documentPickerWasCancelled:(UIDocumentPickerViewController *)controller {
    [self.picker dismissViewControllerAnimated:YES completion:^{
        self.pickerWindow.hidden = YES;
    }];
    self.picker = nil;
}

- (void)importInbox {
    if (self.importing) {
        return;
    }
    NSArray<NSURL *> *pending = [DSTMPackImporter pendingInboxPacks];
    if (pending.count == 0) {
        return;
    }
    self.importing = YES;
    self.panel.expanded = YES;
    [self.panel applyLayout];
    self.panel.importButton.enabled = NO;
    self.panel.progressView.hidden = NO;
    self.panel.progressView.progress = 0.0f;
    self.panel.detailLabel.text = @"发现待导入数据包...";
    __weak typeof(self) weakSelf = self;
    [DSTMPackImporter importPendingInboxPacks:^(DSTMPackImportStats *stats) {
        dispatch_async(dispatch_get_main_queue(), ^{
            [weakSelf applyProgress:stats];
        });
    }
        completion:^(NSUInteger imported, NSUInteger failed) {
        [weakSelf inboxImportFinished:imported failed:failed];
    }];
}

- (void)inboxImportFinished:(NSUInteger)imported failed:(NSUInteger)failed {
    self.importing = NO;
    self.panel.importButton.enabled = YES;
    self.panel.progressView.hidden = YES;
    if (imported > 0) {
        self.panel.detailLabel.text = [NSString stringWithFormat:
            @"自动导入 %lu 个数据包", (unsigned long)imported];
        DSTMShowOverlay([NSString stringWithFormat:
            @"自动导入 %lu 个数据包 · 请重启游戏生效",
            (unsigned long)imported]);
        DSTMLauncherVersion *version = [DSTMLauncherVersion readFromDirectory:
            [DSTMLauncher stateDirectory]];
        if (version != nil && version.pcVersion.length > 0) {
            self.panel.titleLabel.text = [NSString stringWithFormat:
                @"DSTMLite · PC 构建 %@", version.pcVersion];
        }
    } else if (failed > 0) {
        self.panel.detailLabel.text = @"自动导入失败";
        DSTMShowOverlay(@"自动导入失败：文件校验未通过");
    }
}

- (void)startImport:(NSURL *)url {
    if (self.importing) {
        return;
    }
    self.importing = YES;
    self.panel.importButton.enabled = NO;
    self.panel.expanded = YES;
    [self.panel applyLayout];
    self.panel.progressView.hidden = NO;
    self.panel.progressView.progress = 0.0f;
    self.panel.detailLabel.text = @"准备导入...";
    DSTMShowOverlay([NSString stringWithFormat:@"开始导入 %@",
        url.lastPathComponent]);
    __weak typeof(self) weakSelf = self;
    [DSTMPackImporter importPackAtURL:url
        progress:^(DSTMPackImportStats *stats) {
            dispatch_async(dispatch_get_main_queue(), ^{
                [weakSelf applyProgress:stats];
            });
        }
        completion:^(NSString *summary, NSError *error) {
            [weakSelf importFinishedWithSummary:summary error:error];
        }];
}

- (void)applyProgress:(DSTMPackImportStats *)stats {
    float fraction = stats.bytesTotal > 0
        ? (float)((double)stats.bytesDone / (double)stats.bytesTotal)
        : 0.0f;
    self.panel.progressView.progress = fraction;
    self.panel.detailLabel.text = stats.statusText;
}

- (void)importFinishedWithSummary:(NSString *)summary error:(NSError *)error {
    self.importing = NO;
    self.panel.importButton.enabled = YES;
    self.panel.progressView.hidden = YES;
    if (error != nil) {
        self.panel.detailLabel.text = @"导入失败";
        DSTMShowOverlay([NSString stringWithFormat:@"导入失败：%@",
            error.localizedDescription]);
        return;
    }
    self.panel.detailLabel.text = summary;
    DSTMShowOverlay([NSString stringWithFormat:@"%@ · 请重启游戏生效",
        summary]);
    DSTMLauncherVersion *version = [DSTMLauncherVersion readFromDirectory:
        [DSTMLauncher stateDirectory]];
    if (version != nil && version.pcVersion.length > 0) {
        self.panel.titleLabel.text = [NSString stringWithFormat:
            @"DSTMLite · PC 构建 %@", version.pcVersion];
    }
}

@end

#pragma mark - Entry point

@implementation DSTMLauncher

+ (NSURL *)sharedContainer {
    NSURL *container = [[NSFileManager defaultManager]
        containerURLForSecurityApplicationGroupIdentifier:kDSTMAppGroup];
    if (container != nil) {
        return container;
    }

    NSArray<NSString *> *paths = NSSearchPathForDirectoriesInDomains(
        NSDocumentDirectory, NSUserDomainMask, YES);
    return [NSURL fileURLWithPath:paths.firstObject ?: NSTemporaryDirectory()
                                      isDirectory:YES];
}

+ (NSString *)stateDirectory {
    NSURL *shared = [self sharedContainer];
    if (shared != nil) {
        return [shared.path stringByAppendingPathComponent:@"DoNotStarveTogether"];
    }

    NSArray<NSString *> *paths = NSSearchPathForDirectoriesInDomains(
        NSDocumentDirectory, NSUserDomainMask, YES);
    NSString *documents = paths.firstObject;
    if (documents == nil) {
        return NSTemporaryDirectory();
    }
    return [documents stringByAppendingPathComponent:@"DoNotStarveTogether"];
}

+ (void)start {
    NSString *stateDir = [self stateDirectory];

    [[NSFileManager defaultManager] createDirectoryAtPath:stateDir
                              withIntermediateDirectories:YES
                                               attributes:nil
                                                    error:nil];

    DSTMLauncherVersion *version = [DSTMLauncherVersion readFromDirectory:stateDir];
    NSArray<DSTMLauncherRoom *> *rooms = DSTMLoadRooms(stateDir);

    // The engine reads the most recently registered room. The desktop
    // toolchain controls ordering through rooms.json.
    if (rooms.count > 0) {
        DSTMLauncherRoom *room = rooms.lastObject;
        NSString *luaPath = [stateDir stringByAppendingPathComponent:@"mods"];
        luaPath = [luaPath stringByAppendingPathComponent:kDSTMAutoJoinLua];
        NSError *error = nil;
        if (![DSTMAutoJoinWriter writeRoom:room toPath:luaPath error:&error]) {
            NSLog(@"[dstmlite] auto-join write failed: %@", error);
        }
    }

    DSTMPanelController *ui = [DSTMPanelController sharedController];
    [ui refreshWithVersion:version rooms:rooms.count];
    [ui mountInKeyWindow];
    [ui importInbox];
}

@end

__attribute__((constructor))
static void dstmlite_init(void) {
    // Defer until UIKit is up; a constructor runs before the app finishes launching.
    dispatch_async(dispatch_get_main_queue(), ^{
        [DSTMLauncher start];
    });
}
