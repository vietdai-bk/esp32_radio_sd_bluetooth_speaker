// Cấu hình lưu trong NVS.
#pragma once
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#include "logic.h"

#define STATIONS_MAX 24
typedef struct { char name[48]; char url[URL_MAX]; } station_t;

void store_init(void);
void store_set_str(const char *key, const char *val);
void store_get_str(const char *key, char *out, size_t sz, const char *def);
void store_set_int(const char *key, int32_t val);
int32_t store_get_int(const char *key, int32_t def);

int stations_count(void);
bool stations_get(int i, station_t *out);
// Thay toàn bộ danh sách. list: n kênh. false nếu không lưu được.
bool stations_set(const station_t *list, int n);

int wifi_saved_count(void);
int wifi_saved_load(wifi_cred_t *out, int max);
bool wifi_saved_get(const char *ssid, wifi_cred_t *out);
bool wifi_saved_upsert(const char *ssid, const char *pass);
bool wifi_saved_remove(const char *ssid);
