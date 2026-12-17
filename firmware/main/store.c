#include "store.h"
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "esp_log.h"
#include "freertos/FreeRTOS.h"
#include "freertos/semphr.h"
#include "nvs_flash.h"

static nvs_handle_t s_nvs;
static SemaphoreHandle_t s_mtx;
static int s_count;
static wifi_cred_t s_wifi[WIFI_SAVED_MAX];
static int s_wifi_n;

// Mỗi kênh một khoá "st0".."st23", giá trị "tên\nURL"; số kênh ở khoá "stn".
static const station_t DEFAULTS[] = {
    {"VOV1 Thời sự", "http://audio-lss.vov.vn/live/vov1.m3u8"},
    {"VOV2 Văn hoá", "http://audio-lss.vov.vn/live/vov2.m3u8"},
    {"VOV3 Âm nhạc", "http://audio-lss.vov.vn/live/vov3.m3u8"},
    {"VOV Giao thông Hà Nội", "http://play.vovgiaothong.vn/live/gthn/playlist.m3u8"},
    {"VOV Giao thông TP.HCM", "http://play.vovgiaothong.vn/live/gthcm/playlist.m3u8"},
    {"Radio Paradise", "http://stream.radioparadise.com/mp3-128"},
    {"FIP (Pháp)", "http://icecast.radiofrance.fr/fip-midfi.mp3"},
    {"Classic FM", "http://media-ice.musicradio.com/ClassicFMMP3"},
    {"RFI Tiếng Việt", "https://rfienvietnamien64k.ice.infomaniak.ch/rfienvietnamien-64.mp3"},
};

static void check(esp_err_t e, const char *key)
{
    if (e != ESP_OK) ESP_LOGE("store", "lưu '%s' lỗi: %s", key, esp_err_to_name(e));
}

void store_set_str(const char *key, const char *val) { check(nvs_set_str(s_nvs, key, val), key); nvs_commit(s_nvs); }
void store_set_int(const char *key, int32_t val) { check(nvs_set_i32(s_nvs, key, val), key); nvs_commit(s_nvs); }

void store_get_str(const char *key, char *out, size_t sz, const char *def)
{
    size_t n = sz;
    if (nvs_get_str(s_nvs, key, out, &n) != ESP_OK) strlcpy(out, def, sz);
}

int32_t store_get_int(const char *key, int32_t def)
{
    int32_t v = def;
    nvs_get_i32(s_nvs, key, &v);
    return v;
}

bool stations_set(const station_t *list, int n)
{
    char key[16], *val = malloc(sizeof(station_t));
    bool ok = val && n <= STATIONS_MAX;
    xSemaphoreTake(s_mtx, portMAX_DELAY);
    for (int i = 0; ok && i < n; i++) {
        snprintf(key, sizeof key, "st%d", i);
        snprintf(val, sizeof(station_t), "%s\n%s", list[i].name, list[i].url);
        ok = nvs_set_str(s_nvs, key, val) == ESP_OK;
    }
    if (ok) {
        for (int i = n; i < s_count; i++) {
            snprintf(key, sizeof key, "st%d", i);
            nvs_erase_key(s_nvs, key);
        }
        ok = nvs_set_i32(s_nvs, "stn", n) == ESP_OK && nvs_commit(s_nvs) == ESP_OK;
        if (ok) s_count = n;
    }
    xSemaphoreGive(s_mtx);
    free(val);
    return ok;
}

int stations_count(void) { return s_count; }

bool stations_get(int i, station_t *out)
{
    char key[16], *val = malloc(sizeof(station_t)), *nl;
    size_t n = sizeof(station_t);
    snprintf(key, sizeof key, "st%d", i);
    xSemaphoreTake(s_mtx, portMAX_DELAY);
    bool ok = val && i >= 0 && i < s_count && nvs_get_str(s_nvs, key, val, &n) == ESP_OK && (nl = strchr(val, '\n'));
    xSemaphoreGive(s_mtx);
    if (ok) {
        *nl = 0;
        strlcpy(out->name, val, sizeof out->name);
        strlcpy(out->url, nl + 1, sizeof out->url);
    }
    free(val);
    return ok;
}

void store_init(void)
{
    esp_err_t e = nvs_flash_init();
    if (e == ESP_ERR_NVS_NO_FREE_PAGES || e == ESP_ERR_NVS_NEW_VERSION_FOUND) {
        ESP_ERROR_CHECK(nvs_flash_erase());
        e = nvs_flash_init();
    }
    ESP_ERROR_CHECK(e);
    ESP_ERROR_CHECK(nvs_open("loa", NVS_READWRITE, &s_nvs));
    s_mtx = xSemaphoreCreateMutex();
    s_count = store_get_int("stn", -1);
    if (s_count < 0) {
        s_count = 0;
        stations_set(DEFAULTS, sizeof DEFAULTS / sizeof *DEFAULTS);
    }
    size_t sz = sizeof s_wifi;
    if (nvs_get_blob(s_nvs, "wf_list", s_wifi, &sz) == ESP_OK && sz % sizeof(wifi_cred_t) == 0) {
        s_wifi_n = (int)(sz / sizeof(wifi_cred_t));
        if (s_wifi_n > WIFI_SAVED_MAX) s_wifi_n = WIFI_SAVED_MAX;
        for (int i = 0; i < s_wifi_n; i++) {
            s_wifi[i].ssid[sizeof s_wifi[i].ssid - 1] = 0;
            s_wifi[i].pass[sizeof s_wifi[i].pass - 1] = 0;
        }
    }
}

int wifi_saved_count(void)
{
    xSemaphoreTake(s_mtx, portMAX_DELAY);
    int n = s_wifi_n;
    xSemaphoreGive(s_mtx);
    return n;
}

int wifi_saved_load(wifi_cred_t *out, int max)
{
    if (!out || max <= 0) return 0;
    xSemaphoreTake(s_mtx, portMAX_DELAY);
    int n = s_wifi_n < max ? s_wifi_n : max;
    if (n > 0) memcpy(out, s_wifi, (size_t)n * sizeof *out);
    xSemaphoreGive(s_mtx);
    return n;
}

bool wifi_saved_get(const char *ssid, wifi_cred_t *out)
{
    xSemaphoreTake(s_mtx, portMAX_DELAY);
    int idx = wifi_list_find(s_wifi, s_wifi_n, ssid);
    if (idx >= 0 && out) *out = s_wifi[idx];
    xSemaphoreGive(s_mtx);
    return idx >= 0;
}

bool wifi_saved_upsert(const char *ssid, const char *pass)
{
    if (!ssid || !ssid[0]) return false;
    const char *p = pass ? pass : "";
    xSemaphoreTake(s_mtx, portMAX_DELAY);
    if (s_wifi_n > 0 && !strcmp(s_wifi[0].ssid, ssid) && !strcmp(s_wifi[0].pass, p)) {
        xSemaphoreGive(s_mtx);
        return true;
    }
    wifi_cred_t tmp[WIFI_SAVED_MAX];
    memcpy(tmp, s_wifi, sizeof tmp);
    int new_n = wifi_list_upsert(tmp, s_wifi_n, WIFI_SAVED_MAX, ssid, p);
    esp_err_t e = nvs_set_blob(s_nvs, "wf_list", tmp, (size_t)new_n * sizeof(wifi_cred_t));
    if (e == ESP_OK) e = nvs_commit(s_nvs);
    if (e == ESP_OK) {
        memcpy(s_wifi, tmp, sizeof s_wifi);
        s_wifi_n = new_n;
    } else check(e, "wf_list");
    xSemaphoreGive(s_mtx);
    return e == ESP_OK;
}

bool wifi_saved_remove(const char *ssid)
{
    xSemaphoreTake(s_mtx, portMAX_DELAY);
    wifi_cred_t tmp[WIFI_SAVED_MAX];
    memcpy(tmp, s_wifi, sizeof tmp);
    int new_n = wifi_list_remove(tmp, s_wifi_n, ssid);
    if (new_n == s_wifi_n) {
        xSemaphoreGive(s_mtx);
        return false;
    }
    esp_err_t e = new_n > 0 ? nvs_set_blob(s_nvs, "wf_list", tmp, (size_t)new_n * sizeof(wifi_cred_t))
                            : nvs_erase_key(s_nvs, "wf_list");
    if (e == ESP_OK || e == ESP_ERR_NVS_NOT_FOUND) e = nvs_commit(s_nvs);
    if (e == ESP_OK) {
        memcpy(s_wifi, tmp, sizeof s_wifi);
        s_wifi_n = new_n;
    } else check(e, "wf_list");
    xSemaphoreGive(s_mtx);
    return e == ESP_OK;
}
