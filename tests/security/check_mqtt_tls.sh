#!/usr/bin/env bash
# =============================================================================
#  Kiểm tra Broker MQTT chỉ nhận TLS hai chiều (mTLS) — FR-12.3, FR-12.4, NFR-S1
#
#  Dùng:  bash tests/security/check_mqtt_tls.sh [host] [port]    (mặc định: localhost 8883)
#  VD:    bash tests/security/check_mqtt_tls.sh 192.168.1.100
#
#  6 phép thử: (1) mTLS đúng CA + tên host + cert client · (2) không cert client · (3) TLS 1.1 · (4) client không tin CA
#  nội bộ · (5) MQTT plaintext vào cổng TLS · (6) cert client do CA khác ký (CN giả iot-backend-commands).
#  Phép thử 1 chỉ bắt tay TLS, không gửi CONNECT — không chiếm phiên MQTT của backend.
#  Cần chứng chỉ do infra/pki/gen_mqtt_certs.sh sinh (ca.crt + clients/iot-backend-data.{crt,key}).
#  Yêu cầu: openssl, bash có /dev/tcp (Git Bash / Linux)
# =============================================================================
set -uo pipefail

HOST="${1:-localhost}"
PORT="${2:-8883}"
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
CERTS="${PKI_CERT_DIR:-$ROOT/infra/mosquitto/certs}"
CA="$CERTS/ca.crt"
CLIENT_CRT="$CERTS/clients/iot-backend-data.crt"
CLIENT_KEY="$CERTS/clients/iot-backend-data.key"

if [[ -t 1 && -z "${NO_COLOR:-}" ]]; then GREEN='\033[0;32m'; RED='\033[0;31m'; NC='\033[0m'; else GREEN=''; RED=''; NC=''; fi
PASS=0; FAIL=0
ok()  { echo -e "  ${GREEN}[PASS]${NC} $1"; PASS=$((PASS + 1)); }
bad() { echo -e "  ${RED}[FAIL]${NC} $1"; FAIL=$((FAIL + 1)); }

[[ -f "$CA" ]] || { echo "Không thấy $CA — chạy infra/pki/gen_mqtt_certs.sh trước"; exit 1; }
[[ -f "$CLIENT_CRT" && -f "$CLIENT_KEY" ]] || { echo "Không thấy chứng chỉ client backend — chạy lại infra/pki/gen_mqtt_certs.sh <IP LAN>"; exit 1; }

if [[ "$HOST" =~ ^[0-9.]+$ ]]; then
  VERIFY_NAME=(-verify_ip "$HOST")
else
  VERIFY_NAME=(-verify_hostname "$HOST" -servername "$HOST")
fi

tls() { timeout 10 openssl s_client -connect "$HOST:$PORT" -brief "$@" </dev/null 2>&1; }

echo "Broker MQTT: $HOST:$PORT"
echo

echo "1. mTLS: kiểm chứng cert broker + tên host, trình chứng chỉ client do CA nội bộ ký"
out="$(tls -CAfile "$CA" -verify_return_error "${VERIFY_NAME[@]}" -cert "$CLIENT_CRT" -key "$CLIENT_KEY")"
if grep -q "Verification: OK" <<<"$out" && ! grep -qiE "alert|error" <<<"$out"; then
  ok "$(grep -E '^Protocol version' <<<"$out") · $(grep -E '^Ciphersuite' <<<"$out")"
else
  bad "Handshake/verify thất bại:"; sed 's/^/         /' <<<"$out" | head -5
fi

echo "2. Không có chứng chỉ client → broker từ chối bắt tay (require_certificate)"
# TLS 1.3: lỗi thiếu chứng chỉ chỉ hiện khi đọc dữ liệu → gửi 1 gói CONNECT rồi xem có CONNACK (0x20) không
reply="$( (printf '\x10\x0c\x00\x04MQTT\x04\x02\x00\x3c\x00\x00'; sleep 2) | timeout 8 openssl s_client -connect "$HOST:$PORT" \
  -CAfile "$CA" -quiet 2>/dev/null | head -c 2 | od -An -tx1 | tr -d ' \n')"
if [[ "$reply" == "2002" || "$reply" == 20* ]]; then bad "Broker trả CONNACK cho client không có chứng chỉ"; else ok "Không có CONNACK"; fi

echo "3. Client cũ TLS 1.1 bị từ chối (broker: tls_version tlsv1.2)"
out="$(tls -tls1_1 -cipher 'DEFAULT:@SECLEVEL=0')"
if grep -q "CONNECTION ESTABLISHED" <<<"$out"; then bad "Broker vẫn chấp nhận TLS 1.1"; else ok "Bị từ chối"; fi

echo "4. Client không tin CA nội bộ không xác thực được broker"
out="$(tls -verify_return_error)"
if grep -q "Verification: OK" <<<"$out"; then bad "Cert broker được tin bởi CA hệ thống?"; else ok "Verify thất bại như mong đợi"; fi

echo "5. MQTT plaintext vào cổng TLS không nhận được CONNACK"
# Gói CONNECT MQTT 3.1.1 tối thiểu (client id rỗng, clean session, keepalive 60s)
reply="$(timeout 5 bash -c "exec 3<>/dev/tcp/$HOST/$PORT && printf '\x10\x0c\x00\x04MQTT\x04\x02\x00\x3c\x00\x00' >&3 && head -c 2 <&3 | od -An -tx1" 2>/dev/null | tr -d ' \n')"
if [[ "$reply" == "2002" ]]; then bad "Broker trả CONNACK cho kết nối không mã hoá"; else ok "Không có CONNACK"; fi

echo "6. Chứng chỉ client do CA KHÁC ký (kẻ tấn công tự tạo CA, CN = iot-backend-commands) → không có CONNACK"
# CN là danh tính có quyền ghi lệnh tới MỌI gateway (acl) — broker chỉ tin chứng chỉ do CA nội bộ ký nên CN tự đặt vô
# nghĩa. CA + chứng chỉ giả sinh trong thư mục tạm, xoá khi thoát. Không dùng -subj "/CN=…" (Git Bash đổi tham số "/…").
FAKE="$(mktemp -d)"
trap 'rm -rf "$FAKE"' EXIT
printf '[req]\ndistinguished_name = dn\nprompt = no\nx509_extensions = v3_ca\n[dn]\nCN = Attacker Fake CA\n[v3_ca]\nbasicConstraints = critical, CA:TRUE\nkeyUsage = critical, keyCertSign, cRLSign\n' > "$FAKE/ca.cnf"
printf '[req]\ndistinguished_name = dn\nprompt = no\n[dn]\nCN = iot-backend-commands\n[client_ext]\nbasicConstraints = critical, CA:FALSE\nkeyUsage = critical, digitalSignature\nextendedKeyUsage = clientAuth\n' > "$FAKE/client.cnf"
if openssl req -x509 -new -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 -nodes -days 1 -config "$FAKE/ca.cnf" \
     -keyout "$FAKE/ca.key" -out "$FAKE/ca.crt" >/dev/null 2>&1 &&
   openssl req -new -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 -nodes -config "$FAKE/client.cnf" \
     -keyout "$FAKE/client.key" -out "$FAKE/client.csr" >/dev/null 2>&1 &&
   openssl x509 -req -in "$FAKE/client.csr" -CA "$FAKE/ca.crt" -CAkey "$FAKE/ca.key" -set_serial 1 -days 1 \
     -extfile "$FAKE/client.cnf" -extensions client_ext -out "$FAKE/client.crt" >/dev/null 2>&1; then
  reply="$( (printf '\x10\x0c\x00\x04MQTT\x04\x02\x00\x3c\x00\x00'; sleep 2) | timeout 8 openssl s_client -connect "$HOST:$PORT" \
    -CAfile "$CA" -cert "$FAKE/client.crt" -key "$FAKE/client.key" -quiet 2>/dev/null | head -c 2 | od -An -tx1 | tr -d ' \n')"
  if [[ "$reply" == 20* ]]; then bad "Broker trả CONNACK cho chứng chỉ do CA lạ ký"; else ok "Không có CONNACK"; fi
else
  bad "Không tạo được chứng chỉ giả bằng openssl (kiểm openssl hỗ trợ khoá EC P-256)"
fi

echo
echo "Kết quả: $PASS đạt, $FAIL không đạt"
echo "Phân quyền topic (ACL), chiếm client id, chứng chỉ đã thu hồi: bash tests/security/check_mqtt_acl.sh <gateway_id> (xem đầu file)"
echo "Wireshark: lọc 'tcp.port == $PORT' — chỉ thấy 'TLSv1.2/1.3 Application Data', không đọc được topic/payload."
[[ $FAIL -eq 0 ]]
