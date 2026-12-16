# FarCry3 on Recomp-Framework (framework/, target win32): a 32-bit Windows game recompiled to native arm64 macOS.
#   make gen           translate orig.exe -> gen/*.c
#   make -j8 build     build build/FarCry3
#   make package       build/FarCry3.app
#   make runtime       compile the framework's runtime and src/ without the game (a quick check)
FW        = framework
BUILD     = build
GAME_EXE  = orig.exe
APP_NAME  = FarCry3
APP_DISPLAY = FarCry3
BUNDLE_ID = com.example.farcry3-recomp
GAME_SRC  = src/game.c src/uplay.c
NATIVE    = native.txt
PATCHES   = patches.txt
# metal: Direct3D 9 on Metal (no Vulkan or DXVK to build or ship); dxvk needs Homebrew LLVM and the Vulkan SDK
D3D9_BACKEND = metal
# The engine lives in FC3.dll (farcry3.exe is a small launcher); Bink plays the videos; FC3.dll LoadLibrary's
# systemdetection.dll (hardware probe for the default settings). The others are relocated above FC3.dll's image
# (0x10000000-0x12DF3000): binkw32 0x13000000-0x13049000, systemdetection 0x13100000-0x1325C000. Dependencies first.
MODULE_DIR = gamebin
MOD_PATCHES = mod_patches.txt
# systemdetection.dll statically links a debug CRT: memcpy/memmove's jump tables need --discover2's table fallbacks
MOD_DISCOVER2 = systemdetection.dll
MODULES    = binkw32.dll@0x13000000 systemdetection.dll@0x13100000 FC3.dll@0x10000000
include $(FW)/win32/win32.mk
# src/game.c refuses to start on DLLs other than the ones translated (they're read at every start): their hashes
GAME_HASHES = $(shell cd $(MODULE_DIR) 2>/dev/null && shasum -a 256 FC3.dll binkw32.dll systemdetection.dll | \
    awk '{ printf "{\"%s\", \"%s\"}, ", $$2, $$1 }')
$(BUILD)/game/src/game.o: CFLAGS += '-DGAME_HASHES=$(GAME_HASHES)'
$(BUILD)/game/src/game.o: $(wildcard $(MODULE_DIR)/FC3.dll $(MODULE_DIR)/binkw32.dll $(MODULE_DIR)/systemdetection.dll)

build: boot
package: app
.PHONY: build package
