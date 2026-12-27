#import "LauncherPaths.h"

static NSString *const kAppGroup = @"group.com.dstmlite.shared";
static NSString *const kStateComponent = @"DoNotStarveTogether";
static NSString *const kDataComponent = @"data";

static NSURL *DocumentsURL(NSString *component, NSString *filename) {
    NSArray<NSString *> *paths = NSSearchPathForDirectoriesInDomains(
        NSDocumentDirectory, NSUserDomainMask, YES);
    NSURL *directory = [NSURL fileURLWithPath:
        [paths.firstObject stringByAppendingPathComponent:component]
                                                        isDirectory:YES];
    return [directory URLByAppendingPathComponent:filename];
}

@implementation LauncherPaths

+ (NSURL *)sharedContainer {
    NSURL *container = [[NSFileManager defaultManager]
        containerURLForSecurityApplicationGroupIdentifier:kAppGroup];
    if (container != nil) {
        return container;
    }
    NSArray<NSString *> *paths = NSSearchPathForDirectoriesInDomains(
        NSDocumentDirectory, NSUserDomainMask, YES);
    return [NSURL fileURLWithPath:paths.firstObject ?: NSTemporaryDirectory()
                                      isDirectory:YES];
}

+ (NSURL *)stateDirectory {
    return [[self sharedContainer]
        URLByAppendingPathComponent:kStateComponent isDirectory:YES];
}

+ (NSURL *)dataDirectory {
    return [[self sharedContainer]
        URLByAppendingPathComponent:kDataComponent isDirectory:YES];
}

+ (NSURL *)accountFile {
    return [[self stateDirectory] URLByAppendingPathComponent:@"account.json"];
}

+ (NSURL *)pendingLoginFile {
    return [[self stateDirectory]
        URLByAppendingPathComponent:@"account-login.json"];
}

+ (NSURL *)packStateFile {
    return [[self sharedContainer] URLByAppendingPathComponent:@"pack-state.json"];
}

+ (NSURL *)roomsFile {
    return [[self stateDirectory] URLByAppendingPathComponent:@"rooms.json"];
}

+ (NSURL *)autoJoinFile {
    return [[self stateDirectory]
        URLByAppendingPathComponent:@"dstm_auto_join.lua"];
}

+ (NSURL *)versionFile {
    return [[self stateDirectory] URLByAppendingPathComponent:@"version.json"];
}

+ (NSURL *)versionTextFile {
    return [[self stateDirectory]
        URLByAppendingPathComponent:@"dstm-version.txt"];
}

+ (NSURL *)versionLuaFile {
    return [[self stateDirectory]
        URLByAppendingPathComponent:@"dstm_pc_version.lua"];
}

@end
