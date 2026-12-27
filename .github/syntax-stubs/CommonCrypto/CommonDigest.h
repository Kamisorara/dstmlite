#pragma clang system_header
#ifndef DSTMLITE_SYNTAX_CC_DIGEST_H
#define DSTMLITE_SYNTAX_CC_DIGEST_H

#include <stddef.h>

#define CC_SHA256_DIGEST_LENGTH 32

typedef struct CC_SHA256state_s {
    unsigned int h[8];
    unsigned int Nl, Nh;
    unsigned int data[16];
    unsigned int num, md_len;
} CC_SHA256_CTX;

int CC_SHA256_Init(CC_SHA256_CTX *ctx);
int CC_SHA256_Update(CC_SHA256_CTX *ctx, const void *data, size_t len);
int CC_SHA256_Final(unsigned char *md, CC_SHA256_CTX *ctx);

#endif
