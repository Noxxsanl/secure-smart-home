/*
 * board_loads — tải của Node: đèn, quạt qua relay. Hai chân GPIO đưa ra header (Relay_1, Relay_2) sang module relay
 * rời 2 kênh 12 V.
 *
 * Chân + mức kích: menuconfig "Node S3: relay (đèn, quạt)" (mặc định Relay_1 GPIO41 = Đèn, Relay_2 GPIO42 = Quạt,
 * mức CAO = đóng; jumper kích của module đặt High).
 *
 * Mọi kênh TẮT sau init; đóng/cắt nhanh hơn khoảng cách tối thiểu trong menuconfig bị từ chối.
 */
#pragma once

#include <stdbool.h>
#include <stdint.h>

#include "esp_err.h"

#ifdef __cplusplus
extern "C" {
#endif

typedef enum {
    BOARD_RELAY_LAMP = 0,   /* Relay_1 */
    BOARD_RELAY_FAN,        /* Relay_2 */
    BOARD_RELAY_COUNT,
} board_relay_t;

/** ESP_ERR_NOT_SUPPORTED nếu tắt trong menuconfig. Gọi lại khi đã chạy: ESP_OK. */
esp_err_t board_relays_init(void);

bool board_relays_ready(void);

/**
 * ESP_ERR_INVALID_STATE nếu relay vừa đổi chưa đủ khoảng cách tối thiểu (menuconfig) hoặc chưa init.
 * Đặt lại đúng trạng thái đang có: ESP_OK.
 */
esp_err_t board_relay_set(board_relay_t relay, bool on);

/** Trạng thái đang đặt; false nếu chưa init. */
bool board_relay_get(board_relay_t relay);

#ifdef __cplusplus
}
#endif
