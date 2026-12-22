#include "web.h"
#include <dirent.h>
#include <fcntl.h>
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>
#include "app.h"
#include "board.h"
#include "cJSON.h"
#include "esp_http_server.h"
#include "esp_log.h"
#include "esp_system.h"
#include "freertos/FreeRTOS.h"
#include "net.h"
#include "ota.h"
#include "sdkconfig.h"
#include "store.h"
#include "ui.h"

static const char *TAG = "web";
extern const char index_html[] asm("_binary_index_html_start");
#define PART SD_MOUNT "/upload.part"
#define PATH_SZ 300

// ---------------------------------------------------------------- log
#define LOG_SZ 4096
static char s_log[LOG_SZ];
static unsigned s_log_pos;
static portMUX_TYPE s_log_mux = portMUX_INITIALIZER_UNLOCKED;

static int log_hook(const char *fmt, va_list ap)
{
    char line[200];
    va_list ap2;
    va_copy(ap2, ap);
    int n = vsnprintf(line, sizeof line, fmt, ap2);
    va_end(ap2);
    if (n > (int)sizeof line - 1) n = sizeof line - 1;
    portENTER_CRITICAL(&s_log_mux);
    for (int i = 0; i < n; i++) s_log[s_log_pos++ % LOG_SZ] = line[i];
    portEXIT_CRITICAL(&s_log_mux);
    return vprintf(fmt, ap);
}

void web_log_init(void) { esp_log_set_vprintf(log_hook); }

// ---------------------------------------------------------------- tiện ích
static esp_err_t fail(httpd_req_t *r, const char *status, const char *msg)
{
    httpd_resp_set_status(r, status);
    httpd_resp_set_type(r, "text/plain; charset=utf-8");
    httpd_resp_sendstr(r, msg);
    return ESP_OK;
}

static esp_err_t send_json(httpd_req_t *r, cJSON *j)
{
    char *s = j ? cJSON_PrintUnformatted(j) : NULL;
    cJSON_Delete(j);
    if (!s) return fail(r, "500 Internal Server Error", "Thiếu bộ nhớ");
    httpd_resp_set_type(r, "application/json");
    httpd_resp_set_hdr(r, "Cache-Control", "no-store");
    esp_err_t e = httpd_resp_sendstr(r, s);
    free(s);
    return e;
}

static esp_err_t ok(httpd_req_t *r) { return httpd_resp_sendstr(r, "ok"); }

// Trang web lạ không gửi được header riêng này tới loa (trình duyệt chặn), nên không điều khiển lén được.
static bool same_site(httpd_req_t *r) { return httpd_req_get_hdr_value_len(r, "X-Loa") > 0; }

static cJSON *read_json(httpd_req_t *r, size_t max)
{
    if (!same_site(r) || r->content_len == 0 || r->content_len > max) return NULL;
    char *b = malloc(r->content_len + 1);
    size_t got = 0;
    while (b && got < r->content_len) {
        int n = httpd_req_recv(r, b + got, r->content_len - got);
        if (n == HTTPD_SOCK_ERR_TIMEOUT) continue;
        if (n <= 0) { free(b); return NULL; }
        got += n;
    }
    if (!b) return NULL;
    b[got] = 0;
    cJSON *j = cJSON_Parse(b);
    free(b);
    return j;
}

static const char *jstr(const cJSON *j, const char *k)
{
    const char *s = cJSON_GetStringValue(cJSON_GetObjectItem(j, k));
    return s ? s : "";
}

static bool url_decode(char *s)
{
    char *o = s;
    for (; *s; s++) {
        if (*s != '%') { *o++ = *s; continue; }
        unsigned v;
        char h[3] = {s[1], s[1] ? s[2] : 0, 0};
        if (strspn(h, "0123456789abcdefABCDEF") != 2 || sscanf(h, "%x", &v) != 1 || !v) return false;
        *o++ = v;
        s += 2;
    }
    *o = 0;
    return true;
}

// ---------------------------------------------------------------- các trang
static esp_err_t h_index(httpd_req_t *r)
{
    httpd_resp_set_type(r, "text/html; charset=utf-8");
    httpd_resp_set_hdr(r, "Cache-Control", "no-store");
    return httpd_resp_sendstr(r, index_html);
}

static esp_err_t h_status(httpd_req_t *r)
{
    static const char *MODE[] = {"sd", "radio", "bt"}, *ST[] = {"stopped", "connecting", "buffering", "playing", "paused"};
    static app_status_t a;       // httpd chỉ có một task
    net_status_t n;
    app_status(&a);
    net_status(&n);
    cJSON *j = cJSON_CreateObject();
    cJSON_AddStringToObject(j, "mode", MODE[a.mode]);
    cJSON_AddStringToObject(j, "state", ST[a.pl.state]);
    cJSON_AddStringToObject(j, "name", a.name);
    cJSON_AddStringToObject(j, "title", a.pl.title);
    cJSON_AddStringToObject(j, "error", a.error);
    cJSON_AddStringToObject(j, "codec", a.pl.codec);
    cJSON_AddNumberToObject(j, "kbps", a.pl.kbps);
    cJSON_AddNumberToObject(j, "rate", a.pl.sample_rate);
    cJSON_AddNumberToObject(j, "elapsed", a.pl.elapsed_ms / 1000);
    cJSON_AddNumberToObject(j, "total", a.pl.total_ms / 1000);
    cJSON_AddNumberToObject(j, "index", a.index);
    cJSON_AddNumberToObject(j, "count", a.total);
    cJSON_AddNumberToObject(j, "volume", a.volume);
    cJSON_AddNumberToObject(j, "bat_mv", a.bat_mv);
    cJSON_AddNumberToObject(j, "bat", a.bat_pct);
    cJSON_AddNumberToObject(j, "bat_warn", a.bat_warn);
    cJSON_AddBoolToObject(j, "bat_low", a.bat_low);
    cJSON_AddBoolToObject(j, "sd", a.sd_ok);
    cJSON_AddBoolToObject(j, "pcf", a.pcf_ok);
    cJSON_AddBoolToObject(j, "online", n.online);
    cJSON_AddStringToObject(j, "ip", n.ip);
    cJSON_AddStringToObject(j, "ssid", n.ssid);
    cJSON_AddNumberToObject(j, "heap", esp_get_free_heap_size());
    cJSON_AddNumberToObject(j, "heap_min", esp_get_minimum_free_heap_size());
    return send_json(r, j);
}

static esp_err_t h_cmd(httpd_req_t *r)
{
    cJSON *j = read_json(r, 1024);
    if (!j) return fail(r, "400 Bad Request", "Yêu cầu sai");
    const char *c = jstr(j, "cmd"), *err = NULL;
    const cJSON *v = cJSON_GetObjectItem(j, "value");
    app_status_t *a = malloc(sizeof *a);
    bool sent = false;
    if (!a) err = "Thiếu bộ nhớ";
    else {
        app_status(a);
        if (a->bat_low && strcmp(c, "volume")) err = "Pin yếu, hãy sạc";
        else if (!strcmp(c, "volume") && cJSON_IsNumber(v)) sent = app_post(EV_VOLUME, v->valueint, NULL);
        else if (a->mode == MODE_BT) err = "Đang ở chế độ Bluetooth, hãy điều khiển trên điện thoại";
        else if (!strcmp(c, "mode") && cJSON_IsString(v) && (!strcmp(v->valuestring, "sd") || !strcmp(v->valuestring, "radio")))
            sent = app_post(EV_MODE, !strcmp(v->valuestring, "sd") ? MODE_SD : MODE_RADIO, NULL);
        else if (!strcmp(c, "toggle")) sent = app_post(EV_TOGGLE, 0, NULL);
        else if (!strcmp(c, "next")) sent = app_post(EV_NEXT, 0, NULL);
        else if (!strcmp(c, "prev")) sent = app_post(EV_PREV, 0, NULL);
        else if (!strcmp(c, "file") && cJSON_IsString(v) && valid_upload_name(v->valuestring)) {
            if (a->mode != MODE_SD) err = "Hãy xoay núm sang Thẻ nhớ";
            else sent = app_post(EV_PLAY_FILE, 0, v->valuestring);
        } else if (!strcmp(c, "station") && cJSON_IsNumber(v)) {
            if (a->mode != MODE_RADIO) err = "Hãy xoay núm sang Radio";
            else sent = app_post(EV_PLAY_STATION, v->valueint, NULL);
        } else if (!strcmp(c, "seek") && cJSON_IsNumber(v)) {
            if (a->mode != MODE_SD) err = "Chỉ tua được khi phát nhạc từ thẻ nhớ";
            else sent = app_post(EV_SEEK, v->valueint, NULL);
        } else err = "Lệnh không hợp lệ";
    }
    free(a);
    cJSON_Delete(j);
    if (err) return fail(r, "409 Conflict", err);
    return sent ? ok(r) : fail(r, "503 Service Unavailable", "Loa đang bận, thử lại");
}

static esp_err_t h_files(httpd_req_t *r)
{
    if (!sd_acquire()) return fail(r, "404 Not Found", "Chưa có thẻ SD");
    httpd_resp_set_type(r, "application/json");
    httpd_resp_set_hdr(r, "Cache-Control", "no-store");
    DIR *d = opendir(SD_MOUNT);
    char path[PATH_SZ];
    bool first = true;
    esp_err_t e = httpd_resp_sendstr_chunk(r, "[");
    for (struct dirent *f; e == ESP_OK && d && (f = readdir(d));) {
        struct stat st = {0};
        if (f->d_type == DT_DIR || !is_audio_file(f->d_name)) continue;
        snprintf(path, sizeof path, SD_MOUNT "/%s", f->d_name);
        stat(path, &st);
        cJSON *j = cJSON_CreateObject();
        cJSON_AddStringToObject(j, "n", f->d_name);
        cJSON_AddNumberToObject(j, "s", (double)st.st_size);
        char *s = cJSON_PrintUnformatted(j);
        cJSON_Delete(j);
        if (!s) break;
        if (!first) e = httpd_resp_sendstr_chunk(r, ",");
        if (e == ESP_OK) e = httpd_resp_sendstr_chunk(r, s);
        first = false;
        free(s);
    }
    if (d) closedir(d);
    sd_release();
    if (e == ESP_OK) e = httpd_resp_sendstr_chunk(r, "]");
    return e == ESP_OK ? httpd_resp_sendstr_chunk(r, NULL) : e;
}

static const char *save_body(httpd_req_t *r, char *buf, size_t sz)
{
    int fd = open(PART, O_WRONLY | O_CREAT | O_TRUNC, 0644);
    if (fd < 0) return "Không ghi được lên thẻ SD";
    const char *err = NULL;
    int idle = 0;
    size_t left = r->content_len;
    while (left && !err) {
        size_t fill = 0, want = left < sz ? left : sz;    // gom đủ khối rồi mới ghi: thẻ SD ghi khối lớn nhanh hơn nhiều
        while (fill < want) {
            int n = httpd_req_recv(r, buf + fill, want - fill);
            if (n == HTTPD_SOCK_ERR_TIMEOUT && ++idle < 4) continue;
            if (n <= 0) { err = "Mất kết nối khi tải lên"; break; }
            idle = 0;
            fill += n;
        }
        if (!err && write(fd, buf, fill) != (ssize_t)fill) err = "Thẻ SD đầy hoặc bị lỗi";
        left -= fill;
    }
    if (close(fd) && !err) err = "Thẻ SD đầy hoặc bị lỗi";
    return err;
}

static esp_err_t h_upload(httpd_req_t *r)
{
    char name[640], path[PATH_SZ], *q = malloc(CONFIG_HTTPD_MAX_URI_LEN + 1), *buf = NULL;
    const char *err = NULL, *status = "400 Bad Request";
    bool locked = false;
    if (!same_site(r) || !q || httpd_req_get_url_query_str(r, q, CONFIG_HTTPD_MAX_URI_LEN) != ESP_OK
        || httpd_query_key_value(q, "name", name, sizeof name) != ESP_OK || !url_decode(name) || !valid_upload_name(name))
        err = "Tên file không hợp lệ (chỉ nhận mp3, aac, wav)";
    else if (!r->content_len) err = "File rỗng";
    else if (!(locked = sd_acquire())) err = "Chưa có thẻ SD", status = "404 Not Found";
    else if (app_is_current_file(name)) err = "Bài này đang phát, hãy chuyển bài khác rồi tải lại", status = "409 Conflict";
    else if (!(buf = malloc(8192))) err = "Thiếu bộ nhớ", status = "503 Service Unavailable";
    else {
        status = "507 Insufficient Storage";
        err = save_body(r, buf, 8192);
        if (!err) {
            snprintf(path, sizeof path, SD_MOUNT "/%.255s", name);
            struct stat st;
            if (!stat(path, &st) && unlink(path)) err = "Không thay được file cũ (đang phát?)", status = "409 Conflict";
            else if (rename(PART, path)) err = "Không đổi được tên file trên thẻ";
        }
        if (err) unlink(PART);
    }
    if (locked) sd_release();
    free(buf);
    free(q);
    if (!err) {
        ESP_LOGI(TAG, "đã nhận %s (%u byte)", name, (unsigned)r->content_len);
        return ok(r);
    }
    ESP_LOGW(TAG, "tải lên: %s", err);
    fail(r, status, err);
    // Trả ESP_OK thì httpd đọc bỏ phần thân còn lại, trình duyệt mới nhận được thông báo; file lớn thì đóng luôn cho nhanh
    return r->content_len <= 512 * 1024 ? ESP_OK : ESP_FAIL;
}

static esp_err_t h_delete(httpd_req_t *r)
{
    cJSON *j = read_json(r, 1024);
    char path[PATH_SZ];
    const char *name = jstr(j, "name"), *err = NULL;
    if (!valid_upload_name(name)) err = "Tên file không hợp lệ";
    else if (app_is_current_file(name)) err = "Bài này đang phát, hãy chuyển bài khác rồi xoá";
    else if (!sd_acquire()) err = "Chưa có thẻ SD";
    else {
        snprintf(path, sizeof path, SD_MOUNT "/%.255s", name);
        if (unlink(path)) err = "Không xoá được file";
        else ESP_LOGI(TAG, "đã xoá %s", name);
        sd_release();
    }
    cJSON_Delete(j);
    return err ? fail(r, "409 Conflict", err) : ok(r);
}

static esp_err_t h_stations_get(httpd_req_t *r)
{
    cJSON *a = cJSON_CreateArray();
    station_t *s = malloc(sizeof *s);
    for (int i = 0; s && i < stations_count(); i++) {
        if (!stations_get(i, s)) continue;
        cJSON *o = cJSON_CreateObject();
        cJSON_AddStringToObject(o, "name", s->name);
        cJSON_AddStringToObject(o, "url", s->url);
        cJSON_AddItemToArray(a, o);
    }
    free(s);
    return send_json(r, a);
}

static esp_err_t h_stations_set(httpd_req_t *r)
{
    cJSON *a = read_json(r, 12 * 1024), *o;
    int n = cJSON_GetArraySize(a), i = 0;
    const char *err = NULL;
    if (!cJSON_IsArray(a)) err = "Yêu cầu sai";
    else if (n > STATIONS_MAX) err = "Tối đa 24 kênh";
    station_t *l = err || !n ? NULL : calloc(n, sizeof *l);
    if (!err && n && !l) err = "Thiếu bộ nhớ, hãy dừng phát rồi thử lại";
    if (!err) cJSON_ArrayForEach(o, a) {
        const char *name = jstr(o, "name"), *url = jstr(o, "url");
        if (!name[0] || strchr(name, '\n')) err = "Thiếu tên kênh";
        else if ((strncmp(url, "http://", 7) && strncmp(url, "https://", 8)) || strlen(url) >= URL_MAX || strpbrk(url, " \r\n\t"))
            err = "Địa chỉ kênh phải bắt đầu bằng http:// hoặc https://";
        if (err) break;
        utf8_copy(l[i].name, sizeof l[i].name, name);
        strcpy(l[i++].url, url);
    }
    if (!err && !stations_set(l, n)) err = "Không lưu được (bộ nhớ cấu hình đầy)";
    free(l);
    cJSON_Delete(a);
    return err ? fail(r, "400 Bad Request", err) : ok(r);
}

static esp_err_t h_wifi(httpd_req_t *r)
{
    cJSON *j = read_json(r, 512);
    const char *ssid = jstr(j, "ssid"), *pass = jstr(j, "pass");
    size_t sl = strlen(ssid), pl = strlen(pass);
    esp_err_t e;
    if (!sl || sl > 32) e = fail(r, "400 Bad Request", "Tên Wi-Fi dài 1-32 ký tự");
    else if (pl && (pl < 8 || pl > 63)) e = fail(r, "400 Bad Request", "Mật khẩu Wi-Fi dài 8-63 ký tự");
    else {
        e = ok(r);                                  // trả lời trước, vì kết nối sắp bị ngắt
        vTaskDelay(pdMS_TO_TICKS(300));
        net_set_wifi(ssid, pass);
    }
    cJSON_Delete(j);
    return e;
}

static esp_err_t h_wifi_get(httpd_req_t *r)
{
    wifi_cred_t *l = malloc(WIFI_SAVED_MAX * sizeof *l);
    if (!l) return fail(r, "503 Service Unavailable", "Thiếu bộ nhớ");
    int n = wifi_saved_load(l, WIFI_SAVED_MAX);
    cJSON *a = cJSON_CreateArray();
    for (int i = 0; a && i < n; i++) cJSON_AddItemToArray(a, cJSON_CreateString(l[i].ssid));
    free(l);
    return send_json(r, a);
}

static esp_err_t h_wifi_use(httpd_req_t *r)
{
    cJSON *j = read_json(r, 512);
    const char *ssid = jstr(j, "ssid");
    size_t sl = strlen(ssid);
    wifi_cred_t cred;
    esp_err_t e;
    if (!sl || sl > 32) e = fail(r, "400 Bad Request", "Tên Wi-Fi không hợp lệ");
    else if (!wifi_saved_get(ssid, &cred)) e = fail(r, "404 Not Found", "Không tìm thấy Wi-Fi đã lưu");
    else {
        e = ok(r);
        vTaskDelay(pdMS_TO_TICKS(300));
        net_set_wifi(cred.ssid, cred.pass);
    }
    cJSON_Delete(j);
    return e;
}

static esp_err_t h_wifi_del(httpd_req_t *r)
{
    cJSON *j = read_json(r, 512);
    const char *ssid = jstr(j, "ssid");
    size_t sl = strlen(ssid);
    esp_err_t e;
    if (!sl || sl > 32) e = fail(r, "400 Bad Request", "Tên Wi-Fi không hợp lệ");
    else if (!net_forget_wifi(ssid)) e = fail(r, "404 Not Found", "Không tìm thấy Wi-Fi đã lưu");
    else e = ok(r);
    cJSON_Delete(j);
    return e;
}

static esp_err_t h_wifi_scan(httpd_req_t *r)
{
    wifi_ap_info_t *list = malloc(16 * sizeof *list);
    if (!list) return fail(r, "503 Service Unavailable", "Thiếu bộ nhớ");
    int n = net_scan_wifi(list, 16);
    if (n < 0) {
        free(list);
        return fail(r, "503 Service Unavailable", "Đang quét Wi-Fi, thử lại sau");
    }
    cJSON *a = cJSON_CreateArray();
    for (int i = 0; a && i < n; i++) {
        cJSON *o = cJSON_CreateObject();
        cJSON_AddStringToObject(o, "ssid", list[i].ssid);
        cJSON_AddNumberToObject(o, "rssi", list[i].rssi);
        cJSON_AddBoolToObject(o, "open", list[i].open);
        cJSON_AddItemToArray(a, o);
    }
    free(list);
    return send_json(r, a);
}

static esp_err_t h_log(httpd_req_t *r)
{
    char *b = malloc(LOG_SZ);
    if (!b) return fail(r, "503 Service Unavailable", "Thiếu bộ nhớ");
    portENTER_CRITICAL(&s_log_mux);
    unsigned n = s_log_pos < LOG_SZ ? s_log_pos : LOG_SZ, from = s_log_pos - n;
    for (unsigned i = 0; i < n; i++) b[i] = s_log[(from + i) % LOG_SZ];
    portEXIT_CRITICAL(&s_log_mux);
    httpd_resp_set_type(r, "text/plain; charset=utf-8");
    esp_err_t e = httpd_resp_send(r, b, n);
    free(b);
    return e;
}

static esp_err_t h_ota_info(httpd_req_t *r)
{
    static const char *CFM[] = {"idle", "waiting", "approved", "cancelled", "timeout"};
    ota_info_t o;
    ota_info(&o);
    cJSON *j = cJSON_CreateObject();
    cJSON_AddBoolToObject(j, "supported", o.supported);
    cJSON_AddBoolToObject(j, "pending", o.pending_verify);
    cJSON_AddBoolToObject(j, "rolled_back", o.rolled_back);
    cJSON_AddBoolToObject(j, "has_backup", o.has_backup);
    cJSON_AddStringToObject(j, "slot", o.running_slot);
    cJSON_AddStringToObject(j, "version", o.version);
    cJSON_AddStringToObject(j, "built", o.built);
    cJSON_AddStringToObject(j, "backup_slot", o.backup_slot);
    cJSON_AddStringToObject(j, "backup_version", o.backup_version);
    cJSON_AddStringToObject(j, "backup_built", o.backup_built);
    cJSON_AddNumberToObject(j, "max_size", (double)o.max_size);
    cJSON *sd_arr = cJSON_AddArrayToObject(j, "sd_backups");
    ota_sd_backup_t *sd_list = calloc(12, sizeof *sd_list);
    if (sd_arr && sd_list) {
        int n = ota_sd_list(sd_list, 12);
        for (int i = 0; i < n; i++) {
            cJSON *item = cJSON_CreateObject();
            if (!item) break;
            cJSON_AddStringToObject(item, "file", sd_list[i].file);
            cJSON_AddStringToObject(item, "version", sd_list[i].version);
            cJSON_AddStringToObject(item, "built", sd_list[i].built);
            cJSON_AddNumberToObject(item, "size", (double)sd_list[i].size);
            cJSON_AddItemToArray(sd_arr, item);
        }
    }
    free(sd_list);
    app_status_t *a = malloc(sizeof *a);
    if (a) {
        app_status(a);
        cJSON_AddStringToObject(j, "confirm", CFM[a->ota_confirm]);
        cJSON_AddNumberToObject(j, "confirm_left", a->ota_confirm_s);
        free(a);
    }
    return send_json(r, j);
}

static esp_err_t h_ota_request(httpd_req_t *r)
{
    if (!same_site(r)) return fail(r, "400 Bad Request", "Yêu cầu sai");
    double req_sz = 0;
    if (r->content_len > 0) {
        cJSON *j = read_json(r, 256);
        if (!j) return fail(r, "400 Bad Request", "Yêu cầu sai");
        const cJSON *sz = cJSON_GetObjectItem(j, "size");
        if (cJSON_IsNumber(sz)) req_sz = sz->valuedouble;
        cJSON_Delete(j);
    }
    ota_info_t o;
    ota_info(&o);
    if (!o.supported) return fail(r, "409 Conflict", "Bảng phân vùng không hỗ trợ OTA");
    if (o.pending_verify) return fail(r, "409 Conflict", "Bản mới đang tự kiểm tra, chờ 15 giây hoặc xác nhận trước khi nạp tiếp");
    if (req_sz > 0 && (req_sz < OTA_HDR_LEN || req_sz > (double)o.max_size))
        return fail(r, "400 Bad Request", "Kích thước file firmware không hợp lệ");
    app_status_t *a = malloc(sizeof *a);
    if (!a) return fail(r, "503 Service Unavailable", "Thiếu bộ nhớ");
    app_status(a);
    bool low = a->bat_low, pcf = a->pcf_ok;
    free(a);
    if (low) return fail(r, "409 Conflict", "Pin yếu, hãy cắm sạc trước khi cập nhật");
    if (!pcf) return fail(r, "409 Conflict", "Không có nút vật lý (HW-171) để xác nhận trên loa");
    if (!app_ota_request()) return fail(r, "409 Conflict", "Đang cập nhật OTA");
    return ok(r);
}

static esp_err_t h_ota_upload(httpd_req_t *r)
{
    const char *err = NULL, *status = "400 Bad Request";
    ota_writer_t *w = NULL;
    uint8_t *buf = NULL;
    bool locked = false;
    app_status_t *a = malloc(sizeof *a);
    if (!same_site(r)) err = "Yêu cầu sai";
    else if (!r->content_len) err = "File rỗng";
    else if (!a) err = "Thiếu bộ nhớ", status = "503 Service Unavailable";
    else {
        app_status(a);
        if (a->bat_low) err = "Pin yếu, hãy cắm sạc trước khi cập nhật", status = "409 Conflict";
        else if ((err = ota_begin(&w, r->content_len))) status = "400 Bad Request";
        else if (!(locked = app_ota_begin(true))) err = "Chưa xác nhận trên loa (nhấn nút NEXT trên loa)", status = "403 Forbidden";
        else if (!(buf = malloc(4096))) err = "Thiếu bộ nhớ", status = "503 Service Unavailable";
        else {
            ota_backup_to_sd();
            ui_sync_ota(0, 1500);
            size_t left = r->content_len, done = 0;
            int idle = 0, last_step = 0;
            while (left && !err) {
                size_t want = left < 4096 ? left : 4096;
                int n = httpd_req_recv(r, (char *)buf, want);
                if (n == HTTPD_SOCK_ERR_TIMEOUT && ++idle < 4) continue;
                if (n <= 0) { err = "Mất kết nối khi nạp firmware"; break; }
                idle = 0;
                err = ota_write(w, buf, (size_t)n);
                done += (size_t)n;
                left -= (size_t)n;
                int pct = (int)((uint64_t)done * 100 / r->content_len);
                int step = pct / 5;
                if (step > last_step) {
                    last_step = step;
                    app_ota_progress(pct);
                    ui_sync_ota(pct, 300);
                }
            }
            if (!err) {
                err = ota_finish(w);
                w = NULL;
            }
        }
    }
    free(buf);
    free(a);
    if (!err) {
        app_ota_end(OTA_UI_DONE);
        ui_sync_ota(OTA_UI_DONE, 600);
        esp_err_t e = ok(r);
        ota_schedule_reboot(2000);
        return e;
    }
    ota_abort(w);
    if (locked) app_ota_end(OTA_UI_IDLE);
    ESP_LOGW(TAG, "OTA lỗi: %s", err);
    fail(r, status, err);
    return r->content_len <= 512 * 1024 ? ESP_OK : ESP_FAIL;
}

static esp_err_t h_ota_confirm(httpd_req_t *r)
{
    if (!same_site(r)) return fail(r, "400 Bad Request", "Yêu cầu sai");
    ota_confirm();
    return ok(r);
}

static esp_err_t h_ota_rollback(httpd_req_t *r)
{
    if (!same_site(r)) return fail(r, "400 Bad Request", "Yêu cầu sai");
    char file[64] = {0};
    if (r->content_len > 0) {
        cJSON *j = read_json(r, 256);
        if (!j) return fail(r, "400 Bad Request", "Yêu cầu sai");
        const cJSON *f = cJSON_GetObjectItem(j, "file");
        if (cJSON_IsString(f) && f->valuestring) strlcpy(file, f->valuestring, sizeof file);
        cJSON_Delete(j);
    }
    app_status_t *a = malloc(sizeof *a);
    if (!a) return fail(r, "503 Service Unavailable", "Thiếu bộ nhớ");
    app_status(a);
    bool low = a->bat_low;
    free(a);
    if (low) return fail(r, "409 Conflict", "Pin yếu, hãy cắm sạc trước khi khôi phục");
    if (!app_ota_begin(false)) return fail(r, "409 Conflict", "Đang cập nhật OTA");
    const char *err = file[0] ? ota_restore_from_sd(file) : ota_prepare_rollback();
    if (err) {
        app_ota_end(OTA_UI_IDLE);
        return fail(r, "409 Conflict", err);
    }
    app_ota_end(OTA_UI_ROLLBACK);
    ui_sync_ota(OTA_UI_ROLLBACK, 1500);
    esp_err_t e = ok(r);
    ota_schedule_reboot(2000);
    return e;
}

#if CONFIG_LOA_QEMU
static esp_err_t h_sim(httpd_req_t *r)   // /api/sim?pins=<số>: giả lập các chân PCF8574
{
    char q[32], v[8];
    if (httpd_req_get_url_query_str(r, q, sizeof q) || httpd_query_key_value(q, "pins", v, sizeof v)) return ESP_FAIL;
    g_sim_pins = atoi(v);
    return ok(r);
}
#endif

void web_start(void)
{
    static const httpd_uri_t U[] = {
        {"/", HTTP_GET, h_index, NULL},
        {"/api/status", HTTP_GET, h_status, NULL},
        {"/api/cmd", HTTP_POST, h_cmd, NULL},
        {"/api/files", HTTP_GET, h_files, NULL},
        {"/api/upload", HTTP_POST, h_upload, NULL},
        {"/api/delete", HTTP_POST, h_delete, NULL},
        {"/api/stations", HTTP_GET, h_stations_get, NULL},
        {"/api/stations", HTTP_POST, h_stations_set, NULL},
        {"/api/wifi", HTTP_GET, h_wifi_get, NULL},
        {"/api/wifi", HTTP_POST, h_wifi, NULL},
        {"/api/wifi_use", HTTP_POST, h_wifi_use, NULL},
        {"/api/wifi_del", HTTP_POST, h_wifi_del, NULL},
        {"/api/wifi_scan", HTTP_GET, h_wifi_scan, NULL},
        {"/api/ota", HTTP_GET, h_ota_info, NULL},
        {"/api/ota/request", HTTP_POST, h_ota_request, NULL},
        {"/api/ota", HTTP_POST, h_ota_upload, NULL},
        {"/api/ota/confirm", HTTP_POST, h_ota_confirm, NULL},
        {"/api/ota/rollback", HTTP_POST, h_ota_rollback, NULL},
        {"/api/log", HTTP_GET, h_log, NULL},
#if CONFIG_LOA_QEMU
        {"/api/sim", HTTP_GET, h_sim, NULL},
#endif
    };
    httpd_handle_t h;
    httpd_config_t c = HTTPD_DEFAULT_CONFIG();
    c.stack_size = 6656;
    c.max_uri_handlers = sizeof U / sizeof *U;
    c.max_open_sockets = 5;
    c.lru_purge_enable = true;
    ESP_ERROR_CHECK(httpd_start(&h, &c));
    for (size_t i = 0; i < sizeof U / sizeof *U; i++) ESP_ERROR_CHECK(httpd_register_uri_handler(h, &U[i]));
}
