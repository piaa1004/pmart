#!/bin/bash
# VM 전용 HTTPS 사설 CA(2026-12-02 사용자 "공개 IP + HTTPS"). 백엔드 deploy/lan/tls/tls.sh 의 openssl 방식을 옮김 — LAN CA 와 섞지 않는다.
# VM 에서 돌린다(openssl 은 Ubuntu 기본). 결과는 저장소 밖 PMART_TLS_DIR(기본 <pmart-native 의 부모>/.pmart-tls = VM ~/pmart/.pmart-tls):
#   ca/pmart-vm-root-ca.key   루트 CA 개인키(비밀, 10년 — 지우면 모든 PC 에 CA 를 다시 넣어야 한다)
#   ca/pmart-vm-root-ca.crt   루트 CA 인증서(공개값 — PC 의 "신뢰할 수 있는 루트"에 넣는다: ops/trust-ca.ps1)
#   server/cert.pem·key.pem·ca.crt   서버 인증서(1년, SAN = IP:PMART_PUBLIC_HOST + localhost) — infra.yml 이 /etc/pmart-tls 로 붙인다
#     (nginx 443·8444~8447·8090, 게이트웨이 8443, Grafana 3000, Kibana 5601)
# 사용: runtime/tls/tls.sh issue      CA 가 없으면 만들고 서버 인증서를 (다시) 발급한다. IP 는 runtime/.env 의 PMART_PUBLIC_HOST
#       runtime/tls/tls.sh show       만료일·SAN 보기
# 발급 뒤 인증서를 쓰는 컨테이너를 다시 띄운다(web·api-gateway·grafana·kibana).
#
# [공인 인증서 — 2026-12-03 사용자 2번: 임시 IP + DuckDNS + Let's Encrypt] PMART_PUBLIC_HOST 가 도메인(<이름>.duckdns.org)일 때:
#       runtime/tls/tls.sh public     Let's Encrypt(무료 공인 CA — 브라우저·폰이 이미 믿는다, 기기에 CA 설치 불필요)로 발급해 server/ 에 넣는다
#                                     도메인 확인 = DNS-01(DuckDNS TXT, 토큰 = 키 폴더 duckdns-token) → 방화벽을 열지 않는다. acme.sh 컨테이너로(VM 에 설치 안 함)
#       runtime/tls/tls.sh renew      만료 30일 안이면 갱신(ddns.sh install 의 systemd 타이머가 하루 한 번) — 바뀌면 쓰는 컨테이너를 다시 시작
#   acme.sh 상태·계정(갱신용 DuckDNS 토큰 포함)은 $D/acme(700). 사설 CA 파일(ca/)은 그대로 둔다(돌아갈 때 issue)
set -eu
cd "$(dirname "$0")/.."
D="${PMART_TLS_DIR:-$(cd ../.. && pwd)/.pmart-tls}"
CA_KEY="$D/ca/pmart-vm-root-ca.key"; CA_CRT="$D/ca/pmart-vm-root-ca.crt"; S="$D/server"
host() { local h="${PMART_PUBLIC_HOST:-}"; [ -n "$h" ] || h="$( [ -f .env ] && sed -n -E 's/^PMART_PUBLIC_HOST=([^[:space:]#]*).*/\1/p' .env | tail -1 )"; [ -n "$h" ] || { echo "PMART_PUBLIC_HOST 가 없다(runtime/.env)" >&2; exit 1; }; echo "$h"; }
ensure_ca() {
  mkdir -p "$D/ca" "$S"; chmod 700 "$D" "$D/ca"
  if [ -f "$CA_KEY" ]; then [ -f "$CA_CRT" ] || { echo "CA 인증서가 없다: $CA_CRT" >&2; exit 1; }; return 0; fi
  (umask 077; openssl genpkey -algorithm RSA -pkeyopt rsa_keygen_bits:3072 -out "$CA_KEY" 2>/dev/null)
  openssl req -x509 -new -key "$CA_KEY" -sha256 -days 3650 \
    -subj "/O=PMart VM Dev/CN=PMart VM Dev Root CA $(date +%Y)" \
    -addext "basicConstraints=critical,CA:TRUE,pathlen:0" -addext "keyUsage=critical,keyCertSign,cRLSign" -addext "subjectKeyIdentifier=hash" \
    -out "$CA_CRT"
  echo "루트 CA 만듦: $CA_CRT"
}
issue() {
  local ip; ip="$(host)"; ensure_ca
  local sans="IP:$ip,DNS:localhost,IP:127.0.0.1" t; t="$(mktemp -d)"
  (umask 077; openssl genpkey -algorithm RSA -pkeyopt rsa_keygen_bits:2048 -out "$S/key.pem" 2>/dev/null)
  openssl req -new -key "$S/key.pem" -subj "/O=PMart VM Dev/CN=$ip" -out "$t/csr"
  printf 'basicConstraints=critical,CA:FALSE\nkeyUsage=critical,digitalSignature,keyEncipherment\nextendedKeyUsage=serverAuth\nsubjectAltName=%s\nauthorityKeyIdentifier=keyid\nsubjectKeyIdentifier=hash\n' "$sans" > "$t/ext"
  openssl x509 -req -in "$t/csr" -CA "$CA_CRT" -CAkey "$CA_KEY" -CAcreateserial -CAserial "$D/ca/serial" -days 365 -sha256 -extfile "$t/ext" -out "$S/cert.pem" 2>/dev/null
  rm -rf "$t"; cp "$CA_CRT" "$S/ca.crt"
  # 컨테이너 사용자(nginx·grafana 472·kibana 1000·앱 nonroot)가 읽게 — 서버 키는 이 VM 안에서만 쓰는 개발용
  chmod 755 "$S"; chmod 644 "$S/cert.pem" "$S/ca.crt" "$S/key.pem"
  openssl verify -CAfile "$CA_CRT" "$S/cert.pem" >/dev/null
  echo "서버 인증서: $S/cert.pem  SAN=$sans  만료=$(openssl x509 -in "$S/cert.pem" -noout -enddate | cut -d= -f2)"
  echo "PC 에 CA 넣기: ops/trust-ca.ps1 (ops/run-vm.sh ca 가 CA 인증서를 PC 로 받아 온다)"
}
ACME_IMG="${PMART_ACME_IMAGE:-neilpang/acme.sh:latest}"
acme() { mkdir -p "$D/acme"; chmod 700 "$D/acme"
  docker run --rm -v "$D/acme:/acme.sh" -v "$S:/out" -e DuckDNS_Token "$ACME_IMG" "$@"; }
users() { for c in web api-gateway grafana kibana sim-mfc sim-rider sim-cdc; do docker ps -q --filter "name=^pmart-home-$c-1$"; done; }
install_cert() { local fq="$1"
  acme --install-cert -d "$fq" --ecc --fullchain-file /out/cert.pem --key-file /out/key.pem --ca-file /out/ca.crt >/dev/null
  # 컨테이너 사용자(nginx·grafana 472·kibana 1000·앱 nonroot)가 읽게 — issue 와 같은 규칙
  docker run --rm -v "$S:/out" busybox:1.37 chmod 644 /out/cert.pem /out/key.pem /out/ca.crt; }
public() {
  local fq; fq="$(host)"; case "$fq" in *.duckdns.org) ;; *) echo "PMART_PUBLIC_HOST 가 DuckDNS 도메인이 아니다: $fq" >&2; exit 1;; esac
  local K="${PMART_KEYS_DIR:-$(cd ../.. && pwd)/pmart-keys}"; [ -s "$K/duckdns-token" ] || { echo "토큰 파일 없음: $K/duckdns-token" >&2; exit 1; }
  mkdir -p "$S"; [ -f "$S/cert.pem" ] && ! [ -f "$S/private-ca-backup/cert.pem" ] && { mkdir -p "$S/private-ca-backup"; cp -p "$S"/cert.pem "$S"/key.pem "$S"/ca.crt "$S/private-ca-backup/" 2>/dev/null || true; }
  # 토큰은 환경변수로만(명령 인자·화면에 내지 않는다). acme.sh 가 갱신용으로 $D/acme/account.conf 에 저장한다
  # acme.sh 는 이미 유효한 인증서면 2 로 끝난다(다시 받지 않음) — 그때는 설치만
  local rc=0
  DuckDNS_Token="$(tr -d '\r\n ' < "$K/duckdns-token")" acme --issue --server letsencrypt --dns dns_duckdns -d "$fq" --keylength ec-256 --dnssleep 90 || rc=$?
  case $rc in 0) ;; 2) echo "(이미 유효한 인증서 — 다시 받지 않음)";; *) echo "발급 실패(acme.sh $rc)" >&2; exit $rc;; esac
  install_cert "$fq"
  echo "공인 인증서: $S/cert.pem  $(openssl x509 -in "$S/cert.pem" -noout -issuer -enddate | tr '\n' ' ')"
  [ -n "$(users)" ] && docker restart $(users) >/dev/null && echo "다시 시작: web·api-gateway·grafana·kibana(떠 있던 것)"; true
}
renew() {
  local fq; fq="$(host)"; case "$fq" in *.duckdns.org) ;; *) echo "도메인이 아니다($fq) — 갱신할 공인 인증서 없음"; exit 0;; esac
  [ -d "$D/acme" ] || { echo "아직 public 으로 발급하지 않았다"; exit 0; }
  local before; before="$(sha256sum "$S/cert.pem" 2>/dev/null | cut -c1-16)"
  acme --cron >/dev/null || true
  install_cert "$fq"
  if [ "$(sha256sum "$S/cert.pem" | cut -c1-16)" != "$before" ]; then
    echo "갱신됨 — $(openssl x509 -in "$S/cert.pem" -noout -enddate)"; [ -n "$(users)" ] && docker restart $(users) >/dev/null; true
  else echo "갱신 필요 없음 — $(openssl x509 -in "$S/cert.pem" -noout -enddate)"; fi
}
case "${1:-}" in
  issue) issue;;
  public) public;;
  renew) renew;;
  show) openssl x509 -in "$S/cert.pem" -noout -subject -enddate -ext subjectAltName;;
  *) echo "사용: $0 issue|show|public|renew" >&2; exit 2;;
esac
