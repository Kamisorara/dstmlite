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

#define MODS_SUBPATH "/Documents/DoNotStarveTogether/mods"
#define DATA_SUBPATH "/Documents/data"
#define APP_GROUP_ID "group.com.dstmlite.shared"
#define MAX_PATH 1024

static char g_mods_root[MAX_PATH];
static size_t g_mods_root_len;
static char g_data_root[MAX_PATH];
static size_t g_data_root_len;
static char g_engine_root[MAX_PATH];
static size_t g_engine_root_len;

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
         strncmp(path, g_engine_root, g_engine_root_len) == 0)) {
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
        "levels/", "minimap/", "movies/", "scripts/", "sound/",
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
        if (strncmp(path, g_engine_root, g_engine_root_len) == 0) {
            return path + g_engine_root_len;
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
        "levels/", "minimap/", "movies/", "scripts/", "sound/",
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
    if (candidate != NULL && access(candidate, F_OK) != 0) {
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
    free(redirected);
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
        }
    }

    if (app_group_root(shared_root, sizeof(shared_root))) {
        n = snprintf(g_mods_root, sizeof(g_mods_root),
                     "%s/DoNotStarveTogether/mods", shared_root);
        if (n > 0 && (size_t)n < sizeof(g_mods_root)) {
            g_mods_root_len = (size_t)n;
            mkdir_p(g_mods_root);
        }

        n = snprintf(g_data_root, sizeof(g_data_root), "%s/data", shared_root);
        if (n > 0 && (size_t)n < sizeof(g_data_root)) {
            g_data_root_len = (size_t)n;
        }
        return;
    }

    if (home == NULL || home[0] == '\0') {
        return;
    }
    n = snprintf(g_mods_root, sizeof(g_mods_root), "%s%s", home, MODS_SUBPATH);
    if (n > 0 && (size_t)n < sizeof(g_mods_root)) {
        g_mods_root_len = (size_t)n;
        mkdir_p(g_mods_root);
    }

    n = snprintf(g_data_root, sizeof(g_data_root), "%s%s", home, DATA_SUBPATH);
    if (n > 0 && (size_t)n < sizeof(g_data_root)) {
        g_data_root_len = (size_t)n;
    }
}
