#pragma clang system_header
#ifndef DSTMLITE_SYNTAX_DIRENT_H
#define DSTMLITE_SYNTAX_DIRENT_H
typedef struct DIR DIR;
struct dirent { char d_name[1024]; };
DIR *opendir(const char *name);
int closedir(DIR *dir);
struct dirent *readdir(DIR *dir);
#endif
