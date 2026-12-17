#pragma once
#include <stdbool.h>
#include <stdint.h>
typedef struct {
    bool online, ap;            // đã vào mạng nhà / đang phát Wi-Fi cài đặt
    char ip[16];                // địa chỉ mở web: của mạng nhà, hoặc 192.168.4.1
    char ssid[33];
    char ap_ssid[33], ap_pass[16];
    int rssi;
} net_status_t;

typedef struct {
    char ssid[33];
    int8_t rssi;
    bool open;
} wifi_ap_info_t;

void net_start(void);
bool net_online(void);
bool net_ap(void);
void net_status(net_status_t *out);
void net_low_latency(bool on);                         // tắt tiết kiệm điện Wi-Fi khi nghe radio
void net_set_wifi(const char *ssid, const char *pass); // lưu và kết nối lại
bool net_forget_wifi(const char *ssid);
void net_force_ap(void);                           // ép bật AP cài đặt 3 phút (kể cả khi đang online)
void net_ap_allow_off(void);                       // tắt AP nếu đang online (khi người dùng thoát màn hình QR)
uint32_t net_ip_seq(void);                         // tăng mỗi lần nhận IP mới (IP_EVENT_STA_GOT_IP)
int net_scan_wifi(wifi_ap_info_t *out, int max);   // quét mạng 2,4 GHz quanh loa (-1 nếu đang bận)
