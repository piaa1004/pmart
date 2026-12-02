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
case "${1:-}" in
  issue) issue;;
  show) openssl x509 -in "$S/cert.pem" -noout -subject -enddate -ext subjectAltName;;
  *) echo "사용: $0 issue|show" >&2; exit 2;;
esac
