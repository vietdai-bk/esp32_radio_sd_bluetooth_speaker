#pragma once
#include <stdint.h>
typedef struct { uint16_t code; uint32_t off; uint8_t w, h; int8_t x, y; uint8_t adv; } glyph_t;
typedef struct { uint8_t height; uint16_t count; const glyph_t *g; const uint8_t *px; } font_t;   // px: 4 bit mỗi điểm, 2 điểm một byte
extern const font_t font_small, font_big;
