// Far Cry 3 on Recomp-Framework: finds the player's copy, checks it, and starts it with the game's runtime settings.
//
// Usage: FarCry3 [game folder | farcry3.exe] [game options, such as -skipintro]
#include "rt32.h"
#include <strings.h>
#include <sys/stat.h>
#include <unistd.h>
#include <CommonCrypto/CommonDigest.h>
#include "host/dialog.h"
#include "host/screen.h"

void mtlr_init(void);   // must run before rt_init
void rt_init(const char *image_path);
void rt_run(void);
extern char rt_cmdline[1024];

// ---- finding the game ----

static int is_file(const char *path) {
    struct stat st;
    return stat(path, &st) == 0 && S_ISREG(st.st_mode);
}

// Sets rt_game_dir from the install folder, its bin folder or farcry3.exe itself; 0 if the game isn't there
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

// The folder chosen last time, here or in Far Cry 3 Setup
static void saved_dir_path(char *path, size_t size) {
    snprintf(path, size, "%s/game folder.txt", rt_data_dir);
}

static void save_game_dir(void) {
    char path[1200];
    saved_dir_path(path, sizeof path);
    FILE *file = fopen(path, "w");
    if (!file)
        return;
    fprintf(file, "%s\n", rt_game_dir);
    fclose(file);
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

// The default Steam library, then those listed in libraryfolders.vdf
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

static int ask_for_game_dir(void) {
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
    int found = 0;
    while (!found) {
        char *chosen = host_alert(&alert) == 0 ? host_choose_folder("Choose the Far Cry 3 folder", "Choose", 1) : NULL;
        if (!chosen)
            return 0;
        found = take_game_dir(chosen);
        free(chosen);
    }
    save_game_dir();
    return 1;
}

static int find_game_dir(int argc, char **argv, const char *home) {
    for (int i = 1; i < argc; i++)
        if (argv[i][0] != '-' && take_game_dir(argv[i]))
            return 1;
    const char *from_environment = getenv("FARCRY3_GAME_DIR");
    return (from_environment && take_game_dir(from_environment)) || take_saved_dir() || take_steam_dir(home) ||
           ask_for_game_dir();
}

// ---- checking it ----

static int stop(const char *title, const char *text) {
    fprintf(stderr, "FarCry3: %s %s\n", title, text);
    HostAlert alert = { .style = HOST_ALERT_CRITICAL, .title = title, .text = text, .bring_to_front = 1 };
    host_alert(&alert);
    return 0;
}

static int has_sha256(const char *path, const char *expected) {
    static unsigned char buffer[1 << 20];
    FILE *file = fopen(path, "rb");
    if (!file)
        return 0;
    CC_SHA256_CTX context;
    CC_SHA256_Init(&context);
    size_t got;
    while ((got = fread(buffer, 1, sizeof buffer, file)) > 0)
        CC_SHA256_Update(&context, buffer, (CC_LONG)got);
    fclose(file);
    unsigned char digest[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256_Final(digest, &context);
    char hex[2 * CC_SHA256_DIGEST_LENGTH + 1];
    for (int i = 0; i < CC_SHA256_DIGEST_LENGTH; i++)
        snprintf(hex + 2 * i, 3, "%02x", digest[i]);
    return !strcmp(hex, expected);
}

// The game data must be there, and the DLLs must be the ones this app was built from (hashed by the Makefile): their
// data is read from the game folder, but their code is compiled in
#ifndef GAME_HASHES
#define GAME_HASHES
#endif
static int check_game_files(void) {
    static const struct { const char *name, *sha256; } dlls[] = { GAME_HASHES { 0 } };
    char path[1200];
    snprintf(path, sizeof path, "%s/../data_win32/common.fat", rt_game_dir);
    if (!is_file(path))
        return stop("Far Cry 3's game data is missing.",
                    "data_win32 wasn't found next to the bin folder. In Steam, right-click Far Cry 3 > Properties > "
                    "Installed Files > Verify integrity of game files, then start this app again.");
    for (size_t i = 0; dlls[i].name; i++) {
        snprintf(path, sizeof path, "%s/%s", rt_game_dir, dlls[i].name);
        if (has_sha256(path, dlls[i].sha256))
            continue;
        char text[600];
        snprintf(text, sizeof text,
                 "%s has changed since this app was built. Run Far Cry 3 Setup again, or scripts/build.sh if you "
                 "built it from source.",
                 dlls[i].name);
        return stop("This copy of Far Cry 3 doesn't match.", text);
    }
    return 1;
}

// ---- starting it ----

// First run only: the display's size in points and the High preset. The game's own hardware check needs WMI and would
// settle on 800x600 at the lowest preset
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

static const RtGame32 far_cry_3 = {
    .name = "FarCry3",
    .exe = "farcry3.exe",
    .win_dir = "C:\\Games\\FarCry3\\bin",
    .docs_dir = "C:\\Users\\Player\\Documents",
    .image = "orig.exe",
    .steam_app_id = 220240,
    .features = RT_F_SYSTEM_DLL_HANDLES      // systemdetection.dll calls GetModuleHandle("KERNEL32.DLL")
                | RT_F_PATH_ABOVE_WINDIR     // the data is in bin\..\data_win32
                | RT_F_NO_DEACTIVATE         // keep playing behind other apps
                | RT_F_MOUSE_GRAB            // mouse look
                | RT_F_THREAD_QOS            // a frame is a chain of worker jobs: run them ahead of other apps
                | RT_F_NO_APP_NAP,
    .features2 = RT_F2_XAUDIO27              // created through COM
                 | RT_F2_MODULES_ON_LOAD     // systemdetection.dll is loaded at run time
                 | RT_F2_DXDIAG              // systemdetection.dll reads the DxDiag tree
                 | RT_F2_GL_STRINGS          // and the OpenGL driver strings
                 | RT_F2_MMDEVICE            // the sound engine opens the default endpoint's session
                 | RT_F2_XAPO                // and runs its reverb and dialogue as XAudio2 effects
                 | RT_F2_DINPUT_MOUSE_BUFFER // the mouse is read through GetDeviceData
                 | RT_F2_DRAG_MOTION         // look around with any button held
                 | RT_F2_FRAME_PACING        // steady 60: the game presents without vsync
                 | RT_F2_METAL_THREAD,       // encode draws on a thread of their own
};

int main(int argc, char **argv) {
    const char *home = getenv("HOME");
    rt_verbose = getenv("RT_VERBOSE") != NULL;
    rt_log_to_file("FarCry3-recomp");   // ~/Library/Logs/FarCry3-recomp.log, unless started from a terminal
    snprintf(rt_data_dir, sizeof rt_data_dir, "%s/Library/Application Support/farcry3-recomp", home);
    mkdir(rt_data_dir, 0755);
    if (!find_game_dir(argc, argv, home) || !check_game_files())
        return 1;
    seed_profile();

    rt_game = far_cry_3;
    snprintf(rt_cmdline, sizeof rt_cmdline, "\"%s\\%s\"", rt_game.win_dir, rt_game.exe);
    for (int i = 1; i < argc; i++)
        if (argv[i][0] == '-')
            snprintf(rt_cmdline + strlen(rt_cmdline), sizeof rt_cmdline - strlen(rt_cmdline), " %s", argv[i]);
    if (chdir(rt_game_dir)) {
        perror("chdir");
        return 1;
    }
    mtlr_init();
    rt_init(NULL);
    rt_run();
    return 0;
}
