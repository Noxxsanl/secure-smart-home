#!/usr/bin/env bash
# Hàm dùng chung của attack_demo.sh và attack_demo_extended.sh (source SAU lib_v2.sh, không chạy trực tiếp):
#   - màu terminal (tắt khi NO_COLOR=1 hoặc khi output không phải terminal — `| tee <file>` ra file sạch để làm bằng chứng),
#   - gọi HTTP bằng curl không làm dừng script dưới `set -e`: luôn có HTTP_CODE (000 = không kết nối được), HTTP_BODY,
#     HTTP_RETRY_AFTER,
#   - chấm từng bước PASS/FAIL/WARN/SKIP theo mã HTTP + mã lỗi (error/reason) THỰC TẾ, tổng kết + mã thoát,
#   - đăng nhập Dashboard (cookie sh_admin|sh_operator + header X-Portal) / Portal khách (cookie sh_user), tra thiết bị
#     theo UID qua API console V2.
# Không in secret, mật khẩu, cookie hay token (bất biến 2): mật khẩu đi qua stdin của curl, không nằm trên dòng lệnh.
# Yêu cầu: bash ≥ 4.4, curl, grep, sed (Git Bash / Linux) — không cần python/jq.

DEMO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"

if [[ -t 1 && -z "${NO_COLOR:-}" ]]; then
    RED=$'\033[0;31m'; GREEN=$'\033[0;32m'; YELLOW=$'\033[1;33m'; BLUE=$'\033[0;34m'; CYAN=$'\033[0;36m'
    GRAY=$'\033[0;90m'; NC=$'\033[0m'
else
    RED=''; GREEN=''; YELLOW=''; BLUE=''; CYAN=''; GRAY=''; NC=''
fi

say()    { printf '%s\n' "$*"; }
note()   { printf '%s  ℹ %s%s\n' "$YELLOW" "$*" "$NC"; }
step()   { printf '%s  → %s%s\n' "$BLUE" "$*" "$NC"; }
header() {
    local line="══════════════════════════════════════════════════════════════════════"
    printf '\n%s%s\n  %s\n%s%s\n' "$CYAN" "$line" "$1" "$line" "$NC"
}

# demo_init <BACKEND_URL> — BACKEND (không có / cuối), CURL_TLS (--cacert CA nội bộ khi https), thời điểm + commit để
# output dùng được làm bằng chứng (SECURITY_ARCHITECTURE P0: "ngày giờ, commit").
# DASH_URL (tuỳ chọn, mặc định = BACKEND): gốc URL cho /api/dashboard. Qua nginx, host khách (https://localhost, https://<IP>)
# KHÔNG phục vụ /api/dashboard (404) → đặt DASH_URL=https://admin.localhost (hoặc https://operator.localhost) khi BACKEND là nginx.
demo_init() {
    BACKEND="${1%/}"
    DASH_URL="${DASH_URL:-$BACKEND}"; DASH_URL="${DASH_URL%/}"
    CURL_TLS=()
    if [[ "$BACKEND" == https://* || "$DASH_URL" == https://* ]]; then
        local ca="${CURL_CA_FILE:-$DEMO_ROOT/infra/mosquitto/certs/ca.crt}"
        if [[ -f "$ca" ]]; then
            CURL_TLS=(--cacert "$ca")
        else
            note "Không thấy $ca — curl dùng kho CA của hệ thống (đặt CURL_CA_FILE=<ca.crt> nếu nginx dùng CA nội bộ)"
        fi
    fi
    DEMO_STARTED_AT="$(date '+%Y-%m-%d %H:%M:%S %z')"
    DEMO_COMMIT="$(git -C "$DEMO_ROOT" rev-parse --short HEAD 2>/dev/null || echo '?')"
    if [[ -n "$(git -C "$DEMO_ROOT" status --porcelain 2>/dev/null | head -n1)" ]]; then DEMO_COMMIT="$DEMO_COMMIT (+thay đổi chưa commit)"; fi
}

# ── HTTP ─────────────────────────────────────────────────────────────────────────────────────────────────────────
# http_req <METHOD> <URL> [tham số curl…] → HTTP_CODE, HTTP_BODY, HTTP_RETRY_AFTER (giây, rỗng nếu không có)
http_req() {
    local method="$1" url="$2" dir="$V2_TMP_DIR"
    shift 2
    : > "$dir/http.hdr"; : > "$dir/http.body"; : > "$dir/http.err"
    HTTP_CODE=$(curl -sS ${CURL_TLS[@]+"${CURL_TLS[@]}"} --max-time "${DEMO_CURL_TIMEOUT:-20}" -X "$method" \
        -D "$dir/http.hdr" -o "$dir/http.body" -w '%{http_code}' "$@" "$url" 2>"$dir/http.err") || true
    [[ "$HTTP_CODE" =~ ^[0-9]{3}$ ]] || HTTP_CODE=000
    HTTP_BODY="$(cat "$dir/http.body" 2>/dev/null || true)"
    HTTP_RETRY_AFTER="$(tr -d '\r' < "$dir/http.hdr" | sed -n 's/^[Rr][Ee][Tt][Rr][Yy]-[Aa][Ff][Tt][Ee][Rr]: *\([0-9][0-9]*\).*/\1/p' | tail -n1 || true)"
    if [[ "$HTTP_CODE" == 000 ]]; then
        HTTP_BODY="(không kết nối được: $(tr -d '\r' < "$dir/http.err" | head -c 200 || true))"
    fi
}

# post_data <json> — POST /api/device/data (đường telemetry HTTP dự phòng)
post_data() { http_req POST "$BACKEND/api/device/data" -H "Content-Type: application/json" --data-binary @- <<<"$1"; }

# ── JSON tối giản (DTO của API này phẳng, mã lỗi/UID không chứa \") ─────────────────────────────────────────────────
json_str() { printf '%s' "$1" | grep -oE "\"$2\":\"[^\"]*\"" | head -n1 | cut -d'"' -f4 || true; }
json_num() { printf '%s' "$1" | grep -oE "\"$2\":-?[0-9]+" | head -n1 | cut -d: -f2 || true; }
# json_object_with <mảng JSON> <key> <giá trị> → object phẳng (1 dòng) có đúng "key":"giá trị"
json_object_with() { printf '%s' "$1" | sed 's/},{/}\n{/g' | grep -F "\"$2\":\"$3\"" | head -n1 || true; }
http_error()  { json_str "$HTTP_BODY" error; }
http_reason() { json_str "$HTTP_BODY" reason; }
http_brief()  { printf '%s' "$HTTP_BODY" | tr -d '\r\n' | head -c "${1:-220}" || true; }

# ── Chấm kết quả ─────────────────────────────────────────────────────────────────────────────────────────────────
DEMO_PASS=0; DEMO_FAIL=0; DEMO_WARN=0; DEMO_SKIP=0
DEMO_RESULTS=()
LAST_RESULT=""

# record <mã bước> <PASS|FAIL|WARN|SKIP> <mô tả>
record() {
    local color
    case "$2" in
        PASS) DEMO_PASS=$((DEMO_PASS + 1)); color="$GREEN" ;;
        FAIL) DEMO_FAIL=$((DEMO_FAIL + 1)); color="$RED" ;;
        WARN) DEMO_WARN=$((DEMO_WARN + 1)); color="$YELLOW" ;;
        *)    DEMO_SKIP=$((DEMO_SKIP + 1)); color="$GRAY" ;;
    esac
    LAST_RESULT="$2"
    printf '  %s[%s]%s %s\n' "$color" "$2" "$NC" "$3"
    DEMO_RESULTS+=("$1"$'\x1f'"$2"$'\x1f'"$3")
}

# expect_http <mã bước> <mô tả> <HTTP kỳ vọng> [error kỳ vọng] [reason kỳ vọng] — so với lần gọi http_req gần nhất.
# Luôn trả 0 (an toàn với set -e); kết quả ở LAST_RESULT.
expect_http() {
    local id="$1" what="$2" want="$3" want_err="${4:-}" want_reason="${5:-}" err reason got
    err="$(http_error)"; reason="$(http_reason)"
    got="HTTP $HTTP_CODE${err:+ $err}${reason:+ / $reason}"
    printf '%s    phản hồi: %s%s\n' "$GRAY" "$(http_brief)" "$NC"
    if [[ "$HTTP_CODE" == "$want" && ( -z "$want_err" || "$err" == "$want_err" ) && ( -z "$want_reason" || "$reason" == "$want_reason" ) ]]; then
        record "$id" PASS "$what → $got"
    else
        record "$id" FAIL "$what → $got (kỳ vọng HTTP $want${want_err:+ $want_err}${want_reason:+ / $want_reason})"
        if [[ "$HTTP_CODE" == 429 ]]; then hint_rate_limited; fi
    fi
    return 0
}

hint_rate_limited() {
    note "429 = xô giới hạn lỗi <IP>|<gateway_id> (20 lần bị từ chối / 15 phút) đã đầy từ lần chạy trước${HTTP_RETRY_AFTER:+ — còn ${HTTP_RETRY_AFTER} s}."
    note "Bộ đếm nằm trong RAM backend: đợi hết cửa sổ hoặc khởi động lại backend (docker compose restart backend) rồi chạy lại."
}

# explain_telemetry_rejection — giải thích vì sao gói HỢP LỆ (đối chứng) bị từ chối, để người chạy sửa cấu hình trước
# khi đọc các kịch bản tấn công (mọi kỳ vọng phía sau đều dựa trên việc gói hợp lệ được nhận).
explain_telemetry_rejection() {
    local err reason
    err="$(http_error)"; reason="$(http_reason)"
    case "$HTTP_CODE:$err:$reason" in
        000:*) note "Không tới được backend: $(http_brief 160)" ;;
        429:*) : ;; # expect_http đã in gợi ý xử lý 429

        401:GATEWAY_AUTH_FAIL:NOT_FOUND) note "GW_ID chưa có trong DB — đăng ký phần cứng (npm run hw:register hoặc Admin → Đăng ký Gateway)." ;;
        401:GATEWAY_AUTH_FAIL:HMAC_MISMATCH) note "GW_SECRET không khớp secret trong DB (secret nạp trong nvs_dev.csv của gateway)." ;;
        401:GATEWAY_AUTH_FAIL:TIMESTAMP_EXPIRED) note "Đồng hồ máy chạy script lệch quá 300 s so với server — đồng bộ giờ (NTP)." ;;
        401:GATEWAY_AUTH_FAIL:SECRET_UNAVAILABLE) note "Backend không giải mã được secret (thiếu/sai DEVICE_SECRET_KEY) — lỗi cấu hình server." ;;
        401:GATEWAY_AUTH_FAIL:PROTOCOL_V1_DISABLED) note "Gói bị hiểu là chữ ký v1 — lỗi script (thiếu \"v\":2)." ;;
        401:SENSOR_AUTH_FAIL:NOT_FOUND) note "SN_ID chưa có trong DB." ;;
        401:SENSOR_AUTH_FAIL:HMAC_MISMATCH) note "SN_SECRET không khớp secret của node trong DB (nvs_dev.csv của node)." ;;
        401:SENSOR_AUTH_FAIL:REPLAYED | 401:SENSOR_AUTH_FAIL:COUNTER_OUT_OF_RANGE)
            note "Bộ đếm sn_ctr ($(date +%s%3N) ≈ giờ máy này, ms) không lớn hơn last_ctr của node — đồng hồ máy này chậm hơn máy/node đã gửi trước đó." ;;
        403:INVALID_DEVICE_TYPE:*) note "GW_ID phải là gateway và SN_ID phải là node (sensor)." ;;
        403:SENSOR_GATEWAY_MISMATCH:*) note "SN_ID không thuộc GW_ID (devices.gateway_device_id) — chạy lại npm run hw:register cho đúng cặp." ;;
        403:DEVICE_BLOCKED:*) note "Gateway/node đang bị khoá — mở lại trên Dashboard (Admin → Devices/Gateways) rồi chạy lại." ;;
        403:DEVICE_NOT_ACTIVE:*) note "Gateway/node chưa active — kích hoạt trên Dashboard rồi chạy lại." ;;
        400:*) note "Backend không nhận định dạng gói ($err) — báo lỗi script." ;;
        *) note "Phản hồi lạ: $(http_brief 160)" ;;
    esac
}

# demo_check_backend — dừng (exit 2) nếu /api/health không trả 200
demo_check_backend() {
    http_req GET "$BACKEND/api/health"
    if [[ "$HTTP_CODE" != 200 ]]; then
        printf '%s[DỪNG]%s %s/api/health → HTTP %s %s\n' "$RED" "$NC" "$BACKEND" "$HTTP_CODE" "$(http_brief 160)"
        note "Backend chưa chạy (docker compose up -d), sai URL, hoặc lỗi TLS (https cần CA nội bộ: CURL_CA_FILE=<ca.crt>)."
        exit 2
    fi
}

# demo_summary <tiêu đề> — bảng kết quả THỰC TẾ của lần chạy (không phải kỳ vọng viết sẵn)
demo_summary() {
    local r id st text color
    header "TỔNG KẾT — $1"
    for r in ${DEMO_RESULTS[@]+"${DEMO_RESULTS[@]}"}; do
        IFS=$'\x1f' read -r id st text <<<"$r"
        case "$st" in PASS) color="$GREEN" ;; FAIL) color="$RED" ;; WARN) color="$YELLOW" ;; *) color="$GRAY" ;; esac
        printf '  %-5s %s%-4s%s  %s\n' "$id" "$color" "$st" "$NC" "$text"
    done
    printf '\n  Kết quả: %s đạt, %s không đạt, %s cảnh báo, %s bỏ qua\n' "$DEMO_PASS" "$DEMO_FAIL" "$DEMO_WARN" "$DEMO_SKIP"
    printf '  Backend %s · bắt đầu %s · commit %s\n' "$BACKEND" "$DEMO_STARTED_AT" "$DEMO_COMMIT"
}
demo_exit_code() { if (( DEMO_FAIL > 0 )); then echo 1; else echo 0; fi; }

# ── Dashboard (ADMIN/OPERATOR) và Portal (khách) — API V2 ─────────────────────────────────────────────────────────
# dash_login <file cookie> <admin|operator> <username/email> <mật khẩu> → 200 = cookie sh_<portal> trong file
dash_login() {
    http_req POST "$DASH_URL/api/dashboard/auth/login" -c "$1" -H "Content-Type: application/json" -H "X-Portal: $2" \
        --data-binary @- <<<"{\"username\":\"$(json_escape "$3")\",\"password\":\"$(json_escape "$4")\",\"portal\":\"$2\"}"
}
# dash_req <file cookie> <admin|operator> <METHOD> <đường dẫn sau /api/dashboard> [tham số curl…]
dash_req() {
    local jar="$1" portal="$2" method="$3" path="$4"
    shift 4
    http_req "$method" "$DASH_URL/api/dashboard$path" -b "$jar" -H "X-Portal: $portal" "$@"
}
# portal_login <file cookie> <email> <mật khẩu> / portal_register <file cookie> <email> <mật khẩu> <họ tên>
portal_login() {
    http_req POST "$BACKEND/api/portal/auth/login" -c "$1" -H "Content-Type: application/json" -H "X-Portal: user" \
        --data-binary @- <<<"{\"email\":\"$(json_escape "$2")\",\"password\":\"$(json_escape "$3")\"}"
}
portal_register() {
    http_req POST "$BACKEND/api/portal/auth/register" -c "$1" -H "Content-Type: application/json" -H "X-Portal: user" \
        --data-binary @- <<<"{\"email\":\"$(json_escape "$2")\",\"password\":\"$(json_escape "$3")\",\"full_name\":\"$(json_escape "$4")\"}"
}
# portal_req <file cookie> <METHOD> <đường dẫn sau /api/portal> [tham số curl…]
portal_req() {
    local jar="$1" method="$2" path="$3"
    shift 3
    http_req "$method" "$BACKEND/api/portal$path" -b "$jar" -H "X-Portal: user" "$@"
}
# jar_swap_cookie <file nguồn> <tên cookie> <tên mới> <file đích> — chép jar, đổi tên cookie (giá trị token không đi qua
# dòng lệnh hay màn hình). Trả 0 nếu có cookie đó.
jar_swap_cookie() {
    awk -F'\t' -v OFS='\t' -v from="$2" -v to="$3" '$6 == from { $6 = to; found = 1 } { print } END { exit found ? 0 : 1 }' \
        "$1" > "$4" 2>/dev/null
}

# admin_find_device <file cookie admin> <UID> → DEV_ID, DEV_STATUS, DEV_FAIL_COUNT, DEV_HOME_ID, DEV_CATEGORY (rỗng nếu không thấy)
admin_find_device() {
    local obj
    DEV_ID=""; DEV_STATUS=""; DEV_FAIL_COUNT=""; DEV_HOME_ID=""; DEV_CATEGORY=""
    dash_req "$1" admin GET "/devices?include_gateways=true&q=$2"
    [[ "$HTTP_CODE" == 200 ]] || return 0
    obj="$(json_object_with "$HTTP_BODY" device_uid "$2")"
    [[ -n "$obj" ]] || return 0
    DEV_ID="$(json_num "$obj" id)"
    DEV_STATUS="$(json_str "$obj" status)"
    DEV_FAIL_COUNT="$(json_num "$obj" fail_count)"
    DEV_HOME_ID="$(json_num "$obj" home_id)"
    DEV_CATEGORY="$(json_str "$obj" category)"
}
# admin_set_status <file cookie admin> <id DB> <active|inactive|blocked> → 200 + "status" mới trong HTTP_BODY
admin_set_status() {
    dash_req "$1" admin PATCH "/devices/$2/status" -H "Content-Type: application/json" --data-binary "{\"status\":\"$3\"}"
}
