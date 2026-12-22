// Trạng thái chung và lệnh điều khiển; thân ở main.c.
#pragma once
#include "player.h"

enum { OTA_UI_IDLE = -1, OTA_UI_DONE = 101, OTA_UI_ROLLBACK = 102 };
#define TRACK_MENU_ROWS 5
typedef enum { OTA_CFM_IDLE, OTA_CFM_WAITING, OTA_CFM_APPROVED, OTA_CFM_CANCELLED, OTA_CFM_TIMEOUT } ota_confirm_state_t;

typedef struct {
    loa_mode_t mode;
    player_status_t pl;
    char name[256];         // tên file hoặc tên kênh đang chọn
    char error[80];         // lỗi gần nhất, rỗng nếu không có
    int index, total;       // bài/kênh thứ mấy (từ 1), tổng số
    int volume;             // 0-100
    int bat_mv, bat_pct;    // bat_pct = -1 nếu không đo được
    int bat_warn;           // ngưỡng cảnh báo: 0, 20, 10, 5
    bool bat_low, sd_ok, pcf_ok;
    bool charge_mode;       // true khi vào chế độ sạc pin (giữ PREV 3s lúc đang sạc)
    int wifi_setup_s;       // giây còn lại của màn hình QR cài Wi-Fi khi khởi động (0 = tắt)
    bool wifi_setup_force;  // true khi người dùng giữ PLAY 3s để ép bật AP + QR đổi Wi-Fi
    int ota_pct;            // OTA_UI_IDLE, 0..100, OTA_UI_DONE, OTA_UI_ROLLBACK
    int ota_notice;         // sau khi khởi động lại: 0 không, 1 OTA thành công, 2 tự khôi phục backup
    char ota_ver[40];
    ota_confirm_state_t ota_confirm;
    int ota_confirm_s;      // giây còn lại chờ bấm NEXT/PREV trên loa
    char fw_ver[16];        // phiên bản hiện tại, vd "v1.0.4"
    bool menu_open;         // true khi giữ NEXT ở chế độ SD để duyệt & chọn bài nhanh
    int menu_sel, menu_total;
    int menu_count, menu_cursor;
    char menu_items[TRACK_MENU_ROWS][64];
} app_status_t;

void app_status(app_status_t *out);

typedef enum { EV_TOGGLE, EV_NEXT, EV_PREV, EV_PLAY_FILE, EV_PLAY_STATION, EV_VOLUME, EV_END, EV_OTA_LOCK, EV_MODE, EV_WIFI_SETUP, EV_CHARGE_MODE, EV_TRACK_MENU, EV_SEEK } app_ev_t;
// str được chép lại. Trả về false nếu hàng đợi đầy.
bool app_post(app_ev_t type, int value, const char *str);
// File này có đang được chọn phát không (để không cho xoá).
bool app_is_current_file(const char *name);
// Xác nhận nạp OTA trên thiết bị (30s: NEXT nạp, PREV huỷ) và khoá phát nhạc khi nạp.
bool app_ota_request(void);
bool app_ota_begin(bool require_approval);
void app_ota_progress(int pct);
void app_ota_end(int state);
