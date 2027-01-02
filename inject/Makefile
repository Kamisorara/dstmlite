# Build pipeline for the iOS side of dstmlite.
#
# Requires macOS + Xcode. Every step operates on a working copy; the source
# IPA and its contents are never modified.
#
# Usage:
#   make prepare IPA=/path/to/YourCopy.ipa
#   make thin
#   make declare
#   make dylibs
#   make inject
#   make sign IDENTITY="Apple Development: Name (TEAMID)"
#
# or all at once:
#   make all IPA=/path/to/YourCopy.ipa IDENTITY="Apple Development: ..."

IPA          ?=
WORK         ?= build
APP          ?= $(WORK)/Payload/dontstarvetogether.app
SDK          ?= $(shell xcrun --sdk iphoneos --show-sdk-path)
TARGET       ?= arm64-apple-ios15.0
IDENTITY     ?= -
ENGINE       ?= 2.3.3
LAUNCHER     ?= $(WORK)/libdstmlauncher.dylib
CHANGMODS    ?= $(WORK)/ChangMods.dylib
CHANGMODS_TEST ?= $(WORK)/changmods_test
LAUNCHER_SRCS := libdstmlauncher/dstm_launcher.m \
                 libdstmlauncher/dstm_pack_importer.m \
                 libdstmlauncher/dstm_zip.c

.DEFAULT_GOAL := all
.PHONY: all prepare thin declare dylibs inject sign test clean

all: prepare thin declare dylibs inject sign

prepare:
	@test -n "$(IPA)" || { echo "set IPA=/path/to/YourCopy.ipa"; exit 1; }
	dstmlite engine verify-ipa "$(IPA)" --baseline "$(ENGINE)"
	@rm -rf "$(WORK)"
	@mkdir -p "$(WORK)"
	unzip -q "$(IPA)" -d "$(WORK)"
	@test -d "$(APP)" || { echo "no .app found in IPA"; exit 1; }
	@echo "prepared $(APP)"

thin:
	@test -d "$(APP)" || { echo "run 'make prepare IPA=...' first"; exit 1; }
	dstmlite engine thin "$(APP)"
	@echo "thinned $(APP)/data to platform-owned files"

declare:
	@test -d "$(APP)" || { echo "run 'make prepare IPA=...' first"; exit 1; }
	dstmlite engine declare-dstpack "$(APP)"
	@echo "declared dstpack document type in $(APP)/Info.plist"

$(LAUNCHER): $(LAUNCHER_SRCS) libdstmlauncher/dstm_launcher.h \
             libdstmlauncher/dstm_pack_importer.h libdstmlauncher/dstm_zip.h
	@mkdir -p $(WORK)
	xcrun clang -target $(TARGET) -isysroot $(SDK) \
		-fobjc-arc -fvisibility=hidden -dynamiclib \
		-Wl,-install_name,@executable_path/libdstmlauncher.dylib \
		-framework Foundation -framework UIKit \
		-framework UniformTypeIdentifiers -lz \
		-o $@ $(LAUNCHER_SRCS)

$(CHANGMODS): changmods/changmods.c libdstmlauncher/dstm_zip.c \
             libdstmlauncher/dstm_zip.h
	@mkdir -p $(WORK)
	xcrun clang -target $(TARGET) -isysroot $(SDK) \
		-Ilibdstmlauncher \
		-fvisibility=hidden -dynamiclib \
		-Wl,-install_name,@executable_path/ChangMods.dylib \
		-framework CoreFoundation \
		-lz \
		-o $@ changmods/changmods.c libdstmlauncher/dstm_zip.c

dylibs: $(LAUNCHER) $(CHANGMODS)

$(CHANGMODS_TEST): tests/changmods_test.c changmods/changmods.c \
                   libdstmlauncher/dstm_zip.c
	@mkdir -p $(WORK)
	xcrun clang -Wall -Wextra -Werror \
		-Ilibdstmlauncher \
		-framework CoreFoundation -framework Foundation \
		-lz \
		-o $@ tests/changmods_test.c changmods/changmods.c \
			libdstmlauncher/dstm_zip.c

$(WORK)/dstm_zip_test: tests/dstm_zip_test.c libdstmlauncher/dstm_zip.c
	@mkdir -p $(WORK)
	xcrun clang -Wall -Wextra -Werror \
		-o $@ $^ -lz

$(WORK)/dstm_pack_importer_test: tests/dstm_pack_importer_test.m \
		libdstmlauncher/dstm_pack_importer.m libdstmlauncher/dstm_zip.c
	@mkdir -p $(WORK)
	xcrun clang -fobjc-arc -Wall -Wextra -Werror \
		-o $@ $^ -framework Foundation -lz

test: $(CHANGMODS_TEST) $(WORK)/dstm_zip_test $(WORK)/dstm_pack_importer_test
	./$(CHANGMODS_TEST)
	./$(WORK)/dstm_zip_test
	./$(WORK)/dstm_pack_importer_test

inject: dylibs
	@test -d "$(APP)" || { echo "run 'make prepare IPA=...' first"; exit 1; }
	cp "$(LAUNCHER)" "$(APP)/libdstmlauncher.dylib"
	cp "$(CHANGMODS)" "$(APP)/ChangMods.dylib"
	dstmlite macho inject "$(APP)/dontstarvetogether" \
		--dylib @executable_path/libdstmlauncher.dylib
	dstmlite macho inject "$(APP)/dontstarvetogether" \
		--dylib @executable_path/ChangMods.dylib
	@echo "injected launcher and path redirect dylibs"

sign:
	@test -d "$(APP)" || { echo "nothing to sign"; exit 1; }
	@echo "re-signing every nested bundle with $(IDENTITY)"
	@find "$(APP)" -type d -name "*.appex" -o -type d -name "*.framework" | while read -r bundle; do \
		codesign --force --sign "$(IDENTITY)" "$$bundle"; \
	done
	codesign --force --sign "$(IDENTITY)" "$(APP)"
	codesign --verify --deep --strict "$(APP)"

clean:
	rm -rf "$(WORK)"
