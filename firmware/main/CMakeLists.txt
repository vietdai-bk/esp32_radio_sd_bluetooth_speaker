idf_component_register(
    SRCS "main.c" "board.c" "player.c" "source.c" "logic.c" "store.c" "net.c" "web.c" "lcd.c" "ui.c" "font.c" "qr.c" "ota.c"
    INCLUDE_DIRS "."
    PRIV_REQUIRES driver esp_adc esp_driver_i2c esp_driver_i2s esp_driver_sdspi esp_driver_spi esp_driver_gpio
                  fatfs sdmmc wear_levelling nvs_flash esp_wifi esp_netif esp_event esp_eth esp_http_server esp_http_client
                  mbedtls json esp_timer hal app_update esp_app_format bootloader_support esp_partition
    EMBED_TXTFILES "index.html")
