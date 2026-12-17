#!/bin/bash
# Chạy firmware trong máy ảo: test/qemu.sh   (thoát: Ctrl+A rồi X; thêm "moi" để xoá sạch dữ liệu cũ)
set -e; cd "$(dirname "$0")/.."
. ~/esp/esp-idf/export.sh >/dev/null 2>&1
echo "Đang build (lần đầu vài phút)..."
idf.py -B build_qemu -DSDKCONFIG=build_qemu/sdkconfig "-DSDKCONFIG_DEFAULTS=sdkconfig.defaults;sdkconfig.qemu" build > /tmp/loa_qemu_build.log 2>&1 || { tail -30 /tmp/loa_qemu_build.log; exit 1; }
cd build_qemu
if [ "$1" = moi ] || [ ! -f flash.bin ] || [ loa.bin -nt flash.bin ]; then   # giữ nhạc đã tải lên nếu firmware không đổi
  python -m esptool --chip esp32c3 merge_bin --fill-flash-size 4MB -o flash.bin @flash_args >/dev/null
fi
cat <<'T'

  Web:        http://localhost:8090
  Xoay núm:   Thẻ nhớ    http://localhost:8090/api/sim?pins=239
              Radio      http://localhost:8090/api/sim?pins=223
              Bluetooth  http://localhost:8090/api/sim?pins=255
  Thoát:      Ctrl+A rồi bấm X

T
exec ~/.espressif/tools/qemu-riscv32/*/qemu/bin/qemu-system-riscv32 -M esp32c3 -m 4M -icount 3 \
  -drive file=flash.bin,if=mtd,format=raw -nic user,model=open_eth,hostfwd=tcp:127.0.0.1:8090-:80 \
  -global driver=timer.esp32c3.timg,property=wdt_disable,value=true -display none \
  -chardev stdio,id=c,mux=on,signal=off,logfile=q.log -serial chardev:c -mon chardev=c
