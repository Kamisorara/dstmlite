#pragma clang system_header
#ifndef DSTMLITE_SYNTAX_OBJC_MESSAGE_H
#define DSTMLITE_SYNTAX_OBJC_MESSAGE_H

typedef struct objc_object *id;
typedef struct objc_selector *SEL;
#define nil ((void *)0)

id objc_msgSend(id receiver, SEL operation, ...);

#endif
