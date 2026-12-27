#pragma clang system_header
#ifndef DSTMLITE_SYNTAX_STDIO_H
#define DSTMLITE_SYNTAX_STDIO_H
#include <stddef.h>
typedef struct __sFILE FILE;
#define EOF (-1)
#define SEEK_SET 0
#define SEEK_CUR 1
#define SEEK_END 2
FILE *fopen(const char *path, const char *mode);
int fclose(FILE *stream);
int fputs(const char *text, FILE *stream);
char *fgets(char *buffer, int count, FILE *stream);
int fgetc(FILE *stream);
size_t fread(void *buffer, size_t size, size_t count, FILE *stream);
size_t fwrite(const void *buffer, size_t size, size_t count, FILE *stream);
int fseek(FILE *stream, long offset, int whence);
long ftell(FILE *stream);
int printf(const char *format, ...);
int snprintf(char *buffer, size_t size, const char *format, ...);
#endif
