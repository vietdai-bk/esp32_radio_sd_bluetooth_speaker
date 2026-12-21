#include "player.h"
#include <stdlib.h>
#include <string.h>
#include "board.h"
#include "source.h"
#include "esp_audio_simple_dec.h"
#include "esp_audio_simple_dec_default.h"
#include "esp_log.h"
#include "freertos/FreeRTOS.h"
#include "freertos/queue.h"
#include "freertos/semphr.h"
#include "freertos/task.h"
#include "sdkconfig.h"

static const char *TAG = "player";
#ifndef CONFIG_LOA_MAX_VOLUME_PCT
#define CONFIG_LOA_MAX_VOLUME_PCT 40
#endif
#ifndef CONFIG_LOA_SD_MAX_VOLUME_PCT
#define CONFIG_LOA_SD_MAX_VOLUME_PCT 38
#endif
#ifndef CONFIG_LOA_PEAK_LIMIT_Q15
#define CONFIG_LOA_PEAK_LIMIT_Q15 2500
#endif
#define HPF_CUTOFF_HZ 150
#define RADIO_MAX_GAIN_Q15 (CONFIG_LOA_MAX_VOLUME_PCT * CONFIG_LOA_MAX_VOLUME_PCT * 32767 / 10000)
#define SD_MAX_GAIN_Q15    (CONFIG_LOA_SD_MAX_VOLUME_PCT * CONFIG_LOA_SD_MAX_VOLUME_PCT * 32767 / 10000)
typedef enum { CMD_PLAY, CMD_STOP, CMD_PAUSE, CMD_RESUME } cmd_type_t;
typedef struct { cmd_type_t type; bool is_url; uint32_t id; char *path; } cmd_t;   // path: player giải phóng

static QueueHandle_t s_q;
static SemaphoreHandle_t s_mtx;
static player_status_t s_st;
static player_end_cb s_cb;
static volatile int s_vol_pct;
static int s_gain;

#define IN_SZ 2048
#define PREBUF_URL (32 * 1024)
#define PREBUF_FILE 4096
#define BLOCK 256

static void set_state(pl_state_t st)
{
    xSemaphoreTake(s_mtx, portMAX_DELAY);
    s_st.state = st;
    xSemaphoreGive(s_mtx);
    board_dac_mute(st != PL_PLAYING);
}

// Cho kênh radio nhỏ thêm tối đa 12 dB. Kênh lớn giữ nguyên mức và cả hai loa dùng cùng hệ số.
static int radio_gain(int volume_gain, int peak, int *recent_peak)
{
    const int target_peak = 16384;   // chừa 6 dB khoảng trống cho các đoạn được nâng mức
    *recent_peak -= *recent_peak >> 7;
    if (peak > *recent_peak) *recent_peak = peak;
    if (*recent_peak >= target_peak) return volume_gain;

    const int min_peak = target_peak / 4;
    int reference = *recent_peak > min_peak ? *recent_peak : min_peak;
    return volume_gain * target_peak / reference;
}

// Đổi PCM bất kỳ (16/24/32 bit, 1-2 kênh) sang 16 bit stereo, lọc thông cao, giới hạn đỉnh và phát.
static uint32_t output(const uint8_t *pcm, uint32_t bytes, int bits, int ch, uint32_t sample_rate,
                       int *radio_peak, audio_hpf_t *hpf, int *lim_gain, int *prev_gain)
{
    static int16_t buf[BLOCK * 2];
    int bps = bits / 8, fsz = bps * ch;
    int alpha = audio_hpf_alpha_q14(sample_rate, HPF_CUTOFF_HZ);
    uint32_t total = fsz ? bytes / fsz : 0;
    for (uint32_t left = total; left;) {
        uint32_t n = left < BLOCK ? left : BLOCK;
        for (uint32_t i = 0; i < n; i++, pcm += fsz) {
            const uint8_t *l = pcm + bps - 2, *r = ch > 1 ? l + bps : l;   // 16 bit cao
            buf[2 * i] = (int16_t)(l[0] | l[1] << 8);
            buf[2 * i + 1] = (int16_t)(r[0] | r[1] << 8);
        }
        int peak = audio_hpf_apply(buf, n, alpha, hpf);
        int target = volume_gain_q15(s_vol_pct, radio_peak ? RADIO_MAX_GAIN_Q15 : SD_MAX_GAIN_Q15);
        int step = (target - s_gain) / 4;   // đổi âm lượng dần để không nghe tiếng lách tách
        s_gain = step ? s_gain + step : target;
        int desired = radio_peak ? radio_gain(s_gain, peak, radio_peak) : s_gain;
        int gain = audio_limiter_step(desired, peak, CONFIG_LOA_PEAK_LIMIT_Q15, lim_gain);
        int pg = *prev_gain;
        int ramp = n < 32 ? (int)n : 32;
        for (uint32_t i = 0; i < n; i++) {
            int g = (i < (uint32_t)ramp) ? pg + (gain - pg) * (int)(i + 1) / ramp : gain;
            int32_t sl = ((int32_t)buf[2 * i] * g) >> 15;
            int32_t sr = ((int32_t)buf[2 * i + 1] * g) >> 15;
            buf[2 * i] = sl > 32767 ? 32767 : sl < -32768 ? -32768 : (int16_t)sl;
            buf[2 * i + 1] = sr > 32767 ? 32767 : sr < -32768 ? -32768 : (int16_t)sr;
        }
        *prev_gain = gain;
        audio_out_write(buf, n);
        left -= n;
    }
    return total;
}

static const struct { esp_audio_simple_dec_type_t type; const char *name; } DEC[] = {
    [FMT_MP3] = {ESP_AUDIO_SIMPLE_DEC_TYPE_MP3, "MP3"},   [FMT_AAC] = {ESP_AUDIO_SIMPLE_DEC_TYPE_AAC, "AAC"},
    [FMT_WAV] = {ESP_AUDIO_SIMPLE_DEC_TYPE_WAV, "WAV"},
    [FMT_TS] = {ESP_AUDIO_SIMPLE_DEC_TYPE_TS, "AAC"}};

static esp_audio_simple_dec_handle_t dec_open(audio_fmt_t f)
{
    esp_audio_simple_dec_handle_t h = NULL;
    esp_audio_simple_dec_cfg_t cfg = {.dec_type = DEC[f].type};
    esp_aac_dec_cfg_t aac = ESP_AAC_DEC_CONFIG_DEFAULT();
    esp_ts_dec_cfg_t ts = {.aac_plus_enable = true};
    aac.aac_plus_enable = true;   // nhiều kênh radio dùng HE-AAC
    if (f == FMT_AAC) cfg.dec_cfg = &aac, cfg.cfg_size = sizeof aac;
    if (f == FMT_TS) cfg.dec_cfg = &ts, cfg.cfg_size = sizeof ts;
    esp_audio_err_t e = esp_audio_simple_dec_open(&cfg, &h);
    if (e != ESP_AUDIO_ERR_OK) ESP_LOGE(TAG, "mở bộ giải mã %s lỗi %d", DEC[f].name, e);
    return e == ESP_AUDIO_ERR_OK ? h : NULL;
}

// Có lệnh mới buộc bài hiện tại kết thúc thì trả về true và chép lệnh vào *next. Tạm dừng thì chờ tại đây.
static bool poll_cmd(cmd_t *next, pl_state_t resume_state, bool is_url)
{
    while (xQueueReceive(s_q, next, 0)) {
        if (next->type == CMD_RESUME) continue;
        if (next->type != CMD_PAUSE) return true;
        if (is_url) continue;
        set_state(PL_PAUSED);
        do xQueueReceive(s_q, next, portMAX_DELAY);
        while (next->type == CMD_PAUSE);
        if (next->type != CMD_RESUME) return true;
        set_state(resume_state);
    }
    return false;
}

// Phát một bài. true = bị lệnh khác ngắt (lệnh nằm trong *next); false = tự kết thúc, *err là lỗi hoặc NULL.
static bool play(const cmd_t *c, cmd_t *next, const char **err)
{
    static uint8_t in[IN_SZ];
    esp_audio_simple_dec_handle_t dec = NULL;
    esp_audio_simple_dec_out_t out = {0};
    esp_audio_simple_dec_info_t info = {0};
    const size_t prebuf = c->is_url ? PREBUF_URL : PREBUF_FILE;
    uint32_t len = 0, off = 0, consumed = 0, frames = 0, bad = 0;
    int radio_peak = 0, lim_gain = 0, prev_gain = 0;
    audio_hpf_t hpf = {0};
    bool interrupted = false, buffering = true, flushed = false;
    *err = NULL;

    xSemaphoreTake(s_mtx, portMAX_DELAY);
    s_st = (player_status_t){0};
    xSemaphoreGive(s_mtx);
    set_state(PL_CONNECTING);
    source_start(c->path, c->is_url);

    for (;;) {
        if (poll_cmd(next, buffering ? PL_BUFFERING : PL_PLAYING, c->is_url)) { interrupted = true; break; }

        char t[128];
        if (source_title(t, sizeof t)) {
            xSemaphoreTake(s_mtx, portMAX_DELAY);
            strcpy(s_st.title, t);
            xSemaphoreGive(s_mtx);
        }
        if (buffering) {
            if (source_available() < prebuf && !source_finished()) {
                if (source_available() && s_st.state == PL_CONNECTING) set_state(PL_BUFFERING);
                vTaskDelay(pdMS_TO_TICKS(20));
                continue;
            }
            buffering = false;
        }
        if (off == len) {
            bool done = source_finished();      // đọc cờ trước khi nhận để không bỏ sót dữ liệu cuối
            off = 0;
            len = source_read(in, sizeof in, done ? 0 : 60);
            if (!len) {
                if (done) {
                    if (flushed || !dec) break;
                    flushed = true;             // báo hết dữ liệu để bộ giải mã nhả khung cuối
                } else {                        // mạng chậm: tích lại bộ đệm rồi phát tiếp
                    buffering = true;
                    set_state(PL_BUFFERING);
                    continue;
                }
            }
            consumed += len;
        }
        if (!dec) {
            audio_fmt_t f = fmt_sniff(in, len, source_hint());
            if (f == FMT_UNKNOWN) { *err = "Định dạng không hỗ trợ"; break; }
            out.len = 4608;
            out.buffer = malloc(out.len);
            if (!out.buffer || !(dec = dec_open(f))) { *err = "Thiếu bộ nhớ giải mã"; break; }
            xSemaphoreTake(s_mtx, portMAX_DELAY);
            strcpy(s_st.codec, DEC[f].name);
            xSemaphoreGive(s_mtx);
        }
        esp_audio_simple_dec_raw_t raw = {.buffer = in + off, .len = len - off, .eos = flushed};
        out.decoded_size = 0;
        esp_audio_err_t e = esp_audio_simple_dec_process(dec, &raw, &out);
        if (e == ESP_AUDIO_ERR_BUFF_NOT_ENOUGH) {
            void *p = out.needed_size > out.len ? realloc(out.buffer, out.needed_size) : NULL;
            if (!p) { *err = "Thiếu bộ nhớ giải mã"; break; }
            out.buffer = p;
            out.len = out.needed_size;
            continue;
        }
        if (e != ESP_AUDIO_ERR_OK) {            // dữ liệu hỏng: bỏ qua và dò lại
            if (++bad > 100 || flushed) { if (!frames) *err = "File hoặc kênh không giải mã được"; break; }
            off = raw.consumed && raw.consumed < len - off ? off + raw.consumed : len;
            continue;
        }
        off += raw.consumed;
        if (!out.decoded_size) {
            if (flushed) break;
            if (!raw.consumed && ++bad > 100) { *err = "File hoặc kênh không giải mã được"; break; }
            continue;
        }
        bad = 0;
        esp_audio_simple_dec_info_t ni;
        if (esp_audio_simple_dec_get_info(dec, &ni) != ESP_AUDIO_ERR_OK || !ni.sample_rate || !ni.channel || ni.bits_per_sample < 16) {
            *err = "Định dạng âm thanh không hỗ trợ";
            break;
        }
        info = ni;
        audio_out_start(info.sample_rate);
        if (s_st.state != PL_PLAYING) set_state(PL_PLAYING);
        frames += output(out.buffer, out.decoded_size, info.bits_per_sample, info.channel, info.sample_rate,
                         c->is_url ? &radio_peak : NULL, &hpf, &lim_gain, &prev_gain);

        uint32_t ms = (uint64_t)frames * 1000 / info.sample_rate, used = consumed - (len - off);
        xSemaphoreTake(s_mtx, portMAX_DELAY);
        s_st.elapsed_ms = ms;
        s_st.sample_rate = info.sample_rate;
        s_st.kbps = ms > 1000 ? (int)((uint64_t)used * 8 / ms) : (int)(info.bitrate / 1000);
        if (source_size() && ms > 1000) s_st.total_ms = (uint64_t)source_size() * ms / used;   // đúng cho CBR, VBR chính xác dần
        xSemaphoreGive(s_mtx);
    }
    if (!interrupted && !*err) *err = source_error();
    if (!interrupted && !*err && !frames) *err = "File hoặc kênh không giải mã được";
    source_stop();
    if (dec) esp_audio_simple_dec_close(dec);
    free(out.buffer);
    if (!interrupted && frames) vTaskDelay(pdMS_TO_TICKS(80));   // phát nốt bộ đệm DMA
    return interrupted;
}

static void task(void *arg)
{
    cmd_t c, next;
    for (;;) {
        xQueueReceive(s_q, &c, portMAX_DELAY);
        while (c.type == CMD_PLAY) {
            const char *err;
            bool interrupted = play(&c, &next, &err);
            free(c.path);
            if (interrupted) {
                c = next;
                continue;
            }
            c.type = CMD_RESUME;   // rảnh: thoát vòng lặp, không làm gì thêm
            set_state(PL_STOPPED);
            audio_out_stop();
            s_cb(c.id, err);
        }
        if (c.type == CMD_STOP) {
            set_state(PL_STOPPED);
            audio_out_stop();
        }
    }
}

void player_init(player_end_cb cb)
{
    s_cb = cb;
    s_q = xQueueCreate(8, sizeof(cmd_t));
    s_mtx = xSemaphoreCreateMutex();
    esp_mp3_dec_register();
    esp_aac_dec_register();
    esp_pcm_dec_register();
    esp_wav_dec_register();
    esp_ts_dec_register();
    source_init();
    board_dac_mute(true);
    xTaskCreate(task, "player", 6144, NULL, 10, NULL);
}

static void send(cmd_type_t t)
{
    cmd_t c = {.type = t};
    xQueueSend(s_q, &c, portMAX_DELAY);
}

void player_play(uint32_t id, const char *path, bool is_url)
{
    cmd_t c = {.type = CMD_PLAY, .is_url = is_url, .id = id, .path = strdup(path)};
    if (c.path) xQueueSend(s_q, &c, portMAX_DELAY);
    else s_cb(id, "Thiếu bộ nhớ");
}

void player_stop(void) { send(CMD_STOP); }
void player_pause(bool on) { send(on ? CMD_PAUSE : CMD_RESUME); }
void player_volume(int p) { s_vol_pct = p < 0 ? 0 : p > 100 ? 100 : p; }

void player_status(player_status_t *out)
{
    xSemaphoreTake(s_mtx, portMAX_DELAY);
    *out = s_st;
    xSemaphoreGive(s_mtx);
}
