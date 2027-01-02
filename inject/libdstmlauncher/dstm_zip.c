#include "dstm_zip.h"

#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <sys/types.h>
#include <zlib.h>

#define EOCD_SIG 0x06054b50u
#define EOCD64_LOCATOR_SIG 0x07064b50u
#define EOCD64_SIG 0x06064b50u
#define CDH_SIG 0x02014b50u
#define LFH_SIG 0x04034b50u

#define MAX_CD_BYTES (256ULL * 1024ULL * 1024ULL)
#define MAX_ENTRIES 10000000ULL

struct dstm_zip {
    FILE *fp;
    dstm_zip_entry *entries;
    size_t count;
    uint64_t file_size;
};

static void set_error(char *err, size_t err_size, const char *fmt, ...) {
    va_list ap;

    if (err == NULL || err_size == 0) {
        return;
    }
    va_start(ap, fmt);
    vsnprintf(err, err_size, fmt, ap);
    va_end(ap);
}

static uint16_t read_le16(const uint8_t *p) {
    return (uint16_t)(p[0] | ((uint16_t)p[1] << 8));
}

static uint32_t read_le32(const uint8_t *p) {
    return (uint32_t)p[0] | ((uint32_t)p[1] << 8) | ((uint32_t)p[2] << 16) |
           ((uint32_t)p[3] << 24);
}

static uint64_t read_le64(const uint8_t *p) {
    return (uint64_t)read_le32(p) | ((uint64_t)read_le32(p + 4) << 32);
}

static int zip_seek(FILE *fp, int64_t offset) {
    return fseeko(fp, (off_t)offset, SEEK_SET);
}

static int64_t zip_tell(FILE *fp) {
    return (int64_t)ftello(fp);
}

static int read_exact(FILE *fp, void *buffer, size_t size, char *err,
                      size_t err_size);

/*
 * Central-directory offsets point at the local header. A virtual file needs
 * the offset of the compressed payload, which is only known after reading the
 * local name and extra-field lengths.
 */
static int resolve_data_offsets(dstm_zip *zip, char *err, size_t err_size) {
    for (size_t i = 0; i < zip->count; i++) {
        dstm_zip_entry *entry = &zip->entries[i];
        uint8_t header[30];
        uint16_t name_len;
        uint16_t extra_len;

        if (entry->is_dir) {
            entry->data_offset = 0;
            continue;
        }
        if (zip_seek(zip->fp, (int64_t)entry->local_offset) != 0 ||
            read_exact(zip->fp, header, sizeof(header), err, err_size) != 0 ||
            read_le32(header) != LFH_SIG) {
            set_error(err, err_size, "corrupt local header for %s",
                      entry->name);
            return -1;
        }
        name_len = read_le16(header + 26);
        extra_len = read_le16(header + 28);
        entry->data_offset = entry->local_offset + 30 + name_len + extra_len;
        if (entry->data_offset + entry->compressed_size > zip->file_size) {
            set_error(err, err_size, "entry data out of bounds for %s",
                      entry->name);
            return -1;
        }
    }
    return 0;
}

static int read_exact(FILE *fp, void *buffer, size_t size, char *err,
                      size_t err_size) {
    if (size == 0) {
        return 0;
    }
    if (fread(buffer, 1, size, fp) != size) {
        set_error(err, err_size, "unexpected end of file");
        return -1;
    }
    return 0;
}

static int find_eocd(FILE *fp, uint64_t file_size, uint64_t *out_entries,
                     uint64_t *out_cd_size, uint64_t *out_cd_offset,
                     char *err, size_t err_size) {
    uint64_t window = file_size < 22 ? 22 : file_size;
    uint8_t *buf;
    int64_t i;

    if (window > 22 + 65535) {
        window = 22 + 65535;
    }
    buf = malloc((size_t)window);
    if (buf == NULL) {
        set_error(err, err_size, "out of memory");
        return -1;
    }
    if (zip_seek(fp, (int64_t)(file_size - window)) != 0 ||
        read_exact(fp, buf, (size_t)window, err, err_size) != 0) {
        free(buf);
        if (err != NULL && err[0] == '\0') {
            set_error(err, err_size, "seek to end of file failed");
        }
        return -1;
    }

    for (i = (int64_t)window - 22; i >= 0; i--) {
        const uint8_t *record = buf + i;
        uint16_t comment_len;
        uint16_t disk_number;
        uint64_t entries;
        uint64_t cd_size;
        uint64_t cd_offset;

        if (read_le32(record) != EOCD_SIG) {
            continue;
        }
        comment_len = read_le16(record + 20);
        if ((uint64_t)i + 22 + comment_len > window) {
            continue;
        }
        disk_number = read_le16(record + 4);
        if (disk_number != 0 || read_le16(record + 6) != 0) {
            free(buf);
            set_error(err, err_size, "multi-disk archives are not supported");
            return -1;
        }
        entries = read_le16(record + 10);
        cd_size = read_le32(record + 12);
        cd_offset = read_le32(record + 16);

        if (entries == 0xFFFF || cd_size == 0xFFFFFFFF ||
            cd_offset == 0xFFFFFFFF) {
            uint64_t z64_offset;
            uint8_t z64[56];

            if (i < 20) {
                free(buf);
                set_error(err, err_size, "corrupt ZIP64 locator");
                return -1;
            }
            if (read_le32(record - 20) != EOCD64_LOCATOR_SIG) {
                free(buf);
                set_error(err, err_size, "missing ZIP64 end record");
                return -1;
            }
            z64_offset = read_le64(record - 20 + 8);
            if (z64_offset + sizeof(z64) > file_size) {
                free(buf);
                set_error(err, err_size, "ZIP64 end record out of bounds");
                return -1;
            }
            if (zip_seek(fp, (int64_t)z64_offset) != 0 ||
                read_exact(fp, z64, sizeof(z64), err, err_size) != 0 ||
                read_le32(z64) != EOCD64_SIG) {
                free(buf);
                if (err == NULL || err[0] == '\0') {
                    set_error(err, err_size, "unreadable ZIP64 end record");
                }
                return -1;
            }
            entries = read_le64(z64 + 32);
            cd_size = read_le64(z64 + 40);
            cd_offset = read_le64(z64 + 48);
        }

        if (cd_offset + cd_size > file_size) {
            free(buf);
            set_error(err, err_size, "central directory out of bounds");
            return -1;
        }
        *out_entries = entries;
        *out_cd_size = cd_size;
        *out_cd_offset = cd_offset;
        free(buf);
        return 0;
    }

    free(buf);
    set_error(err, err_size, "not a ZIP archive");
    return -1;
}

/*
 * Fill 64-bit sizes from a ZIP64 extended information extra field. Fields
 * appear in the original order and only when the 32-bit field is 0xFFFFFFFF.
 */
static void parse_zip64_extra(const uint8_t *extra, size_t extra_len,
                              uint64_t *usize, uint64_t *csize,
                              uint64_t *offset) {
    size_t pos = 0;

    while (pos + 4 <= extra_len) {
        uint16_t id = read_le16(extra + pos);
        uint16_t size = read_le16(extra + pos + 2);
        size_t field_start = pos + 4;
        size_t field_pos = field_start;
        size_t field_end = field_start + size;

        if (id != 0x0001 || field_start + size > extra_len) {
            pos = field_start + size;
            continue;
        }
        if (*usize == 0xFFFFFFFF && field_pos + 8 <= field_end) {
            *usize = read_le64(extra + field_pos);
            field_pos += 8;
        }
        if (*csize == 0xFFFFFFFF && field_pos + 8 <= field_end) {
            *csize = read_le64(extra + field_pos);
            field_pos += 8;
        }
        if (*offset == 0xFFFFFFFF && field_pos + 8 <= field_end) {
            *offset = read_le64(extra + field_pos);
        }
        pos = field_start + size;
    }
}

static void mkdirs(const char *path) {
    char buf[DSTM_ZIP_MAX_PATH];
    size_t len = strlen(path);
    char *p;

    if (len >= sizeof(buf)) {
        return;
    }
    memcpy(buf, path, len + 1);
    for (p = buf + 1; *p; p++) {
        if (*p == '/') {
            *p = '\0';
            mkdir(buf, 0755);
            *p = '/';
        }
    }
    mkdir(buf, 0755);
}

/* Reject absolute paths, backslashes, drive letters and ".." components. */
static bool name_is_safe(const char *name, bool *is_dir_out) {
    char buf[DSTM_ZIP_MAX_PATH];
    size_t len = strlen(name);
    char *component;
    char *cursor;

    if (name == NULL || len == 0 || len >= sizeof(buf)) {
        return false;
    }
    for (size_t i = 0; i < len; i++) {
        unsigned char c = (unsigned char)name[i];
        if (c < 0x20 || c == ':' || c == '\\') {
            return false;
        }
    }
    memcpy(buf, name, len + 1);
    *is_dir_out = false;
    if (buf[len - 1] == '/') {
        *is_dir_out = true;
        buf[len - 1] = '\0';
        if (buf[0] == '\0') {
            return false;
        }
    }
    if (buf[0] == '/') {
        return false;
    }
    component = buf;
    cursor = buf;
    for (;;) {
        if (*cursor == '/' || *cursor == '\0') {
            size_t comp_len = (size_t)(cursor - component);
            if (comp_len == 0 ||
                (comp_len == 1 && component[0] == '.') ||
                (comp_len == 2 && component[0] == '.' &&
                 component[1] == '.')) {
                return false;
            }
            if (*cursor == '\0') {
                break;
            }
            component = cursor + 1;
        }
        cursor++;
    }
    return true;
}

dstm_zip *dstm_zip_open(const char *path, char *err, size_t err_size) {
    FILE *fp = fopen(path, "rb");
    uint64_t file_size;
    uint64_t entries_count;
    uint64_t cd_size;
    uint64_t cd_offset;
    uint8_t *cd = NULL;
    dstm_zip *zip = NULL;

    set_error(err, err_size, "");
    if (fp == NULL) {
        set_error(err, err_size, "cannot open %s", path);
        return NULL;
    }
    if (fseeko(fp, 0, SEEK_END) != 0) {
        set_error(err, err_size, "seek failed: %s", path);
        fclose(fp);
        return NULL;
    }
    file_size = (uint64_t)zip_tell(fp);
    if (find_eocd(fp, file_size, &entries_count, &cd_size, &cd_offset, err,
                  err_size) != 0) {
        fclose(fp);
        return NULL;
    }
    if (entries_count > MAX_ENTRIES || cd_size > MAX_CD_BYTES) {
        set_error(err, err_size, "central directory too large");
        fclose(fp);
        return NULL;
    }

    zip = calloc(1, sizeof(*zip));
    if (zip == NULL) {
        set_error(err, err_size, "out of memory");
        fclose(fp);
        return NULL;
    }
    zip->fp = fp;
    zip->file_size = file_size;
    if (entries_count == 0) {
        return zip;
    }

    zip->entries = calloc((size_t)entries_count, sizeof(dstm_zip_entry));
    if (zip->entries == NULL) {
        set_error(err, err_size, "out of memory");
        dstm_zip_close(zip);
        return NULL;
    }
    cd = malloc((size_t)cd_size);
    if (cd == NULL) {
        set_error(err, err_size, "out of memory");
        dstm_zip_close(zip);
        return NULL;
    }
    if (zip_seek(fp, (int64_t)cd_offset) != 0 ||
        read_exact(fp, cd, (size_t)cd_size, err, err_size) != 0) {
        free(cd);
        dstm_zip_close(zip);
        return NULL;
    }

    size_t pos = 0;
    for (size_t i = 0; i < (size_t)entries_count; i++) {
        const uint8_t *record = cd + pos;
        uint16_t flags;
        uint16_t method;
        uint16_t name_len;
        uint16_t extra_len;
        uint16_t comment_len;
        uint16_t disk_start;
        uint64_t usize;
        uint64_t csize;
        uint64_t offset;
        dstm_zip_entry *entry;
        if (pos + 46 > cd_size || read_le32(record) != CDH_SIG) {
            free(cd);
            set_error(err, err_size, "corrupt central directory");
            dstm_zip_close(zip);
            return NULL;
        }
        flags = read_le16(record + 8);
        method = read_le16(record + 10);
        usize = read_le32(record + 24);
        csize = read_le32(record + 20);
        offset = read_le32(record + 42);
        name_len = read_le16(record + 28);
        extra_len = read_le16(record + 30);
        comment_len = read_le16(record + 32);
        disk_start = read_le16(record + 34);

        if ((flags & 0x0001) != 0) {
            free(cd);
            set_error(err, err_size, "encrypted entries are not supported");
            dstm_zip_close(zip);
            return NULL;
        }
        if (method != 0 && method != 8) {
            free(cd);
            set_error(err, err_size,
                      "unsupported compression method %u", method);
            dstm_zip_close(zip);
            return NULL;
        }
        if (disk_start != 0 && disk_start != 0xFFFF) {
            free(cd);
            set_error(err, err_size, "multi-disk archives are not supported");
            dstm_zip_close(zip);
            return NULL;
        }
        if (pos + 46 + (uint64_t)name_len + extra_len + comment_len >
            cd_size) {
            free(cd);
            set_error(err, err_size, "corrupt central directory");
            dstm_zip_close(zip);
            return NULL;
        }

        parse_zip64_extra(record + 46 + name_len, extra_len, &usize, &csize,
                          &offset);
        entry = &zip->entries[i];
        entry->name = malloc((size_t)name_len + 1);
        if (entry->name == NULL) {
            free(cd);
            set_error(err, err_size, "out of memory");
            dstm_zip_close(zip);
            return NULL;
        }
        memcpy(entry->name, record + 46, (size_t)name_len);
        entry->name[name_len] = '\0';
        entry->compressed_size = csize;
        entry->uncompressed_size = usize;
        entry->crc32 = read_le32(record + 16);
        entry->method = method;
        entry->external_attrs = read_le32(record + 38);
        entry->local_offset = offset;
        if (name_len > 0 && entry->name[name_len - 1] == '/') {
            entry->is_dir = true;
        }
        if (!entry->is_dir && ((entry->external_attrs >> 16) & 0xF000u) == 0x4000u) {
            entry->is_dir = true;
        }

        pos += 46 + (size_t)name_len + (size_t)extra_len + (size_t)comment_len;
        zip->count = i + 1;
    }

    free(cd);
    if (resolve_data_offsets(zip, err, err_size) != 0) {
        dstm_zip_close(zip);
        return NULL;
    }
    return zip;
}

void dstm_zip_close(dstm_zip *zip) {
    if (zip == NULL) {
        return;
    }
    for (size_t i = 0; i < zip->count; i++) {
        free(zip->entries[i].name);
    }
    free(zip->entries);
    if (zip->fp != NULL) {
        fclose(zip->fp);
    }
    free(zip);
}

size_t dstm_zip_count(const dstm_zip *zip) {
    return zip != NULL ? zip->count : 0;
}

const dstm_zip_entry *dstm_zip_entry_at(const dstm_zip *zip, size_t index) {
    if (zip == NULL || index >= zip->count) {
        return NULL;
    }
    return &zip->entries[index];
}

long dstm_zip_find(const dstm_zip *zip, const char *name) {
    if (zip == NULL || name == NULL) {
        return -1;
    }
    for (size_t i = 0; i < zip->count; i++) {
        if (strcmp(zip->entries[i].name, name) == 0) {
            return (long)i;
        }
    }
    return -1;
}

static int decode_entry(const dstm_zip *zip, const dstm_zip_entry *entry,
                        dstm_zip_chunk_cb progress, void *progress_ctx,
                        char *err, size_t err_size) {
    uint8_t header[30];
    uint16_t name_len;
    uint16_t extra_len;
    uint64_t data_offset;
    uint8_t in[DSTM_ZIP_CHUNK];
    uint8_t out[DSTM_ZIP_CHUNK];
    uint32_t crc = crc32(0, NULL, 0);
    uint64_t total_out = 0;

    if (zip_seek(zip->fp, (int64_t)entry->local_offset) != 0 ||
        read_exact(zip->fp, header, sizeof(header), err, err_size) != 0 ||
        read_le32(header) != LFH_SIG) {
        set_error(err, err_size, "corrupt local header for %s", entry->name);
        return -1;
    }
    name_len = read_le16(header + 26);
    extra_len = read_le16(header + 28);
    data_offset = entry->local_offset + 30 + name_len + extra_len;
    if (zip_seek(zip->fp, (int64_t)data_offset) != 0) {
        set_error(err, err_size, "seek to entry data failed for %s",
                  entry->name);
        return -1;
    }

    if (entry->method == 0) {
        uint64_t remaining = entry->compressed_size;
        while (remaining > 0) {
            size_t want = remaining > sizeof(in) ? sizeof(in) : (size_t)remaining;
            if (read_exact(zip->fp, in, want, err, err_size) != 0) {
                return -1;
            }
            crc = crc32(crc, in, (uInt)want);
            total_out += want;
            if (progress != NULL) {
                progress(progress_ctx, in, want);
            }
            remaining -= want;
        }
    } else {
        z_stream stream;
        uint64_t input_remaining = entry->compressed_size;
        int status;

        memset(&stream, 0, sizeof(stream));
        if (inflateInit2(&stream, -15) != Z_OK) {
            set_error(err, err_size, "zlib init failed");
            return -1;
        }
        for (;;) {
            size_t produced;

            if (stream.avail_in == 0 && input_remaining > 0) {
                size_t want = input_remaining > sizeof(in)
                                  ? sizeof(in)
                                  : (size_t)input_remaining;
                if (read_exact(zip->fp, in, want, err, err_size) != 0) {
                    inflateEnd(&stream);
                    return -1;
                }
                stream.next_in = in;
                stream.avail_in = (uInt)want;
                input_remaining -= want;
            }
            stream.next_out = out;
            stream.avail_out = sizeof(out);
            status = inflate(&stream, Z_NO_FLUSH);
            produced = sizeof(out) - stream.avail_out;
            if (produced > 0) {
                crc = crc32(crc, out, (uInt)produced);
                total_out += produced;
                if (progress != NULL) {
                    progress(progress_ctx, out, produced);
                }
            }
            if (status == Z_STREAM_END) {
                break;
            }
            if (status != Z_OK && status != Z_BUF_ERROR) {
                inflateEnd(&stream);
                set_error(err, err_size, "corrupt deflate stream in %s",
                          entry->name);
                return -1;
            }
            if (input_remaining == 0 && stream.avail_in == 0 &&
                produced == 0) {
                inflateEnd(&stream);
                set_error(err, err_size, "truncated deflate stream in %s",
                          entry->name);
                return -1;
            }
        }
        if (stream.total_out != entry->uncompressed_size) {
            inflateEnd(&stream);
            set_error(err, err_size, "size mismatch in %s", entry->name);
            return -1;
        }
        inflateEnd(&stream);
    }

    if (crc != entry->crc32) {
        set_error(err, err_size, "CRC mismatch in %s", entry->name);
        return -1;
    }
    if (entry->method == 0 && total_out != entry->uncompressed_size) {
        set_error(err, err_size, "size mismatch in %s", entry->name);
        return -1;
    }
    return 0;
}

typedef struct {
    FILE *fp;
    dstm_zip_chunk_cb progress;
    void *progress_ctx;
} FileSink;

static void file_sink(void *ctx, const void *bytes, size_t len) {
    FileSink *sink = ctx;

    fwrite(bytes, 1, len, sink->fp);
    if (sink->progress != NULL) {
        sink->progress(sink->progress_ctx, bytes, len);
    }
}

typedef struct {
    uint8_t *buffer;
    uint64_t capacity;
    uint64_t pos;
    bool overflow;
} MemSink;

static void mem_sink(void *ctx, const void *bytes, size_t len) {
    MemSink *sink = ctx;

    if (sink->pos + len > sink->capacity) {
        sink->overflow = true;
        return;
    }
    memcpy(sink->buffer + sink->pos, bytes, len);
    sink->pos += len;
}

int dstm_zip_read_entry(dstm_zip *zip, size_t index, uint8_t **out_data,
                        uint64_t *out_size, char *err, size_t err_size) {
    const dstm_zip_entry *entry = dstm_zip_entry_at(zip, index);
    MemSink sink;

    if (entry == NULL) {
        set_error(err, err_size, "entry index out of range");
        return -1;
    }
    if (entry->is_dir) {
        set_error(err, err_size, "%s is a directory", entry->name);
        return -1;
    }
    if (entry->uncompressed_size > DSTM_ZIP_MAX_INLINE_BYTES) {
        set_error(err, err_size, "%s is too large to read inline", entry->name);
        return -1;
    }
    sink.buffer = malloc((size_t)entry->uncompressed_size + 1);
    sink.capacity = entry->uncompressed_size;
    sink.pos = 0;
    sink.overflow = false;
    if (sink.buffer == NULL) {
        set_error(err, err_size, "out of memory");
        return -1;
    }
    if (decode_entry(zip, entry, mem_sink, &sink, err, err_size) != 0 ||
        sink.overflow) {
        free(sink.buffer);
        if (err != NULL && err[0] == '\0' && sink.overflow) {
            set_error(err, err_size, "entry grew past its declared size");
        }
        return -1;
    }
    sink.buffer[sink.pos] = '\0';
    *out_data = sink.buffer;
    *out_size = sink.pos;
    return 0;
}

int dstm_zip_extract_entry(dstm_zip *zip, size_t index, const char *dest_root,
                           dstm_zip_chunk_cb progress, void *progress_ctx,
                           char *err, size_t err_size) {
    const dstm_zip_entry *entry = dstm_zip_entry_at(zip, index);
    bool is_dir = false;
    char dest[DSTM_ZIP_MAX_PATH];
    FILE *out = NULL;

    if (entry == NULL) {
        set_error(err, err_size, "entry index out of range");
        return -1;
    }
    if (!name_is_safe(entry->name, &is_dir)) {
        set_error(err, err_size, "unsafe entry path: %s", entry->name);
        return -1;
    }
    if (((entry->external_attrs >> 16) & 0xF000u) == 0xA000u) {
        set_error(err, err_size, "symlink entries are not supported: %s",
                  entry->name);
        return -1;
    }
    if (snprintf(dest, sizeof(dest), "%s/%s", dest_root, entry->name) >=
        (int)sizeof(dest)) {
        set_error(err, err_size, "destination path too long: %s", entry->name);
        return -1;
    }

    if (is_dir || entry->is_dir) {
        mkdirs(dest);
        return 0;
    }
    {
        char parent[DSTM_ZIP_MAX_PATH];
        char *slash = strrchr(dest, '/');
        size_t parent_len;

        if (slash == NULL) {
            set_error(err, err_size, "invalid destination path");
            return -1;
        }
        parent_len = (size_t)(slash - dest);
        if (parent_len >= sizeof(parent)) {
            set_error(err, err_size, "destination path too long: %s",
                      entry->name);
            return -1;
        }
        memcpy(parent, dest, parent_len);
        parent[parent_len] = '\0';
        mkdirs(parent);
    }

    out = fopen(dest, "wb");
    if (out == NULL) {
        set_error(err, err_size, "cannot create %s", dest);
        return -1;
    }
    {
        FileSink sink = {out, progress, progress_ctx};

        if (decode_entry(zip, entry, file_sink, &sink, err, err_size) != 0) {
            fclose(out);
            remove(dest);
            return -1;
        }
    }
    fclose(out);
    return 0;
}
