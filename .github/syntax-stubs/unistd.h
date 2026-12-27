#pragma clang system_header
#ifndef DSTMLITE_SYNTAX_UNISTD_H
#define DSTMLITE_SYNTAX_UNISTD_H
#define F_OK 0
int access(const char *path, int mode);
char *getenv(const char *name);
int setenv(const char *name, const char *value, int overwrite);
char *mkdtemp(char *template);
int close(int fd);
long read(int fd, void *buffer, unsigned long count);
long write(int fd, const void *buffer, unsigned long count);
#endif
