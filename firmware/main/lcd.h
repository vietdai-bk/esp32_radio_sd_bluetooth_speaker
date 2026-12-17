// ST7789 240x240 (chân CS, nếu có, nối GND), chạy SPI mềm ~1,2 MHz (SPI phần cứng duy nhất của C3 dành cho thẻ SD).
#pragma once
#include <stddef.h>
#include <stdint.h>

#define LCD_W 240
#define LCD_H 240
#define RGB(r, g, b) ((uint16_t)(((r) & 0xF8) << 8 | ((g) & 0xFC) << 3 | (b) >> 3))

void lcd_init(void);
void lcd_window(int x, int y, int w, int h);
void lcd_pixels(const uint16_t *px, size_t n);
