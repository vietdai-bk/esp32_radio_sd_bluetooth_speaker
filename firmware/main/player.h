// Giải mã và phát. Mọi lệnh đều không chặn; kết quả báo về qua hàm gọi lại.
#pragma once
#include <stdbool.h>
#include <stdint.h>
#include "logic.h"

typedef enum { PL_STOPPED, PL_CONNECTING, PL_BUFFERING, PL_PLAYING, PL_PAUSED } pl_state_t;

typedef struct {
    pl_state_t state;
    char title[128];        // tên bài của kênh radio
    char codec[8];
    int kbps, sample_rate;
    uint32_t elapsed_ms, total_ms;   // total = 0 nếu chưa biết (radio)
} player_status_t;

// Gọi trong task player khi bài tự kết thúc (err = NULL) hoặc lỗi. Không gọi khi bị dừng bằng lệnh.
typedef void (*player_end_cb)(uint32_t id, const char *err);

void player_init(player_end_cb cb);
void player_play(uint32_t id, const char *path, bool is_url);
void player_seek(uint32_t id, uint32_t ms);
void player_stop(void);
void player_pause(bool on);      // chỉ có nghĩa với file
void player_volume(int percent);
void player_status(player_status_t *out);
