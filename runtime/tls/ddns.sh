#!/bin/bash
# VM 공개 주소 = DuckDNS 도메인(2026-12-03 사용자 "고정 IP 쓰지마" → 임시 IP + DuckDNS + Let's Encrypt, 2번).
# VM 을 켤 때마다 임시 공개 IP 가 바뀐다 → 이 스크립트가 DuckDNS 에 "지금 이 VM 의 IP" 를 알린다(DuckDNS 는 요청을 보낸 IP 를 기록, TTL 60초).
# 값: runtime/.env 의 PMART_DUCKDNS_DOMAIN(서브도메인만, 예 pmart-seo), 토큰 = 키 폴더 duckdns-token(비밀 — 화면·명령 인자·로그에 내지 않는다)
# 사용(VM):  runtime/tls/ddns.sh update     지금 IP 로 갱신(부팅·5분마다 — install 이 systemd 에 건다)
#            runtime/tls/ddns.sh wait       도메인이 지금 IP 를 가리킬 때까지 기다림(최대 3분)
#            runtime/tls/ddns.sh install    systemd: 부팅 때 + 5분마다 update, 하루 한 번 인증서 갱신(tls.sh renew) — sudo
#            runtime/tls/ddns.sh status     도메인·지금 IP·DNS 결과
set -eu
RT="$(cd "$(dirname "$0")/.." && pwd)"; PROJ="$(cd "$RT/../.." && pwd)"
KEYS="${PMART_KEYS_DIR:-$PROJ/pmart-keys}"
envval() { [ -f "$RT/.env" ] && sed -n -E "s/^$1=([^[:space:]#]*).*/\1/p" "$RT/.env" | tail -1; }
SUB="${PMART_DUCKDNS_DOMAIN:-$(envval PMART_DUCKDNS_DOMAIN)}"; SUB="${SUB%.duckdns.org}"
[ -n "$SUB" ] || { echo "runtime/.env 에 PMART_DUCKDNS_DOMAIN(예: pmart-seo) 이 없다" >&2; exit 1; }
FQDN="$SUB.duckdns.org"
token() { [ -s "$KEYS/duckdns-token" ] || { echo "토큰 파일 없음: $KEYS/duckdns-token" >&2; exit 1; }; tr -d '\r\n ' < "$KEYS/duckdns-token"; }
myip() { curl -fsS -m 10 https://checkip.amazonaws.com | tr -d '\r\n '; }
resolved() { getent ahostsv4 "$FQDN" 2>/dev/null | awk 'NR==1{print $1}'; }
# 공개 DNS 에 직접 묻는다(VM 의 캐시를 거치지 않게) — dig 가 없으면 getent
public_dns() { if command -v dig >/dev/null; then dig +short @1.1.1.1 "$FQDN" A | tail -1; else resolved; fi; }
# 도메인이 가리킬 주소(2026-12-04 사용자 Tailscale "시작해"): runtime/.env 의 PMART_DDNS_TARGET=tailscale 이면 이 VM 의 Tailscale 주소(100.x)
#   → 도메인은 Tailscale 에 붙은 내 기기(노트북·폰)에서만 열린다(장소가 바뀌어도 방화벽을 안 고친다). 없거나 public 이면 예전처럼 공개 IP.
#   인증서는 DNS-01(TXT)이라 주소와 상관없이 갱신된다. Tailscale 주소가 아직 없으면 이번만 공개 IP 로.
MODE="${PMART_DDNS_TARGET:-$(envval PMART_DDNS_TARGET)}"
target() { local t=""; [ "$MODE" = tailscale ] && t="$(tailscale ip -4 2>/dev/null | head -1)"
  if [ -n "$t" ]; then echo "$t"; else [ "$MODE" = tailscale ] && echo "[경고] Tailscale 주소 없음 — 공개 IP 로" >&2; myip; fi; }

case "${1:-}" in
  update)
    # 토큰은 명령 인자에 두지 않는다 — curl 설정을 표준입력으로(ps 에 안 보이게)
    ip="$(target)"
    r="$(printf 'url = "https://www.duckdns.org/update?domains=%s&token=%s&ip=%s"\n' "$SUB" "$(token)" "$ip" | curl -fsS -m 20 -K -)" || { echo "DuckDNS 호출 실패" >&2; exit 1; }
    [ "$r" = OK ] && echo "DuckDNS $FQDN → $ip${MODE:+ ($MODE)}" || { echo "DuckDNS 거절(KO) — 도메인 이름·토큰 확인" >&2; exit 1; };;
  wait)
    ip="$(target)"; for i in $(seq 1 36); do [ "$(public_dns)" = "$ip" ] && { echo "$FQDN = $ip (DNS 반영됨)"; exit 0; }; sleep 5; done
    echo "3분 안에 반영 안 됨: DNS $(public_dns) / 지금 $ip — ddns.sh update 를 다시" >&2; exit 1;;
  status) echo "도메인 $FQDN · 방식 ${MODE:-public} · 가리킬 주소 $(target) · 공개 IP $(myip) ·공개 DNS $(public_dns) · 이 VM 의 조회 $(resolved)";;
  install)
    u="$(id -un)"; me="$(cd "$(dirname "$0")" && pwd)"
    sudo tee /etc/systemd/system/pmart-ddns.service >/dev/null <<EOF
[Unit]
Description=PMart DuckDNS update ($FQDN)
Wants=network-online.target
After=network-online.target
[Service]
Type=oneshot
User=$u
ExecStart=$me/ddns.sh update
EOF
    sudo tee /etc/systemd/system/pmart-ddns.timer >/dev/null <<EOF
[Unit]
Description=PMart DuckDNS update at boot and every 5 minutes
[Timer]
OnBootSec=20s
OnUnitActiveSec=5min
[Install]
WantedBy=timers.target
EOF
    sudo tee /etc/systemd/system/pmart-tls-renew.service >/dev/null <<EOF
[Unit]
Description=PMart Let's Encrypt renew ($FQDN)
Wants=network-online.target
After=network-online.target docker.service
[Service]
Type=oneshot
User=$u
ExecStart=$me/tls.sh renew
EOF
    sudo tee /etc/systemd/system/pmart-tls-renew.timer >/dev/null <<EOF
[Unit]
Description=PMart Let's Encrypt renew check (boot + daily)
[Timer]
OnBootSec=5min
OnUnitActiveSec=1d
Persistent=true
[Install]
WantedBy=timers.target
EOF
    sudo systemctl daemon-reload && sudo systemctl enable --now pmart-ddns.timer pmart-tls-renew.timer
    systemctl list-timers 'pmart-*' --no-pager;;
  *) sed -n '2,9p' "$0"; exit 1;;
esac
