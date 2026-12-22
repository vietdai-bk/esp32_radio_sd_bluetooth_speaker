#include "source.h"
#include <fcntl.h>
#include <stdlib.h>
#include <string.h>
#include <strings.h>
#include <sys/stat.h>
#include <unistd.h>
#include "board.h"
#include "esp_crt_bundle.h"
#include "esp_http_client.h"
#include "esp_log.h"
#include "freertos/FreeRTOS.h"
#include "freertos/event_groups.h"
#include "freertos/semphr.h"
#include "freertos/stream_buffer.h"
#include "freertos/task.h"

#define CHUNK 4096
#define PLAYLIST_MAX 8192
#define BIT_RUN  1
#define BIT_IDLE 2

static const char *TAG = "source";
static StreamBufferHandle_t s_sb;
static EventGroupHandle_t s_ev;
static SemaphoreHandle_t s_mtx;
static volatile bool s_abort, s_finished;
static const char *volatile s_error;
static volatile audio_fmt_t s_hint;
static volatile uint32_t s_size, s_start_offset;
static bool s_is_url, s_title_new;
static char s_path[URL_MAX], s_title[128];
static uint8_t s_chunk[CHUNK];
static icy_t s_icy;

// Header HTTP quan tâm của phản hồi gần nhất
static struct { int metaint; char type[48]; char name[64]; } s_hdr;

static bool push(const uint8_t *p, size_t n)
{
    while (n && !s_abort) {
        size_t k = xStreamBufferSend(s_sb, p, n, pdMS_TO_TICKS(100));
        p += k;
        n -= k;
    }
    return !s_abort;
}

static void set_title(const char *t)
{
    xSemaphoreTake(s_mtx, portMAX_DELAY);
    utf8_copy(s_title, sizeof s_title, t);
    s_title_new = true;
    xSemaphoreGive(s_mtx);
}

// ---------------------------------------------------------------- thẻ SD
static const char *run_file(void)
{
    if (!sd_acquire()) return "Không có thẻ SD";
    const char *err = NULL;
    struct stat st;
    int fd = open(s_path, O_RDONLY);
    if (fd < 0 || fstat(fd, &st)) err = "Không mở được file";
    else {
        uint32_t pos = 0, skip;   // bỏ các thẻ ID3v2 (thường chứa ảnh bìa rất lớn)
        while (read(fd, s_chunk, 10) == 10 && (skip = id3v2_size(s_chunk, 10)) && pos + skip < (uint32_t)st.st_size) {
            pos += skip;
            if (lseek(fd, pos, SEEK_SET) < 0) break;
        }
        lseek(fd, pos, SEEK_SET);
        s_size = st.st_size - pos;
        s_hint = fmt_from_name(s_path);
        uint32_t req_off = s_start_offset;
        if (req_off > 0 && s_size > 64) {
            if (req_off >= s_size) req_off = s_size - 1;
            if (s_hint == FMT_WAV && req_off + 44 < s_size) {
                uint8_t whdr[44];
                if (read(fd, whdr, 44) == 44) {
                    uint32_t aligned = (req_off / 4) * 4;
                    push(whdr, 44);
                    lseek(fd, pos + 44 + aligned, SEEK_SET);
                } else {
                    lseek(fd, pos, SEEK_SET);
                }
            } else {
                lseek(fd, pos + req_off, SEEK_SET);
            }
        }
        ssize_t n;
        while ((n = read(fd, s_chunk, CHUNK)) > 0 && push(s_chunk, n)) {}
        if (n < 0) err = "Lỗi đọc thẻ SD";
    }
    if (fd >= 0) close(fd);
    sd_release();
    return err;
}

// ---------------------------------------------------------------- mạng
static esp_err_t on_http(esp_http_client_event_t *e)
{
    if (e->event_id != HTTP_EVENT_ON_HEADER) return ESP_OK;
    if (!strcasecmp(e->header_key, "icy-metaint")) s_hdr.metaint = atoi(e->header_value);
    else if (!strcasecmp(e->header_key, "content-type")) strlcpy(s_hdr.type, e->header_value, sizeof s_hdr.type);
    else if (!strcasecmp(e->header_key, "icy-name")) utf8_copy(s_hdr.name, sizeof s_hdr.name, e->header_value);
    return ESP_OK;
}

static const char *http_open(esp_http_client_handle_t c, const char *url)
{
    esp_http_client_close(c);
    if (esp_http_client_set_url(c, url) != ESP_OK) return "Địa chỉ kênh sai";
    for (int hop = 0; hop < 6 && !s_abort; hop++) {
        memset(&s_hdr, 0, sizeof s_hdr);
        esp_http_client_set_timeout_ms(c, 6000);
        if (esp_http_client_open(c, 0) != ESP_OK) return "Không kết nối được kênh";
        if (esp_http_client_fetch_headers(c) < 0) return "Kênh không trả lời";
        int st = esp_http_client_get_status_code(c);
        if (st == 301 || st == 302 || st == 303 || st == 307 || st == 308) {
            if (esp_http_client_set_redirection(c) != ESP_OK) return "Kênh chuyển hướng lỗi";
            esp_http_client_close(c);
            continue;
        }
        if (st != 200 && st != 206) {
            ESP_LOGW(TAG, "HTTP %d", st);
            return st == 404 ? "Kênh không tồn tại (404)" : "Kênh từ chối kết nối";
        }
        esp_http_client_set_timeout_ms(c, 1000);   // chờ ngắn để lệnh dừng có tác dụng nhanh
        return NULL;
    }
    return "Kênh chuyển hướng quá nhiều";
}

// Đọc thân phản hồi; chịu được 10 s không có dữ liệu. 0 = hết, < 0 = lỗi.
static int http_read(esp_http_client_handle_t c, uint8_t *buf, int max)
{
    for (int i = 0; i < 10 && !s_abort; i++) {
        int n = esp_http_client_read(c, (char *)buf, max);
        if (n != -ESP_ERR_HTTP_EAGAIN) return n;
    }
    return -1;
}

static int http_text(esp_http_client_handle_t c, char *buf, int max)
{
    int len = 0, n;
    while (len < max - 1 && (n = http_read(c, (uint8_t *)buf + len, max - 1 - len)) > 0) len += n;
    buf[len] = 0;
    return len;
}

// Gửi trọn một segment HLS, bỏ thẻ ID3 ở đầu (segment .aac của VOV có thẻ này).
static const char *push_segment(esp_http_client_handle_t c)
{
    int len = 0, n;
    while (len < 10 && (n = http_read(c, s_chunk + len, CHUNK - len)) > 0) len += n;
    uint32_t skip = id3v2_size(s_chunk, len);
    while (len > 0) {
        uint32_t k = skip < (uint32_t)len ? skip : (uint32_t)len;
        skip -= k;
        if (!push(s_chunk + k, len - k)) return NULL;
        len = http_read(c, s_chunk, CHUNK);
    }
    return len < 0 || !esp_http_client_is_complete_data_received(c) ? "Mất kết nối" : NULL;
}

static const char *run_hls(esp_http_client_handle_t c, const char *master, char *text, char *list, char *url)
{
    playlist_t pl;
    uint32_t next = 0;
    bool started = false;
    int fails = 0;
    strcpy(list, master);
    s_hint = FMT_AAC;
    while (!s_abort) {
        const char *err = http_open(c, list);
        if (!err && !http_text(c, text, PLAYLIST_MAX)) err = "Danh sách phát rỗng";
        if (err) {
            if (++fails > 5) return err;
            strcpy(list, master);   // phiên CDN hết hạn: xin lại từ đầu
            vTaskDelay(pdMS_TO_TICKS(1000));
            continue;
        }
        esp_http_client_get_url(c, list, URL_MAX);
        playlist_parse(text, &pl);
        if (pl.unsupported) return "Kênh HLS mã hoá hoặc fMP4, không hỗ trợ";
        if (pl.is_master) {
            if (!playlist_variant(text, url, URL_MAX)) return "Danh sách HLS lỗi";
            char *joined = text;   // đã dùng xong nội dung danh sách
            if (!url_join(list, url, joined, URL_MAX)) return "Địa chỉ HLS quá dài";
            if (++fails > 5) return "Danh sách HLS lồng nhau";
            strcpy(list, joined);
            continue;
        }
        uint32_t end = pl.first_seq + pl.count;
        if (!started || next < pl.first_seq || next > end + 10) {   // mới vào, bị tụt lại, hoặc máy chủ đánh số lại
            next = pl.ended || pl.count <= 3 ? pl.first_seq : end - 3;
            started = true;
        }
        bool got = false;
        for (; next < end && !s_abort; next++) {
            if (!playlist_item(text, next - pl.first_seq, url, URL_MAX)) return "Địa chỉ segment quá dài";
            char *seg = malloc(URL_MAX);
            if (!seg) return "Thiếu bộ nhớ";
            err = url_join(list, url, seg, URL_MAX) ? http_open(c, seg) : "Địa chỉ segment quá dài";
            free(seg);
            if (!err) err = push_segment(c);
            if (err) {
                ESP_LOGW(TAG, "segment %u: %s", (unsigned)next, err);
                if (++fails > 5) return err;
            } else fails = 0;
            got = true;
        }
        if (pl.ended) return NULL;
        if (!got) vTaskDelay(pdMS_TO_TICKS(pl.target_s * 500));
    }
    return NULL;
}

static const char *run_url(void)
{
    esp_http_client_config_t cfg = {
        .url = s_path, .event_handler = on_http, .crt_bundle_attach = esp_crt_bundle_attach, .user_agent = "LoaESP32/1.0",
        .buffer_size = 2048, .buffer_size_tx = 1024, .timeout_ms = 6000, .disable_auto_redirect = true};
    esp_http_client_handle_t c = esp_http_client_init(&cfg);
    char *text = NULL, *url = malloc(URL_MAX * 2);
    const char *err = !c || !url ? "Thiếu bộ nhớ hoặc địa chỉ sai" : NULL;
    if (err) goto out;
    char *list = url + URL_MAX;
    esp_http_client_set_header(c, "Icy-MetaData", "1");
    strcpy(url, s_path);
    for (int depth = 0; depth < 3; depth++) {
        if ((err = http_open(c, url))) goto out;
        esp_http_client_get_url(c, list, URL_MAX);
        size_t path = strcspn(list, "?#");
        bool is_list = strcasestr(s_hdr.type, "mpegurl") || strcasestr(s_hdr.type, "scpls")
            || (path > 4 && !strncasecmp(list + path - 4, ".m3u", 4)) || (path > 5 && !strncasecmp(list + path - 5, ".m3u8", 5))
            || (path > 4 && !strncasecmp(list + path - 4, ".pls", 4));
        if (!is_list) break;
        if (!text && !(text = malloc(PLAYLIST_MAX))) { err = "Thiếu bộ nhớ"; goto out; }
        http_text(c, text, PLAYLIST_MAX);
        playlist_t pl;
        playlist_parse(text, &pl);
        if (pl.is_hls) {
            err = run_hls(c, s_path, text, list, url);
            goto out;
        }
        char *joined = text + PLAYLIST_MAX - URL_MAX;
        if (!playlist_item(text, 0, url, URL_MAX) || !url_join(list, url, joined, URL_MAX)) { err = "Danh sách phát không có kênh"; goto out; }
        strcpy(url, joined);
        if (depth == 2) { err = "Danh sách phát lồng nhau"; goto out; }
    }
    s_hint = strcasestr(s_hdr.type, "aac") ? FMT_AAC : FMT_MP3;
    icy_init(&s_icy, s_hdr.metaint);
    free(text);
    text = NULL;
    int n;
    while ((n = http_read(c, s_chunk, CHUNK)) > 0) {
        n = icy_filter(&s_icy, s_chunk, n);
        if (s_icy.title_changed) {
            s_icy.title_changed = false;
            set_title(s_icy.title);
        }
        if (!push(s_chunk, n)) break;
    }
    if (!s_abort) err = n < 0 || !esp_http_client_is_complete_data_received(c) ? "Mất kết nối" : NULL;
out:
    free(text);
    free(url);
    if (c) esp_http_client_cleanup(c);
    return err;
}

static void task(void *arg)
{
    for (;;) {
        xEventGroupWaitBits(s_ev, BIT_RUN, pdTRUE, pdTRUE, portMAX_DELAY);
        const char *err = s_abort ? NULL : s_is_url ? run_url() : run_file();
        if (err && !s_abort) ESP_LOGW(TAG, "%s: %s", s_path, err);
        s_error = err;
        s_finished = true;
        xEventGroupSetBits(s_ev, BIT_IDLE);
    }
}

void source_init(void)
{
    s_sb = xStreamBufferCreate(SOURCE_BUF, 1);
    s_ev = xEventGroupCreate();
    s_mtx = xSemaphoreCreateMutex();
    assert(s_sb && s_ev && s_mtx);
    xEventGroupSetBits(s_ev, BIT_IDLE);
    xTaskCreate(task, "source", 6144, NULL, 8, NULL);
}

void source_stop(void)
{
    s_abort = true;
    xEventGroupWaitBits(s_ev, BIT_IDLE, pdFALSE, pdTRUE, portMAX_DELAY);
    xStreamBufferReset(s_sb);
}

void source_start_at(const char *path, bool is_url, uint32_t offset)
{
    source_stop();
    strlcpy(s_path, path, sizeof s_path);
    s_is_url = is_url;
    s_error = NULL;
    s_hint = FMT_UNKNOWN;
    s_size = 0;
    s_start_offset = is_url ? 0 : offset;
    s_title[0] = 0;
    s_title_new = false;
    s_finished = s_abort = false;
    xEventGroupClearBits(s_ev, BIT_IDLE);
    xEventGroupSetBits(s_ev, BIT_RUN);
}

void source_start(const char *path, bool is_url)
{
    source_start_at(path, is_url, 0);
}

size_t source_read(uint8_t *buf, size_t max, int ms) { return xStreamBufferReceive(s_sb, buf, max, pdMS_TO_TICKS(ms)); }
size_t source_available(void) { return xStreamBufferBytesAvailable(s_sb); }
bool source_finished(void) { return s_finished; }
const char *source_error(void) { return s_error; }
audio_fmt_t source_hint(void) { return s_hint; }
uint32_t source_size(void) { return s_size; }

bool source_title(char *out, size_t sz)
{
    xSemaphoreTake(s_mtx, portMAX_DELAY);
    bool n = s_title_new;
    if (n) utf8_copy(out, sz, s_title);
    s_title_new = false;
    xSemaphoreGive(s_mtx);
    return n;
}
