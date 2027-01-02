/*
 * changmods_test.c - host-side tests for the launcher path policy.
 *
 * Including the implementation keeps its internal helpers testable without
 * exporting symbols from the production dylib. Run this with `make test` on
 * macOS; the production dylib is still built separately for iOS.
 */

#include "../changmods/changmods.c"

#include <assert.h>

static void write_file(const char *path, const char *content) {
    FILE *fp = fopen(path, "w");
    assert(fp != NULL);
    assert(fputs(content, fp) != EOF);
    assert(fclose(fp) == 0);
}

static void assert_same(const char *actual, const char *expected) {
    assert(actual != NULL);
    assert(strcmp(actual, expected) == 0);
}

int main(void) {
    char home_template[] = "/tmp/dstmlite-changmods-XXXXXX";
    char *home = mkdtemp(home_template);
    char engine_root[MAX_PATH];
    char expected[MAX_PATH];
    char *path;

    assert(home != NULL);
    snprintf(engine_root, sizeof(engine_root), "%s/engine-data", home);
    assert(setenv("DSTMLITE_ENGINE_DATA_ROOT", engine_root, 1) == 0);
    assert(setenv("HOME", home, 1) == 0);
    changmods_init();

    assert(g_mods_root_len > 0);
    assert(g_data_root_len > 0);

    snprintf(expected, sizeof(expected), "%s/example/modinfo.lua", g_mods_root);
    path = rewrite_path("mods/example/modinfo.lua");
    assert_same(path, expected);
    free(path);

    path = rewrite_optional_path("scripts/mods/example/modinfo.lua");
    assert_same(path, expected);
    free(path);

    path = rewrite_resource_path("data/databundles/images.zip");
    assert(path == NULL);

    snprintf(expected, sizeof(expected), "%s/databundles", g_data_root);
    mkdir_p(expected);
    snprintf(expected, sizeof(expected), "%s/databundles/images.zip", g_data_root);
    write_file(expected, "pc-media");

    path = rewrite_resource_path("data/databundles/images.zip");
    assert_same(path, expected);
    free(path);

    snprintf(expected, sizeof(expected), "%s/sound", g_data_root);
    mkdir_p(expected);
    snprintf(expected, sizeof(expected), "%s/sound/dontstarve.fev",
             g_data_root);
    write_file(expected, "fmod");
    path = rewrite_resource_path("sound/dontstarve.fev");
    assert_same(path, expected);
    free(path);

    snprintf(engine_root, sizeof(engine_root), "%s/engine-data/sound/dontstarve.fev",
             home);
    path = rewrite_resource_path(engine_root);
    snprintf(expected, sizeof(expected), "%s/sound/dontstarve.fev", g_data_root);
    assert_same(path, expected);
    free(path);

    snprintf(expected, sizeof(expected), "%s/scripts", g_data_root);
    mkdir_p(expected);
    snprintf(expected, sizeof(expected), "%s/scripts/main.lua", g_data_root);
    write_file(expected, "return");
    path = rewrite_resource_path("scripts/main.lua");
    assert_same(path, expected);
    free(path);

    snprintf(expected, sizeof(expected), "%s/example/modinfo.lua",
             g_mods_root);
    path = rewrite_optional_path("scripts/mods/example/modinfo.lua");
    assert_same(path, expected);
    free(path);

    assert(rewrite_resource_path("data/../secrets.txt") == NULL);
    assert(rewrite_resource_path("../data/databundles/images.zip/../ids.txt") == NULL);

    printf("changmods path tests passed\n");
    return 0;
}
