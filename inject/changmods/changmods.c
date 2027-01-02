/*
 * changmods.c - redirect DST mods and media into the iOS sandbox.
 *
 * Mod paths resolve inside the read-only app bundle, while a PC-derived media
 * pack is unpacked to Documents/data. Media lookup is additive: only rewrite
 * a data path when the sandbox contains a matching file, so engine-owned
 * scripts and shaders stay with the bundled iOS engine.
 *
 * Interposing happens through the __DATA,__interpose section, which dyld
 * applies to every image in the process. No engine binary patching is needed.
 *
 * Build: see ios/Makefile. Requires macOS + Xcode (iOS arm64 target).
 */

#include <dirent.h>
#include <dlfcn.h>
#include <errno.h>
#include <fcntl.h>
#include <pthread.h>
#include <stdarg.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <CoreFoundation/CoreFoundation.h>
#include <objc/message.h>
#include <objc/runtime.h>
#include <sys/stat.h>
#include <sys/types.h>
#include <unistd.h>
#include <zlib.h>

#include "../libdstmlauncher/dstm_zip.h"

#define MODS_SUBPATH "/Documents/DoNotStarveTogether/mods"
#define DATA_SUBPATH "/Documents/data"
#define APP_GROUP_ID "group.com.dstmlite.shared"
#define PACK_SUBPATH "/packs/active.dstpack"
#define MAX_PATH 1024

#define MAX_VFS_STREAMS 512
#define VFS_INPUT_CHUNK 65536

static char g_mods_root[MAX_PATH];
static size_t g_mods_root_len;
static char g_data_root[MAX_PATH];
static size_t g_data_root_len;
static char g_engine_root[MAX_PATH];
static size_t g_engine_root_len;
static char g_engine_alt_root[MAX_PATH];
static size_t g_engine_alt_root_len;
static char g_pack_path[MAX_PATH];
static dstm_zip *g_pack;
static int g_pack_fd = -1;

typedef struct {
    const dstm_zip_entry *entry;
} VfsIndexEntry;

static VfsIndexEntry *g_pack_entries;
static size_t g_pack_entry_count;

typedef struct {
    int fd;
    uint64_t data_offset;
    uint64_t compressed_size;
    uint64_t uncompressed_size;
    uint64_t position;
    uint64_t compressed_position;
    bool deflated;
    bool decoder_ready;
    z_stream decoder;
} VfsStream;

static VfsStream g_streams[MAX_VFS_STREAMS];
static pthread_mutex_t g_vfs_lock = PTHREAD_MUTEX_INITIALIZER;

static bool has_traversal(const char *path);

/* ------------------------------------------------------------------ */
/* path helpers                                                        */
/* ------------------------------------------------------------------ */

static void mkdir_p(const char *path) {
    char buf[MAX_PATH];
    size_t len = strlen(path);
    if (len >= sizeof(buf)) {
        return;
    }
    memcpy(buf, path, len + 1);
    for (char *p = buf + 1; *p; p++) {
        if (*p == '/') {
            *p = '\0';
            mkdir(buf, 0755);
            *p = '/';
        }
    }
    mkdir(buf, 0755);
}

/*
 * iOS exposes an app group container only when the host bundle has the matching
 * entitlement. Returning false makes the launcher stay on its own Documents
 * directory instead of failing to start.
 */
static bool app_group_root(char *out, size_t out_size) {
    Class managerClass = objc_getClass("NSFileManager");
    id manager = ((id (*)(id, SEL))objc_msgSend)(
        (id)managerClass,
        sel_registerName("defaultManager"));
    if (manager == nil) {
        return false;
    }

    id container = ((id (*)(id, SEL, CFStringRef))objc_msgSend)(
        manager,
        sel_registerName("containerURLForSecurityApplicationGroupIdentifier:"),
        CFSTR(APP_GROUP_ID));
    if (container == nil) {
        return false;
    }

    CFStringRef path = ((CFStringRef (*)(id, SEL))objc_msgSend)(
        container,
        sel_registerName("path"));
    if (path == NULL ||
        !CFStringGetCString(path, out, (CFIndex)out_size, kCFStringEncodingUTF8)) {
        return false;
    }
    return strlen(out) > 0;
}

/*
 * LiveContainer resolves the engine's FULLPATH next to the copied .app. The
 * engine sometimes hands this absolute root back to libc, so it must be
 * rewritten along with the relative resource names.
 */
static bool engine_bundle_data_root(char *out, size_t out_size) {
    const char *override = getenv("DSTMLITE_ENGINE_DATA_ROOT");
    CFBundleRef bundle;
    CFURLRef bundleURL;
    CFURLRef parentURL;
    CFURLRef dataURL;
    CFStringRef path;

    if (override != NULL && override[0] != '\0') {
        int n = snprintf(out, out_size, "%s", override);
        return n > 0 && (size_t)n < out_size;
    }

    bundle = CFBundleGetMainBundle();
    if (bundle == NULL) {
        return false;
    }
    bundleURL = CFBundleCopyBundleURL(bundle);
    if (bundleURL == NULL) {
        return false;
    }
    parentURL = CFURLCreateCopyDeletingLastPathComponent(NULL, bundleURL);
    CFRelease(bundleURL);
    if (parentURL == NULL) {
        return false;
    }
    dataURL = CFURLCreateCopyAppendingPathComponent(NULL, parentURL,
                                                    CFSTR("data"), true);
    CFRelease(parentURL);
    if (dataURL == NULL) {
        return false;
    }
    path = CFURLCopyFileSystemPath(dataURL, kCFURLPOSIXPathStyle);
    CFRelease(dataURL);
    if (path == NULL ||
        !CFStringGetCString(path, out, (CFIndex)out_size,
                            kCFStringEncodingUTF8)) {
        if (path != NULL) {
            CFRelease(path);
        }
        return false;
    }
    CFRelease(path);
    return strlen(out) > 0;
}

static bool is_mountable_name(const char *name) {
    if (name == NULL || name[0] == '\0' || name[strlen(name) - 1] == '/') {
        return false;
    }
    for (const char *cursor = name; *cursor; cursor++) {
        unsigned char c = (unsigned char)*cursor;
        if (c < 0x20 || c == ':' || c == '\\' || c == '/') {
            if (c == '/') {
                if (cursor == name || cursor[1] == '/' ||
                    cursor[1] == '\0') {
                    return false;
                }
                continue;
            }
            return false;
        }
    }
    return !has_traversal(name);
}

static bool is_pack_file_name(const char *name) {
    static const char *const kEngineOnly[] = {
        "databundles/hashes.txt",
        "databundles/klump.zip",
        "databundles/scripts.zip",
        "databundles/shaders.zip",
    };
    for (size_t i = 0; i < sizeof(kEngineOnly) / sizeof(*kEngineOnly); i++) {
        if (strcmp(name, kEngineOnly[i]) == 0) {
            return false;
        }
    }
    return true;
}

/*
 * Return true when `path` points at the game's mod directory.
 * Matches "scripts/mods", "../mods" and bare "mods" prefixes.
 */
static bool is_mod_path(const char *path) {
    if (path == NULL || g_mods_root_len == 0) {
        return false;
    }
    if (strncmp(path, "scripts/mods", 12) == 0) {
        return true;
    }
    if (strncmp(path, "../mods", 7) == 0) {
        return true;
    }
    if (strncmp(path, "mods/", 5) == 0 || strcmp(path, "mods") == 0) {
        return true;
    }
    return false;
}

/*
 * Return true for relative media requests. Absolute engine paths are left
 * untouched so launcher redirection cannot rewrite files outside its sandbox.
 */
static bool is_resource_path(const char *path) {
    if (path == NULL || g_data_root_len == 0) {
        return false;
    }
    if (g_engine_root_len > 0 &&
        (strcmp(path, g_engine_root) == 0 ||
         (strncmp(path, g_engine_root, g_engine_root_len) == 0 &&
          path[g_engine_root_len] == '/'))) {
        return true;
    }
    if (g_engine_alt_root_len > 0 &&
        (strcmp(path, g_engine_alt_root) == 0 ||
         (strncmp(path, g_engine_alt_root, g_engine_alt_root_len) == 0 &&
          path[g_engine_alt_root_len] == '/'))) {
        return true;
    }
    if (strcmp(path, "data") == 0) {
        return true;
    }
    if (strncmp(path, "data/", 5) == 0) {
        return true;
    }
    if (strncmp(path, "./data/", 7) == 0) {
        return true;
    }
    if (strncmp(path, "../data/", 8) == 0) {
        return true;
    }

    /* The engine resolves data-relative names against its own FULLPATH.
     * Interpose those names directly so the imported pack can live in the
     * launcher's writable container while the bundle stays read-only. */
    static const char *const kResourcePrefixes[] = {
        "anim/", "bigportraits/", "databundles/", "fx/", "images/",
        "levels/", "minimap/", "movies/", "sound/",
    };
    for (size_t i = 0; i < sizeof(kResourcePrefixes) / sizeof(*kResourcePrefixes); i++) {
        if (strncmp(path, kResourcePrefixes[i],
                    strlen(kResourcePrefixes[i])) == 0) {
            return true;
        }
    }
    return false;
}

/* Return the suffix after the matched prefix, or NULL. */
static const char *mod_suffix(const char *path) {
    if (strncmp(path, "scripts/mods", 12) == 0) {
        return path + 12;
    }
    if (strncmp(path, "../mods", 7) == 0) {
        return path + 7;
    }
    if (strncmp(path, "mods/", 5) == 0) {
        return path + 5;
    }
    if (strcmp(path, "mods") == 0) {
        return "";
    }
    return NULL;
}

static const char *resource_suffix(const char *path) {
    if (g_engine_root_len > 0) {
        if (strcmp(path, g_engine_root) == 0) {
            return "";
        }
        if (strncmp(path, g_engine_root, g_engine_root_len) == 0 &&
            path[g_engine_root_len] == '/') {
            return path + g_engine_root_len;
        }
    }
    if (g_engine_alt_root_len > 0) {
        if (strcmp(path, g_engine_alt_root) == 0) {
            return "";
        }
        if (strncmp(path, g_engine_alt_root, g_engine_alt_root_len) == 0 &&
            path[g_engine_alt_root_len] == '/') {
            return path + g_engine_alt_root_len;
        }
    }
    if (strcmp(path, "data") == 0) {
        return "";
    }
    if (strncmp(path, "data/", 5) == 0) {
        return path + 5;
    }
    if (strncmp(path, "./data/", 7) == 0) {
        return path + 7;
    }
    if (strncmp(path, "../data/", 8) == 0) {
        return path + 8;
    }

    /* Engine resource names are already relative to the data root. */
    static const char *const kResourcePrefixes[] = {
        "anim/", "bigportraits/", "databundles/", "fx/", "images/",
        "levels/", "minimap/", "movies/", "sound/",
    };
    for (size_t i = 0; i < sizeof(kResourcePrefixes) / sizeof(*kResourcePrefixes); i++) {
        if (strncmp(path, kResourcePrefixes[i],
                    strlen(kResourcePrefixes[i])) == 0) {
            return path;
        }
    }
    return NULL;
}

static bool has_traversal(const char *path) {
    const char *component = path;

    for (const char *cursor = path; ; cursor++) {
        if (*cursor != '/' && *cursor != '\0') {
            continue;
        }
        if (cursor - component == 2 && component[0] == '.' &&
            component[1] == '.') {
            return true;
        }
        if (*cursor == '\0') {
            break;
        }
        component = cursor + 1;
    }
    return false;
}

/* ----------------------- .dstpack virtual filesystem ----------------------- */

static int vfs_compare_entries(const void *left, const void *right) {
    const VfsIndexEntry *a = left;
    const VfsIndexEntry *b = right;
    return strcmp(a->entry->name, b->entry->name);
}

static int vfs_compare_name(const void *left, const void *right) {
    const char *name = *(const char *const *)left;
    const VfsIndexEntry *entry = right;
    return strcmp(name, entry->entry->name);
}

static const dstm_zip_entry *vfs_find_entry(const char *name) {
    const VfsIndexEntry *found;

    if (name == NULL || name[0] == '\0' || g_pack_entries == NULL) {
        return NULL;
    }
    found = bsearch(&name, g_pack_entries, g_pack_entry_count,
                    sizeof(*g_pack_entries), vfs_compare_name);
    return found != NULL ? found->entry : NULL;
}

static void vfs_make_parent_dirs(const char *suffix) {
    char path[MAX_PATH];
    char *last_slash;
    int n = snprintf(path, sizeof(path), "%s/%s", g_data_root, suffix);

    if (n <= 0 || (size_t)n >= sizeof(path)) {
        return;
    }
    last_slash = strrchr(path, '/');
    if (last_slash == NULL || last_slash == path) {
        return;
    }
    *last_slash = '\0';
    mkdir_p(path);
}

static void vfs_unmount(void) {
    int closed_fds[MAX_VFS_STREAMS];
    int pack_fd = -1;
    size_t closed_count = 0;

    pthread_mutex_lock(&g_vfs_lock);
    for (size_t i = 0; i < MAX_VFS_STREAMS; i++) {
        VfsStream *stream = &g_streams[i];
        if (stream->decoder_ready) {
            inflateEnd(&stream->decoder);
        }
        if (stream->fd >= 0) {
            closed_fds[closed_count++] = stream->fd;
        }
        memset(stream, 0, sizeof(*stream));
        stream->fd = -1;
    }
    free(g_pack_entries);
    g_pack_entries = NULL;
    g_pack_entry_count = 0;
    if (g_pack != NULL) {
        dstm_zip_close(g_pack);
        g_pack = NULL;
    }
    if (g_pack_fd >= 0) {
        pack_fd = g_pack_fd;
        g_pack_fd = -1;
    }
    pthread_mutex_unlock(&g_vfs_lock);
    for (size_t i = 0; i < closed_count; i++) {
        close(closed_fds[i]);
    }
    if (pack_fd >= 0) {
        close(pack_fd);
    }
}

static void vfs_mount(const char *pack_path) {
    char zerr[512] = {0};
    size_t capacity;
    size_t used = 0;

    if (pack_path == NULL || pack_path[0] == '\0' ||
        strlen(pack_path) >= sizeof(g_pack_path)) {
        return;
    }
    vfs_unmount();
    snprintf(g_pack_path, sizeof(g_pack_path), "%s", pack_path);
    g_pack_fd = open(g_pack_path, O_RDONLY | O_CLOEXEC);
    if (g_pack_fd < 0) {
        return;
    }
    g_pack = dstm_zip_open(g_pack_path, zerr, sizeof(zerr));
    if (g_pack == NULL) {
        close(g_pack_fd);
        g_pack_fd = -1;
        g_pack_path[0] = '\0';
        return;
    }

    capacity = dstm_zip_count(g_pack);
    if (capacity == 0) {
        return;
    }
    g_pack_entries = calloc(capacity, sizeof(*g_pack_entries));
    if (g_pack_entries == NULL) {
        vfs_unmount();
        return;
    }
    for (size_t i = 0; i < capacity; i++) {
        const dstm_zip_entry *entry = dstm_zip_entry_at(g_pack, i);
        if (entry == NULL || entry->is_dir || !is_mountable_name(entry->name) ||
            !is_pack_file_name(entry->name)) {
            continue;
        }
        g_pack_entries[used++].entry = entry;
        vfs_make_parent_dirs(entry->name);
    }
    g_pack_entry_count = used;
    if (used == 0) {
        free(g_pack_entries);
        g_pack_entries = NULL;
        return;
    }
    qsort(g_pack_entries, used, sizeof(*g_pack_entries), vfs_compare_entries);
}

static const char *active_pack_override(void) {
    const char *override = getenv("DSTMLITE_ACTIVE_PACK");
    return override != NULL && override[0] != '\0' ? override : NULL;
}

static bool vfs_has_file(const char *name) {
    return vfs_find_entry(name) != NULL;
}

static bool vfs_has_directory(const char *name) {
    size_t name_len;

    if (name == NULL || name[0] == '\0') {
        return false;
    }
    name_len = strlen(name);
    if (name_len > 0 && name[name_len - 1] == '/') {
        name_len--;
    }
    for (size_t i = 0; i < g_pack_entry_count; i++) {
        const char *entry_name = g_pack_entries[i].entry->name;
        if (strncmp(entry_name, name, name_len) == 0 &&
            (entry_name[name_len] == '/' || entry_name[name_len] == '\0')) {
            return true;
        }
    }
    return false;
}

static bool vfs_stat_entry(const char *name, struct stat *st) {
    const dstm_zip_entry *entry = vfs_find_entry(name);

    if (entry == NULL || st == NULL) {
        return false;
    }
    memset(st, 0, sizeof(*st));
    st->st_mode = S_IFREG | S_IRUSR | S_IRGRP | S_IROTH;
    st->st_nlink = 1;
    st->st_size = (off_t)entry->uncompressed_size;
    st->st_blocks = (st->st_size + 511) / 512;
    st->st_blksize = 4096;
    return true;
}

static int vfs_open_entry(const dstm_zip_entry *entry) {
    int pipe_fds[2] = {-1, -1};
    int fd = -1;
    size_t slot = MAX_VFS_STREAMS;

    pthread_mutex_lock(&g_vfs_lock);
    if (dstm_zip_prime_entry(g_pack, entry) != 0) {
        pthread_mutex_unlock(&g_vfs_lock);
        errno = EIO;
        return -1;
    }
    for (size_t i = 0; i < MAX_VFS_STREAMS; i++) {
        if (g_streams[i].fd < 0) {
            slot = i;
            break;
        }
    }
    if (slot == MAX_VFS_STREAMS || pipe(pipe_fds) != 0) {
        pthread_mutex_unlock(&g_vfs_lock);
        if (pipe_fds[0] >= 0) {
            close(pipe_fds[0]);
        }
        if (pipe_fds[1] >= 0) {
            close(pipe_fds[1]);
        }
        errno = slot == MAX_VFS_STREAMS ? EMFILE : EIO;
        return -1;
    }
    close(pipe_fds[1]);
    pipe_fds[1] = -1;

    memset(&g_streams[slot], 0, sizeof(g_streams[slot]));
    fd = pipe_fds[0];
    g_streams[slot].fd = fd;
    g_streams[slot].data_offset = entry->data_offset;
    g_streams[slot].compressed_size = entry->compressed_size;
    g_streams[slot].uncompressed_size = entry->uncompressed_size;
    g_streams[slot].deflated = entry->method == 8;
    pthread_mutex_unlock(&g_vfs_lock);
    return fd;
}

static VfsStream *vfs_stream(int fd) {
    for (size_t i = 0; i < MAX_VFS_STREAMS; i++) {
        if (g_streams[i].fd == fd) {
            return &g_streams[i];
        }
    }
    return NULL;
}

static ssize_t vfs_decode(int fd, void *buffer, size_t count) {
    VfsStream *stream;
    ssize_t result = 0;

    pthread_mutex_lock(&g_vfs_lock);
    stream = vfs_stream(fd);
    if (stream == NULL) {
        pthread_mutex_unlock(&g_vfs_lock);
        errno = EBADF;
        return -1;
    }
    if (count == 0) {
        pthread_mutex_unlock(&g_vfs_lock);
        return 0;
    }
    if (g_pack_fd < 0) {
        pthread_mutex_unlock(&g_vfs_lock);
        errno = EIO;
        return -1;
    }
    if (stream->position >= stream->uncompressed_size) {
        pthread_mutex_unlock(&g_vfs_lock);
        return 0;
    }

    if (!stream->deflated) {
        uint64_t remaining = stream->uncompressed_size - stream->position;
        size_t want = count;
        if ((uint64_t)want > remaining) {
            want = (size_t)remaining;
        }
        result = pread(g_pack_fd, buffer, want,
                       (off_t)(stream->data_offset + stream->position));
        if (result > 0) {
            stream->position += (uint64_t)result;
        }
        pthread_mutex_unlock(&g_vfs_lock);
        return result;
    }

    if (!stream->decoder_ready) {
        memset(&stream->decoder, 0, sizeof(stream->decoder));
        if (inflateInit2(&stream->decoder, -15) != Z_OK) {
            pthread_mutex_unlock(&g_vfs_lock);
            errno = EIO;
            return -1;
        }
        stream->decoder_ready = true;
        stream->compressed_position = 0;
    }

    while (result < (ssize_t)count &&
           stream->position < stream->uncompressed_size) {
        int status;
        size_t produced;

        if (stream->decoder.avail_in == 0 &&
            stream->compressed_position >= stream->compressed_size) {
            break;
        }
        if (stream->decoder.avail_in == 0) {
            uint64_t remaining = stream->compressed_size -
                                 stream->compressed_position;
            size_t want = remaining < (uint64_t)VFS_INPUT_CHUNK
                              ? (size_t)remaining
                              : VFS_INPUT_CHUNK;
            static uint8_t input[VFS_INPUT_CHUNK];
            ssize_t got = pread(g_pack_fd, input, want,
                                (off_t)(stream->data_offset +
                                        stream->compressed_position));
            if (got <= 0) {
                if (result == 0) {
                    result = -1;
                    errno = EIO;
                }
                break;
            }
            stream->decoder.next_in = input;
            stream->decoder.avail_in = (uInt)got;
            stream->compressed_position += (uint64_t)got;
        }
        stream->decoder.next_out = (Bytef *)buffer + result;
        stream->decoder.avail_out = (uInt)(count - (size_t)result);
        if (stream->decoder.avail_out >
            stream->uncompressed_size - stream->position) {
            stream->decoder.avail_out =
                (uInt)(stream->uncompressed_size - stream->position);
        }
        status = inflate(&stream->decoder, Z_NO_FLUSH);
        produced = count - (size_t)result -
                   (size_t)stream->decoder.avail_out;
        stream->position += produced;
        result += (ssize_t)produced;
        if (status == Z_STREAM_END) {
            break;
        }
        if (status != Z_OK && status != Z_BUF_ERROR) {
            result = -1;
            errno = EIO;
            break;
        }
        if (produced == 0 && stream->decoder.avail_in == 0 &&
            stream->compressed_position >= stream->compressed_size) {
            break;
        }
    }
    pthread_mutex_unlock(&g_vfs_lock);
    return result;
}

static off_t vfs_lseek(int fd, off_t offset, int whence) {
    VfsStream *stream;
    off_t result = -1;
    int64_t target;

    pthread_mutex_lock(&g_vfs_lock);
    stream = vfs_stream(fd);
    if (stream == NULL || g_pack_fd < 0) {
        pthread_mutex_unlock(&g_vfs_lock);
        if (stream == NULL) {
            errno = EBADF;
        }
        return -1;
    }
    if (whence == SEEK_SET) {
        target = (int64_t)offset;
    } else if (whence == SEEK_CUR) {
        target = (int64_t)stream->position + (int64_t)offset;
    } else if (whence == SEEK_END) {
        target = (int64_t)stream->uncompressed_size + (int64_t)offset;
    } else {
        pthread_mutex_unlock(&g_vfs_lock);
        errno = EINVAL;
        return -1;
    }
    if (target < 0 || (uint64_t)target > stream->uncompressed_size) {
        pthread_mutex_unlock(&g_vfs_lock);
        errno = EINVAL;
        return -1;
    }
    if (stream->position != (uint64_t)target) {
        if (stream->decoder_ready) {
            inflateEnd(&stream->decoder);
            stream->decoder_ready = false;
        }
        memset(&stream->decoder, 0, sizeof(stream->decoder));
    }
    stream->position = (uint64_t)target;
    result = (off_t)target;
    pthread_mutex_unlock(&g_vfs_lock);
    return result;
}

/*
 * Build a sandbox path without adding a trailing slash for an empty suffix.
 */
static char *join_sandbox_path(const char *root, const char *suffix) {
    char *out;
    int n;

    if (*suffix == '\0') {
        n = snprintf(NULL, 0, "%s", root);
    } else {
        n = snprintf(NULL, 0, "%s/%s", root, suffix);
    }
    if (n < 0) {
        return NULL;
    }
    out = malloc((size_t)n + 1);
    if (out == NULL) {
        return NULL;
    }
    if (*suffix == '\0') {
        snprintf(out, (size_t)n + 1, "%s", root);
    } else {
        snprintf(out, (size_t)n + 1, "%s/%s", root, suffix);
    }
    return out;
}

/* Force-enable launcher-controlled mod paths. */
static char *rewrite_path(const char *path) {
    const char *suffix;

    if (!is_mod_path(path)) {
        return NULL;
    }
    suffix = mod_suffix(path);
    if (suffix == NULL) {
        return NULL;
    }
    while (*suffix == '/') {
        suffix++;
    }
    return join_sandbox_path(g_mods_root, suffix);
}

/*
 * Prefer a launcher-installed PC media file, but preserve bundled fallbacks.
 * The candidate is an absolute sandbox path, so calling access() here cannot
 * recurse through the relative-path rewrites.
 */
static char *rewrite_resource_path(const char *path) {
    const char *suffix;
    char *candidate;

    if (!is_resource_path(path)) {
        return NULL;
    }
    suffix = resource_suffix(path);
    if (suffix == NULL) {
        return NULL;
    }
    while (*suffix == '/') {
        suffix++;
    }
    if (has_traversal(suffix)) {
        return NULL;
    }
    candidate = join_sandbox_path(g_data_root, suffix);
    if (candidate != NULL && access(candidate, F_OK) != 0 &&
        !vfs_has_file(suffix) && !vfs_has_directory(suffix)) {
        free(candidate);
        return NULL;
    }
    return candidate;
}

static char *rewrite_optional_path(const char *path) {
    /* Mod paths are launcher-owned even when a pack also contains scripts/.
     * Check them before falling back to the additive media root. */
    char *redirected = rewrite_path(path);
    if (redirected != NULL) {
        return redirected;
    }
    return rewrite_resource_path(path);
}

/* Entries the engine should never see, e.g. disabled mods kept on disk. */
static bool is_hidden_entry(const char *name) {
    size_t len;
    if (name == NULL || name[0] == '\0') {
        return false;
    }
    len = strlen(name);
    if (len > 4 && strcmp(name + len - 4, ".off") == 0) {
        return true;
    }
    if (len > 9 && strcmp(name + len - 9, ".disabled") == 0) {
        return true;
    }
    return false;
}

/* ------------------------------------------------------------------ */
/* interposed entry points                                             */
/* ------------------------------------------------------------------ */

static int my_open(const char *path, int flags, ...) {
    static int (*real_open)(const char *, int, ...);
    mode_t mode = 0;
    char *redirected;
    int rc;

    if (real_open == NULL) {
        real_open = dlsym(RTLD_NEXT, "open");
    }
    if (flags & O_CREAT) {
        va_list ap;
        va_start(ap, flags);
        mode = (mode_t)va_arg(ap, int);
        va_end(ap);
    }
    if (flags & (O_WRONLY | O_RDWR | O_TRUNC | O_CREAT)) {
        redirected = rewrite_path(path);
    } else {
        redirected = rewrite_optional_path(path);
    }
    if (redirected != NULL && access(redirected, F_OK) != 0) {
        const char *suffix = resource_suffix(path);
        const dstm_zip_entry *entry = vfs_find_entry(suffix);
        int fd = entry != NULL ? vfs_open_entry(entry) : -1;

        free(redirected);
        return fd;
    }
    rc = real_open(redirected ? redirected : path, flags, mode);
    free(redirected);
    return rc;
}

static FILE *my_fopen(const char *path, const char *mode) {
    static FILE *(*real_fopen)(const char *, const char *);
    FILE *fp;
    char *redirected;

    if (real_fopen == NULL) {
        real_fopen = dlsym(RTLD_NEXT, "fopen");
    }
    if (mode[0] != 'r' || strchr(mode, '+') != NULL) {
        redirected = rewrite_path(path);
    } else {
        redirected = rewrite_optional_path(path);
    }
    if (redirected != NULL && access(redirected, F_OK) != 0) {
        const char *suffix = resource_suffix(path);
        const dstm_zip_entry *entry = vfs_find_entry(suffix);
        int fd = entry != NULL ? vfs_open_entry(entry) : -1;
        free(redirected);
        if (fd < 0) {
            return NULL;
        }
        return fdopen(fd, "rb");
    }
    fp = real_fopen(redirected ? redirected : path, mode);
    free(redirected);
    return fp;
}

static int my_stat(const char *path, struct stat *st) {
    static int (*real_stat)(const char *, struct stat *);
    char *redirected;
    int rc;

    if (real_stat == NULL) {
        real_stat = dlsym(RTLD_NEXT, "stat");
    }
    redirected = rewrite_optional_path(path);
    rc = real_stat(redirected ? redirected : path, st);
    if (rc != 0 && redirected != NULL) {
        const char *suffix = resource_suffix(path);
        if (vfs_stat_entry(suffix, st)) {
            rc = 0;
        }
    }
    free(redirected);
    return rc;
}

static int my_lstat(const char *path, struct stat *st) {
    static int (*real_lstat)(const char *, struct stat *);
    char *redirected;
    int rc;

    if (real_lstat == NULL) {
        real_lstat = dlsym(RTLD_NEXT, "lstat");
    }
    redirected = rewrite_optional_path(path);
    rc = real_lstat(redirected ? redirected : path, st);
    if (rc != 0 && redirected != NULL) {
        const char *suffix = resource_suffix(path);
        if (vfs_stat_entry(suffix, st)) {
            rc = 0;
        }
    }
    free(redirected);
    return rc;
}

static int my_access(const char *path, int mode) {
    static int (*real_access)(const char *, int);
    char *redirected;
    int rc;

    if (real_access == NULL) {
        real_access = dlsym(RTLD_NEXT, "access");
    }
    redirected = rewrite_optional_path(path);
    rc = real_access(redirected ? redirected : path, mode);
    if (rc != 0 && redirected != NULL) {
        const char *suffix = resource_suffix(path);
        if (vfs_has_file(suffix) && (mode == F_OK || mode == R_OK)) {
            rc = 0;
        }
    }
    free(redirected);
    return rc;
}

static ssize_t my_read(int fd, void *buffer, size_t count) {
    static ssize_t (*real_read)(int, void *, size_t);
    bool is_vfs;

    if (real_read == NULL) {
        real_read = dlsym(RTLD_NEXT, "read");
    }
    pthread_mutex_lock(&g_vfs_lock);
    is_vfs = vfs_stream(fd) != NULL;
    pthread_mutex_unlock(&g_vfs_lock);
    if (is_vfs) {
        return vfs_decode(fd, buffer, count);
    }
    return real_read(fd, buffer, count);
}

static ssize_t my_pread(int fd, void *buffer, size_t count, off_t offset) {
    static ssize_t (*real_pread)(int, void *, size_t, off_t);
    VfsStream *stream;

    if (real_pread == NULL) {
        real_pread = dlsym(RTLD_NEXT, "pread");
    }
    stream = vfs_stream(fd);
    if (stream == NULL) {
        return real_pread(fd, buffer, count, offset);
    }
    pthread_mutex_lock(&g_vfs_lock);
    if (stream->deflated && stream->decoder_ready) {
        inflateEnd(&stream->decoder);
        stream->decoder_ready = false;
    }
    stream->position = (uint64_t)offset;
    pthread_mutex_unlock(&g_vfs_lock);
    return vfs_decode(fd, buffer, count);
}

static off_t my_lseek(int fd, off_t offset, int whence) {
    static off_t (*real_lseek)(int, off_t, int);
    bool is_vfs;

    if (real_lseek == NULL) {
        real_lseek = dlsym(RTLD_NEXT, "lseek");
    }
    pthread_mutex_lock(&g_vfs_lock);
    is_vfs = vfs_stream(fd) != NULL;
    pthread_mutex_unlock(&g_vfs_lock);
    if (is_vfs) {
        return vfs_lseek(fd, offset, whence);
    }
    return real_lseek(fd, offset, whence);
}

static int my_fstat(int fd, struct stat *st) {
    static int (*real_fstat)(int, struct stat *);
    VfsStream *stream;

    if (real_fstat == NULL) {
        real_fstat = dlsym(RTLD_NEXT, "fstat");
    }
    pthread_mutex_lock(&g_vfs_lock);
    stream = vfs_stream(fd);
    if (stream != NULL) {
        memset(st, 0, sizeof(*st));
        st->st_mode = S_IFREG | S_IRUSR | S_IRGRP | S_IROTH;
        st->st_nlink = 1;
        st->st_size = (off_t)stream->uncompressed_size;
        st->st_blocks = (st->st_size + 511) / 512;
        st->st_blksize = 4096;
        pthread_mutex_unlock(&g_vfs_lock);
        return 0;
    }
    pthread_mutex_unlock(&g_vfs_lock);
    return real_fstat(fd, st);
}

static int my_close(int fd) {
    static int (*real_close)(int);
    VfsStream *stream;
    int rc;

    if (real_close == NULL) {
        real_close = dlsym(RTLD_NEXT, "close");
    }
    pthread_mutex_lock(&g_vfs_lock);
    stream = vfs_stream(fd);
    if (stream != NULL) {
        if (stream->decoder_ready) {
            inflateEnd(&stream->decoder);
        }
        memset(stream, 0, sizeof(*stream));
        stream->fd = -1;
        pthread_mutex_unlock(&g_vfs_lock);
        return real_close(fd);
    }
    pthread_mutex_unlock(&g_vfs_lock);
    rc = real_close(fd);
    return rc;
}

static DIR *my_opendir(const char *path) {
    static DIR *(*real_opendir)(const char *);
    DIR *dir;
    char *redirected;

    if (real_opendir == NULL) {
        real_opendir = dlsym(RTLD_NEXT, "opendir");
    }
    redirected = rewrite_optional_path(path);
    dir = real_opendir(redirected ? redirected : path);
    free(redirected);
    return dir;
}

/*
 * readdir cannot return a pointer into a buffer we own, because callers keep
 * using it until the next call. Instead we loop over the real readdir and skip
 * entries that should stay invisible.
 */
static struct dirent *my_readdir(DIR *dirp) {
    static struct dirent *(*real_readdir)(DIR *);
    struct dirent *entry;

    if (real_readdir == NULL) {
        real_readdir = dlsym(RTLD_NEXT, "readdir");
    }
    for (;;) {
        entry = real_readdir(dirp);
        if (entry == NULL || !is_hidden_entry(entry->d_name)) {
            return entry;
        }
    }
}

/* ------------------------------------------------------------------ */
/* interpose table                                                     */
/* ------------------------------------------------------------------ */

#define DYLD_INTERPOSE(_replacement, _replacee)                              \
    __attribute__((used)) static struct {                                    \
        const void *replacement;                                             \
        const void *replacee;                                                \
    } _interpose_##_replacee __attribute__(                                  \
        (section("__DATA,__interpose"))) = {                                 \
        (const void *)(uintptr_t) & _replacement,                            \
        (const void *)(uintptr_t) & _replacee                                \
    };

DYLD_INTERPOSE(my_open, open)
DYLD_INTERPOSE(my_fopen, fopen)
DYLD_INTERPOSE(my_stat, stat)
DYLD_INTERPOSE(my_lstat, lstat)
DYLD_INTERPOSE(my_access, access)
DYLD_INTERPOSE(my_read, read)
DYLD_INTERPOSE(my_pread, pread)
DYLD_INTERPOSE(my_lseek, lseek)
DYLD_INTERPOSE(my_fstat, fstat)
DYLD_INTERPOSE(my_close, close)
DYLD_INTERPOSE(my_opendir, opendir)
DYLD_INTERPOSE(my_readdir, readdir)

__attribute__((constructor))
static void changmods_init(void) {
    const char *home = getenv("HOME");
    int n;
    char shared_root[MAX_PATH];
    char engine_root[MAX_PATH];

    if (engine_bundle_data_root(engine_root, sizeof(engine_root))) {
        n = snprintf(g_engine_root, sizeof(g_engine_root), "%s", engine_root);
        if (n > 0 && (size_t)n < sizeof(g_engine_root)) {
            g_engine_root_len = (size_t)n;
            if (strncmp(g_engine_root, "/private/", 9) == 0) {
                n = snprintf(g_engine_alt_root, sizeof(g_engine_alt_root),
                             "%s", g_engine_root + 8);
            } else {
                n = snprintf(g_engine_alt_root, sizeof(g_engine_alt_root),
                             "/private%s", g_engine_root);
            }
            if (n > 0 && (size_t)n < sizeof(g_engine_alt_root)) {
                g_engine_alt_root_len = (size_t)n;
            }
        }
    }

    if (app_group_root(shared_root, sizeof(shared_root))) {
        const char *pack_override = active_pack_override();
        n = snprintf(g_mods_root, sizeof(g_mods_root),
                     "%s/DoNotStarveTogether/mods", shared_root);
        if (n > 0 && (size_t)n < sizeof(g_mods_root)) {
            g_mods_root_len = (size_t)n;
            mkdir_p(g_mods_root);
        }

        n = snprintf(g_data_root, sizeof(g_data_root), "%s/data", shared_root);
        if (n > 0 && (size_t)n < sizeof(g_data_root)) {
            g_data_root_len = (size_t)n;
            if (pack_override == NULL) {
                snprintf(g_pack_path, sizeof(g_pack_path), "%s%s",
                         shared_root, PACK_SUBPATH);
            } else {
                snprintf(g_pack_path, sizeof(g_pack_path), "%s",
                         pack_override);
            }
            vfs_mount(g_pack_path);
        }
        return;
    }

    if (home == NULL || home[0] == '\0') {
        return;
    }
    const char *pack_override = active_pack_override();
    n = snprintf(g_mods_root, sizeof(g_mods_root), "%s%s", home, MODS_SUBPATH);
    if (n > 0 && (size_t)n < sizeof(g_mods_root)) {
        g_mods_root_len = (size_t)n;
        mkdir_p(g_mods_root);
    }

    n = snprintf(g_data_root, sizeof(g_data_root), "%s%s", home, DATA_SUBPATH);
    if (n > 0 && (size_t)n < sizeof(g_data_root)) {
        g_data_root_len = (size_t)n;
        if (pack_override == NULL) {
            n = snprintf(g_pack_path, sizeof(g_pack_path), "%s%s", home,
                         PACK_SUBPATH);
            if (n > 0 && (size_t)n < sizeof(g_pack_path)) {
                vfs_mount(g_pack_path);
            }
        } else {
            snprintf(g_pack_path, sizeof(g_pack_path), "%s", pack_override);
            vfs_mount(g_pack_path);
        }
    }
}
