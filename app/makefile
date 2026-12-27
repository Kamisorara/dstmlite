# Builds the standalone launcher into an unsigned .ipa.
#
# The IPA is unsigned on purpose: signing needs a real Apple identity, which
# varies per developer. Sign it afterwards with Sideloadly, AltStore or
# `codesign -f -s <identity>`.
#
# Usage:
#   make            # build dstmlite.ipa
#   make clean

SDK      ?= $(shell xcrun --sdk iphoneos --show-sdk-path)
TARGET   ?= arm64-apple-ios15.0
APP      ?= dstmlite.app
BUNDLE   ?= build/$(APP)
OBJ      ?= build/obj
IPA      ?= build/dstmlite.ipa

SOURCES  := $(wildcard *.m)
OBJECTS  := $(patsubst %.m,$(OBJ)/%.o,$(SOURCES))

CFLAGS   := -target $(TARGET) -isysroot $(SDK) -fobjc-arc -O2
LDFLAGS  := -target $(TARGET) -isysroot $(SDK) -fobjc-arc
LIBS     := -framework UIKit -framework Foundation \
            -framework UniformTypeIdentifiers -framework Security -lz

.DEFAULT_GOAL := ipa
.PHONY: all ipa clean

all: ipa

$(OBJ)/%.o: %.m
	@mkdir -p $(OBJ)
	xcrun clang $(CFLAGS) -c $< -o $@

$(BUNDLE)/dstmlite: $(OBJECTS)
	@mkdir -p $(BUNDLE)
	xcrun clang $(LDFLAGS) $(OBJECTS) $(LIBS) -o $@

$(BUNDLE)/Info.plist: Info.plist
	@mkdir -p $(BUNDLE)
	cp Info.plist $@

ipa: $(BUNDLE)/dstmlite $(BUNDLE)/Info.plist
	@rm -rf build/Payload
	@mkdir -p build/Payload
	cp -R $(BUNDLE) build/Payload/
	cd build && zip -qry dstmlite.ipa Payload
	@echo "built $(IPA)"
	@file $(BUNDLE)/dstmlite

clean:
	@rm -rf build
