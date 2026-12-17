#include "ota.h"
#include <stddef.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "esp_app_desc.h"
#include "esp_app_format.h"
#include "esp_log.h"
#include "esp_ota_ops.h"
#include "esp_system.h"
#include "esp_timer.h"
#include "freertos/FreeRTOS.h"
#include "freertos/semphr.h"
#include "logic.h"
#include "sdkconfig.h"

_Static_assert(sizeof(esp_image_header_t) == 24, "esp_image_header_t size mismatch");
_Static_assert(offsetof(esp_image_header_t, chip_id) == 12, "chip_id offset mismatch");
_Static_assert(sizeof(esp_image_segment_header_t) == 8, "esp_image_segment_header_t size mismatch");
_Static_assert(sizeof(esp_app_desc_t) == 256, "esp_app_desc_t size mismatch");
_Static_assert(offsetof(esp_app_desc_t, magic_word) == 0, "magic_word offset mismatch");
_Static_assert(offsetof(esp_app_desc_t, project_name) == 48, "project_name offset mismatch");
_Static_assert(24 + 8 + 256 == OTA_HDR_LEN, "OTA_HDR_LEN mismatch");

static const char *TAG = "ota";
#define OTA_VERIFY_MS 15000

struct ota_writer_s {
    const esp_partition_t *part;
    esp_ota_handle_t handle;
    bool started;
    size_t total;
    size_t written;
    size_t hdr_len;
    uint8_t hdr[OTA_HDR_LEN];
};

static SemaphoreHandle_t s_mtx;
static ota_info_t s_info;
static int64_t s_verify_at;
static esp_timer_handle_t s_reboot_tmr;

static void reboot_cb(void *arg) { esp_restart(); }

static void refresh_info_locked(void)
{
    memset(&s_info, 0, sizeof s_info);
    const esp_partition_t *running = esp_ota_get_running_partition();
    const esp_app_desc_t *desc = esp_app_get_description();
    if (running) strlcpy(s_info.running_slot, running->label, sizeof s_info.running_slot);
    if (desc) {
        strlcpy(s_info.version, desc->version, sizeof s_info.version);
        snprintf(s_info.built, sizeof s_info.built, "%s %s", desc->date, desc->time);
    }

    const esp_partition_t *other = esp_ota_get_next_update_partition(NULL);
    if (!running || !other || running->subtype < ESP_PARTITION_SUBTYPE_APP_OTA_MIN) {
        s_info.supported = false;
        return;
    }

    s_info.supported = true;
    s_info.max_size = other->size;

    esp_ota_img_states_t st = ESP_OTA_IMG_UNDEFINED;
    if (esp_ota_get_state_partition(running, &st) == ESP_OK && st == ESP_OTA_IMG_PENDING_VERIFY) {
        s_info.pending_verify = true;
    }
    s_info.rolled_back = esp_ota_get_last_invalid_partition() != NULL;

    esp_app_desc_t bdesc;
    esp_ota_img_states_t ost = ESP_OTA_IMG_UNDEFINED;
    esp_err_t oe = esp_ota_get_state_partition(other, &ost);
    bool other_bad = oe == ESP_OK && (ost == ESP_OTA_IMG_INVALID || ost == ESP_OTA_IMG_ABORTED);
    if (!other_bad && esp_ota_get_partition_description(other, &bdesc) == ESP_OK && esp_ota_check_rollback_is_possible()) {
        s_info.has_backup = true;
        strlcpy(s_info.backup_slot, other->label, sizeof s_info.backup_slot);
        strlcpy(s_info.backup_version, bdesc.version, sizeof s_info.backup_version);
        snprintf(s_info.backup_built, sizeof s_info.backup_built, "%s %s", bdesc.date, bdesc.time);
    }
}

void ota_init(void)
{
    s_mtx = xSemaphoreCreateMutex();
    ESP_ERROR_CHECK(esp_timer_create(&(esp_timer_create_args_t){.callback = reboot_cb, .name = "ota_reboot"}, &s_reboot_tmr));
    xSemaphoreTake(s_mtx, portMAX_DELAY);
    refresh_info_locked();
    if (s_info.pending_verify) {
        s_verify_at = esp_timer_get_time() / 1000 + OTA_VERIFY_MS;
        ESP_LOGI(TAG, "OTA: đang chạy thử bản mới (%s ở %s), sẽ tự xác nhận sau 15 giây", s_info.version, s_info.running_slot);
    }
    if (s_info.rolled_back) {
        ESP_LOGW(TAG, "OTA: bản cập nhật trước bị lỗi, đã tự động khôi phục về %s (%s)", s_info.running_slot, s_info.version);
    }
    xSemaphoreGive(s_mtx);
}

void ota_info(ota_info_t *out)
{
    xSemaphoreTake(s_mtx, portMAX_DELAY);
    *out = s_info;
    xSemaphoreGive(s_mtx);
}

bool ota_confirm(void)
{
    xSemaphoreTake(s_mtx, portMAX_DELAY);
    if (!s_info.pending_verify) {
        xSemaphoreGive(s_mtx);
        return false;
    }
    esp_err_t e = esp_ota_mark_app_valid_cancel_rollback();
    if (e == ESP_OK) {
        s_verify_at = 0;
        refresh_info_locked();
        ESP_LOGI(TAG, "OTA: đã xác nhận bản firmware %s ở %s ổn định", s_info.version, s_info.running_slot);
    } else {
        ESP_LOGE(TAG, "OTA: xác nhận firmware lỗi: %s", esp_err_to_name(e));
    }
    xSemaphoreGive(s_mtx);
    return e == ESP_OK;
}

void ota_poll(int64_t now_ms)
{
    xSemaphoreTake(s_mtx, portMAX_DELAY);
    bool due = s_info.pending_verify && s_verify_at && now_ms >= s_verify_at;
    xSemaphoreGive(s_mtx);
    if (due && esp_get_free_heap_size() >= 16384) ota_confirm();
}

const char *ota_prepare_rollback(void)
{
    xSemaphoreTake(s_mtx, portMAX_DELAY);
    refresh_info_locked();
    if (!s_info.supported) {
        xSemaphoreGive(s_mtx);
        return "Bảng phân vùng không hỗ trợ OTA";
    }
    if (!s_info.has_backup || !esp_ota_check_rollback_is_possible()) {
        xSemaphoreGive(s_mtx);
        return "Không có bản backup hợp lệ để khôi phục";
    }
    esp_err_t e;
    if (s_info.pending_verify) {
        e = esp_ota_mark_app_invalid_rollback();
    } else {
        const esp_partition_t *other = esp_ota_get_next_update_partition(NULL);
        e = other ? esp_ota_set_boot_partition(other) : ESP_FAIL;
    }
    if (e == ESP_OK) {
        ESP_LOGW(TAG, "OTA: chuyển về bản backup %s (%s)", s_info.backup_slot, s_info.backup_version);
    } else {
        ESP_LOGE(TAG, "OTA: lỗi khôi phục backup: %s", esp_err_to_name(e));
    }
    xSemaphoreGive(s_mtx);
    return e == ESP_OK ? NULL : "Không thể chuyển sang phân vùng backup";
}

void ota_schedule_reboot(int delay_ms)
{
    esp_timer_stop(s_reboot_tmr);
    esp_timer_start_once(s_reboot_tmr, (uint64_t)(delay_ms > 0 ? delay_ms : 100) * 1000ULL);
}

const char *ota_begin(ota_writer_t **out, size_t total_len)
{
    *out = NULL;
    xSemaphoreTake(s_mtx, portMAX_DELAY);
    bool supported = s_info.supported;
    bool pending = s_info.pending_verify;
    xSemaphoreGive(s_mtx);
    if (!supported) return "Bảng phân vùng không hỗ trợ OTA";
    if (pending) return "Bản mới đang tự kiểm tra, chờ 15 giây hoặc xác nhận trước khi nạp tiếp";

    const esp_partition_t *part = esp_ota_get_next_update_partition(NULL);
    if (!part) return "Không tìm thấy phân vùng OTA dự phòng";
    if (total_len < OTA_HDR_LEN) return "File firmware quá nhỏ hoặc không hợp lệ";
    if (total_len > part->size) return "File firmware lớn hơn dung lượng phân vùng OTA";

    ota_writer_t *w = calloc(1, sizeof *w);
    if (!w) return "Thiếu bộ nhớ";
    w->part = part;
    w->total = total_len;
    *out = w;
    return NULL;
}

const char *ota_write(ota_writer_t *w, const uint8_t *data, size_t len)
{
    if (!w) return "Lỗi trạng thái OTA";
    size_t pending = w->written + w->hdr_len;
    if (len > w->total || pending > w->total - len) return "Dữ liệu firmware vượt quá kích thước khai báo";

    while (len > 0 && !w->started) {
        size_t need = OTA_HDR_LEN - w->hdr_len;
        size_t take = len < need ? len : need;
        memcpy(w->hdr + w->hdr_len, data, take);
        w->hdr_len += take;
        data += take;
        len -= take;

        if (w->hdr_len == OTA_HDR_LEN) {
            const esp_app_desc_t *cur = esp_app_get_description();
            if (!ota_header_ok(w->hdr, OTA_HDR_LEN, CONFIG_IDF_FIRMWARE_CHIP_ID, cur ? cur->project_name : "loa")) {
                return "File không phải firmware loa ESP32-C3 hợp lệ";
            }
            esp_err_t e = esp_ota_begin(w->part, OTA_WITH_SEQUENTIAL_WRITES, &w->handle);
            if (e != ESP_OK) {
                ESP_LOGE(TAG, "esp_ota_begin lỗi: %s", esp_err_to_name(e));
                return "Không khởi tạo được phân vùng OTA";
            }
            w->started = true;
            e = esp_ota_write(w->handle, w->hdr, w->hdr_len);
            if (e != ESP_OK) {
                ESP_LOGE(TAG, "esp_ota_write header lỗi: %s", esp_err_to_name(e));
                return "Ghi bộ nhớ flash lỗi";
            }
            w->written += w->hdr_len;
            w->hdr_len = 0;
        }
    }

    if (len > 0) {
        esp_err_t e = esp_ota_write(w->handle, data, len);
        if (e != ESP_OK) {
            ESP_LOGE(TAG, "esp_ota_write lỗi: %s", esp_err_to_name(e));
            return "Ghi bộ nhớ flash lỗi";
        }
        w->written += len;
    }
    return NULL;
}

const char *ota_finish(ota_writer_t *w)
{
    if (!w) return "Lỗi trạng thái OTA";
    if (!w->started || w->written != w->total) {
        ota_abort(w);
        return "Dữ liệu firmware không đầy đủ";
    }
    esp_err_t e = esp_ota_end(w->handle);
    if (e != ESP_OK) {
        ESP_LOGE(TAG, "esp_ota_end lỗi: %s", esp_err_to_name(e));
        free(w);
        return e == ESP_ERR_OTA_VALIDATE_FAILED ? "File firmware bị hỏng hoặc sai checksum" : "Xác thực firmware lỗi";
    }
    e = esp_ota_set_boot_partition(w->part);
    if (e != ESP_OK) {
        ESP_LOGE(TAG, "esp_ota_set_boot_partition lỗi: %s", esp_err_to_name(e));
        free(w);
        return "Không chọn được phân vùng khởi động mới";
    }
    ESP_LOGI(TAG, "OTA: đã nạp xong %u byte vào %s, chuẩn bị khởi động lại", (unsigned)w->written, w->part->label);
    free(w);
    return NULL;
}

void ota_abort(ota_writer_t *w)
{
    if (!w) return;
    if (w->started) esp_ota_abort(w->handle);
    free(w);
}
