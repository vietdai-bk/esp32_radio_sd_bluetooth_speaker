// Kiểm thử logic thuần trên máy tính. Chạy: test/run.sh
#include <assert.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "logic.h"
#include "qr.h"

static uint8_t test_gf_mul(uint8_t a, uint8_t b)
{
    uint8_t r = 0;
    for (int i = 0; i < 8; i++) {
        if (b & 1) r ^= a;
        uint8_t hi = a & 0x80;
        a <<= 1;
        if (hi) a ^= 0x1D;
        b >>= 1;
    }
    return r;
}

static bool test_qr_is_func(int x, int y)
{
    if (x < 9 && y < 9) return true;
    if (x >= QR_SIZE - 8 && y < 9) return true;
    if (x < 9 && y >= QR_SIZE - 8) return true;
    if (x == 6 || y == 6) return true;
    if (x >= 20 && x <= 24 && y >= 20 && y <= 24) return true;
    return false;
}

static bool test_qr_mask(int m, int x, int y)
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

static void verify_qr(const char *text, int want_ecc)
{
    qr_t q;
    assert(qr_encode(text, &q));
    for (int y = 0; y < QR_SIZE; y++)
        for (int x = 0; x < QR_SIZE; x++)
            assert(q.mod[y * QR_SIZE + x] <= 1);

    // Kiểm tra 3 ô định vị + viền trắng, ô căn chỉnh (22,22), timing và điểm đen (8,21)
    const int fx[3] = {0, QR_SIZE - 7, 0}, fy[3] = {0, 0, QR_SIZE - 7};
    for (int k = 0; k < 3; k++) {
        for (int dy = -1; dy <= 7; dy++) {
            for (int dx = -1; dx <= 7; dx++) {
                int x = fx[k] + dx, y = fy[k] + dy;
                if (x < 0 || y < 0 || x >= QR_SIZE || y >= QR_SIZE) continue;
                int d = abs(dx - 3) > abs(dy - 3) ? abs(dx - 3) : abs(dy - 3);
                uint8_t want = (dx >= 0 && dx <= 6 && dy >= 0 && dy <= 6) && (d == 3 || d <= 1);
                assert(q.mod[y * QR_SIZE + x] == want);
            }
        }
    }
    for (int dy = -2; dy <= 2; dy++)
        for (int dx = -2; dx <= 2; dx++) {
            int d = abs(dx) > abs(dy) ? abs(dx) : abs(dy);
            assert(q.mod[(22 + dy) * QR_SIZE + (22 + dx)] == (d != 1));
        }
    for (int i = 8; i <= QR_SIZE - 9; i++) {
        assert(q.mod[6 * QR_SIZE + i] == ((i & 1) == 0));
        assert(q.mod[i * QR_SIZE + 6] == ((i & 1) == 0));
    }
    assert(q.mod[(QR_SIZE - 8) * QR_SIZE + 8] == 1);

    // Đọc và kiểm tra BCH(15,5) ở cả 2 vị trí thông tin định dạng
    int f1 = 0, f2 = 0;
    for (int i = 0; i <= 5; i++) f1 |= q.mod[i * QR_SIZE + 8] << i;
    f1 |= q.mod[7 * QR_SIZE + 8] << 6;
    f1 |= q.mod[8 * QR_SIZE + 8] << 7;
    f1 |= q.mod[8 * QR_SIZE + 7] << 8;
    for (int i = 9; i <= 14; i++) f1 |= q.mod[8 * QR_SIZE + (14 - i)] << i;

    for (int i = 0; i <= 7; i++) f2 |= q.mod[8 * QR_SIZE + (QR_SIZE - 1 - i)] << i;
    for (int i = 8; i <= 14; i++) f2 |= q.mod[(QR_SIZE - 15 + i) * QR_SIZE + 8] << i;
    assert(f1 == f2);

    int raw = f1 ^ 0x5412, rem = raw;
    for (int i = 14; i >= 10; i--)
        if ((rem >> i) & 1) rem ^= 0x537 << (i - 10);
    assert(rem == 0);
    int ecc = (raw >> 13) & 3, mask = (raw >> 10) & 7;
    assert(ecc == want_ecc);

    // Giải nén các codeword và kiểm tra toàn bộ hội chứng Reed-Solomon
    uint8_t cw[70] = {0};
    int bit_idx = 0;
    bool up = true;
    for (int right = QR_SIZE - 1; right >= 1; right -= 2) {
        if (right == 6) right = 5;
        for (int step = 0; step < QR_SIZE; step++) {
            int y = up ? (QR_SIZE - 1 - step) : step;
            for (int c = 0; c < 2; c++) {
                int x = right - c;
                if (test_qr_is_func(x, y)) continue;
                if (bit_idx < 70 * 8) {
                    uint8_t b = q.mod[y * QR_SIZE + x] ^ test_qr_mask(mask, x, y);
                    cw[bit_idx >> 3] |= (uint8_t)(b << (7 - (bit_idx & 7)));
                }
                bit_idx++;
            }
        }
        up = !up;
    }
    int ec_cw = ecc == 0 ? 26 : 15;
    uint8_t root = 1;
    for (int j = 0; j < ec_cw; j++) {
        uint8_t s = 0;
        for (int i = 0; i < 70; i++) s = test_gf_mul(s, root) ^ cw[i];
        assert(s == 0);
        root = test_gf_mul(root, 2);
    }

    assert((cw[0] >> 4) == 4);
    size_t n = ((cw[0] & 0x0F) << 4) | (cw[1] >> 4);
    assert(n == strlen(text));
    for (size_t i = 0; i < n; i++) {
        uint8_t ch = (uint8_t)(((cw[1 + i] & 0x0F) << 4) | (cw[2 + i] >> 4));
        assert(ch == (uint8_t)text[i]);
    }
}

static void join(const char *b, const char *r, const char *want)
{
    char o[128];
    assert(url_join(b, r, o, sizeof o));
    if (strcmp(o, want)) { printf("join %s + %s = %s\n", b, r, o); assert(0); }
}

static void icy_all(size_t step)   // cắt luồng ở mọi kích thước gói đều phải ra cùng kết quả
{
    uint8_t in[200], out[200];
    size_t n = 0, o = 0;
    const char meta[32] = "StreamTitle='Trịnh - A';";
    for (int i = 0; i < 10; i++) in[n++] = i;
    in[n++] = 2; memcpy(in + n, meta, 32); n += 32;
    for (int i = 10; i < 20; i++) in[n++] = i;
    in[n++] = 0;
    for (int i = 20; i < 25; i++) in[n++] = i;
    icy_t s;
    icy_init(&s, 10);
    for (size_t p = 0; p < n; p += step) {
        uint8_t b[200];
        size_t k = n - p < step ? n - p : step;
        memcpy(b, in + p, k);
        k = icy_filter(&s, b, k);
        memcpy(out + o, b, k);
        o += k;
    }
    assert(o == 25);
    for (int i = 0; i < 25; i++) assert(out[i] == i);
    assert(s.title_changed && !strcmp(s.title, "Trịnh - A"));
}

int main(void)
{
    loa_mode_t m;
    assert(mode_decode(0, 1, &m) && m == MODE_SD);
    assert(mode_decode(1, 0, &m) && m == MODE_RADIO);
    assert(mode_decode(1, 1, &m) && m == MODE_BT);
    assert(!mode_decode(0, 0, &m));

    assert(battery_percent(3000) == 0 && battery_percent(3400) == 0 && battery_percent(3500) == 5 && battery_percent(3560) == 10
           && battery_percent(3640) == 20 && battery_percent(3760) == 50 && battery_percent(4100) == 100 && battery_percent(4200) == 100);
    for (int v = 3000; v < 4300; v++) assert(battery_percent(v) <= battery_percent(v + 1));

    int min_mv = 0;
    assert(battery_smooth_percent(1500, -1, &min_mv) == -1 && min_mv == 0);
    int sp = battery_smooth_percent(3720, -1, &min_mv); // 40%
    assert(sp == 40 && min_mv == 3720);
    // Nhiễu tụt nhẹ 10 mV: giữ nguyên 40%
    sp = battery_smooth_percent(3710, sp, &min_mv);
    assert(sp == 40);
    // Tụt thật vượt 12 mV (3702 mV -> 35%, +12 = 3714 -> 38% < 40%): hạ xuống 35%
    sp = battery_smooth_percent(3702, sp, &min_mv);
    assert(sp == 35 && min_mv == 3702);
    // Hồi áp nhẹ +25 mV (không sạc): không được nhảy ngược lên
    sp = battery_smooth_percent(3727, sp, &min_mv);
    assert(sp == 35);
    // Cắm sạc tăng >= +60 mV so với đáy (3702 + 65 = 3767 -> 51%): cho phép tăng
    sp = battery_smooth_percent(3767, sp, &min_mv);
    assert(sp > 35);

    assert(battery_warn_level(-1, 20) == 0 && battery_warn_level(25, 0) == 0);
    assert(battery_warn_level(20, 0) == 20 && battery_warn_level(22, 20) == 20 && battery_warn_level(23, 20) == 0);
    assert(battery_warn_level(10, 20) == 10 && battery_warn_level(12, 10) == 10 && battery_warn_level(13, 10) == 20);
    assert(battery_warn_level(5, 10) == 5 && battery_warn_level(7, 5) == 5 && battery_warn_level(8, 5) == 10);

    assert(volume_gain_q15(-10, 2047) == 0 && volume_gain_q15(0, 2047) == 0);
    assert(volume_gain_q15(100, 0) == 0 && volume_gain_q15(100, -5) == 0);
    assert(volume_gain_q15(1, 2047) == 1);
    assert(volume_gain_q15(50, 2047) == 511);
    assert(volume_gain_q15(100, 2047) == 2047 && volume_gain_q15(150, 2047) == 2047);
    assert(volume_gain_q15(100, 50000) == 32767);
    for (int v = 0; v < 100; v++) assert(volume_gain_q15(v, 2047) <= volume_gain_q15(v + 1, 2047));

    int alpha = audio_hpf_alpha_q14(44100, 150);
    assert(alpha >= 16030 && alpha <= 16050);
    assert(audio_hpf_alpha_q14(44100, 0) == 16384 && audio_hpf_alpha_q14(0, 150) == 16384);
    audio_hpf_t hpf = {0};
    int16_t dc[2000];
    for (int i = 0; i < 2000; i++) dc[i] = 20000;
    audio_hpf_apply(dc, 1000, alpha, &hpf);
    assert(abs(dc[1998]) < 50 && abs(dc[1999]) < 50);
    hpf = (audio_hpf_t){0};
    int16_t hf[64];
    for (int i = 0; i < 32; i++) hf[2 * i] = hf[2 * i + 1] = (i & 1) ? -20000 : 20000;
    int hf_peak = audio_hpf_apply(hf, 32, alpha, &hpf);
    assert(hf_peak > 19000);
    hpf = (audio_hpf_t){0};
    for (int i = 0; i < 32; i++) hf[2 * i] = hf[2 * i + 1] = (i & 1) ? -32768 : 32767;
    assert(audio_hpf_apply(hf, 32, alpha, &hpf) <= 32768);

    int lim = 0;
    int g_hi = audio_limiter_step(4731, 32767, 2500, &lim);
    assert(((int64_t)32767 * g_hi >> 15) <= 2500 && g_hi > 0 && g_hi < 4731);
    int g_rel1 = audio_limiter_step(4731, 8000, 2500, &lim);
    int g_rel2 = audio_limiter_step(4731, 8000, 2500, &lim);
    assert(g_rel1 > g_hi && g_rel2 > g_rel1 && g_rel2 <= 4731);
    assert(audio_limiter_step(0, 8000, 2500, &lim) == 0 && lim == 0);

    assert(name_cmp("2.mp3", "10.mp3") < 0 && name_cmp("a.mp3", "B.mp3") < 0 && name_cmp("A.mp3", "a.MP3") == 0);
    assert(name_cmp("bai 02", "bai 2") && name_cmp("bai 2", "bai 10") < 0 && name_cmp("bai 02", "bai 2") * name_cmp("bai 2", "bai 02") < 0 && name_cmp("a", "ab") < 0 && name_cmp("Đi.mp3", "Z.mp3") > 0);

    assert(valid_upload_name("Nơi này có anh.mp3") && valid_upload_name("a.WAV") && !valid_upload_name("a.flac"));
    assert(!valid_upload_name("../a.mp3") && !valid_upload_name("a/b.mp3") && !valid_upload_name("a.txt") && !valid_upload_name("") && !valid_upload_name("._a.mp3")
           && !valid_upload_name("a\n.mp3") && !valid_upload_name("a?.mp3"));

    uint8_t id3[10] = {'I', 'D', '3', 4, 0, 0, 0, 0, 1, 0x7F};
    assert(id3v2_size(id3, 10) == 128 + 127 + 10 && id3v2_size(id3, 9) == 0);
    id3[6] = 0x80;
    assert(id3v2_size(id3, 10) == 0);

    assert(fmt_sniff((uint8_t *)"\xFF\xFB\x90\x00", 4, FMT_UNKNOWN) == FMT_MP3);
    assert(fmt_sniff((uint8_t *)"\xFF\xF1\x50\x80", 4, FMT_MP3) == FMT_AAC);
    assert(fmt_sniff((uint8_t *)"RIFF", 4, FMT_MP3) == FMT_WAV && fmt_sniff((uint8_t *)"abcd", 4, FMT_MP3) == FMT_MP3);
    uint8_t ts[200] = {0};
    ts[0] = ts[188] = 0x47;
    assert(fmt_sniff(ts, 200, FMT_AAC) == FMT_TS && fmt_sniff(ts, 100, FMT_AAC) == FMT_AAC);

    join("http://h/a/b.m3u8?x=/1", "c.ts?y=2", "http://h/a/c.ts?y=2");
    join("http://h/a/b.m3u8", "/c.ts", "http://h/c.ts");
    join("http://h:8/a/b.m3u8", "https://k/c?u=http://z", "https://k/c?u=http://z");
    join("https://h/a", "//k/c", "https://k/c");
    join("http://h", "c", "http://h/c");
    join("http://h?q", "c", "http://h/c");
    join("http://h/a/b", "c?u=http://z/", "http://h/a/c?u=http://z/");
    char tiny[10];
    assert(!url_join("http://host/a", "bcd", tiny, sizeof tiny));

    for (size_t s = 1; s < 70; s++) icy_all(s);

    playlist_t p;
    char u[64];
    const char *media = "#EXTM3U\r\n#EXT-X-TARGETDURATION:2\r\n#EXT-X-MEDIA-SEQUENCE:63575\r\n\r\n#EXTINF:1.984,\r\nvov3/1.ts?a=b\r\n#EXTINF:1.984,\r\nvov3/2.ts\r\n";
    playlist_parse(media, &p);
    assert(p.is_hls && !p.is_master && !p.ended && p.target_s == 2 && p.first_seq == 63575 && p.count == 2);
    assert(playlist_item(media, 0, u, sizeof u) && !strcmp(u, "vov3/1.ts?a=b") && playlist_item(media, 1, u, sizeof u) && !playlist_item(media, 2, u, sizeof u));
    const char *master = "#EXTM3U\n#EXT-X-STREAM-INF:PROGRAM-ID=1, BANDWIDTH=254000\nhi.m3u8\n#EXT-X-STREAM-INF:AVERAGE-BANDWIDTH=1,BANDWIDTH=72000\nlo.m3u8\n";
    playlist_parse(master, &p);
    assert(p.is_master && playlist_variant(master, u, sizeof u) && !strcmp(u, "lo.m3u8"));
    playlist_parse("#EXTM3U\n#EXT-X-KEY:METHOD=AES-128,URI=\"k\"\n#EXTINF:2,\na.ts\n", &p);
    assert(p.unsupported);
    const char *pls = "[playlist]\nNumberOfEntries=1\nFile1=http://h/s?x=1\nTitle1=Kenh 1.0/2\nLength1=-1\nVersion=2\n";
    playlist_parse(pls, &p);
    assert(!p.is_hls && p.count == 1 && playlist_item(pls, 0, u, sizeof u) && !strcmp(u, "http://h/s?x=1"));

    char c[6];
    utf8_copy(c, sizeof c, "abcấ");   // 'ấ' dài 3 byte, không đủ chỗ
    assert(!strcmp(c, "abc"));

    verify_qr("WIFI:T:WPA;S:LOA-1A2B;P:48201975;;", 0);
    verify_qr("WIFI:T:WPA;S:LOA-FFFF;P:0123456789ABCDEF0123456789;;", 1);
    qr_t q_over;
    assert(!qr_encode("012345678901234567890123456789012345678901234567890123", &q_over));

    wifi_cred_t wl[WIFI_SAVED_MAX] = {0};
    int wn = 0;
    assert(wifi_list_find(wl, wn, "A") == -1);
    assert(wifi_list_upsert(wl, wn, WIFI_SAVED_MAX, "", "12345678") == 0);
    wn = wifi_list_upsert(wl, wn, WIFI_SAVED_MAX, "Nha", "matkhau1");
    wn = wifi_list_upsert(wl, wn, WIFI_SAVED_MAX, "CongTy", "matkhau2");
    assert(wn == 2 && !strcmp(wl[0].ssid, "CongTy") && !strcmp(wl[1].ssid, "Nha"));
    assert(wifi_list_find(wl, wn, "Nha") == 1 && wifi_list_find(wl, wn, "KhongCo") == -1);
    wn = wifi_list_upsert(wl, wn, WIFI_SAVED_MAX, wl[1].ssid, "moi12345");
    assert(wn == 2 && !strcmp(wl[0].ssid, "Nha") && !strcmp(wl[0].pass, "moi12345") && !strcmp(wl[1].ssid, "CongTy"));
    for (int i = 0; i < WIFI_SAVED_MAX; i++) {
        char name[16];
        snprintf(name, sizeof name, "Net%d", i);
        wn = wifi_list_upsert(wl, wn, WIFI_SAVED_MAX, name, NULL);
    }
    assert(wn == WIFI_SAVED_MAX && !strcmp(wl[0].ssid, "Net7") && !strcmp(wl[0].pass, "") && wifi_list_find(wl, wn, "Nha") == -1);
    wn = wifi_list_upsert(wl, wn, WIFI_SAVED_MAX, "12345678901234567890123456789012extra",
                          "012345678901234567890123456789012345678901234567890123456789012extra");
    assert(wn == WIFI_SAVED_MAX && strlen(wl[0].ssid) == 32 && strlen(wl[0].pass) == 63);
    wn = wifi_list_remove(wl, wn, "Net3");
    assert(wn == WIFI_SAVED_MAX - 1 && wifi_list_find(wl, wn, "Net3") == -1);
    wn = wifi_list_remove(wl, wn, "KhongCo");
    assert(wn == WIFI_SAVED_MAX - 1);
    wn = wifi_list_remove(wl, wn, wl[0].ssid);
    wn = wifi_list_remove(wl, wn, wl[wn - 1].ssid);
    assert(wn == WIFI_SAVED_MAX - 3);

    uint8_t hdr[OTA_HDR_LEN] = {0};
    hdr[0] = 0xE9;
    hdr[12] = 5;
    hdr[32] = 0x32; hdr[33] = 0x54; hdr[34] = 0xCD; hdr[35] = 0xAB;
    memcpy(hdr + 80, "loa", 4);
    assert(ota_header_ok(hdr, sizeof hdr, 5, "loa"));
    assert(!ota_header_ok(hdr, OTA_HDR_LEN - 1, 5, "loa"));
    assert(!ota_header_ok(NULL, sizeof hdr, 5, "loa"));
    hdr[0] = 0xEA; assert(!ota_header_ok(hdr, sizeof hdr, 5, "loa")); hdr[0] = 0xE9;
    hdr[12] = 2;    assert(!ota_header_ok(hdr, sizeof hdr, 5, "loa")); hdr[12] = 5;
    hdr[32] = 0;    assert(!ota_header_ok(hdr, sizeof hdr, 5, "loa")); hdr[32] = 0x32;
    memcpy(hdr + 80, "other", 6); assert(!ota_header_ok(hdr, sizeof hdr, 5, "loa"));
    memset(hdr + 80, 'a', 32);    assert(!ota_header_ok(hdr, sizeof hdr, 5, "loa"));
    puts("logic: OK");
}
