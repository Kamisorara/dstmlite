#import "dstm_pack_importer.h"

#import "dstm_zip.h"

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

static void WritePackState(NSURL *dataRoot,
                           NSString *pcVersion,
                           NSString *packName,
                           NSUInteger files,
                           unsigned long long bytes,
                           NSString *updatedAt) {
    NSDictionary *state = @{
        @"build": pcVersion ?: @"0",
        @"files": @(files),
        @"bytes": @(bytes),
        @"pack_name": packName ?: @"",
        @"importedAt": updatedAt,
    };
    NSData *json = [NSJSONSerialization dataWithJSONObject:state
                                                   options:NSJSONWritingPrettyPrinted
                                                     error:nil];
    if (json != nil) {
        NSString *statePath = [[dataRoot.path stringByDeletingLastPathComponent]
            stringByAppendingPathComponent:@"pack-state.json"];
        [json writeToFile:statePath atomically:YES];
    }
}

static bool UnsafePackEntryName(const char *name) {
    size_t len = name != NULL ? strlen(name) : 0;

    if (name == NULL || len == 0) {
        return true;
    }
    for (size_t i = 0; i < len; i++) {
        unsigned char c = (unsigned char)name[i];
        if (c < 0x20 || c == ':' || c == '\\') {
            return true;
        }
    }
    if (name[0] == '/') {
        return true;
    }
    if (name[len - 1] == '/') {
        return false;
    }
    for (const char *cursor = name; *cursor != '\0'; cursor++) {
        if (cursor[0] == '/' && (cursor[1] == '/' || cursor[1] == '\0')) {
            return true;
        }
        if (cursor == name || cursor[-1] == '/') {
            if (cursor[0] == '.' && cursor[1] == '.' &&
                (cursor[2] == '/' || cursor[2] == '\0')) {
                return true;
            }
        }
    }
    return false;
}

#pragma mark - Progress plumbing

@interface DSTMPackImportStats ()
@property(nonatomic, assign) NSUInteger filesDone;
@property(nonatomic, assign) NSUInteger filesTotal;
@property(nonatomic, assign) unsigned long long bytesDone;
@property(nonatomic, assign) unsigned long long bytesTotal;
@property(nonatomic, assign) unsigned long long compressedBytesTotal;
@property(nonatomic, copy) NSString *phase;
- (void)addBytes:(unsigned long long)bytes;
@end

@implementation DSTMPackImportStats

- (void)addBytes:(unsigned long long)bytes {
    _bytesDone += bytes;
}

- (NSString *)statusText {
    double denominator = [_phase isEqualToString:@"copy"] &&
                                 _compressedBytesTotal > 0
                             ? (double)_compressedBytesTotal
                             : (double)_bytesTotal;
    double fraction = denominator > 0
        ? (double)_bytesDone / denominator
        : 0.0;
    if ([_phase isEqualToString:@"hash"]) {
        return [NSString stringWithFormat:@"校验中（%.0f%%）",
            fraction * 100.0];
    }
    if ([_phase isEqualToString:@"copy"]) {
        return [NSString stringWithFormat:@"导入资源包（%.0f%%）",
            fraction * 100.0];
    }
    return [NSString stringWithFormat:@"解包中 %lu / %lu（%.0f%%）",
        (unsigned long)_filesDone, (unsigned long)_filesTotal,
        fraction * 100.0];
}

@end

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

/*
 * DSTM-compatible import keeps the ZIP on disk and mounts entries at runtime.
 * The original pack is still copied into the sandbox because security-scoped
 * picker access does not survive a process restart.
 */
+ (NSURL *)activePackPathForDataRoot:(NSURL *)dataRoot {
    return [[dataRoot.URLByDeletingLastPathComponent
        URLByAppendingPathComponent:@"packs" isDirectory:YES]
        URLByAppendingPathComponent:@"active.dstpack"];
}

+ (NSError *)copyPackAtURL:(NSURL *)source
                    toPath:(NSString *)destination
                 withStats:(DSTMPackImportStats *)stats
                  progress:(DSTMPackProgressBlock)progress {
    NSFileManager *fm = [NSFileManager defaultManager];
    NSError *error = nil;
    NSFileHandle *sourceHandle =
        [NSFileHandle fileHandleForReadingFromURL:source error:&error];
    NSFileHandle *destinationHandle;

    if (sourceHandle == nil) {
        return error ?: PackError(3, @"无法读取资源包");
    }
    [fm removeItemAtPath:destination error:nil];
    if (![fm createFileAtPath:destination contents:nil attributes:nil]) {
        return PackError(4, @"无法创建沙盒资源包文件");
    }
    destinationHandle = [NSFileHandle fileHandleForWritingAtPath:destination];
    if (destinationHandle == nil) {
        return PackError(4, @"无法创建沙盒资源包文件");
    }

    while (true) {
        NSData *chunk = [sourceHandle readDataOfLength:4 * 1024 * 1024];
        if (chunk.length == 0) {
            break;
        }
        [destinationHandle writeData:chunk];
        stats.bytesDone += chunk.length;
        if (progress != nil) {
            progress(stats);
        }
    }
    [destinationHandle synchronizeFile];
    [destinationHandle closeFile];
    [sourceHandle closeFile];
    return nil;
}

+ (void)runImportPackAtURL:(NSURL *)url
                  dataRoot:(NSURL *)dataRoot
                  stateDir:(NSString *)stateDir
                  progress:(DSTMPackProgressBlock)progress
                completion:(DSTMPackImportCompletionBlock)completion {
    NSFileManager *fm = [NSFileManager defaultManager];
    NSString *packPath = url.path;
    NSString *dataPath = dataRoot.path;
    NSString *activePath = [self activePackPathForDataRoot:dataRoot].path;
    NSString *stagingPath = [activePath stringByAppendingString:@".tmp"];
    DSTMPackImportStats *stats = [[DSTMPackImportStats alloc] init];
    NSString *pcVersion = nil;
    NSString *summary = nil;
    NSError *error = nil;
    char zerr[512] = {0};
    dstm_zip *zip = NULL;
    unsigned long long bytesTotal = 0;
    NSUInteger filesTotal = 0;
    BOOL scoped = [url startAccessingSecurityScopedResource];

    stats.phase = @"copy";
    packPath = packPath ?: @"";
    {
        NSDictionary *attributes = [fm attributesOfItemAtPath:packPath
                                                        error:nil];
        stats.bytesTotal = [attributes[NSFileSize] unsignedLongLongValue];
    }
    stats.compressedBytesTotal = stats.bytesTotal;
    zip = dstm_zip_open(packPath.fileSystemRepresentation, zerr, sizeof(zerr));
    if (zip == NULL) {
        error = PackError(3, [NSString stringWithFormat:
            @"无法读取资源包：%@", [NSString stringWithUTF8String:zerr]]);
        goto finish;
    }

    for (size_t i = 0; i < dstm_zip_count(zip); i++) {
        const dstm_zip_entry *entry = dstm_zip_entry_at(zip, i);
        if (entry == NULL || entry->is_dir ||
            strcmp(entry->name, kPackManifestName.UTF8String) == 0) {
            continue;
        }
        if (UnsafePackEntryName(entry->name)) {
            error = PackError(3, [NSString stringWithFormat:
                @"资源包含有不安全路径：%@",
                [NSString stringWithUTF8String:entry->name]]);
            goto finish;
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

    pcVersion = [self stringFromValue:nil];
    {
        long manifestIndex = dstm_zip_find(zip, kPackManifestName.UTF8String);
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
            if ([object isKindOfClass:[NSDictionary class]]) {
                pcVersion = [self stringFromValue:
                    ((NSDictionary *)object)[@"build"]];
            }
        }
    }
    if (pcVersion.length == 0) {
        pcVersion = ReadTrimmedEntry(zip, kPackVersionTxtName.UTF8String);
    }
    if (pcVersion.length == 0) {
        pcVersion = @"0";
    }

    for (NSString *required in @[
        @"levels/tiles/cave.tex",
        @"sound/dontstarve.fev",
    ]) {
        if (dstm_zip_find(zip, required.UTF8String) < 0) {
            error = PackError(5, [NSString stringWithFormat:
                @"导入校验失败：缺少 %@", required]);
            goto finish;
        }
    }

    if (![fm createDirectoryAtPath:activePath.stringByDeletingLastPathComponent
       withIntermediateDirectories:YES
                        attributes:nil
                             error:nil]) {
        error = PackError(4, @"无法创建资源包目录");
        goto finish;
    }
    error = [self copyPackAtURL:url
                         toPath:stagingPath
                      withStats:stats
                       progress:progress];
    if (error != nil) {
        goto finish;
    }

    [fm removeItemAtPath:activePath error:nil];
    if (![fm moveItemAtPath:stagingPath toPath:activePath error:&error]) {
        error = error ?: PackError(4, @"无法登记资源包");
        goto finish;
    }

    /* Old extracted media must not shadow entries supplied by the active ZIP. */
    [fm removeItemAtPath:dataPath error:nil];
    [fm createDirectoryAtPath:dataPath
      withIntermediateDirectories:YES
                       attributes:nil
                            error:nil];
    stats.filesDone = filesTotal;
    stats.bytesDone = bytesTotal;
    stats.bytesTotal = bytesTotal;
    if (progress != nil) {
        progress(stats);
    }

    WritePackState(dataRoot, pcVersion, url.lastPathComponent ?: @"",
                   filesTotal, bytesTotal, IsoTimestamp());
    WriteVersionState(stateDir, pcVersion, url.lastPathComponent ?: @"",
                      activePath.lastPathComponent, IsoTimestamp());
    summary = [NSString stringWithFormat:@"已登记 %lu 个文件（%@）",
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
    if (error != nil) {
        [fm removeItemAtPath:stagingPath error:nil];
    }
    WriteImportLog(stateDir, url.lastPathComponent, activePath, error == nil,
                   error.localizedDescription ?: summary);
    completion(summary, error);
}

@end
