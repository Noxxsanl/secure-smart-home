/*
 * Loa qua ampli I2S chuẩn Philips (Node dùng MAX98357A; NS4168 và ampli I2S tương tự cũng chạy).
 *
 * PCM 16 bit mono gửi lên cả 2 khe (ESP32-S3 nhân đôi mẫu khi mono + I2S_STD_SLOT_BOTH) → ampli đặt kênh trái, phải
 * hay (L+R)/2 đều đủ to. BCLK = 32 × fs, không cần MCLK.
 *
 * Nối: BCLK → bclk, LRC → ws, DIN → dout. Chân SD/SD_MODE của ampli (nếu nối) → sd_gpio: mức thấp (< 0,16 V) = tắt,
 * mức cao GPIO 3,3 V = bật (kênh trái). Không nối thì ampli luôn bật, lúc im lặng driver gửi mẫu 0. Âm lượng chỉnh
 * bằng phần mềm; mức khuếch đại phần cứng do chân GAIN trên mạch.
 */
#pragma once

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#include "driver/i2s_std.h"
#include "esp_err.h"

#ifdef __cplusplus
extern "C" {
#endif

typedef struct {
    i2s_port_t port;          /* khuyên I2S_NUM_0 */
    int bclk_gpio;
    int ws_gpio;              /* LRC */
    int dout_gpio;            /* DIN của ampli */
    int sd_gpio;              /* SD của MAX98357A (SD/EN của ampli khác), mức cao = bật; -1 nếu không nối */
    uint32_t sample_rate_hz;  /* 0 = 16000 */
    uint8_t volume_pct;       /* 0..100 lúc khởi tạo */
} drv_speaker_config_t;

typedef struct drv_speaker *drv_speaker_handle_t;

/** Khởi tạo; ampli để TẮT cho tới khi gọi drv_speaker_enable(true) (hoặc drv_speaker_tone tự bật). */
esp_err_t drv_speaker_init(const drv_speaker_config_t *cfg, drv_speaker_handle_t *out);

esp_err_t drv_speaker_enable(drv_speaker_handle_t h, bool on);

esp_err_t drv_speaker_set_volume(drv_speaker_handle_t h, uint8_t volume_pct);

/** Phát PCM 16 bit mono đúng sample_rate đã cấu hình. Chặn tới khi đã đẩy hết vào DMA. */
esp_err_t drv_speaker_write(drv_speaker_handle_t h, const int16_t *pcm, size_t samples, uint32_t timeout_ms);

/** Âm báo hình sin có vào/ra mềm 5 ms (không kêu "bụp"). Dùng cho phản hồi nút bấm, xác nhận lệnh. */
esp_err_t drv_speaker_tone(drv_speaker_handle_t h, uint32_t freq_hz, uint32_t duration_ms);

/** Phát khoảng lặng (mẫu 0) dài duration_ms — khoảng nghỉ chính xác giữa các nốt: cho task ngủ không tạo được khoảng
 *  lặng vì DMA còn đang phát dữ liệu trước (~90 ms). Chặn tới khi đã đẩy hết vào DMA. duration_ms = 0 → ESP_OK. */
esp_err_t drv_speaker_silence(drv_speaker_handle_t h, uint32_t duration_ms);

esp_err_t drv_speaker_del(drv_speaker_handle_t h);

#ifdef __cplusplus
}
#endif
