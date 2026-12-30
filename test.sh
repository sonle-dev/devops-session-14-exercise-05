#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/demo"
export MSYS_NO_PATHCONV=1
fail() { echo "FAIL: $1"; dc logs --no-log-prefix hop-thu | tail -20; exit 1; }
dc() { docker compose -p s14e5 "$@"; }
trap 'dc down -v -t 1 >/dev/null 2>&1' EXIT
G=http://127.0.0.1:3145
api() { curl -s -u admin:admin -H 'Content-Type: application/json' "$@"; }
n() { dc logs --no-log-prefix hop-thu 2>/dev/null | grep -c "TIN $1" || true; }
wait_n() { for i in $(seq 70); do [[ $(n "$1") -ge $2 ]] && return 0; sleep 1; done; return 1; }
dc up -d >/dev/null 2>&1 || fail "không khởi động được"
for i in $(seq 60); do api $G/api/health | grep -q '"ok"' && break; sleep 1; done

echo "== 1. Tạo cảnh báo trong Grafana qua API (như bấm trên giao diện)"
ok() { [[ $1 == 20* ]] || fail "$2 trả $1"; echo "$2: $1"; }
P=$G/api/v1/provisioning; H='X-Disable-Provenance: true'; c() { api -H "$H" -o /tmp/s14e5.out -w '%{http_code}' "$@"; }
ok "$(api -o /tmp/s14e5.out -w '%{http_code}' $G/api/datasources -d '{"name":"Prometheus","uid":"prom","type":"prometheus","access":"proxy","url":"http://prometheus:9090"}')" "data source"
ok "$(api -o /tmp/s14e5.out -w '%{http_code}' $G/api/folders -d '{"uid":"canh-bao","title":"Canh bao"}')" "thư mục"
ok "$(c $P/contact-points -d '{"name":"hop-thu","type":"webhook","settings":{"url":"http://hop-thu/grafana"}}')" "contact point"
ok "$(c -X PUT $P/policies -d '{"receiver":"hop-thu","group_by":["alertname"],"group_wait":"5s","group_interval":"10s","repeat_interval":"4h"}')" "policy"
ok "$(c $P/alert-rules -d '{"title":"GrafanaShopApiDown","ruleGroup":"shop","folderUID":"canh-bao","orgID":1,"condition":"C","for":"0s","noDataState":"OK","execErrState":"Error","data":[{"refId":"A","relativeTimeRange":{"from":60,"to":0},"datasourceUid":"prom","model":{"refId":"A","expr":"up{job=\"shop-api\"}","instant":true}},{"refId":"C","datasourceUid":"__expr__","model":{"refId":"C","type":"threshold","expression":"A","conditions":[{"evaluator":{"type":"lt","params":[1]}}]}}]}')" "luật"
ok "$(c -X PUT $P/folder/canh-bao/rule-groups/shop -d "$(api $P/folder/canh-bao/rule-groups/shop | sed 's/"interval":[0-9]*/"interval":10/')")" "chu kỳ 10 giây"
echo "Cụm Alertmanager:"; dc exec -T alertmanager-1 wget -qO- http://localhost:9093/api/v2/status | grep -oE '"(status|address)":"[^"]*"'

echo "== 2. shop-api chết, mọi thứ còn sống"
dc stop -t 1 shop-api >/dev/null 2>&1
wait_n "/alertmanager firing" 1 || fail "Alertmanager không gửi"; wait_n "/grafana firing" 1 || fail "Grafana không gửi"
sleep 8; dc logs --no-log-prefix hop-thu | grep TIN
echo "2 Alertmanager cùng nhận cảnh báo, số tin gửi ra: $(n '/alertmanager firing')"
[[ $(n '/alertmanager firing') == 1 ]] || fail "gửi trùng"
dc start shop-api >/dev/null 2>&1
wait_n "/alertmanager resolved" 1 || fail "AM resolved"; wait_n "/grafana resolved" 1 || fail "Grafana resolved"

sleep 20 # để cụm gửi xong tin của lần trước
echo "== 3. Grafana sập, thêm alertmanager-1 sập, rồi shop-api chết lần nữa"
dc kill grafana alertmanager-1 >/dev/null 2>&1; dc stop -t 1 shop-api >/dev/null 2>&1
wait_n "/alertmanager firing" 2 || fail "mất cảnh báo"
sleep 15
dc logs -t --no-log-prefix hop-thu | grep TIN
echo "Tin từ Alertmanager lần này: $(( $(n '/alertmanager firing') - 1 )), từ Grafana: $(( $(n '/grafana firing') - 1 ))"
[[ $(n '/grafana firing') == 1 ]] || fail "Grafana vẫn gửi?"

echo "== 4. Luật tạo trên giao diện nằm ở đâu?"
dc start grafana >/dev/null 2>&1; for i in $(seq 60); do api $G/api/health | grep -q '"ok"' && break; sleep 1; done
echo "Grafana sống lại: $(api $P/alert-rules | grep -o '"title":"[^"]*"')"
echo "Trong thư mục dự án (Git): $(grep -rl GrafanaShopApiDown . || echo 'không có')"
dc rm -sfv grafana >/dev/null 2>&1; dc up -d grafana >/dev/null 2>&1; for i in $(seq 60); do api $G/api/health | grep -q '"ok"' && break; sleep 1; done
echo "Tạo lại container, không giữ volume: $(api $P/alert-rules)"
echo "== PASS"
