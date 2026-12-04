#include "board_loads.h"

#include "drv_relay.h"
#include "esp_check.h"
#include "esp_log.h"
#include "sdkconfig.h"

static const char *TAG = "board_loads";

static drv_relay_handle_t s_relay;

/* ---- relay đèn, quạt ---------------------------------------------------------------------------------- */

esp_err_t board_relays_init(void)
{
#if CONFIG_NODE_RELAY_ENABLE
    if (s_relay != NULL) {
        return ESP_OK;
    }
#if CONFIG_NODE_RELAY_ACTIVE_HIGH
    const bool active_high = true;
#else
    const bool active_high = false;
#endif
    const drv_relay_channel_t ch[BOARD_RELAY_COUNT] = {
        [BOARD_RELAY_LAMP] = {.gpio = CONFIG_NODE_RELAY_LAMP_GPIO, .active_high = active_high},
        [BOARD_RELAY_FAN] = {.gpio = CONFIG_NODE_RELAY_FAN_GPIO, .active_high = active_high},
    };
    ESP_RETURN_ON_FALSE(ch[BOARD_RELAY_LAMP].gpio != ch[BOARD_RELAY_FAN].gpio, ESP_ERR_INVALID_ARG, TAG,
                        "lamp and fan relays on the same GPIO %d", ch[BOARD_RELAY_LAMP].gpio);
    const drv_relay_config_t cfg = {
        .channels = ch,
        .count = BOARD_RELAY_COUNT,
        .min_switch_interval_ms = CONFIG_NODE_RELAY_MIN_SWITCH_MS,
    };
    ESP_RETURN_ON_ERROR(drv_relay_init(&cfg, &s_relay), TAG, "relays on GPIO %d/%d", ch[BOARD_RELAY_LAMP].gpio,
                        ch[BOARD_RELAY_FAN].gpio);
    ESP_LOGI(TAG, "relays: lamp GPIO %d, fan GPIO %d (active %s)", ch[BOARD_RELAY_LAMP].gpio, ch[BOARD_RELAY_FAN].gpio,
             active_high ? "high" : "low");
    return ESP_OK;
#else
    return ESP_ERR_NOT_SUPPORTED;
#endif
}

bool board_relays_ready(void)
{
    return s_relay != NULL;
}

esp_err_t board_relay_set(board_relay_t relay, bool on)
{
    ESP_RETURN_ON_FALSE(s_relay != NULL, ESP_ERR_INVALID_STATE, TAG, "relays not initialised");
    ESP_RETURN_ON_FALSE((unsigned)relay < BOARD_RELAY_COUNT, ESP_ERR_INVALID_ARG, TAG, "bad relay");
    return drv_relay_set(s_relay, (size_t)relay, on);
}

bool board_relay_get(board_relay_t relay)
{
    bool on = false;
    if (s_relay != NULL && (unsigned)relay < BOARD_RELAY_COUNT) {
        drv_relay_get(s_relay, (size_t)relay, &on);
    }
    return on;
}
