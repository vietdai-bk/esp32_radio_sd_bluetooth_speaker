// Chân và phần cứng của bo loa_esp32c3 (theo schematic/loa_esp32c3.kicad_sch).
#pragma once
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#include "esp_err.h"

#define PIN_I2C_SDA   0
#define PIN_I2C_SCL   1
#define PIN_SD_MOSI   2
#define PIN_VBAT      3     // ADC1_CH3, qua TH068 (chia 5)
#define PIN_SD_SCK    4
#define PIN_SD_MISO   5
#define PIN_LCD_SDA   6
#define PIN_SD_CS     7
#define PIN_PCF_INT   8
#define PIN_LCD_DC    9
#define PIN_LCD_SCL   10
#define PIN_I2S_BCK   18
#define PIN_I2S_LRCK  19
#define PIN_I2S_DIN   21    // cũng là UART TX: log chỉ ra cổng nối tiếp tới khi I2S khởi động

#if CONFIG_LOA_SD_TEST
#define PIN_SD_TEST_NEXT 10  // chân LCD SCL được dùng làm đầu vào trong chế độ test
bool board_sd_test_next_pressed(void);
#endif

// HW-171 (PCF8574): các bit P0..P7
#define PCF_PLAY      (1 << 1)
#define PCF_NEXT      (1 << 2)
#define PCF_PREV      (1 << 3)
#define PCF_MODE_C    (1 << 4)
#define PCF_MODE_D    (1 << 5)
#define PCF_DAC_MUTE  (1 << 6)   // 0 = tắt tiếng
#define PCF_LCD_RST   (1 << 7)   // 0 = reset

#define VBAT_RATIO_X1000  5000   // hệ số TH068; chỉnh nếu số đo lệch so với đồng hồ
#define SD_MOUNT      "/sd"
#define SD_FREQ_KHZ   10000      // dây bus 20 cm; hạ xuống 4000 nếu thẻ hay lỗi

void board_init(void);
bool board_read_inputs(uint8_t *pins);   // false nếu không đọc được PCF8574
bool board_pcf_ok(void);
void board_dac_mute(bool mute);
void board_lcd_reset(bool asserted);
int  board_battery_mv(void);             // điện áp pin, <= 0 nếu lỗi

// Thẻ SD. Mọi nơi mở file trên thẻ phải giữ sd_acquire() cho tới khi đóng file.
bool sd_acquire(void);
void sd_release(void);
bool sd_ready(void);
void sd_poll(void);                      // gọi định kỳ: gắn thẻ mới, phát hiện rút thẻ

// Ngõ ra âm thanh 16 bit stereo.
void audio_out_start(uint32_t rate);
void audio_out_write(const int16_t *stereo, size_t frames);
void audio_out_stop(void);

#if CONFIG_LOA_QEMU
extern volatile uint8_t g_sim_pins;
#endif
