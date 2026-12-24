#include "ota.h"
#include <dirent.h>
#include <errno.h>
#include <fcntl.h>
#include <stddef.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>
#include "board.h"
#include "esp_app_desc.h"
#include "esp_app_format.h"
#include "esp_image_format.h"
#include "esp_log.h"
#include "esp_ota_ops.h"
#include "esp_partition.h"
#include "esp_system.h"
#include "esp_timer.h"
#include "freertos/FreeRTOS.h"
#include "freertos/semphr.h"
#include "freertos/task.h"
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
#define OTA_SD_DIR    SD_MOUNT "/ota_backup"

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
static bool s_sd_backed_up;
static bool s_sd_backup_running;

static void sd_backup_task(void *arg)
{
    vTaskDelay(pdMS_TO_TICKS(1500));   // nhường CPU cho LCD, Wi-Fi và audio hoàn tất khởi động trước khi sao lưu
    ota_backup_to_sd();
    xSemaphoreTake(s_mtx, portMAX_DELAY);
    s_sd_backup_running = false;
    xSemaphoreGive(s_mtx);
    vTaskDelete(NULL);
}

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
        s_sd_backed_up = false;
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
    bool need_sd_backup = !s_sd_backed_up && !s_sd_backup_running && s_info.supported && !s_info.pending_verify;
    xSemaphoreGive(s_mtx);
    if (due && esp_get_free_heap_size() >= 16384) ota_confirm();
    if (need_sd_backup && sd_ready() && esp_get_free_heap_size() >= 24576) {
        xSemaphoreTake(s_mtx, portMAX_DELAY);
        s_sd_backed_up = true;
        s_sd_backup_running = true;
        xSemaphoreGive(s_mtx);
        if (xTaskCreate(sd_backup_task, "ota_bak", 4096, NULL, 1, NULL) != pdPASS) {
            xSemaphoreTake(s_mtx, portMAX_DELAY);
            s_sd_backed_up = false;
            s_sd_backup_running = false;
            xSemaphoreGive(s_mtx);
        }
    }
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

static void sanitize_ver(const char *ver, char *out, size_t sz)
{
    size_t j = 0;
    for (size_t i = 0; ver && ver[i] && j + 1 < sz; i++) {
        char c = ver[i];
        bool ok = (c >= '0' && c <= '9') || (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || c == '.' || c == '_' || c == '-';
        out[j++] = ok ? c : '_';
    }
    if (j == 0 && sz > 1) {
        strlcpy(out, "unknown", sz);
        return;
    }
    out[j] = 0;
}

static void backup_part_to_sd(const esp_partition_t *part, const char *ver)
{
    if (!part || !ver || !ver[0]) return;
    esp_partition_pos_t pos = { .offset = part->address, .size = part->size };
    esp_image_metadata_t meta = {0};
    if (esp_image_get_metadata(&pos, &meta) != ESP_OK || meta.image_len < OTA_HDR_LEN || meta.image_len > part->size) {
        ESP_LOGW(TAG, "OTA SD backup: không đọc được kích thước ảnh %s", part->label);
        return;
    }

    char clean[32];
    sanitize_ver(ver, clean, sizeof clean);
    char path[96];
    snprintf(path, sizeof path, OTA_SD_DIR "/fw_%s.bin", clean);

    struct stat st = {0};
    if (stat(path, &st) == 0 && (size_t)st.st_size == meta.image_len) return;

    uint8_t *buf = malloc(4096);
    if (!buf) return;

    const char *tmp_path = OTA_SD_DIR "/.tmp.bin";
    int fd = open(tmp_path, O_WRONLY | O_CREAT | O_TRUNC, 0644);
    if (fd < 0) {
        free(buf);
        return;
    }

    bool ok = true;
    size_t off = 0;
    unsigned chunks = 0;
    while (off < meta.image_len) {
        size_t chunk = meta.image_len - off;
        if (chunk > 4096) chunk = 4096;
        if (esp_partition_read(part, off, buf, chunk) != ESP_OK) { ok = false; break; }
        if (write(fd, buf, chunk) != (ssize_t)chunk) { ok = false; break; }
        off += chunk;
        if ((++chunks & 3) == 0) vTaskDelay(pdMS_TO_TICKS(5));   // nhường CPU định kỳ tránh lag UI/nút bấm/audio
    }
    close(fd);
    free(buf);

    if (ok) {
        unlink(path);
        if (rename(tmp_path, path) == 0) {
            ESP_LOGI(TAG, "OTA: đã sao lưu v%s (%u byte) vào %s", ver, (unsigned)meta.image_len, path);
        } else {
            unlink(tmp_path);
        }
    } else {
        unlink(tmp_path);
        ESP_LOGW(TAG, "OTA: sao lưu v%s lên thẻ SD thất bại", ver);
    }
}

void ota_backup_to_sd(void)
{
    ota_info_t oi;
    ota_info(&oi);
    if (!oi.supported || oi.pending_verify) return;
    if (!sd_acquire()) return;

    if (mkdir(OTA_SD_DIR, 0755) != 0 && errno != EEXIST) {
        sd_release();
        return;
    }
    backup_part_to_sd(esp_ota_get_running_partition(), oi.version);
    if (oi.has_backup) {
        backup_part_to_sd(esp_ota_get_next_update_partition(NULL), oi.backup_version);
    }
    sd_release();
}

static bool ends_with_bin(const char *s)
{
    size_t len = strlen(s);
    return len > 4 && strcasecmp(s + len - 4, ".bin") == 0;
}

int ota_sd_list(ota_sd_backup_t *out, int max_items)
{
    if (!out || max_items <= 0 || !sd_acquire()) return 0;
    DIR *d = opendir(OTA_SD_DIR);
    if (!d) {
        sd_release();
        return 0;
    }

    const esp_app_desc_t *cur = esp_app_get_description();
    const char *proj = cur ? cur->project_name : "loa";
    int n = 0;
    uint8_t hdr[OTA_HDR_LEN];
    char path[128];

    for (struct dirent *e; n < max_items && (e = readdir(d));) {
        const char *name = e->d_name;
        if (e->d_type == DT_DIR || name[0] == '.' || !ends_with_bin(name)) continue;
        if (strlen(name) >= sizeof out[0].file) continue;

        snprintf(path, sizeof path, OTA_SD_DIR "/%.63s", name);
        struct stat st = {0};
        if (stat(path, &st) != 0 || st.st_size < OTA_HDR_LEN) continue;

        int fd = open(path, O_RDONLY);
        if (fd < 0) continue;
        ssize_t r = read(fd, hdr, sizeof hdr);
        close(fd);
        if (r != (ssize_t)sizeof hdr || !ota_header_ok(hdr, sizeof hdr, CONFIG_IDF_FIRMWARE_CHIP_ID, proj)) continue;

        const esp_app_desc_t *desc = (const esp_app_desc_t *)(hdr + sizeof(esp_image_header_t) + sizeof(esp_image_segment_header_t));
        memset(&out[n], 0, sizeof out[n]);
        strlcpy(out[n].file, name, sizeof out[n].file);
        strlcpy(out[n].version, desc->version, sizeof out[n].version);
        snprintf(out[n].built, sizeof out[n].built, "%s %s", desc->date, desc->time);
        out[n].size = (size_t)st.st_size;
        n++;
    }
    closedir(d);
    sd_release();

    for (int i = 0; i < n - 1; i++) {
        for (int j = i + 1; j < n; j++) {
            if (strcmp(out[j].version, out[i].version) > 0) {
                ota_sd_backup_t tmp = out[i];
                out[i] = out[j];
                out[j] = tmp;
            }
        }
    }
    return n;
}

const char *ota_restore_from_sd(const char *filename)
{
    if (!filename || !filename[0] || strchr(filename, '/') || strstr(filename, "..") || !ends_with_bin(filename)) {
        return "Tên file backup không hợp lệ";
    }
    if (!sd_acquire()) return "Chưa có thẻ SD";

    char path[128];
    snprintf(path, sizeof path, OTA_SD_DIR "/%.63s", filename);
    int fd = open(path, O_RDONLY);
    if (fd < 0) {
        sd_release();
        return "Không tìm thấy file backup trên thẻ SD";
    }
    struct stat st = {0};
    if (fstat(fd, &st) != 0 || st.st_size < OTA_HDR_LEN) {
        close(fd);
        sd_release();
        return "File backup trên thẻ SD không hợp lệ";
    }

    ota_writer_t *w = NULL;
    const char *err = ota_begin(&w, (size_t)st.st_size);
    if (err) {
        close(fd);
        sd_release();
        return err;
    }

    uint8_t *buf = malloc(4096);
    if (!buf) {
        ota_abort(w);
        close(fd);
        sd_release();
        return "Thiếu bộ nhớ";
    }

    size_t left = (size_t)st.st_size;
    while (left > 0 && !err) {
        size_t want = left < 4096 ? left : 4096;
        ssize_t r = read(fd, buf, want);
        if (r <= 0) {
            err = "Lỗi đọc file backup từ thẻ SD";
            break;
        }
        err = ota_write(w, buf, (size_t)r);
        left -= (size_t)r;
    }
    free(buf);
    close(fd);
    sd_release();

    if (err) {
        ota_abort(w);
        return err;
    }
    return ota_finish(w);
}
