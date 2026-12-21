#include "logic.h"
#include <ctype.h>
#include <stdlib.h>
#include <string.h>
#include <strings.h>

bool mode_decode(bool c, bool d, loa_mode_t *out)
{
    if (!c && !d) return false;
    *out = !c ? MODE_SD : !d ? MODE_RADIO : MODE_BT;
    return true;
}

int battery_percent(int mv)
{
    static const struct { short mv, pct; } T[] = {
        {3400, 0}, {3500, 5}, {3560, 10}, {3640, 20}, {3700, 35},
        {3760, 50}, {3830, 65}, {3920, 80}, {4010, 92}, {4100, 100}};
    const int n = sizeof T / sizeof *T;
    if (mv <= T[0].mv) return 0;
    for (int i = 1; i < n; i++)
        if (mv < T[i].mv)
            return T[i - 1].pct + (mv - T[i - 1].mv) * (T[i].pct - T[i - 1].pct) / (T[i].mv - T[i - 1].mv);
    return 100;
}

int battery_smooth_percent(int mv, int prev_pct, int *min_mv)
{
    if (mv <= 2000) {
        if (min_mv) *min_mv = 0;
        return -1;
    }
    int pct = battery_percent(mv);
    if (prev_pct < 0 || !min_mv) {
        if (min_mv) *min_mv = mv;
        return pct;
    }
    if (*min_mv <= 0 || mv < *min_mv) *min_mv = mv;
    if (pct < prev_pct) {
        // Chỉ cho phép tụt khi điện áp giảm vượt vùng trễ 12 mV
        return battery_percent(mv + 12) < prev_pct ? pct : prev_pct;
    }
    if (pct > prev_pct) {
        // Chặn nhảy % lên do hồi áp; chỉ tăng khi có áp sạc rõ rệt (+60 mV so với đáy)
        if (mv >= *min_mv + 60) {
            *min_mv = mv - 45;
            return pct;
        }
        return prev_pct;
    }
    return prev_pct;
}

int battery_warn_level(int pct, int prev)
{
    if (pct < 0) return 0;
    if (pct <= 5 || (prev == 5 && pct < 8)) return 5;
    if (pct <= 10 || (prev == 10 && pct < 13)) return 10;
    if (pct <= 20 || (prev == 20 && pct < 23)) return 20;
    return 0;
}

int volume_gain_q15(int percent, int max_gain_q15)
{
    if (percent <= 0 || max_gain_q15 <= 0) return 0;
    if (percent > 100) percent = 100;
    if (max_gain_q15 > 32767) max_gain_q15 = 32767;
    int g = (int)((int64_t)percent * percent * max_gain_q15 / 10000);
    return g > 0 ? g : 1;
}

int audio_hpf_alpha_q14(uint32_t sample_rate, uint32_t cutoff_hz)
{
    if (!sample_rate || !cutoff_hz) return 16384;
    uint64_t w = (uint64_t)cutoff_hz * 6283ULL / 1000ULL;
    return (int)((16384ULL * sample_rate) / (sample_rate + w));
}

int audio_hpf_apply(int16_t *stereo, size_t frames, int alpha_q14, audio_hpf_t *st)
{
    int peak = 0;
    for (size_t i = 0; i < frames; i++) {
        for (int c = 0; c < 2; c++) {
            int32_t x = stereo[2 * i + c];
            int32_t y = (alpha_q14 * (st->y[c] + x - st->x[c])) / 16384;
            if (y > 32767) y = 32767;
            else if (y < -32768) y = -32768;
            st->x[c] = x;
            st->y[c] = y;
            stereo[2 * i + c] = (int16_t)y;
            int a = abs(y);
            if (a > peak) peak = a;
        }
    }
    return peak;
}

int audio_limiter_step(int desired_gain, int peak, int peak_limit_q15, int *state_gain)
{
    if (desired_gain <= 0) {
        *state_gain = 0;
        return 0;
    }
    int max_allowed = desired_gain;
    if (peak_limit_q15 > 0 && peak > 0 && ((int64_t)peak * desired_gain >> 15) > peak_limit_q15) {
        max_allowed = (int)((int64_t)peak_limit_q15 * 32768 / peak);
    }
    if (max_allowed < *state_gain) {
        *state_gain = max_allowed;
    } else {
        int diff = max_allowed - *state_gain;
        int step = diff / 16;
        *state_gain += step ? step : (diff > 0 ? 1 : 0);
    }
    return *state_gain < max_allowed ? *state_gain : max_allowed;
}

int name_cmp(const char *a, const char *b)
{
    const char *a0 = a, *b0 = b;
    while (*a && *b) {
        if (isdigit((unsigned char)*a) && isdigit((unsigned char)*b)) {
            while (*a == '0') a++;
            while (*b == '0') b++;
            size_t la = strspn(a, "0123456789"), lb = strspn(b, "0123456789");
            if (la != lb) return la < lb ? -1 : 1;
            int r = strncmp(a, b, la);
            if (r) return r;
            a += la;
            b += lb;
        } else {
            int r = tolower((unsigned char)*a) - tolower((unsigned char)*b);
            if (r) return r;
            a++;
            b++;
        }
    }
    if (*a || *b) return (unsigned char)*a - (unsigned char)*b;
    return strcasecmp(a0, b0);   // "01" và "1" là hai bài khác nhau, không được coi là trùng
}

audio_fmt_t fmt_from_name(const char *name)
{
    const char *e = strrchr(name, '.');
    if (!e) return FMT_UNKNOWN;
    if (!strcasecmp(e, ".mp3")) return FMT_MP3;
    if (!strcasecmp(e, ".aac")) return FMT_AAC;
    if (!strcasecmp(e, ".wav")) return FMT_WAV;
    return FMT_UNKNOWN;
}

bool is_audio_file(const char *name)
{
    return name[0] != '.' && fmt_from_name(name) != FMT_UNKNOWN;   // "._x.mp3" là file rác của macOS
}

bool valid_upload_name(const char *name)
{
    size_t n = strlen(name);
    if (n == 0 || n > 200 || !is_audio_file(name)) return false;
    for (const unsigned char *p = (const unsigned char *)name; *p; p++)
        if (*p < 0x20 || *p == 0x7f || strchr("/\\:*?\"<>|", *p)) return false;
    return true;
}

uint32_t id3v2_size(const uint8_t *p, size_t n)
{
    if (n < 10 || memcmp(p, "ID3", 3) || ((p[6] | p[7] | p[8] | p[9]) & 0x80)) return 0;
    uint32_t s = (uint32_t)p[6] << 21 | (uint32_t)p[7] << 14 | (uint32_t)p[8] << 7 | p[9];
    return s + 10 + (p[5] & 0x10 ? 10 : 0);
}

audio_fmt_t fmt_sniff(const uint8_t *p, size_t n, audio_fmt_t hint)
{
    if (n >= 4 && !memcmp(p, "RIFF", 4)) return FMT_WAV;
    if (n > 188 && p[0] == 0x47 && p[188] == 0x47) return FMT_TS;
    if (n >= 2 && p[0] == 0xFF && (p[1] & 0xF6) == 0xF0) return FMT_AAC;   // ADTS: layer = 0
    if (n >= 3 && p[0] == 0xFF && (p[1] & 0xE0) == 0xE0 && (p[1] & 0x06) && (p[2] & 0xF0) != 0xF0) return FMT_MP3;
    return hint;
}

bool url_join(const char *base, const char *rel, char *out, size_t sz)
{
    size_t keep;
    const char *host = strstr(base, "://");
    if (!host) return false;
    if (!strncasecmp(rel, "http://", 7) || !strncasecmp(rel, "https://", 8)) keep = 0;
    else if (!strncmp(rel, "//", 2)) keep = host - base + 1;                           // "http:"
    else {
        host += 3;
        size_t path_end = strcspn(base, "?#"), host_end = host - base + strcspn(host, "/?#");
        if (rel[0] == '/') keep = host_end;
        else {
            for (keep = path_end; keep > host_end && base[keep - 1] != '/'; keep--) {}
            if (keep == host_end) {                                                    // URL gốc không có đường dẫn
                if (keep + 1 + strlen(rel) >= sz) return false;
                memcpy(out, base, keep);
                out[keep] = '/';
                strcpy(out + keep + 1, rel);
                return true;
            }
        }
    }
    if (keep + strlen(rel) >= sz) return false;
    memcpy(out, base, keep);
    strcpy(out + keep, rel);
    return true;
}

void icy_init(icy_t *s, int metaint)
{
    memset(s, 0, sizeof *s);
    s->metaint = s->until_meta = metaint > 0 ? metaint : 0;
    s->meta_left = -1;
}

static void icy_title(icy_t *s)
{
    char *p = strstr(s->meta, "StreamTitle='");
    if (!p) return;
    p += 13;
    char *e = strstr(p, "';");
    if (e) *e = 0;
    char t[sizeof s->title];
    utf8_copy(t, sizeof t, p);
    if (strcmp(t, s->title)) {
        strcpy(s->title, t);
        s->title_changed = true;
    }
}

size_t icy_filter(icy_t *s, uint8_t *buf, size_t len)
{
    if (!s->metaint) return len;
    size_t in = 0, out = 0;
    while (in < len) {
        if (s->until_meta > 0) {
            size_t n = len - in < (size_t)s->until_meta ? len - in : (size_t)s->until_meta;
            memmove(buf + out, buf + in, n);
            in += n;
            out += n;
            s->until_meta -= n;
        } else if (s->meta_left < 0) {
            s->meta_left = buf[in++] * 16;
            s->meta_pos = 0;
            if (!s->meta_left) {
                s->meta_left = -1;
                s->until_meta = s->metaint;
            }
        } else {
            if (s->meta_pos < (int)sizeof s->meta - 1) s->meta[s->meta_pos++] = buf[in];
            in++;
            if (--s->meta_left == 0) {
                s->meta[s->meta_pos] = 0;
                icy_title(s);
                s->meta_left = -1;
                s->until_meta = s->metaint;
            }
        }
    }
    return out;
}

// Duyệt từng dòng; *p trỏ tới dòng kế tiếp.
static bool next_line(const char **p, const char **line, size_t *n)
{
    if (!**p) return false;
    *line = *p;
    *n = strcspn(*p, "\r\n");
    *p += *n;
    *p += strspn(*p, "\r\n");
    return true;
}

static bool starts(const char *line, size_t n, const char *tag)
{
    size_t t = strlen(tag);
    return n >= t && !strncmp(line, tag, t);
}

// Phần URL của một dòng: m3u là cả dòng, pls là "File1=URL".
static bool line_url(const char *line, size_t n, const char **url, size_t *un)
{
    while (n && isspace((unsigned char)*line)) line++, n--;
    while (n && isspace((unsigned char)line[n - 1])) n--;
    if (!n || *line == '#' || *line == '[') return false;
    if (n > 4 && !strncasecmp(line, "File", 4) && isdigit((unsigned char)line[4])) {
        const char *eq = memchr(line, '=', n);
        if (!eq) return false;
        n -= eq + 1 - line;
        line = eq + 1;
    } else if (memchr(line, '=', n) && !memchr(line, '/', n) && !memchr(line, '.', n)) return false;   // Title1=..., NumberOfEntries=1
    else if (n > 5 && (!strncasecmp(line, "Title", 5) || !strncasecmp(line, "Length", 6)) && memchr(line, '=', n)) return false;
    *url = line;
    *un = n;
    return n > 0;
}

void playlist_parse(const char *text, playlist_t *o)
{
    const char *p = text, *l, *u;
    size_t n, un;
    memset(o, 0, sizeof *o);
    o->target_s = 5;
    while (next_line(&p, &l, &n)) {
        if (starts(l, n, "#EXT-X-")) o->is_hls = true;
        if (starts(l, n, "#EXT-X-STREAM-INF")) o->is_master = true;
        else if (starts(l, n, "#EXT-X-TARGETDURATION:")) o->target_s = atoi(l + 22);
        else if (starts(l, n, "#EXT-X-MEDIA-SEQUENCE:")) o->first_seq = strtoul(l + 22, NULL, 10);
        else if (starts(l, n, "#EXT-X-ENDLIST")) o->ended = true;
        else if (starts(l, n, "#EXT-X-MAP")) o->unsupported = true;                                     // fMP4
        else if (starts(l, n, "#EXT-X-KEY") && !starts(l, n, "#EXT-X-KEY:METHOD=NONE")) o->unsupported = true;   // mã hoá
        else if (line_url(l, n, &u, &un)) o->count++;
    }
    if (o->target_s < 1) o->target_s = 1;
    if (o->target_s > 30) o->target_s = 30;
}

static bool copy_n(char *out, size_t sz, const char *s, size_t n)
{
    if (n >= sz) return false;
    memcpy(out, s, n);
    out[n] = 0;
    return true;
}

bool playlist_item(const char *text, int i, char *out, size_t sz)
{
    const char *p = text, *l, *u;
    size_t n, un;
    while (next_line(&p, &l, &n))
        if (line_url(l, n, &u, &un) && i-- == 0) return copy_n(out, sz, u, un);
    return false;
}

bool playlist_variant(const char *text, char *out, size_t sz)
{
    const char *p = text, *l, *u;
    size_t n, un;
    long bw = -1, best = -1;
    while (next_line(&p, &l, &n)) {
        if (starts(l, n, "#EXT-X-STREAM-INF")) {
            bw = 0;
            for (const char *q = l; q + 10 < l + n; q++)
                if (!strncmp(q, "BANDWIDTH=", 10) && (q[-1] == ':' || q[-1] == ',' || q[-1] == ' ')) bw = atol(q + 10);
        } else if (bw >= 0 && line_url(l, n, &u, &un)) {
            if ((best < 0 || bw < best) && copy_n(out, sz, u, un)) best = bw;
            bw = -1;
        }
    }
    return best >= 0;
}

void utf8_copy(char *dst, size_t sz, const char *src)
{
    size_t n = strlen(src);
    if (n >= sz) {
        n = sz - 1;
        while (n && ((unsigned char)src[n] & 0xC0) == 0x80) n--;
    }
    memmove(dst, src, n);
    dst[n] = 0;
}

int wifi_list_find(const wifi_cred_t *list, int n, const char *ssid)
{
    if (!list || n <= 0 || !ssid || !ssid[0]) return -1;
    for (int i = 0; i < n; i++)
        if (!strcmp(list[i].ssid, ssid)) return i;
    return -1;
}

int wifi_list_upsert(wifi_cred_t *list, int n, int max, const char *ssid, const char *pass)
{
    if (!list || max <= 0 || !ssid || !ssid[0]) return n;
    if (n < 0) n = 0;
    if (n > max) n = max;

    wifi_cred_t item = {0};
    size_t sl = strnlen(ssid, sizeof item.ssid - 1);
    memcpy(item.ssid, ssid, sl);
    if (pass) {
        size_t pl = strnlen(pass, sizeof item.pass - 1);
        memcpy(item.pass, pass, pl);
    }

    int idx = wifi_list_find(list, n, item.ssid);
    int move_cnt, new_n;
    if (idx >= 0) {
        move_cnt = idx;
        new_n = n;
    } else {
        new_n = n < max ? n + 1 : max;
        move_cnt = new_n - 1;
    }
    if (move_cnt > 0) memmove(&list[1], &list[0], (size_t)move_cnt * sizeof *list);
    list[0] = item;
    return new_n;
}

int wifi_list_remove(wifi_cred_t *list, int n, const char *ssid)
{
    int idx = wifi_list_find(list, n, ssid);
    if (idx < 0) return n;
    if (idx < n - 1) memmove(&list[idx], &list[idx + 1], (size_t)(n - idx - 1) * sizeof *list);
    memset(&list[n - 1], 0, sizeof *list);
    return n - 1;
}

bool ota_header_ok(const uint8_t *buf, size_t len, uint16_t want_chip_id, const char *want_project)
{
    if (!buf || len < OTA_HDR_LEN) return false;
    if (buf[0] != 0xE9) return false;
    uint16_t chip_id = (uint16_t)buf[12] | ((uint16_t)buf[13] << 8);
    if (chip_id != want_chip_id) return false;
    uint32_t app_magic = (uint32_t)buf[32] | ((uint32_t)buf[33] << 8) | ((uint32_t)buf[34] << 16) | ((uint32_t)buf[35] << 24);
    if (app_magic != 0xABCD5432u) return false;
    if (want_project && want_project[0]) {
        const char *proj = (const char *)(buf + 80);
        size_t plen = strnlen(proj, 32);
        if (plen >= 32 || strcmp(proj, want_project)) return false;
    }
    return true;
}
