// Cập nhật firmware qua Wi-Fi (OTA) và khôi phục bản dự phòng khi lỗi.
#pragma once
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

typedef struct {
    bool supported;         // bảng phân vùng có 2 khe OTA
    bool pending_verify;    // bản mới đang chạy thử, chờ xác nhận
    bool rolled_back;       // vừa tự động khôi phục từ bản lỗi trước đó
    bool has_backup;        // khe còn lại có bản hợp lệ để khôi phục
    char running_slot[16];
    char version[32];
    char built[32];
    char backup_slot[16];
    char backup_version[32];
    char backup_built[32];
    size_t max_size;
} ota_info_t;

typedef struct {
    char file[64];
    char version[32];
    char built[32];
    size_t size;
} ota_sd_backup_t;

typedef struct ota_writer_s ota_writer_t;

void ota_init(void);
void ota_poll(int64_t now_ms);
void ota_info(ota_info_t *out);
bool ota_confirm(void);
const char *ota_prepare_rollback(void);
void ota_backup_to_sd(void);
int ota_sd_list(ota_sd_backup_t *out, int max_items);
const char *ota_restore_from_sd(const char *filename);
void ota_schedule_reboot(int delay_ms);

const char *ota_begin(ota_writer_t **out, size_t total_len);
const char *ota_write(ota_writer_t *w, const uint8_t *data, size_t len);
const char *ota_finish(ota_writer_t *w);
void ota_abort(ota_writer_t *w);
