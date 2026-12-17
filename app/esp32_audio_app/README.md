# Hydros Speaker — Flutter Companion App

Mobile companion application built with **Flutter** to control the **ESP32-C3 Smart Audio & Internet Radio Speaker**.

## Screenshots

| Screen 1 | Screen 2 | Screen 3 |
|---|---|---|
| <img src="assets/screen.jpg" width="240" alt="Hydros Speaker App Screen 1"> | <img src="assets/screen1.jpg" width="240" alt="Hydros Speaker App Screen 2"> | <img src="assets/screen2.jpg" width="240" alt="Hydros Speaker App Screen 3"> |

## Key Features
1. **Lock-Screen Media Pop-up**:
   - Integrates `audio_service` (`SpeakerMediaHandler`) + `AudioServiceActivity` in `AndroidManifest.xml` to show media controls (Previous / Play-Pause / Next / Stop) on the lock screen and notification shade while the speaker is playing.
2. **Audio Source Switching**:
   - Switch between **SD Card** and **Internet Radio** directly from the app (while physical RS25 rotary switch changes continue to take precedence).
3. **SD Card Library & Playback Control**:
   - Browse, search, play, or delete `MP3`, `AAC`, and `WAV` files on the FAT32 MicroSD card.
   - Synchronized volume slider and playback progress bar.
4. **Upload Audio from Phone**:
   - Pick `.mp3`, `.aac`, or `.wav` files from the phone, normalize filenames for FAT32 / LCD display, and upload directly to the speaker's SD card.
5. **Internet Radio & Live Preview**:
   - Includes **30 preset radio stations** across 5 genres (*Vietnam, Chill & Lo-Fi, Jazz & Classical, Pop/Rock/Dance, International*).
   - Preview any preset station directly on the phone via Android `MediaPlayer` (`esp32_audio_app/radio_preview`) before adding it to the speaker, or add custom HTTP/HTTPS stream URLs.
6. **YouTube Search & Upload to SD**:
   - Live search suggestions, audio extraction, and direct upload from YouTube to the speaker's SD card.
7. **QR Code & Wi-Fi Provisioning**:
   - Scan Wi-Fi / speaker connection QR codes (`WIFI:...`, `ESP32AUDIO:...`) and configure/switch the speaker's Wi-Fi network.

## ESP32-C3 HTTP API Endpoints
| Endpoint | Method | Description |
|---|---|---|
| `/api/status` | `GET` | Poll speaker state (mode, track/station, volume, battery, Wi-Fi IP/RSSI) |
| `/api/cmd` | `POST` | Send playback/mode commands (`toggle`, `next`, `prev`, `file`, `station`, `volume`, `mode`) |
| `/api/files` | `GET` | List audio files on the MicroSD card |
| `/api/upload?name=...` | `POST` | Upload audio file to the MicroSD card |
| `/api/delete` | `POST` | Delete an audio file from the MicroSD card |
| `/api/stations` | `GET` / `POST` | Fetch or save the speaker's radio station list |
| `/api/wifi`, `/api/wifi_scan` | `GET` / `POST` | Scan, configure, switch, or delete saved Wi-Fi networks |

## Running & Building

```bash
cd app/esp32_audio_app
flutter pub get
flutter analyze --no-pub
flutter test --no-pub
flutter run
```
