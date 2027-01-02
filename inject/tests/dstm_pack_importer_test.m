/*
 * dstm_pack_importer_test.m - host tests for the in-app pack importer.
 */

#import "../libdstmlauncher/dstm_pack_importer.h"

#import <CommonCrypto/CommonDigest.h>

#import <assert.h>
#import <Foundation/Foundation.h>
#import <stdio.h>
#import <string.h>

#include "zip_writer.h"

static NSString *MakeRoot(void) {
    NSString *root = [[NSTemporaryDirectory()
        stringByAppendingPathComponent:
            [NSString stringWithFormat:@"dstmlite-importer-%@",
                [NSUUID UUID].UUIDString]] copy];
    assert([[NSFileManager defaultManager] createDirectoryAtPath:root
                                     withIntermediateDirectories:YES
                                          attributes:nil
                                               error:nil]);
    return root;
}

static NSString *Sha256Hex(NSData *data) {
    CC_SHA256_CTX ctx;
    unsigned char digest[CC_SHA256_DIGEST_LENGTH];
    NSMutableString *hex = [NSMutableString string];

    CC_SHA256_Init(&ctx);
    CC_SHA256_Update(&ctx, data.bytes, data.length);
    CC_SHA256_Final(digest, &ctx);
    for (int i = 0; i < CC_SHA256_DIGEST_LENGTH; i++) {
        [hex appendFormat:@"%02x", digest[i]];
    }
    return hex;
}

static NSDictionary *ReadVersionState(NSString *stateDir) {
    NSData *data = [NSData dataWithContentsOfFile:
        [stateDir stringByAppendingPathComponent:@"version.json"]];
    id object = [NSJSONSerialization JSONObjectWithData:data
                                                options:0
                                                  error:nil];
    assert([object isKindOfClass:[NSDictionary class]]);
    return object;
}

static void RunImport(NSString *packPath, NSString *dataRoot,
                      NSString *stateDir, NSString **summary,
                      NSError **error) {
    __block NSString *resultSummary = nil;
    __block NSError *resultError = nil;

    [DSTMPackImporter runImportPackAtURL:[NSURL fileURLWithPath:packPath]
                                dataRoot:[NSURL fileURLWithPath:dataRoot
                                             isDirectory:YES]
                                stateDir:stateDir
                                progress:nil
                              completion:^(NSString *s, NSError *e) {
        resultSummary = s;
        resultError = e;
    }];
    *summary = resultSummary;
    *error = resultError;
}

static void AssertNoError(NSError *error) {
    if (error != nil) {
        fprintf(stderr, "unexpected import error: %s\n",
                error.localizedDescription.UTF8String);
    }
    assert(error == nil);
}

int main(void) {
    @autoreleasepool {
        NSFileManager *fm = [NSFileManager defaultManager];
        NSString *root = MakeRoot();
        NSString *dataRoot = [root stringByAppendingPathComponent:@"dataRoot"];
        NSString *stateDir = [root stringByAppendingPathComponent:@"state"];
        NSData *a = [@"AAA" dataUsingEncoding:NSUTF8StringEncoding];
        NSData *b = [@"BBBB" dataUsingEncoding:NSUTF8StringEncoding];
        NSData *scripts = [@"scripts" dataUsingEncoding:NSUTF8StringEncoding];
        NSData *fonts = [@"fonts" dataUsingEncoding:NSUTF8StringEncoding];
        NSData *shaders = [@"shaders" dataUsingEncoding:NSUTF8StringEncoding];
        NSData *caveTile = [@"cave" dataUsingEncoding:NSUTF8StringEncoding];
        NSData *fmodBank = [@"fmod" dataUsingEncoding:NSUTF8StringEncoding];
        NSString *versionTxt = @"12345\n";
        NSData *versionData = [versionTxt dataUsingEncoding:NSUTF8StringEncoding];
        NSString *manifest = [NSString stringWithFormat:
            @"{\"format\":\"dstpack\",\"version\":1,\"build\":\"12345\","
            "\"file_count\":8,\"files\":["
            "{\"path\":\"anim/a.bin\",\"size\":%lu,\"sha256\":\"%@\"},"
            "{\"path\":\"images/b.bin\",\"size\":%lu,\"sha256\":\"%@\"},"
            "{\"path\":\"version.txt\",\"size\":%lu,\"sha256\":\"%@\"},"
            "{\"path\":\"databundles/scripts.zip\",\"size\":%lu,"
            "\"sha256\":\"%@\"},"
            "{\"path\":\"databundles/fonts.zip\",\"size\":%lu,"
            "\"sha256\":\"%@\"},"
            "{\"path\":\"databundles/shaders.zip\",\"size\":%lu,"
            "\"sha256\":\"%@\"},"
            "{\"path\":\"levels/tiles/cave.tex\",\"size\":%lu,"
            "\"sha256\":\"%@\"},"
            "{\"path\":\"sound/dontstarve.fev\",\"size\":%lu,"
            "\"sha256\":\"%@\"}]}",
            (unsigned long)a.length, Sha256Hex(a),
            (unsigned long)b.length, Sha256Hex(b),
            (unsigned long)versionData.length, Sha256Hex(versionData),
            (unsigned long)scripts.length, Sha256Hex(scripts),
            (unsigned long)fonts.length, Sha256Hex(fonts),
            (unsigned long)shaders.length, Sha256Hex(shaders),
            (unsigned long)caveTile.length, Sha256Hex(caveTile),
            (unsigned long)fmodBank.length, Sha256Hex(fmodBank)];
        NSString *summary = nil;
        NSError *error = nil;
        NSDictionary *version;

        for (NSString *dir in @[dataRoot, stateDir]) {
            assert([fm createDirectoryAtPath:dir
                 withIntermediateDirectories:YES
                                  attributes:nil
                                       error:nil]);
        }

        TestEntry entries[] = {
            {"manifest.json", (const unsigned char *)manifest.UTF8String,
             strlen(manifest.UTF8String), false, false},
            {"version.txt", (const unsigned char *)versionTxt.UTF8String,
             strlen(versionTxt.UTF8String), false, false},
            {"anim/a.bin", a.bytes, a.length, false, false},
            {"images/b.bin", b.bytes, b.length, false, false},
            {"databundles/scripts.zip", scripts.bytes, scripts.length,
             false, false},
            {"databundles/fonts.zip", fonts.bytes, fonts.length, false, false},
            {"databundles/shaders.zip", shaders.bytes, shaders.length,
             false, false},
            {"levels/tiles/cave.tex", caveTile.bytes, caveTile.length,
             false, false},
            {"sound/dontstarve.fev", fmodBank.bytes, fmodBank.length,
             false, false},
        };
        NSString *packPath = [root stringByAppendingPathComponent:@"media.dstpack"];
        test_build_zip(packPath.fileSystemRepresentation, entries, 9, false);

        RunImport(packPath, dataRoot, stateDir, &summary, &error);
        AssertNoError(error);
        assert(summary != nil);
        assert([fm fileExistsAtPath:
            [dataRoot stringByAppendingPathComponent:@"anim/a.bin"]]);
        assert([fm fileExistsAtPath:
            [dataRoot stringByAppendingPathComponent:@"images/b.bin"]]);
        assert([fm fileExistsAtPath:
            [dataRoot stringByAppendingPathComponent:
                @"databundles/scripts.zip"]]);
        assert([fm fileExistsAtPath:
            [dataRoot stringByAppendingPathComponent:
                @"databundles/fonts.zip"]]);
        assert(![fm fileExistsAtPath:
            [dataRoot stringByAppendingPathComponent:
                @"databundles/shaders.zip"]]);
        assert([fm fileExistsAtPath:
            [dataRoot stringByAppendingPathComponent:
                @"levels/tiles/cave.tex"]]);
        assert([fm fileExistsAtPath:
            [dataRoot stringByAppendingPathComponent:
                @"sound/dontstarve.fev"]]);
        assert(![fm fileExistsAtPath:
            [dataRoot stringByAppendingPathComponent:@"manifest.json"]]);
        assert([[NSData dataWithContentsOfFile:
            [dataRoot stringByAppendingPathComponent:@"anim/a.bin"]]
            isEqualToData:a]);

        version = ReadVersionState(stateDir);
        assert([version[@"pc_version"] isEqualToString:@"12345"]);
        assert([version[@"pack_name"] isEqualToString:@"media.dstpack"]);
        // The whole-file hash was dropped; the field records the pack name.
        assert([version[@"pack_sha256"] length] > 0);
        assert([version[@"updated_at"] length] == 20);

        TestEntry evilEntries[] = {
            {"../evil.txt", a.bytes, a.length, false, false},
        };
        NSString *evilPack = [root stringByAppendingPathComponent:@"evil.dstpack"];
        test_build_zip(evilPack.fileSystemRepresentation, evilEntries, 1, false);
        summary = nil;
        RunImport(evilPack, dataRoot, stateDir, &summary, &error);
        assert(error != nil);
        assert(![fm fileExistsAtPath:
            [root stringByAppendingPathComponent:@"evil.txt"]]);
        assert([fm fileExistsAtPath:
            [dataRoot stringByAppendingPathComponent:@"anim/a.bin"]]);

        TestEntry plainEntries[] = {
            {"version.txt", (const unsigned char *)versionTxt.UTF8String,
             strlen(versionTxt.UTF8String), false, false},
            {"images/c.bin", b.bytes, b.length, false, false},
        };
        NSString *plainPack = [root stringByAppendingPathComponent:@"plain.zip"];
        test_build_zip(plainPack.fileSystemRepresentation, plainEntries, 2, false);
        RunImport(plainPack, dataRoot, stateDir, &summary, &error);
        AssertNoError(error);
        assert([fm fileExistsAtPath:
            [dataRoot stringByAppendingPathComponent:@"images/c.bin"]]);
        version = ReadVersionState(stateDir);
        assert([version[@"pc_version"] isEqualToString:@"12345"]);

        NSURL *engineRoot = [DSTMPackImporter
            launcherDataRootWithDocumentsPath:@"/tmp/docs"];
        assert([engineRoot.path hasSuffix:@"/data"]);

        printf("pack importer tests passed\n");
    }
    return 0;
}
