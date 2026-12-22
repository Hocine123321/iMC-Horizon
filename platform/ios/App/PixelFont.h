// Builds a TrueType font in memory from small one-bit glyph pictures, so that the launcher can use the game's own
// letters (MinecraftFont.swift reads them from the player's prepared game files; nothing of Mojang's is in the app).
#ifndef HZ_PIXEL_FONT_H
#define HZ_PIXEL_FONT_H

#include <stddef.h>
#include <stdint.h>

typedef struct HZPixelFont HZPixelFont;

HZPixelFont *HZPixelFontCreate(void);

// One glyph. `pixels` has width * height bytes, row by row from the top; non-zero is ink. `ascent` is how many rows
// are above the baseline and `advance` how far the pen moves, both in pixels. A code point above 0xFFFF, one already
// added, or a size that is not 1 to 32 is ignored.
void HZPixelFontAdd(HZPixelFont *font, uint32_t codepoint, int width, int height, int ascent, int advance,
                    const uint8_t *pixels);

// The number of glyphs added.
int HZPixelFontCount(const HZPixelFont *font);

// The font file, named `iMCMinecraft-Regular`. The caller frees it with free(). NULL if nothing was added or memory
// ran out. `length` receives its size.
uint8_t *HZPixelFontBuild(HZPixelFont *font, size_t *length);

void HZPixelFontDestroy(HZPixelFont *font);

#endif
