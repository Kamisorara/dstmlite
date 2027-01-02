#pragma clang system_header
#ifndef DSTMLITE_SYNTAX_COREFOUNDATION_H
#define DSTMLITE_SYNTAX_COREFOUNDATION_H

typedef const struct __CFString *CFStringRef;
typedef const struct __CFBundle *CFBundleRef;
typedef const struct __CFURL *CFURLRef;
typedef const void *CFTypeRef;
typedef const void *CFAllocatorRef;
typedef long CFIndex;
typedef unsigned long CFStringEncoding;
typedef int Boolean;
#define kCFStringEncodingUTF8 ((CFStringEncoding)0x08000100)
#define CFSTR(x) ((CFStringRef)x)
#define kCFURLPOSIXPathStyle ((CFIndex)0)
Boolean CFStringGetCString(CFStringRef string, char *buffer, CFIndex bufferSize, CFStringEncoding encoding);
CFBundleRef CFBundleGetMainBundle(void);
CFURLRef CFBundleCopyBundleURL(CFBundleRef bundle);
CFURLRef CFURLCreateCopyDeletingLastPathComponent(CFAllocatorRef allocator, CFURLRef url);
CFURLRef CFURLCreateCopyAppendingPathComponent(CFAllocatorRef allocator, CFURLRef url, CFStringRef pathComponent, Boolean isDirectory);
CFStringRef CFURLCopyFileSystemPath(CFURLRef url, CFIndex pathStyle);
void CFRelease(CFTypeRef object);

#endif
