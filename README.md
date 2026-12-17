# Hydros Speaker — Loa thông minh ESP32-C3 & App điều khiển Flutter

Hệ thống loa đa năng sử dụng vi điều khiển **ESP32-C3** (ESP-IDF v5.5) kết hợp ứng dụng **Flutter** trên Android để phát nhạc từ thẻ nhớ SD, nghe Radio Internet, phát qua Bluetooth, tải nhạc YouTube trực tiếp lên thẻ SD và cập nhật phần mềm qua Wi-Fi (OTA).

---

## Cấu trúc dự án

```text
source_code/
├── firmware/               # Firmware ESP32-C3 (ESP-IDF v5.5)
│   ├── main/               # Mã nguồn chính (audio, radio, UI LCD, web OTA, NVS, ADC pin)
│   ├── test/               # Unit test logic & UI chạy trên host
│   └── partitions.csv      # Bảng phân vùng OTA kép (ota_0 / ota_1)
└── app/
    └── esp32_audio_app/    # Ứng dụng Flutter điều khiển loa (Android)
        ├── lib/            # Giao diện, state, API ESP32, YouTube downloader & Radio
        └── android/        # Mã nguồn Android (MethodChannel EJS & nghe thử Radio)
```

---

## Tính năng chính

### 1. Firmware (ESP32-C3)
- **3 chế độ phát**: Thẻ nhớ SD (`MP3`, `AAC`, `WAV`), Radio Internet (`MP3`/`AAC`/`HLS .m3u8`), Bluetooth (qua module MH-M28).
- **Màn hình LCD ST7789 (240×240)**: hiển thị tên bài/kênh, tiến trình, trạng thái mạng, mức pin và mã QR cấu hình Wi-Fi.
- **Quản lý pin & Chế độ sạc**:
  - Đo điện áp pin qua ADC với lọc trung bình cắt ngọn (64 mẫu) và hysteresis chống nhảy số.
  - Từ `99%` trở xuống hiển thị `%` pin; khi cắm sạc (`100%`) hiển thị biểu tượng tia sét.
  - **Chế độ sạc pin**: khi đang cắm sạc, nhấn giữ nút **PREV** trong **3 giây** để tạm dừng phát nhạc, tắt tiếng DAC và hiển thị màn hình sạc trên LCD (nhấn **PLAY**, giữ **PREV** 3 giây hoặc rút sạc để thoát).
- **Web Server OTA**: truy cập `http://<ip-loa>` trên trình duyệt để cập nhật firmware (`.bin`) qua OTA kép (`ota_0`/`ota_1`), yêu cầu bấm **NEXT** trên loa để xác nhận (hoặc **PREV** để hủy) và hỗ trợ khôi phục bản dự phòng (rollback).

### 2. App Flutter (`Hydros Speaker`)
- **Kết nối & cài đặt Wi-Fi**: quét mã QR của loa hoặc nhập IP để kết nối; hỗ trợ quét/đổi Wi-Fi cho loa.
- **Điều khiển phát nhạc**: chuyển đổi giữa Thẻ SD và Radio ngay trên app, phát/tạm dừng, chuyển bài/kênh, chỉnh âm lượng và quản lý file nhạc trên thẻ SD.
- **Kho 30 kênh Radio gợi ý**: chia theo 5 nhóm thể loại (*Việt Nam, Chill & Lo-Fi, Jazz & Cổ điển, Pop/Rock/Dance, Quốc tế*), cho phép **nghe thử trực tiếp trên điện thoại** trước khi bấm **Thêm** lên loa.
- **Tìm & tải nhạc YouTube lên thẻ SD**: hỗ trợ gợi ý từ khóa tìm kiếm, trích xuất âm thanh và tải thẳng lên thẻ nhớ của loa.

---

## Điều khiển nút cứng trên loa

| Nút / Thao tác | Chức năng |
|---|---|
| **Núm xoay (RS25)** | Chọn nguồn phát: Thẻ SD / Radio / Bluetooth |
| **PLAY** (nhấn nhanh) | Phát / Tạm dừng (hoặc bỏ qua màn hình QR Wi-Fi lúc khởi động / thoát Chế độ sạc) |
| **PLAY** (giữ 3 giây) | Bật AP phát Wi-Fi và hiện mã QR cài đặt lại Wi-Fi |
| **NEXT** | Bài / kênh tiếp theo · Xác nhận nạp OTA khi có yêu cầu |
| **PREV** (nhấn nhanh) | Bài / kênh trước đó · Hủy nạp OTA khi có yêu cầu |
| **PREV** (giữ 3 giây khi đang sạc) | Bật / tắt **Chế độ sạc pin** trên màn hình loa |

---

## Hướng dẫn Build & Nạp Firmware

Yêu cầu đã cài đặt **ESP-IDF v5.5**.

```bash
# 1. Chạy unit test trên host
cd firmware
bash test/run.sh

# 2. Kích hoạt môi trường ESP-IDF và build
source ~/esp/esp-idf/export.sh
idf.py build

# 3. Nạp qua USB (bắt buộc ở lần đầu để nạp bảng phân vùng OTA kép)
idf.py -p /dev/ttyUSB0 flash monitor
```

> Sau khi đã nạp bảng phân vùng OTA một lần, các bản cập nhật sau có thể nạp trực tiếp file `firmware/build/loa.bin` qua giao diện web `http://<ip-loa>`.

---

## Hướng dẫn Build & Cài đặt App Flutter

Yêu cầu **Flutter SDK (>= 3.3)** và **Android SDK**.

```bash
cd app/esp32_audio_app

# Cài dependencies
flutter pub get

# Kiểm tra phân tích tĩnh và chạy test
flutter analyze --no-pub
flutter test --no-pub

# Build file APK release
flutter build apk --release
```

File APK sau khi build nằm tại: `app/esp32_audio_app/build/app/outputs/flutter-apk/app-release.apk`.

Cài đặt lên điện thoại Android đang bật USB Debugging:

```bash
adb install -r --no-streaming build/app/outputs/flutter-apk/app-release.apk
```
