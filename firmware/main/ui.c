// Giao diện trên LCD. Không dùng bộ đệm khung hình (115 KB): mỗi phần nhớ nội dung lần vẽ trước, chỉ vẽ lại khi khác.
#include "ui.h"
#include <stdio.h>
#include <string.h>
#include <math.h>
#include "font.h"
#include "lcd.h"
#include "qr.h"

#define BG    RGB(12, 14, 20)
#define FG    RGB(242, 244, 248)
#define DIM   RGB(138, 146, 160)
#define TRACK RGB(44, 50, 64)
#define WARN  RGB(255, 196, 64)
#define GREEN RGB(56, 210, 162)
#define RED   RGB(255, 98, 88)
#define WHITE 0xFFFF
static const uint16_t ACCENT[] = {[MODE_SD] = RGB(255, 176, 64), [MODE_RADIO] = RGB(56, 210, 162), [MODE_BT] = RGB(96, 152, 255)};

static const glyph_t *glyph(const font_t *f, uint32_t code)
{
    int lo = 0, hi = f->count - 1;
    while (lo <= hi) {
        int m = (lo + hi) / 2;
        if (f->g[m].code == code) return &f->g[m];
        if (f->g[m].code < code) lo = m + 1;
        else hi = m - 1;
    }
    return code == '?' ? &f->g[0] : glyph(f, '?');
}

static uint32_t utf8_next(const char **s)
{
    const unsigned char *p = (const unsigned char *)*s;
    uint32_t c = *p++;
    int n = c < 0x80 ? 0 : c >= 0xF0 ? 3 : c >= 0xE0 ? 2 : c >= 0xC0 ? 1 : 0;
    if (c >= 0x80) c = n ? c & (0x3F >> n) : '?';
    while (n-- && (*p & 0xC0) == 0x80) c = c << 6 | (*p++ & 0x3F);
    *s = (const char *)p;
    return c;
}

static int text_w(const font_t *f, const char *s, size_t n)
{
    int w = 0;
    for (const char *e = s + n; s < e && *s;) w += glyph(f, utf8_next(&s))->adv;
    return w;
}

static uint16_t mix(uint16_t fg, uint16_t bg, int a)   // a: 0-15
{
    int b = 15 - a;
    return (((fg >> 11) * a + (bg >> 11) * b) / 15) << 11 | (((fg >> 5 & 63) * a + (bg >> 5 & 63) * b) / 15) << 5
         | ((fg & 31) * a + (bg & 31) * b) / 15;
}

static void fill(int x, int y, int w, int h, uint16_t c)
{
    uint16_t line[LCD_W];
    if (w <= 0 || h <= 0) return;
    for (int i = 0; i < w; i++) line[i] = c;
    lcd_window(x, y, w, h);
    while (h--) lcd_pixels(line, w);
}

// Vẽ một dòng chữ vào ô (x, y, w, chiều cao font), tô nền cả ô. align: 0 trái, 1 giữa, 2 phải.
static void text(int x, int y, int w, const font_t *f, const char *s, uint16_t fg, uint16_t bg, int align)
{
    struct { const glyph_t *g; short x; } g[72];
    uint16_t line[LCD_W];
    int n = 0, pen = 0, tw = text_w(f, s, strlen(s));
    if (align && tw < w) pen = align == 1 ? (w - tw) / 2 : w - tw;
    while (*s && n < 72 && pen < w) {
        const glyph_t *k = glyph(f, utf8_next(&s));
        g[n].g = k;
        g[n++].x = pen + k->x;
        pen += k->adv;
    }
    lcd_window(x, y, w, f->height);
    for (int row = 0; row < f->height; row++) {
        for (int i = 0; i < w; i++) line[i] = bg;
        for (int i = 0; i < n; i++) {
            const glyph_t *k = g[i].g;
            int gy = row - k->y;
            if (gy < 0 || gy >= k->h) continue;
            for (int gx = 0, p = gy * k->w; gx < k->w; gx++, p++) {
                int a = f->px[k->off + p / 2] >> (p & 1 ? 0 : 4) & 15, px = g[i].x + gx;
                if (a && px >= 0 && px < w) line[px] = mix(fg, line[px], a);
            }
        }
        lcd_pixels(line, w);
    }
}

// Ngắt chuỗi thành tối đa `lines` dòng theo từ, dòng cuối thêm "…" nếu còn thừa.
static void text_wrap(int x, int y, int w, int lines, const font_t *f, const char *s, uint16_t fg, uint16_t bg)
{
    for (int l = 0; l < lines; l++, y += f->height) {
        char buf[160];
        while (*s == ' ') s++;
        const char *p = s, *brk = NULL;
        int used = 0;
        while (*p) {
            const char *q = p;
            int adv = glyph(f, utf8_next(&q))->adv;
            if (used + adv > w || q - s > (int)sizeof buf - 4) break;
            used += adv;
            if (*p == ' ') brk = p;
            p = q;
        }
        if (*p && l < lines - 1 && brk) p = brk;
        size_t n = p - s;
        if (*p && l == lines - 1) {
            const int dots = glyph(f, 0x2026)->adv;
            while (n && text_w(f, s, n) + dots > w) do n--; while (n && (s[n] & 0xC0) == 0x80);
            memcpy(buf, s, n);
            strcpy(buf + n, "…");
        } else {
            memcpy(buf, s, n);
            buf[n] = 0;
        }
        text(x, y, w, f, buf, fg, bg, 0);
        s = p;
    }
}

// Ô nhớ nội dung: trả về true nếu cần vẽ lại.
static bool changed(char *cache, size_t sz, const char *key)
{
    if (!strncmp(cache, key, sz - 1)) return false;
    snprintf(cache, sz, "%s", key);
    return true;
}
#define CHANGED(...) ({ static char c_[224] = "\x01"; char k_[224]; snprintf(k_, sizeof k_, __VA_ARGS__); changed(c_, sizeof c_, k_); })

// ---- Hình vẽ khử răng cưa, tính từng điểm theo khoảng cách (không có bộ đệm khung hình) ----
static inline float clampf(float v, float lo, float hi) { return v < lo ? lo : v > hi ? hi : v; }
// Độ phủ 0-15 của một điểm cách biên hình d px (d < 0: bên trong).
static inline int cover(float d) { return (int)(clampf(0.5f - d, 0, 1) * 15 + 0.5f); }
static float seg_dist(float px, float py, float ax, float ay, float bx, float by)
{
    float dx = bx - ax, dy = by - ay, t = clampf(((px - ax) * dx + (py - ay) * dy) / (dx * dx + dy * dy), 0, 1);
    float ex = px - ax - t * dx, ey = py - ay - t * dy;
    return sqrtf(ex * ex + ey * ey);
}
// Khoảng cách tới biên hình chữ nhật bo góc tâm (cx, cy), nửa cạnh (hw, hh), bán kính r.
static float rrect_dist(float px, float py, float cx, float cy, float hw, float hh, float r)
{
    float qx = fmaxf(fabsf(px - cx) - hw + r, 0), qy = fmaxf(fabsf(py - cy) - hh + r, 0);
    float in = fminf(fmaxf(fabsf(px - cx) - hw + r, fabsf(py - cy) - hh + r), 0);
    return sqrtf(qx * qx + qy * qy) + in - r;
}

// Biểu tượng chế độ trong hệ toạ độ 0..1 của ô ảnh bìa; trả về khoảng cách tới nét, tính bằng phần của cạnh ô.
static float symbol_dist(loa_mode_t m, float u, float v)
{
    if (m == MODE_SD) {   // nốt nhạc đôi
        float d = fminf(hypotf((u - 0.33f) / 1.25f, v - 0.70f) - 0.085f, hypotf((u - 0.65f) / 1.25f, v - 0.62f) - 0.085f);
        d = fminf(d, seg_dist(u, v, 0.425f, 0.70f, 0.425f, 0.27f) - 0.03f);
        d = fminf(d, seg_dist(u, v, 0.745f, 0.62f, 0.745f, 0.19f) - 0.03f);
        return fminf(d, seg_dist(u, v, 0.425f, 0.27f, 0.745f, 0.19f) - 0.05f);
    }
    if (m == MODE_RADIO) {   // tháp phát sóng: chấm và ba cung
        float r = hypotf(u - 0.30f, v - 0.70f), d = r - 0.075f;
        if (u >= 0.30f && v <= 0.70f)
            for (int i = 1; i <= 3; i++) d = fminf(d, fabsf(r - 0.15f * i - 0.04f) - 0.032f);
        return d;
    }
    float d = seg_dist(u, v, 0.48f, 0.18f, 0.48f, 0.82f);   // chữ rune Bluetooth
    d = fminf(d, seg_dist(u, v, 0.48f, 0.18f, 0.66f, 0.34f));
    d = fminf(d, seg_dist(u, v, 0.66f, 0.34f, 0.32f, 0.66f));
    d = fminf(d, seg_dist(u, v, 0.32f, 0.34f, 0.66f, 0.66f));
    d = fminf(d, seg_dist(u, v, 0.66f, 0.66f, 0.48f, 0.82f));
    return d - 0.035f;
}

// Ô ảnh bìa: bo góc, nền chuyển màu theo chế độ, biểu tượng trắng ở giữa.
static void art(int x0, int y0, int S, loa_mode_t m, uint16_t acc)
{
    uint16_t line[LCD_W];
    const uint16_t deep = mix(acc, BG, 4);
    lcd_window(x0, y0, S, S);
    for (int y = 0; y < S; y++) {
        for (int x = 0; x < S; x++) {
            float px = x + 0.5f, py = y + 0.5f;
            uint16_t c = mix(acc, deep, 15 - (x + y) * 11 / (2 * S));
            int sym = cover(symbol_dist(m, px / S, py / S) * S);
            if (sym) c = mix(WHITE, c, sym * 14 / 15);
            line[x] = mix(c, BG, cover(rrect_dist(px, py, S / 2.0f, S / 2.0f, S / 2.0f, S / 2.0f, 13)));
        }
        lcd_pixels(line, S);
    }
}

static float wifi_arc_dist(float dx, float dy, float R)
{
    if (dx <= dy) return fabsf(hypotf(dx, dy) - R);
    float ex = R * 0.70710678f;
    return hypotf(dx - ex, dy - ex);
}

// Biểu tượng sóng Wi-Fi 20x16 px (chấm + 3 vòng cung +-45 độ), tô theo số vạch 0..4.
static void wifi_icon(int x0, int y0, int bars)
{
    enum { W = 20, H = 16 };
    static const float R[3] = {5.0f, 8.4f, 11.8f};
    uint16_t line[W];
    const float cx = 10.0f, cy = 13.8f;
    lcd_window(x0, y0, W, H);
    for (int y = 0; y < H; y++) {
        for (int x = 0; x < W; x++) {
            float px = x + 0.5f, py = y + 0.5f;
            float dx = fabsf(px - cx), dy = cy - py;
            uint16_t c = BG;
            int a = cover(hypotf(dx, py - cy) - 1.5f);
            if (a) c = mix(bars >= 1 ? FG : TRACK, c, a);
            for (int i = 0; i < 3; i++) {
                a = cover(wifi_arc_dist(dx, dy, R[i]) - 0.95f);
                if (a) c = mix(bars >= i + 2 ? FG : TRACK, c, a);
            }
            line[x] = c;
        }
        lcd_pixels(line, W);
    }
}

static void qr_draw(int x0, int y0, const qr_t *q)
{
    enum { SCALE = 4, PAD = 10, BOX = QR_SIZE * SCALE + PAD * 2 };
    uint16_t line[BOX];
    lcd_window(x0, y0, BOX, BOX);
    for (int y = 0; y < BOX; y++) {
        int qy = y - PAD;
        if (qy < 0 || qy >= QR_SIZE * SCALE) {
            for (int x = 0; x < BOX; x++) line[x] = WHITE;
        } else {
            int my = qy / SCALE;
            for (int x = 0; x < BOX; x++) {
                int qx = x - PAD;
                line[x] = (qx >= 0 && qx < QR_SIZE * SCALE && q->mod[my * QR_SIZE + qx / SCALE]) ? 0x0000 : WHITE;
            }
        }
        lcd_pixels(line, BOX);
    }
}

// Nhãn chế độ dạng viên thuốc, chữ tối trên nền màu. Trả về chiều rộng.
static int chip(int x, int y, const char *s, uint16_t acc)
{
    const int h = 22, w = text_w(&font_small, s, strlen(s)) + 18;
    uint16_t line[LCD_W];
    lcd_window(x, y, w, h);
    for (int r = 0; r < h; r++) {
        for (int i = 0; i < w; i++) line[i] = mix(acc, BG, cover(rrect_dist(i + 0.5f, r + 0.5f, w / 2.0f, h / 2.0f, w / 2.0f, h / 2.0f, h / 2.0f)));
        lcd_pixels(line, w);
    }
    text(x + 9, y + 2, w - 18, &font_small, s, BG, acc, 0);
    return w;
}

// Biểu tượng quả địa cầu 14 px trước địa chỉ web.
static void globe(int x0, int y0, uint16_t c)
{
    uint16_t line[14];
    lcd_window(x0, y0, 14, 14);
    for (int y = 0; y < 14; y++) {
        for (int x = 0; x < 14; x++) {
            float px = x + 0.5f - 7, py = y + 0.5f - 7, r = hypotf(px, py);
            float d = fabsf(r - 6) - 0.6f;
            d = fminf(d, fabsf(hypotf(px * 2.2f, py) - 6) / 2.2f - 0.5f);   // kinh tuyến
            if (r < 6) d = fminf(d, fabsf(py) - 0.5f);                      // xích đạo
            line[x] = mix(c, BG, cover(d));
        }
        lcd_pixels(line, 14);
    }
}

// Thanh tiến trình cao 12 px: rãnh 4 px bo tròn, phần đã phát màu chế độ, núm tròn trắng.
static void progress(int x0, int y0, int w, int done, uint16_t acc, bool knob)
{
    uint16_t line[LCD_W];
    const float cy = 6, kx = 6 + done * (w - 12) / (float)w;
    lcd_window(x0, y0, w, 12);
    for (int y = 0; y < 12; y++) {
        for (int x = 0; x < w; x++) {
            float px = x + 0.5f, py = y + 0.5f;
            uint16_t c = mix(TRACK, BG, cover(seg_dist(px, py, 6, cy, w - 6, cy) - 2));
            if (px <= kx) c = mix(acc, c, cover(seg_dist(px, py, 6, cy, kx, cy) - 2));
            if (knob) c = mix(WHITE, c, cover(hypotf(px - kx, py - cy) - 5));
            line[x] = c;
        }
        lcd_pixels(line, w);
    }
}

static void icon_state(int x, int y, pl_state_t st, uint16_t c)   // ô 14x14
{
    uint16_t line[14];
    lcd_window(x, y, 14, 14);
    for (int r = 0; r < 14; r++) {
        for (int i = 0; i < 14; i++) {
            float px = i + 0.5f, py = r + 0.5f, d;
            if (st == PL_PLAYING) d = fmaxf(fmaxf(2.5f - px, (px - 2.5f) * 0.5f + fabsf(py - 7) - 5.5f), -1);   // tam giác
            else if (st == PL_PAUSED) d = fminf(rrect_dist(px, py, 4, 7, 2, 5.5f, 1), rrect_dist(px, py, 10, 7, 2, 5.5f, 1));
            else if (st == PL_STOPPED) d = rrect_dist(px, py, 7, 7, 5, 5, 1.5f);
            else d = fminf(fminf(hypotf(px - 2.5f, py - 7), hypotf(px - 7, py - 7)), hypotf(px - 11.5f, py - 7)) - 1.6f;   // ba chấm
            line[i] = mix(c, BG, cover(d));
        }
        lcd_pixels(line, 14);
    }
}

static void fmt_time(char *b, size_t n, unsigned s)
{
    if (s >= 3600) snprintf(b, n, "%u:%02u:%02u", s / 3600, s / 60 % 60, s % 60);
    else snprintf(b, n, "%u:%02u", s / 60, s % 60);
}

// Bố cục 240x240:
//   0-30    nhãn chế độ (trái) · sóng Wi-Fi, pin (phải)
//   40-108  ảnh bìa 68x68 · bên phải: bài/kênh, trạng thái, địa chỉ web
//   124-180 tên bài/kênh (chữ to, 2 dòng) · 182 dòng phụ
//   204     thanh tiến trình · 218 thời gian
#define ART   68
#define ART_X 10
#define ART_Y 40
#define COL_X (ART_X + ART + 10)
#define COL_W (LCD_W - COL_X - 6)
void ui_render(const app_status_t *a, const net_status_t *n, unsigned tick)
{
    static const char *MODE[] = {[MODE_SD] = "SD CARD", [MODE_RADIO] = "RADIO", [MODE_BT] = "BLUETOOTH"};
    static bool first = true;
    static int was_view = 0;
    static unsigned view_gen = 0;
    const uint16_t acc = ACCENT[a->mode];
    const bool active = a->pl.state != PL_STOPPED, bt = a->mode == MODE_BT;
    const bool ota_view = a->ota_pct >= 0;
    const bool confirm_view = !ota_view && (a->ota_confirm == OTA_CFM_WAITING || a->ota_confirm == OTA_CFM_APPROVED);
    const bool notice_view = !ota_view && !confirm_view && a->ota_notice > 0;
    const bool manual_qr = a->wifi_setup_force && a->wifi_setup_s > 0 && n->ap;
    const bool startup_qr = (a->mode != MODE_RADIO && a->wifi_setup_s > 0 && !n->online && n->ap) || manual_qr;
    const bool qr_view = !ota_view && !confirm_view && !notice_view && n->ap && (manual_qr || (!n->online && (a->mode == MODE_RADIO || a->wifi_setup_s > 0)));
    const bool charge_view = !ota_view && !confirm_view && !notice_view && !qr_view && a->charge_mode;
    const bool menu_view = !ota_view && !confirm_view && !notice_view && !qr_view && !charge_view && a->menu_open;
    const int view = ota_view ? 2 : confirm_view ? 4 : notice_view ? 3 : qr_view ? 1 : charge_view ? 5 : menu_view ? 6 : 0;
    char buf[160];

    if (first) {
        fill(0, 0, LCD_W, LCD_H, BG);
        first = false;
    }
    // Thanh trên
    if (CHANGED("%d%d", a->mode, a->charge_mode)) {
        fill(0, 4, 130, 22, BG);
        chip(12, 4, a->charge_mode ? "CHARGING" : MODE[a->mode], a->charge_mode ? GREEN : acc);
    }
    int bars = !n->online ? 0 : n->rssi > -60 ? 4 : n->rssi > -70 ? 3 : n->rssi > -80 ? 2 : 1;
    if (CHANGED("%d", bars)) wifi_icon(146, 6, bars);
    if (CHANGED("%d", a->bat_pct)) {
        if (a->bat_pct >= 100) {
            fill(170, 5, 34, font_small.height, BG);
            fill(207, 9, 22, 12, GREEN);
            fill(229, 12, 2, 6, GREEN);
            fill(208, 10, 20, 10, BG);
            // Biểu tượng tia sét đang sạc bên trong khung pin
            fill(218, 10, 3, 2, GREEN);
            fill(216, 12, 4, 2, GREEN);
            fill(214, 14, 8, 2, GREEN);
            fill(217, 16, 4, 2, GREEN);
            fill(216, 18, 3, 2, GREEN);
        } else {
            uint16_t c = a->bat_pct < 0 ? DIM : a->bat_pct <= 10 ? RED : a->bat_pct <= 20 ? WARN : FG;
            if (a->bat_pct < 0) strcpy(buf, "--");
            else snprintf(buf, sizeof buf, "%d%%", a->bat_pct);
            text(170, 5, 34, &font_small, buf, c, BG, 2);
            fill(207, 9, 22, 12, c);
            fill(229, 12, 2, 6, c);
            fill(208, 10, 20, 10, BG);
            fill(209, 11, a->bat_pct < 0 ? 0 : (18 * a->bat_pct + 50) / 100, 8, c);
        }
    }
    if (view != was_view) {
        fill(0, 32, LCD_W, LCD_H - 32, BG);
        was_view = view;
        view_gen++;
    }
    if (ota_view) {
        int stage = a->ota_pct <= 100 ? 0 : a->ota_pct == OTA_UI_DONE ? 1 : 2;
        uint16_t bar_c = stage == 1 ? GREEN : stage == 2 ? WARN : acc;
        if (CHANGED("%u%d", view_gen, stage)) {
            const char *title = stage == 0 ? "OTA Update" : stage == 1 ? "OTA Complete!" : "Restoring Backup";
            uint16_t tc = stage == 1 ? GREEN : stage == 2 ? WARN : FG;
            text(12, 60, 216, &font_big, title, tc, BG, 1);
            text(12, 174, 216, &font_small, stage == 0 ? "Do not power off" : "Waiting for reboot", DIM, BG, 1);
        }
        if (stage == 0) snprintf(buf, sizeof buf, "Flashing firmware · %d%%", a->ota_pct);
        else strcpy(buf, "Rebooting...");
        if (CHANGED("%u%d", view_gen, a->ota_pct)) text(12, 104, 216, &font_small, buf, stage == 0 ? acc : FG, BG, 1);
        int pct = a->ota_pct > 100 ? 100 : a->ota_pct;
        int done = pct * 200 / 100;
        if (CHANGED("%u%d%d", view_gen, stage, done)) progress(20, 138, 200, done, bar_c, true);
        return;
    }
    if (confirm_view) {
        if (a->ota_confirm == OTA_CFM_WAITING) {
            if (CHANGED("%u%d", view_gen, a->ota_confirm)) {
                text(12, 52, 216, &font_big, "Confirm OTA?", WARN, BG, 1);
                text(12, 132, 216, &font_small, "Press NEXT: Update", GREEN, BG, 1);
                text(12, 162, 216, &font_small, "Press PREV: Cancel", RED, BG, 1);
                text(12, 200, 216, &font_small, "Auto-cancel in 30s", DIM, BG, 1);
            }
            snprintf(buf, sizeof buf, "Waiting · %ds", a->ota_confirm_s);
            if (CHANGED("%u%d", view_gen, a->ota_confirm_s)) text(12, 92, 216, &font_small, buf, FG, BG, 1);
        } else {
            if (CHANGED("%u%d", view_gen, a->ota_confirm)) {
                fill(0, 32, LCD_W, LCD_H - 32, BG);
                text(12, 74, 216, &font_big, "Confirmed!", GREEN, BG, 1);
                text(12, 118, 216, &font_small, "Waiting for firmware...", FG, BG, 1);
            }
        }
        return;
    }
    if (notice_view) {
        if (CHANGED("%u%d%s", view_gen, a->ota_notice, a->ota_ver)) {
            if (a->ota_notice == 1) {
                text(12, 70, 216, &font_big, "OTA Complete!", GREEN, BG, 1);
                text(12, 114, 216, &font_small, a->ota_ver[0] ? a->ota_ver : "Firmware updated", FG, BG, 1);
                text(12, 142, 216, &font_small, "Previous version backed up", DIM, BG, 1);
            } else {
                text(12, 70, 216, &font_big, "OTA Failed!", RED, BG, 1);
                text(12, 114, 216, &font_small, "Restored backup firmware", FG, BG, 1);
                text(12, 142, 216, &font_small, a->ota_ver, DIM, BG, 1);
            }
        }
        return;
    }
    if (qr_view) {
        if (CHANGED("%u%s%s", view_gen, n->ap_ssid, n->ap_pass)) {
            static qr_t qr;
            char payload[72];
            snprintf(payload, sizeof payload, "WIFI:T:WPA;S:%s;P:%s;;", n->ap_ssid, n->ap_pass);
            if (qr_encode(payload, &qr)) qr_draw(52, 34, &qr);
            snprintf(buf, sizeof buf, "%s · PW %s", n->ap_ssid, n->ap_pass);
            text(8, 197, 224, &font_small, buf, FG, BG, 1);
        }
        if (startup_qr) snprintf(buf, sizeof buf, "Wi-Fi Setup · %d:%02d", a->wifi_setup_s / 60, a->wifi_setup_s % 60);
        else strcpy(buf, "Scan QR to set Wi-Fi");
        if (CHANGED("%u%d%s", view_gen, a->mode, buf)) text(8, 176, 224, &font_small, buf, acc, BG, 1);

        const char *qr_ip = manual_qr ? "192.168.4.1" : n->ip;
        if (startup_qr) snprintf(buf, sizeof buf, "Play: skip · %s", qr_ip);
        else snprintf(buf, sizeof buf, "Open: http://%s", qr_ip);
        if (CHANGED("%u%d%s", view_gen, startup_qr, buf)) text(8, 218, 224, &font_small, buf, DIM, BG, 1);
        return;
    }
    if (charge_view) {
        if (CHANGED("%u", view_gen)) {
            fill(64, 54, 104, 52, GREEN);
            fill(168, 70, 6, 20, GREEN);
            fill(67, 57, 98, 46, BG);
            text(12, 124, 216, &font_big, "Charging Mode", GREEN, BG, 1);
            text(12, 162, 216, &font_small, "Audio paused", DIM, BG, 1);
            text(12, 212, 216, &font_small, "Play / Hold Prev: Exit", DIM, BG, 1);
        }
        int phase = (tick / 3) % 4;
        if (CHANGED("%u%d", view_gen, phase)) {
            fill(70, 60, 92, 40, BG);
            for (int i = 0; i <= phase; i++) fill(72 + i * 23, 62, 19, 36, GREEN);
            // Tia sét nổi bật ở giữa biểu tượng pin
            fill(116, 65, 8, 5, WHITE);
            fill(111, 70, 10, 5, WHITE);
            fill(106, 75, 20, 6, WHITE);
            fill(113, 81, 10, 5, WHITE);
            fill(110, 86, 8, 6, WHITE);
        }
        if (a->bat_mv > 0) snprintf(buf, sizeof buf, "%.2fV · Charging", a->bat_mv / 1000.0);
        else strcpy(buf, "Charging...");
        if (CHANGED("%u%s", view_gen, buf)) text(12, 184, 216, &font_small, buf, FG, BG, 1);
        return;
    }
    if (menu_view) {
        static unsigned prev_gen;
        static int prev_cursor = -1, prev_count = -1;
        static char prev_items[TRACK_MENU_ROWS][64];
        bool reset = prev_gen != view_gen;
        if (reset) {
            prev_gen = view_gen;
            prev_cursor = -1;
            prev_count = -1;
            memset(prev_items, 0, sizeof prev_items);
            fill(10, 56, 220, 1, DIM);
            text(8, 216, 224, &font_small, "N/P: move · Play: go · Hold N", DIM, BG, 1);
        }
        snprintf(buf, sizeof buf, "Tracks · %d/%d", a->menu_sel, a->menu_total);
        if (CHANGED("%u%s", view_gen, buf)) {
            text(12, 36, 216, &font_small, buf, acc, BG, 0);
        }
        for (int i = 0; i < TRACK_MENU_ROWS; i++) {
            int y = 62 + i * 29;
            bool valid = i < a->menu_count;
            bool was_valid = i < prev_count;
            bool sel = valid && i == a->menu_cursor;
            bool was_sel = was_valid && i == prev_cursor;
            const char *lbl = valid ? a->menu_items[i] : "";
            bool text_changed = reset || valid != was_valid || strcmp(prev_items[i], lbl) != 0;
            bool sel_changed = sel != was_sel;
            if (!text_changed && !sel_changed) continue;
            // Vẽ thanh nhấn 4px bên trái + chữ (không tô lại cả khối 224x27 → mượt, hết lag)
            fill(8, y + 2, 4, 22, sel ? acc : BG);
            if (text_changed || sel_changed) {
                if (valid) text(18, y + 5, 214, &font_small, lbl, sel ? acc : FG, BG, 0);
                else fill(18, y, 214, 26, BG);
            }
            strlcpy(prev_items[i], lbl, sizeof prev_items[i]);
        }
        prev_cursor = a->menu_cursor;
        prev_count = a->menu_count;
        return;
    }
    if (CHANGED("%u%d", view_gen, a->mode)) art(ART_X, ART_Y, ART, a->mode, acc);
    // Cột bên phải ảnh bìa
    if (bt) strcpy(buf, "Bluetooth");
    else if (a->total) snprintf(buf, sizeof buf, "%s %d/%d", a->mode == MODE_SD ? "Track" : "Station", a->index, a->total);
    else strcpy(buf, a->mode == MODE_SD ? "SD Card" : "Radio");
    int lw = a->fw_ver[0] ? COL_W - 54 : COL_W;
    if (CHANGED("%u%d%d%s", view_gen, a->mode, lw, buf)) text(COL_X, 40, lw, &font_small, buf, acc, BG, 0);
    if (CHANGED("%u%s", view_gen, a->fw_ver) && a->fw_ver[0])
        text(COL_X + COL_W - 52, 40, 52, &font_small, a->fw_ver, DIM, BG, 2);

    if (bt) strcpy(buf, "Ready");
    else if (a->pl.state == PL_CONNECTING) strcpy(buf, a->mode == MODE_SD ? "Opening" : "Connecting");
    else if (a->pl.state == PL_BUFFERING) strcpy(buf, "Buffering");
    else if (a->pl.state == PL_PAUSED) strcpy(buf, "Paused");
    else if (a->pl.state == PL_STOPPED) strcpy(buf, "Stopped");
    else if (a->pl.codec[0] && a->pl.kbps) {
        snprintf(buf, sizeof buf, "%.7s · %d kbps", a->pl.codec, a->pl.kbps);
        for (char *p = buf; *p && *p != ' '; p++) if (*p >= 'a' && *p <= 'z') *p -= 32;
    } else strcpy(buf, "Playing");
    if (CHANGED("%u%s", view_gen, buf)) text(COL_X, 64, COL_W, &font_small, buf, FG, BG, 0);

    if (n->online) {
        if ((tick / 4 % 2 == 1) && n->ssid[0]) snprintf(buf, sizeof buf, "%.32s", n->ssid);
        else snprintf(buf, sizeof buf, "%s", n->ip);
    } else if (!n->ap) strcpy(buf, "Connecting Wi-Fi");
    else if (tick / 4 % 3 == 0) snprintf(buf, sizeof buf, "%.32s", n->ap_ssid);
    else if (tick / 4 % 3 == 1) snprintf(buf, sizeof buf, "PW %s", n->ap_pass);
    else snprintf(buf, sizeof buf, "%s", n->ip);
    if (CHANGED("%u%d%s", view_gen, n->online, buf)) {
        globe(COL_X, 92, DIM);
        text_wrap(COL_X + 18, 88, COL_W - 18, 1, &font_small, buf, n->online ? FG : DIM, BG);
    }
    // Tên bài / kênh
    const char *head = bt ? "Play audio from phone" : a->name[0] ? a->name : a->mode == MODE_SD ? "No tracks" : "No stations";
    snprintf(buf, sizeof buf, "%.150s", head);
    char *dot = strrchr(buf, '.');
    if (a->mode == MODE_SD && dot && is_audio_file(buf)) *dot = 0;
    if (CHANGED("%u%d%s", view_gen, a->mode, buf)) text_wrap(12, 124, 216, 2, &font_big, buf, FG, BG);
    // Dòng phụ: lỗi, cảnh báo pin, bài đang phát trên radio, hoặc hướng dẫn
    uint16_t sub_c = DIM;
    const char *sub = "";
    char warn_buf[48];
    if (a->bat_low || a->error[0]) sub = a->bat_low ? "Battery empty, charge now" : a->error, sub_c = RED;
    else if (a->bat_warn > 0) {
        if (a->bat_warn <= 5) strcpy(warn_buf, "Battery critical (5%)!");
        else snprintf(warn_buf, sizeof warn_buf, "Low battery (%d%%), charge", a->bat_warn);
        sub = warn_buf;
        sub_c = a->bat_warn <= 10 ? RED : WARN;
    } else if (!a->pcf_ok) sub = "HW-171 module not found", sub_c = RED;
    else if (bt) sub = "Pair phone with speaker";
    else if (a->mode == MODE_RADIO) sub = a->pl.title;
    if (CHANGED("%u%d%s", view_gen, sub_c, sub)) text_wrap(12, 182, 216, 1, &font_small, sub, sub_c, BG);
    // Tiến trình và thời gian
    unsigned e = a->pl.elapsed_ms / 1000, t = a->pl.total_ms / 1000;
    bool bar = a->mode == MODE_SD && t;
    int done = bar ? (int)(216ull * (e < t ? e : t) / t) : 0;
    if (CHANGED("%u%d%d%d", view_gen, a->mode, bar, done)) {
        if (bar) progress(12, 204, 216, done, acc, active);
        else fill(12, 204, 216, 12, BG);
    }
    if (CHANGED("%u%d%d", view_gen, a->mode, a->pl.state)) {
        if (bt) fill(12, 221, 14, 14, BG);
        else icon_state(12, 221, a->pl.state, acc);
    }
    buf[0] = 0;
    if (!bt && (active || bar)) fmt_time(buf, sizeof buf, e);
    if (CHANGED("%u%s", view_gen, buf)) text(32, 218, 90, &font_small, buf, FG, BG, 0);
    buf[0] = 0;
    if (bar) fmt_time(buf, sizeof buf, t);
    else if (a->mode == MODE_RADIO && a->pl.state == PL_PLAYING) strcpy(buf, "• LIVE");
    if (CHANGED("%u%s", view_gen, buf)) text(124, 218, 104, &font_small, buf, bar ? DIM : acc, BG, 2);
}

#ifndef UI_TEST
#include "board.h"
#include "freertos/FreeRTOS.h"
#include "freertos/task.h"

static TaskHandle_t s_ui_task;
static volatile int s_ui_ota_drawn = OTA_UI_IDLE;

void ui_wake(void) { if (s_ui_task) xTaskNotifyGive(s_ui_task); }

void ui_sync_ota(int target_pct, int timeout_ms)
{
    if (!s_ui_task) return;
    xTaskNotifyGive(s_ui_task);
    for (int waited = 0; s_ui_ota_drawn != target_pct && waited < timeout_ms; waited += 15) {
        vTaskDelay(pdMS_TO_TICKS(15));
    }
}

static void task(void *arg)
{
    static app_status_t a;
    static net_status_t n;
    s_ui_task = xTaskGetCurrentTaskHandle();
    lcd_init();
    for (unsigned i = 0;; i++) {
        app_status(&a);
        net_status(&n);
        ui_render(&a, &n, i / 5);
        s_ui_ota_drawn = a.ota_pct;
        if (i % 15 == 14 && a.ota_pct < 0) sd_poll();   // gắn thẻ có thể mất cả giây nên làm ở task ưu tiên thấp này
        ulTaskNotifyTake(pdTRUE, pdMS_TO_TICKS(a.ota_pct >= 0 ? 30 : 200));
    }
}

void ui_start(void) { xTaskCreate(task, "ui", 6144, NULL, 3, NULL); }
#else
void ui_wake(void) {}
void ui_sync_ota(int target_pct, int timeout_ms) { (void)target_pct; (void)timeout_ms; }
#endif
