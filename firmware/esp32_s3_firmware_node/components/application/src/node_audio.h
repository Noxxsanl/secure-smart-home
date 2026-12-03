/*
 * node_audio — loa MAX98357A (âm báo + âm khởi động, bật mặc định) + mic INMP441 (chưa gắn, tắt mặc định)
 * (riêng của application).
 *
 * Loa và mic cùng tắt trong menuconfig ("Node S3: âm thanh"): node_audio_start trả ESP_ERR_NOT_SUPPORTED và mọi hàm
 * khác không làm gì / trả ESP_ERR_INVALID_STATE — nơi gọi (node_switches, node_curtain, node_app) không cần kiểm.
 *
 * Có sẵn:
 *   - bíp xác nhận khi bật/tắt đèn, quạt, rèm và khi lỗi (NODE_AUDIO_BEEP_ON_ACTION) — phát trong task riêng, không
 *     chặn người gọi;
 *   - âm khởi động (NODE_AUDIO_BOOT_CHIME): node_audio_play_boot_chime;
 *   - node_audio_play_pcm / node_audio_read_mic cho tính năng mới (VD nhận lệnh giọng nói, đọc thông báo);
 *   - [thử mic] in mức âm dBFS ra log mỗi 5 giây (NODE_AUDIO_MIC_SELFTEST, chỉ khi bật mic).
 */
#pragma once

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#include "esp_err.h"

#ifdef __cplusplus
extern "C" {
#endif

typedef enum {
    NODE_AUDIO_BEEP_ON = 0,   /* bật / mở: 2 nốt đi lên (1047, 1568 Hz) */
    NODE_AUDIO_BEEP_OFF,      /* tắt / đóng: 2 nốt đi xuống (1568, 1047 Hz) */
    NODE_AUDIO_BEEP_ERROR,    /* lỗi: 2 tiếng trầm 660 Hz cách nhau 70 ms */
    NODE_AUDIO_BEEP_BOOT,     /* khởi động: 3 nốt đi lên (1047, 1319, 1568 Hz) */
} node_audio_beep_t;

/** ESP_ERR_NOT_SUPPORTED nếu tắt trong menuconfig. */
esp_err_t node_audio_start(void);

bool node_audio_ready(void);

/** Không chặn. Không làm gì nếu âm thanh tắt / chưa chạy / tắt bíp trong menuconfig (NODE_AUDIO_BEEP_ON_ACTION).
 *  Âm khởi động dùng node_audio_play_boot_chime. */
void node_audio_beep(node_audio_beep_t kind);

/** Âm khởi động (3 nốt đi lên). Không chặn; chỉ phát khi bật NODE_AUDIO_BOOT_CHIME và loa đã chạy. Gọi 1 lần ở cuối
 *  node_app_start. */
void node_audio_play_boot_chime(void);

/** Phát PCM 16 bit mono đúng node_audio_sample_rate(). Chặn tới khi đẩy hết vào DMA — gọi từ task của tính năng. */
esp_err_t node_audio_play_pcm(const int16_t *pcm, size_t samples, uint32_t timeout_ms);

/** Đọc PCM 16 bit mono từ mic. Không dùng cùng lúc với chế độ thử mic (NODE_AUDIO_MIC_SELFTEST). */
esp_err_t node_audio_read_mic(int16_t *pcm, size_t max_samples, size_t *got, uint32_t timeout_ms);

/** Hz; 0 nếu tắt. */
uint32_t node_audio_sample_rate(void);

#ifdef __cplusplus
}
#endif
