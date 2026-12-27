#pragma clang system_header
#ifndef DSTMLITE_SYNTAX_ZLIB_H
#define DSTMLITE_SYNTAX_ZLIB_H
#include <stddef.h>
#include <string.h>
typedef unsigned char Bytef;
typedef unsigned int uInt;
typedef struct z_stream_s {
  unsigned char *next_in;
  unsigned avail_in;
  unsigned long total_in;
  unsigned char *next_out;
  unsigned avail_out;
  unsigned long total_out;
  const char *msg;
  void *state;
} z_stream;
typedef unsigned long uLong;
typedef int ZLibStatus;
#define Z_OK 0
#define Z_STREAM_END 1
#define Z_NEED_DICT 2
#define Z_STREAM_ERROR (-2)
#define Z_DATA_ERROR (-3)
#define Z_MEM_ERROR (-4)
#define Z_BUF_ERROR (-5)
#define Z_VERSION_ERROR (-6)
#define Z_NO_FLUSH 0
#define Z_FINISH 4
#define MAX_WBITS 15
#define Z_DEFLATED 8
#define Z_DEFAULT_STRATEGY 0
int inflateInit2(z_stream *stream, int windowBits);
int inflate(z_stream *stream, int flush);
int inflateEnd(z_stream *stream);
int deflateInit2(z_stream *stream, int level, int method, int windowBits, int memLevel, int strategy);
int deflate(z_stream *stream, int flush);
int deflateEnd(z_stream *stream);
uLong crc32(uLong crc, const unsigned char *buffer, unsigned length);
unsigned long compressBound(unsigned long sourceLen);
#endif
