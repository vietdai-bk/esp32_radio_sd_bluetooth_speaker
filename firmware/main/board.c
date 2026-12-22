#include "board.h"
#include <math.h>
#include <string.h>
#include <sys/stat.h>
#include "esp_log.h"
#include "esp_vfs_fat.h"
#include "freertos/FreeRTOS.h"
#include "freertos/semphr.h"
#include "freertos/task.h"
#include "sdkconfig.h"

static const char *TAG = "board";
static SemaphoreHandle_t s_sd_mtx;
static bool s_sd_mounted;
static int s_sd_refs;

#if !CONFIG_LOA_QEMU   // ------------------------------------------------ mạch thật

#include "driver/gpio.h"
#include "driver/i2c_master.h"
#include "driver/i2s_std.h"
#include "driver/sdspi_host.h"
#include "esp_rom_uart.h"
#include "driver/spi_common.h"
#include "esp_adc/adc_cali.h"
#include "esp_adc/adc_cali_scheme.h"
#include "esp_adc/adc_oneshot.h"
#include "sdmmc_cmd.h"

static i2s_chan_handle_t s_i2s;
static bool s_i2s_on;
static uint32_t s_i2s_rate;
#if !CONFIG_LOA_PCB_TEST_RADIO
static sdmmc_card_t *s_card;
#endif

#if CONFIG_LOA_SD_TEST
bool board_sd_test_next_pressed(void) { return gpio_get_level(PIN_SD_TEST_NEXT) == 0; }
bool board_pcf_ok(void) { return false; }
bool board_read_inputs(uint8_t *pins) { return false; }
void board_dac_mute(bool mute) {}   // XMT nối 3V3 trên mạch test
void board_lcd_reset(bool asserted) {}
int board_battery_mv(void) { return -1; }
#else
static i2c_master_dev_handle_t s_pcf;
static SemaphoreHandle_t s_pcf_mtx;
static uint8_t s_pcf_out = 0xFF & ~PCF_DAC_MUTE;   // chân vào phải ghi 1; khởi động ở trạng thái tắt tiếng

static void pcf_write(uint8_t mask, bool level)
{
    xSemaphoreTake(s_pcf_mtx, portMAX_DELAY);
    uint8_t v = level ? s_pcf_out | mask : s_pcf_out & ~mask;
    if (s_pcf && i2c_master_transmit(s_pcf, &v, 1, 50) != ESP_OK) ESP_LOGW(TAG, "ghi PCF8574 lỗi");
    s_pcf_out = v;
    xSemaphoreGive(s_pcf_mtx);
}

static void i2c_init(void)
{
    i2c_master_bus_handle_t bus;
    i2c_master_bus_config_t bc = {
        .i2c_port = I2C_NUM_0, .sda_io_num = PIN_I2C_SDA, .scl_io_num = PIN_I2C_SCL,
        .clk_source = I2C_CLK_SRC_DEFAULT, .glitch_ignore_cnt = 7};
    ESP_ERROR_CHECK(i2c_new_master_bus(&bc, &bus));
    s_pcf_mtx = xSemaphoreCreateMutex();
    // PCF8574 ở 0x20-0x27, PCF8574A ở 0x38-0x3F: nhận cả hai, kể cả khi jumper A0-A2 đặt khác
    for (int a = 0x20; a <= 0x3F; a = a == 0x27 ? 0x38 : a + 1) {
        if (i2c_master_probe(bus, a, 20) != ESP_OK) continue;
        i2c_device_config_t dc = {.dev_addr_length = I2C_ADDR_BIT_LEN_7, .device_address = a, .scl_speed_hz = 100000};
        ESP_ERROR_CHECK(i2c_master_bus_add_device(bus, &dc, &s_pcf));
        ESP_LOGI(TAG, "PCF8574 ở địa chỉ 0x%02x", a);
        break;
    }
    if (!s_pcf) ESP_LOGE(TAG, "không thấy PCF8574 (HW-171), kiểm tra 4 chân VCC GND SDA SCL");
    pcf_write(0, true);
}

bool board_pcf_ok(void) { return s_pcf != NULL; }

bool board_read_inputs(uint8_t *pins) { return s_pcf && i2c_master_receive(s_pcf, pins, 1, 50) == ESP_OK; }

void board_dac_mute(bool mute) { pcf_write(PCF_DAC_MUTE, !mute); }
void board_lcd_reset(bool asserted) { pcf_write(PCF_LCD_RST, !asserted); }

#if CONFIG_LOA_PCB_TEST
int board_battery_mv(void) { return -1; }
#else
static adc_oneshot_unit_handle_t s_adc;
static adc_cali_handle_t s_cali;

static void adc_init(void)
{
    adc_oneshot_unit_init_cfg_t uc = {.unit_id = ADC_UNIT_1};
    adc_oneshot_chan_cfg_t cc = {.atten = ADC_ATTEN_DB_2_5, .bitwidth = ADC_BITWIDTH_DEFAULT};   // tới ~1,05 V; pin 4,2 V cho 0,84 V
    ESP_ERROR_CHECK(adc_oneshot_new_unit(&uc, &s_adc));
    ESP_ERROR_CHECK(adc_oneshot_config_channel(s_adc, ADC_CHANNEL_3, &cc));
    adc_cali_curve_fitting_config_t cal = {.unit_id = ADC_UNIT_1, .chan = ADC_CHANNEL_3, .atten = cc.atten, .bitwidth = cc.bitwidth};
    if (adc_cali_create_scheme_curve_fitting(&cal, &s_cali) != ESP_OK) ESP_LOGW(TAG, "ADC chưa hiệu chuẩn");
}

int board_battery_mv(void)
{
    int s[24], n = 0, raw, mv;
    for (int i = 0; i < 24; i++) {
        if (adc_oneshot_read(s_adc, ADC_CHANNEL_3, &raw) != ESP_OK) continue;
        int j = n++;
        while (j > 0 && s[j - 1] > raw) { s[j] = s[j - 1]; j--; }
        s[j] = raw;
    }
    if (!n) return -1;
    // Bỏ 25% mẫu thấp nhất và 25% mẫu cao nhất để lọc nhiễu xung Wi-Fi / công suất loa
    int drop = n / 4, sum = 0, cnt = n - 2 * drop;
    for (int i = drop; i < n - drop; i++) sum += s[i];
    int avg_raw = sum / (cnt > 0 ? cnt : 1);
    if (!s_cali || adc_cali_raw_to_voltage(s_cali, avg_raw, &mv) != ESP_OK) mv = avg_raw * 1050 / 4095;
    return mv * VBAT_RATIO_X1000 / 1000;
}
#endif
#endif

#if !CONFIG_LOA_PCB_TEST_RADIO
static bool sd_mount(void)
{
    esp_vfs_fat_mount_config_t mc = {.max_files = 4, .allocation_unit_size = 16 * 1024};
    sdmmc_host_t host = SDSPI_HOST_DEFAULT();
    host.slot = SPI2_HOST;
#if CONFIG_LOA_SD_TEST
    host.max_freq_khz = 4000;   // bus SD trên dây jumper
#else
    host.max_freq_khz = SD_FREQ_KHZ;
#endif
    sdspi_device_config_t dev = SDSPI_DEVICE_CONFIG_DEFAULT();
    dev.gpio_cs = PIN_SD_CS;
    dev.host_id = SPI2_HOST;
    return esp_vfs_fat_sdspi_mount(SD_MOUNT, &host, &dev, &mc, &s_card) == ESP_OK;
}

static void sd_unmount(void) { esp_vfs_fat_sdcard_unmount(SD_MOUNT, s_card); }
static bool sd_alive(void) { return sdmmc_get_status(s_card) == ESP_OK; }

static void sd_bus_init(void)
{
    spi_bus_config_t bus = {.mosi_io_num = PIN_SD_MOSI, .miso_io_num = PIN_SD_MISO, .sclk_io_num = PIN_SD_SCK,
                            .quadwp_io_num = -1, .quadhd_io_num = -1, .max_transfer_sz = 4096};
    ESP_ERROR_CHECK(spi_bus_initialize(SPI2_HOST, &bus, SPI_DMA_CH_AUTO));
    // Thẻ chưa gắn thì lần thử nào cũng in lỗi; trạng thái đã hiện trên màn hình và web
    esp_log_level_set("sdspi_transaction", ESP_LOG_NONE);
    esp_log_level_set("sdmmc_sd", ESP_LOG_NONE);
    esp_log_level_set("sdmmc_common", ESP_LOG_NONE);
    esp_log_level_set("vfs_fat_sdmmc", ESP_LOG_NONE);
}
#endif

static i2s_std_clk_config_t i2s_clk(uint32_t rate) { return (i2s_std_clk_config_t)I2S_STD_CLK_DEFAULT_CONFIG(rate); }

static void i2s_init(void)
{
    i2s_chan_config_t cc = I2S_CHANNEL_DEFAULT_CONFIG(I2S_NUM_0, I2S_ROLE_MASTER);
    cc.dma_desc_num = 8;
    cc.dma_frame_num = 400;
    cc.auto_clear = true;   // hết dữ liệu thì phát im lặng thay vì lặp lại
    ESP_ERROR_CHECK(i2s_new_channel(&cc, &s_i2s, NULL));
    s_i2s_rate = 44100;
    i2s_std_config_t sc = {
        .clk_cfg = i2s_clk(s_i2s_rate),
        .slot_cfg = I2S_STD_PHILIPS_SLOT_DEFAULT_CONFIG(I2S_DATA_BIT_WIDTH_16BIT, I2S_SLOT_MODE_STEREO),
        .gpio_cfg = {.mclk = I2S_GPIO_UNUSED, .bclk = PIN_I2S_BCK, .ws = PIN_I2S_LRCK, .dout = PIN_I2S_DIN, .din = I2S_GPIO_UNUSED}};
    // PCM5102 tự tạo clock hệ thống từ BCK (chân SCL nối GND); khung 64 fs giữ BCK đủ nhanh cả với file 16 kHz
    sc.slot_cfg.slot_bit_width = I2S_SLOT_BIT_WIDTH_32BIT;
    sc.slot_cfg.ws_width = 32;
    ESP_ERROR_CHECK(i2s_channel_init_std_mode(s_i2s, &sc));
}

void audio_out_start(uint32_t rate)
{
#if CONFIG_LOA_SD_TEST || CONFIG_LOA_PCB_TEST
    if (!s_i2s) {
        ESP_LOGI(TAG, "khởi động I2S với PCM %u Hz; GPIO21 chuyển từ UART TX sang I2S DIN", (unsigned)rate);
        fflush(stdout);
        esp_rom_output_tx_wait_idle(CONFIG_ESP_CONSOLE_UART_NUM);
        i2s_init();
    }
#endif
    if (s_i2s_on && rate == s_i2s_rate) return;
    audio_out_stop();
    if (rate != s_i2s_rate) {
        i2s_std_clk_config_t c = i2s_clk(rate);
        if (i2s_channel_reconfig_std_clock(s_i2s, &c) != ESP_OK) ESP_LOGE(TAG, "I2S không chạy được %u Hz", (unsigned)rate);
        s_i2s_rate = rate;
    }
    s_i2s_on = i2s_channel_enable(s_i2s) == ESP_OK;
}

void audio_out_write(const int16_t *p, size_t frames)
{
    size_t done;
    if (!s_i2s_on || i2s_channel_write(s_i2s, p, frames * 4, &done, 1000) != ESP_OK) vTaskDelay(1);
}

void audio_out_stop(void)
{
    if (s_i2s_on) i2s_channel_disable(s_i2s);
    s_i2s_on = false;
}

static void hw_init(void)
{
#if CONFIG_LOA_SD_TEST
    gpio_config_t next = {
        .pin_bit_mask = 1ULL << PIN_SD_TEST_NEXT,
        .mode = GPIO_MODE_INPUT,
        .pull_up_en = GPIO_PULLUP_ENABLE,
    };
    ESP_ERROR_CHECK(gpio_config(&next));
#else
    gpio_config_t in = {.pin_bit_mask = 1ULL << PIN_PCF_INT, .mode = GPIO_MODE_INPUT};   // R9 kéo lên
    gpio_config(&in);
    i2c_init();
#if !CONFIG_LOA_PCB_TEST
    adc_init();
#endif
#endif
#if !CONFIG_LOA_PCB_TEST_RADIO
    sd_bus_init();
#endif
}

// GPIO21 vừa là TX của cổng log vừa là DIN của I2S: in hết log rồi mới giao chân cho I2S, kẻo log cuối thành rác.
static void late_init(void)
{
#if CONFIG_LOA_SD_TEST || CONFIG_LOA_PCB_TEST
#if !CONFIG_LOA_PCB_TEST_RADIO
    if (!sd_ready()) ESP_LOGW(TAG, "chưa gắn được thẻ SD; sẽ tự thử lại");
#endif
#else
    ESP_LOGI(TAG, "từ đây GPIO21 làm I2S DIN: cổng nối tiếp ngừng log (xem trạng thái trên màn hình hoặc web)");
    fflush(stdout);
    esp_rom_output_tx_wait_idle(CONFIG_ESP_CONSOLE_UART_NUM);
    i2s_init();
#endif
}

#else   // ------------------------------------------------------------- QEMU

volatile uint8_t g_sim_pins = 0xFF & ~PCF_MODE_C;   // núm ở vị trí SD
static wl_handle_t s_wl;
static uint32_t s_rate;

bool board_pcf_ok(void) { return true; }
bool board_read_inputs(uint8_t *pins) { *pins = g_sim_pins; return true; }
void board_dac_mute(bool mute) { static int last = -1; if (last != mute) ESP_LOGI(TAG, "SIM mute=%d", mute); last = mute; }
void board_lcd_reset(bool asserted) {}
int board_battery_mv(void) { return 3850; }

static bool sd_mount(void)
{
    esp_vfs_fat_mount_config_t mc = {.max_files = 4, .format_if_mount_failed = true};
    return esp_vfs_fat_spiflash_mount_rw_wl(SD_MOUNT, "storage", &mc, &s_wl) == ESP_OK;
}
static void sd_unmount(void) { esp_vfs_fat_spiflash_unmount_rw_wl(SD_MOUNT, s_wl); }
static bool sd_alive(void) { return true; }
static void hw_init(void) {}
static void late_init(void) {}

void audio_out_start(uint32_t rate) { if (rate != s_rate) ESP_LOGI(TAG, "SIM I2S %u Hz", (unsigned)rate); s_rate = rate; }
void audio_out_stop(void) {}

// Đo tần số (đếm điểm qua 0) và biên độ để biết tiếng giải mã ra có đúng không; chờ đúng thời gian thực.
void audio_out_write(const int16_t *p, size_t frames)
{
    static uint32_t n, cross[2], owed;
    static int peak[2], prev[2];
    for (size_t i = 0; i < frames; i++)
        for (int c = 0; c < 2; c++) {
            int v = p[2 * i + c];
            if (abs(v) > peak[c]) peak[c] = abs(v);
            if (prev[c] < 0 && v >= 0) cross[c]++;
            prev[c] = v;
        }
    n += frames;
    owed += frames * 1000;
    if (owed / s_rate >= 5) {
        vTaskDelay(pdMS_TO_TICKS(owed / s_rate));
        owed %= s_rate;
    }
    if (n >= s_rate * 2) {
        ESP_LOGI(TAG, "SIM audio %u Hz L=%u Hz/%d R=%u Hz/%d", (unsigned)s_rate, (unsigned)(cross[0] / 2), peak[0], (unsigned)(cross[1] / 2), peak[1]);
        n = cross[0] = cross[1] = peak[0] = peak[1] = 0;
    }
}
#endif   // --------------------------------------------------------- phần chung

void board_init(void)
{
    s_sd_mtx = xSemaphoreCreateMutex();
    hw_init();
    sd_poll();
#if CONFIG_LOA_RS25_UART_CHECK
    ESP_LOGI(TAG, "test RS25: xoay từng nấc, mỗi nấc giữ ít nhất 1 giây");
    for (unsigned i = 0; i < 45; i++) {
        uint8_t pins;
        if (board_read_inputs(&pins)) {
            ESP_LOGI(TAG, "RS25: MODE_C=%d MODE_D=%d",
                     (pins & PCF_MODE_C) != 0, (pins & PCF_MODE_D) != 0);
        } else {
            ESP_LOGW(TAG, "RS25: không đọc được HW-171");
        }
        vTaskDelay(pdMS_TO_TICKS(1000));
    }
#endif
    late_init();
}

bool sd_acquire(void)
{
    xSemaphoreTake(s_sd_mtx, portMAX_DELAY);
    bool ok = s_sd_mounted;
    if (ok) s_sd_refs++;
    xSemaphoreGive(s_sd_mtx);
    return ok;
}

void sd_release(void)
{
    xSemaphoreTake(s_sd_mtx, portMAX_DELAY);
    s_sd_refs--;
    xSemaphoreGive(s_sd_mtx);
}

bool sd_ready(void) { return s_sd_mounted; }

void sd_poll(void)
{
#if !CONFIG_LOA_PCB_TEST_RADIO
    xSemaphoreTake(s_sd_mtx, portMAX_DELAY);
    if (s_sd_mounted && s_sd_refs == 0 && !sd_alive()) {   // đang có file mở thì lỗi đọc sẽ lộ ra ở nơi đọc
        sd_unmount();
        s_sd_mounted = false;
        ESP_LOGW(TAG, "thẻ SD đã bị rút");
    }
    if (!s_sd_mounted && (s_sd_mounted = sd_mount())) ESP_LOGI(TAG, "đã gắn thẻ SD");
    xSemaphoreGive(s_sd_mtx);
#endif
}
