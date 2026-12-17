#!/bin/bash
# Kiểm thử trên máy tính (gcc + ffmpeg), không cần mạch. Ảnh màn hình ra test/out/lcd.png
set -e; cd "$(dirname "$0")"; mkdir -p out
F="-std=gnu17 -Wall -Wextra -Wno-unused-parameter -Wno-sign-compare -fsanitize=address,undefined -g -I../main"
gcc $F test_logic.c ../main/logic.c ../main/qr.c -o out/t && out/t
gcc $F -DUI_TEST ui_shots.c ../main/ui.c ../main/font.c ../main/logic.c ../main/qr.c -lm -o out/u && (cd out && ./u)
command -v ffmpeg >/dev/null && ffmpeg -v error -y -i out/1.ppm -i out/2.ppm -i out/3.ppm -i out/4.ppm -i out/5.ppm -i out/6.ppm -i out/7.ppm -i out/8.ppm -i out/9.ppm -i out/10.ppm -filter_complex hstack=10,scale=iw*1.5:-1 out/lcd.png && rm out/*.ppm
