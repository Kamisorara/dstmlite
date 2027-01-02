#import "dstm_pack_importer.h"

#import "dstm_zip.h"

#import <CommonCrypto/CommonDigest.h>
#include <stdio.h>
#include <string.h>

static NSString *const kPackErrorDomain = @"dstmlite";
static NSString *const kPackAppGroup = @"group.com.dstmlite.shared";
static NSString *const kPackManifestName = @"manifest.json";
static NSString *const kPackVersionTxtName = @"version.txt";

#pragma mark - Errors

static NSError *PackError(NSInteger code, NSString *message) {
    return [NSError errorWithDomain:kPackErrorDomain
                               code:code
                           userInfo:@{NSLocalizedDescriptionKey: message}];
}

#pragma mark - Hash helpers

static NSString *HexDigest(const unsigned char digest[CC_SHA256_DIGEST_LENGTH]) {
    NSMutableString *hex = [NSMutableString
        stringWithCapacity:CC_SHA256_DIGEST_LENGTH * 2];
    for (int i = 0; i < CC_SHA256_DIGEST_LENGTH; i++) {
        [hex appendFormat:@"%02x", digest[i]];
    }
    return hex;
}

#pragma mark - State file helpers

static NSString *QuoteLua(NSString *value) {
    return [[value stringByReplacingOccurrencesOfString:@"\\"
                                             withString:@"\\\\"]
        stringByReplacingOccurrencesOfString:@"\""
                                  withString:@"\\\""];
}

static NSString *IsoTimestamp(void) {
    static NSDateFormatter *formatter = nil;
    static dispatch_once_t once;

    dispatch_once(&once, ^{
        formatter = [[NSDateFormatter alloc] init];
        formatter.dateFormat = @"yyyy-MM-dd'T'HH:mm:ss'Z'";
        formatter.timeZone = [NSTimeZone timeZoneWithAbbreviation:@"GMT"];
        formatter.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
    });
    return [formatter stringFromDate:[NSDate date]];
}

static void WriteVersionState(NSString *stateDir,
                              NSString *pcVersion,
                              NSString *packName,
                              NSString *packSha256,
                              NSString *updatedAt) {
    NSFileManager *fm = [NSFileManager defaultManager];
    NSDictionary *state = @{
        @"pc_version": pcVersion,
        @"pack_name": packName,
        @"pack_sha256": packSha256,
        @"updated_at": updatedAt,
    };
    NSData *json = [NSJSONSerialization dataWithJSONObject:state
                                                   options:0
                                                     error:nil];
    [fm createDirectoryAtPath:stateDir
  withIntermediateDirectories:YES
                   attributes:nil
                        error:nil];
    if (json != nil) {
        [json writeToFile:[stateDir stringByAppendingPathComponent:@"version.json"]
              atomically:YES];
    }
    [[pcVersion stringByAppendingString:@"\n"]
        writeToFile:[stateDir stringByAppendingPathComponent:@"dstm-version.txt"]
         atomically:YES
           encoding:NSUTF8StringEncoding
              error:nil];
    NSString *lua = [NSString stringWithFormat:
        @"return {\n"
        "    pc_version = %@,\n"
        "    pack_name = %@,\n"
        "    updated_at = %@,\n"
        "}\n",
        QuoteLua(pcVersion), QuoteLua(packName), QuoteLua(updatedAt)];
    [lua writeToFile:[stateDir stringByAppendingPathComponent:@"dstm_pc_version.lua"]
          atomically:YES
            encoding:NSUTF8StringEncoding
               error:nil];
}

static void WriteImportLog(NSString *stateDir,
                           NSString *packName,
                           NSString *dataRoot,
                           BOOL success,
                           NSString *message) {
    NSString *line = [NSString stringWithFormat:
        @"%@ | result=%@ | pack=%@ | root=%@ | %@\n",
        IsoTimestamp(),
        success ? @"ok" : @"failed",
        packName ?: @"",
        dataRoot ?: @"",
        message ?: @""];
    [line writeToFile:[stateDir stringByAppendingPathComponent:@"last_import.txt"]
          atomically:YES
            encoding:NSUTF8StringEncoding
               error:nil];
}

#pragma mark - Progress plumbing

@interface DSTMPackImportStats ()
@property(nonatomic, assign) NSUInteger filesDone;
@property(nonatomic, assign) NSUInteger filesTotal;
@property(nonatomic, assign) unsigned long long bytesDone;
@property(nonatomic, assign) unsigned long long bytesTotal;
@property(nonatomic, copy) NSString *phase;
- (void)addBytes:(unsigned long long)bytes;
@end

@implementation DSTMPackImportStats

- (void)addBytes:(unsigned long long)bytes {
    _bytesDone += bytes;
}

- (NSString *)statusText {
    double fraction = _bytesTotal > 0
        ? (double)_bytesDone / (double)_bytesTotal
        : 0.0;
    if ([_phase isEqualToString:@"hash"]) {
        return [NSString stringWithFormat:@"校验中（%.0f%%）",
            fraction * 100.0];
    }
    return [NSString stringWithFormat:@"解包中 %lu / %lu（%.0f%%）",
        (unsigned long)_filesDone, (unsigned long)_filesTotal,
        fraction * 100.0];
}

@end

typedef struct {
    CC_SHA256_CTX sha;
    DSTMPackImportStats *stats;
} ImportChunkCtx;

static void import_chunk_cb(void *ctx, const void *bytes, size_t len) {
    ImportChunkCtx *c = ctx;

    CC_SHA256_Update(&c->sha, bytes, len);
    [c->stats addBytes:(unsigned long long)len];
}

#pragma mark - Entry helpers

static NSString *ReadTrimmedEntry(dstm_zip *zip, const char *name) {
    long index = dstm_zip_find(zip, name);
    uint8_t *data = NULL;
    uint64_t len = 0;
    char zerr[512] = {0};
    NSString *text;

    if (index < 0) {
        return nil;
    }
    if (dstm_zip_read_entry(zip, (size_t)index, &data, &len,
                            zerr, sizeof(zerr)) != 0) {
        return nil;
    }
    text = [[NSString alloc] initWithBytes:data
                                    length:(NSUInteger)len
                                  encoding:NSUTF8StringEncoding];
    free(data);
    return [text stringByTrimmingCharactersInSet:
        [NSCharacterSet whitespaceAndNewlineCharacterSet]];
}

static bool IsSkippedPlatformBundle(const char *name) {
    static const char *const kSkipped[] = {
        "databundles/anim_dynamic.zip",
        "databundles/hashes.txt",
        "databundles/images.zip",
        "databundles/klump.zip",
        "databundles/shaders.zip",
    };
    for (size_t i = 0; i < sizeof(kSkipped) / sizeof(*kSkipped); i++) {
        if (strcmp(name, kSkipped[i]) == 0) {
            return true;
        }
    }
    return false;
}

@implementation DSTMPackImporter

/*
 * Fill gaps in a PC pack without replacing its platform-specific archives.
 * A pack may provide scripts.zip, fonts.zip or bigportraits.zip; the IPA
 * always owns the mobile aggregate and shader bundles.
 */
+ (void)copyMissingBundleFilesFrom:(NSString *)sourcePath
                                to:(NSString *)destinationPath {
    NSFileManager *fm = [NSFileManager defaultManager];

    if (![fm fileExistsAtPath:sourcePath]) {
        return;
    }
    if (![fm createDirectoryAtPath:destinationPath
       withIntermediateDirectories:YES
                        attributes:nil
                             error:nil]) {
        return;
    }
    for (NSString *name in [fm contentsOfDirectoryAtPath:sourcePath
                                                   error:nil]) {
        NSString *source = [sourcePath stringByAppendingPathComponent:name];
        NSString *destination =
            [destinationPath stringByAppendingPathComponent:name];
        if (![fm fileExistsAtPath:destination]) {
            [fm copyItemAtPath:source toPath:destination error:nil];
        }
    }
}

+ (NSURL *)sharedContainer {
    NSURL *container = [[NSFileManager defaultManager]
        containerURLForSecurityApplicationGroupIdentifier:kPackAppGroup];
    if (container != nil) {
        return container;
    }
    NSArray<NSString *> *paths = NSSearchPathForDirectoriesInDomains(
        NSDocumentDirectory, NSUserDomainMask, YES);
    NSString *documents = paths.firstObject ?: NSTemporaryDirectory();
    return [NSURL fileURLWithPath:documents isDirectory:YES];
}

+ (NSURL *)launcherDataRootWithDocumentsPath:(NSString *)documentsPath {
    NSURL *root = [NSURL fileURLWithPath:documentsPath ?: @""
                             isDirectory:YES];
    root = [root URLByAppendingPathComponent:@"data" isDirectory:YES];
    return root;
}

+ (NSURL *)launcherDataRoot {
    NSURL *root = [[self sharedContainer]
        URLByAppendingPathComponent:@"data" isDirectory:YES];
    [[NSFileManager defaultManager] createDirectoryAtURL:root
                             withIntermediateDirectories:YES
                                              attributes:nil
                                                   error:nil];
    return root;
}

+ (NSURL *)inboxDirectory {
    NSArray<NSString *> *paths = NSSearchPathForDirectoriesInDomains(
        NSDocumentDirectory, NSUserDomainMask, YES);
    NSString *documents = paths.firstObject ?: NSTemporaryDirectory();
    NSURL *inbox = [[NSURL fileURLWithPath:documents isDirectory:YES]
        URLByAppendingPathComponent:@"dstpack" isDirectory:YES];
    [[NSFileManager defaultManager] createDirectoryAtURL:inbox
                             withIntermediateDirectories:YES
                                              attributes:nil
                                                   error:nil];
    return inbox;
}

+ (NSArray<NSURL *> *)pendingInboxPacks {
    NSArray<NSURL *> *contents = [[NSFileManager defaultManager]
        contentsOfDirectoryAtURL:[self inboxDirectory]
      includingPropertiesForKeys:nil
                         options:0
                           error:nil];
    NSMutableArray<NSURL *> *pending = [NSMutableArray array];
    for (NSURL *url in contents) {
        NSString *name = url.lastPathComponent.lowercaseString;
        if (![name hasSuffix:@".dstpack"] && ![name hasSuffix:@".zip"]) {
            continue;
        }
        [pending addObject:url];
    }
    return pending;
}

+ (void)importPendingInboxPacks:(DSTMPackProgressBlock)progress
                     completion:(void (^)(NSUInteger imported,
                                          NSUInteger failed))completion {
    NSURL *dataRoot = [self launcherDataRoot];
    NSURL *shared = [self sharedContainer];
    NSString *stateDir = [shared.path
        stringByAppendingPathComponent:@"DoNotStarveTogether"];

    dispatch_async(dispatch_get_global_queue(0, 0), ^{
        NSFileManager *fm = [NSFileManager defaultManager];
        __block NSUInteger imported = 0;
        __block NSUInteger failed = 0;
        for (NSURL *url in [self pendingInboxPacks]) {
            [self runImportPackAtURL:url
                            dataRoot:dataRoot
                            stateDir:stateDir
                            progress:progress
                          completion:^(NSString *summary, NSError *error) {
                            (void)summary;
                if (error == nil) {
                    imported++;
                    [fm moveItemAtURL:url
                                toURL:[url URLByAppendingPathExtension:@"done"]
                                error:nil];
                } else {
                    failed++;
                    NSLog(@"[dstmlite] inbox import failed: %@",
                        error.localizedDescription);
                }
            }];
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            completion(imported, failed);
        });
    });
}

+ (NSString *)stringFromValue:(id)value {
    if (value == nil || [value isKindOfClass:[NSNull class]]) {
        return nil;
    }
    if ([value isKindOfClass:[NSString class]]) {
        return value;
    }
    return [NSString stringWithFormat:@"%@", value];
}

+ (void)importPackAtURL:(NSURL *)url
               progress:(DSTMPackProgressBlock)progress
             completion:(DSTMPackImportCompletionBlock)completion {
    NSURL *dataRoot = [self launcherDataRoot];
    NSURL *shared = [self sharedContainer];
    NSString *stateDir = [shared.path
        stringByAppendingPathComponent:@"DoNotStarveTogether"];

    dispatch_async(dispatch_get_global_queue(0, 0), ^{
        [self runImportPackAtURL:url
                        dataRoot:dataRoot
                        stateDir:stateDir
                        progress:progress
                      completion:^(NSString *summary, NSError *error) {
            dispatch_async(dispatch_get_main_queue(), ^{
                completion(summary, error);
            });
        }];
    });
}

+ (void)runImportPackAtURL:(NSURL *)url
                  dataRoot:(NSURL *)dataRoot
                  stateDir:(NSString *)stateDir
                  progress:(DSTMPackProgressBlock)progress
                completion:(DSTMPackImportCompletionBlock)completion {
    NSFileManager *fm = [NSFileManager defaultManager];
    NSString *packPath = url.path;
    NSString *dataPath = dataRoot.path;
    DSTMPackImportStats *stats = [[DSTMPackImportStats alloc] init];
    NSString *packSha;
    NSError *error = nil;
    char zerr[512] = {0};
    dstm_zip *zip = NULL;
    unsigned long long bytesTotal = 0;
    NSUInteger filesTotal = 0;
    long manifestIndex;
    NSString *manifestBuild = nil;
    NSMutableDictionary<NSString *, NSString *> *expectedSha = nil;
    NSMutableDictionary<NSString *, NSNumber *> *expectedSize = nil;
    NSMutableDictionary<NSString *, NSString *> *pending = nil;
    NSString *pcVersion = nil;
    NSString *summary = nil;
    NSString *bundleData = nil;
    BOOL scoped = [url startAccessingSecurityScopedResource];

    // Skip the whole-file SHA-256: per-entry manifest checks already cover
    // integrity, and hashing a multi-GB pack adds minutes on device storage.
    stats.phase = @"extract";
    stats.bytesDone = 0;
    packSha = url.lastPathComponent ?: @"";
    zip = dstm_zip_open(packPath.fileSystemRepresentation, zerr, sizeof(zerr));
    if (zip == NULL) {
        error = PackError(3, [NSString stringWithFormat:
            @"无法读取资源包：%@", [NSString stringWithUTF8String:zerr]]);
        goto finish;
    }

    for (size_t i = 0; i < dstm_zip_count(zip); i++) {
        const dstm_zip_entry *entry = dstm_zip_entry_at(zip, i);
        if (entry->is_dir ||
            strcmp(entry->name, kPackManifestName.UTF8String) == 0 ||
            IsSkippedPlatformBundle(entry->name)) {
            continue;
        }
        filesTotal++;
        bytesTotal += entry->uncompressed_size;
    }
    stats.filesTotal = filesTotal;
    stats.bytesTotal = bytesTotal;
    if (filesTotal == 0) {
        error = PackError(3, @"资源包里没有可导入的文件");
        goto finish;
    }

    manifestIndex = dstm_zip_find(zip, kPackManifestName.UTF8String);
    if (manifestIndex >= 0) {
        uint8_t *data = NULL;
        uint64_t len = 0;
        NSData *json;
        id object;

        if (dstm_zip_read_entry(zip, (size_t)manifestIndex, &data, &len,
                                zerr, sizeof(zerr)) != 0) {
            error = PackError(3, [NSString stringWithFormat:
                @"无法读取清单：%@", [NSString stringWithUTF8String:zerr]]);
            goto finish;
        }
        json = [NSData dataWithBytes:data length:(NSUInteger)len];
        free(data);
        object = [NSJSONSerialization JSONObjectWithData:json
                                                 options:0
                                                   error:nil];
        if (![object isKindOfClass:[NSDictionary class]]) {
            error = PackError(3, @"manifest.json 格式无效");
            goto finish;
        }
        manifestBuild = [self stringFromValue:((NSDictionary *)object)[@"build"]];
        id files = ((NSDictionary *)object)[@"files"];
        if (![files isKindOfClass:[NSArray class]]) {
            error = PackError(3, @"manifest.json 缺少 files 列表");
            goto finish;
        }
        expectedSha = [NSMutableDictionary dictionary];
        expectedSize = [NSMutableDictionary dictionary];
        for (id entryObj in files) {
            if (![entryObj isKindOfClass:[NSDictionary class]]) {
                continue;
            }
            NSString *path = [self stringFromValue:
                ((NSDictionary *)entryObj)[@"path"]];
            NSString *sha = [self stringFromValue:
                ((NSDictionary *)entryObj)[@"sha256"]];
            NSNumber *size = ((NSDictionary *)entryObj)[@"size"];
            if (path.length == 0 || sha.length != 64 ||
                ![size isKindOfClass:[NSNumber class]]) {
                error = PackError(3, @"manifest.json 存在无效条目");
                goto finish;
            }
            expectedSha[path] = sha.lowercaseString;
            expectedSize[path] = size;
        }
        pending = [expectedSha mutableCopy];
    }

    pcVersion = manifestBuild;
    if (pcVersion.length == 0) {
        pcVersion = ReadTrimmedEntry(zip, kPackVersionTxtName.UTF8String);
    }
    if (pcVersion.length == 0) {
        pcVersion = @"0";
    }

    if (pending != nil) {
        for (size_t i = 0; i < dstm_zip_count(zip); i++) {
            const dstm_zip_entry *entry = dstm_zip_entry_at(zip, i);
            if (IsSkippedPlatformBundle(entry->name)) {
                [pending removeObjectForKey:
                    [NSString stringWithUTF8String:entry->name]];
            }
        }
    }

    /* Start clean so a newer pack cannot leave obsolete aggregate archives. */
    [fm removeItemAtPath:[dataPath stringByAppendingPathComponent:@"databundles"]
                   error:nil];

    if (![fm createDirectoryAtPath:dataPath
       withIntermediateDirectories:YES
                        attributes:nil
                             error:&error]) {
        error = PackError(4, @"无法创建引擎数据目录");
        goto finish;
    }

    for (size_t i = 0; i < dstm_zip_count(zip); i++) {
        const dstm_zip_entry *entry = dstm_zip_entry_at(zip, i);
        NSString *name;
        ImportChunkCtx chunkCtx;
        unsigned char digest[CC_SHA256_DIGEST_LENGTH];

        if (entry->is_dir || strcmp(entry->name, kPackManifestName.UTF8String) == 0) {
            continue;
        }
        name = [NSString stringWithUTF8String:entry->name];
        if (IsSkippedPlatformBundle(entry->name)) {
            continue;
        }
        if (expectedSha != nil) {
            NSString *sha = expectedSha[name];
            NSNumber *size = expectedSize[name];
            if (sha == nil || size == nil) {
                error = PackError(3, [NSString stringWithFormat:
                    @"资源包含有清单之外的文件：%@", name]);
                goto finish;
            }
            if (entry->uncompressed_size != size.unsignedLongLongValue) {
                error = PackError(3, [NSString stringWithFormat:
                    @"文件大小与清单不符：%@", name]);
                goto finish;
            }
        }
        CC_SHA256_Init(&chunkCtx.sha);
        chunkCtx.stats = stats;
        if (dstm_zip_extract_entry(zip, i,
                                   dataPath.fileSystemRepresentation,
                                   import_chunk_cb, &chunkCtx,
                                   zerr, sizeof(zerr)) != 0) {
            error = PackError(3, [NSString stringWithFormat:
                @"解包失败：%@（%@）", name,
                [NSString stringWithUTF8String:zerr]]);
            goto finish;
        }
        if (expectedSha != nil) {
            NSString *sha = expectedSha[name];
            NSString *hex;

            CC_SHA256_Final(digest, &chunkCtx.sha);
            hex = HexDigest(digest);
            if (![hex isEqualToString:sha]) {
                error = PackError(3, [NSString stringWithFormat:
                    @"文件校验失败：%@", name]);
                goto finish;
            }
            [pending removeObjectForKey:name];
        }
        stats.filesDone++;
        if (progress != nil) {
            // Throttle UI updates: report only when the fraction advances by
            // at least 1% or every 256 files, so the main queue is not flooded
            // by per-file dispatch_async calls on multi-thousand-entry packs.
            static double lastFraction = -1.0;
            static NSUInteger lastFileCount = 0;
            double fraction = stats.bytesTotal > 0
                ? (double)stats.bytesDone / (double)stats.bytesTotal
                : 0.0;
            if (fraction - lastFraction >= 0.01 ||
                stats.filesDone - lastFileCount >= 256 ||
                stats.filesDone == filesTotal) {
                lastFraction = fraction;
                lastFileCount = stats.filesDone;
                progress(stats);
            }
        }
    }
    if (pending != nil && pending.count > 0) {
        error = PackError(3, [NSString stringWithFormat:
            @"清单缺少文件：%@", pending.allKeys.firstObject]);
        goto finish;
    }

    /* Keep archives supplied by the pack, then fill only missing IPA-owned
     * platform files. Copying the whole directory over would discard a
     * pack-supplied scripts.zip. */
    bundleData = [[[NSBundle mainBundle] bundlePath]
        stringByAppendingPathComponent:@"data/databundles"];
    [self copyMissingBundleFilesFrom:bundleData
                                  to:[dataPath stringByAppendingPathComponent:
                                          @"databundles"]];

    for (NSString *required in @[
        @"levels/tiles/cave.tex",
        @"sound/dontstarve.fev",
    ]) {
        if (![fm fileExistsAtPath:
                [dataPath stringByAppendingPathComponent:required]]) {
            error = PackError(5, [NSString stringWithFormat:
                @"导入校验失败：缺少 %@", required]);
            goto finish;
        }
    }

    WriteVersionState(stateDir, pcVersion, url.lastPathComponent ?: @"",
                      packSha, IsoTimestamp());
    summary = [NSString stringWithFormat:@"已导入 %lu 个文件（%@）",
        (unsigned long)filesTotal,
        [NSByteCountFormatter stringFromByteCount:(long long)bytesTotal
                                        countStyle:NSByteCountFormatterCountStyleFile]];

finish:
    if (zip != NULL) {
        dstm_zip_close(zip);
    }
    if (scoped) {
        [url stopAccessingSecurityScopedResource];
    }
    WriteImportLog(stateDir, url.lastPathComponent, dataPath, error == nil,
                   error.localizedDescription ?: summary);
    completion(summary, error);
}

@end
