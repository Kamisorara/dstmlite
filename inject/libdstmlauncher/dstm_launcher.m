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

#import <UIKit/UIKit.h>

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
        UIWindow *window = nil;
        for (UIScene *scene in [UIApplication sharedApplication].connectedScenes) {
            if (![scene isKindOfClass:[UIWindowScene class]]) {
                continue;
            }
            for (UIWindow *candidate in ((UIWindowScene *)scene).windows) {
                if (candidate.isKeyWindow) {
                    window = candidate;
                    break;
                }
            }
        }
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

    NSString *status;
    if (version != nil && version.pcVersion.length > 0) {
        status = [NSString stringWithFormat:@"DSTMLite  build %@  ·  %lu room(s)",
                  version.pcVersion, (unsigned long)rooms.count];
    } else {
        status = @"DSTMLite  no version state";
    }
    DSTMShowOverlay(status);
}

@end

__attribute__((constructor))
static void dstmlite_init(void) {
    // Defer until UIKit is up; a constructor runs before the app finishes launching.
    dispatch_async(dispatch_get_main_queue(), ^{
        [DSTMLauncher start];
    });
}
