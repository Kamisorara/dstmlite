#pragma clang system_header
#ifndef DSTMLITE_SYNTAX_OBJC_RUNTIME_H
#define DSTMLITE_SYNTAX_OBJC_RUNTIME_H

#include <objc/message.h>
typedef struct objc_class *Class;
Class objc_getClass(const char *name);
SEL sel_registerName(const char *name);

#endif
