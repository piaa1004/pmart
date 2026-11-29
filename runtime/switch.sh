#!/bin/bash
# 인프라는 둔 채 앱 묶음만 바꾼다(2026-11-29). 사용: ./switch.sh shop   ./switch.sh mfc,search
set -eu
cd "$(dirname "$0")"
[ $# -eq 1 ] || { echo "사용: ./switch.sh <묶음[,묶음]>"; exit 2; }
apps="$(grep -vE '^\s*(#|$)' profiles.txt | awk '{print $1}')"
# 오타면 앱이 다 내려가므로 profiles.txt 에 있는 이름만 받는다
known=" $(grep -vE '^\s*(#|$)' profiles.txt | awk '{for(i=2;i<=NF;i++) if($i!="-") print $i}' | sort -u | tr '\n' ' ')"
for p in ${1//,/ }; do
  case "$known" in *" $p "*) ;; *) echo "모르는 묶음 '$p' — 있는 것:$known" >&2; exit 2;; esac
done
want="$(COMPOSE_PROFILES=$1 ./up.sh config --services | tr -d '\r')"
# 색인(logstash)이 없는 묶음으로 갈 때는 product-content 보다 먼저 멈춘다
grep -qx logstash <<<"$want" || docker stop pmart-home-logstash-1 >/dev/null 2>&1 || true
# 새 묶음에 없는 앱 컨테이너를 먼저 지워 메모리를 비운다(앱 컨테이너에는 남길 상태가 없다)
for a in $apps; do
  if ! grep -qx "$a" <<<"$want"; then docker rm -f "pmart-home-$a-1" >/dev/null 2>&1 || true; fi
done
COMPOSE_PROFILES=$1 ./up.sh up -d
