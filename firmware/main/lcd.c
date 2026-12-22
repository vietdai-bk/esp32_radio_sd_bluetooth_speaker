#include "lcd.h"
#include "sdkconfig.h"
#if !CONFIG_LOA_QEMU
#include "board.h"
#include "driver/gpio.h"
#include "esp_attr.h"
#include "esp_check.h"
#include "esp_cpu.h"
#include "freertos/FreeRTOS.h"
#include "freertos/task.h"
#include "soc/gpio_reg.h"

// Nửa chu kỳ SCL tính bằng chu kỳ CPU 160 MHz: 64 -> ~1,2 MHz. Đo trên mạch thật với dây Dupont:
// 1,6 MHz chạy, 2,7 MHz trở lên màn hình mất dữ liệu. Dây ngắn/hàn chắc thì có thể giảm số này.
#define HALF_CYCLES 64
#define SCL_M (1UL << PIN_LCD_SCL)
#define SDA_M (1UL << PIN_LCD_SDA)

static inline void IRAM_ATTR wait_from(uint32_t t)
{
    while (esp_cpu_get_cycle_count() - t < HALF_CYCLES) {}
}

// Không có CS nên dùng SPI mode 3 (SCL nghỉ ở mức cao), LCD chốt dữ liệu ở sườn lên.
// Ghi thẳng thanh ghi GPIO, cùng đường bus với chân DC nên thứ tự luôn đúng.
static void IRAM_ATTR send_byte(uint32_t v)
{
    for (int i = 7; i >= 0; i--) {
        uint32_t t = esp_cpu_get_cycle_count();
        REG_WRITE(GPIO_OUT_W1TC_REG, SCL_M);
        REG_WRITE(v >> i & 1 ? GPIO_OUT_W1TS_REG : GPIO_OUT_W1TC_REG, SDA_M);
        wait_from(t);
        t = esp_cpu_get_cycle_count();
        REG_WRITE(GPIO_OUT_W1TS_REG, SCL_M);
        wait_from(t);
    }
}

static void cmd(uint8_t c, const uint8_t *data, size_t n)
{
    gpio_set_level(PIN_LCD_DC, 0);
    send_byte(c);
    gpio_set_level(PIN_LCD_DC, 1);
    while (n--) send_byte(*data++);
}

void lcd_window(int x, int y, int w, int h)
{
    int x1 = x + w - 1, y1 = y + h - 1;
    cmd(0x2A, (uint8_t[]){0, x, 0, x1}, 4);
    cmd(0x2B, (uint8_t[]){0, y, 0, y1}, 4);
    cmd(0x2C, NULL, 0);
}

void IRAM_ATTR lcd_pixels(const uint16_t *px, size_t n)
{
    size_t sent = 0;
    while (n--) {
        send_byte(*px >> 8);
        send_byte(*px++ & 0xFF);
        if ((++sent & 0xFF) == 0) taskYIELD();
    }
}

void lcd_init(void)
{
    // Đặt SCL = 1 TRƯỚC khi bật ngõ ra: nếu chân ra mức 0 rồi mới lên 1, LCD (CS nối GND) đếm thêm một bit rác
    // và lệch nhịp byte tới khi bị reset cứng.
    gpio_set_level(PIN_LCD_SCL, 1);
    gpio_config_t io = {.pin_bit_mask = 1ULL << PIN_LCD_SCL | 1ULL << PIN_LCD_SDA | 1ULL << PIN_LCD_DC, .mode = GPIO_MODE_OUTPUT};
    ESP_ERROR_CHECK(gpio_config(&io));
    gpio_set_drive_capability(PIN_LCD_SCL, GPIO_DRIVE_CAP_0);   // sườn xung mềm hơn, đỡ dội trên dây dài
    gpio_set_drive_capability(PIN_LCD_SDA, GPIO_DRIVE_CAP_0);

    board_lcd_reset(true);
    vTaskDelay(pdMS_TO_TICKS(20));
    board_lcd_reset(false);
    vTaskDelay(pdMS_TO_TICKS(130));
    cmd(0x01, NULL, 0);                            // SWRESET: phòng khi chân RES không nối
    vTaskDelay(pdMS_TO_TICKS(130));
    cmd(0x11, NULL, 0);                            // SLPOUT
    vTaskDelay(pdMS_TO_TICKS(130));
    cmd(0x3A, (uint8_t[]){0x55}, 1);               // RGB565
    // Thông số nguồn/VCOM/gamma của nhà sản xuất module 1.3" 240x240. Để mặc định thì tấm IPS giữ bóng ảnh cũ
    // (thấy mờ mờ mã QR dưới màn hình mới), đã gặp trên mạch thật.
    cmd(0xB2, (uint8_t[]){0x0C, 0x0C, 0x00, 0x33, 0x33}, 5);   // PORCTRL
    cmd(0xB7, (uint8_t[]){0x35}, 1);               // GCTRL
    cmd(0xBB, (uint8_t[]){0x19}, 1);               // VCOMS
    cmd(0xC0, (uint8_t[]){0x2C}, 1);               // LCMCTRL
    cmd(0xC2, (uint8_t[]){0x01}, 1);               // VDVVRHEN
    cmd(0xC3, (uint8_t[]){0x12}, 1);               // VRHS
    cmd(0xC4, (uint8_t[]){0x20}, 1);               // VDVS
    cmd(0xC6, (uint8_t[]){0x0F}, 1);               // FRCTRL2: 60 Hz
    cmd(0xD0, (uint8_t[]){0xA4, 0xA1}, 2);         // PWCTRL1
    cmd(0xE0, (uint8_t[]){0xD0, 0x04, 0x0D, 0x11, 0x13, 0x2B, 0x3F, 0x54, 0x4C, 0x18, 0x0D, 0x0B, 0x1F, 0x23}, 14);
    cmd(0xE1, (uint8_t[]){0xD0, 0x04, 0x0C, 0x11, 0x13, 0x2C, 0x3F, 0x44, 0x51, 0x2F, 0x1F, 0x1F, 0x20, 0x23}, 14);
    cmd(0x36, (uint8_t[]){0x00}, 1);               // hướng dọc; lắp ngược thì đổi thành 0xC0 và cộng 80 vào hàng
    cmd(0x21, NULL, 0);                            // INVON: tấm IPS cần đảo màu
    cmd(0x13, NULL, 0);                            // NORON
    static const uint16_t black[LCD_W];
    lcd_window(0, 0, LCD_W, LCD_H);
    for (int y = 0; y < LCD_H; y++) lcd_pixels(black, LCD_W);
    cmd(0x29, NULL, 0);                            // DISPON
}
#else
void lcd_init(void) {}
void lcd_window(int x, int y, int w, int h) {}
void lcd_pixels(const uint16_t *px, size_t n) {}
#endif
