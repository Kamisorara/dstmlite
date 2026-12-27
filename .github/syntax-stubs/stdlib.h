#pragma clang system_header
#ifndef DSTMLITE_SYNTAX_STDLIB_H
#define DSTMLITE_SYNTAX_STDLIB_H
#include <stddef.h>
void *malloc(size_t size);
void *calloc(size_t count, size_t size);
void *realloc(void *pointer, size_t size);
void free(void *pointer);
void exit(int status);
int atoi(const char *text);
char *mkdtemp(char *template);
void arc4random_buf(void *buffer, size_t length);
#endif
