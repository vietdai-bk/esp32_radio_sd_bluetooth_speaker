#pragma once
#include "app.h"
#include "net.h"
void ui_start(void);
void ui_wake(void);
// Đánh thức task UI và chờ vẽ tới trạng thái OTA mong muốn (tránh bị HTTP chiếm hết CPU).
void ui_sync_ota(int target_pct, int timeout_ms);
// Vẽ các phần đã thay đổi; tick tăng mỗi giây. Tách riêng để kiểm thử trên máy tính.
void ui_render(const app_status_t *a, const net_status_t *n, unsigned tick);
