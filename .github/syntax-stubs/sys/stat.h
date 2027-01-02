#pragma clang system_header
#ifndef DSTMLITE_SYNTAX_SYS_STAT_H
#define DSTMLITE_SYNTAX_SYS_STAT_H
struct stat {
  unsigned long st_mode;
  unsigned long st_nlink;
  unsigned long st_size;
  unsigned long st_blocks;
  unsigned long st_blksize;
};
int stat(const char *path, struct stat *st);
int lstat(const char *path, struct stat *st);
int mkdir(const char *path, unsigned mode);
#define S_IFDIR 0040000
#define S_IFREG 0100000
#define S_IRUSR 0400
#define S_IWUSR 0200
#define S_IXUSR 0100
#define S_IRGRP 0040
#define S_IWGRP 0020
#define S_IXGRP 0010
#define S_IROTH 0004
#define S_IWOTH 0002
#define S_IXOTH 0001
#endif
