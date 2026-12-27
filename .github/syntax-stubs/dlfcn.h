#pragma clang system_header
#ifndef DSTMLITE_SYNTAX_DLFCN_H
#define DSTMLITE_SYNTAX_DLFCN_H
#define RTLD_NEXT ((void *)-1)
void *dlsym(void *handle, const char *symbol);
#endif
