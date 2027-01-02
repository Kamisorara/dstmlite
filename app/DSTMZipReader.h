/*
 * DSTMZipReader.h - streaming ZIP reader built on zlib.
 *
 * iOS ships no public ZIP API, and .dstpack files run to ~1.9 GB, so this
 * reader never loads an archive into memory. It parses the central directory,
 * then inflates entries chunk by chunk straight into the destination file.
 *
 * Supports: stored (method 0) and deflate (method 8). ZIP64 is rejected, which
 * is fine here because a .dstpack stays under 4 GB.
 */

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

typedef void (^DSTMZipProgress)(unsigned long long done, unsigned long long total);
typedef void (^DSTMZipSHA256Result)(NSString *path, NSString *sha256Hex);

@interface DSTMZipEntry : NSObject
@property(nonatomic, copy, readonly) NSString *path;
@property(nonatomic, assign, readonly) uint64_t compressedSize;
@property(nonatomic, assign, readonly) uint64_t uncompressedSize;
@property(nonatomic, assign, readonly) uint32_t crc32;
@property(nonatomic, assign, readonly) uint16_t method;
@property(nonatomic, assign, readonly) uint64_t localHeaderOffset;
@property(nonatomic, assign, readonly) BOOL isDirectory;
@end

@interface DSTMZipReader : NSObject

- (nullable instancetype)initWithURL:(NSURL *)url error:(NSError * _Nullable * _Nullable)error;

@property(nonatomic, copy, readonly) NSArray<DSTMZipEntry *> *entries;
@property(nonatomic, strong, readonly) NSURL *URL;
@property(nonatomic, assign, readonly) unsigned long long fileSize;

/// Called during extraction with cumulative bytes. Runs on the calling thread.
@property(nonatomic, copy, nullable) DSTMZipProgress progress;

/// Called after each entry is extracted with its computed SHA-256 hex string.
/// Runs on the calling thread. Only populated when verifySHA256 is YES.
@property(nonatomic, copy, nullable) DSTMZipSHA256Result sha256Result;

/// When YES, extractEntry computes SHA-256 of the uncompressed data while
/// writing it. This adds a small CPU cost but enables post-import verification
/// without a second read pass.
@property(nonatomic, assign) BOOL verifySHA256;

/// Entry lookup by archive path. Returns nil when absent.
- (nullable DSTMZipEntry *)entryAtPath:(NSString *)path;

/// Fully read a small entry into memory. Only use for manifests and metadata.
- (nullable NSData *)dataForEntry:(DSTMZipEntry *)entry
                           error:(NSError * _Nullable * _Nullable)error;

/// Inflate one entry to a file on disk, streaming. Returns the bytes written.
- (BOOL)extractEntry:(DSTMZipEntry *)entry
           toDirectory:(NSURL *)directory
           bytesWritten:(nullable unsigned long long *)bytesWritten
                error:(NSError * _Nullable * _Nullable)error;

@end

NS_ASSUME_NONNULL_END
