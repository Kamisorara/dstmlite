#pragma clang system_header
#ifndef DSTMLITE_SYNTAX_PTHREAD_H
#define DSTMLITE_SYNTAX_PTHREAD_H

#include <stddef.h>

typedef struct {
  void *opaque[8];
} pthread_mutex_t;
typedef struct {
  void *opaque[8];
} pthread_mutexattr_t;

#define PTHREAD_MUTEX_INITIALIZER {0}

int pthread_mutex_init(pthread_mutex_t *mutex, const pthread_mutexattr_t *attr);
int pthread_mutex_lock(pthread_mutex_t *mutex);
int pthread_mutex_unlock(pthread_mutex_t *mutex);
int pthread_mutex_destroy(pthread_mutex_t *mutex);

#endif
