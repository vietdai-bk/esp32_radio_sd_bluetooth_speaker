# ESP32-C3 Audio & Internet Radio App (Flutter)

Ứng dụng di động viết bằng **Flutter** dành cho đồ án **"Máy nghe nhạc và Radio Internet dùng ESP32-C3"**.

## Tính năng chính
1. **Pop-up điều khiển khi tắt màn hình (Lock-screen Media Pop-up):**
   - Tích hợp `audio_service` (`SpeakerMediaHandler`) + `AudioServiceActivity` trong `AndroidManifest.xml` và `UIBackgroundModes: audio` trên iOS để hiển thị thẻ điều khiển (Trước / Phát-Dừng / Sau / Dừng) ngay trên màn hình khóa điện thoại khi loa ESP32-C3 đang phát.
   - Có màn hình **"Xem thử Pop-up màn hình khóa"** ngay trong ứng dụng để kiểm tra trực quan.
2. **Chuyển chế độ phát (Loại trừ nhau):**
   - Chuyển nhanh giữa **Thẻ SD**, **Radio Internet** và **Bluetooth** (điều khiển Relay DPDT GPIO7 cho module thu A2DP ngoài).
3. **Chọn bài / Chọn đài & Tăng giảm âm lượng:**
   - Duyệt, tìm kiếm, phát hoặc xóa tệp MP3/WAV trên thẻ MicroSD FAT32.
   - Thanh trượt âm lượng + nút `- / + / Tắt tiếng` đồng bộ với MAX98357A.
4. **Tải nhạc từ điện thoại lên loa ESP32-C3:**
   - Chọn tệp `.mp3` / `.wav`, tự động bỏ dấu tiếng Việt & chuẩn hóa tên tệp FAT32 để hiển thị chuẩn trên màn hình ST7789 240×240.
   - Tự động tạm dừng phát nhạc từ thẻ SD khi đang upload, truyền theo từng gói 4 KB.
5. **Thêm kênh Radio Internet:**
   - Danh sách các đài HTTP MP3 sẵn có (Jazz FM, VOV1, VOV3, Lofi...) và hộp thoại thêm kênh mới có cảnh báo nếu dùng `HTTPS` hoặc `AAC/HLS`.
6. **Tìm nhạc trực tiếp từ YouTube & Tải lên loa:**
   - Tìm kiếm trực tiếp trên YouTube qua `youtube_explode_dart` (không cần API key), theo dõi 3 bước tải xuống → đóng gói MP3 → ghi lên thẻ SD ESP32-C3.
   - *Lưu ý triển khai thực tế:* Nếu muốn chuyển đổi container WebM/M4A của YouTube sang MP3 128 kbps ngay trên điện thoại trước khi gửi tới `libhelix` của ESP32-C3, có thể gắn thêm `ffmpeg_kit_flutter_audio` tại `YoutubeService.fetchAudioStream`.
7. **Quét QR kết nối WiFi & Bluetooth:**
   - Hỗ trợ mã QR WiFi chuẩn (`WIFI:T:WPA;S:...;P:...;;`), QR Bluetooth (`BT:NAME=...;MAC=...;PIN=...`) và QR tổng hợp `ESP32AUDIO:...`.
   - Có sẵn trình tạo mã QR chia sẻ thông tin kết nối của loa.

## Giao tiếp HTTP API với Firmware ESP32-C3
| Endpoint | Phương thức | Mô tả |
|---|---|---|
| `/status` | `GET` | Polling ~1s lấy nguồn phát, trạng thái, âm lượng, WiFi RSSI, Heap trống |
| `/cmd` | `POST` | Gửi lệnh JSON (`set_source`, `play`, `pause`, `next`, `prev`, `play_track`, `play_radio`, `set_volume`, `mute`) |
| `/tracks` | `GET` / `DELETE` | Liệt kê hoặc xóa tệp `.mp3`/`.wav` trên thẻ SD |
| `/upload?name=...` | `POST` | Ghi luồng dữ liệu từng gói 4 KB vào thẻ MicroSD |
| `/radio`, `/radio/add` | `GET` / `POST` / `DELETE` | Quản lý danh sách đài Radio HTTP MP3 |
| `/wifi/config` | `POST` | Gửi SSID và mật khẩu WiFi mới cho ESP32-C3 |

## Chạy dự án trên máy có Flutter SDK
```bash
cd esp32_audio_app
flutter pub get
flutter run
```
> Mặc định ứng dụng khởi động ở **Chế độ Demo** (đầy đủ dữ liệu mẫu để kiểm thử toàn bộ UI). Vào tab **Kết nối** để tắt Demo và nhập IP của mạch ESP32-C3 thật.
