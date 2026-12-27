/*
 * dstm_pack_importer.h - import .dstpack / .zip resource packs in-app.
 *
 * Packs are verified, extracted into the sandbox media root that ChangMods
 * redirects data/ requests into, and the version state files are refreshed
 * so the engine and the desktop toolchain stay in sync.
 */

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@class DSTMPackImportStats;

typedef void (^DSTMPackProgressBlock)(DSTMPackImportStats *stats);
typedef void (^DSTMPackImportCompletionBlock)(NSString * _Nullable summary,
                                              NSError * _Nullable error);

@interface DSTMPackImportStats : NSObject
@property(nonatomic, readonly, assign) NSUInteger filesDone;
@property(nonatomic, readonly, assign) NSUInteger filesTotal;
@property(nonatomic, readonly, assign) unsigned long long bytesDone;
@property(nonatomic, readonly, assign) unsigned long long bytesTotal;
@property(nonatomic, readonly, copy) NSString *statusText;
@end

@interface DSTMPackImporter : NSObject

/// Directory that ChangMods redirects relative data/ requests into.
+ (NSURL *)packDataRoot;

/// Import a pack on a background queue; completion runs on the main queue.
+ (void)importPackAtURL:(NSURL *)url
               progress:(nullable DSTMPackProgressBlock)progress
             completion:(DSTMPackImportCompletionBlock)completion;

/*
 * Synchronous import core, exposed for host tests. The public entry point
 * wraps this with a background queue and a main-queue completion callback.
 */
+ (void)runImportPackAtURL:(NSURL *)url
                  dataRoot:(NSURL *)dataRoot
                  stateDir:(NSString *)stateDir
                  progress:(nullable DSTMPackProgressBlock)progress
                completion:(DSTMPackImportCompletionBlock)completion;

@end

NS_ASSUME_NONNULL_END
