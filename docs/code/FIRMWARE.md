# Firmware (ESP-IDF 5.4) — giải thích code chi tiết

> 3 project ESP-IDF 5.4 (C, FreeRTOS, LVGL 8.4) + thư viện dùng chung `firmware/common`. README từng project có bảng
> chức năng, sơ đồ chân, cách build/nạp. Thiết kế mạng: [IOT_NODE_NETWORK](../firmware/IOT_NODE_NETWORK.md); build:
> [ESP_IDF_BUILD](../guides/ESP_IDF_BUILD.md); nạp + nối server: [NAP_CAMERA_GATEWAY](../guides/NAP_CAMERA_GATEWAY.md),
> [LEN_SERVER](../guides/LEN_SERVER.md); màn hình: [MAN_HINH_GATEWAY](../guides/MAN_HINH_GATEWAY.md),
> [MAN_HINH_NODE](../guides/MAN_HINH_NODE.md).
>
> **Trạng thái**: chữ ký v2 (2026-11-16) build đạt cho cả 3 board, **chưa nạp lại lên board**. Trước đó đã chạy trên board:
> Node → Gateway (số đo mỗi 10 s), IR điều hoà, Camera → Gateway (ảnh + xem trực tiếp trên LCD). Không đọc/in/commit
> `config_*.h`, `nvs_dev.csv` (bất biến 3).

Mục lục:
[1. Ba board](#1-ba-board-và-vai-trò) ·
[2. Kiến trúc tầng](#2-kiến-trúc-phân-tầng-chung) ·
[3. Thư viện chung](#3-thư-viện-dùng-chung-firmwarecommon) ·
[4. Node](#4-node-phòng-khách) ·
[5. Gateway](#5-gateway) ·
[6. Bộ đếm](#6-bộ-đếm-chống-phát-lại-sm_counter) ·
[7. Camera](#7-esp32-cam) ·
[8. Ba luồng đầu-cuối](#8-ba-luồng-đầu-cuối-trong-firmware) ·
[9. Bảo mật](#9-tổng-hợp-bảo-mật-từng-chặng) ·
[10. NVS, identity](#10-nvs-và-nạp-identity) ·
[11. Build](#11-build-nạp-log) ·
[12. Chưa làm](#12-chưa-làm) ·
[13. Hỏi–đáp](#13-câu-hỏi-dễ-gặp)

---

## 1. Ba board và vai trò

| Board | Thư mục | Phần cứng | Vai trò |
|---|---|---|---|
| **Gateway** | `firmware/ESP32-S3-Touch-LCD-4.3B-BOX-Demo/ESP-IDF/08_lvgl_Porting/` (tên giữ theo ví dụ Waveshare; `01_…07_` cạnh đó là ví dụ của hãng) | Waveshare ESP32-S3-Touch-LCD-4.3B-BOX: ESP32-S3 N16R8 (flash 16 MB, PSRAM 8 MB), LCD 800×480 RGB + cảm ứng GT911, RTC PCF85063 | Thiết bị **duy nhất ra Internet**: gom số đo, chuyển lệnh, nhận ảnh camera, hiển thị |
| **Node phòng khách** | `firmware/esp32_s3_firmware_node/` | ESP32-S3 + SHT31 (nhiệt/ẩm), TFT 3.5" ILI9488 + cảm ứng XPT2046, relay HF46F đèn/quạt, động cơ bước 28BYJ-48 + ULN2003 (rèm), LED IR 940 nm + mắt thu VS1838B (điều hoà), WS2812 (LED trạng thái), loa MAX98357A (âm báo, bật) + mic INMP441 (chưa gắn, tắt) | Đo, điều khiển tải; chỉ nói ESP-NOW với Gateway |
| **Camera cửa** | `firmware/esp32_cam/` | ESP32-CAM AI-Thinker (OV2640, PSRAM 4 MB) + cảm biến chuyển động PIR (GPIO13) + đèn flash GPIO4 | Phát hiện chuyển động, chụp ảnh, phát luồng MJPEG cho Gateway |

```
Node ──ESP-NOW (mã hoá LMK riêng)──► Gateway ──MQTT mTLS :8883──────────────► Server
                                       ▲    └──HTTPS :443 (ảnh, luồng WSS, dự phòng)─► Server
Camera ──ESP-NOW (sự kiện, lệnh, giờ)──┤
       ──Wi-Fi Local AP WPA2 của GW────┘   (POST ảnh, GET /stream MJPEG)
```

- **Node không có Wi-Fi của nhà, không biết MQTT hay địa chỉ server.** Bị trộm Node cũng không lấy được mật khẩu Wi-Fi.
- **Camera chỉ vào Local AP** do Gateway phát ra (chế độ AP+STA: STA nối router nhà, AP riêng cho camera). Camera không biết
  Wi-Fi thật, không ra Internet.
- **Vì sao ESP-NOW**: không cần router, độ trễ thấp, tiêu thụ ít, có mã hoá CCMP theo cặp thiết bị. Nhưng khung chỉ ≤ 250
  byte → ảnh camera phải đi Wi-Fi.

## 2. Kiến trúc phân tầng (chung)

```
main/ ──► application/ ──► services/ ──► common/security_manager, common/espnow_proto, esp-mqtt, esp_http_*
                  ├──────► ui/ ────────► drivers (chỉ phần khoá LVGL)
                  └──────► board/ (Node) hoặc drivers/ ──► ESP-IDF driver (i2c, spi, rmt, i2s, ledc, esp_lcd), LVGL
```

| Tầng | Chứa gì | Không được |
|---|---|---|
| `main/` | `app_main()` gọi `gw_app_start()` / `node_app_start()` / `cam_app_start()` | có logic |
| `application/` | Luồng nghiệp vụ: nhận sự kiện (callback), quyết định, gọi driver, đẩy dữ liệu lên UI | — |
| `services/` | Mạng, giao thức, NVS, đồng hồ, ký/kiểm | biết `drivers/` |
| `ui/` | Vẽ LVGL; dữ liệu do `application` đẩy vào qua `*_ui_set_*` (có mutex) | biết `services/` |
| `board/` (Node) | Chỗ **duy nhất** có số chân GPIO; gắn driver với PCB | — |
| `drivers/` | Driver theo **thiết bị** (SHT31, ILI9488, relay, stepper…), chân truyền qua `*_config_t` | biết tầng trên |

Ép bằng `REQUIRES`/`PRIV_REQUIRES` trong `CMakeLists.txt` của từng component: ESP-IDF chỉ thêm đường include của component
đã khai, include sai tầng là **lỗi biên dịch** `No such file` — luật kiến trúc được trình biên dịch cưỡng chế. Tầng dưới
báo lên bằng callback (VD `cam_pir_start(on_motion)`), không gọi ngược.

Secret chỉ nằm trong **một file** mỗi project: secret gateway trong `gw_config.c`, secret + LMK của node/camera trong
`gw_registry.c`. Tầng khác gọi `gw_config_sign()/verify()`, không đọc được giá trị (bất biến 1, 2). Không log secret, LMK,
mật khẩu Wi-Fi, chữ ký.

## 3. Thư viện dùng chung (`firmware/common`)

Mỗi project trỏ tới `../common` bằng `EXTRA_COMPONENT_DIRS` — không chép code ký vào từng project.

### 3.1 `security_manager`

| Hàm | Chuỗi ký (HMAC-SHA256, hex thường) | Ai dùng |
|---|---|---|
| `sm_sensor_sign_v2` | `v2\|sn\|<device_id>\|<ts>\|<ctr>\|<sha256_hex(data)>` | Node ký số đo |
| `sm_cam_upload_sign/verify` | `v2\|cam-up\|<cam_id>\|<ts>\|<ctr>\|<trigger>\|<command_id hoặc rỗng>` | Camera ký ảnh, Gateway kiểm |
| `sm_cam_stream_sign/verify` | `v2\|cam-stream\|<cam_id>\|<ts>\|<ctr>\|<fs>\|<q>` | Gateway ký yêu cầu luồng, Camera kiểm |
| `sm_hmac_sha256_hex` | chuỗi bất kỳ | Gateway dựng `v2\|gw`, `v2\|hb`, `v2\|ack`, `v2\|evt` |
| `sm_hmac_verify_hex` | — | So chữ ký **thời gian hằng** (VD lệnh từ server) |
| `sm_sha256_hex` | — | Băm nội dung |

Dùng mbedTLS có sẵn trong ESP-IDF. Key là **chuỗi secret nguyên văn** (UTF-8), không giải mã hex — phải khớp từng byte với
backend `signature-v2.ts` và `tests/security/lib_v2.sh` (bất biến 5). Hàm `verify` kiểm cửa sổ ±300 s **trước**, rồi mới so
chữ ký. Bộ đệm chữ ký được xoá bằng `mbedtls_platform_zeroize` sau khi dùng.

### 3.2 `espnow_proto` — khung ESP-NOW

```
┌─────┬──────┬─────────┬───────────────────────────┐
│ ver │ type │ seq(16) │ body JSON (≤ 246 byte)    │   tổng ≤ 250 byte
└─────┴──────┴─────────┴───────────────────────────┘
```

| `type` | Hướng | Body |
|---|---|---|
| `PING` 0x01 | Node → GW | `{}` — xin giờ khi chưa có |
| `TIME_SYNC` 0x02 | GW → Node | `{ts}` |
| `HEARTBEAT` 0x03 | Node → GW | `{uptime, rssi, fw_version}` |
| `TELEMETRY_V2` 0x12 | Node → GW | `{"sn_timestamp":T,"sn_ctr":C,"sn_hmac":"<64 hex>","data":{...}}` |
| `EVENT` 0x11 | Node/Camera → GW | `{event, ts}` (VD chuyển động) |
| `CMD` 0x20 | GW → Node/Camera | `{command_id, action, ts?, params?}` |
| `CMD_ACK` 0x21 | Node/Camera → GW | `{command_id, status, power?}` |
| `PAIR_*` 0x30–0x33 | — | ghép nối tự động (**chưa làm**) |

`TELEMETRY` 0x10 (chữ ký v1 cũ) bị Gateway bỏ. Trong `TELEMETRY_V2`, **`"data"` phải là khoá cuối, không khoảng trắng**:
Gateway cắt nguyên văn đoạn đó chuyển lên server, không parse rồi dựng lại (dựng lại có thể đổi byte → sai chữ ký Node).
Không có `sensor_id` trong khung: Gateway biết node qua MAC đã ghép.

## 4. Node phòng khách

### 4.1 Khởi động (`application/src/node_app.c`)

Thứ tự: LED trạng thái → NVS (identity, ghép nối, mã IR, trạng thái tải) → màn hình + cảm ứng → ESP-NOW → tải (relay, rèm,
IR) → hai task:

- `climate` — đọc SHT31 (I2C, tự tìm địa chỉ 0x44/0x45, kiểm CRC), cập nhật ô nhiệt độ/độ ẩm trên màn hình;
- `report` — mỗi `CONFIG_NODE_APP_TELEMETRY_INTERVAL_S` (10 s) gửi `TELEMETRY_V2` (số đo + trạng thái tải) và cập nhật LED.

Đèn/quạt **khôi phục trạng thái** sau mất điện (`CONFIG_NODE_APP_RESTORE_SWITCHES`, lưu NVS).

### 4.2 Dựng và ký số đo (`services/src/node_telemetry.c`)

```c
/* Object số đo {"temperature":28.4,...} không khoảng trắng — đúng các byte được băm và ký. */
err = build_data(metrics, count, data, sizeof(data), &data_len);      // bỏ trường có tên lạ hoặc giá trị NaN
ESP_RETURN_ON_ERROR(sm_counter_next(ts, &ctr), TAG, "counter");      // bộ đếm tăng ngặt (mục 6)
ESP_RETURN_ON_ERROR(sm_sensor_sign_v2(cfg->device_secret, cfg->device_id, ts, ctr, data, data_len, sig), ...);
/* "data" là khoá CUỐI */
append(out, cap, &used, "{\"sn_timestamp\":%" PRId64 ",\"sn_ctr\":%" PRId64 ",\"sn_hmac\":\"%s\",\"data\":", ts, ctr, sig);
mbedtls_platform_zeroize(sig, sizeof(sig));
```

- `device_id` từ NVS bị kiểm chỉ chứa ký tự an toàn (không `|` của chuỗi ký, không chèn được JSON).
- Chưa có giờ (chưa nhận `TIME_SYNC`) → không gửi (không ký được `ts` đúng).
- Kiểm tràn bộ đệm ở mọi lần nối chuỗi; payload vượt 250 byte → báo lỗi, không cắt bừa.

### 4.3 Liên kết ESP-NOW (`services/src/node_link.c`)

- Chưa có giờ → gửi `PING` mỗi 5 s; nhận `TIME_SYNC` → đặt giờ (Node không có NTP vì không có Internet).
- Nhận `CMD`: nếu có `ts` thì kiểm ±30 s (`CONFIG_NODE_CMD_TS_WINDOW_S`; tuỳ chọn bắt buộc có `ts` mặc định tắt); bỏ
  `command_id` trùng.
- **Ack có bộ nhớ đệm**: 8 lệnh gần nhất lưu kết quả; Gateway gửi lại cùng `command_id` (vì ack trước bị mất) thì Node
  trả lại **đúng ack cũ**, không thực hiện lại — lệnh **idempotent** (bật đèn hai lần không đảo trạng thái).

### 4.4 Thực hiện lệnh

`node_app.c` — `on_cmd` chuyển lệnh theo đích:

| Thiết bị con (UID trên server) | Module | Lệnh |
|---|---|---|
| `<node_id>-lamp`, `<node_id>-fan` | `node_switches.c` | `turn_on`, `turn_off` (relay, chặn đổi nhanh hơn 500 ms) |
| `<node_id>-curtain` | `node_curtain.c` | `turn_on/off`, `set_pos_<0..100>` (động cơ bước, vị trí + hiệu chuẩn lưu NVS) |
| `<node_id>-ac` | `node_ac.c` | `turn_on/off`, `set_temp_<16..30>`, `learn_off`, `learn_t<NN>` (học mã từ remote trong 10 s rồi lưu NVS) |

Mỗi lệnh từ xa hiện dòng "Lệnh từ xa: …" trên màn hình Node. Bấm **tại chỗ** trên màn hình Node cũng đổi trạng thái tải → số
đo kế tiếp mang trạng thái mới → backend thấy thay đổi và ghi `user_behavior_logs` (dữ liệu học thói quen tính cả thao tác
tại chỗ).

**Điều hoà qua IR**: điều khiển một chiều — Node phát lại mã đã học, không đọc được trạng thái máy lạnh, nên "trạng thái"
là "lệnh Node đã phát". Học mã: `drv_ir_rx` (RMT + DMA) ghi chuỗi mark/space µs từ remote, `drv_ir_tx` phát lại với sóng
mang 38 kHz.

**Rèm**: `drv_stepper` nửa bước (4096 bước/vòng), chạy bằng `esp_timer` không chặn task gọi, 32 bước đầu chạy chậm để
không trượt, đổi đích khi đang chạy được, dừng thì **ngắt dòng cuộn dây** (không nóng motor).

## 5. Gateway

### 5.1 Các file chính (`08_lvgl_Porting/components/`)

| Thư mục / file | Việc |
|---|---|
| `drivers/src/lcd/*` | LCD RGB + LVGL port + cảm ứng GT911 — **giữ nguyên code Waveshare** |
| `drivers/src/gw_i2c.c`, `gw_rtc.c` | Bus I2C (driver cũ `driver/i2c.h` vì code Waveshare dùng nó), RTC |
| `services/src/gw_config.c` | Đọc NVS: `identity`, `wifi`, `local_ap`, `cloud/{mqtt_uri, api_url, home_id, mqtt_cert, mqtt_key}`; giữ secret gateway, cung cấp `gw_config_sign/verify` |
| `services/src/gw_registry.c` | Danh sách node/camera đã ghép (id, kind, MAC, LMK, secret camera) + "lần cuối thấy" (NVS `seen`) |
| `services/src/gw_wifi.c` | AP+STA: STA nối router, AP WPA2 cho camera (mật khẩu tự sinh nếu chưa có) |
| `services/src/gw_time.c` | Giờ: đọc RTC lúc khởi động → SNTP → ghi lại RTC (có giờ trước cả khi có mạng) |
| `services/src/gw_espnow.c` | ESP-NOW: lọc MAC, peer mã hoá LMK, chống trùng `seq`, kiểm `TELEMETRY_V2`, gửi `TIME_SYNC`/`CMD` |
| `services/src/gw_envelope.c` | Dựng JSON lên server + ký `v2\|gw`, `v2\|hb`, `v2\|ack`, `v2\|evt` |
| `services/src/gw_tls.c` | CA nhúng (`certs/mqtt_ca.crt` qua `EMBED_TXTFILES`), chặn `mqtt://`/`http://` trừ chế độ DEV |
| `services/src/gw_mqtt.c` | Client MQTT mTLS; nhận lệnh, kiểm HMAC + ts + `command_id` |
| `services/src/gw_api.c` | HTTPS lên server: ảnh camera, dự phòng số đo khi MQTT rớt |
| `services/src/gw_local_http.c` | HTTP server **chỉ trên Local AP**: nhận ảnh từ camera |
| `services/src/gw_camera_live.c` | Kéo luồng MJPEG `GET /stream` từ camera |
| `services/src/gw_camera_relay.c` | Đẩy khung lên server qua WebSocket TLS khi có người xem từ xa |
| `ui/src/gw_ui.c` + `gw_live_view.c` + `gw_jpeg_esp.c` | Giao diện 3 trang (Camera / Phòng khách / Thiết bị), giải nén JPEG, font tiếng Việt |
| `application/src/gw_app.c` | Bộ não: hàng đợi sự kiện, nối mọi thứ |

### 5.2 Kiểm số đo từ Node (`gw_espnow.c` — `handle_telemetry_v2`)

```c
if (dev->kind != GW_DEV_NODE) { drop("not a node"); }
/* sn_timestamp, sn_ctr là số nguyên hợp lệ, sn_hmac là 64 hex */
if (!locate_data(f->body, f->body_len, &meta.data_off, &meta.data_len)) { drop("\"data\" must be the last key"); }
if (!gw_time_now(&now)) { drop("gateway clock not synced"); }
if (llabs(now - meta.ts) > SM_TIMESTAMP_WINDOW_S) { drop("timestamp outside ±300 s"); }
if (meta.ctr <= s_peers[idx].last_ctr) { drop("sn_ctr not increasing (replay?)"); }
s_peers[idx].last_ctr = meta.ctr;
s_cbs.on_telemetry(idx, f->body, f->body_len, &meta, s_cbs.ctx);    // → gw_app
```

- Khung đến từ MAC đã ghép (peer lạ không giải mã được vì không có LMK), `seq` không trùng 8 gói gần nhất.
- `locate_data` tìm `"data":`, parse thử bằng cJSON và kiểm object **dùng hết đoạn tới `}` cuối** — chặn kiểu
  `{...},"x":{...}` lọt lên server.
- Gateway **không kiểm chữ ký Node** (không có secret Node); chỉ kiểm thứ nó kiểm được (MAC, giờ, bộ đếm). Chữ ký Node đi
  nguyên lên server.
- `last_ctr` của Gateway chỉ ở RAM — lớp lọc sớm; nơi chặn phát lại chính là backend.

Peer ESP-NOW thêm với `peer.encrypt = true` + LMK của từng node; thiếu LMK thì **từ chối** thêm peer (chỉ cho phép không mã
hoá ở chế độ DEV, có cảnh báo). `seq` gửi đi bắt đầu từ số ngẫu nhiên sau mỗi lần khởi động để node không bỏ nhầm.

### 5.3 Ký và gửi lên server (`gw_envelope.c`)

```c
snprintf(msg, sizeof(msg), "v2|gw|%s|%" PRId64 "|%s|%s|%" PRId64 "|%s",
         gw_config_gateway_id(), ts, ip, sensor_id, sn_ctr, sn_hmac);          // telemetry: phủ chữ ký Node
snprintf(msg, sizeof(msg), "v2|hb|%s|%" PRId64 "|%" PRId64 "|%s", gw_id, ts, ctr, sha256(body_raw));   // heartbeat 30 s
snprintf(msg, sizeof(msg), "v2|ack|%s|%s|%s|%s|%s|%" PRId64, gw_id, device_uid, command_id, status, power, ts);
snprintf(msg, sizeof(msg), "v2|evt|%s|%s|%s|%" PRId64 "|%s", gw_id, cam_id, type, ts, snapshot_id);
```

Gói số đo publish `gateway/<gw>/data` QoS 1; MQTT rớt thì `POST /api/device/data` (cùng envelope). Heartbeat
`{"v":2, ts, ctr, hmac, body_raw}` với `body_raw` = `{uptime, rssi, ip, fw_version, nodes[]}` — chuỗi JSON nguyên văn đã
băm, server chỉ parse sau khi chữ ký đúng.

### 5.4 Nhận lệnh (`gw_mqtt.c`)

Gateway subscribe `home/+/gateway/<gw>/device/+/command`, `home/+/gateway/<gw>/command`, `…/ota/command` (wildcard
`home_id` nên không cần biết trước; `home_id` dùng cho heartbeat lấy từ NVS `cloud/home_id` hoặc học từ lệnh hợp lệ đầu tiên).
Mỗi lệnh `{command_id, action, ts, hmac}`:

1. `command_id`, `action` là token hợp lệ, `hmac` là chuỗi.
2. `ts` là số nguyên trong **±300 s** so với giờ Gateway.
3. `HMAC(secret gw, "<command_id>:<device_id>:<action>:<ts>")` khớp (thời gian hằng).
4. `command_id` chưa có trong **16 lệnh gần nhất** (chống phát lại trong cửa sổ).

Qua đủ → `gw_app` tìm đích (`find_cmd_target`: UID node/camera đã ghép, hoặc thiết bị con `<node_id>-lamp|fan|curtain|ac`) →
gửi ESP-NOW `CMD` → chờ `CMD_ACK` (3 s; lệnh học IR 14 s) → publish ack đã ký. Lệnh gateway: `restart` (làm),
`factory_reset` (chưa). `live_start`/`live_stop` (camera) không ack.

Gateway cũng điều khiển được Node **từ màn hình cảm ứng của chính nó** (`on_ui_control` → `handle_local_cmd`, `command_id`
tiền tố `gw-`).

### 5.5 Đường ống camera trên Gateway

```
camera ─HTTP MJPEG→ gw_live (nhân 0) ─ ghi vào 1 trong 4 bộ đệm JPEG PSRAM (4 × 200 KB), trao CON TRỎ có đếm tham chiếu
                       ├─ LCD đang ở trang Camera ─→ gw_decode (nhân 1): khung mới nhất → esp_new_jpeg → RGB565 448×336 → LVGL
                       └─ có người xem từ xa ─────→ gw_relay (nhân 0): ≤ 15 khung/s → WebSocket TLS /api/device/camera/live
```

- Mỗi nơi tiêu thụ chỉ giữ **khung mới nhất**; khung cũ chưa kịp xử lý bị thay (đếm "dropped") → không bao giờ trễ dần.
- Đọc mạng không bao giờ chờ giải nén hay gửi: thông lượng = max(nhận, giải nén) thay vì tổng.
- ESP32-S3 không có bộ giải mã JPEG phần cứng → dùng `espressif/esp_new_jpeg` (tối ưu cho S3), giải nén **và** thu nhỏ
  640×480 → 448×336 (tỉ lệ 0,7, bội của 8) trong một lần. `TJpgDec` trong ROM giữ làm dự phòng (menuconfig).
- Relay phải chép khung sang bộ đệm riêng vì WebSocket của ESP-IDF "che" (mask) dữ liệu **tại chỗ** khi gửi.
- Có chuyển động → tự chuyển LCD sang trang Camera.

### 5.6 Task và nhân CPU

| Task | Nhân | Ưu tiên | Việc |
|---|---|---|---|
| `lvgl` | 1 | 2 | Vẽ giao diện (ví dụ Waveshare) |
| `gw_espnow` | 0 | — | Nhận/gửi ESP-NOW |
| `gw_app` | 0 | 4 | Xử lý sự kiện, không được chặn lâu |
| `gw_uplink` | 1 | — | HTTPS lên server (bắt tay TLS chặn vài giây, stack 8 KB) |
| `gw_live` | 0 | 3 | Chỉ đọc luồng MJPEG |
| `gw_decode` | 1 | 1 | Giải nén JPEG cho LCD, nhường LVGL |
| `gw_relay` | 0 | 2 | WebSocket TLS lên server khi có người xem |

Callback từ services (`on_telemetry`, `on_cmd_ack`, `on_device_cmd`…) chỉ **đẩy sự kiện vào hàng đợi** (`post()`), task
`gw_app` xử lý tuần tự — tránh tranh chấp dữ liệu giữa các task. Việc chậm (HTTPS) đẩy sang hàng đợi `gw_uplink`.

## 6. Bộ đếm chống phát lại (`sm_counter`)

`common/security_manager/sm_counter.c`:

```
ctr = max(ctr trước + 1, giờ unix × 1000)
```

- **Tăng ngặt** qua mọi lần gọi, kể cả qua khởi động lại / mất điện.
- **Bám theo giờ (ms)** → sau khi nạp lại NVS hay đăng ký lại, giá trị vẫn lớn hơn mọi giá trị cũ → backend nhận ngay.
- **Sàn lưu NVS** (`sec/ctr_floor`) được đặt **trước 10 phút**: chỉ ghi flash ~6 lần/giờ (bảo vệ tuổi thọ flash) mà đồng hồ
  có lùi cũng không làm `ctr` lùi. Sau khởi động lại, mọi `ctr` cũ đều < sàn.
- Sàn vượt giờ + 25 h (do giờ từng bị sai) → coi là hỏng, bỏ (backend cũng chỉ nhận `ctr` ≤ giờ + 24 h).
- Giới hạn 2^53 − 1 để backend (JavaScript) và cJSON (double) biểu diễn chính xác.
- An toàn đa task (mutex). Mỗi thiết bị **một** bộ đếm dùng cho mọi chuỗi ký của nó.

## 7. ESP32-CAM

| File | Việc |
|---|---|
| `drivers/src/cam_camera.c` | OV2640, SVGA, JPEG q=12, 3 bộ đệm PSRAM, `GRAB_LATEST` (luôn lấy khung mới nhất) |
| `drivers/src/cam_pir.c` | PIR GPIO13: bỏ 30 s đầu (cảm biến ổn định), nghỉ 10 s giữa 2 sự kiện |
| `drivers/src/cam_led.c` | Đèn flash nháy báo đang chạy (PWM 20 %), tự tạm dừng khi phát luồng |
| `services/src/cam_wifi.c` | STA vào Local AP, WPA2 trở lên, tự nối lại 1 → 30 s |
| `services/src/cam_espnow.c` | PING, HEARTBEAT 30 s, EVENT motion, nhận CMD `snapshot`, CMD_ACK, TIME_SYNC |
| `services/src/cam_snapshot.c` | `POST /local/camera/snapshot` tới Gateway, ký `v2\|cam-up`, header `X-Counter`, ≤ 200 KB |
| `services/src/cam_stream.c` | `GET /stream` MJPEG: kiểm chữ ký `v2\|cam-stream` + `ctr` tăng ngặt, 1 luồng (luồng thứ 2 → 409), ≤ 20 khung/s |
| `application/src/cam_app.c` | Chuyển động → EVENT + chụp; lệnh `snapshot` → chụp → CMD_ACK sau khi ảnh tới Gateway |

Phía Gateway (`gw_local_http.c`) kiểm ảnh: kết nối tới **IP Local AP** (không nhận từ mạng router) · camera đã ghép · đồng hồ
đã đồng bộ · chữ ký `v2|cam-up` ±300 s · `ctr` > `ctr` lớn nhất đã nhận (chỉ cập nhật sau khi nhận đủ thân hợp lệ) · ≤ 200 KB
· bắt đầu bằng `FF D8` (JPEG) · **kiểm xong header mới đọc thân**. Mọi lỗi xác thực trả cùng `401 AUTH_FAIL` (không tiết lộ
sai ở đâu). Nội dung ảnh trong Local AP không ký — dựa vào WPA2 của Local AP.

## 8. Ba luồng đầu-cuối trong firmware

**Số đo (mỗi 10 s)**

```
Node: SHT31 → build_data {"temperature":28.4,"humidity":61.0} → ctr = sm_counter_next → ký v2|sn → ESP-NOW TELEMETRY_V2 (mã hoá LMK)
GW:   MAC đã ghép, seq mới → "data" là khoá cuối → ts ±300 s → ctr tăng → gw_app → ký v2|gw (phủ sn_hmac) → MQTT gateway/<gw>/data
      MQTT rớt → hàng đợi uplink → POST /api/device/data
```

**Lệnh bật đèn**

```
GW:   MQTT …/device/node-living-01-lamp/command → ts ±300 s, HMAC, command_id mới → find_cmd_target → ESP-NOW CMD → chờ ack 3 s
Node: ts ±30 s, command_id mới → node_switches: relay GPIO41 → CMD_ACK {status:"ok", power:true} (lưu đệm ack)
GW:   ký v2|ack → MQTT …/command/ack → cập nhật trang Phòng khách trên LCD
```

**Chuyển động ở cửa**

```
Camera: PIR → ESP-NOW EVENT motion → chụp → POST /local/camera/snapshot (ký v2|cam-up) → CMD_ACK nếu là lệnh
GW:     ghép ảnh với EVENT (chờ ≤ 5 s) → hàng đợi gw_uplink → POST /api/device/camera/snapshot (chữ ký phủ sha256 ảnh)
        → nhận snapshot_id → MQTT …/camera/event {type:"motion", snapshot_id} (ký v2|evt) → LCD chuyển trang Camera
Server: lưu ảnh, thông báo "Phát hiện chuyển động" cho thành viên nhà
```

## 9. Tổng hợp bảo mật từng chặng

| Chặng | Bảo mật | File |
|---|---|---|
| Node ↔ Gateway | ESP-NOW CCMP, LMK riêng mỗi node; lọc MAC; chống trùng `seq` | `gw_espnow.c`, `node_link.c` |
| Số đo Node | HMAC phủ nội dung + `ctr`; Gateway không có secret Node | `node_telemetry.c`, `security_manager.c` |
| Lệnh GW → Node | `ts` ±30 s, `command_id` một lần, ack đệm idempotent, ack phải đến từ đúng thiết bị đang chờ | `node_link.c`, `gw_app.c` |
| Camera ↔ Gateway | Local AP WPA2; `v2\|cam-up` / `v2\|cam-stream` + `ctr`; chỉ nhận trên interface AP; giới hạn kích thước | `gw_local_http.c`, `gw_camera_live.c`, `cam_*.c` |
| Gateway ↔ Server (MQTT) | mTLS: kiểm CA nhúng + tên host broker; cert client CN = `gateway_id` (broker ACL theo CN); mọi gói ký HMAC | `gw_tls.c`, `gw_mqtt.c`, `gw_envelope.c` |
| Gateway ↔ Server (HTTPS/WSS) | Kiểm CA + tên host; chữ ký trong header; ảnh có sha256 trong chữ ký | `gw_api.c`, `gw_camera_relay.c` |
| Lệnh Server → Gateway | HMAC + ts ±300 s + 16 `command_id` gần nhất | `gw_mqtt.c` |
| Cấu hình | `mqtt://`, `http://` bị từ chối (trừ `[DEV] CONFIG_GW_DEV_ALLOW_PLAINTEXT`); **không có tuỳ chọn bỏ kiểm chứng chứng chỉ** | `gw_tls.c` |
| Giờ | Không có giờ → không nhận số đo, không kiểm được ts → từ chối | `gw_time.c` |

## 10. NVS và nạp identity

Chưa có ghép nối tự động (ECDH `PAIR_*`, BLE/SoftAP provisioning), nên identity nạp tay qua phân vùng NVS từ file CSV
(`nvs_dev.csv`, gitignored; mẫu `nvs_dev.csv.example`):

| Board | Namespace NVS |
|---|---|
| Node | `identity/{device_uuid, device_secret}`, `pairing/{gateway_mac, session_key}` (LMK 32 hex) |
| Camera | `identity`, Local AP `ssid/password`, `gateway_mac`, `session_key` |
| Gateway | `identity`, `wifi/{ssid,password}`, `local_ap/{ssid,password}`, `cloud/{mqtt_uri, api_url, home_id, mqtt_cert, mqtt_key}`, `nodes/{count, <i>_kind, <i>_id, <i>_mac, <i>_lmk, <i>_secret}` |

Quy trình:

1. Tạo thiết bị trên server (trang **Đăng ký Gateway** hoặc `npm run hw:register`) → nhận `device_id` + secret (**chỉ hiện 1 lần**).
2. Điền CSV. LMK của một node phải giống nhau ở Gateway (`nodes/<i>_lmk`) và Node (`pairing/session_key`).
3. Gateway cần thêm: `certs/mqtt_ca.crt` (chép `infra/mosquitto/certs/ca.crt`, nhúng lúc build) và chứng chỉ client
   (`bash infra/pki/gen_mqtt_client.sh <gateway_id>`) nạp vào `cloud/mqtt_cert`, `cloud/mqtt_key`.
4. `nvs_partition_gen.py generate nvs_dev.csv nvs_dev.bin <cỡ phân vùng>` → `parttool.py write_partition` (lệnh cụ thể:
   [LEN_SERVER §5](../guides/LEN_SERVER.md#5-cấu-hình-lại-gateway-và-nạp-lại-node)).
5. Nạp lại NVS thì chạy lại đăng ký trên server để đặt lại `last_ctr`.

**Chuyển server lên VPS** chỉ cần sửa `cloud/mqtt_uri`, `cloud/api_url` rồi nạp lại NVS — không build lại firmware, **miễn là
giữ nguyên CA** ([DEPLOY_VPS §6](../guides/DEPLOY_VPS.md#6-chuyển-gateway-sang-vps)).

Bảng phân vùng: Gateway 16 MB (`nvs` 24K, `otadata`, 2 slot OTA 6 MB có rollback, `storage`, `log`); Node `nvs` 64K + 2 slot
OTA 3 MB; Camera `nvs` 16K + 2 slot OTA 1920K. Hai slot OTA đã sẵn cho cập nhật từ xa sau này.

## 11. Build, nạp, log

```powershell
# Mở "ESP-IDF 5.4 PowerShell"
cd firmware\esp32_s3_firmware_node        # hoặc firmware\esp32_cam, hoặc ...\08_lvgl_Porting
idf.py set-target esp32s3                  # esp32_cam: esp32
idf.py build                               # lần đầu tải LVGL, esp_new_jpeg, esp32-camera theo idf_component.yml
idf.py -p COM8 flash monitor
idf.py menuconfig                          # menu "Node S3: …", "Gateway S3: …", "ESP32-CAM: …"
```

- `sdkconfig.defaults` được commit (không chứa secret); `sdkconfig`, `build/`, `managed_components/`, `lvgl__lvgl/` gitignored.
- Log đáng xem: Gateway `TELEMETRY node-living-01 accepted (ts …, ctr …)`, `gw_camera_live: rx … fps`,
  `gw_live_view: shown … fps, decode avg … ms`; Node `[1] recv … [3] ack OK … ms after receive`.
- Chưa có job CI cho firmware.

## 12. Chưa làm

Ghép nối tự động + provisioning Wi-Fi; OTA thật (khung lệnh đã kiểm HMAC, chỉ log); `factory_reset`; đệm dữ liệu vào thẻ nhớ
khi mất mạng (đang bỏ gói, có log); Flash Encryption, Secure Boot v2, mã hoá NVS, lưu khoá trong Digital Signature peripheral
([PRODUCTION_HARDENING](../firmware/PRODUCTION_HARDENING.md)) — hiện secret nằm dạng rõ trong NVS, đọc được nếu có board và
cổng nạp.

## 13. Câu hỏi dễ gặp

| Câu hỏi | Trả lời |
|---|---|
| Bắt được khung ESP-NOW thì đọc được không? | Không, mã hoá CCMP bằng LMK riêng mỗi node |
| Phát lại khung số đo cũ? | Gateway bỏ vì `ctr` không tăng; backend chặn bằng `last_ctr` |
| Gateway bị chiếm thì sao? | Giả được lệnh tới node của nó, nhưng không giả được số đo (không có secret Node); bị thu hồi cert (CRL) thì không nối broker được nữa |
| Mất Internet thì Node còn chạy không? | Có: Node điều khiển tại chỗ, Gateway điều khiển từ màn hình; chỉ mất đồng bộ lên server |
| Vì sao ảnh không đi ESP-NOW? | Khung ≤ 250 byte; ảnh 20–200 KB đi Wi-Fi Local AP |
| Rút điện giữa chừng bộ đếm có lùi không? | Không, sàn NVS đặt trước 10 phút + bám giờ thực |
| Trộm board đọc được secret không? | Hiện có (NVS chưa mã hoá) — hướng khắc phục ở PRODUCTION_HARDENING |
