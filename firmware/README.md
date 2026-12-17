# ESP32-C3 Speaker Firmware (ESP-IDF v5.5)

## Full PCB Configuration

By default, the RS25 rotary switch selects **SD Card**, **Radio**, or **Bluetooth**. The ST7789 LCD, HW-171 (PCF8574 + buttons/switch), Wi-Fi, and battery voltage sensing are enabled. When the J15 physical buttons are not populated, use the Flutter app to control playback, tracks, stations, and volume in SD Card or Radio mode. In Bluetooth mode, playback is controlled on the phone paired with the MH-M28 module.

## PCB Test with Display & Audio

Enable `LOA_PCB_TEST` when testing with ST7789, HW-171, PCM5102A, and PAM8403:
- **Internet Radio source**: Firmware connects to saved Wi-Fi and automatically plays the last saved station (defaults to VOV1 on first run).
- **SD Card source**: Insert a FAT32 MicroSD card with audio files in the root directory into HW-125. Firmware auto-plays on boot and displays the track/station name and playback status. Play, Next, and Prev buttons on J15 work if populated.

Connect `J16.1 (R)` to PAM8403 `R-IN`, `J16.2 (AGND)` to Audio GND, and `J16.3 (L)` to `L-IN`. Disconnect any test jumper from `GPIO10` since `GPIO10` is the LCD `SCL` line.

In `idf.py menuconfig` → **Loa ESP32-C3**, you can switch the PCB test audio source or disable PCB test mode to restore full RS25 switch and battery sensing behavior.

## Standalone SD Card Auto-Play Test

Enable `LOA_SD_TEST` for a minimal ESP32-C3 + HW-125 + PCM5102A + PAM8403 setup:
- Copy MP3 files to the root directory of a FAT32 MicroSD card. On boot, firmware auto-plays at 60% volume and loops through tracks.
- To skip to the next track, briefly touch `GPIO10` (`IO10`, internal pull-up) to `GND` and release. Remove this jumper before using the LCD firmware since `GPIO10` is `SCL`.
- Keep PCM5102A `XMT` at `3.3 V` and `SCK` at `GND`. `GPIO18/19` are used for I2S, so prefer the USB-UART bridge for flashing.

## Build & Flash

```bash
source ~/esp/esp-idf/export.sh
cd firmware
bash test/run.sh
idf.py build
idf.py -p /dev/ttyUSB0 flash monitor   # Press Ctrl+] to exit monitor
```

If flashing fails to connect, hold `BOOT`, press `RESET`, release `BOOT`, and retry.
Once `GPIO21` switches from UART TX to I2S, serial monitor output stops; on the full PCB build, runtime logs are available at `http://<speaker-ip>/api/log`.

## Wi-Fi Provisioning

1. On boot without saved Wi-Fi credentials, the speaker starts an Access Point `LOA-xxxx` and displays a setup QR code for 2 minutes (with SSID, password, and `http://192.168.4.1`). Press **PLAY** to skip if only using SD/Bluetooth.
2. Connect using the Flutter app (or scan the QR code) to configure your 2.4 GHz Wi-Fi network.
3. Up to 8 successful Wi-Fi networks are saved in NVS and automatically scanned/reconnected on subsequent boots. Once online, the LCD displays the assigned IP address and turns off the AP after 30 seconds.

## Over-the-Air (OTA) Firmware Updates

- Flash once via UART (`idf.py -p /dev/ttyUSB0 flash`) to write the dual-OTA partition table (`ota_0` / `ota_1`) and rollback-capable bootloader.
- For subsequent updates, open `http://<speaker-ip>` in a browser and upload `build/loa.bin`. The speaker prompts for confirmation for 30 seconds: press **NEXT** on the speaker to approve or **PREV** to cancel.
- The previous firmware remains in the backup slot. If the new firmware crashes before auto-confirming (15 seconds), the bootloader automatically rolls back, or you can trigger rollback from the OTA web page.

## Controls & Media Specs

| Mode | Play | Next / Prev |
|---|---|---|
| **SD Card** | Play / Pause | Next / Previous track |
| **Radio** | Play / Stop | Next / Previous station |
| **Bluetooth** | Controlled on paired phone | — |

- **SD Card**: FAT32, audio files in the root directory (**MP3, AAC, WAV**).
- **Radio**: MP3/AAC (Icecast), `.m3u`, `.pls`, HLS `.m3u8`.
- **Battery**: `3.4 V` (0%) – `4.1 V` (100%); low-battery warnings at `20%`, `10%`, and `5%`. Stops playback if `<= 3.4 V` for 20 seconds and resumes above `3.56 V` (>10%). Hold **PREV** for 3 seconds while charging (`100%`) to enter **Charging Mode**.

## Hardware Calibration

- Battery reading offset: measure with a multimeter and adjust `VBAT_RATIO_X1000` in `main/board.h`.
- SD card read errors: lower `SD_FREQ_KHZ` in `main/board.h`.
