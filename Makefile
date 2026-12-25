# Far Cry 3 on Recomp-Framework. scripts/build.sh runs all of it.
#   make gen           translate the game to C (gen/, modgen/)
#   make -j8 build     build/FarCry3
#   make package       build/FarCry3.app
#   make check         the checks to pass before a release
#   make runtime       compile the runtime and src/ only; needs no game files
FW        = framework
BUILD     = build
GAME_EXE  = orig.exe
APP_NAME  = FarCry3
APP_DISPLAY = FarCry3
BUNDLE_ID = com.example.farcry3-recomp
GAME_SRC  = src/game.c src/uplay.c
D3D9_BACKEND = metal
# the videos are Bink
WMV = 0

# farcry3.exe is a launcher; the engine is FC3.dll. The other two are rebased above its image (0x10000000-0x12DF3000).
# Dependencies first.
MODULE_DIR = gamebin
MODULES    = binkw32.dll@0x13000000 systemdetection.dll@0x13100000 FC3.dll@0x10000000
MOD_PATCHES = mod_patches.txt
# for the jump tables in its CRT's memcpy
MOD_DISCOVER2 = systemdetection.dll
include $(FW)/win32/win32.mk

# The DLLs this build is made from, which src/game.c compares with the player's at startup
GAME_HASHES = $(shell cd $(MODULE_DIR) 2>/dev/null && shasum -a 256 FC3.dll binkw32.dll systemdetection.dll | \
    awk '{ printf "{\"%s\", \"%s\"}, ", $$2, $$1 }')
$(BUILD)/game/src/game.o: CFLAGS += '-DGAME_HASHES=$(GAME_HASHES)'
$(BUILD)/game/src/game.o: $(wildcard $(MODULE_DIR)/FC3.dll $(MODULE_DIR)/binkw32.dll $(MODULE_DIR)/systemdetection.dll)

build: boot
package: app
check:
	tests/check.sh
.PHONY: build package check
