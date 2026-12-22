// Nguồn dữ liệu nén (file trên thẻ hoặc luồng mạng) chạy trong task riêng, đổ vào bộ đệm cho bộ giải mã.
#pragma once
#include "logic.h"

#define SOURCE_BUF (40 * 1024)

void source_init(void);
void source_start(const char *path, bool is_url);
void source_start_at(const char *path, bool is_url, uint32_t offset);
void source_stop(void);                  // dừng và chờ task nguồn rảnh
size_t source_read(uint8_t *buf, size_t max, int timeout_ms);
size_t source_available(void);
bool source_finished(void);              // nguồn đã gửi xong (bộ đệm có thể còn dữ liệu)
const char *source_error(void);          // NULL nếu kết thúc bình thường; đúng sau khi source_finished()
audio_fmt_t source_hint(void);
uint32_t source_size(void);              // số byte nhạc của file, 0 với luồng mạng
bool source_title(char *out, size_t sz); // tên bài của kênh radio, true nếu vừa đổi
