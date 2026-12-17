# Firmware loa ESP32-C3 (ESP-IDF v5.5)

## Cấu hình bo đầy đủ

Cấu hình mặc định dùng núm RS25 để chọn Thẻ nhớ, Radio hoặc Bluetooth. Màn hình, HW-171, Wi-Fi và đọc điện áp pin được bật. Khi chưa lắp các nút J15, dùng trang web của loa để chọn bài, chọn kênh, phát/dừng và chỉnh âm lượng trong chế độ Thẻ nhớ hoặc Radio. Ở chế độ Bluetooth, điều khiển trên điện thoại đã ghép với MH-M28.

## Test PCB với màn hình và loa

Bật `LOA_PCB_TEST` khi dùng ST7789, HW-171, PCM5102A và PAM8403. Với nguồn phát **Radio Internet**, firmware chờ loa kết nối Wi-Fi có Internet rồi tự phát kênh đã lưu. Lần đầu dùng VOV1. Với nguồn phát **Thẻ SD**, cắm HW-125 và thẻ FAT32 có nhạc ở thư mục gốc. Firmware tự phát khi bật nguồn. Màn hình hiển thị tên kênh hoặc bài nhạc và trạng thái phát. Có thể dùng các nút Play, Next và Prev trên J15 nếu đã lắp.

Nối J16.1 (R) với PAM8403 R-IN, J16.2 (AGND) với GND Audio và J16.3 (L) với L-IN. Tháo dây chạm GND khỏi GPIO10 vì GPIO10 là SCL của LCD.

Trong `idf.py menuconfig` → **Loa ESP32-C3**, đổi **Nguồn phát khi test PCB** thành **Thẻ SD** để tự phát nhạc từ thẻ. Tắt **Test PCB: màn hình và tự phát âm thanh** để dùng núm RS25 và cảm biến pin trên bo đầy đủ. Sau khi đổi cấu hình, build và nạp lại.

## Test tự phát nhạc từ thẻ SD trên mạch rời

Bật `LOA_SD_TEST` cho mạch ESP32-C3 + HW-125 + PCM5102A + PAM8403. Chép một bài MP3 từ thư mục `../nhac_the_sd` vào thư mục gốc của thẻ FAT32 rồi cắm thẻ. Sau khi nạp và bật nguồn, firmware tự phát bài đã lưu nếu còn trên thẻ, hoặc bài đầu theo tên, ở mức âm lượng 60%. Hết bài sẽ tự chuyển bài và quay vòng. Nếu chưa gắn được thẻ hoặc chưa có bài, firmware sẽ thử lại.

Để chuyển bài, chạm dây từ GPIO10 (IO10) vào GND rồi nhấc ra. GPIO10 có kéo lên nội bộ. Giữ dây ở GND chỉ chuyển một bài, và nhấc dây ra trước lần chạm tiếp theo. Tháo dây này trước khi dùng lại firmware cho màn hình, vì GPIO10 là chân SCL của LCD.

Giữ `XMT` của PCM5102A ở mức 3,3 V và `SCK` của PCM5102A ở GND. GPIO18/19 dùng cho I2S, nên ưu tiên cổng USB–UART để nạp. Nếu bo chỉ có USB native và mất cổng sau khi chạy, giữ BOOT rồi bấm RESET để vào chế độ nạp. Bản test ghi log gắn thẻ, tên bài và tần số mẫu đã giải mã trước khi GPIO21 chuyển từ UART sang I2S.

Để dùng lại bo đầy đủ, mở `idf.py menuconfig` → **Loa ESP32-C3** và tắt **Test tự phát nhạc từ thẻ SD**, sau đó build và nạp lại.

## Nạp
```bash
. ~/esp/esp-idf/export.sh
cd ~/VXL/Final_project/firmware
idf.py build
idf.py -p /dev/ttyUSB0 flash monitor     # thoát monitor: Ctrl+]
```
Không nạp được thì giữ BOOT, bấm RESET, thả BOOT rồi chạy lại.
Khi GPIO21 chuyển từ UART TX sang I2S, monitor mất chữ hoặc ra ký tự lạ. Trên bản bo đầy đủ, xem log ở `http://<địa chỉ loa>/api/log`.

## Kết nối Wi-Fi trên PCB
1. Khi bật máy mà chưa có Wi-Fi, loa phát Wi-Fi `LOA-xxxx` và hiện mã QR cài đặt trong 2 phút (kèm tên Wi-Fi, mật khẩu và `http://192.168.4.1`). Bấm nút Play để bỏ qua ngay nếu chỉ nghe Thẻ nhớ/Bluetooth; nếu xoay núm sang Radio mà chưa có Wi-Fi, màn hình QR vẫn hiển thị để kết nối.
2. Quét mã QR trên điện thoại để vào Wi-Fi `LOA-xxxx` (hoặc nối thủ công), mở `http://192.168.4.1`, kéo xuống mục Wi-Fi, nhập mạng nhà (2,4 GHz).
3. Loa tự lưu tối đa 8 mạng Wi-Fi đã kết nối thành công vào bộ nhớ (NVS) và tự động quét chọn lại ở những lần bật sau. Khi đã vào mạng, màn hình hiện địa chỉ mới (ví dụ `http://192.168.1.105`) và Wi-Fi `LOA-xxxx` tắt sau 30 giây.

Web không có mật khẩu: ai chung Wi-Fi đều điều khiển được loa.

## Cập nhật phần mềm qua Wi-Fi (OTA)
- Lần đầu đổi sang bảng phân vùng OTA kép (`ota_0` / `ota_1`), cần nạp qua UART một lần (`idf.py -p /dev/ttyUSB0 flash`) để cập nhật bảng phân vùng và bootloader hỗ trợ rollback.
- Từ các lần sau, mở trang web của loa (`http://<địa chỉ loa>`), kéo xuống mục **Cập nhật phần mềm (OTA)** và chọn file `build/loa.bin`. Trên màn hình loa sẽ hiện yêu cầu xác nhận trong 30 giây: nhấn nút **NEXT** trên loa để đồng ý nạp hoặc **PREV** để huỷ (hết 30 giây sẽ tự huỷ).
- Bản cũ luôn được giữ ở phân vùng còn lại làm bản backup: nếu bản mới bị treo hoặc khởi động lỗi trước khi tự xác nhận sau 15 giây, bootloader sẽ tự động quay về bản cũ. Có thể bấm **Khôi phục bản backup** trên web để quay lại bản trước đó bất kỳ lúc nào.

| Núm | Play | Next / Prev |
|---|---|---|
| Thẻ nhớ | phát / tạm dừng | bài sau / trước |
| Radio | nghe / dừng | kênh sau / trước |
| Bluetooth | điều khiển trên điện thoại | |

- Thẻ SD định dạng FAT32, nhạc để ở thư mục gốc: **MP3, AAC, WAV**. FLAC không đủ RAM.
- Radio: MP3/AAC (Icecast), `.m3u`, `.pls`, HLS `.m3u8`. Sửa danh sách kênh trên web.
- Núm quyết định chế độ (nó chuyển mạch âm thanh thật), nên web không đổi chế độ được.
- Pin tính theo dải `3,4 V` (0%) – `4,1 V` (100%); cảnh báo pin yếu ở các mốc `20%`, `10%`, `5%`. Pin ≤ `3,4 V` trong 20 giây thì dừng phát; sạc lên trên `3,56 V` (>10%) thì phát lại được.

## Chỉnh theo mạch thật
- Phần trăm pin lệch: đo pin bằng đồng hồ rồi sửa `VBAT_RATIO_X1000` trong `main/board.h`.
- Thẻ SD hay lỗi: giảm `SD_FREQ_KHZ` trong `main/board.h`.
- Màn hình ngược màu hoặc ngược chiều: lệnh `0x21` và `0x36` trong `main/lcd.c`.

## Kiểm thử không cần mạch
- `test/run.sh`: logic và ảnh màn hình (`test/out/lcd.png`).
- `test/qemu.sh`: chạy firmware trong máy ảo, xem web ở `http://localhost:8090` (không có màn hình LCD và tiếng). Đôi khi máy ảo đứng do lỗi của QEMU: thoát rồi chạy lại.
- `test/qemu_test.py <thư mục nhạc mẫu> build_qemu/q.log`: kiểm thử tự động khi máy ảo đang chạy.
