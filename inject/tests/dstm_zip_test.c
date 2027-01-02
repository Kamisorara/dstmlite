/*
 * dstm_zip_test.c - host tests for the dstpack ZIP reader.
 */

#include "../libdstmlauncher/dstm_zip.h"

#include <assert.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <sys/types.h>
#include <unistd.h>

#include "zip_writer.h"

static char *make_tmp_dir(void) {
    char tmpl[] = "/tmp/dstmlite-zip-XXXXXX";
    char *dir = mkdtemp(tmpl);

    assert(dir != NULL);
    return strdup(dir);
}

static void read_file(const char *path, unsigned char *buffer, size_t size) {
    FILE *fp = fopen(path, "rb");
    size_t got;

    assert(fp != NULL);
    got = fread(buffer, 1, size + 1, fp);
    fclose(fp);
    assert(got == size);
}

int main(void) {
    char *root = make_tmp_dir();
    char zip_path[512];
    char out_root[512];
    char path[512];
    char err[512] = {0};
    const unsigned char a[] = "hello world";
    const unsigned char b[] = "deflate me please";
    TestEntry entries[] = {
        {"manifest.json", (const unsigned char *)"{\"files\":[]}", 13, false,
         false},
        {"anim/a.bin", a, sizeof(a) - 1, false, false},
        {"images/b.bin", b, sizeof(b) - 1, true, false},
    };
    dstm_zip *zip;

    snprintf(out_root, sizeof(out_root), "%s/extract", root);
    assert(mkdir(out_root, 0755) == 0);

    snprintf(zip_path, sizeof(zip_path), "%s/pack.zip", root);
    test_build_zip(zip_path, entries, 3, false);

    zip = dstm_zip_open(zip_path, err, sizeof(err));
    assert(zip != NULL);
    assert(dstm_zip_count(zip) == 3);
    assert(dstm_zip_find(zip, "anim/a.bin") == 1);
    assert(dstm_zip_find(zip, "missing.bin") == -1);

    const dstm_zip_entry *entry = dstm_zip_entry_at(zip, 1);
    assert(entry != NULL);
    assert(entry->uncompressed_size == sizeof(a) - 1);
    assert(entry->method == 0);
    assert(entry->data_offset == 0);
    assert(dstm_zip_prime_entry(zip, entry) == 0);
    assert(entry->data_offset > 0);
    entry = dstm_zip_entry_at(zip, 2);
    assert(entry->method == 8);
    assert(dstm_zip_prime_entry(zip, entry) == 0);
    assert(entry->data_offset > 0);

    uint8_t *data = NULL;
    uint64_t len = 0;
    assert(dstm_zip_read_entry(zip, 2, &data, &len, err, sizeof(err)) == 0);
    assert(len == sizeof(b) - 1);
    assert(memcmp(data, b, len) == 0);
    free(data);
    assert(dstm_zip_read_entry(zip, 0, &data, &len, err, sizeof(err)) == 0);
    assert(len == 13);
    free(data);

    for (size_t i = 0; i < 3; i++) {
        assert(dstm_zip_extract_entry(zip, i, out_root, NULL, NULL, err,
                                      sizeof(err)) == 0);
    }
    dstm_zip_close(zip);

    snprintf(path, sizeof(path), "%s/anim/a.bin", out_root);
    read_file(path, (unsigned char *)err, sizeof(a) - 1);
    assert(memcmp(err, a, sizeof(a) - 1) == 0);
    snprintf(path, sizeof(path), "%s/images/b.bin", out_root);
    read_file(path, (unsigned char *)err, sizeof(b) - 1);
    assert(memcmp(err, b, sizeof(b) - 1) == 0);

    snprintf(zip_path, sizeof(zip_path), "%s/pack64.zip", root);
    test_build_zip(zip_path, entries, 3, true);
    zip = dstm_zip_open(zip_path, err, sizeof(err));
    assert(zip != NULL);
    assert(dstm_zip_count(zip) == 3);
    dstm_zip_close(zip);

    snprintf(zip_path, sizeof(zip_path), "%s/traversal.zip", root);
    TestEntry evil[] = {
        {"../evil.txt", a, sizeof(a) - 1, false, false},
    };
    test_build_zip(zip_path, evil, 1, false);
    zip = dstm_zip_open(zip_path, err, sizeof(err));
    assert(zip != NULL);
    assert(dstm_zip_extract_entry(zip, 0, out_root, NULL, NULL, err,
                                  sizeof(err)) != 0);
    snprintf(path, sizeof(path), "%s/evil.txt", root);
    {
        FILE *fp = fopen(path, "rb");
        assert(fp == NULL);
    }
    dstm_zip_close(zip);

    snprintf(zip_path, sizeof(zip_path), "%s/badcrc.zip", root);
    TestEntry badcrc[] = {
        {"bad.bin", a, sizeof(a) - 1, false, true},
    };
    test_build_zip(zip_path, badcrc, 1, false);
    zip = dstm_zip_open(zip_path, err, sizeof(err));
    assert(zip != NULL);
    assert(dstm_zip_extract_entry(zip, 0, out_root, NULL, NULL, err,
                                  sizeof(err)) != 0);
    dstm_zip_close(zip);

    free(root);
    printf("zip tests passed\n");
    return 0;
}
