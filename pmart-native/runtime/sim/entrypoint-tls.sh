#!/bin/sh
# 시뮬레이터 컨테이너 시작(이미지의 /entrypoint.sh 대신 — 2026-12-03 사용자 "https 적용"). 이미지·시뮬레이터 코드는 그대로.
# SIM_PORT(밖) → socat **TLS**(Let's Encrypt 인증서 /etc/pmart-tls — 백오피스·게이트웨이와 같은 것) → 127.0.0.1:SIM_INNER_PORT(vite).
# socat 이 받아 넘기므로 vite 는 요청을 127.0.0.1(이 PC)로 본다(원래 이미지와 같음). 인증서가 없으면 예전처럼 HTTP.
set -eu
: "${SIM_PORT:?}" "${SIM_INNER_PORT:?}"
T=/etc/pmart-tls
npx vite --host 127.0.0.1 --port "$SIM_INNER_PORT" --strictPort &
VITE=$!
if [ -s "$T/cert.pem" ] && [ -s "$T/key.pem" ]; then
  socat "OPENSSL-LISTEN:${SIM_PORT},fork,reuseaddr,bind=0.0.0.0,cert=$T/cert.pem,key=$T/key.pem,verify=0" "TCP:127.0.0.1:${SIM_INNER_PORT}" &
  echo "[sim-tls] https :${SIM_PORT}"
else
  socat "TCP-LISTEN:${SIM_PORT},fork,reuseaddr,bind=0.0.0.0" "TCP:127.0.0.1:${SIM_INNER_PORT}" &
  echo "[sim-tls] 인증서 없음 — http :${SIM_PORT}"
fi
SOCAT=$!
trap 'kill $VITE $SOCAT 2>/dev/null' TERM INT
while kill -0 $VITE 2>/dev/null && kill -0 $SOCAT 2>/dev/null; do sleep 2; done
kill $VITE $SOCAT 2>/dev/null || true
exit 1
