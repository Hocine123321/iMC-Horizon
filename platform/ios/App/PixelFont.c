#include "PixelFont.h"

#include <stdlib.h>
#include <string.h>

// One pixel of the glyph pictures in font units, and the units in one em: 10 pixels to the em makes the 7-pixel
// capitals 0.7 em high, about the system font's size at the same point size.
enum { PX = 100, EM = 1000, ASCENDER = 950, DESCENDER = -250, MAX_GLYPHS = 4096, OVERLAP = 2 };

typedef struct { int x0, y0, x1, y1; } Rect;   // pixels, y down, x1 and y1 exclusive

typedef struct {
    uint32_t codepoint;
    int ascent, advance, count;
    Rect *rects;
} Glyph;

struct HZPixelFont {
    Glyph glyphs[MAX_GLYPHS];
    int count;
    uint8_t seen[0x10000 / 8];
    int failed;
};

HZPixelFont *HZPixelFontCreate(void) { return calloc(1, sizeof(HZPixelFont)); }

void HZPixelFontDestroy(HZPixelFont *f) {
    if (!f) return;
    for (int i = 0; i < f->count; i++) free(f->glyphs[i].rects);
    free(f);
}

int HZPixelFontCount(const HZPixelFont *f) { return f ? f->count : 0; }

void HZPixelFontAdd(HZPixelFont *f, uint32_t cp, int width, int height, int ascent, int advance, const uint8_t *pixels) {
    if (!f || !pixels || cp == 0 || cp >= 0xFFFF || f->count >= MAX_GLYPHS) return;
    if (width < 1 || width > 32 || height < 1 || height > 32) return;
    if (f->seen[cp / 8] & (1 << (cp % 8))) return;

    // Runs of ink in each row; a run that repeats on the next row grows downwards instead of making a second box.
    Rect rects[32 * 16];
    int n = 0;
    for (int y = 0; y < height; y++) {
        for (int x = 0; x < width;) {
            if (!pixels[y * width + x]) { x++; continue; }
            int end = x;
            while (end < width && pixels[y * width + end]) end++;
            int joined = 0;
            for (int i = 0; i < n; i++) {
                if (rects[i].x0 == x && rects[i].x1 == end && rects[i].y1 == y) { rects[i].y1 = y + 1; joined = 1; break; }
            }
            if (!joined) { Rect r = { x, y, end, y + 1 }; rects[n++] = r; }
            x = end;
        }
    }

    Glyph *g = &f->glyphs[f->count];
    g->codepoint = cp;
    g->ascent = ascent;
    g->advance = advance < 0 ? 0 : advance;
    g->count = n;
    g->rects = NULL;
    if (n) {
        g->rects = malloc((size_t)n * sizeof(Rect));
        if (!g->rects) { f->failed = 1; return; }
        memcpy(g->rects, rects, (size_t)n * sizeof(Rect));
    }
    f->seen[cp / 8] |= (uint8_t)(1 << (cp % 8));
    f->count++;
}

// A growing big-endian byte buffer.
typedef struct { uint8_t *data; size_t len, cap; int failed; } Buf;

static void put(Buf *b, const void *p, size_t n) {
    if (b->failed) return;
    if (b->len + n > b->cap) {
        size_t cap = b->cap ? b->cap * 2 : 1024;
        while (cap < b->len + n) cap *= 2;
        uint8_t *d = realloc(b->data, cap);
        if (!d) { b->failed = 1; return; }
        b->data = d;
        b->cap = cap;
    }
    memcpy(b->data + b->len, p, n);
    b->len += n;
}
static void u8(Buf *b, unsigned v) { uint8_t c = (uint8_t)v; put(b, &c, 1); }
static void u16(Buf *b, unsigned v) { u8(b, v >> 8); u8(b, v); }
static void u32(Buf *b, uint32_t v) { u16(b, v >> 16); u16(b, v & 0xFFFF); }
static void pad4(Buf *b) { while (b->len % 4 && !b->failed) u8(b, 0); }
static void set32(uint8_t *p, uint32_t v) { p[0] = (uint8_t)(v >> 24); p[1] = (uint8_t)(v >> 16); p[2] = (uint8_t)(v >> 8); p[3] = (uint8_t)v; }

static uint32_t checksum(const uint8_t *p, size_t n) {
    uint32_t sum = 0;
    for (size_t i = 0; i < n; i += 4) {
        uint32_t word = 0;
        for (size_t j = 0; j < 4; j++) word = (word << 8) | (i + j < n ? p[i + j] : 0);
        sum += word;
    }
    return sum;
}

static int by_codepoint(const void *a, const void *b) {
    uint32_t x = ((const Glyph *)a)->codepoint, y = ((const Glyph *)b)->codepoint;
    return x < y ? -1 : x > y;
}

typedef struct { int xmin, ymin, xmax, ymax; } Box;

// One simple glyph: each rectangle is a clockwise contour of four points. Empty glyphs take no bytes.
static Box write_glyph(Buf *b, const Glyph *g) {
    Box box = { 0, 0, 0, 0 };
    if (!g->count) return box;
    int *x = malloc((size_t)g->count * 4 * sizeof(int)), *y = malloc((size_t)g->count * 4 * sizeof(int));
    if (!x || !y) { b->failed = 1; free(x); free(y); return box; }
    for (int i = 0; i < g->count; i++) {
        Rect r = g->rects[i];
        int x0 = r.x0 * PX, x1 = r.x1 * PX;
        // A hair of overlap between boxes that touch, so no seam shows where one ends and the next begins.
        int top = (g->ascent - r.y0) * PX + OVERLAP, bottom = (g->ascent - r.y1) * PX - OVERLAP;
        int *px = x + i * 4, *py = y + i * 4;
        px[0] = x0; py[0] = bottom; px[1] = x0; py[1] = top; px[2] = x1; py[2] = top; px[3] = x1; py[3] = bottom;
    }
    int points = g->count * 4;
    box.xmin = box.xmax = x[0];
    box.ymin = box.ymax = y[0];
    for (int i = 1; i < points; i++) {
        if (x[i] < box.xmin) box.xmin = x[i];
        if (x[i] > box.xmax) box.xmax = x[i];
        if (y[i] < box.ymin) box.ymin = y[i];
        if (y[i] > box.ymax) box.ymax = y[i];
    }
    u16(b, (unsigned)g->count);
    u16(b, (unsigned)box.xmin); u16(b, (unsigned)box.ymin); u16(b, (unsigned)box.xmax); u16(b, (unsigned)box.ymax);
    for (int i = 0; i < g->count; i++) u16(b, (unsigned)(i * 4 + 3));
    u16(b, 0);                                       // no instructions
    for (int i = 0; i < points; i++) u8(b, 1);       // on the curve, 16-bit deltas
    for (int i = 0, last = 0; i < points; i++) { u16(b, (unsigned)(x[i] - last)); last = x[i]; }
    for (int i = 0, last = 0; i < points; i++) { u16(b, (unsigned)(y[i] - last)); last = y[i]; }
    free(x);
    free(y);
    return box;
}

static void name_table(Buf *b) {
    static const struct { int id; const char *text; } names[] = {
        { 1, "iMC Minecraft" }, { 2, "Regular" }, { 3, "iMCMinecraft-Regular" }, { 4, "iMC Minecraft Regular" },
        { 5, "Version 1.0" }, { 6, "iMCMinecraft-Regular" },
    };
    const int n = (int)(sizeof(names) / sizeof(names[0]));
    u16(b, 0); u16(b, (unsigned)n); u16(b, (unsigned)(6 + n * 12));
    unsigned offset = 0;
    for (int i = 0; i < n; i++) {
        unsigned size = (unsigned)strlen(names[i].text) * 2;
        u16(b, 3); u16(b, 1); u16(b, 0x409); u16(b, (unsigned)names[i].id); u16(b, size); u16(b, offset);
        offset += size;
    }
    for (int i = 0; i < n; i++) for (const char *c = names[i].text; *c; c++) u16(b, (unsigned char)*c);
}

// Format 4: one segment for each run of consecutive code points (glyph numbers follow the same order).
static void cmap_table(Buf *b, const Glyph *g, int n) {
    int segments = 1;   // the closing 0xFFFF segment
    for (int i = 0; i < n; i++) if (i == 0 || g[i].codepoint != g[i - 1].codepoint + 1) segments++;
    int *first = malloc((size_t)segments * sizeof(int));
    if (!first) { b->failed = 1; return; }
    int s = 0;
    for (int i = 0; i < n; i++) if (i == 0 || g[i].codepoint != g[i - 1].codepoint + 1) first[s++] = i;

    unsigned length = 16 + (unsigned)segments * 8;
    int log = 0;
    while ((2 << log) <= segments) log++;
    u16(b, 0); u16(b, 1); u16(b, 3); u16(b, 1); u32(b, 12);
    u16(b, 4); u16(b, length); u16(b, 0);
    u16(b, (unsigned)segments * 2); u16(b, 2u << log); u16(b, (unsigned)log); u16(b, (unsigned)(segments * 2) - (2u << log));
    for (int i = 0; i < s; i++) u16(b, g[(i + 1 < s ? first[i + 1] : n) - 1].codepoint);
    u16(b, 0xFFFF);
    u16(b, 0);
    for (int i = 0; i < s; i++) u16(b, g[first[i]].codepoint);
    u16(b, 0xFFFF);
    for (int i = 0; i < s; i++) u16(b, (unsigned)(first[i] + 1 - (int)g[first[i]].codepoint) & 0xFFFF);   // +1: glyph 0 is .notdef
    u16(b, 1);
    for (int i = 0; i < segments; i++) u16(b, 0);
    free(first);
}

uint8_t *HZPixelFontBuild(HZPixelFont *f, size_t *length) {
    if (length) *length = 0;
    if (!f || !length || !f->count || f->failed) return NULL;
    qsort(f->glyphs, (size_t)f->count, sizeof(Glyph), by_codepoint);
    const int glyphs = f->count + 1;

    enum { OS2, CMAP, GLYF, HEAD, HHEA, HMTX, LOCA, MAXP, NAME, POST, TABLES };   // in tag order
    static const char *const tags[TABLES] = { "OS/2", "cmap", "glyf", "head", "hhea", "hmtx", "loca", "maxp", "name", "post" };
    Buf t[TABLES];
    memset(t, 0, sizeof(t));

    Box all = { 0, 0, 0, 0 };
    int widest = 0, total = 0, most = 0;
    const int notdef = 500;
    u32(&t[LOCA], 0);
    u32(&t[LOCA], 0);                                // .notdef is empty
    u16(&t[HMTX], notdef); u16(&t[HMTX], 0);
    for (int i = 0; i < f->count; i++) {
        const Glyph *g = &f->glyphs[i];
        Box box = write_glyph(&t[GLYF], g);
        pad4(&t[GLYF]);
        u32(&t[LOCA], (uint32_t)t[GLYF].len);
        int advance = g->advance * PX;
        u16(&t[HMTX], (unsigned)advance); u16(&t[HMTX], (unsigned)box.xmin);
        if (box.xmin < all.xmin) all.xmin = box.xmin;
        if (box.ymin < all.ymin) all.ymin = box.ymin;
        if (box.xmax > all.xmax) all.xmax = box.xmax;
        if (box.ymax > all.ymax) all.ymax = box.ymax;
        if (advance > widest) widest = advance;
        if (g->count > most) most = g->count;
        total += advance;
    }

    Buf *h = &t[HEAD];
    u32(h, 0x00010000); u32(h, 0x00010000); u32(h, 0); u32(h, 0x5F0F3CF5);
    u16(h, 0x000B); u16(h, EM);
    u32(h, 0); u32(h, 0); u32(h, 0); u32(h, 0);      // created, modified
    u16(h, (unsigned)all.xmin); u16(h, (unsigned)all.ymin); u16(h, (unsigned)all.xmax); u16(h, (unsigned)all.ymax);
    u16(h, 0); u16(h, 8); u16(h, 2); u16(h, 1); u16(h, 0);   // style, smallest size, direction, long loca, format

    h = &t[HHEA];
    u32(h, 0x00010000); u16(h, ASCENDER); u16(h, (unsigned)DESCENDER); u16(h, 0);
    u16(h, (unsigned)widest); u16(h, 0); u16(h, 0); u16(h, (unsigned)all.xmax);
    u16(h, 1); u16(h, 0); u16(h, 0); u16(h, 0); u16(h, 0); u16(h, 0); u16(h, 0); u16(h, 0);
    u16(h, (unsigned)glyphs);

    h = &t[MAXP];
    u32(h, 0x00010000); u16(h, (unsigned)glyphs); u16(h, (unsigned)(most * 4)); u16(h, (unsigned)most);
    u16(h, 0); u16(h, 0); u16(h, 2); u16(h, 0); u16(h, 0); u16(h, 0); u16(h, 0); u16(h, 0); u16(h, 0); u16(h, 0); u16(h, 0);

    h = &t[OS2];
    u16(h, 4); u16(h, (unsigned)(total / f->count)); u16(h, 400); u16(h, 5); u16(h, 0);
    u16(h, 650); u16(h, 600); u16(h, 0); u16(h, 75); u16(h, 650); u16(h, 600); u16(h, 0); u16(h, 350);
    u16(h, 50); u16(h, 300); u16(h, 0);
    for (int i = 0; i < 10; i++) u8(h, 0);           // panose
    u32(h, 1); u32(h, 0); u32(h, 0); u32(h, 0);      // Unicode ranges
    put(h, "iMCH", 4);
    u16(h, 0x40);                                    // regular
    u16(h, f->glyphs[0].codepoint); u16(h, f->glyphs[f->count - 1].codepoint);
    u16(h, ASCENDER); u16(h, (unsigned)DESCENDER); u16(h, 0); u16(h, ASCENDER); u16(h, (unsigned)-DESCENDER);
    u32(h, 1); u32(h, 0);                            // Latin 1 code page
    u16(h, 5 * PX); u16(h, 7 * PX); u16(h, 0); u16(h, 32); u16(h, 0);

    cmap_table(&t[CMAP], f->glyphs, f->count);
    name_table(&t[NAME]);
    u32(&t[POST], 0x00030000); u32(&t[POST], 0); u16(&t[POST], (unsigned)-100); u16(&t[POST], PX);
    u32(&t[POST], 0); u32(&t[POST], 0); u32(&t[POST], 0); u32(&t[POST], 0); u32(&t[POST], 0);

    Buf out;
    memset(&out, 0, sizeof(out));
    u32(&out, 0x00010000); u16(&out, TABLES); u16(&out, 128); u16(&out, 3); u16(&out, TABLES * 16 - 128);
    size_t offset = 12 + TABLES * 16, head_at = 0;
    int failed = 0;
    for (int i = 0; i < TABLES; i++) {
        failed |= t[i].failed;
        put(&out, tags[i], 4);
        u32(&out, checksum(t[i].data, t[i].len)); u32(&out, (uint32_t)offset); u32(&out, (uint32_t)t[i].len);
        if (i == HEAD) head_at = offset;
        offset += (t[i].len + 3) & ~(size_t)3;
    }
    for (int i = 0; i < TABLES; i++) {
        put(&out, t[i].data, t[i].len);
        pad4(&out);
        free(t[i].data);
    }
    if (failed || out.failed) { free(out.data); return NULL; }
    set32(out.data + head_at + 8, 0xB1B0AFBAu - checksum(out.data, out.len));
    *length = out.len;
    return out.data;
}
