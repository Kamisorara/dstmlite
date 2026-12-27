#pragma clang system_header
#ifndef DSTMLITE_SYNTAX_SYS_STAT_H
#define DSTMLITE_SYNTAX_SYS_STAT_H
struct stat { unsigned long st_size; };
int stat(const char *path, struct stat *st);
int lstat(const char *path, struct stat *st);
int mkdir(const char *path, unsigned mode);
#endif
