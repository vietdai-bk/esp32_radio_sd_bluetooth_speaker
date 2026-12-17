#include "net.h"
#include <stdio.h>
#include <string.h>
#include "esp_event.h"
#include "esp_log.h"
#include "esp_mac.h"
#include "esp_netif.h"
#include "esp_random.h"
#include "esp_timer.h"
#include "freertos/FreeRTOS.h"
#include "freertos/semphr.h"
#include "sdkconfig.h"
#include "store.h"

static const char *TAG = "net";
static SemaphoreHandle_t s_mtx;
static net_status_t s;
static uint32_t s_ip_seq;

static void set_ip(const ip_event_got_ip_t *e)
{
    xSemaphoreTake(s_mtx, portMAX_DELAY);
    s.online = e != NULL;
    if (e) {
        snprintf(s.ip, sizeof s.ip, IPSTR, IP2STR(&e->ip_info.ip));
        s_ip_seq++;
    } else strcpy(s.ip, "192.168.4.1");
    xSemaphoreGive(s_mtx);
    if (e) ESP_LOGI(TAG, "đã vào mạng, web ở http://%s", s.ip);
}

bool net_online(void) { return s.online; }
bool net_ap(void) { return s.ap; }
uint32_t net_ip_seq(void)
{
    xSemaphoreTake(s_mtx, portMAX_DELAY);
    uint32_t v = s_ip_seq;
    xSemaphoreGive(s_mtx);
    return v;
}

#if !CONFIG_LOA_QEMU
#include "esp_wifi.h"

#define FAILS_TO_AP 2       // thử mạng nhà chừng này lần không được thì phát Wi-Fi cài đặt
static esp_netif_t *s_sta;
static esp_timer_handle_t s_retry, s_ap_off, s_save;
static int s_fails, s_clients;
static wifi_cred_t s_saved[WIFI_SAVED_MAX], s_cur, s_manual, s_to_save;
static int s_saved_n, s_cand[WIFI_SAVED_MAX], s_cand_n, s_cand_pos, s_manual_fails;
static unsigned s_saved_gen;
static bool s_manual_active, s_scanning, s_user_scan, s_reconnect_pending;

static void ap_enable(bool on)
{
    if (on == s.ap) return;
    ESP_LOGI(TAG, "Wi-Fi cài đặt %s: %s, mật khẩu %s, web http://192.168.4.1", on ? "bật" : "tắt", s.ap_ssid, s.ap_pass);   // cho máy chưa gắn LCD
    if (esp_wifi_set_mode(on ? WIFI_MODE_APSTA : WIFI_MODE_STA) != ESP_OK) return;
    if (on) {
        wifi_config_t c = {.ap = {.max_connection = 3, .authmode = WIFI_AUTH_WPA2_PSK, .channel = 6}};
        strlcpy((char *)c.ap.ssid, s.ap_ssid, sizeof c.ap.ssid);
        strlcpy((char *)c.ap.password, s.ap_pass, sizeof c.ap.password);
        esp_wifi_set_config(WIFI_IF_AP, &c);
    }
    xSemaphoreTake(s_mtx, portMAX_DELAY);
    s.ap = on;
    xSemaphoreGive(s_mtx);
}

static void connect_cred(const wifi_cred_t *cred)
{
    wifi_config_t c = {.sta = {.threshold.authmode = cred->pass[0] ? WIFI_AUTH_WPA_PSK : WIFI_AUTH_OPEN, .scan_method = WIFI_ALL_CHANNEL_SCAN}};
    memcpy(c.sta.ssid, cred->ssid, strnlen(cred->ssid, sizeof c.sta.ssid));
    memcpy(c.sta.password, cred->pass, strnlen(cred->pass, sizeof c.sta.password));
    xSemaphoreTake(s_mtx, portMAX_DELAY);
    s_cur = *cred;
    strlcpy(s.ssid, cred->ssid, sizeof s.ssid);
    xSemaphoreGive(s_mtx);
    esp_err_t e = esp_wifi_set_config(WIFI_IF_STA, &c);
    if (e != ESP_OK) ESP_LOGE(TAG, "cấu hình Wi-Fi lỗi: %s", esp_err_to_name(e));
    esp_wifi_connect();
}

static void start_scan(void)
{
    xSemaphoreTake(s_mtx, portMAX_DELAY);
    bool busy = s_scanning || s.online;
    if (!busy) s_scanning = true;
    xSemaphoreGive(s_mtx);
    if (busy) return;
    wifi_scan_config_t sc = {.show_hidden = false};
    esp_err_t e = esp_wifi_scan_start(&sc, false);
    if (e != ESP_OK) {
        xSemaphoreTake(s_mtx, portMAX_DELAY);
        s_scanning = false;
        xSemaphoreGive(s_mtx);
        ESP_LOGW(TAG, "quét Wi-Fi lỗi: %s", esp_err_to_name(e));
        esp_timer_stop(s_retry);
        esp_timer_start_once(s_retry, 2 * 1000000);
    }
}

static void handle_scan_done(void)
{
    static wifi_ap_record_t rec;
    static wifi_cred_t saved[WIFI_SAVED_MAX];
    xSemaphoreTake(s_mtx, portMAX_DELAY);
    if (s_user_scan) {
        xSemaphoreGive(s_mtx);
        return;
    }
    s_scanning = false;
    bool skip = s_reconnect_pending || s.online || s_manual_active || s_saved_n <= 0;
    int saved_n = s_saved_n;
    unsigned gen = s_saved_gen;
    if (!skip) memcpy(saved, s_saved, (size_t)saved_n * sizeof *saved);
    xSemaphoreGive(s_mtx);
    if (skip) {
        esp_wifi_clear_ap_list();
        return;
    }

    int8_t best_rssi[WIFI_SAVED_MAX];
    bool seen[WIFI_SAVED_MAX] = {0};
    for (int i = 0; i < saved_n; i++) best_rssi[i] = -128;
    while (esp_wifi_scan_get_ap_record(&rec) == ESP_OK) {
        for (int i = 0; i < saved_n; i++) {
            if (!strcmp((const char *)rec.ssid, saved[i].ssid) && (!seen[i] || rec.rssi > best_rssi[i])) {
                seen[i] = true;
                best_rssi[i] = rec.rssi;
            }
        }
    }
    esp_wifi_clear_ap_list();

    int cand[WIFI_SAVED_MAX], cand_n = 0;
    for (int i = 0; i < saved_n; i++)
        if (seen[i]) cand[cand_n++] = i;
    for (int i = 1; i < cand_n; i++) {
        int idx = cand[i], j = i - 1;
        while (j >= 0 && best_rssi[cand[j]] < best_rssi[idx]) {
            cand[j + 1] = cand[j];
            j--;
        }
        cand[j + 1] = idx;
    }

    wifi_cred_t first = {0};
    bool connect_now = false;
    xSemaphoreTake(s_mtx, portMAX_DELAY);
    if (!s_reconnect_pending && !s.online && !s_manual_active && s_saved_gen == gen && cand_n > 0) {
        memcpy(s_cand, cand, (size_t)cand_n * sizeof *cand);
        s_cand_n = cand_n;
        s_cand_pos = 1;
        first = s_saved[cand[0]];
        connect_now = true;
    }
    xSemaphoreGive(s_mtx);

    if (connect_now) {
        connect_cred(&first);
    } else {
        ap_enable(true);
        esp_timer_stop(s_retry);
        esp_timer_start_once(s_retry, 15 * 1000000);
    }
}

static void save_cb(void *arg)
{
    xSemaphoreTake(s_mtx, portMAX_DELAY);
    wifi_cred_t cred = s_to_save;
    xSemaphoreGive(s_mtx);
    if (!cred.ssid[0]) return;
    if (wifi_saved_upsert(cred.ssid, cred.pass)) {
        xSemaphoreTake(s_mtx, portMAX_DELAY);
        s_saved_n = wifi_saved_load(s_saved, WIFI_SAVED_MAX);
        s_saved_gen++;
        int total = s_saved_n;
        xSemaphoreGive(s_mtx);
        ESP_LOGI(TAG, "đã lưu Wi-Fi '%s' (%d/%d mạng)", cred.ssid, total, WIFI_SAVED_MAX);
    }
}

static void retry_cb(void *arg)
{
    xSemaphoreTake(s_mtx, portMAX_DELAY);
    bool was_pending = s_reconnect_pending;
    s_reconnect_pending = false;
    bool online = s.online, ap = s.ap;
    bool manual = s_manual_active;
    int manual_fails = s_manual_fails;
    wifi_cred_t cred = {0};
    int action = 0;   // 0: không làm gì, 1: nối cred, 2: quét, 3: hoãn 15s
    if (!online) {
        if (manual) {
            if (!was_pending && ap && s_clients && manual_fails >= FAILS_TO_AP) action = 3;
            else {
                cred = s_manual;
                action = 1;
            }
        } else if (s_cand_pos < s_cand_n) {
            cred = s_saved[s_cand[s_cand_pos++]];
            action = 1;
        } else if (s_saved_n > 1) {
            action = (ap && s_clients) ? 3 : 2;
        } else if (s_saved_n == 1) {
            if (ap && s_clients && s_fails >= FAILS_TO_AP) action = 3;
            else {
                cred = s_saved[0];
                action = 1;
            }
        }
    }
    xSemaphoreGive(s_mtx);

    if (action == 1) connect_cred(&cred);
    else if (action == 2) start_scan();
    else if (action == 3) esp_timer_start_once(s_retry, 15 * 1000000);
}

static void ap_off_cb(void *arg) { if (s.online) ap_enable(false); }

static void on_event(void *arg, esp_event_base_t base, int32_t id, void *data)
{
    if (base == IP_EVENT && id == IP_EVENT_STA_GOT_IP) {
        const ip_event_got_ip_t *e = data;
        if (e->esp_netif != s_sta) return;
        xSemaphoreTake(s_mtx, portMAX_DELAY);
        s_fails = 0;
        s_manual_active = false;
        s_manual_fails = 0;
        s_cand_n = s_cand_pos = 0;
        s_to_save = s_cur;
        xSemaphoreGive(s_mtx);
        set_ip(e);
        esp_timer_stop(s_retry);
        esp_timer_stop(s_save);
        esp_timer_start_once(s_save, 10 * 1000);
        esp_timer_stop(s_ap_off);
        esp_timer_start_once(s_ap_off, 30 * 1000000);   // giữ thêm để trang cài đặt kịp báo địa chỉ mới
    } else if (base == IP_EVENT && id == IP_EVENT_STA_LOST_IP) {
        set_ip(NULL);
    } else if (base == WIFI_EVENT && id == WIFI_EVENT_SCAN_DONE) {
        handle_scan_done();
    } else if (base == WIFI_EVENT && id == WIFI_EVENT_STA_DISCONNECTED) {
        wifi_event_sta_disconnected_t *d = data;
        set_ip(NULL);
        xSemaphoreTake(s_mtx, portMAX_DELAY);
        bool pending = s_reconnect_pending;
        bool manual = s_manual_active;
        int saved_n = s_saved_n;
        char ssid[33];
        strlcpy(ssid, s.ssid, sizeof ssid);
        xSemaphoreGive(s_mtx);
        if (pending) return;

        ESP_LOGW(TAG, "chưa vào được '%s', lý do %d", ssid, d->reason);
        esp_timer_stop(s_retry);

        if (manual) {
            xSemaphoreTake(s_mtx, portMAX_DELAY);
            int mf = ++s_manual_fails;
            if (mf >= 3 && s_saved_n > 0) s_manual_active = false;
            xSemaphoreGive(s_mtx);
            if (mf >= FAILS_TO_AP) ap_enable(true);
            esp_timer_start_once(s_retry, (mf >= FAILS_TO_AP ? 15 : 2) * 1000000);
        } else {
            xSemaphoreTake(s_mtx, portMAX_DELAY);
            bool more_cand = s_cand_pos < s_cand_n;
            xSemaphoreGive(s_mtx);
            if (more_cand) {
                esp_timer_start_once(s_retry, 500 * 1000);
            } else if (saved_n > 1) {
                xSemaphoreTake(s_mtx, portMAX_DELAY);
                int f = ++s_fails;
                bool client_ap = s.ap && s_clients;
                xSemaphoreGive(s_mtx);
                if (f == 1 && !client_ap) {
                    esp_timer_start_once(s_retry, 200 * 1000);
                } else {
                    ap_enable(true);
                    esp_timer_start_once(s_retry, 15 * 1000000);
                }
            } else if (saved_n == 1) {
                if (++s_fails >= FAILS_TO_AP) ap_enable(true);
                esp_timer_start_once(s_retry, (s.ap ? 15 : 2) * 1000000);
            }
        }
    } else if (base == WIFI_EVENT && id == WIFI_EVENT_AP_STACONNECTED) s_clients++;
    else if (base == WIFI_EVENT && id == WIFI_EVENT_AP_STADISCONNECTED && s_clients) s_clients--;
    else if (base == WIFI_EVENT && id == WIFI_EVENT_AP_STOP) s_clients = 0;
}

void net_set_wifi(const char *ssid, const char *pass)
{
    xSemaphoreTake(s_mtx, portMAX_DELAY);
    memset(&s_manual, 0, sizeof s_manual);
    memcpy(s_manual.ssid, ssid, strnlen(ssid, sizeof s_manual.ssid - 1));
    if (pass) memcpy(s_manual.pass, pass, strnlen(pass, sizeof s_manual.pass - 1));
    s_manual_active = true;
    s_manual_fails = 0;
    s_reconnect_pending = true;
    s_cand_n = s_cand_pos = 0;
    strlcpy(s.ssid, s_manual.ssid, sizeof s.ssid);
    xSemaphoreGive(s_mtx);
    set_ip(NULL);
    esp_timer_stop(s_retry);
    esp_wifi_scan_stop();
    esp_wifi_disconnect();
    esp_timer_start_once(s_retry, 500 * 1000);
}

bool net_forget_wifi(const char *ssid)
{
    if (!wifi_saved_remove(ssid)) return false;
    xSemaphoreTake(s_mtx, portMAX_DELAY);
    s_saved_n = wifi_saved_load(s_saved, WIFI_SAVED_MAX);
    s_saved_gen++;
    s_cand_n = s_cand_pos = 0;
    if (!s.online && !strcmp(s.ssid, ssid)) s.ssid[0] = 0;
    bool need_ap = s_saved_n == 0 && !s.online;
    xSemaphoreGive(s_mtx);
    if (need_ap) ap_enable(true);
    return true;
}

void net_low_latency(bool on) { esp_wifi_set_ps(on ? WIFI_PS_NONE : WIFI_PS_MIN_MODEM); }

void net_force_ap(void)
{
    ap_enable(true);
    esp_timer_stop(s_ap_off);
    esp_timer_start_once(s_ap_off, 180 * 1000000ULL);
}

void net_ap_allow_off(void)
{
    if (s.online && s.ap) {
        esp_timer_stop(s_ap_off);
        ap_enable(false);
    }
}

int net_scan_wifi(wifi_ap_info_t *out, int max)
{
    if (!out || max <= 0) return -1;
    xSemaphoreTake(s_mtx, portMAX_DELAY);
    bool busy = s_scanning || s_user_scan;
    if (!busy) s_user_scan = true;
    xSemaphoreGive(s_mtx);
    if (busy) return -1;

    wifi_scan_config_t sc = {.show_hidden = false};
    esp_err_t e = esp_wifi_scan_start(&sc, true);
    if (e != ESP_OK) {
        xSemaphoreTake(s_mtx, portMAX_DELAY);
        s_user_scan = false;
        xSemaphoreGive(s_mtx);
        ESP_LOGW(TAG, "quét Wi-Fi lỗi: %s", esp_err_to_name(e));
        return -1;
    }

    wifi_ap_record_t *rec = malloc(sizeof *rec);
    int n = 0;
    while (rec && esp_wifi_scan_get_ap_record(rec) == ESP_OK) {
        char ssid[33] = {0};
        memcpy(ssid, rec->ssid, 32);
        if (!ssid[0] || !strcmp(ssid, s.ap_ssid)) continue;

        bool is_open = rec->authmode == WIFI_AUTH_OPEN;
        int found = -1;
        for (int i = 0; i < n; i++) {
            if (!strcmp(out[i].ssid, ssid)) {
                found = i;
                break;
            }
        }
        if (found >= 0) {
            if (rec->rssi > out[found].rssi) {
                out[found].rssi = rec->rssi;
                out[found].open = is_open;
            }
        } else if (n < max) {
            strlcpy(out[n].ssid, ssid, sizeof out[n].ssid);
            out[n].rssi = rec->rssi;
            out[n].open = is_open;
            n++;
        } else {
            int weak = 0;
            for (int i = 1; i < n; i++)
                if (out[i].rssi < out[weak].rssi) weak = i;
            if (rec->rssi > out[weak].rssi) {
                strlcpy(out[weak].ssid, ssid, sizeof out[weak].ssid);
                out[weak].rssi = rec->rssi;
                out[weak].open = is_open;
            }
        }
    }
    free(rec);
    esp_wifi_clear_ap_list();

    for (int i = 1; i < n; i++) {
        wifi_ap_info_t key = out[i];
        int j = i - 1;
        while (j >= 0 && out[j].rssi < key.rssi) {
            out[j + 1] = out[j];
            j--;
        }
        out[j + 1] = key;
    }

    xSemaphoreTake(s_mtx, portMAX_DELAY);
    s_user_scan = false;
    xSemaphoreGive(s_mtx);
    return n;
}

void net_status(net_status_t *out)
{
    int rssi = -100;
    xSemaphoreTake(s_mtx, portMAX_DELAY);
    *out = s;
    xSemaphoreGive(s_mtx);
    if (out->online && s_sta) {
        esp_netif_ip_info_t info;
        if (esp_netif_get_ip_info(s_sta, &info) == ESP_OK && info.ip.addr != 0) {
            snprintf(out->ip, sizeof out->ip, IPSTR, IP2STR(&info.ip));
            esp_wifi_sta_get_rssi(&rssi);
        } else {
            out->online = false;
            strcpy(out->ip, "192.168.4.1");
        }
    }
    out->rssi = rssi;
}

void net_start(void)
{
    s_mtx = xSemaphoreCreateMutex();
    strcpy(s.ip, "192.168.4.1");
    ESP_ERROR_CHECK(esp_netif_init());
    ESP_ERROR_CHECK(esp_event_loop_create_default());
    s_sta = esp_netif_create_default_wifi_sta();
    esp_netif_set_hostname(s_sta, "loa");
    esp_netif_create_default_wifi_ap();
    wifi_init_config_t ic = WIFI_INIT_CONFIG_DEFAULT();
    ESP_ERROR_CHECK(esp_wifi_init(&ic));
    ESP_ERROR_CHECK(esp_timer_create(&(esp_timer_create_args_t){.callback = retry_cb, .name = "wifi"}, &s_retry));
    ESP_ERROR_CHECK(esp_timer_create(&(esp_timer_create_args_t){.callback = ap_off_cb, .name = "ap_off"}, &s_ap_off));
    ESP_ERROR_CHECK(esp_timer_create(&(esp_timer_create_args_t){.callback = save_cb, .name = "wifi_save"}, &s_save));
    ESP_ERROR_CHECK(esp_event_handler_register(WIFI_EVENT, ESP_EVENT_ANY_ID, on_event, NULL));
    ESP_ERROR_CHECK(esp_event_handler_register(IP_EVENT, IP_EVENT_STA_GOT_IP, on_event, NULL));
    ESP_ERROR_CHECK(esp_event_handler_register(IP_EVENT, IP_EVENT_STA_LOST_IP, on_event, NULL));

    uint8_t mac[6];
    esp_read_mac(mac, ESP_MAC_WIFI_STA);
    snprintf(s.ap_ssid, sizeof s.ap_ssid, "LOA-%02X%02X", mac[4], mac[5]);
    store_get_str("ap_pass", s.ap_pass, sizeof s.ap_pass, "");
    if (strlen(s.ap_pass) < 8) {                                    // mật khẩu riêng cho từng máy, hiện trên LCD
        snprintf(s.ap_pass, sizeof s.ap_pass, "%08u", (unsigned)(esp_random() % 100000000));
        store_set_str("ap_pass", s.ap_pass);
    }

    s_saved_n = wifi_saved_load(s_saved, WIFI_SAVED_MAX);
    wifi_config_t c;
    if (s_saved_n == 0 && esp_wifi_get_config(WIFI_IF_STA, &c) == ESP_OK && c.sta.ssid[0]) {
        char ssid[33] = {0}, pass[64] = {0};
        memcpy(ssid, c.sta.ssid, strnlen((const char *)c.sta.ssid, sizeof c.sta.ssid));
        memcpy(pass, c.sta.password, strnlen((const char *)c.sta.password, sizeof c.sta.password));
        if (wifi_saved_upsert(ssid, pass)) s_saved_n = wifi_saved_load(s_saved, WIFI_SAVED_MAX);
    }
    ESP_ERROR_CHECK(esp_wifi_set_storage(WIFI_STORAGE_RAM));
    ESP_ERROR_CHECK(esp_wifi_set_mode(WIFI_MODE_STA));
    if (s_saved_n == 0) ap_enable(true);
    ESP_ERROR_CHECK(esp_wifi_start());
    if (s_saved_n > 0) connect_cred(&s_saved[0]);
}

#else   // QEMU: card mạng ảo
#include "esp_eth.h"

static void on_ip(void *arg, esp_event_base_t base, int32_t id, void *data) { set_ip(data); }
void net_set_wifi(const char *ssid, const char *pass) { ESP_LOGI(TAG, "SIM wifi '%s' (%d ký tự)", ssid, (int)strlen(pass)); }
bool net_forget_wifi(const char *ssid) { return wifi_saved_remove(ssid); }
void net_low_latency(bool on) {}
void net_force_ap(void) { s.ap = true; }
void net_ap_allow_off(void) { if (s.online) s.ap = false; }
int net_scan_wifi(wifi_ap_info_t *out, int max) { (void)out; (void)max; return 0; }
void net_status(net_status_t *out) { *out = s; out->rssi = -55; }

void net_start(void)
{
    s_mtx = xSemaphoreCreateMutex();
    strcpy(s.ssid, "QEMU");
    ESP_ERROR_CHECK(esp_netif_init());
    ESP_ERROR_CHECK(esp_event_loop_create_default());
    esp_netif_config_t nc = ESP_NETIF_DEFAULT_ETH();
    esp_netif_t *nif = esp_netif_new(&nc);
    eth_mac_config_t mc = ETH_MAC_DEFAULT_CONFIG();
    eth_phy_config_t pc = ETH_PHY_DEFAULT_CONFIG();
    pc.autonego_timeout_ms = 100;
    esp_eth_config_t ec = ETH_DEFAULT_CONFIG(esp_eth_mac_new_openeth(&mc), esp_eth_phy_new_dp83848(&pc));
    esp_eth_handle_t h;
    ESP_ERROR_CHECK(esp_eth_driver_install(&ec, &h));
    ESP_ERROR_CHECK(esp_netif_attach(nif, esp_eth_new_netif_glue(h)));
    ESP_ERROR_CHECK(esp_event_handler_register(IP_EVENT, IP_EVENT_ETH_GOT_IP, on_ip, NULL));
    ESP_ERROR_CHECK(esp_eth_start(h));
}
#endif
