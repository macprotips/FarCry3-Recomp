// FarCry3 on Recomp-Framework's win32 target: the game's settings and main() (see framework/win32/runtime/rt32.h).
//
// usage: FarCry3 [game folder | farcry3.exe] [--image orig.exe]
//   game folder: the folder with farcry3.exe, the install folder above it, or farcry3.exe itself (as Steam passes it
//                through NightSight Recomp). Default: FARCRY3_GAME_DIR, the folder chosen last time, any Steam library's
//                steamapps/common/Far Cry 3; else the player is asked for it
//   --image:     the executable to load; by default orig.exe in the app's Resources or next to this binary
#include "rt32.h"
#include <strings.h>
#include <sys/stat.h>
#include <unistd.h>
#include <CommonCrypto/CommonDigest.h>
#include "host/dialog.h"
#include "host/screen.h"

void rt_init(const char *image_path);
void mtlr_init(void);   // mtl_render: Direct3D 9 on Metal (D3D9_BACKEND=metal); must run before rt_init
void rt_run(void);
extern char rt_cmdline[1024];

static int is_file(const char *path) {
    struct stat st;
    return stat(path, &st) == 0 && S_ISREG(st.st_mode);
}

// A game folder: the one with farcry3.exe (bin), given as itself, as the install folder above it, or as the exe.
// Sets rt_game_dir and returns 1 when farcry3.exe is there
static int take_game_dir(const char *path) {
    char dir[1024], exe[1200];
    snprintf(dir, sizeof dir, "%s", path);
    size_t length = strlen(dir);
    if (length > 4 && !strcasecmp(dir + length - 4, ".exe")) {
        char *slash = strrchr(dir, '/');
        if (slash)
            *slash = 0;
    }
    const char *tries[] = { "%s/farcry3.exe", "%s/bin/farcry3.exe" };
    for (int i = 0; i < 2; i++) {
        snprintf(exe, sizeof exe, tries[i], dir);
        if (is_file(exe)) {
            *strrchr(exe, '/') = 0;
            snprintf(rt_game_dir, sizeof rt_game_dir, "%s", exe);
            return 1;
        }
    }
    return 0;
}

// Where the player pointed us last time
static void saved_dir_path(char *path, size_t size) {
    snprintf(path, size, "%s/game folder.txt", rt_data_dir);
}
static int take_saved_dir(void) {
    char path[1200], dir[1024] = "";
    saved_dir_path(path, sizeof path);
    FILE *file = fopen(path, "r");
    if (!file)
        return 0;
    if (fgets(dir, sizeof dir, file))
        dir[strcspn(dir, "\n")] = 0;
    fclose(file);
    return dir[0] && take_game_dir(dir);
}

// Every Steam library (steamapps/libraryfolders.vdf lists them, other drives included)
static int take_steam_dir(const char *home) {
    char path[1200], line[1200], dir[1300];
    snprintf(path, sizeof path, "%s/Library/Application Support/Steam/steamapps/libraryfolders.vdf", home);
    FILE *file = fopen(path, "r");
    snprintf(dir, sizeof dir, "%s/Library/Application Support/Steam/steamapps/common/Far Cry 3", home);
    int found = take_game_dir(dir);
    while (!found && file && fgets(line, sizeof line, file)) {
        char *key = strstr(line, "\"path\"");
        char *open = key ? strchr(key + 6, '"') : NULL;
        char *close = open ? strchr(open + 1, '"') : NULL;
        if (!close)
            continue;
        *close = 0;
        snprintf(dir, sizeof dir, "%s/steamapps/common/Far Cry 3", open + 1);
        found = take_game_dir(dir);
    }
    if (file)
        fclose(file);
    return found;
}

// The DLLs this build was translated from (the Makefile hashes them when it compiles this file). They are read from
// the game folder at every start, so other files would run with code translated from these: refuse them instead
#ifndef GAME_HASHES
#define GAME_HASHES
#endif
static const char *changed_game_file(void) {
    static const struct { const char *name, *sha256; } files[] = { GAME_HASHES { 0 } };
    for (size_t i = 0; files[i].name; i++) {
        char path[1200], hex[2 * CC_SHA256_DIGEST_LENGTH + 1];
        snprintf(path, sizeof path, "%s/%s", rt_game_dir, files[i].name);
        FILE *file = fopen(path, "rb");
        if (!file)
            return files[i].name;
        CC_SHA256_CTX context;
        CC_SHA256_Init(&context);
        static unsigned char buffer[1 << 20];
        size_t got;
        while ((got = fread(buffer, 1, sizeof buffer, file)) > 0)
            CC_SHA256_Update(&context, buffer, (CC_LONG)got);
        fclose(file);
        unsigned char digest[CC_SHA256_DIGEST_LENGTH];
        CC_SHA256_Final(digest, &context);
        for (int k = 0; k < CC_SHA256_DIGEST_LENGTH; k++)
            snprintf(hex + 2 * k, 3, "%02x", digest[k]);
        if (strcmp(hex, files[i].sha256))
            return files[i].name;
    }
    return NULL;
}

// A new player's settings: the game's own hardware check rates a GPU through WMI, which isn't here, so it would start
// at its lowest tier (800x600 4:3, the lowest preset). Before its first run: the main display's size in points
// (fullscreen at the desktop's shape) and the High preset. The game fills in the rest and keeps what the player
// changes in Options.
static void seed_profile(void) {
    char path[1200];
    snprintf(path, sizeof path, "%s/My Games", rt_data_dir);
    mkdir(path, 0755);
    snprintf(path, sizeof path, "%s/My Games/Far Cry 3", rt_data_dir);
    mkdir(path, 0755);
    snprintf(path, sizeof path, "%s/My Games/Far Cry 3/GamerProfile.xml", rt_data_dir);
    if (is_file(path))
        return;
    HostScreen screen;
    int width = 1280, height = 720;
    if (host_screens(&screen, 1) == 1 && screen.backing_scale > 0) {
        width = (int)(screen.backing_width / screen.backing_scale) & ~1;
        height = (int)(screen.backing_height / screen.backing_scale) & ~1;
    }
    FILE *file = fopen(path, "w");
    if (!file)
        return;
    fprintf(file, "<GamerProfile>\n\t<RenderProfile ResolutionX=\"%d\" ResolutionY=\"%d\" Quality=\"high\" "
                  "Fullscreen=\"1\" />\n</GamerProfile>\n", width, height);
    fclose(file);
}
static int stop(const char *title, const char *text) {
    fprintf(stderr, "FarCry3: %s %s\n", title, text);
    HostAlert alert = { .style = HOST_ALERT_CRITICAL, .title = title, .text = text, .bring_to_front = 1 };
    host_alert(&alert);
    return 1;
}

// Finds the game: the command line, FARCRY3_GAME_DIR, the folder chosen last time, the Steam libraries; else asks
// for it (and remembers the answer). 0 when the player gave up
static int find_game_dir(const char *home) {
    const char *from_environment = getenv("FARCRY3_GAME_DIR");
    if (rt_game_dir[0] || (from_environment && take_game_dir(from_environment)) || take_saved_dir() ||
        take_steam_dir(home))
        return 1;
    for (;;) {
        static const char *const buttons[] = { "Choose Folder…", "Quit" };
        HostAlert alert = {
            .style = HOST_ALERT_WARNING,
            .title = "Where is Far Cry 3?",
            .text = "It wasn't found in your Steam libraries. Choose the \"Far Cry 3\" folder (the one with bin and "
                    "data_win32 in it). In Steam you'll find it under Manage > Browse local files.",
            .buttons = buttons,
            .button_count = 2,
            .bring_to_front = 1,
        };
        if (host_alert(&alert) != 0)
            return 0;
        char *chosen = host_choose_folder("Choose the Far Cry 3 folder", "Choose", 1);
        if (!chosen)
            return 0;
        int found = take_game_dir(chosen);
        free(chosen);
        if (found) {
            char path[1200];
            saved_dir_path(path, sizeof path);
            FILE *file = fopen(path, "w");
            if (file) {
                fprintf(file, "%s\n", rt_game_dir);
                fclose(file);
            }
            return 1;
        }
    }
}

int main(int argc, char **argv) {
    const char *home = getenv("HOME");
    const char *image = NULL;
    rt_verbose = getenv("RT_VERBOSE") != NULL;
    for (int i = 1; i < argc; i++) {
        if (!strcmp(argv[i], "--image") && i + 1 < argc)
            image = argv[++i];
        else if (argv[i][0] != '-' && !rt_game_dir[0])
            take_game_dir(argv[i]);
    }
    rt_log_to_file("FarCry3-recomp");   // started from Finder or Steam: ~/Library/Logs/FarCry3-recomp.log
    snprintf(rt_data_dir, sizeof rt_data_dir, "%s/Library/Application Support/farcry3-recomp", home);
    mkdir(rt_data_dir, 0755);
    if (!find_game_dir(home))
        return 1;
    char data[1200];
    snprintf(data, sizeof data, "%s/../data_win32/common.fat", rt_game_dir);
    if (!is_file(data))
        return stop("Far Cry 3's game data is missing.",
                    "data_win32 wasn't found next to the bin folder. In Steam, right-click Far Cry 3 > Properties > "
                    "Installed Files > Verify integrity of game files, then start this app again.");
    const char *changed = changed_game_file();
    if (changed) {
        char text[600];
        snprintf(text, sizeof text,
                 "%s has changed since this app was built. Build the app again (scripts/build.sh) from the game "
                 "files you play with.",
                 changed);
        return stop("This copy of Far Cry 3 doesn't match.", text);
    }

    seed_profile();

    // an --image relative to where we were started (we change to the game folder below)
    char absolute_image[1200];
    if (image && image[0] != '/') {
        char cwd[1024];
        getcwd(cwd, sizeof cwd);
        snprintf(absolute_image, sizeof absolute_image, "%s/%s", cwd, image);
        image = absolute_image;
    }

    rt_game = (RtGame32){
        .name = "FarCry3",
        .exe = "farcry3.exe",
        .win_dir = "C:\\Games\\FarCry3\\bin",   // as installed: the exes in bin\, the data in ..\data_win32
        .docs_dir = "C:\\Users\\Player\\Documents",
        .image = "orig.exe",
        .steam_app_id = 220240,
        .features = RT_F_SYSTEM_DLL_HANDLES   // systemdetection.dll's CRT needs GetModuleHandle("KERNEL32.DLL")
                    | RT_F_PATH_ABOVE_WINDIR    // C:\Games\FarCry3\data_win32 is bin/../data_win32
                    | RT_F_NO_DEACTIVATE        // keeps running (and playing sound) behind other apps
                    | RT_F_MOUSE_GRAB           // its exclusive DirectInput mouse looks around with relative motion
                    | RT_F_THREAD_QOS           // its frame is a chain of jobs on its own worker threads: all of
                                                // them USER_INTERACTIVE, or a busy Mac delays every link (hitches)
                    | RT_F_NO_APP_NAP,          // and no throttling when it isn't the frontmost window
        .features2 = RT_F2_XAUDIO27        // FC3 creates XAudio2 2.7 through COM
                     | RT_F2_MODULES_ON_LOAD    // and LoadLibrary's systemdetection.dll,
                     | RT_F2_DXDIAG             // which reads the DxDiag tree
                     | RT_F2_GL_STRINGS         // and the OpenGL driver's strings;
                     | RT_F2_MMDEVICE           // the sound engine needs the default audio endpoint's session;
                     | RT_F2_DINPUT_MOUSE_BUFFER  // it reads the mouse only through GetDeviceData;
                     | RT_F2_XAPO               // its sound engine is XAudio2 effects (reverb, dialogue)
                     | RT_F2_FRAME_PACING       // it presents with vsync off: steady 60 instead;
                     | RT_F2_METAL_THREAD,      // ~1,600 draws a frame: encoded on a thread of their own, its render
                                                // thread does a fifth less work a frame
    };
    snprintf(rt_cmdline, sizeof rt_cmdline, "\"%s\\%s\"", rt_game.win_dir, rt_game.exe);
    for (int i = 1; i < argc; i++)   // the game's own options (-skipintro, ...) pass through, as Steam's launch options do
        if (argv[i][0] == '-' && strcmp(argv[i], "--image"))
            snprintf(rt_cmdline + strlen(rt_cmdline), sizeof rt_cmdline - strlen(rt_cmdline), " %s", argv[i]);
        else if (!strcmp(argv[i], "--image"))
            i++;
    if (chdir(rt_game_dir)) {
        perror("chdir");
        return 1;
    }
    mtlr_init();
    rt_init(image);
    rt_run();
    return 0;
}
