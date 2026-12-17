// Tạo mã QR phiên bản 3 (29x29) theo chuẩn ISO/IEC 18004, không cấp phát heap.
#pragma once
#include <stdbool.h>
#include <stdint.h>

#define QR_SIZE 29

typedef struct {
    uint8_t mod[QR_SIZE * QR_SIZE];   // 1 = ô đen, 0 = ô trắng, đánh chỉ số y * QR_SIZE + x
} qr_t;

// Mã hoá chuỗi chế độ byte (tối đa 42 byte mức M, 53 byte mức L). Trả về false nếu quá dài.
bool qr_encode(const char *text, qr_t *out);
