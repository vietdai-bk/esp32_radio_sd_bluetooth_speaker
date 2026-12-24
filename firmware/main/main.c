// Loa ESP32-C3: thẻ SD / Internet Radio / Bluetooth. Núm RS25 quyết định chế độ vì nó chuyển mạch âm thanh thật.
#include "app.h"
#include <assert.h>
#include <dirent.h>
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "board.h"
#include "esp_log.h"
#include "esp_system.h"
#include "esp_timer.h"
#include "freertos/FreeRTOS.h"
#include "freertos/queue.h"
#include "freertos/semphr.h"
#include "freertos/task.h"
#include "net.h"
#include "ota.h"
#include "store.h"
#include "ui.h"
#include "web.h"

static const char *TAG = "app";
#if CONFIG_LOA_PCB_TEST_RADIO
static const char VOLUME_KEY[] = "radio_vol";
enum { DEFAULT_VOLUME = 85 };
#else
static const char VOLUME_KEY[] = "vol";
enum { DEFAULT_VOLUME = 60 };
#endif
typedef struct { app_ev_t type; int value; char *str; uint32_t id; } ev_t;

static QueueHandle_t s_q;
static SemaphoreHandle_t s_mtx;     // bảo vệ s
static app_status_t s;
static int64_t s_next_at;                   // thời điểm tự thử lại / sang bài, 0 = không
static uint32_t s_play_id;
static int s_station, s_fails;
static bool s_want_play;            // người dùng đang muốn nghe (phân biệt với đã bấm dừng)
static bool s_started;              // bài hiện tại đã giao cho player
static bool s_ota_locked;           // đang nạp OTA: tạm dừng phát nhạc và bỏ qua nút bấm
static int64_t s_ota_notice_until;  // hết hạn hiện thông báo OTA sau khi khởi động lại
#define OTA_CONFIRM_MS (30 * 1000)
#define OTA_APPROVE_MS (15 * 1000)
#define OTA_ARM_DELAY_MS 500
static int64_t s_ota_confirm_until, s_ota_approve_until, s_ota_confirm_armed_at;

#if !CONFIG_LOA_SD_TEST
#define WIFI_SETUP_MS (120 * 1000)
typedef enum { WIFI_SETUP_PENDING, WIFI_SETUP_ACTIVE, WIFI_SETUP_DONE } wifi_setup_t;
static wifi_setup_t s_wifi_setup;
static int64_t s_wifi_setup_until;
static uint32_t s_wifi_setup_ip_seq;
#endif

#define LOCK()   xSemaphoreTake(s_mtx, portMAX_DELAY)
#define UNLOCK() xSemaphoreGive(s_mtx)
static int64_t now_ms(void) { return esp_timer_get_time() / 1000; }

#if !CONFIG_LOA_SD_TEST
static void wifi_setup_done(void)
{
    s_wifi_setup = WIFI_SETUP_DONE;
    s_wifi_setup_until = 0;
    LOCK();
    s.wifi_setup_s = 0;
    s.wifi_setup_force = false;
    UNLOCK();
    net_ap_allow_off();
    ui_wake();
}

static void wifi_setup_force_start(int64_t now)
{
    s_wifi_setup = WIFI_SETUP_ACTIVE;
    s_wifi_setup_until = now + WIFI_SETUP_MS;
    s_wifi_setup_ip_seq = net_ip_seq();
    LOCK();
    s.wifi_setup_force = true;
    s.wifi_setup_s = WIFI_SETUP_MS / 1000;
    UNLOCK();
    net_force_ap();
    ui_wake();
    ESP_LOGI(TAG, "bật chế độ cài Wi-Fi thủ công (AP + QR 2 phút)");
}

static void wifi_setup_update(int64_t now)
{
    if (s_wifi_setup == WIFI_SETUP_DONE) return;
    if (s.wifi_setup_force) {
        if (net_ip_seq() != s_wifi_setup_ip_seq) {
            wifi_setup_done();
            return;
        }
    } else if (net_online()) {
        wifi_setup_done();
        return;
    }
    if (s_wifi_setup == WIFI_SETUP_PENDING) {
        if (!net_ap()) return;
        s_wifi_setup = WIFI_SETUP_ACTIVE;
        s_wifi_setup_until = now + WIFI_SETUP_MS;
    }
    int64_t left_ms = s_wifi_setup_until - now;
    if (left_ms <= 0) {
        wifi_setup_done();
        return;
    }
    int left_s = (int)((left_ms + 999) / 1000);
    if (left_s != s.wifi_setup_s) {
        LOCK();
        s.wifi_setup_s = left_s;
        UNLOCK();
    }
}
#endif

bool app_post(app_ev_t type, int value, const char *str)
{
    ev_t e = {.type = type, .value = value, .str = str ? strdup(str) : NULL};
    if (str && !e.str) return false;
    if (xQueueSend(s_q, &e, pdMS_TO_TICKS(200))) return true;
    free(e.str);
    return false;
}

static void on_player_end(uint32_t id, const char *err)
{
    ev_t e = {.type = EV_END, .id = id, .str = err ? strdup(err) : NULL, .value = err != NULL};
    xQueueSend(s_q, &e, portMAX_DELAY);
}

void app_status(app_status_t *out)
{
    LOCK();
    *out = s;
    UNLOCK();
    player_status(&out->pl);
    out->sd_ok = sd_ready();
    out->pcf_ok = board_pcf_ok();
    if (out->mode == MODE_BT) out->pl.state = PL_STOPPED;
}

bool app_is_current_file(const char *name)
{
    LOCK();
    bool r = s.mode == MODE_SD && s_started && !strcasecmp(s.name, name);
    UNLOCK();
    return r;
}

bool app_ota_request(void)
{
    LOCK();
    if (s.ota_pct >= 0) {
        UNLOCK();
        return false;
    }
    s.ota_confirm = OTA_CFM_WAITING;
    s.ota_confirm_s = 30;
    int64_t now = now_ms();
    s_ota_confirm_until = now + OTA_CONFIRM_MS;
    s_ota_confirm_armed_at = now + OTA_ARM_DELAY_MS;   // chờ màn hình kịp vẽ "Confirm OTA?" & tránh nhiễu nút lúc vừa bấm
    s_ota_approve_until = 0;
    UNLOCK();
    ui_wake();
    ESP_LOGI(TAG, "OTA: chờ xác nhận trên loa (30s: NEXT nạp, PREV huỷ)");
    return true;
}

bool app_ota_begin(bool require_approval)
{
    int64_t now = now_ms();
    LOCK();
    if (s.ota_pct >= 0) {
        UNLOCK();
        return false;
    }
    if (require_approval) {
        if (s.ota_confirm != OTA_CFM_APPROVED || now > s_ota_approve_until) {
            UNLOCK();
            return false;
        }
    }
    s.ota_pct = 0;
    s.ota_confirm = OTA_CFM_IDLE;
    s.ota_confirm_s = 0;
    s_ota_confirm_until = 0;
    s_ota_approve_until = 0;
    UNLOCK();
    app_post(EV_OTA_LOCK, 1, NULL);
    vTaskDelay(pdMS_TO_TICKS(150));
    return true;
}

void app_ota_progress(int pct)
{
    if (pct < 0) pct = 0;
    if (pct > 100) pct = 100;
    LOCK();
    if (s.ota_pct >= 0) s.ota_pct = pct;
    UNLOCK();
}

void app_ota_end(int state)
{
    LOCK();
    s.ota_pct = state;
    UNLOCK();
    if (state < 0) app_post(EV_OTA_LOCK, 0, NULL);
}

static void set_error(const char *e)
{
    LOCK();
#if CONFIG_LOA_SD_TEST || CONFIG_LOA_PCB_TEST
    bool changed = e && strcmp(s.error, e);
#endif
    strlcpy(s.error, e ? e : "", sizeof s.error);
    UNLOCK();
#if CONFIG_LOA_SD_TEST || CONFIG_LOA_PCB_TEST
    if (changed) ESP_LOGW(TAG, "%s", e);
#endif
}

static void set_track(const char *name, int index, int total)
{
    LOCK();
    utf8_copy(s.name, sizeof s.name, name);
    s.index = index;
    s.total = total;
    UNLOCK();
}

// Tìm bài trong thư mục gốc theo thứ tự tên mà không cần giữ danh sách trong RAM:
// dir = 0: đúng bài cur (hoặc bài đầu nếu không còn), 1: bài kế, -1: bài trước; có quay vòng.
static bool find_track(const char *cur, int dir, char *out, size_t sz, int *index, int *total)
{
    static char first[256], last[256], next[256], prev[256], exact[256];   // chỉ task app dùng
    first[0] = last[0] = next[0] = prev[0] = exact[0] = 0;
    int n = 0;
    if (!sd_acquire()) return false;
    DIR *d = opendir(SD_MOUNT);
    for (struct dirent *e; d && (e = readdir(d));) {
        const char *f = e->d_name;
        if (e->d_type == DT_DIR || !is_audio_file(f)) continue;
        n++;
        if (!first[0] || name_cmp(f, first) < 0) strlcpy(first, f, sizeof first);
        if (!last[0] || name_cmp(f, last) > 0) strlcpy(last, f, sizeof last);
        int c = cur[0] ? name_cmp(f, cur) : 1;
        if (c == 0) strlcpy(exact, f, sizeof exact);
        else if (c > 0 && (!next[0] || name_cmp(f, next) < 0)) strlcpy(next, f, sizeof next);
        else if (c < 0 && (!prev[0] || name_cmp(f, prev) > 0)) strlcpy(prev, f, sizeof prev);
    }
    const char *pick = dir == 0 && exact[0] ? exact : dir < 0 ? (prev[0] ? prev : last) : (next[0] ? next : first);
    strlcpy(out, pick, sz);
    int at = 0;
    if (d) rewinddir(d);
    for (struct dirent *e; d && (e = readdir(d));)
        if (e->d_type != DT_DIR && is_audio_file(e->d_name) && name_cmp(e->d_name, out) <= 0) at++;
    if (d) closedir(d);
    sd_release();
    *index = at;
    *total = n;
    return n > 0;
}

static void stop(void)
{
    s_next_at = 0;
    s_started = false;
    s_play_id++;
    player_stop();
}

static void play_file(int dir)
{
    static char name[256], path[300];
    int i, n;
    s_want_play = true;
    s_next_at = 0;
    if (!s.name[0]) {                  // vừa bật máy, đổi chế độ hoặc cắm lại thẻ: tiếp tục bài đã lưu
        store_get_str("track", name, sizeof name, "");
        set_track(name, 0, 0);
    }
    if (!find_track(s.name, dir, name, sizeof name, &i, &n)) {
        bool sd = sd_ready();
        stop();
        set_track("", 0, 0);
        set_error(sd ? "No audio files on SD" : "No SD card");
        s_next_at = now_ms() + 2000;   // chờ cắm thẻ hoặc tải nhạc lên
        return;
    }
    LOCK();
    s_started = true;                  // đặt cùng lúc với tên để web không xoá bài sắp phát
    UNLOCK();
    set_track(name, i, n);
    store_set_str("track", name);
    if (!s_fails) set_error(NULL);
    snprintf(path, sizeof path, SD_MOUNT "/%s", name);
    ESP_LOGI(TAG, "phát [%d/%d] %s", i, n, name);
    player_play(++s_play_id, path, false);
}

static void play_station(int i)
{
    static station_t st;
    int n = stations_count();
    s_want_play = true;
    s_next_at = 0;
    if (n) i = ((i % n) + n) % n;
    if (!n || !stations_get(i, &st)) {
        stop();
        set_track("", 0, 0);
        set_error("No radio stations");
        return;
    }
    if (i != s_station) store_set_int("station", i);
    s_station = i;
    set_track(st.name, i + 1, n);
    if (!net_online()) {
        stop();
        set_error("Waiting for Wi-Fi");
        s_next_at = now_ms() + 1000;
        return;
    }
    s_started = true;
    if (!s_fails) set_error(NULL);
    ESP_LOGI(TAG, "kênh [%d/%d] %s", i + 1, n, st.name);
    player_play(++s_play_id, st.url, true);
}

static void step(int dir)
{
    if (s.mode == MODE_SD) play_file(dir);
    else if (s.mode == MODE_RADIO) play_station(s_station + dir);
}

static void set_mode(loa_mode_t m)
{
    ESP_LOGI(TAG, "chế độ %s", m == MODE_SD ? "SD" : m == MODE_RADIO ? "Radio" : "Bluetooth");
    board_dac_mute(true);              // tắt tiếng ngay, không chờ player dừng xong
    stop();
    LOCK();
    s.mode = m;
    UNLOCK();
    set_error(NULL);
    set_track("", 0, 0);
    s_fails = 0;
#if !CONFIG_LOA_SD_TEST
    net_low_latency(m == MODE_RADIO);
#endif
    if (s.bat_low || m == MODE_BT) return;
    step(0);
}

static void toggle(void)
{
    player_status_t pl;
    player_status(&pl);
    if (s.mode == MODE_BT || s.bat_low) return;
    set_error(NULL);
    s_fails = 0;
    if (s.mode == MODE_SD && s_started) {
        s_want_play = pl.state == PL_PAUSED;
        player_pause(!s_want_play);
    } else if (s_started || (s_want_play && s_next_at)) {   // radio: tạm dừng = ngắt kết nối
        s_want_play = false;
        stop();
    } else step(0);
}

static void on_end(const ev_t *e)
{
    if (e->id != s_play_id || !s_started) return;   // báo muộn của bài đã bị thay
    s_started = false;
    if (!e->value) {
        s_fails = 0;
        if (s.mode == MODE_SD) step(1);
        else s_next_at = now_ms() + 1000;
        return;
    }
    set_error(e->str);
    s_fails++;
    if (s.mode == MODE_SD && s_fails >= (s.total > 10 ? 10 : s.total) && sd_ready()) {
        s_want_play = false;            // cả loạt bài đều hỏng: dừng, đừng chạy vòng mãi
        return;
    }
    int wait = s.mode == MODE_SD ? 1500 : 2000 << (s_fails < 4 ? s_fails - 1 : 4);
    s_next_at = now_ms() + wait;
}

static char **s_menu_list;
static int s_menu_sel, s_menu_total;

static void strip_ext(const char *src, char *dst, size_t sz)
{
    strlcpy(dst, src ? src : "", sz);
    char *dot = strrchr(dst, '.');
    if (dot && dot != dst) *dot = 0;
}

static int menu_cmp(const void *a, const void *b)
{
    const char *const *sa = (const char *const *)a;
    const char *const *sb = (const char *const *)b;
    return name_cmp(*sa, *sb);
}

static void menu_free_list(void)
{
    if (s_menu_list) {
        for (int i = 0; i < s_menu_total; i++) free(s_menu_list[i]);
        free(s_menu_list);
        s_menu_list = NULL;
    }
    s_menu_sel = 0;
    s_menu_total = 0;
}

static void menu_sync_ui(void)
{
    if (!s_menu_list || s_menu_total <= 0) {
        LOCK();
        s.menu_open = false;
        s.menu_count = 0;
        s.menu_total = 0;
        UNLOCK();
        return;
    }
    if (s_menu_sel < 1) s_menu_sel = 1;
    if (s_menu_sel > s_menu_total) s_menu_sel = s_menu_total;
    int start = s_menu_sel - (TRACK_MENU_ROWS / 2);
    if (start + TRACK_MENU_ROWS - 1 > s_menu_total) start = s_menu_total - TRACK_MENU_ROWS + 1;
    if (start < 1) start = 1;
    int count = s_menu_total - start + 1;
    if (count > TRACK_MENU_ROWS) count = TRACK_MENU_ROWS;

    LOCK();
    s.menu_sel = s_menu_sel;
    s.menu_total = s_menu_total;
    s.menu_count = count;
    s.menu_cursor = s_menu_sel - start;
    for (int row = 0; row < TRACK_MENU_ROWS; row++) {
        if (row < count) strip_ext(s_menu_list[start - 1 + row], s.menu_items[row], sizeof s.menu_items[row]);
        else s.menu_items[row][0] = 0;
    }
    UNLOCK();
    ui_wake();
}

static bool menu_load_list(const char *current_name)
{
    menu_free_list();
    if (!sd_acquire()) return false;
    DIR *d = opendir(SD_MOUNT);
    if (!d) {
        sd_release();
        return false;
    }
    int cap = 16, n = 0;
    char **list = malloc((size_t)cap * sizeof *list);
    if (!list) {
        closedir(d);
        sd_release();
        return false;
    }
    for (struct dirent *e; n < 256 && (e = readdir(d));) {
        if (e->d_type == DT_DIR || !is_audio_file(e->d_name)) continue;
        if (n >= cap) {
            int ncap = cap * 2;
            if (ncap > 256) ncap = 256;
            char **tmp = realloc(list, (size_t)ncap * sizeof *tmp);
            if (!tmp) break;
            list = tmp;
            cap = ncap;
        }
        char *copy = strdup(e->d_name);
        if (!copy) break;
        list[n++] = copy;
    }
    closedir(d);
    sd_release();

    if (n <= 0) {
        free(list);
        return false;
    }
    qsort(list, (size_t)n, sizeof *list, menu_cmp);
    s_menu_list = list;
    s_menu_total = n;
    s_menu_sel = 1;
    if (current_name && current_name[0]) {
        for (int i = 0; i < n; i++) {
            if (name_cmp(list[i], current_name) == 0) {
                s_menu_sel = i + 1;
                break;
            }
        }
    }
    return true;
}

static void handle(const ev_t *e)
{
    bool can = !s.bat_low && !s_ota_locked;
    switch (e->type) {
    case EV_TOGGLE:
        if (s_ota_locked) break;
        if (s.menu_open) {
            char chosen[256] = {0};
            if (s_menu_list && s_menu_sel >= 1 && s_menu_sel <= s_menu_total) {
                strlcpy(chosen, s_menu_list[s_menu_sel - 1], sizeof chosen);
            }
            menu_free_list();
            LOCK();
            s.menu_open = false;
            UNLOCK();
            if (can && s.mode == MODE_SD && chosen[0]) {
                set_error(NULL);
                s_fails = 0;
                set_track(chosen, 0, 0);
                play_file(0);
            }
            ui_wake();
            break;
        }
        if (s.charge_mode) {
            LOCK();
            s.charge_mode = false;
            UNLOCK();
            ESP_LOGI(TAG, "thoát chế độ sạc pin");
            ui_wake();
            break;
        }
#if !CONFIG_LOA_SD_TEST
        if (s_wifi_setup == WIFI_SETUP_ACTIVE && (s.wifi_setup_force || (s.mode != MODE_RADIO && !net_online() && net_ap()))) {
            ESP_LOGI(TAG, "bỏ qua cài Wi-Fi");
            wifi_setup_done();
            break;
        }
#endif
        toggle();
        break;
    case EV_NEXT:
    case EV_PREV:
        if (!can || s.charge_mode) break;
        if (s.menu_open && s.mode == MODE_SD && s_menu_total > 0) {
            s_menu_sel = e->type == EV_NEXT ? (s_menu_sel % s_menu_total) + 1 : (s_menu_sel > 1 ? s_menu_sel - 1 : s_menu_total);
            menu_sync_ui();
            break;
        }
        set_error(NULL);
        s_fails = 0;
        step(e->type == EV_NEXT ? 1 : -1);
        break;
    case EV_TRACK_MENU:
        if (!can || s.charge_mode || s.mode != MODE_SD) break;
        if (s.menu_open) {
            menu_free_list();
            LOCK();
            s.menu_open = false;
            UNLOCK();
            ESP_LOGI(TAG, "đóng danh sách bài hát");
            ui_wake();
        } else if (menu_load_list(s.name)) {
            LOCK();
            s.menu_open = true;
            UNLOCK();
            menu_sync_ui();
            ESP_LOGI(TAG, "mở danh sách bài hát (%d/%d)", s.menu_sel, s.menu_total);
        }
        break;
    case EV_PLAY_FILE:
        if (!can || s.charge_mode || s.mode != MODE_SD) break;
        set_error(NULL);
        s_fails = 0;
        set_track(e->str, 0, 0);
        play_file(0);
        break;
    case EV_SEEK:
        if (!can || s.charge_mode || s.mode != MODE_SD || !s.name[0]) break;
        s_want_play = true;
        s_next_at = 0;
        player_seek(++s_play_id, (uint32_t)(e->value > 0 ? e->value : 0) * 1000U);
        break;
    case EV_PLAY_STATION:
        if (!can || s.charge_mode || s.mode != MODE_RADIO) break;
        set_error(NULL);
        s_fails = 0;
        play_station(e->value);
        break;
    case EV_VOLUME:
        LOCK();
        s.volume = e->value < 0 ? 0 : e->value > 100 ? 100 : e->value;
        UNLOCK();
        player_volume(s.volume);
        break;
    case EV_END: on_end(e); break;
    case EV_OTA_LOCK:
        s_ota_locked = e->value != 0;
        if (s_ota_locked) {
            menu_free_list();
            LOCK();
            s.menu_open = false;
            UNLOCK();
            board_dac_mute(true);
            stop();
        }
        break;
    case EV_MODE:
        if (!can || s.mode == MODE_BT) break;
        if ((e->value == MODE_SD || e->value == MODE_RADIO) && (loa_mode_t)e->value != s.mode) {
            menu_free_list();
            LOCK();
            s.charge_mode = false;
            s.menu_open = false;
            UNLOCK();
            set_mode((loa_mode_t)e->value);
        }
        break;
#if !CONFIG_LOA_SD_TEST
    case EV_WIFI_SETUP:
        if (!s_ota_locked) wifi_setup_force_start(now_ms());
        break;
#endif
    case EV_CHARGE_MODE:
        if (s_ota_locked) break;
        if (s.charge_mode) {
            LOCK();
            s.charge_mode = false;
            UNLOCK();
            ESP_LOGI(TAG, "thoát chế độ sạc pin");
            ui_wake();
        } else if (s.bat_pct >= 100) {
            menu_free_list();
            board_dac_mute(true);
            stop();
            LOCK();
            s.charge_mode = true;
            s.menu_open = false;
            UNLOCK();
            ESP_LOGI(TAG, "vào chế độ sạc pin");
            ui_wake();
        }
        break;
    }
}

#if CONFIG_LOA_SD_TEST
static void scan_sd_test_next(int64_t now)
{
    static bool last, stable;
    static int64_t changed_at;
    bool pressed = board_sd_test_next_pressed();
    if (pressed != last) {
        last = pressed;
        changed_at = now;
    }
    if (pressed != stable && now - changed_at >= 40) {
        stable = pressed;
        if (pressed) {
            const ev_t next = {.type = EV_NEXT};
            handle(&next);
        }
    }
}
#else
// Quét PCF8574 mỗi 10 ms: nút cần 2 lần đọc giống nhau (~10-20 ms), núm cần 16 lần (~160 ms, khi xoay nó hở mạch, đọc nhầm thành BT).
static void scan_inputs(void)
{
    const uint8_t btn = PCF_PLAY | PCF_NEXT | PCF_PREV;
    static uint8_t btn_last = 0xFF, stable = PCF_PLAY | PCF_NEXT | PCF_PREV;
    static int btn_same, play_hold, prev_hold, next_hold;
    static bool play_long_fired, prev_long_fired, next_long_fired;
    uint8_t v;
    if (!board_read_inputs(&v)) return;
    const uint8_t bv = v & btn;
    btn_same = bv == btn_last ? btn_same + 1 : 0;
    btn_last = bv;
    if (btn_same == 1) {
        const uint8_t down = stable & ~bv & btn;
        const uint8_t up = ~stable & bv & btn;
        stable = bv;
        if (down) {
            bool consumed = false;
            ota_confirm_state_t st_now = OTA_CFM_IDLE;
            LOCK();
            if (s.ota_confirm == OTA_CFM_WAITING) {
                consumed = true;
                int64_t now = now_ms();
                if (now >= s_ota_confirm_armed_at) {
                    if (down & PCF_NEXT) {
                        s.ota_confirm = OTA_CFM_APPROVED;
                        s.ota_confirm_s = 0;
                        s_ota_confirm_until = 0;
                        s_ota_approve_until = now + OTA_APPROVE_MS;
                    } else if (down & PCF_PREV) {
                        s.ota_confirm = OTA_CFM_CANCELLED;
                        s.ota_confirm_s = 0;
                        s_ota_confirm_until = 0;
                    }
                }
                st_now = s.ota_confirm;
            }
            UNLOCK();
            if (consumed) {
                if (st_now == OTA_CFM_APPROVED || st_now == OTA_CFM_CANCELLED) {
                    ui_wake();
                    ESP_LOGI(TAG, "%s", st_now == OTA_CFM_APPROVED ? "OTA: đã xác nhận bằng nút NEXT" : "OTA: đã huỷ bằng nút PREV");
                }
                goto skip_btn;
            }
        }
        ev_t e = {0};
        if ((up & PCF_PLAY) && !play_long_fired) e.type = EV_TOGGLE, handle(&e);
        bool next_wait_long = s.mode == MODE_SD && !s.charge_mode && s.ota_confirm != OTA_CFM_WAITING;
        if ((!next_wait_long && (down & PCF_NEXT)) || (next_wait_long && (up & PCF_NEXT) && !next_long_fired)) {
            e.type = EV_NEXT, handle(&e);
        }
        bool prev_wait_long = s.bat_pct >= 100 || s.charge_mode;
        if ((!prev_wait_long && (down & PCF_PREV)) || (prev_wait_long && (up & PCF_PREV) && !prev_long_fired)) {
            e.type = EV_PREV, handle(&e);
        }
    }
skip_btn:
    if (!(stable & PCF_NEXT) && !s_ota_locked && s.ota_confirm != OTA_CFM_WAITING && s.mode == MODE_SD && !s.charge_mode) {
        if (!next_long_fired && ++next_hold >= 75) {
            next_long_fired = true;
            ev_t e = {.type = EV_TRACK_MENU};
            handle(&e);
        }
    } else if (stable & PCF_NEXT) {
        next_hold = 0;
        next_long_fired = false;
    }
    if (!(stable & PCF_PLAY) && !s_ota_locked && s.ota_confirm != OTA_CFM_WAITING) {
        if (!play_long_fired && ++play_hold >= 300) {
            play_long_fired = true;
            ev_t e = {.type = EV_WIFI_SETUP};
            handle(&e);
        }
    } else if (stable & PCF_PLAY) {
        play_hold = 0;
        play_long_fired = false;
    }
    if (!(stable & PCF_PREV) && !s_ota_locked && s.ota_confirm != OTA_CFM_WAITING) {
        if (!prev_long_fired && ++prev_hold >= 300) {
            prev_long_fired = true;
            if (s.bat_pct >= 100 || s.charge_mode) {
                ev_t e = {.type = EV_CHARGE_MODE};
                handle(&e);
            }
        }
    } else if (stable & PCF_PREV) {
        prev_hold = 0;
        prev_long_fired = false;
    }
#if !CONFIG_LOA_PCB_TEST
    static uint8_t mode_last = 0xFF;
    static int mode_same, mode_now = -1;
    const uint8_t mv = v & (PCF_MODE_C | PCF_MODE_D);
    mode_same = mv == mode_last ? mode_same + 1 : 0;
    mode_last = mv;
    loa_mode_t m;
    if (!s_ota_locked && mode_same == 16 && mode_decode(mv & PCF_MODE_C, mv & PCF_MODE_D, &m) && (int)m != mode_now) {
        mode_now = m;
        if (m != s.mode) set_mode(m);
    }
#endif
}

#if !CONFIG_LOA_PCB_TEST
static void check_battery(void)
{
    static int avg, min_mv;
    static int64_t low_since;
    int mv = board_battery_mv();
    avg = avg ? avg + (mv - avg) / 8 : mv;
    bool present = avg > 2000;                       // cấp nguồn qua USB, không gắn pin: không cảnh báo
    int pct = battery_smooth_percent(avg, s.bat_pct, &min_mv);
    if (!present) pct = -1;
    LOCK();
    int warn = battery_warn_level(pct, s.bat_warn);
    bool warn_down = warn > 0 && (s.bat_warn == 0 || warn < s.bat_warn);
    s.bat_mv = avg;
    s.bat_pct = pct;
    s.bat_warn = warn;
    bool exit_charge = s.charge_mode && pct < 100;
    if (exit_charge) s.charge_mode = false;
    UNLOCK();
    if (exit_charge) {
        ESP_LOGI(TAG, "rút sạc, thoát chế độ sạc pin");
        ui_wake();
    }
    if (warn_down) ESP_LOGW(TAG, "cảnh báo pin yếu %d%% (%d mV)", warn, avg);
    if (!present || avg > 3400) low_since = 0;
    else if (!low_since) low_since = now_ms();
    bool low = s.bat_low ? present && avg < 3560     // đã cạn: chờ sạc lên >10% mới cho phát
                         : low_since && now_ms() - low_since > 20000;
    if (low == s.bat_low) return;
    LOCK();
    s.bat_low = low;
    UNLOCK();
    if (low) {
        ESP_LOGW(TAG, "pin yếu %d mV, dừng phát", avg);
        s_want_play = false;
        stop();
        set_error("Battery empty, charge now");
    } else set_error(NULL);
}
#endif
#endif

static void app_task(void *arg)
{
    int64_t vol_at = 0;
    int vol_saved = s.volume;
#if CONFIG_LOA_SD_TEST
    int64_t next_sd = now_ms() + 2000;
#elif !CONFIG_LOA_PCB_TEST
    int64_t next_bat = 0;
#endif
#if CONFIG_LOA_PCB_TEST_RADIO
    set_mode(MODE_RADIO);
#elif CONFIG_LOA_SD_TEST || CONFIG_LOA_PCB_TEST
    set_mode(MODE_SD);
#else
    if (!board_pcf_ok()) set_mode(MODE_SD);   // không đọc được núm: ít nhất vẫn nghe được thẻ SD
#endif
    for (;;) {
        ev_t e;
        if (xQueueReceive(s_q, &e, pdMS_TO_TICKS(10))) {
            handle(&e);
            free(e.str);
            while (xQueueReceive(s_q, &e, 0)) {
                handle(&e);
                free(e.str);
            }
        }
        int64_t t = now_ms();
#if CONFIG_LOA_SD_TEST
        scan_sd_test_next(t);
        if (t >= next_sd) {
            bool was_ready = sd_ready();
            sd_poll();
            next_sd = now_ms() + 2000;
            if (!was_ready && sd_ready()) {
                s_fails = 0;
                play_file(0);
            }
        }
#else
        static int64_t next_scan;
        if (t >= next_scan) {
            next_scan = t + 10;
            scan_inputs();
        }
#if !CONFIG_LOA_PCB_TEST
        if (t >= next_bat) {
            next_bat = t + 4000;
            check_battery();
        }
#endif
        wifi_setup_update(t);
#endif
        ota_poll(t);
        if (s_ota_confirm_until) {
            LOCK();
            if (s.ota_confirm == OTA_CFM_WAITING) {
                int64_t left_ms = s_ota_confirm_until - t;
                if (left_ms <= 0) {
                    s_ota_confirm_until = 0;
                    s.ota_confirm = OTA_CFM_TIMEOUT;
                    s.ota_confirm_s = 0;
                    UNLOCK();
                    ui_wake();
                    ESP_LOGW(TAG, "OTA: hết 30s chờ xác nhận");
                } else {
                    int left_s = (int)((left_ms + 999) / 1000);
                    if (left_s != s.ota_confirm_s) s.ota_confirm_s = left_s;
                    UNLOCK();
                }
            } else {
                s_ota_confirm_until = 0;
                UNLOCK();
            }
        }
        if (s_ota_approve_until && t >= s_ota_approve_until) {
            s_ota_approve_until = 0;
            LOCK();
            if (s.ota_confirm == OTA_CFM_APPROVED) s.ota_confirm = OTA_CFM_TIMEOUT;
            UNLOCK();
            ui_wake();
        }
        if (s_ota_notice_until && t >= s_ota_notice_until) {
            s_ota_notice_until = 0;
            LOCK();
            s.ota_notice = 0;
            UNLOCK();
        }
        if (s_next_at && t >= s_next_at) {
            s_next_at = 0;
            if (!s_ota_locked && s_want_play && !s.bat_low) step(s.mode == MODE_SD && s.error[0] && s_fails ? 1 : 0);
        }
        if (s.volume != vol_saved) {                 // kéo thanh trượt sinh nhiều lệnh: lưu sau khi yên 2 s
            if (!vol_at) vol_at = t + 2000;
            else if (t >= vol_at) {
                store_set_int(VOLUME_KEY, vol_saved = s.volume);
                vol_at = 0;
            }
        }
        // đang phát được thì lỗi cũ không còn đúng nữa
        player_status_t pl;
        player_status(&pl);
        if (pl.state == PL_PLAYING && pl.elapsed_ms > 3000 && s_started && (s.error[0] || s_fails)) {
            s_fails = 0;
            set_error(NULL);
        }
    }
}

#if CONFIG_LOA_PCB_RADIO_AUDIO_CHECK
static void check_audio_outputs(void)
{
    enum { RATE = 48000, PERIOD = RATE / 400, FRAMES = PERIOD * 2 };
    static int16_t pcm[FRAMES * 2];
    int16_t wave[PERIOD];
    for (int i = 0; i < PERIOD; i++) {
        wave[i] = (int16_t)(2048 * sinf(6.2831853f * i / PERIOD));
    }

    ESP_LOGI(TAG, "âm thử 400 Hz, 48 kHz: trái 3 giây, phải 3 giây, sau đó vào Radio");
    board_dac_mute(false);
    uint8_t pins;
    if (board_read_inputs(&pins)) {
        ESP_LOGI(TAG, "HW-171 P6 (XMT) đọc lại = %d", (pins & PCF_DAC_MUTE) != 0);
    }
    audio_out_start(RATE);
    for (int channel = 0; channel < 2; channel++) {
        memset(pcm, 0, sizeof pcm);
        for (int i = 0; i < FRAMES; i++) pcm[2 * i + channel] = wave[i % PERIOD];
        for (int i = 0; i < 3 * RATE / FRAMES; i++) audio_out_write(pcm, FRAMES);
        memset(pcm, 0, sizeof pcm);
        for (int i = 0; i < RATE / (4 * FRAMES); i++) audio_out_write(pcm, FRAMES);
    }
    board_dac_mute(true);
    audio_out_stop();
}
#endif

void app_main(void)
{
#if CONFIG_LOA_QEMU
    // Giữ chỗ RAM mà bản thật tốn thêm: 28 KB mã/biến tĩnh (idf.py size) + ~50 KB Wi-Fi
    void *volatile ballast = malloc(78 * 1024);
    assert(ballast);
#endif
#if CONFIG_LOA_SD_TEST
    ESP_LOGI(TAG, "test phát nhạc tự động từ thẻ SD");
#else
    web_log_init();
#if CONFIG_LOA_PCB_TEST_RADIO
    ESP_LOGI(TAG, "test PCB: LCD và phát Radio Internet tự động");
#elif CONFIG_LOA_PCB_TEST
    ESP_LOGI(TAG, "test PCB: LCD và phát nhạc tự động từ thẻ SD");
#endif
#endif
    store_init();
    ota_init();
    s_q = xQueueCreate(16, sizeof(ev_t));
    s_mtx = xSemaphoreCreateMutex();
    s.mode = MODE_BT;                 // im lặng tới khi đọc được núm
    s.bat_pct = -1;
    s.ota_pct = OTA_UI_IDLE;
    ota_info_t oi;
    ota_info(&oi);
    snprintf(s.fw_ver, sizeof s.fw_ver, "v%.12s", oi.version);
    if (oi.pending_verify || oi.rolled_back) {
        s.ota_notice = oi.pending_verify ? 1 : 2;
        snprintf(s.ota_ver, sizeof s.ota_ver, "v%.20s (%.10s)", oi.version, oi.running_slot);
    }
#if CONFIG_LOA_SD_TEST
    s.volume = DEFAULT_VOLUME;   // giữ mức nghe được dù cấu hình cũ đã lưu âm lượng 0
#else
    s.volume = store_get_int(VOLUME_KEY, DEFAULT_VOLUME);
#if CONFIG_LOA_PCB_TEST
    if (!s.volume) s.volume = DEFAULT_VOLUME;
#endif
    s_station = store_get_int("station", 0);
#endif
    board_init();
    player_init(on_player_end);
    player_volume(s.volume);
#if CONFIG_LOA_PCB_TEST_RADIO
    ESP_LOGI(TAG, "âm lượng Radio %d%%", s.volume);
#endif
#if CONFIG_LOA_PCB_RADIO_AUDIO_CHECK
    check_audio_outputs();
#endif
#if !CONFIG_LOA_SD_TEST
    net_start();                      // trước ui_start: màn hình đọc trạng thái mạng
    s_wifi_setup = WIFI_SETUP_PENDING;
    wifi_setup_update(now_ms());
    ui_start();
    if (s.ota_notice > 0) s_ota_notice_until = now_ms() + (s.ota_notice == 1 ? 6000 : 7000);
    web_start();
#endif
    xTaskCreate(app_task, "app", 5120, NULL, 6, NULL);
    ESP_LOGI(TAG, "sẵn sàng, RAM trống %u byte", (unsigned)esp_get_free_heap_size());
}
