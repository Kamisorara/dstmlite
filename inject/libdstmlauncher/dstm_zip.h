/*
 * dstm_zip.h - minimal ZIP reader for .dstpack import.
 *
 * Supports stored and raw-deflate entries, ZIP64 central directories and
 * CRC-32 verification. Extraction is streaming, so multi-gigabyte resource
 * packs never need to fit in memory.
 */

#ifndef DSTM_ZIP_H
#define DSTM_ZIP_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#define DSTM_ZIP_MAX_PATH 1024
#define DSTM_ZIP_MAX_INLINE_BYTES (64ULL * 1024ULL * 1024ULL)
#define DSTM_ZIP_CHUNK 65536

typedef struct dstm_zip_entry {
    char *name; /* malloc'd, '/'-separated */
    uint64_t compressed_size;
    uint64_t uncompressed_size;
    uint32_t crc32;
    uint16_t method; /* 0 = stored, 8 = deflate */
    uint32_t external_attrs;
    bool is_dir;
    uint64_t local_offset;
    uint64_t data_offset;
} dstm_zip_entry;

typedef struct dstm_zip dstm_zip;

/* Called with each decompressed chunk during reads and extraction. */
typedef void (*dstm_zip_chunk_cb)(void *ctx, const void *bytes, size_t len);

dstm_zip *dstm_zip_open(const char *path, char *err, size_t err_size);
void dstm_zip_close(dstm_zip *zip);

size_t dstm_zip_count(const dstm_zip *zip);
const dstm_zip_entry *dstm_zip_entry_at(const dstm_zip *zip, size_t index);

/* Returns the index of the first entry with this exact name, or -1. */
long dstm_zip_find(const dstm_zip *zip, const char *name);

/*
 * Resolve one entry's compressed-payload offset on first use. Opening a large
 * archive must not seek through every local header up front.
 */
int dstm_zip_prime_entry(dstm_zip *zip, const dstm_zip_entry *entry);

/*
 * Read one entry into a malloc'd buffer. The caller frees the buffer with
 * free(). Inline reads are capped at DSTM_ZIP_MAX_INLINE_BYTES.
 */
int dstm_zip_read_entry(dstm_zip *zip, size_t index, uint8_t **out_data,
                        uint64_t *out_size, char *err, size_t err_size);

/*
 * Extract one entry below dest_root. Parent directories are created as
 * needed. Entry names that escape dest_root are rejected; progress, when
 * non-NULL, receives every decompressed chunk.
 */
int dstm_zip_extract_entry(dstm_zip *zip, size_t index, const char *dest_root,
                           dstm_zip_chunk_cb progress, void *progress_ctx,
                           char *err, size_t err_size);

#endif
