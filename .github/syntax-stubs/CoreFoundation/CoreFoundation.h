#pragma clang system_header
#ifndef DSTMLITE_SYNTAX_COREFOUNDATION_H
#define DSTMLITE_SYNTAX_COREFOUNDATION_H

typedef const struct __CFString *CFStringRef;
typedef long CFIndex;
typedef unsigned long CFStringEncoding;
typedef int Boolean;
#define kCFStringEncodingUTF8 ((CFStringEncoding)0x08000100)
#define CFSTR(x) ((CFStringRef)x)
Boolean CFStringGetCString(CFStringRef string, char *buffer, CFIndex bufferSize, CFStringEncoding encoding);

#endif
