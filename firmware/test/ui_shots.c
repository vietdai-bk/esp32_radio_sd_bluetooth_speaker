// Vẽ màn hình LCD ra ảnh để xem trước. Chạy: test/run.sh
#include <stdio.h>
#include <string.h>
#include "lcd.h"
#include "ui.h"

static uint16_t fb[LCD_H][LCD_W];
static int wx, wy, ww, wh, pos;
void lcd_window(int x, int y, int w, int h)
{
    if (x < 0 || y < 0 || w < 1 || h < 1 || x + w > LCD_W || y + h > LCD_H) { printf("VẼ TRÀN %d %d %d %d\n", x, y, w, h); _Exit(1); }
    wx = x; wy = y; ww = w; wh = h; pos = 0;
}
void lcd_pixels(const uint16_t *p, size_t n) { while (n--) { fb[wy + pos / ww % wh][wx + pos % ww] = *p++; pos++; } }

static void shot(const char *name)
{
    char f[100];
    snprintf(f, sizeof f, "%s.ppm", name);
    FILE *o = fopen(f, "wb");
    fprintf(o, "P6 %d %d 255\n", LCD_W, LCD_H);
    for (int i = 0; i < LCD_W * LCD_H; i++) {
        uint16_t c = fb[i / LCD_W][i % LCD_W];
        fputc(c >> 11 << 3, o); fputc((c >> 5 & 63) << 2, o); fputc((c & 31) << 3, o);
    }
    fclose(o);
}

int main(void)
{
    app_status_t a = {.mode = MODE_SD, .bat_pct = 78, .sd_ok = true, .pcf_ok = true, .index = 3, .total = 42, .volume = 60, .ota_pct = OTA_UI_IDLE, .fw_ver = "v1.0.4",
                      .name = "Sơn Tùng M-TP - Nơi này có anh (phiên bản hoà tấu dành riêng cho buổi diễn).mp3",
                      .pl = {.state = PL_PLAYING, .elapsed_ms = 83000, .total_ms = 254000}};
    net_status_t n = {.online = true, .ip = "192.168.100.255", .rssi = -55, .ssid = "Nha", .ap_ssid = "LOA-1A2B", .ap_pass = "48201975"};
    ui_render(&a, &n, 0); shot("1");
    a.mode = MODE_RADIO; a.index = 4; a.total = 9; strcpy(a.name, "VOV Giao thông Hà Nội"); strcpy(a.pl.title, "Mỹ Linh - Hương ngọc lan");
    a.pl.total_ms = 0; a.bat_pct = 62; a.bat_warn = 0; a.pl.state = PL_PLAYING; strcpy(a.pl.codec, "aac"); a.pl.kbps = 128;
    n.rssi = -65; strcpy(n.ip, "192.168.137.105");
    ui_render(&a, &n, 4); shot("2");
    n.online = false; n.ap = true; strcpy(n.ip, "192.168.4.1"); a.bat_pct = 18; a.bat_warn = 20;
    ui_render(&a, &n, 4); shot("3");   // Radio khi chưa có Wi-Fi: hiện QR cài đặt + biểu tượng pin cảnh báo 20%
    a.mode = MODE_BT; a.pl.state = PL_STOPPED; a.name[0] = a.pl.title[0] = 0; a.bat_pct = 5; a.bat_warn = 5;
    ui_render(&a, &n, 4); shot("4");   // Thoát màn hình QR sang Bluetooth phải xoá sạch nền + cảnh báo pin 5%
    a.mode = MODE_SD; a.bat_pct = -1; a.bat_warn = 0; strcpy(a.error, "No SD card"); a.total = 0;
    ui_render(&a, &n, 8); shot("5");
    a.error[0] = 0; a.bat_pct = 78; a.wifi_setup_s = 119; a.index = 1; a.total = 12;
    strcpy(a.name, "Nơi này có anh.mp3"); a.pl.state = PL_PLAYING; a.pl.elapsed_ms = 5000; a.pl.total_ms = 210000;
    ui_render(&a, &n, 9); shot("6");   // Khi mới mở chưa có Wi-Fi: hiện QR cài đặt đếm ngược 2 phút
    a.wifi_setup_s = 0;
    ui_render(&a, &n, 10);             // Sau khi bấm Play bỏ qua hoặc hết 2 phút phải xoá sạch nền QR
    a.ota_pct = 64;
    ui_render(&a, &n, 11); shot("7");  // Màn hình cập nhật OTA qua Wi-Fi
    a.ota_pct = OTA_UI_DONE;
    ui_render(&a, &n, 12); shot("8");  // OTA hoàn tất trước khi khởi động lại
    a.ota_pct = OTA_UI_IDLE; a.ota_notice = 1; strcpy(a.ota_ver, "v1.0.4 (ota_1)");
    ui_render(&a, &n, 13); shot("9");  // Thông báo OTA hoàn tất sau khi khởi động lại
    a.ota_notice = 0;
    ui_render(&a, &n, 14);             // Thoát màn hình OTA phải xoá sạch nền
    a.ota_confirm = OTA_CFM_WAITING; a.ota_confirm_s = 27;
    ui_render(&a, &n, 15); shot("10"); // Màn hình chờ bấm NEXT/PREV xác nhận OTA 30 giây
    a.ota_confirm = OTA_CFM_IDLE; a.ota_confirm_s = 0;
    ui_render(&a, &n, 16);             // Thoát màn hình xác nhận OTA phải xoá sạch nền
    memset(a.name, 'W', 250); a.pl.elapsed_ms = 5999000; a.pl.total_ms = 1000; a.pl.state = PL_PLAYING; a.error[0] = 0; n.ap = false;
    strcpy(n.ssid, "Mạng có tên rất là dài 32 ký"); ui_render(&a, &n, 8);   // trường hợp biên: không được vẽ tràn
    strcpy(a.name, "\xff\xe1\x80"); ui_render(&a, &n, 8);
    puts("ui: OK");
}
