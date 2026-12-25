// Offline stand-in for the Uplay R1 API (upc_r1_loader.dll). Saves are local files; achievements are only logged.
// Signatures and return values follow FC3.dll's call sites. Overlapped operations complete at once.
#include "rt32.h"
#include <dirent.h>
#include <errno.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

// UPLAY_Overlapped, which the game only reads through the functions below: { user data, completed, result }
#define OV_COMPLETED 4
#define OV_RESULT 8
#define UPLAY_OK 0

static void complete(uint32_t overlapped, uint32_t result) {
    if (overlapped) {
        wr32(overlapped + OV_COMPLETED, 1);
        wr32(overlapped + OV_RESULT, result);
    }
}

// { count, items * }
static uint32_t empty_list(void) {
    uint32_t list = gmalloc(8);
    wr32(list, 0);
    wr32(list + 4, 0);
    return list;
}

CSHIM(upc_r1_loader_UPLAY_Start) {
    rt_log("[uplay] UPLAY_Start(%u, 0x%x): offline stand-in", ARG(0), ARG(1));
    return UPLAY_OK;
}

CSHIM(upc_r1_loader_UPLAY_Update) {   // 0 would make the game exit
    return 1;
}

CSHIM(upc_r1_loader_UPLAY_GetNextEvent) {   // no events
    return 0;
}

CSHIM(upc_r1_loader_UPLAY_Quit) {
    return 1;
}

CSHIM(upc_r1_loader_UPLAY_GetLastError) {   // (char **error)
    if (ARG(0))
        wr32(ARG(0), 0);
    return 0;
}

CSHIM(upc_r1_loader_UPLAY_HasOverlappedOperationCompleted) {
    return ARG(0) ? rd32(ARG(0) + OV_COMPLETED) : 1;
}

CSHIM(upc_r1_loader_UPLAY_GetOverlappedOperationResult) {   // (overlapped, int *result)
    if (!ARG(0) || !rd32(ARG(0) + OV_COMPLETED))
        return 0;
    if (ARG(1))
        wr32(ARG(1), rd32(ARG(0) + OV_RESULT));
    return 1;
}

// ---- user ----
CSHIM(upc_r1_loader_UPLAY_USER_GetNameUtf8) {
    static uint32_t name;
    if (!name)
        name = gstrdup("Player");
    return name;
}

CSHIM(upc_r1_loader_UPLAY_USER_GetAccountIdUtf8) {
    static uint32_t id;
    if (!id)
        id = gstrdup("00000000-0000-0000-0000-000000000000");
    return id;
}

// ---- products, rewards, achievements ----
CSHIM(upc_r1_loader_UPLAY_PRODUCT_GetProductList) {   // (0, list **, overlapped)
    if (ARG(1))
        wr32(ARG(1), empty_list());
    complete(ARG(2), UPLAY_OK);
    return 1;
}

CSHIM(upc_r1_loader_UPLAY_PRODUCT_ReleaseProductList) {
    return 1;
}

CSHIM(upc_r1_loader_UPLAY_WIN_ReleaseRewardList) {
    return 1;
}

CSHIM(upc_r1_loader_UPLAY_ACH_EarnAchievement) {   // (id, overlapped)
    rt_log("[uplay] achievement %u", ARG(0));
    complete(ARG(1), UPLAY_OK);
    return 1;
}

// ---- saves ----
// saves/<slot>.sav and <slot>.name in the data folder. Write goes to a temporary file, so the game hears about a full
// disk, and Close puts it in place: a crash or an error while saving keeps the previous save.
#define MAX_OPEN 8
typedef struct {
    int used;
    uint32_t slot;
    FILE *file;   // the temporary file, once written to
    char name[256];
    int named;
} SaveHandle;
static SaveHandle open_saves[MAX_OPEN];

static void save_path(char *out, size_t n, uint32_t slot, const char *extension) {
    snprintf(out, n, "%s/saves", rt_data_dir);
    mkdir(out, 0755);
    snprintf(out, n, "%s/saves/%u.%s", rt_data_dir, slot, extension);
}

static int write_synced(FILE *file, const void *data, size_t size) {
    return file && fwrite(data, 1, size, file) == size && fflush(file) == 0 && fsync(fileno(file)) == 0;
}

// <slot>.<extension>.tmp takes the place of <slot>.<extension>
static void replace(uint32_t slot, const char *extension) {
    char temp[1200], path[1200];
    save_path(path, sizeof path, slot, extension);
    snprintf(temp, sizeof temp, "%s.tmp", path);
    if (rename(temp, path) == 0)
        rt_log("[uplay] saved %u.%s", slot, extension);
    else
        rt_log("[uplay] saving %u.%s failed: %s", slot, extension, strerror(errno));
}

static SaveHandle *handle_of(uint32_t handle) {
    return handle >= 1 && handle <= MAX_OPEN && open_saves[handle - 1].used ? &open_saves[handle - 1] : NULL;
}

CSHIM(upc_r1_loader_UPLAY_SAVE_GetSavegames) {   // ({ count, game ** } **, overlapped); game: { id, name, size }
    char dir_path[1100];
    save_path(dir_path, sizeof dir_path, 0, "sav");
    *strrchr(dir_path, '/') = 0;
    uint32_t ids[64], count = 0;
    DIR *dir = opendir(dir_path);
    for (struct dirent *entry; dir && (entry = readdir(dir)) && count < 64;) {
        char *end;
        unsigned long id = strtoul(entry->d_name, &end, 10);
        if (end != entry->d_name && !strcmp(end, ".sav"))
            ids[count++] = (uint32_t)id;
    }
    if (dir)
        closedir(dir);
    uint32_t list = gmalloc(8), items = gmalloc(4 * (count ? count : 1));
    wr32(list, count);
    wr32(list + 4, items);
    for (uint32_t i = 0; i < count; i++) {
        char path[1200], name[256] = "";
        struct stat st = {0};
        save_path(path, sizeof path, ids[i], "sav");
        stat(path, &st);
        save_path(path, sizeof path, ids[i], "name");
        FILE *file = fopen(path, "rb");
        if (file) {
            name[fread(name, 1, sizeof name - 1, file)] = 0;
            fclose(file);
        }
        uint32_t game = gmalloc(12);
        wr32(game, ids[i]);
        wr32(game + 4, gstrdup(name));
        wr32(game + 8, (uint32_t)st.st_size);
        wr32(items + 4 * i, game);
    }
    if (ARG(0))
        wr32(ARG(0), list);
    complete(ARG(1), UPLAY_OK);
    return 1;
}

CSHIM(upc_r1_loader_UPLAY_SAVE_ReleaseGameList) {   // ponytail: leaks the list, a few small blocks each time
    return 1;
}

CSHIM(upc_r1_loader_UPLAY_SAVE_Open) {   // (slot, mode, int *handle, overlapped)
    int index = 0;
    while (index < MAX_OPEN && open_saves[index].used)
        index++;
    if (index == MAX_OPEN) {
        rt_log("[uplay] save slot %u: too many open saves", ARG(0));
        complete(ARG(3), 1);
        return 1;
    }
    open_saves[index] = (SaveHandle){ .used = 1, .slot = ARG(0) };
    if (ARG(2))
        wr32(ARG(2), (uint32_t)index + 1);
    complete(ARG(3), UPLAY_OK);
    return 1;
}

CSHIM(upc_r1_loader_UPLAY_SAVE_Read) {   // (handle, bytes, offset, char **buffer, uint32 *read, overlapped)
    SaveHandle *save = handle_of(ARG(0));
    uint32_t got = 0;
    if (save && ARG(3)) {
        char path[1200];
        save_path(path, sizeof path, save->slot, "sav");
        FILE *file = fopen(path, "rb");
        if (file) {
            if (fseek(file, ARG(2), SEEK_SET) == 0)
                got = (uint32_t)fread(G2H(rd32(ARG(3))), 1, ARG(1), file);
            fclose(file);
        }
    }
    if (ARG(4))
        wr32(ARG(4), got);
    complete(ARG(5), save ? UPLAY_OK : 1);
    return 1;
}

CSHIM(upc_r1_loader_UPLAY_SAVE_Write) {   // (handle, bytes, char **buffer, overlapped)
    SaveHandle *save = handle_of(ARG(0));
    int ok = 0;
    if (save && ARG(2)) {
        char path[1200];
        save_path(path, sizeof path, save->slot, "sav.tmp");
        if (!save->file)
            save->file = fopen(path, "wb");
        ok = write_synced(save->file, G2H(rd32(ARG(2))), ARG(1));
        static int failed;   // the game tries again several times a second: log it once
        if (ok)
            failed = 0;
        else {   // it doesn't close a save it couldn't write
            if (!failed)
                rt_log("[uplay] saving slot %u failed: %s", save->slot, strerror(errno));
            failed = 1;
            if (save->file)
                fclose(save->file);
            unlink(path);
            memset(save, 0, sizeof *save);
        }
    }
    complete(ARG(3), ok ? UPLAY_OK : 1);
    return 1;
}

CSHIM(upc_r1_loader_UPLAY_SAVE_SetName) {   // (handle, name)
    SaveHandle *save = handle_of(ARG(0));
    if (save && ARG(1)) {
        snprintf(save->name, sizeof save->name, "%s", STR(1));
        save->named = 1;
    }
    return save != NULL;
}

CSHIM(upc_r1_loader_UPLAY_SAVE_Close) {   // (handle)
    SaveHandle *save = handle_of(ARG(0));
    if (!save)
        return 0;
    if (save->file) {
        fclose(save->file);
        replace(save->slot, "sav");
    }
    if (save->named) {
        char path[1200];
        save_path(path, sizeof path, save->slot, "name.tmp");
        FILE *file = fopen(path, "wb");
        int ok = write_synced(file, save->name, strlen(save->name));
        if (file)
            fclose(file);
        if (ok)
            replace(save->slot, "name");
        else
            unlink(path);
    }
    memset(save, 0, sizeof *save);
    return 1;
}

CSHIM(upc_r1_loader_UPLAY_SAVE_Remove) {   // (slot, overlapped)
    char path[1200];
    save_path(path, sizeof path, ARG(0), "sav");
    unlink(path);
    save_path(path, sizeof path, ARG(0), "name");
    unlink(path);
    complete(ARG(1), UPLAY_OK);
    return 1;
}
