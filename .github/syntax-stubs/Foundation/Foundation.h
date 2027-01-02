#pragma clang system_header
#ifndef DSTMLITE_SYNTAX_FOUNDATION_H
#define DSTMLITE_SYNTAX_FOUNDATION_H

#include <objc/runtime.h>
#include <stdint.h>
#include <stddef.h>
#include <stdlib.h>

typedef long NSInteger;
typedef unsigned long NSUInteger;
typedef double NSTimeInterval;

typedef signed char BOOL;
#define YES ((BOOL)1)
#define NO ((BOOL)0)

typedef NSInteger NSComparisonResult;
typedef struct NSRange { NSUInteger location, length; } NSRange;
typedef long dispatch_once_t;
#define NSStringEnumerationByComposedCharacterSequences (1UL << 1)

@class NSData, NSDate, NSDateFormatter, NSError, NSFileManager, NSUUID,
  NSString, NSTimeZone, NSLocale, NSURL, NSURLComponents, NSURLQueryItem;

typedef NSString *NSNotificationName;
typedef NSString *NSErrorDomain;
typedef NSUInteger NSStringEncoding;

#define NS_ASSUME_NONNULL_BEGIN
#define NS_ASSUME_NONNULL_END
#define NSISOLatin1StringEncoding 5
#define NSUTF8StringEncoding 4
#define NSJSONWritingPrettyPrinted (1UL << 0)
#define MIN(A, B) (((A) < (B)) ? (A) : (B))

extern NSString * const NSLocalizedDescriptionKey;
extern NSString * const NSURLFileSizeKey;

enum {
  NSDocumentDirectory = 9,
  NSUserDomainMask = 1
};
NSString *NSTemporaryDirectory(void);

@class NSData, NSDate, NSDateFormatter, NSError, NSFileManager, NSUUID,
  NSString, NSTimeZone, NSURL, NSURLComponents, NSURLQueryItem;

enum {
  NSOrderedAscending = -1,
  NSOrderedSame,
  NSOrderedDescending
};

@protocol NSObject
@property(readonly) NSUInteger hash;
@property(readonly) Class class;
@property(readonly) NSString *description;
- (BOOL)isEqual:(id)object;
- (BOOL)isKindOfClass:(Class)aClass;
@end

@interface NSObject <NSObject>
+ (instancetype)alloc;
+ (instancetype)new;
+ (Class)class;
- (instancetype)init;
- (void)dealloc;
- (id)copy;
@end

@interface NSArray<ObjectType> : NSObject
@property(readonly) NSUInteger count;
- (instancetype)initWithObjects:(const ObjectType [])objects count:(NSUInteger)count;
+ (instancetype)arrayWithObjects:(const ObjectType [])objects count:(NSUInteger)count;
- (nullable ObjectType)firstObject;
@property(readonly, nullable) ObjectType lastObject;
- (NSUInteger)countByEnumeratingWithState:(id)state objects:(ObjectType *)buffer count:(NSUInteger)count;
- (instancetype)initWithObjects:(const ObjectType [])objects count:(NSUInteger)count;
- (ObjectType)objectAtIndexedSubscript:(NSUInteger)index;
- (BOOL)containsObject:(ObjectType)object;
- (NSArray<ObjectType> *)arrayByAddingObject:(ObjectType)object;
- (NSArray<ObjectType> *)sortedArrayUsingComparator:(NSComparisonResult (^)(ObjectType, ObjectType))comparator;
@end

@interface NSMutableArray<ObjectType> : NSArray
+ (instancetype)array;
- (void)addObject:(ObjectType)object;
@end

@interface NSDictionary<KeyType, ObjectType> : NSObject
@property(readonly) NSUInteger count;
+ (instancetype)dictionaryWithObjects:(const ObjectType [])objects forKeys:(const KeyType [])keys count:(NSUInteger)count;
@property(readonly) NSArray<KeyType> *allKeys;
@property(readonly) NSArray<ObjectType> *allValues;
- (nullable ObjectType)objectForKeyedSubscript:(KeyType)key;
- (nullable ObjectType)objectForKey:(KeyType)key;
- (id)mutableCopy;
@end

@interface NSMutableDictionary<KeyType, ObjectType> : NSDictionary
+ (instancetype)dictionary;
- (void)setObject:(ObjectType)object forKeyedSubscript:(KeyType)key;
- (void)removeObjectForKey:(KeyType)key;
@end

@interface NSNull : NSObject
+ (instancetype)null;
@end

@interface NSSet<ObjectType> : NSObject
@property(readonly) NSUInteger count;
- (BOOL)containsObject:(ObjectType)object;
@end

@interface NSMutableSet<ObjectType> : NSSet
+ (instancetype)set;
- (void)addObject:(ObjectType)object;
- (void)removeObject:(ObjectType)object;
- (void)intersectSet:(NSSet<ObjectType> *)other;
@property(readonly, copy) NSArray<ObjectType> *allObjects;
@end

@interface NSString : NSObject
@property(readonly) NSUInteger length;
@property(readonly) NSString *lastPathComponent;
@property(readonly) NSString *stringByDeletingLastPathComponent;
@property(readonly) NSString *stringByDeletingPathExtension;
@property(readonly) NSString *lowercaseString;
- (BOOL)isEqualToString:(NSString *)string;
- (NSComparisonResult)compare:(NSString *)string;
- (BOOL)hasPrefix:(NSString *)prefix;
- (BOOL)hasSuffix:(NSString *)suffix;
- (NSString *)stringByAppendingString:(NSString *)string;
- (NSString *)stringByAppendingPathComponent:(NSString *)component;
- (int)intValue;
- (NSString *)stringByAppendingFormat:(NSString *)format, ...;
- (NSString *)stringByDeletingPathExtension;
- (instancetype)initWithData:(NSData *)data encoding:(NSStringEncoding)encoding;
+ (nullable NSString *)stringWithContentsOfURL:(NSURL *)url encoding:(NSStringEncoding)encoding error:(NSError **)error;
- (instancetype)initWithBytes:(const void *)bytes length:(NSUInteger)length encoding:(NSStringEncoding)encoding;
- (NSArray<NSString *> *)componentsSeparatedByString:(NSString *)separator;
- (NSString *)stringByReplacingOccurrencesOfString:(NSString *)target withString:(NSString *)replacement;
- (NSString *)stringByTrimmingCharactersInSet:(id)set;
- (NSString *)substringFromIndex:(NSUInteger)index;
- (NSData *)dataUsingEncoding:(NSStringEncoding)encoding;
- (void)enumerateSubstringsInRange:(NSRange)range options:(NSUInteger)options usingBlock:(void (^)(NSString * _Nullable substring, NSRange substringRange, NSRange enclosingRange, BOOL * _Nonnull stop))block;
- (BOOL)writeToFile:(NSString *)path atomically:(BOOL)flag encoding:(NSUInteger)encoding error:(NSError **)error;
- (BOOL)writeToURL:(NSURL *)url atomically:(BOOL)flag encoding:(NSUInteger)encoding error:(NSError **)error;
+ (instancetype)stringWithString:(NSString *)string;
+ (instancetype)stringWithCapacity:(NSUInteger)capacity;
+ (instancetype)stringWithFormat:(NSString *)format, ...;
+ (instancetype)stringWithUTF8String:(const char *)str;
@property(readonly) const char *UTF8String;
@property(readonly) const char *fileSystemRepresentation;
@end

@interface NSMutableString : NSString
- (void)appendString:(NSString *)string;
- (void)appendFormat:(NSString *)format, ...;
+ (instancetype)string;
@end

@interface NSURL : NSObject
@property(readonly) NSString *absoluteString;
@property(readonly) NSString *path;
@property(readonly) NSString *lastPathComponent;
@property(readonly) NSString *host;
@property(readonly) NSString *query;
@property(readonly, nullable) NSArray<NSURLQueryItem *> *queryItems;
- (nullable instancetype)initWithString:(NSString *)string;
- (NSURL *)URLByAppendingPathComponent:(NSString *)component;
- (NSURL *)URLByAppendingPathComponent:(NSString *)component isDirectory:(BOOL)directory;
- (NSURL *)URLByAppendingPathExtension:(NSString *)extension;
- (NSURL *)URLByDeletingLastPathComponent;
- (BOOL)checkResourceIsReachableAndReturnError:(NSError **)error;
- (BOOL)startAccessingSecurityScopedResource;
- (void)stopAccessingSecurityScopedResource;
- (BOOL)getResourceValue:(id _Nullable * _Nullable)value forKey:(NSString *)key error:(NSError **)error;
+ (nullable instancetype)URLWithString:(NSString *)string;
+ (instancetype)fileURLWithPath:(NSString *)path;
+ (instancetype)fileURLWithPath:(NSString *)path isDirectory:(BOOL)directory;
@end

@interface NSURLComponents : NSObject
@property(copy) NSURL *URL;
@property(copy) NSArray<NSURLQueryItem *> *queryItems;
@property(copy) NSString *query;
+ (instancetype)componentsWithURL:(NSURL *)url resolvingAgainstBaseURL:(BOOL)resolve;
@end

@interface NSURLQueryItem : NSObject
@property(copy) NSString *name;
@property(copy) NSString *value;
+ (instancetype)queryItemWithName:(NSString *)name value:(nullable NSString *)value;
@end

@interface NSData : NSObject
@property(readonly) NSUInteger length;
@property(readonly) const void *bytes;
- (BOOL)writeToURL:(NSURL *)url atomically:(BOOL)flag;
- (BOOL)writeToFile:(NSString *)path atomically:(BOOL)flag;
- (NSString *)base64EncodedStringWithOptions:(NSUInteger)options;
- (BOOL)isEqualToData:(NSData *)data;
+ (instancetype)dataWithContentsOfURL:(NSURL *)url;
+ (instancetype)dataWithContentsOfFile:(NSString *)path;
+ (instancetype)dataWithBytes:(const void *)bytes length:(NSUInteger)length;
@end

@interface NSMutableData : NSData
@property(readonly) void *mutableBytes;
+ (instancetype)data;
+ (instancetype)dataWithLength:(NSUInteger)length;
- (void)appendData:(NSData *)data;
@end

@interface NSJSONSerialization : NSObject
+ (nullable id)JSONObjectWithData:(NSData *)data options:(NSUInteger)options error:(NSError **)error;
+ (nullable NSData *)dataWithJSONObject:(id)object options:(NSUInteger)options error:(NSError **)error;
@end

@interface NSFileManager : NSObject
+ (instancetype)defaultManager;
- (BOOL)createDirectoryAtPath:(NSString *)path withIntermediateDirectories:(BOOL)flag attributes:(id)attributes error:(NSError **)error;
- (BOOL)createDirectoryAtURL:(NSURL *)url withIntermediateDirectories:(BOOL)flag attributes:(id)attributes error:(NSError **)error;
- (BOOL)createFileAtPath:(NSString *)path contents:(nullable NSData *)data attributes:(id)attributes;
- (BOOL)fileExistsAtPath:(NSString *)path;
- (BOOL)moveItemAtURL:(NSURL *)srcURL toURL:(NSURL *)dstURL error:(NSError **)error;
- (BOOL)copyItemAtURL:(NSURL *)srcURL toURL:(NSURL *)dstURL error:(NSError **)error;
- (BOOL)copyItemAtPath:(NSString *)srcPath toPath:(NSString *)dstPath error:(NSError **)error;
- (BOOL)removeItemAtURL:(NSURL *)url error:(NSError **)error;
- (BOOL)removeItemAtPath:(NSString *)path error:(NSError **)error;
- (BOOL)moveItemAtPath:(NSString *)srcPath toPath:(NSString *)dstPath error:(NSError **)error;
- (nullable NSArray<NSURL *> *)contentsOfDirectoryAtURL:(NSURL *)url includingPropertiesForKeys:(nullable NSArray<NSString *> *)keys options:(NSUInteger)options error:(NSError **)error;
- (nullable NSArray<NSString *> *)contentsOfDirectoryAtPath:(NSString *)path error:(NSError **)error;
- (nullable NSURL *)containerURLForSecurityApplicationGroupIdentifier:(NSString *)identifier;
@end

@interface NSDate : NSObject
+ (instancetype)date;
@property(readonly) NSTimeInterval timeIntervalSince1970;
@end

@interface NSDateFormatter : NSObject
@property(copy) NSString *dateFormat;
@property(copy) NSTimeZone *timeZone;
@property(strong) NSLocale *locale;
- (NSString *)stringFromDate:(NSDate *)date;
@end

@interface NSLocale : NSObject
+ (nullable instancetype)localeWithLocaleIdentifier:(NSString *)identifier;
@end

@interface NSTimeZone : NSObject
+ (nullable instancetype)timeZoneWithAbbreviation:(NSString *)abbreviation;
@end

@interface NSError : NSObject
@property(readonly) NSInteger code;
@property(readonly) NSString *localizedDescription;
+ (instancetype)errorWithDomain:(NSString *)domain code:(NSInteger)code userInfo:(nullable NSDictionary *)dict;
@end

@interface NSNotificationCenter : NSObject
+ (instancetype)defaultCenter;
- (void)addObserver:(id)observer selector:(SEL)selector name:(nullable NSNotificationName)name object:(nullable id)object;
- (void)removeObserver:(id)observer;
- (void)postNotificationName:(NSNotificationName)name object:(nullable id)object;
@end

@interface NSUUID : NSObject
+ (instancetype)UUID;
@property(readonly) NSString *UUIDString;
@end

@interface NSCharacterSet : NSObject
+ (instancetype)decimalDigitCharacterSet;
+ (instancetype)whitespaceAndNewlineCharacterSet;
@end

@interface NSByteCountFormatter : NSObject
+ (NSString *)stringFromByteCount:(long long)byteCount countStyle:(NSUInteger)style;
@end

#define NSByteCountFormatterCountStyleFile 0

@interface NSBundle : NSObject
+ (instancetype)mainBundle;
@property(readonly, copy) NSString *bundlePath;
@property(readonly, copy) NSString *bundleIdentifier;
@end


typedef void *dispatch_queue_t;
void dispatch_async(dispatch_queue_t queue, void (^block)(void));
dispatch_queue_t dispatch_get_main_queue(void);
dispatch_queue_t dispatch_get_global_queue(NSUInteger qos, unsigned long flags);
void dispatch_once(dispatch_once_t *predicate, void (^block)(void));
typedef long dispatch_time_t;
void dispatch_after(dispatch_time_t when, dispatch_queue_t queue, void (^block)(void));
dispatch_time_t dispatch_time(dispatch_time_t when, long long delta);
#define DISPATCH_TIME_NOW 0
#define NSEC_PER_SEC 1000000000LL

NSRange NSMakeRange(NSUInteger location, NSUInteger length);

@interface NSURLRequest : NSObject
@end

@interface NSURLResponse : NSObject
@end

void NSLog(NSString *format, ...);

@interface NSMutableURLRequest : NSURLRequest
@property(copy) NSString *HTTPMethod;
@property(retain) NSData *HTTPBody;
+ (instancetype)requestWithURL:(NSURL *)URL;
- (void)setValue:(nullable NSString *)value forHTTPHeaderField:(NSString *)field;
@end

@interface NSHTTPURLResponse : NSURLResponse
@property(readonly) NSInteger statusCode;
@end

@interface NSNumber : NSObject
@property(readonly) unsigned long long unsignedLongLongValue;
@property(readonly) long long longLongValue;
@property(readonly) int intValue;
@property(readonly) unsigned short unsignedShortValue;
+ (instancetype)numberWithUnsignedInteger:(NSUInteger)value;
+ (instancetype)numberWithUnsignedLongLong:(unsigned long long)value;
+ (instancetype)numberWithInt:(int)value;
@end

@interface NSFileHandle : NSObject
+ (nullable instancetype)fileHandleForReadingFromURL:(NSURL *)url error:(NSError **)error;
+ (nullable instancetype)fileHandleForWritingAtPath:(NSString *)path;
+ (nullable instancetype)fileHandleForReadingAtPath:(NSString *)path;
- (void)closeFile;
- (void)seekToFileOffset:(unsigned long long)offset;
- (NSData *)readDataOfLength:(NSUInteger)length;
- (void)writeData:(NSData *)data;
- (void)synchronizeFile;
@end

@interface NSURLSessionDataTask : NSObject
- (void)resume;
@end

@interface NSURLSession : NSObject
+ (instancetype)sharedSession;
- (NSURLSessionDataTask *)dataTaskWithRequest:(NSURLRequest *)request completionHandler:(void (^)(NSData *, NSURLResponse *, NSError *))completionHandler;
@end

@interface NSSearchPath : NSObject
@end
NSArray<NSString *> *NSSearchPathForDirectoriesInDomains(NSUInteger directory, NSUInteger domainMask, BOOL expandTilde);

#endif
