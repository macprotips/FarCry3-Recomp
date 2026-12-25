# Far Cry 3 for macOS

A native Apple Silicon port of Far Cry 3 (PC, 2012). The game's x86 code is statically recompiled to arm64 with
[Recomp-Framework](https://github.com/NightSightProductions/Recomp-Framework) ([with this port's runtime
changes](https://github.com/macprotips/Recomp-Framework)), and Direct3D 9 runs on Metal. No
emulator or translation layer at run time.

This repository holds no game code or data. You build the app from your own copy of the game.

## Status

The single-player campaign runs. Multiplayer and co-op are not supported.

## Requirements

- A Mac with Apple Silicon
- Xcode Command Line Tools: `xcode-select --install`
- Far Cry 3 from Steam, PC release (build 13146413). The build checks your files against it.

## Installing

Download **Far Cry 3 Setup** from Releases and open it. It finds the game in your Steam libraries (or asks for the
folder), builds the Mac version from your copy and puts `FarCry3.app` in Applications. It takes about 25 minutes and
needs nothing from the internet. The setup app isn't notarized: the first time macOS blocks it, open System Settings >
Privacy & Security and click Open Anyway.

## Building from source

```sh
git clone https://github.com/macprotips/FarCry3-Recomp.git
cd FarCry3-Recomp
git clone https://github.com/macprotips/Recomp-Framework.git framework
scripts/build.sh
```

`build.sh` finds the game in your Steam libraries, or takes its folder as an argument:

```sh
scripts/build.sh "/path/to/Far Cry 3"
```

The app ends up in `build/FarCry3.app`.

## Playing

The first launch compiles shaders for your Mac, which takes a minute or two. The game then starts at your display's
resolution on the High preset; everything can be changed in Options.

Saves and settings are kept in `~/Library/Application Support/farcry3-recomp`.

Frames are paced to 60 fps. For a different rate, launch from Terminal with `RT_FPS` (`0` removes the limit):

```sh
RT_FPS=120 build/FarCry3.app/Contents/MacOS/FarCry3
```

## Reporting bugs

Open an issue with:

- what happened and where in the game
- `~/Library/Logs/FarCry3-recomp.log` (earlier runs are kept as `.prev.log`, `.prev2.log`, ...)
- for a crash, the latest `FarCry3-*.ips` from `~/Library/Logs/DiagnosticReports`
- your Mac model and macOS version

For graphics problems, it helps to know whether the older render path behaves differently:

```sh
RT_METAL_THREAD=0 build/FarCry3.app/Contents/MacOS/FarCry3
```

## Repository layout

| Path | Contents |
|---|---|
| `src/` | Game-specific runtime settings, startup checks, Uplay stand-in |
| `mod_patches.txt` | Fixes applied to the recompiled code |
| `scripts/` | Build script |
| `setup/` | The setup app; `setup/make-setup.sh` builds it with this source packed inside |
| `tests/` | Checks to run before a release (`make check`) |
| `Makefile` | Project settings; build rules come from `framework/win32/win32.mk` |
