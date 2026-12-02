#!/usr/bin/env bash
# [필요할 때] 백오피스 웹 5개를 컨테이너로(빌드한 화면 + nginx, 2026-12-01 사용자 "웹도 컨테이너로" — docs/web-containers.md)
# 사용:  ./7-web.sh up       켜기 → backoffice http://localhost:5173 · hr 5174 · mfc 5175 · rider 5176 · cdc 5177
#        ./7-web.sh down     끄기
#        ./7-web.sh status   켜져 있는지
# 먼저: ./2-up.sh <묶음>(화면이 부를 서비스 — backoffice·mfc·cdc·delivery 등). 웹만 켜면 화면은 열리지만 API 가 비어 있다.
# pmart-clients 의 npm run dev:local(같은 포트 5173~5177)과는 동시에 못 쓴다 — 하나만.
. "$(dirname "$0")/_common.sh"
cd "$RT"
case "${1:-}" in
  up)
    grep -q "^web=" images.env || { echo "웹 이미지 태그가 없다(images.env 의 web) — 빌드 PC 에서 scripts/web-build.sh"; exit 1; }
    [ "$(curl -s -o /dev/null -m 3 -w '%{http_code}' http://localhost:18080/ 2>/dev/null)" != 000 ] || echo "[경고] 게이트웨이(18080)가 응답하지 않는다 — 먼저 ./2-up.sh <묶음>"
    SECRETS_DIR="$KEYS" COMPOSE_PROFILES=web ./up.sh up -d web || exit 1
    echo "백오피스 http://localhost:5173 · hr 5174 · mfc 5175 · rider 5176 · cdc 5177   끄기: ./7-web.sh down";;
  down) COMPOSE_PROFILES=web ./up.sh rm -sf web;;
  status) docker ps -a --filter "name=^pmart-home-web-1$" --format '웹 {{.Status}}' | grep . || echo "웹 꺼짐";;
  *) sed -n '2,7p' "$0"; exit 1;;
esac
