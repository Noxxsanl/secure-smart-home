#!/usr/bin/env bash
# =============================================================================
#  IoT Security – Extended Attack Demo (S5–S10): thiết bị bị chiếm / không hợp lệ + phân quyền 2 tầng qua API V2
#
#  S5  Gateway bị chiếm (có secret gateway) bịa số đo Node       → 401 SENSOR_AUTH_FAIL / HMAC_MISMATCH
#  S6  Gói ký sẵn để dùng sau — timestamp tương lai +700 s         → 401 GATEWAY_AUTH_FAIL / TIMESTAMP_EXPIRED (audit REPLAY_ATTACK)
#  S7  Chữ ký đúng nhưng gateway bị khoá / vô hiệu hoá             → 403 DEVICE_BLOCKED, 403 DEVICE_NOT_ACTIVE (rồi trả về active)
#  S8  Thiết bị chưa đăng ký                                        → 401 GATEWAY_AUTH_FAIL / NOT_FOUND
#  S9  RBAC tầng 1 — role hệ thống quyết định kênh/API              → 403 USE_MOBILE_APP · 401 INVALID_TOKEN · 403 FORBIDDEN ·
#                                                                     403 ACCESS_GRANT_REQUIRED
#  S10 RBAC tầng 2 — cô lập dữ liệu theo nhà (IDOR, bất biến 6)     → 404 NOT_FOUND
#  (S0–S4 nằm ở attack_demo.sh; số thứ tự giữ nguyên như tài liệu.)
#
#  Cách dùng:
#    bash tests/security/attack_demo_extended.sh <BACKEND_URL> <GW_ID> <GW_SECRET> <SN_ID> <SN_SECRET> [ADMIN_USER] [ADMIN_PASS]
#    # hoặc GW_ID / GW_SECRET / SN_ID / SN_SECRET / ADMIN_USER / ADMIN_PASS qua biến môi trường
#  Biến môi trường tuỳ chọn:
#    DASH_URL                        Gốc URL của /api/dashboard (mặc định = BACKEND_URL). Qua nginx đặt https://admin.localhost —
#                                    host khách (https://localhost, https://<IP>) trả 404 cho /api/dashboard
#    OPERATOR_USER / OPERATOR_PASS   Operator cho S9 (mặc định operator01 / operator123 của seed dev)
#    ATTACKER_EMAIL / ATTACKER_PASS  Khách hàng "B" KHÔNG thuộc nhà của GW_ID, dùng cho S9–S10. Mặc định
#                                    attacker.demo@example.com — chưa có thì script ĐĂNG KÝ tài khoản này qua
#                                    /api/portal/auth/register (giữ lại để lần sau dùng lại; không có nhà nào)
#  - S7, S9, S10 cần tài khoản ADMIN (mặc định admin / admin123 của seed dev) để tra id thiết bị/nhà và đổi trạng
#    thái gateway; đăng nhập không được thì các bước đó SKIP.
#  - S7 đổi trạng thái GATEWAY THẬT vài giây (gói MQTT của nó bị từ chối trong lúc đó) rồi trả về 'active' — kể cả khi
#    bấm Ctrl+C giữa chừng. Mở khoá bằng tay nếu cần: Admin → Gateways/Devices.
#  - Chạy NGAY sau attack_demo.sh: S7/S8 bên đó làm đầy xô giới hạn lỗi <IP>|<GW_ID> 15 phút nên gói hợp lệ ở đây cũng
#    bị 429 — script phát hiện và dừng. `docker compose restart backend` (bộ đếm trong RAM) rồi chạy lại, hoặc chạy
#    script này TRƯỚC attack_demo.sh.
#  Mã thoát: 0 = mọi bước đạt · 1 = có bước không đạt · 2 = không chạy được.
#  Yêu cầu: bash ≥ 4.4, curl, openssl (không cần python/jq).
# =============================================================================

set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=tests/security/lib_v2.sh
source "$HERE/lib_v2.sh"
# shellcheck source=tests/security/lib_demo.sh
source "$HERE/lib_demo.sh"

usage() {
    say "Dùng: bash tests/security/attack_demo_extended.sh <BACKEND_URL> <GW_ID> <GW_SECRET> <SN_ID> <SN_SECRET> [ADMIN_USER] [ADMIN_PASS]"
    say "  hoặc: GW_ID=… GW_SECRET=… SN_ID=… SN_SECRET=… [ADMIN_USER=… ADMIN_PASS=…] bash tests/security/attack_demo_extended.sh [BACKEND_URL]"
    exit "$1"
}
case "${1:-}" in -h|--help) usage 0 ;; esac

demo_init "${1:-${BACKEND_URL:-http://localhost:5000}}"
GW_ID="${2:-${GW_ID:-}}"
GW_SECRET="${3:-${GW_SECRET:-}}"
SN_ID="${4:-${SN_ID:-}}"
SN_SECRET="${5:-${SN_SECRET:-}}"
ADMIN_USER="${6:-${ADMIN_USER:-admin}}"
ADMIN_PASS="${7:-${ADMIN_PASS:-admin123}}"
OPERATOR_USER="${OPERATOR_USER:-operator01}"
OPERATOR_PASS="${OPERATOR_PASS:-operator123}"
ATTACKER_EMAIL="${ATTACKER_EMAIL:-attacker.demo@example.com}"
ATTACKER_PASS="${ATTACKER_PASS:-Attacker-Demo-2026}"
[[ -n "$GW_ID" && -n "$GW_SECRET" && -n "$SN_ID" && -n "$SN_SECRET" ]] || usage 2

DATA_OK='{"temperature":28.5,"humidity":65.0}'
ADMIN_JAR="$V2_TMP_DIR/admin.jar"
OPERATOR_JAR="$V2_TMP_DIR/operator.jar"
ATTACKER_JAR="$V2_TMP_DIR/attacker.jar"
PROBE_JAR="$V2_TMP_DIR/probe.jar"

# Trả gateway về 'active' nếu S7 đã đổi trạng thái mà chưa kịp khôi phục (lib_v2.sh gọi hàm này khi script thoát)
GW_STATUS_CHANGED=false
demo_on_exit() {
    if $GW_STATUS_CHANGED; then
        admin_set_status "$ADMIN_JAR" "$GW_DB_ID" active
        if [[ "$HTTP_CODE" == 200 ]]; then
            note "Đã trả $GW_ID về 'active' (dọn dẹp khi thoát)"
        else
            printf '%s[!] Không trả được %s về active (HTTP %s) — mở lại tay: Admin → Gateways → %s%s\n' "$RED" "$GW_ID" "$HTTP_CODE" "$GW_ID" "$NC"
        fi
    fi
}

printf '\n%s╔══════════════════════════════════════════════════════╗%s\n' "$BLUE" "$NC"
printf '%s║   IoT Security – Extended Attack Demo (S5–S10)       ║%s\n' "$BLUE" "$NC"
printf '%s╚══════════════════════════════════════════════════════╝%s\n' "$BLUE" "$NC"
say "  Backend : $BACKEND"
say "  Gateway : $GW_ID · Node: $SN_ID"
say "  Tài khoản: admin=$ADMIN_USER · operator=$OPERATOR_USER · khách B=$ATTACKER_EMAIL"
say "  Bắt đầu : $DEMO_STARTED_AT · commit $DEMO_COMMIT"

demo_check_backend

# ── Đối chứng: gói hợp lệ phải được nhận (nếu không, mọi kỳ vọng phía sau vô nghĩa) ──────────────────────────────────
header "Đối chứng – gói v2 hợp lệ (kỳ vọng 200)"
post_data "$(build_v2 "$GW_ID" "$GW_SECRET" "$SN_ID" "$SN_SECRET" "$DATA_OK")"
expect_http S0 "Gói hợp lệ của $GW_ID / $SN_ID" 200
if [[ "$LAST_RESULT" != PASS ]]; then
    explain_telemetry_rejection
    printf '%s[DỪNG]%s Gói đối chứng không được nhận nên kết quả các kịch bản phía sau không có nghĩa — xử lý theo gợi ý trên rồi chạy lại.\n' "$RED" "$NC"
    demo_summary "attack_demo_extended.sh (dừng ở bước đối chứng)"
    exit 2
fi

# ── Phiên admin + tra id thiết bị/nhà (dùng cho S7, S9, S10) ─────────────────────────────────────────────────────
ADMIN_OK=false
GW_DB_ID=""; GW_HOME_ID=""; SN_DB_ID=""; CAM_DB_ID=""
dash_login "$ADMIN_JAR" admin "$ADMIN_USER" "$ADMIN_PASS"
if [[ "$HTTP_CODE" == 200 ]]; then
    admin_find_device "$ADMIN_JAR" "$GW_ID"
    GW_DB_ID="$DEV_ID"; GW_HOME_ID="$DEV_HOME_ID"
    admin_find_device "$ADMIN_JAR" "$SN_ID"
    SN_DB_ID="$DEV_ID"
    if [[ -n "$GW_DB_ID" && -n "$SN_DB_ID" ]]; then
        ADMIN_OK=true
        say "  Dashboard: gateway id=$GW_DB_ID · node id=$SN_DB_ID · nhà id=${GW_HOME_ID:-(chưa gán)}"
        if [[ -n "$GW_HOME_ID" ]]; then
            dash_req "$ADMIN_JAR" admin GET "/devices?home_id=$GW_HOME_ID&category=camera"
            [[ "$HTTP_CODE" == 200 ]] && CAM_DB_ID="$(json_num "$HTTP_BODY" id)"
        fi
    else
        note "Không thấy $GW_ID / $SN_ID trong GET /api/dashboard/devices — S7, S9 (một phần), S10 sẽ SKIP"
    fi
else
    note "Đăng nhập Dashboard admin ($ADMIN_USER) thất bại: HTTP $HTTP_CODE $(http_error) — S7, S9 (một phần), S10 sẽ SKIP"
fi

# ══════════════════════════════════════════════════════════════════════════════════════════════════════════════════
header "S5: Gateway bị chiếm bịa số đo Node (kỳ vọng 401 SENSOR_AUTH_FAIL / HMAC_MISMATCH)"
note "Kẻ tấn công có secret GATEWAY (đọc được flash gateway) nhưng KHÔNG có secret Node — Gateway không giữ nó"
note "Chữ ký Node đầu-cuối chỉ backend kiểm → lớp 2 độc lập với Gateway; qua HTTP không tăng fail_count của node"
TS="$(date +%s)"; CTR="$(next_ctr)"
FAKE_DATA='{"temperature":99.9,"humidity":0.0}'
FAKE_SN_HMAC="$(openssl rand -hex 32)"
GW_SIG="$(sign_gateway_v2 "$GW_ID" "$GW_SECRET" "$TS" "" "$SN_ID" "$CTR" "$FAKE_SN_HMAC")"
S5_PAYLOAD="$(printf '{"v":2,"gateway_id":"%s","gw_timestamp":%s,"gw_hmac":"%s","sensor_payload":{"sensor_id":"%s","sn_timestamp":%s,"sn_ctr":%s,"sn_hmac":"%s","data_raw":"%s"}}' \
    "$GW_ID" "$TS" "$GW_SIG" "$SN_ID" "$TS" "$CTR" "$FAKE_SN_HMAC" "$(json_escape "$FAKE_DATA")")"
say "  gw_hmac ĐÚNG (ký bằng secret gateway) · sn_hmac bịa:"
say "$S5_PAYLOAD"
post_data "$S5_PAYLOAD"
expect_http S5 "Gateway bị chiếm giả số đo 99.9 °C" 401 SENSOR_AUTH_FAIL HMAC_MISMATCH

# ══════════════════════════════════════════════════════════════════════════════════════════════════════════════════
header "S6: Gói ký sẵn để dùng sau – timestamp tương lai +700 s (kỳ vọng 401 GATEWAY_AUTH_FAIL / TIMESTAMP_EXPIRED)"
note "Cùng cơ chế với gói cũ: |now − ts| ≤ 300 s cho CẢ hai chiều; audit ghi REPLAY_ATTACK"
post_data "$(build_v2 "$GW_ID" "$GW_SECRET" "$SN_ID" "$SN_SECRET" "$DATA_OK" "$(( $(date +%s) + 700 ))")"
expect_http S6 "Gói có ts tương lai +700 s, chữ ký đúng" 401 GATEWAY_AUTH_FAIL TIMESTAMP_EXPIRED

# ══════════════════════════════════════════════════════════════════════════════════════════════════════════════════
header "S7: Chữ ký đúng nhưng gateway bị khoá / vô hiệu hoá (kỳ vọng 403 DEVICE_BLOCKED, 403 DEVICE_NOT_ACTIVE)"
note "Trạng thái quản trị kiểm SAU khi 2 lớp chữ ký đã đúng — admin đổi qua PATCH /api/dashboard/devices/:id/status"
note "(brute force qua HTTP không còn tự khoá thiết bị — xem attack_demo.sh S7)"
if $ADMIN_OK; then
    for target in blocked inactive; do
        admin_set_status "$ADMIN_JAR" "$GW_DB_ID" "$target"
        if [[ "$HTTP_CODE" != 200 || "$(json_str "$HTTP_BODY" status)" != "$target" ]]; then
            record S7 FAIL "Không đặt được $GW_ID = $target qua Dashboard API: HTTP $HTTP_CODE $(http_error)"
            continue
        fi
        GW_STATUS_CHANGED=true
        step "$GW_ID → status=$target; gửi gói hợp lệ"
        post_data "$(build_v2 "$GW_ID" "$GW_SECRET" "$SN_ID" "$SN_SECRET" "$DATA_OK")"
        if [[ "$target" == blocked ]]; then
            expect_http S7a "Gói hợp lệ từ gateway bị khoá" 403 DEVICE_BLOCKED
        else
            expect_http S7b "Gói hợp lệ từ gateway bị vô hiệu hoá" 403 DEVICE_NOT_ACTIVE
        fi
    done
    admin_set_status "$ADMIN_JAR" "$GW_DB_ID" active
    if [[ "$HTTP_CODE" == 200 && "$(json_str "$HTTP_BODY" status)" == active ]]; then
        GW_STATUS_CHANGED=false
        step "$GW_ID → status=active (khôi phục); gửi lại gói hợp lệ"
        post_data "$(build_v2 "$GW_ID" "$GW_SECRET" "$SN_ID" "$SN_SECRET" "$DATA_OK")"
        expect_http S7c "Sau khi mở lại, gói hợp lệ được nhận" 200
    else
        record S7c FAIL "Không trả được $GW_ID về active: HTTP $HTTP_CODE $(http_error) — mở lại tay: Admin → Gateways"
    fi
else
    record S7 SKIP "Cần tài khoản admin (ADMIN_USER/ADMIN_PASS) để khoá/mở gateway qua Dashboard API"
fi

# ══════════════════════════════════════════════════════════════════════════════════════════════════════════════════
header "S8: Thiết bị chưa đăng ký – gateway_id không có trong DB (kỳ vọng 401 GATEWAY_AUTH_FAIL / NOT_FOUND)"
note "Không có thiết bị thì không có secret để kiểm chữ ký → từ chối; không lộ thêm thông tin"
post_data "$(build_v2 "ESP32-GW-NOTEXIST" "$(openssl rand -hex 32)" "ESP32-SN-NOTEXIST" "$(openssl rand -hex 32)" "$DATA_OK")"
expect_http S8 "Gateway lạ ESP32-GW-NOTEXIST" 401 GATEWAY_AUTH_FAIL NOT_FOUND

# ── Tài khoản cho S9–S10 ─────────────────────────────────────────────────────────────────────────────────────────
OPERATOR_OK=false
dash_login "$OPERATOR_JAR" operator "$OPERATOR_USER" "$OPERATOR_PASS"
[[ "$HTTP_CODE" == 200 ]] && OPERATOR_OK=true
$OPERATOR_OK || note "Đăng nhập Operator ($OPERATOR_USER) thất bại: HTTP $HTTP_CODE $(http_error) — các bước của Operator sẽ SKIP"

ATTACKER_OK=false
portal_login "$ATTACKER_JAR" "$ATTACKER_EMAIL" "$ATTACKER_PASS"
if [[ "$HTTP_CODE" == 401 ]]; then
    portal_register "$ATTACKER_JAR" "$ATTACKER_EMAIL" "$ATTACKER_PASS" "Khach thu nghiem tan cong"
    if [[ "$HTTP_CODE" == 201 ]]; then
        note "Đã đăng ký tài khoản khách thử nghiệm $ATTACKER_EMAIL (không thuộc nhà nào; giữ lại cho lần chạy sau)"
    fi
fi
if [[ "$HTTP_CODE" == 200 || "$HTTP_CODE" == 201 ]]; then
    ATTACKER_OK=true
else
    note "Không đăng nhập/đăng ký được khách B ($ATTACKER_EMAIL): HTTP $HTTP_CODE $(http_error) — đặt ATTACKER_EMAIL/ATTACKER_PASS"
fi

# ══════════════════════════════════════════════════════════════════════════════════════════════════════════════════
header "S9: RBAC tầng 1 – role hệ thống quyết định kênh và API (kỳ vọng 403/401, không lộ dữ liệu)"
note "Dashboard chỉ cho ADMIN/OPERATOR (cookie sh_admin|sh_operator); khách chỉ ở Portal/Mobile; Operator chỉ đọc nhật ký vận"
note "hành và cần grant còn hạn mới xem dữ liệu nhà đã claim (FR-9.6); token của kênh này không dùng được ở kênh khác"

if $ATTACKER_OK; then
    step "9a: khách hàng đăng nhập vào Dashboard nhân viên"
    dash_login "$PROBE_JAR" admin "$ATTACKER_EMAIL" "$ATTACKER_PASS"
    expect_http S9a "Khách đăng nhập Dashboard" 403 USE_MOBILE_APP

    step "9b: dán cookie phiên khách (sh_user) vào cookie sh_admin rồi gọi API console"
    if jar_swap_cookie "$ATTACKER_JAR" sh_user sh_admin "$PROBE_JAR"; then
        dash_req "$PROBE_JAR" admin GET "/devices"
        expect_http S9b "Token portal dùng ở kênh dashboard" 401 INVALID_TOKEN
    else
        record S9b SKIP "Không đọc được cookie sh_user trong phiên khách"
    fi
else
    record S9a SKIP "Cần tài khoản khách B (ATTACKER_EMAIL/ATTACKER_PASS)"
fi

if $OPERATOR_OK; then
    step "9c: Operator đọc nhật ký nhóm security (đối chứng: nhóm device thì được)"
    dash_req "$OPERATOR_JAR" operator GET "/logs/device?limit=1"
    if [[ "$HTTP_CODE" == 200 ]]; then
        dash_req "$OPERATOR_JAR" operator GET "/logs/security?limit=1"
        expect_http S9c "Operator đọc /logs/security" 403 FORBIDDEN
    else
        record S9c FAIL "Đối chứng hỏng: Operator đọc /logs/device → HTTP $HTTP_CODE $(http_error) (kỳ vọng 200)"
    fi

    step "9d: Operator gọi quản lý nhân viên (chỉ ADMIN)"
    dash_req "$OPERATOR_JAR" operator GET "/team"
    expect_http S9d "Operator đọc /team" 403 FORBIDDEN

    step "9e: Operator xoá nhật ký (chỉ ADMIN) — id 2147483647 không tồn tại: kiểm quyền có hỏng cũng không xoá gì"
    dash_req "$OPERATOR_JAR" operator DELETE "/logs/security" -H "Content-Type: application/json" --data-binary '{"ids":[2147483647]}'
    expect_http S9e "Operator xoá nhật ký" 403 FORBIDDEN

    if $ADMIN_OK && [[ -n "$GW_HOME_ID" ]]; then
        step "9f: Operator CHƯA được cấp quyền đọc số liệu thiết bị của nhà khách"
        dash_req "$OPERATOR_JAR" operator GET "/smart-homes/$GW_HOME_ID"
        if [[ "$HTTP_CODE" == 200 ]] && grep -qF '"restricted":true' <<<"$HTTP_BODY"; then
            dash_req "$OPERATOR_JAR" operator GET "/devices/$SN_DB_ID/telemetry?range=24h"
            expect_http S9f "Operator không grant đọc telemetry nhà khách" 403 ACCESS_GRANT_REQUIRED
        elif [[ "$HTTP_CODE" == 200 ]]; then
            record S9f SKIP "Operator đang có grant còn hạn với nhà $GW_HOME_ID (hoặc nhà chưa claim) — thu hồi ở Admin → Operator Access rồi chạy lại"
        else
            record S9f FAIL "Operator đọc /smart-homes/$GW_HOME_ID → HTTP $HTTP_CODE $(http_error) (kỳ vọng 200, access.restricted)"
        fi
    else
        record S9f SKIP "Cần admin + gateway đã gán nhà để tra nhà của $GW_ID"
    fi
else
    record S9c SKIP "Cần tài khoản Operator (OPERATOR_USER/OPERATOR_PASS)"
fi

step "9g: route Prototype /api/devices (chỉ kiểm 'là nhân viên', bỏ qua grant — V-01)"
http_req GET "$BACKEND/api/devices"
case "$HTTP_CODE" in
    404) record S9g PASS "GET /api/devices → 404: route Prototype đã gỡ" ;;
    401) record S9g WARN "GET /api/devices → 401: route Prototype còn mount (V-01) — gỡ hoặc chỉ bật bằng cờ dev trước khi bảo vệ" ;;
    *)   record S9g WARN "GET /api/devices → HTTP $HTTP_CODE $(http_error) (kỳ vọng 404 sau khi gỡ route Prototype)" ;;
esac

# ══════════════════════════════════════════════════════════════════════════════════════════════════════════════════
header "S10: RBAC tầng 2 – khách B đọc/điều khiển nhà của khách A (kỳ vọng 404 NOT_FOUND ở mọi đường)"
note "Nhà không thuộc quyền → 404 (không lộ nhà/thiết bị có tồn tại), sai role trong nhà → 403 (bất biến 6)"
if ! $ATTACKER_OK; then
    record S10 SKIP "Cần tài khoản khách B (ATTACKER_EMAIL/ATTACKER_PASS)"
elif ! $ADMIN_OK || [[ -z "$GW_HOME_ID" ]]; then
    record S10 SKIP "Cần admin + gateway đã gán nhà để biết id nhà/thiết bị của khách A"
else
    dash_req "$ADMIN_JAR" admin GET "/smart-homes/$GW_HOME_ID"
    ADMIN_SEES_HOME="$HTTP_CODE"
    portal_req "$ATTACKER_JAR" GET "/homes"
    if grep -qF "\"home\":{\"id\":$GW_HOME_ID," <<<"$HTTP_BODY"; then
        record S10 SKIP "$ATTACKER_EMAIL là thành viên nhà $GW_HOME_ID — chọn khách khác (ATTACKER_EMAIL) để thử cô lập"
    elif [[ "$ADMIN_SEES_HOME" != 200 ]]; then
        record S10 FAIL "Đối chứng hỏng: admin đọc /smart-homes/$GW_HOME_ID → HTTP $ADMIN_SEES_HOME (kỳ vọng 200)"
    else
        note "Đối chứng: nhà $GW_HOME_ID tồn tại (admin đọc được), node id=$SN_DB_ID${CAM_DB_ID:+, camera id=$CAM_DB_ID}; khách B không phải thành viên"
        portal_req "$ATTACKER_JAR" GET "/homes/$GW_HOME_ID/overview"
        expect_http S10a "Khách B xem tổng quan nhà A" 404 NOT_FOUND
        portal_req "$ATTACKER_JAR" GET "/homes/$GW_HOME_ID/members"
        expect_http S10b "Khách B xem thành viên nhà A" 404 NOT_FOUND
        portal_req "$ATTACKER_JAR" GET "/devices/$SN_DB_ID"
        expect_http S10c "Khách B xem node của nhà A" 404 NOT_FOUND
        portal_req "$ATTACKER_JAR" GET "/devices/$SN_DB_ID/telemetry?range=24h"
        expect_http S10d "Khách B đọc lịch sử số đo nhà A" 404 NOT_FOUND
        if [[ -n "$CAM_DB_ID" ]]; then
            portal_req "$ATTACKER_JAR" GET "/devices/$CAM_DB_ID/snapshots"
            expect_http S10e "Khách B xem ảnh camera nhà A" 404 NOT_FOUND
        else
            record S10e SKIP "Nhà $GW_HOME_ID không có camera"
        fi
        # Lệnh gửi tới NODE (category sensor, không phải relay): kiểm quyền chạy trước — kể cả khi cô lập hỏng, backend
        # chỉ trả 400 NOT_CONTROLLABLE chứ không có tải nào được bật.
        portal_req "$ATTACKER_JAR" POST "/devices/$SN_DB_ID/commands" -H "Content-Type: application/json" --data-binary '{"action":"turn_on"}'
        expect_http S10f "Khách B gửi lệnh tới thiết bị nhà A" 404 NOT_FOUND
    fi
fi

demo_summary "attack_demo_extended.sh"
note "Nhật ký: Admin → Logs → Security Log (SENSOR_AUTH_FAIL, REPLAY_ATTACK, GATEWAY_AUTH_FAIL, LOGIN_WRONG_CHANNEL) · Device Log (DEVICE_STATUS_CHANGE)"
exit "$(demo_exit_code)"
