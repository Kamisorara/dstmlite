/*
 * zip_writer.h - test helper that builds small ZIP archives.
 *
 * Covers the shapes dstm_zip must handle: stored and deflated entries,
 * ZIP64 end records, corrupted CRCs and hostile entry names.
 */

#ifndef DSTM_TEST_ZIP_WRITER_H
#define DSTM_TEST_ZIP_WRITER_H

#include <assert.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <zlib.h>

typedef struct {
    const char *name;
    const unsigned char *data;
    size_t len;
    bool deflate;
    bool corrupt_crc;
} TestEntry;

static inline void test_w16(FILE *fp, uint16_t value) {
    fputc(value & 0xFF, fp);
    fputc((value >> 8) & 0xFF, fp);
}

static inline void test_w32(FILE *fp, uint32_t value) {
    fputc(value & 0xFF, fp);
    fputc((value >> 8) & 0xFF, fp);
    fputc((value >> 16) & 0xFF, fp);
    fputc((value >> 24) & 0xFF, fp);
}

static inline void test_w64(FILE *fp, uint64_t value) {
    test_w32(fp, (uint32_t)value);
    test_w32(fp, (uint32_t)(value >> 32));
}

static inline unsigned char *test_deflate(const unsigned char *src, size_t len,
                                          size_t *out_len) {
    unsigned char *copy = malloc(len > 0 ? len : 1);
    unsigned char *out;
    z_stream stream;

    assert(copy != NULL);
    memcpy(copy, src, len);
    memset(&stream, 0, sizeof(stream));
    assert(deflateInit2(&stream, 9, Z_DEFLATED, -15, 8,
                        Z_DEFAULT_STRATEGY) == Z_OK);
    *out_len = compressBound((unsigned long)len);
    out = malloc(*out_len);
    assert(out != NULL);
    stream.next_in = copy;
    stream.avail_in = (unsigned)len;
    stream.next_out = out;
    stream.avail_out = (unsigned)*out_len;
    assert(deflate(&stream, Z_FINISH) == Z_STREAM_END);
    *out_len = stream.total_out;
    deflateEnd(&stream);
    free(copy);
    return out;
}

static inline void test_build_zip(const char *path, const TestEntry *entries,
                                  size_t count, bool zip64) {
    FILE *fp = fopen(path, "wb");
    uint64_t *offsets = calloc(count, sizeof(uint64_t));
    uint32_t *crcs = calloc(count, sizeof(uint32_t));
    unsigned char **payloads = calloc(count, sizeof(unsigned char *));
    size_t *payload_lens = calloc(count, sizeof(size_t));
    uint64_t cd_start;
    uint64_t cd_size;

    assert(fp != NULL);
    for (size_t i = 0; i < count; i++) {
        uint32_t crc = (uint32_t)crc32(0, entries[i].data,
                                       (unsigned)entries[i].len);
        size_t name_len = strlen(entries[i].name);

        if (entries[i].corrupt_crc) {
            crc ^= 0xFFFFFFFFu;
        }
        crcs[i] = crc;
        offsets[i] = (uint64_t)ftello(fp);
        if (entries[i].deflate) {
            payloads[i] = test_deflate(entries[i].data, entries[i].len,
                                       &payload_lens[i]);
        } else {
            payloads[i] = malloc(entries[i].len > 0 ? entries[i].len : 1);
            assert(payloads[i] != NULL);
            memcpy(payloads[i], entries[i].data, entries[i].len);
            payload_lens[i] = entries[i].len;
        }
        test_w32(fp, 0x04034b50u);
        test_w16(fp, 20);
        test_w16(fp, 0);
        test_w16(fp, entries[i].deflate ? 8 : 0);
        test_w16(fp, 0);
        test_w16(fp, 0);
        test_w32(fp, crcs[i]);
        test_w32(fp, (uint32_t)payload_lens[i]);
        test_w32(fp, (uint32_t)entries[i].len);
        test_w16(fp, (uint16_t)name_len);
        test_w16(fp, 0);
        fwrite(entries[i].name, 1, name_len, fp);
        fwrite(payloads[i], 1, payload_lens[i], fp);
    }
    cd_start = (uint64_t)ftello(fp);
    for (size_t i = 0; i < count; i++) {
        size_t name_len = strlen(entries[i].name);

        test_w32(fp, 0x02014b50u);
        test_w16(fp, 20);
        test_w16(fp, 20);
        test_w16(fp, 0);
        test_w16(fp, entries[i].deflate ? 8 : 0);
        test_w16(fp, 0);
        test_w16(fp, 0);
        test_w32(fp, crcs[i]);
        test_w32(fp, (uint32_t)payload_lens[i]);
        test_w32(fp, (uint32_t)entries[i].len);
        test_w16(fp, (uint16_t)name_len);
        test_w16(fp, 0);
        test_w16(fp, 0);
        test_w16(fp, 0);
        test_w16(fp, 0);
        test_w32(fp, 0);
        test_w32(fp, (uint32_t)offsets[i]);
        fwrite(entries[i].name, 1, name_len, fp);
    }
    cd_size = (uint64_t)ftello(fp) - cd_start;
    if (zip64) {
        uint64_t z64_offset = (uint64_t)ftello(fp);

        test_w32(fp, 0x06064b50u);
        test_w64(fp, 44);
        test_w16(fp, 45);
        test_w16(fp, 45);
        test_w32(fp, 0);
        test_w32(fp, 0);
        test_w64(fp, count);
        test_w64(fp, count);
        test_w64(fp, cd_size);
        test_w64(fp, cd_start);
        test_w32(fp, 0x07064b50u);
        test_w32(fp, 0);
        test_w64(fp, z64_offset);
        test_w32(fp, 1);
        test_w32(fp, 0x06054b50u);
        test_w16(fp, 0);
        test_w16(fp, 0);
        test_w16(fp, 0xFFFF);
        test_w16(fp, 0xFFFF);
        test_w32(fp, 0xFFFFFFFFu);
        test_w32(fp, 0xFFFFFFFFu);
        test_w16(fp, 0);
    } else {
        test_w32(fp, 0x06054b50u);
        test_w16(fp, 0);
        test_w16(fp, 0);
        test_w16(fp, (uint16_t)count);
        test_w16(fp, (uint16_t)count);
        test_w32(fp, (uint32_t)cd_size);
        test_w32(fp, (uint32_t)cd_start);
        test_w16(fp, 0);
    }
    fclose(fp);
    for (size_t i = 0; i < count; i++) {
        free(payloads[i]);
    }
    free(offsets);
    free(crcs);
    free(payloads);
    free(payload_lens);
}

#endif
