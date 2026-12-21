// Logic thuần, không đụng phần cứng: biên dịch được trên máy tính để kiểm thử (test/).
#pragma once
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#define URL_MAX 512

typedef enum { MODE_SD, MODE_RADIO, MODE_BT } loa_mode_t;

// RS25: (MODE_C, MODE_D) = SD 0,1 · Radio 1,0 · BT 1,1. Trả về false nếu tổ hợp không hợp lệ (0,0).
bool mode_decode(bool mode_c, bool mode_d, loa_mode_t *out);

// Phần trăm pin 18650 theo điện áp (mV).
int battery_percent(int mv);
// Làm mượt phần trăm pin: chống tụt 1-2% rồi nhảy ngược lên do nhiễu tải/ADC, vẫn cho phép tăng khi sạc thật (+60 mV).
int battery_smooth_percent(int mv, int prev_pct, int *min_mv);
// Ngưỡng cảnh báo pin yếu (0, 20, 10, 5) với độ trễ +3% khi sạc lại.
int battery_warn_level(int pct, int prev_level);

// Quy đổi âm lượng app (0-100%) sang hệ số Q15 theo đường cong bình phương, có giới hạn trần max_gain_q15.
int volume_gain_q15(int percent, int max_gain_q15);

typedef struct {
    int32_t x[2];
    int32_t y[2];
} audio_hpf_t;

// Hệ số Q14 của bộ lọc thông cao bậc 1 (cắt siêu trầm không nghe thấy trên loa nhỏ để giảm xung dòng).
int audio_hpf_alpha_q14(uint32_t sample_rate, uint32_t cutoff_hz);
// Lọc thông cao stereo 16-bit tại chỗ và trả về biên độ đỉnh lớn nhất trong khối.
int audio_hpf_apply(int16_t *stereo, size_t frames, int alpha_q14, audio_hpf_t *st);
// Bộ giới hạn đỉnh (attack tức thì, release mượt): đảm bảo (peak * gain >> 15) <= peak_limit_q15.
int audio_limiter_step(int desired_gain, int peak, int peak_limit_q15, int *state_gain);

// So sánh tên file không phân biệt hoa thường, số so theo giá trị ("2.mp3" < "10.mp3").
int name_cmp(const char *a, const char *b);

bool is_audio_file(const char *name);
// Tên file tải lên có an toàn không: không đường dẫn, không ký tự cấm của FAT, đúng đuôi nhạc.
bool valid_upload_name(const char *name);

// Kích thước thẻ ID3v2 ở đầu dữ liệu (gồm cả header), 0 nếu không có. Cần ít nhất 10 byte.
uint32_t id3v2_size(const uint8_t *p, size_t n);

typedef enum { FMT_UNKNOWN, FMT_MP3, FMT_AAC, FMT_WAV, FMT_TS } audio_fmt_t;
audio_fmt_t fmt_from_name(const char *name);
// Nhận dạng theo byte đầu; không chắc thì trả về hint.
audio_fmt_t fmt_sniff(const uint8_t *p, size_t n, audio_fmt_t hint);

// Ghép URL tương đối với URL gốc. Trả về false nếu tràn bộ đệm.
bool url_join(const char *base, const char *rel, char *out, size_t out_sz);

// Tách metadata ICY khỏi luồng radio.
typedef struct {
    int metaint;        // 0 = luồng không có metadata
    int until_meta;     // số byte nhạc còn lại trước khối metadata
    int meta_left;      // -1 = đang chờ byte độ dài
    int meta_pos;
    char meta[256];     // phần đầu khối metadata, đủ chứa StreamTitle
    bool title_changed;
    char title[128];
} icy_t;
void icy_init(icy_t *s, int metaint);
// Dồn phần nhạc về đầu buf, trả về số byte nhạc.
size_t icy_filter(icy_t *s, uint8_t *buf, size_t len);

// Danh sách phát m3u/pls/HLS.
typedef struct {
    bool is_hls, is_master, ended, unsupported;
    int target_s;           // EXT-X-TARGETDURATION
    uint32_t first_seq;     // EXT-X-MEDIA-SEQUENCE
    int count;              // số segment
} playlist_t;
void playlist_parse(const char *text, playlist_t *out);
// Mục thứ i (segment, hoặc luồng trong m3u/pls). false nếu không có hoặc quá dài.
bool playlist_item(const char *text, int i, char *out, size_t out_sz);
// HLS master: lấy luồng có BANDWIDTH thấp nhất.
bool playlist_variant(const char *text, char *out, size_t out_sz);

// Chép chuỗi UTF-8, không cắt giữa ký tự.
void utf8_copy(char *dst, size_t dst_sz, const char *src);

#define WIFI_SAVED_MAX 8
typedef struct {
    char ssid[33];
    char pass[64];
} wifi_cred_t;

// Quản lý danh sách Wi-Fi đã lưu (mới dùng gần nhất ở đầu).
int wifi_list_find(const wifi_cred_t *list, int n, const char *ssid);
int wifi_list_upsert(wifi_cred_t *list, int n, int max, const char *ssid, const char *pass);
int wifi_list_remove(wifi_cred_t *list, int n, const char *ssid);

#define OTA_HDR_LEN 288
// Kiểm tra phần đầu file firmware ESP-IDF trước khi xoá phân vùng OTA dự phòng.
bool ota_header_ok(const uint8_t *buf, size_t len, uint16_t want_chip_id, const char *want_project);
