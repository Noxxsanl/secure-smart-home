#!/usr/bin/env bash
# =============================================================================
#  IoT Security – Core Attack Demo: telemetry chữ ký v2 + đường ảnh camera (API_DESIGN §3, §9)
#
#  S0 gói hợp lệ (đối chứng) · S1 giả chữ ký gateway · S2 sửa số đo, giữ nguyên chữ ký · S3 phát lại trong cửa sổ ±300 s
#  · S4 phát lại quá hạn · S5 Node đóng vai Gateway · S6 hạ cấp về chữ ký v1 · S7 brute force qua HTTP (thiết bị KHÔNG bị
#  khoá) · S8 khoá-DoS đường ảnh camera. Mỗi bước so mã HTTP + mã lỗi THỰC TẾ với kỳ vọng → [PASS]/[FAIL]; mã thoát
#  0 = mọi bước đạt, 1 = có bước không đạt, 2 = không chạy được (backend không tới được, gói đối chứng bị từ chối…).
#
#  Cách dùng:
#    bash tests/security/attack_demo.sh <BACKEND_URL> <GW_ID> <GW_SECRET> <SN_ID> <SN_SECRET> [CAM_ID]
#    # hoặc qua biến môi trường (secret không vào lịch sử shell / danh sách tiến trình):
#    GW_ID=… GW_SECRET=… SN_ID=… SN_SECRET=… [CAM_ID=…] bash tests/security/attack_demo.sh http://localhost:5000
#    # lưu bằng chứng (tự tắt màu khi không phải terminal):
#    … 2>&1 | tee tests/security/results/attack_demo_$(date +%F_%H%M).txt
#
#  - BACKEND_URL: dev gọi thẳng http://localhost:5000 (nên dùng, xem lưu ý S7/S8); qua nginx https://localhost hoặc
#    https://<IP LAN> — script tự dùng --cacert infra/mosquitto/certs/ca.crt (đổi bằng CURL_CA_FILE).
#    Qua nginx, host khách không phục vụ /api/dashboard (404): đặt DASH_URL=https://admin.localhost cho bước đăng nhập
#    Dashboard (ADMIN_USER/ADMIN_PASS); không đặt thì bước kiểm đó SKIP.
#  - GW_ID/SN_ID: UID gateway và node đã đăng ký, node gán vào gateway (`npm run hw:register` in ra UID); secret là giá
#    trị đã nạp trong nvs_dev.csv của từng thiết bị (Dashboard không bao giờ hiển thị secret — bất biến 1).
#  - CAM_ID (tuỳ chọn): camera thuộc GW_ID → S8 gửi thêm 1 ảnh hợp lệ sau chuỗi rác (ảnh giả 8 byte, trigger motion —
#    LƯU THÀNH 1 ảnh trong nhà) để chứng minh gateway không bị khoá.
#  - ADMIN_USER/ADMIN_PASS (tuỳ chọn, biến môi trường): đăng nhập Dashboard để tự kiểm gateway vẫn 'active' và
#    fail_count không tăng sau S7/S8; không có thì bước kiểm đó SKIP (xem tay ở Admin → Gateways).
#
#  Tác dụng phụ khi chạy với secret thật (chỉ chạy trên hệ thống của bạn):
#  - S0 ghi 1 số đo giả (28.5 °C / 65 %) vào lịch sử node — luật tự động hoá theo nhiệt độ có thể chạy.
#  - Gói hợp lệ đẩy devices.last_ctr của node lên ≈ giờ hiện tại (ms); node thật gửi tiếp bình thường (ctr bám theo giờ).
#  - S7/S8 làm ĐẦY xô giới hạn lỗi `<IP>|<GW_ID>` của /api/device/data và /api/device/camera/snapshot trong 15 phút:
#    chạy lại script này hoặc attack_demo_extended.sh ngay sau đó sẽ nhận 429 (kể cả gói hợp lệ) — đợi, hoặc
#    `docker compose restart backend` (bộ đếm nằm trong RAM). Qua nginx ở dev (compose.yaml không bật TRUST_PROXY)
#    backend thấy mọi client cùng IP của nginx, nên ẢNH CAMERA THẬT của gateway này cũng bị 429 tới 15 phút.
#
#  Yêu cầu: bash ≥ 4.4, curl, openssl (Git Bash / Linux).
#  Xem thêm: attack_demo_extended.sh · check_mqtt_tls.sh · check_mqtt_acl.sh · ATTACK_SIMULATION_GUIDE.md §0
# =============================================================================

set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=tests/security/lib_v2.sh
source "$HERE/lib_v2.sh"
# shellcheck source=tests/security/lib_demo.sh
source "$HERE/lib_demo.sh"

usage() {
    say "Dùng: bash tests/security/attack_demo.sh <BACKEND_URL> <GW_ID> <GW_SECRET> <SN_ID> <SN_SECRET> [CAM_ID]"
    say "  hoặc: GW_ID=… GW_SECRET=… SN_ID=… SN_SECRET=… [CAM_ID=…] [ADMIN_USER=… ADMIN_PASS=…] bash tests/security/attack_demo.sh [BACKEND_URL]"
    say "  VD:   bash tests/security/attack_demo.sh http://localhost:5000 ESP32-GW-3FA9C01B7D22 <secret gw> ESP32-SN-0A1B2C3D4E5F <secret node>"
    exit "$1"
}
case "${1:-}" in -h|--help) usage 0 ;; esac

demo_init "${1:-${BACKEND_URL:-http://localhost:5000}}"
GW_ID="${2:-${GW_ID:-}}"
GW_SECRET="${3:-${GW_SECRET:-}}"
SN_ID="${4:-${SN_ID:-}}"
SN_SECRET="${5:-${SN_SECRET:-}}"
CAM_ID="${6:-${CAM_ID:-}}"
[[ -n "$GW_ID" && -n "$GW_SECRET" && -n "$SN_ID" && -n "$SN_SECRET" ]] || usage 2

DATA_OK='{"temperature":28.5,"humidity":65.0}'

printf '\n%s╔══════════════════════════════════════════════════════╗%s\n' "$BLUE" "$NC"
printf '%s║   IoT Security – Core Attack Demo (chữ ký v2)        ║%s\n' "$BLUE" "$NC"
printf '%s╚══════════════════════════════════════════════════════╝%s\n' "$BLUE" "$NC"
say "  Backend : $BACKEND"
say "  Gateway : $GW_ID · Node: $SN_ID${CAM_ID:+ · Camera: $CAM_ID}"
say "  Bắt đầu : $DEMO_STARTED_AT · commit $DEMO_COMMIT"

demo_check_backend

# Tuỳ chọn: phiên admin để kiểm "thiết bị không bị khoá" bằng dữ liệu thật (status, fail_count) thay vì xem tay
ADMIN_JAR="$V2_TMP_DIR/admin.jar"
ADMIN_OK=false
GW_FAIL_BEFORE=""
if [[ -n "${ADMIN_PASS:-}" ]]; then
    dash_login "$ADMIN_JAR" admin "${ADMIN_USER:-admin}" "$ADMIN_PASS"
    if [[ "$HTTP_CODE" == 200 ]]; then
        admin_find_device "$ADMIN_JAR" "$GW_ID"
        if [[ -n "$DEV_ID" ]]; then
            ADMIN_OK=true
            GW_FAIL_BEFORE="$DEV_FAIL_COUNT"
            say "  Dashboard: $GW_ID id=$DEV_ID status=$DEV_STATUS fail_count=$DEV_FAIL_COUNT (trước khi tấn công)"
        else
            note "Đăng nhập admin được nhưng không thấy $GW_ID trong GET /api/dashboard/devices — bỏ bước kiểm tự động"
        fi
    else
        note "Đăng nhập Dashboard (${ADMIN_USER:-admin}) thất bại: HTTP $HTTP_CODE $(http_error) — bỏ bước kiểm tự động"
    fi
fi

# ── S0 ────────────────────────────────────────────────────────────────────────────────────────────────────────────
header "S0: Baseline – gói v2 hợp lệ (đối chứng, kỳ vọng 200)"
note "Node ký v2|sn|<id>|<ts>|<ctr>|sha256(data_raw); Gateway ký v2|gw|…|<sn_hmac> — chữ ký phủ CẢ nội dung + bộ đếm"
VALID="$(build_v2 "$GW_ID" "$GW_SECRET" "$SN_ID" "$SN_SECRET" "$DATA_OK")"
say "$VALID"
post_data "$VALID"
expect_http S0 "Gói hợp lệ" 200
if [[ "$LAST_RESULT" != PASS ]]; then
    explain_telemetry_rejection
    printf '%s[DỪNG]%s Gói đối chứng không được nhận nên kết quả các kịch bản tấn công không có nghĩa — xử lý theo gợi ý trên rồi chạy lại.\n' "$RED" "$NC"
    demo_summary "attack_demo.sh (dừng ở S0)"
    exit 2
fi
note "Đã ghi sensor_data + audit DATA_RECV; devices.last_ctr của node = sn_ctr của gói này"

# ── S1 ────────────────────────────────────────────────────────────────────────────────────────────────────────────
header "S1: Device Spoofing – gw_hmac bịa (kỳ vọng 401 GATEWAY_AUTH_FAIL / HMAC_MISMATCH)"
note "Không có secret gateway thì không tạo được chữ ký; lỗi trên HTTP KHÔNG tăng fail_count (chống khoá-DoS gateway thật)"
SPOOF="$(build_v2 "$GW_ID" "$GW_SECRET" "$SN_ID" "$SN_SECRET" "$DATA_OK" | sed -E 's/"gw_hmac":"[0-9a-f]{64}"/"gw_hmac":"deadbeefdeadbeefdeadbeefdeadbeefdeadbeefdeadbeefdeadbeefdeadbeef"/')"
post_data "$SPOOF"
expect_http S1 "Chữ ký gateway giả" 401 GATEWAY_AUTH_FAIL HMAC_MISMATCH

# ── S2 ────────────────────────────────────────────────────────────────────────────────────────────────────────────
header "S2: Tamper – giữ nguyên 2 chữ ký, sửa số đo 28.5 → 45.0 (kỳ vọng 401 SENSOR_AUTH_FAIL / HMAC_MISMATCH)"
note "Chữ ký Node băm data_raw: đổi một ký tự là sai. Chữ ký Gateway vẫn đúng (nó phủ sn_hmac, không phủ lại data)"
TAMPERED="$(build_v2 "$GW_ID" "$GW_SECRET" "$SN_ID" "$SN_SECRET" "$DATA_OK" | sed 's/28\.5/45.0/')"
say "$TAMPERED"
post_data "$TAMPERED"
expect_http S2 "Sửa số đo, giữ chữ ký" 401 SENSOR_AUTH_FAIL HMAC_MISMATCH

# ── S3 ────────────────────────────────────────────────────────────────────────────────────────────────────────────
header "S3: Replay TRONG cửa sổ 300 s – gửi lại nguyên gói S0 (kỳ vọng 401 SENSOR_AUTH_FAIL / REPLAYED)"
note "Chữ ký và timestamp vẫn hợp lệ; sn_ctr ≤ last_ctr của node → backend từ chối (UPDATE nguyên tử), audit REPLAY_ATTACK"
post_data "$VALID"
expect_http S3 "Phát lại gói S0" 401 SENSOR_AUTH_FAIL REPLAYED

# ── S4 ────────────────────────────────────────────────────────────────────────────────────────────────────────────
header "S4: Replay QUÁ HẠN – timestamp −700 s, chữ ký đúng (kỳ vọng 401 GATEWAY_AUTH_FAIL / TIMESTAMP_EXPIRED)"
note "Ngoài cửa sổ ±300 s → bị chặn trước khi so chữ ký; audit ghi REPLAY_ATTACK"
OLD="$(build_v2 "$GW_ID" "$GW_SECRET" "$SN_ID" "$SN_SECRET" "$DATA_OK" "$(( $(date +%s) - 700 ))")"
post_data "$OLD"
expect_http S4 "Gói cũ 700 s" 401 GATEWAY_AUTH_FAIL TIMESTAMP_EXPIRED

# ── S5 ────────────────────────────────────────────────────────────────────────────────────────────────────────────
header "S5: Privilege Escalation – Node đóng vai Gateway (kỳ vọng 403 INVALID_DEVICE_TYPE)"
note "Node ký lớp gateway bằng chính secret của nó — chữ ký đúng nhưng device_type='sensor' ≠ 'gateway' → audit PRIVILEGE_ESCALATION"
PRIV="$(build_v2 "$SN_ID" "$SN_SECRET" "$SN_ID" "$SN_SECRET" "$DATA_OK")"
post_data "$PRIV"
expect_http S5 "Node tự xưng gateway" 403 INVALID_DEVICE_TYPE

# ── S6 ────────────────────────────────────────────────────────────────────────────────────────────────────────────
header "S6: Hạ cấp về chữ ký v1 \"<id>:<ts>\" (kỳ vọng 401 GATEWAY_AUTH_FAIL / PROTOCOL_V1_DISABLED)"
note "v1 không ký nội dung, không có bộ đếm — chỉ nhận khi backend đặt DEVICE_HMAC_V1=true (chuyển đổi phần cứng cũ)"
post_data "$(build_v1 "$GW_ID" "$GW_SECRET" "$SN_ID" "$SN_SECRET")"
expect_http S6 "Gói chữ ký v1" 401 GATEWAY_AUTH_FAIL PROTOCOL_V1_DISABLED
if [[ "$LAST_RESULT" == FAIL && "$HTTP_CODE" == 200 ]]; then
    note "Backend đang bật DEVICE_HMAC_V1=true → gói v1 (sửa được số đo, phát lại được trong 300 s) được nhận. Tắt ở .env gốc."
fi

# ── S7 ────────────────────────────────────────────────────────────────────────────────────────────────────────────
header "S7: Brute force qua HTTP – 20 gói gw_hmac ngẫu nhiên (kỳ vọng 401 … rồi 429; thiết bị KHÔNG bị khoá)"
note "Lỗi trên HTTP chỉ giới hạn theo xô <IP>|<gateway_id>: 20 gói bị từ chối / 15 phút → 429 (S1–S4, S6 đã tính 5 lần)."
note "Khoá thiết bị sau 5 lần sai (FR-12.2) chỉ áp cho gói qua MQTT — người gửi đã xác thực bằng mTLS + ACL."
S7_401=0; S7_429=0; S7_OTHER=0; S7_ORDER_OK=true
printf '  '
for _ in $(seq 1 20); do
    BRUTE="$(build_v2 "$GW_ID" "$GW_SECRET" "$SN_ID" "$SN_SECRET" "$DATA_OK" | sed -E "s/\"gw_hmac\":\"[0-9a-f]{64}\"/\"gw_hmac\":\"$(openssl rand -hex 32)\"/")"
    post_data "$BRUTE"
    case "$HTTP_CODE:$(http_reason)" in
        401:HMAC_MISMATCH) S7_401=$((S7_401 + 1)); (( S7_429 == 0 )) || S7_ORDER_OK=false ;;
        429:*) S7_429=$((S7_429 + 1)) ;;
        *) S7_OTHER=$((S7_OTHER + 1)) ;;
    esac
    printf '%s%s%s ' "$RED" "$HTTP_CODE" "$NC"
done
printf '\n'
if (( S7_OTHER == 0 && S7_429 >= 1 )) && $S7_ORDER_OK; then
    record S7 PASS "20 gói chữ ký ngẫu nhiên → ${S7_401}× 401 HMAC_MISMATCH rồi ${S7_429}× 429"
else
    record S7 FAIL "20 gói chữ ký ngẫu nhiên → ${S7_401}× 401, ${S7_429}× 429, ${S7_OTHER}× khác (kỳ vọng 401 … rồi ≥ 1× 429)"
fi

# ── S8 ────────────────────────────────────────────────────────────────────────────────────────────────────────────
header "S8: Khoá-DoS đường camera – 25 request rác vào /api/device/camera/snapshot với gateway_id THẬT (kỳ vọng 401 … rồi 429)"
note "Trước đây ai biết gateway_id chỉ cần 5 request rác (ts cũ, chữ ký bừa) là khoá cả nhà. Nay lỗi chỉ ghi audit + giới hạn theo xô <IP>|<gateway_id> (20 / 15 phút → 429)"
if [[ "$BACKEND" == https://* ]]; then
    note "Đang đi qua nginx: ở dev backend thấy mọi client cùng IP của nginx → ảnh camera thật của $GW_ID cũng bị 429 tới 15 phút sau bước này"
fi
SNAPSHOT_URL="$BACKEND/api/device/camera/snapshot"
JPEG="$V2_TMP_DIR/junk.jpg"
printf '\xff\xd8\xff\xe0JUNK' > "$JPEG"
S8_401=0; S8_429=0; S8_OTHER=0; S8_ORDER_OK=true
snapshot_junk() {
    http_req POST "$SNAPSHOT_URL" -H "X-Gateway-Id: $GW_ID" -H "X-Device-Id: ${CAM_ID:-ESP32-CAM-NOTEXIST}" \
        -H "X-Timestamp: $(( $(date +%s) - 700 ))" -H "X-Signature: $(openssl rand -hex 32)" -H "X-Trigger: request" \
        -H "Content-Type: image/jpeg" --data-binary @"$JPEG"
    case "$HTTP_CODE:$(http_reason)" in
        401:TIMESTAMP_EXPIRED) S8_401=$((S8_401 + 1)); (( S8_429 == 0 )) || S8_ORDER_OK=false ;;
        429:*) S8_429=$((S8_429 + 1)) ;;
        *) S8_OTHER=$((S8_OTHER + 1)) ;;
    esac
    printf '%s%s%s ' "$RED" "$HTTP_CODE" "$NC"
}
printf '  6 request rác đầu (đã vượt ngưỡng 5 lần của cơ chế khoá cũ): '
for _ in $(seq 1 6); do snapshot_junk; done
printf '\n'
if [[ -n "$CAM_ID" ]]; then
    # Ảnh hợp lệ ngay sau chuỗi rác: chữ ký "<gw>:<ts>:<cam>:<trigger>:<command_id>:<sha256(ảnh)>" (secret gateway)
    S8_TS="$(date +%s)"
    S8_SIG="$(hmac_sha256 "$GW_SECRET" "${GW_ID}:${S8_TS}:${CAM_ID}:motion::$(openssl dgst -sha256 -hex "$JPEG" | sed 's/^.* //')")"
    http_req POST "$SNAPSHOT_URL" -H "X-Gateway-Id: $GW_ID" -H "X-Device-Id: $CAM_ID" -H "X-Timestamp: $S8_TS" \
        -H "X-Signature: $S8_SIG" -H "X-Trigger: motion" -H "Content-Type: image/jpeg" --data-binary @"$JPEG"
    case "$HTTP_CODE:$(http_error)" in
        201:*) record S8a PASS "Ảnh hợp lệ sau 6 request rác → HTTP 201 (snapshot_id $(json_str "$HTTP_BODY" snapshot_id)) — gateway không bị khoá" ;;
        409:CAMERA_NOT_ASSIGNED) record S8a PASS "Ảnh hợp lệ sau 6 request rác → qua chữ ký + trạng thái gateway, HTTP 409 CAMERA_NOT_ASSIGNED (camera chưa gán nhà nên không lưu)" ;;
        403:DEVICE_BLOCKED) record S8a FAIL "Ảnh hợp lệ sau 6 request rác → 403 DEVICE_BLOCKED: gateway bị khoá oan bởi request rác" ;;
        404:CAMERA_NOT_FOUND) record S8a WARN "Ảnh hợp lệ → 404 CAMERA_NOT_FOUND: CAM_ID không phải camera của $GW_ID (kiểm lại tham số)" ;;
        429:*) record S8a WARN "Ảnh hợp lệ → 429: xô ảnh đã đầy từ lần chạy trước — không kiểm được"; hint_rate_limited ;;
        *) record S8a FAIL "Ảnh hợp lệ sau 6 request rác → HTTP $HTTP_CODE $(http_error) $(http_reason) (kỳ vọng 201)" ;;
    esac
else
    record S8a SKIP "Không có CAM_ID (đối số 6) → không gửi ảnh hợp lệ sau chuỗi rác"
fi
printf '  19 request rác còn lại: '
for _ in $(seq 1 19); do snapshot_junk; done
printf '\n'
if (( S8_OTHER == 0 && S8_429 >= 1 )) && $S8_ORDER_OK; then
    record S8 PASS "25 request rác (ts cũ, chữ ký bừa) → ${S8_401}× 401 TIMESTAMP_EXPIRED rồi ${S8_429}× 429"
else
    record S8 FAIL "25 request rác → ${S8_401}× 401, ${S8_429}× 429, ${S8_OTHER}× khác (kỳ vọng 401 … rồi ≥ 1× 429)"
fi

# ── Kiểm thiết bị không bị khoá sau S7/S8 ─────────────────────────────────────────────────────────────────────────
header "Kiểm sau S7–S8: gateway vẫn 'active', fail_count không tăng"
if $ADMIN_OK; then
    admin_find_device "$ADMIN_JAR" "$GW_ID"
    if [[ "$DEV_STATUS" == active && -n "$DEV_FAIL_COUNT" && -n "$GW_FAIL_BEFORE" && "$DEV_FAIL_COUNT" -le "$GW_FAIL_BEFORE" ]]; then
        record S7-8 PASS "$GW_ID: status=$DEV_STATUS, fail_count $GW_FAIL_BEFORE → $DEV_FAIL_COUNT (lỗi qua HTTP không khoá thiết bị)"
    else
        record S7-8 FAIL "$GW_ID: status=${DEV_STATUS:-?}, fail_count ${GW_FAIL_BEFORE:-?} → ${DEV_FAIL_COUNT:-?} (kỳ vọng active, không tăng)"
    fi
else
    record S7-8 SKIP "Đặt ADMIN_USER/ADMIN_PASS để tự kiểm; xem tay: Admin → Gateways → $GW_ID (status active, fail_count không đổi)"
fi

demo_summary "attack_demo.sh"
note "Nhật ký: Admin → Logs → Security Log (https://admin.localhost/admin/logs/security) — GATEWAY_AUTH_FAIL, SENSOR_AUTH_FAIL, REPLAY_ATTACK, PRIVILEGE_ESCALATION"
if (( S7_429 + S8_429 > 0 )); then
    note "Xô giới hạn lỗi <IP>|$GW_ID (telemetry + ảnh) đang đầy ~15 phút: trước khi chạy attack_demo_extended.sh hay chạy lại script này → docker compose restart backend"
fi
exit "$(demo_exit_code)"
