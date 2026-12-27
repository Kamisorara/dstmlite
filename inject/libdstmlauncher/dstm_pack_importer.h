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

/*
 * The engine's own data root on device: Documents/Applications/<bundle-id>/data
 * (the engine logs this as FULLPATH). Packs are extracted here so root-relative
 * requests such as databundles/... and levels/... resolve to PC content.
 */
+ (NSURL *)engineDataRoot;

/// Composition hook used by tests; does not touch the filesystem.
+ (NSURL *)engineDataRootWithDocumentsPath:(nullable NSString *)documentsPath
                                  bundleID:(nullable NSString *)bundleID;

/// Documents/dstpack inbox that is visible in Files and Finder.
+ (NSURL *)inboxDirectory;

/// Inbox files with a dstpack/zip extension and no "done" marker.
+ (NSArray<NSURL *> *)pendingInboxPacks;

/*
 * Import every pending pack found in the inbox on a background queue.
 * Completed files are renamed with a "done" extension; completion runs on
 * the main queue with success and failure counts.
 */
+ (void)importPendingInboxPacks:(nullable DSTMPackProgressBlock)progress
                    completion:(void (^)(NSUInteger imported,
                                         NSUInteger failed))completion;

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
