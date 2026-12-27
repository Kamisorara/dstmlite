#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// Resolves launcher state to the shared app group when entitlements allow it.
@interface LauncherPaths : NSObject
@property(nonatomic, copy, readonly, class) NSURL *sharedContainer;
@property(nonatomic, copy, readonly, class) NSURL *stateDirectory;
@property(nonatomic, copy, readonly, class) NSURL *dataDirectory;
@property(nonatomic, copy, readonly, class) NSURL *accountFile;
@property(nonatomic, copy, readonly, class) NSURL *pendingLoginFile;
@property(nonatomic, copy, readonly, class) NSURL *packStateFile;
@property(nonatomic, copy, readonly, class) NSURL *roomsFile;
@property(nonatomic, copy, readonly, class) NSURL *autoJoinFile;
@property(nonatomic, copy, readonly, class) NSURL *versionFile;
@property(nonatomic, copy, readonly, class) NSURL *versionTextFile;
@property(nonatomic, copy, readonly, class) NSURL *versionLuaFile;
@end

NS_ASSUME_NONNULL_END
