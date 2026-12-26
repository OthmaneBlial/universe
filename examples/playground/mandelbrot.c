/* One source, five foreign binaries: the picture on the project site. Fixed point, no libc. */
#if defined(_WIN32)
#define SYSTEM "Windows"
typedef void *HANDLE;
__declspec(dllimport) HANDLE GetStdHandle(unsigned long);
__declspec(dllimport) int WriteFile(HANDLE, const void *, unsigned long, unsigned long *, void *);
__declspec(dllimport) void ExitProcess(unsigned long);
static void put(const char *text, long size) { unsigned long done; WriteFile(GetStdHandle((unsigned long)-11), text, (unsigned long)size, &done, 0); }
#elif defined(__APPLE__)
#define SYSTEM "macOS"
#include "../macos-guest.h"
static void put(const char *text, long size) { sys(4, 1, (long)text, size, 0, 0, 0); }
#else
#define SYSTEM "Linux"
#include "../guest.h"
static void put(const char *text, long size) { sys(NR_write, 1, (long)text, size, 0, 0, 0); }
#endif
#if defined(__x86_64__)
#define CPU "x86-64"
#elif defined(__aarch64__)
#define CPU "ARM64"
#else
#define CPU "RISC-V"
#endif
enum { COLUMNS = 76, ROWS = 22, LIMIT = 96, SHIFT = 28 };
/* Night blue through amber to cream; the last entry is for points inside the set. */
static const unsigned char palette[][3] = {{27, 36, 46}, {31, 46, 60}, {36, 60, 78}, {43, 78, 99}, {53, 100, 122}, {70, 126, 145}, {99, 153, 163}, {143, 180, 173}, {193, 200, 166}, {236, 209, 134}, {246, 190, 84}, {240, 158, 52}, {222, 119, 40}, {190, 78, 36}, {146, 48, 34}, {98, 34, 32}, {58, 29, 34}, {13, 16, 20}};
enum { INSIDE = sizeof palette / sizeof *palette - 1 };

static char line[COLUMNS * 48];
static long used;
static void add(const char *text) { while (*text) line[used++] = *text++; }
static void number(unsigned long long value) {
    char digits[20]; int n = 0;
    do digits[n++] = (char)('0' + value % 10); while (value /= 10);
    while (n) line[used++] = digits[--n];
}
static void flush(void) { put(line, used); used = 0; }

static int color(int column, int row, unsigned long long *work) {
    long long cx = (long long)column * (3LL << SHIFT) / COLUMNS - (9LL << SHIFT) / 4;
    long long cy = (long long)row * (5LL << SHIFT) / 2 / (ROWS * 2) - (5LL << SHIFT) / 4;
    long long x = 0, y = 0; int n = 0;
    for (; n < LIMIT; n++) {
        long long xx = x * x >> SHIFT, yy = y * y >> SHIFT;
        if (xx + yy > 4LL << SHIFT) break;
        y = (x * y >> (SHIFT - 1)) + cy;
        x = xx - yy + cx;
    }
    *work += (unsigned long long)n;
    return n == LIMIT ? INSIDE : n % INSIDE;
}
static void paint(const char *escape, int entry) {
    add(escape);
    for (int n = 0; n < 3; n++) { number(palette[entry][n]); line[used++] = n < 2 ? ';' : 'm'; }
}
static void draw(void) {
    unsigned long long work = 0;
    add(CPU " machine code, built for " SYSTEM ".\n\n"); flush();
    for (int row = 0; row < ROWS; row++) {
        int above = -1, below = -1;
        for (int column = 0; column < COLUMNS; column++) {
            int top = color(column, row * 2, &work), bottom = color(column, row * 2 + 1, &work);
            if (top != above) { paint("\x1b[38;2;", top); above = top; }
            if (bottom != below) { paint("\x1b[48;2;", bottom); below = bottom; }
            add("\xe2\x96\x80"); /* Upper half block: two pixels per character. */
        }
        add("\x1b[0m\n"); flush();
    }
    add("\n"); number(work); add(" Mandelbrot steps, computed by foreign machine code.\n"); flush();
}
#if defined(_WIN32)
void mainCRTStartup(void) { draw(); ExitProcess(0); }
#else
long guest_main(long *stack) { (void)stack; draw(); return 0; }
#endif
