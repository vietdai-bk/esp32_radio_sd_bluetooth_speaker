# Hydros Speaker — ESP32-C3 Smart Audio Player & Flutter Controller App

A multi-source smart speaker powered by **ESP32-C3** (ESP-IDF v5.5) with a **Flutter** Android companion app for SD card music playback, Internet Radio, Bluetooth audio, direct YouTube-to-SD downloading, and Wi-Fi OTA firmware updates.

---

## Project Structure

```text
source_code/
├── firmware/               # ESP32-C3 Firmware (ESP-IDF v5.5)
│   ├── main/               # Core firmware (audio, radio, ST7789 LCD UI, OTA web, NVS, battery ADC)
│   ├── test/               # Host-side logic & UI unit tests
│   └── partitions.csv      # Dual-OTA partition table (ota_0 / ota_1)
├── app/
│   └── esp32_audio_app/    # Flutter Companion App (Android)
│       ├── lib/            # UI screens, state management, ESP32 API, YouTube downloader & Radio
│       └── android/        # Android native bridges (EJS solver & live Radio preview)
├── schematic_pcb/          # KiCad schematic, PCB layout & PDF exports
└── 3d_box/                 # 3D printable enclosure (.stl) & assembly previews
```

---

## Hardware Design (Schematic, PCB & 3D Enclosure)

### Schematic & PCB (KiCad)
- **KiCad files**: [loa_esp32c3.kicad_sch](schematic_pcb/loa_esp32c3.kicad_sch) · [loa_esp32c3.kicad_pcb](schematic_pcb/loa_esp32c3.kicad_pcb)
- **PDF exports**: [schematic.pdf](schematic_pcb/schematic.pdf) · [mach_in.pdf](schematic_pcb/mach_in.pdf)

![ESP32-C3 Speaker PCB](schematic_pcb/Screenshot%20from%202026-12-17%2011-54-16.png)

### 3D Printable Enclosure
- **STL files**: [mat_loa.stl](3d_box/mat_loa.stl) (front panel) · [than_hop.stl](3d_box/than_hop.stl) (main body)

| Enclosure Exterior | Enclosure Interior |
|---|---|
| ![3D Enclosure Exterior](3d_box/xem_hop.png) | ![3D Enclosure Interior](3d_box/xem_long_hop.png) |

### Flutter App Screenshots

| App Screen 1 | App Screen 2 | App Screen 3 |
|---|---|---|
| <img src="app/esp32_audio_app/assets/screen.jpg" width="240" alt="Hydros Speaker App Screen 1"> | <img src="app/esp32_audio_app/assets/screen1.jpg" width="240" alt="Hydros Speaker App Screen 2"> | <img src="app/esp32_audio_app/assets/screen2.jpg" width="240" alt="Hydros Speaker App Screen 3"> |

---

## Downloads (Prebuilt Release)

Prebuilt Android APK (`HydrosSpeaker-v1.0.0.apk`) and ESP32-C3 OTA firmware (`loa.bin`) are available on the [GitHub Releases](https://github.com/vietdai-bk/esp32_radio_sd_bluetooth_speaker/releases/tag/v1.0.0) page.

---

## Key Features

### 1. Firmware (ESP32-C3)
- **3 Audio Sources**: MicroSD Card (`MP3`, `AAC`, `WAV`), Internet Radio (`MP3`/`AAC`/`HLS .m3u8`), and Bluetooth (via MH-M28 module).
- **ST7789 LCD Display (240×240)**: Shows current track/station, playback progress, Wi-Fi signal, battery status, and Wi-Fi setup QR code.
- **Battery Monitoring & Charging Mode**:
  - Reads battery voltage via ADC with a 64-sample trimmed mean filter and hysteresis to prevent fluctuating percentages.
  - Displays battery percentage for `<= 99%` and a charging lightning icon at `100%`.
  - **Charging Mode**: While charging, hold **PREV** for **3 seconds** to pause audio, mute the DAC, and show a dedicated charging screen on the LCD (press **PLAY**, hold **PREV** for 3s, or unplug the charger to exit).
- **OTA-Only Web Server**: Open `http://<speaker-ip>` in a browser to upload firmware (`.bin`) to the dual-OTA partition (`ota_0`/`ota_1`), with on-device button confirmation (**NEXT** to approve, **PREV** to cancel) and automatic/manual rollback protection.

### 2. Flutter Companion App (`Hydros Speaker`)
- **Quick Connection & Wi-Fi Setup**: Scan the speaker's QR code or enter its IP; scan and switch the speaker's Wi-Fi network from the app.
- **Playback Control**: Switch between SD Card and Radio modes from the app, play/pause, skip tracks/stations, adjust volume, and manage files on the SD card.
- **30 Preset Radio Stations**: Categorized into 5 genres (*Vietnam, Chill & Lo-Fi, Jazz & Classical, Pop/Rock/Dance, International*) with **live preview directly on the phone** before adding stations to the speaker.
- **YouTube to SD Card**: Search YouTube with live autocomplete suggestions, extract audio, and upload directly to the speaker's MicroSD card.

---

## Hardware Controls

| Button / Control | Action |
|---|---|
| **Rotary Knob (RS25)** | Select audio source: SD Card / Radio / Bluetooth |
| **PLAY** (short press) | Play / Pause (also skips startup Wi-Fi QR screen or exits Charging Mode) |
| **PLAY** (hold 3s) | Start Wi-Fi AP and display QR code for Wi-Fi reconfiguration |
| **NEXT** | Next track / station · Approve pending OTA update |
| **PREV** (short press) | Previous track / station · Cancel pending OTA update |
| **PREV** (hold 3s while charging) | Toggle **Charging Mode** on the speaker LCD |

---

## Build & Flash Firmware

Requires **ESP-IDF v5.5**.

```bash
# 1. Run host unit tests
cd firmware
bash test/run.sh

# 2. Export ESP-IDF environment and build
source ~/esp/esp-idf/export.sh
idf.py build

# 3. Flash via USB (required once to write the dual-OTA partition table)
idf.py -p /dev/ttyUSB0 flash monitor
```

> After the dual-OTA partition table is flashed once, subsequent updates can be uploaded directly using `firmware/build/loa.bin` via `http://<speaker-ip>`.

---

## Build & Install Flutter App

Requires **Flutter SDK (>= 3.3)** and **Android SDK**.

```bash
cd app/esp32_audio_app

# Install dependencies
flutter pub get

# Run static analysis and tests
flutter analyze --no-pub
flutter test --no-pub

# Build release APK
flutter build apk --release
```

The release APK is generated at `app/esp32_audio_app/build/app/outputs/flutter-apk/app-release.apk`.

Install onto a connected Android device with USB Debugging enabled:

```bash
adb install -r --no-streaming build/app/outputs/flutter-apk/app-release.apk
```
