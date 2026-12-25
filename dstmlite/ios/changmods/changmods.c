/*
 * changmods.c - redirect DST mod paths into the iOS sandbox.
 *
 * The engine opens mods through hard-coded relative paths such as
 * "scripts/mods" and "../mods". On iOS those resolve inside the app bundle,
 * which is read-only. This dylib interposes the POSIX file entry points and
 * rewrites mod-related paths to <HOME>/Documents/DoNotStarveTogether/mods.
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
#include <sys/stat.h>
#include <sys/types.h>
#include <unistd.h>

#define MODS_SUBPATH "/Documents/DoNotStarveTogether/mods"
#define MAX_PATH 1024

static char g_mods_root[MAX_PATH];
static size_t g_mods_root_len;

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

/* Return the suffix after the matched mod prefix, or NULL. */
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

/*
 * Build the sandbox path for `path`, or return NULL when it is not a mod path.
 * Caller frees the result.
 */
static char *rewrite_path(const char *path) {
    const char *suffix;
    char *out;
    int n;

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

    n = snprintf(NULL, 0, "%s/%s", g_mods_root, suffix);
    if (n < 0) {
        return NULL;
    }
    out = malloc((size_t)n + 1);
    if (out == NULL) {
        return NULL;
    }
    snprintf(out, (size_t)n + 1, "%s/%s", g_mods_root, suffix);
    return out;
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
    redirected = rewrite_path(path);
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
    redirected = rewrite_path(path);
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
    redirected = rewrite_path(path);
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
    redirected = rewrite_path(path);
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
    redirected = rewrite_path(path);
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
    redirected = rewrite_path(path);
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

    if (home == NULL || home[0] == '\0') {
        return;
    }
    n = snprintf(g_mods_root, sizeof(g_mods_root), "%s%s", home, MODS_SUBPATH);
    if (n > 0 && (size_t)n < sizeof(g_mods_root)) {
        g_mods_root_len = (size_t)n;
        mkdir_p(g_mods_root);
    }
}
