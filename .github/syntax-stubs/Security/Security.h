#pragma clang system_header
#ifndef DSTMLITE_SYNTAX_SECURITY_H
#define DSTMLITE_SYNTAX_SECURITY_H

typedef struct OpaqueSecRandomRef *SecRandomRef;
typedef int OSStatus;
#include <stddef.h>
#define kSecRandomDefault ((SecRandomRef)NULL)
OSStatus SecRandomCopyBytes(SecRandomRef rnd, size_t count, void *bytes);

#endif
