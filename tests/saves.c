// The game's save calls (src/uplay.c) through a fake guest stack: saving, loading, and a save that can't be written.
// Usage: saves DATA_FOLDER
#include "../src/uplay.c"
#undef NDEBUG
#include <assert.h>
#include <stdarg.h>
#include <sys/mman.h>

char rt_data_dir[1024];
static uint32_t heap = 0x200000;
static CPU cpu;

void rt_log(const char *format, ...) {
}
uint32_t gmalloc(uint32_t size) {
    uint32_t block = heap;
    heap += (size + 15) & ~15u;
    return block;
}
uint32_t gstrdup(const char *text) {
    uint32_t copy = gmalloc((uint32_t)strlen(text) + 1);
    strcpy(G2H(copy), text);
    return copy;
}

static uint32_t call(void (*function)(CPU *), int count, ...) {
    cpu.esp = 0x100000;
    va_list args;
    va_start(args, count);
    for (int i = 0; i < count; i++)
        wr32(cpu.esp + 4 + 4 * (uint32_t)i, va_arg(args, uint32_t));
    va_end(args);
    function(&cpu);
    return cpu.eax;
}
#define SAVE(name) I_upc_r1_loader_UPLAY_SAVE_##name
enum { HANDLE = 0x110000, POINTER = 0x110010, OVERLAPPED = 0x110020, GOT = 0x110040, BUFFER = 0x120000 };

static uint32_t result(void) {
    assert(rd32(OVERLAPPED + OV_COMPLETED));
    return rd32(OVERLAPPED + OV_RESULT);
}

// Like the game: closes the save only if every write succeeded. Returns the failed write's result
static uint32_t save(uint32_t slot, const char *first, const char *second) {
    const char *parts[] = { first, second };
    call(SAVE(Open), 4, slot, 1, HANDLE, OVERLAPPED);
    assert(result() == UPLAY_OK);
    for (int i = 0; i < 2; i++) {
        strcpy(G2H(BUFFER), parts[i]);
        wr32(POINTER, BUFFER);
        call(SAVE(Write), 4, rd32(HANDLE), (uint32_t)strlen(parts[i]), POINTER, OVERLAPPED);
        if (result() != UPLAY_OK)
            return result();
    }
    call(SAVE(SetName), 2, rd32(HANDLE), BUFFER);
    assert(call(SAVE(Close), 1, rd32(HANDLE)) == 1);
    return UPLAY_OK;
}

static int holds(uint32_t slot, const char *expected) {
    memset(G2H(BUFFER), 0, 100);
    wr32(POINTER, BUFFER);
    call(SAVE(Open), 4, slot, 0, HANDLE, OVERLAPPED);
    call(SAVE(Read), 6, rd32(HANDLE), 99, 0, POINTER, GOT, OVERLAPPED);
    call(SAVE(Close), 1, rd32(HANDLE));
    return rd32(GOT) == strlen(expected) && !strcmp(G2H(BUFFER), expected);
}

int main(int argc, char **argv) {
    assert(argc == 2);
    assert(mmap((void *)GUEST_BASE, 0x1000000, PROT_READ | PROT_WRITE, MAP_ANON | MAP_PRIVATE | MAP_FIXED, -1, 0) !=
           MAP_FAILED);
    snprintf(rt_data_dir, sizeof rt_data_dir, "%s", argv[1]);
    char folder[1200];
    snprintf(folder, sizeof folder, "%s/saves", argv[1]);

    assert(save(1, "first ", "save") == UPLAY_OK && holds(1, "first save"));
    assert(save(1, "second ", "save") == UPLAY_OK && holds(1, "second save"));

    // more failures than there are handles: later saves must still work
    chmod(folder, 0555);
    for (int i = 0; i < 2 * MAX_OPEN; i++)
        assert(save(1, "lost ", "save") != UPLAY_OK);
    assert(holds(1, "second save"));
    chmod(folder, 0755);
    assert(save(1, "third ", "save") == UPLAY_OK && holds(1, "third save"));

    call(SAVE(GetSavegames), 2, POINTER, OVERLAPPED);
    assert(rd32(rd32(POINTER)) == 1);
    call(SAVE(Remove), 2, 1, OVERLAPPED);
    assert(holds(1, ""));
    return 0;
}
