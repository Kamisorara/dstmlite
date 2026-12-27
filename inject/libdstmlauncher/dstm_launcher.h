/*
 * dstm_launcher.h - public surface of the dstmlite runtime dylib.
 *
 * The dylib is loaded by the engine through an injected LC_LOAD_DYLIB.
 * It reads launcher state from the app's Documents directory, shows a
 * lightweight UIKit overlay, and materialises the auto-join Lua file the
 * engine consumes on its next launch.
 */

#ifndef DSTM_LAUNCHER_H
#define DSTM_LAUNCHER_H

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// Version state persisted by `dstmlite version set`.
@interface DSTMLauncherVersion : NSObject
@property(nonatomic, copy, readonly) NSString *pcVersion;
@property(nonatomic, copy, readonly) NSString *packName;
@property(nonatomic, copy, readonly) NSString *packSHA256;
@property(nonatomic, copy, readonly) NSString *updatedAt;

+ (nullable instancetype)readFromDirectory:(NSString *)directory;
@end

/// A single joinable room.
@interface DSTMLauncherRoom : NSObject
@property(nonatomic, copy, readonly) NSString *identifier;
@property(nonatomic, copy, readonly) NSString *address;
@property(nonatomic, assign, readonly) uint16_t port;
@property(nonatomic, copy, readonly) NSString *password;
@property(nonatomic, copy, readonly) NSString *tunnelHost;
@property(nonatomic, assign, readonly) uint16_t tunnelPort;

/// Address the engine should actually dial: the tunnel endpoint when present.
@property(nonatomic, copy, readonly) NSString *connectHost;
@property(nonatomic, assign, readonly) uint16_t connectPort;
@end

/// Writes the Lua state file consumed by the engine on launch.
@interface DSTMAutoJoinWriter : NSObject
+ (BOOL)writeRoom:(DSTMLauncherRoom *)room
            toPath:(NSString *)path
            error:(NSError * _Nullable * _Nullable)error;
@end

/// Entry point invoked from the engine's constructor.
@interface DSTMLauncher : NSObject
+ (void)start;
+ (NSString *)stateDirectory;
@end

NS_ASSUME_NONNULL_END

#endif /* DSTM_LAUNCHER_H */
