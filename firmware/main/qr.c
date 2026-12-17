#include "qr.h"
#include <stdlib.h>
#include <string.h>

#define QR_TOTAL_CW 70
#define QR_MODS     (QR_SIZE * QR_SIZE)
#define FUNC_BYTES  ((QR_MODS + 7) / 8)

static inline void set_func(uint8_t *func, int x, int y)
{
    int idx = y * QR_SIZE + x;
    func[idx >> 3] |= (uint8_t)(1U << (idx & 7));
}

static inline bool is_func(const uint8_t *func, int x, int y)
{
    int idx = y * QR_SIZE + x;
    return (func[idx >> 3] >> (idx & 7)) & 1U;
}

static inline void set_mod(uint8_t *mod, uint8_t *func, int x, int y, uint8_t v)
{
    mod[y * QR_SIZE + x] = v;
    set_func(func, x, y);
}

static uint8_t gf_mul(uint8_t a, uint8_t b)
{
    uint8_t r = 0;
    for (int i = 0; i < 8; i++) {
        if (b & 1) r ^= a;
        uint8_t hi = a & 0x80;
        a <<= 1;
        if (hi) a ^= 0x1D;   // đa thức nguyên thuỷ 0x11D
        b >>= 1;
    }
    return r;
}

static void rs_compute(uint8_t *cw, int data_cw, int ec_cw)
{
    uint8_t gen[27] = {0};   // tối đa ec_cw = 26
    gen[0] = 1;
    uint8_t root = 1;
    for (int i = 0; i < ec_cw; i++) {
        for (int j = i + 1; j > 0; j--) gen[j] = gen[j - 1] ^ gf_mul(gen[j], root);
        gen[0] = gf_mul(gen[0], root);
        root = gf_mul(root, 2);
    }
    uint8_t rem[26] = {0};
    for (int i = 0; i < data_cw; i++) {
        uint8_t factor = cw[i] ^ rem[0];
        memmove(rem, rem + 1, (size_t)(ec_cw - 1));
        rem[ec_cw - 1] = 0;
        for (int j = 0; j < ec_cw; j++) rem[j] ^= gf_mul(gen[ec_cw - 1 - j], factor);
    }
    memcpy(cw + data_cw, rem, (size_t)ec_cw);
}

static void draw_finder(uint8_t *mod, uint8_t *func, int x0, int y0)
{
    for (int dy = -1; dy <= 7; dy++) {
        for (int dx = -1; dx <= 7; dx++) {
            int x = x0 + dx, y = y0 + dy;
            if (x < 0 || y < 0 || x >= QR_SIZE || y >= QR_SIZE) continue;
            int d = abs(dx - 3);
            int e = abs(dy - 3);
            if (e > d) d = e;
            uint8_t dark = (dx >= 0 && dx <= 6 && dy >= 0 && dy <= 6) && (d == 3 || d <= 1);
            set_mod(mod, func, x, y, dark);
        }
    }
}

static void draw_alignment(uint8_t *mod, uint8_t *func, int cx, int cy)
{
    for (int dy = -2; dy <= 2; dy++) {
        for (int dx = -2; dx <= 2; dx++) {
            int d = abs(dx) > abs(dy) ? abs(dx) : abs(dy);
            set_mod(mod, func, cx + dx, cy + dy, (uint8_t)(d != 1));
        }
    }
}

static void draw_functions(uint8_t *mod, uint8_t *func)
{
    draw_finder(mod, func, 0, 0);
    draw_finder(mod, func, QR_SIZE - 7, 0);
    draw_finder(mod, func, 0, QR_SIZE - 7);
    draw_alignment(mod, func, 22, 22);

    for (int i = 8; i <= QR_SIZE - 9; i++) {
        set_mod(mod, func, i, 6, (uint8_t)((i & 1) == 0));
        set_mod(mod, func, 6, i, (uint8_t)((i & 1) == 0));
    }

    // Dành chỗ cho thông tin định dạng (2 bản sao) và điểm đen cố định (8, 21)
    for (int i = 0; i <= 8; i++) {
        if (i != 6) {
            set_func(func, 8, i);
            set_func(func, i, 8);
        }
    }
    for (int i = QR_SIZE - 8; i < QR_SIZE; i++) set_func(func, i, 8);
    for (int i = QR_SIZE - 7; i < QR_SIZE; i++) set_func(func, 8, i);
    set_mod(mod, func, 8, QR_SIZE - 8, 1);
}

static void place_codewords(uint8_t *mod, const uint8_t *func, const uint8_t *cw)
{
    int bit_idx = 0;
    const int total_bits = QR_TOTAL_CW * 8;
    bool up = true;
    for (int right = QR_SIZE - 1; right >= 1; right -= 2) {
        if (right == 6) right = 5;
        for (int step = 0; step < QR_SIZE; step++) {
            int y = up ? (QR_SIZE - 1 - step) : step;
            for (int c = 0; c < 2; c++) {
                int x = right - c;
                if (is_func(func, x, y)) continue;
                uint8_t bit = 0;
                if (bit_idx < total_bits) bit = (cw[bit_idx >> 3] >> (7 - (bit_idx & 7))) & 1U;
                mod[y * QR_SIZE + x] = bit;
                bit_idx++;
            }
        }
        up = !up;
    }
}

static bool mask_bit(int m, int x, int y)
{
    switch (m) {
    case 0: return ((y + x) & 1) == 0;
    case 1: return (y & 1) == 0;
    case 2: return (x % 3) == 0;
    case 3: return ((y + x) % 3) == 0;
    case 4: return (((y >> 1) + x / 3) & 1) == 0;
    case 5: return ((y * x) & 1) + ((y * x) % 3) == 0;
    case 6: return ((((y * x) & 1) + ((y * x) % 3)) & 1) == 0;
    default: return ((((y + x) & 1) + ((y * x) % 3)) & 1) == 0;
    }
}

static void apply_format(uint8_t *mod, int ecc_bits, int mask)
{
    int d = (ecc_bits << 3) | mask;
    int r = d << 10;
    for (int i = 14; i >= 10; i--) {
        if ((r >> i) & 1) r ^= 0x537 << (i - 10);
    }
    int fmt = ((d << 10) | r) ^ 0x5412;

    for (int i = 0; i <= 5; i++) mod[i * QR_SIZE + 8] = (uint8_t)((fmt >> i) & 1);
    mod[7 * QR_SIZE + 8] = (uint8_t)((fmt >> 6) & 1);
    mod[8 * QR_SIZE + 8] = (uint8_t)((fmt >> 7) & 1);
    mod[8 * QR_SIZE + 7] = (uint8_t)((fmt >> 8) & 1);
    for (int i = 9; i <= 14; i++) mod[8 * QR_SIZE + (14 - i)] = (uint8_t)((fmt >> i) & 1);

    for (int i = 0; i <= 7; i++) mod[8 * QR_SIZE + (QR_SIZE - 1 - i)] = (uint8_t)((fmt >> i) & 1);
    for (int i = 8; i <= 14; i++) mod[(QR_SIZE - 15 + i) * QR_SIZE + 8] = (uint8_t)((fmt >> i) & 1);
}

static int line_penalty(const uint8_t *mod, int idx, bool row)
{
    int p = 0, run = 0, prev = -1;
    uint32_t hist = 0;
    for (int i = 0; i < QR_SIZE; i++) {
        uint8_t v = row ? mod[idx * QR_SIZE + i] : mod[i * QR_SIZE + idx];
        if (v == prev) {
            run++;
            if (run == 5) p += 3;
            else if (run > 5) p += 1;
        } else {
            prev = v;
            run = 1;
        }
        hist = ((hist << 1) | v) & 0x7FFU;
        if (i >= 10 && (hist == 0x5D0U || hist == 0x05DU)) p += 40;
    }
    return p;
}

static int penalty(const uint8_t *mod)
{
    int score = 0, dark = 0;
    for (int i = 0; i < QR_SIZE; i++) {
        score += line_penalty(mod, i, true);
        score += line_penalty(mod, i, false);
    }
    for (int y = 0; y < QR_SIZE; y++) {
        for (int x = 0; x < QR_SIZE; x++) {
            uint8_t c = mod[y * QR_SIZE + x];
            dark += c;
            if (x + 1 < QR_SIZE && y + 1 < QR_SIZE && c == mod[y * QR_SIZE + x + 1]
                && c == mod[(y + 1) * QR_SIZE + x] && c == mod[(y + 1) * QR_SIZE + x + 1]) {
                score += 3;
            }
        }
    }
    int k = abs(dark * 20 - QR_MODS * 10) / QR_MODS;
    return score + k * 10;
}

bool qr_encode(const char *text, qr_t *out)
{
    if (!text || !out) return false;
    size_t len = strlen(text);
    int ecc_bits, data_cw, ec_cw;
    if (len <= 42) {
        ecc_bits = 0;   // M
        data_cw = 44;
        ec_cw = 26;
    } else if (len <= 53) {
        ecc_bits = 1;   // L
        data_cw = 55;
        ec_cw = 15;
    } else {
        return false;
    }

    uint8_t cw[QR_TOTAL_CW] = {0};
    // Chế độ byte (0100) + độ dài 8 bit + dữ liệu + kết thúc (0000)
    cw[0] = (uint8_t)(0x40 | (len >> 4));
    cw[1] = (uint8_t)((len & 0x0F) << 4);
    for (size_t i = 0; i < len; i++) {
        uint8_t b = (uint8_t)text[i];
        cw[1 + i] |= b >> 4;
        cw[2 + i] = (uint8_t)((b & 0x0F) << 4);
    }
    for (int i = (int)len + 2, pad = 0; i < data_cw; i++, pad++) {
        cw[i] = (pad & 1) ? 0x11 : 0xEC;
    }
    rs_compute(cw, data_cw, ec_cw);

    uint8_t base[QR_MODS] = {0}, func[FUNC_BYTES] = {0}, cand[QR_MODS];
    draw_functions(base, func);
    place_codewords(base, func, cw);

    int best_score = 0x7FFFFFFF;
    for (int m = 0; m < 8; m++) {
        memcpy(cand, base, sizeof cand);
        for (int y = 0; y < QR_SIZE; y++) {
            for (int x = 0; x < QR_SIZE; x++) {
                if (!is_func(func, x, y) && mask_bit(m, x, y)) cand[y * QR_SIZE + x] ^= 1;
            }
        }
        apply_format(cand, ecc_bits, m);
        int sc = penalty(cand);
        if (sc < best_score) {
            best_score = sc;
            memcpy(out->mod, cand, sizeof out->mod);
        }
    }
    return true;
}
