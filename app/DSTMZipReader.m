#import "DSTMZipReader.h"

#import <zlib.h>
#import <CommonCrypto/CommonDigest.h>

NSString *const DSTMZipErrorDomain = @"DSTMZipErrorDomain";

static const uint32_t SIG_EOCD = 0x06054b50;
static const uint32_t SIG_CENTRAL = 0x02014b50;
static const uint32_t SIG_LOCAL = 0x04034b50;

// enum rather than static const so buffer sizes stay compile-time constants.
enum {
    EOCD_MIN_SIZE = 22,
    EOCD_MAX_SCAN = 22 + 65535,
    IN_CHUNK = 64 * 1024,
    OUT_CHUNK = 256 * 1024,
};

static uint16_t LE16(const uint8_t *p) {
    return (uint16_t)(p[0] | ((uint16_t)p[1] << 8));
}

static uint32_t LE32(const uint8_t *p) {
    return (uint32_t)(p[0] | ((uint32_t)p[1] << 8) | ((uint32_t)p[2] << 16) |
                      ((uint32_t)p[3] << 24));
}

static NSError *ZipError(NSInteger code, NSString *message) {
    return [NSError errorWithDomain:DSTMZipErrorDomain
                               code:code
                           userInfo:@{NSLocalizedDescriptionKey : message}];
}

#pragma mark - DSTMZipEntry

@interface DSTMZipEntry ()
@property(nonatomic, copy) NSString *path;
@property(nonatomic, assign) uint64_t compressedSize;
@property(nonatomic, assign) uint64_t uncompressedSize;
@property(nonatomic, assign) uint32_t crc32;
@property(nonatomic, assign) uint16_t method;
@property(nonatomic, assign) uint64_t localHeaderOffset;
@end

@implementation DSTMZipEntry

- (BOOL)isDirectory {
    return [self.path hasSuffix:@"/"];
}

@end

#pragma mark - DSTMZipReader

@interface DSTMZipReader ()
@property(nonatomic, strong) NSFileHandle *handle;
@property(nonatomic, copy) NSArray<DSTMZipEntry *> *entries;
@property(nonatomic, strong) NSURL *URL;
@property(nonatomic, assign) unsigned long long fileSize;
@property(nonatomic, copy) NSDictionary<NSString *, DSTMZipEntry *> *index;

- (BOOL)locateDataFor:(DSTMZipEntry *)entry
                offset:(unsigned long long *)offset
                 error:(NSError * _Nullable * _Nullable)error;
- (BOOL)inflate:(DSTMZipEntry *)entry
      startingAt:(unsigned long long)dataOffset
            into:(id)sink
           error:(NSError * _Nullable * _Nullable)error;
- (void)write:(NSData *)data to:(id)sink;
@end

@implementation DSTMZipReader

- (nullable instancetype)initWithURL:(NSURL *)url error:(NSError * _Nullable * _Nullable)error {
    self = [super init];
    if (!self) {
        return nil;
    }

    _URL = url;

    NSNumber *sizeNum = nil;
    if (![url getResourceValue:&sizeNum forKey:NSURLFileSizeKey error:nil]) {
        if (error) {
            *error = ZipError(1, @"无法读取文件大小");
        }
        return nil;
    }
    _fileSize = sizeNum.unsignedLongLongValue;

    if (_fileSize < EOCD_MIN_SIZE) {
        if (error) {
            *error = ZipError(2, @"文件太小，不是 ZIP");
        }
        return nil;
    }

    _handle = [NSFileHandle fileHandleForReadingFromURL:url error:error];
    if (!_handle) {
        return nil;
    }

    unsigned long long eocdOffset = 0;
    if (![self findEOCD:&eocdOffset error:error]) {
        return nil;
    }

    if (![self parseCentralDirectoryAt:eocdOffset error:error]) {
        return nil;
    }

    NSMutableDictionary *index = [NSMutableDictionary dictionary];
    for (DSTMZipEntry *entry in _entries) {
        index[entry.path] = entry;
    }
    _index = [index copy];

    return self;
}

- (void)dealloc {
    [_handle closeFile];
}

- (BOOL)findEOCD:(unsigned long long *)outOffset error:(NSError * _Nullable * _Nullable)error {
    unsigned long long scanSize = MIN((unsigned long long)EOCD_MAX_SCAN, _fileSize);
    unsigned long long scanStart = _fileSize - scanSize;

    [_handle seekToFileOffset:scanStart];
    NSData *tail = [_handle readDataOfLength:(NSUInteger)scanSize];
    if (tail.length < EOCD_MIN_SIZE) {
        if (error) {
            *error = ZipError(3, @"无法读取文件尾部");
        }
        return NO;
    }

    const uint8_t *bytes = tail.bytes;
    NSInteger length = (NSInteger)tail.length;

    // Scan backwards so an embedded EOCD signature in the archive comment
    // does not win over the real end record.
    for (NSInteger i = length - (NSInteger)EOCD_MIN_SIZE; i >= 0; i--) {
        if (LE32(bytes + i) == SIG_EOCD) {
            *outOffset = scanStart + (unsigned long long)i;
            return YES;
        }
    }

    if (error) {
        *error = ZipError(4, @"找不到 ZIP 结束记录");
    }
    return NO;
}

- (BOOL)parseCentralDirectoryAt:(unsigned long long)eocdOffset
                           error:(NSError * _Nullable * _Nullable)error {
    [_handle seekToFileOffset:eocdOffset];
    NSData *eocd = [_handle readDataOfLength:EOCD_MIN_SIZE];
    if (eocd.length < EOCD_MIN_SIZE) {
        if (error) {
            *error = ZipError(5, @"结束记录不完整");
        }
        return NO;
    }

    const uint8_t *e = eocd.bytes;
    uint16_t totalCount = LE16(e + 10);
    uint32_t cdSize = LE32(e + 12);
    uint32_t cdOffset = LE32(e + 16);

    // 0xFFFFFFFF marks a ZIP64 field, which this reader does not support.
    if (cdOffset == 0xFFFFFFFF || cdSize == 0xFFFFFFFF) {
        if (error) {
            *error = ZipError(6, @"不支持 ZIP64，包必须小于 4 GB");
        }
        return NO;
    }

    [_handle seekToFileOffset:cdOffset];
    NSData *directory = [_handle readDataOfLength:cdSize];
    if (directory.length != cdSize) {
        if (error) {
            *error = ZipError(7, @"中央目录读取失败");
        }
        return NO;
    }

    const uint8_t *p = directory.bytes;
    NSUInteger remaining = directory.length;
    NSUInteger position = 0;
    NSMutableArray<DSTMZipEntry *> *entries = [NSMutableArray array];

    for (uint16_t i = 0; i < totalCount; i++) {
        if (position + 46 > remaining) {
            break;
        }
        if (LE32(p + position) != SIG_CENTRAL) {
            if (error) {
                *error = ZipError(8, @"中央目录条目签名错误");
            }
            return NO;
        }

        uint16_t nameLength = LE16(p + position + 28);
        uint16_t extraLength = LE16(p + position + 30);
        uint16_t commentLength = LE16(p + position + 32);
        NSUInteger recordLength = 46 + (NSUInteger)nameLength + extraLength + commentLength;
        if (position + recordLength > remaining) {
            break;
        }

        DSTMZipEntry *entry = [[DSTMZipEntry alloc] init];
        entry.method = LE16(p + position + 10);
        entry.crc32 = LE32(p + position + 16);
        entry.compressedSize = LE32(p + position + 20);
        entry.uncompressedSize = LE32(p + position + 24);
        entry.localHeaderOffset = LE32(p + position + 42);
        entry.path = [[NSString alloc] initWithBytes:p + position + 46
                                              length:nameLength
                                            encoding:NSUTF8StringEncoding];
        if (entry.path == nil) {
            entry.path = @"";
        }
        [entries addObject:entry];
        position += recordLength;
    }

    _entries = [entries copy];
    return YES;
}

- (nullable DSTMZipEntry *)entryAtPath:(NSString *)path {
    return self.index[path];
}

- (nullable NSData *)dataForEntry:(DSTMZipEntry *)entry
                           error:(NSError * _Nullable * _Nullable)error {
    // Refuse to buffer anything huge; callers should extract those instead.
    if (entry.uncompressedSize > 64 * 1024 * 1024) {
        if (error) {
            *error = ZipError(9, @"条目过大，请用流式解包");
        }
        return nil;
    }

    unsigned long long dataOffset = 0;
    if (![self locateDataFor:entry offset:&dataOffset error:error]) {
        return nil;
    }

    NSMutableData *buffer = [NSMutableData data];
    if (![self inflate:entry startingAt:dataOffset into:buffer error:error]) {
        return nil;
    }
    return buffer;
}

- (BOOL)extractEntry:(DSTMZipEntry *)entry
         toDirectory:(NSURL *)directory
        bytesWritten:(nullable unsigned long long *)bytesWritten
               error:(NSError * _Nullable * _Nullable)error {
    if (entry.isDirectory) {
        return YES;
    }

    NSString *relative = entry.path;
    NSArray<NSString *> *parts = [relative componentsSeparatedByString:@"/"];
    BOOL traversal = (relative.length == 0) || [relative hasPrefix:@"/"] ||
                     [parts containsObject:@".."];
    if (traversal) {
        if (error) {
            *error = ZipError(10, @"条目路径非法");
        }
        return NO;
    }

    NSURL *destination = [directory URLByAppendingPathComponent:relative];
    NSFileManager *fm = [NSFileManager defaultManager];
    NSURL *parent = destination.URLByDeletingLastPathComponent;

    if (![fm createDirectoryAtURL:parent
      withIntermediateDirectories:YES
                       attributes:nil
                            error:error]) {
        return NO;
    }
    if (![fm createFileAtPath:destination.path contents:nil attributes:nil]) {
        if (error) {
            *error = ZipError(11, @"无法创建输出文件");
        }
        return NO;
    }

    unsigned long long dataOffset = 0;
    if (![self locateDataFor:entry offset:&dataOffset error:error]) {
        return NO;
    }

    NSFileHandle *output = [NSFileHandle fileHandleForWritingAtPath:destination.path];
    if (!output) {
        if (error) {
            *error = ZipError(12, @"无法打开输出文件");
        }
        return NO;
    }

    CC_SHA256_CTX shaContext;
    BOOL hashing = self.verifySHA256 && !entry.isDirectory;
    if (hashing) {
        CC_SHA256_Init(&shaContext);
    }
    BOOL hashSuccess = YES;

    BOOL ok = [self inflate:entry startingAt:dataOffset into:output error:error];
    [output closeFile];

    if (ok && hashing) {
        // Compute the hash by re-reading the file we just wrote, which is
        // cheaper than intercepting every inflate chunk.
        NSFileHandle *readBack = [NSFileHandle fileHandleForReadingAtPath:destination.path];
        if (readBack != nil) {
            NSData *block = nil;
            while ((block = [readBack readDataOfLength:OUT_CHUNK]).length > 0) {
                CC_SHA256_Update(&shaContext, block.bytes, (unsigned int)block.length);
            }
            [readBack closeFile];

            unsigned char digest[CC_SHA256_DIGEST_LENGTH];
            CC_SHA256_Final(digest, &shaContext);
            NSMutableString *hex = [NSMutableString stringWithCapacity:CC_SHA256_DIGEST_LENGTH * 2];
            for (NSUInteger i = 0; i < CC_SHA256_DIGEST_LENGTH; i++) {
                [hex appendFormat:@"%02x", digest[i]];
            }
            if (self.sha256Result) {
                self.sha256Result(entry.path, hex);
            }
        } else {
            hashSuccess = NO;
        }
    }

    if (ok && bytesWritten != NULL) {
        *bytesWritten = entry.uncompressedSize;
    }
    return ok && hashSuccess;
}

- (BOOL)locateDataFor:(DSTMZipEntry *)entry
                offset:(unsigned long long *)offset
                 error:(NSError * _Nullable * _Nullable)error {
    [_handle seekToFileOffset:entry.localHeaderOffset];
    NSData *header = [_handle readDataOfLength:30];
    if (header.length < 30) {
        if (error) {
            *error = ZipError(13, @"本地文件头不完整");
        }
        return NO;
    }

    const uint8_t *h = header.bytes;
    if (LE32(h) != SIG_LOCAL) {
        if (error) {
            *error = ZipError(14, @"本地文件头签名错误");
        }
        return NO;
    }

    uint16_t nameLength = LE16(h + 26);
    uint16_t extraLength = LE16(h + 28);
    *offset = entry.localHeaderOffset + 30 + nameLength + extraLength;
    return YES;
}

- (void)write:(NSData *)data to:(id)sink {
    if ([sink isKindOfClass:[NSMutableData class]]) {
        [(NSMutableData *)sink appendData:data];
    } else if ([sink isKindOfClass:[NSFileHandle class]]) {
        [(NSFileHandle *)sink writeData:data];
    }
}

- (BOOL)inflate:(DSTMZipEntry *)entry
      startingAt:(unsigned long long)dataOffset
            into:(id)sink
           error:(NSError * _Nullable * _Nullable)error {
    [_handle seekToFileOffset:dataOffset];

    uint64_t remaining = entry.compressedSize;
    uint64_t produced = 0;
    DSTMZipProgress progress = self.progress;

    // Method 0 is a plain byte copy.
    if (entry.method == 0) {
        while (remaining > 0) {
            NSUInteger chunk = (NSUInteger)MIN((uint64_t)IN_CHUNK, remaining);
            NSData *block = [_handle readDataOfLength:chunk];
            if (block.length == 0) {
                break;
            }
            [self write:block to:sink];
            remaining -= block.length;
            produced += block.length;
            if (progress) {
                progress(produced, entry.uncompressedSize);
            }
        }
    } else if (entry.method == 8) {
        z_stream stream;
        memset(&stream, 0, sizeof(stream));
        if (inflateInit2(&stream, -15) != Z_OK) {
            if (error) {
                *error = ZipError(15, @"zlib 初始化失败");
            }
            return NO;
        }

        unsigned char outBuffer[OUT_CHUNK];
        BOOL failed = NO;

        while (remaining > 0 && !failed) {
            NSUInteger chunk = (NSUInteger)MIN((uint64_t)IN_CHUNK, remaining);
            NSData *block = [_handle readDataOfLength:chunk];
            if (block.length == 0) {
                break;
            }
            remaining -= block.length;

            stream.next_in = (Bytef *)block.bytes;
            stream.avail_in = (uInt)block.length;

            while (stream.avail_in > 0) {
                stream.next_out = outBuffer;
                stream.avail_out = (uInt)sizeof(outBuffer);

                int status = inflate(&stream, Z_NO_FLUSH);
                if (status != Z_OK && status != Z_STREAM_END && status != Z_BUF_ERROR) {
                    failed = YES;
                    break;
                }

                NSUInteger written = sizeof(outBuffer) - stream.avail_out;
                if (written > 0) {
                    [self write:[NSData dataWithBytes:outBuffer length:written] to:sink];
                    produced += written;
                    if (progress) {
                        progress(produced, entry.uncompressedSize);
                    }
                }

                if (status == Z_STREAM_END) {
                    break;
                }
            }
        }

        inflateEnd(&stream);

        if (failed) {
            if (error) {
                *error = ZipError(16, @"解压失败，数据可能已损坏");
            }
            return NO;
        }
    } else {
        if (error) {
            NSString *message = [NSString stringWithFormat:@"不支持的压缩方式 %u", entry.method];
            *error = ZipError(17, message);
        }
        return NO;
    }

    if (produced != entry.uncompressedSize) {
        if (error) {
            *error = ZipError(18, @"解压长度与目录记录不符");
        }
        return NO;
    }
    return YES;
}

@end
