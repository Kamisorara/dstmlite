#pragma clang system_header
#ifndef DSTMLITE_SYNTAX_UTI_H
#define DSTMLITE_SYNTAX_UTI_H

@interface UTType : NSObject
+ (nullable instancetype)typeWithIdentifier:(NSString *)identifier;
+ (nullable instancetype)typeWithFilenameExtension:(NSString *)extension;
+ (nullable instancetype)typeWithMIMEType:(NSString *)mime;
+ (instancetype)data;
@property(readonly) NSString *identifier;
@end

extern NSString * const UTTypeZipArchiveIdentifier;

#endif
