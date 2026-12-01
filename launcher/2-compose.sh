#!/usr/bin/env bash
# [켤 때마다 — docker compose 파일로] 묶음 하나를 runtime/compose.<묶음>.yml 로 띄운다(2026-12-01 사용자 "launcher/ 에 docker-compose 쓰는 것도").
# 2-up.sh 와 결과는 같다(같은 설정 — gen-compose.sh 가 up.sh 방식 config 와 차이 0 으로 만든다). 다른 점: 묶음은 하나만, 끄기 옵션(PMART_OFF) 없음.
# 사용: ./2-compose.sh <묶음>          켜기. 다른 묶음 앱은 내려간다(--remove-orphans, 데이터는 볼륨에 남음)
#       ./2-compose.sh down [묶음]     끄기(데이터 유지). 묶음을 안 주면 all 파일로 전부
# 묶음: setup shop checkout delivery mfc cdc backoffice search ai mail all   — 여러 묶음을 함께는 ./2-up.sh shop,mfc
. "$(dirname "$0")/_common.sh"
cd "$RT"
if [ "${1:-}" = down ]; then exec docker compose -f "compose.${2:-all}.yml" down --remove-orphans; fi   # 다른 묶음 파일로 띄운 앱도 같이 내린다
b="${1:-}"
[ -n "$b" ] || { sed -n '2,6p' "$0"; exit 1; }
case "$b" in *,*) echo "묶음은 하나만 — 여러 개는 ./2-up.sh $b"; exit 1;; esac
[ -f "compose.$b.yml" ] || { echo "없는 묶음: $b (ls $RT/compose.*.yml)"; exit 1; }
no_build_running
# 1) Vault 켜기·풀기·키 폴더로 비밀 채우기 — compose 만으로는 못 한다. compose 파일 태그는 커밋된(Docker Hub 에 올린) 판 — 자동으로 바뀌지 않는다
SECRETS_DIR="$KEYS" COMPOSE_PROFILES= ./up.sh up -d vault || exit 1
# 2) 묶음 파일로 기동(파일 안에 인프라 + 앱이 다 있다)
docker compose -f "compose.$b.yml" up -d --remove-orphans || exit 1
echo "앱이 뜨기를 기다린다(최대 2분)…"
for i in $(seq 1 40); do ./check-apps.sh 2>/dev/null | grep -qv ' UP ' || break; sleep 3; done
./check-apps.sh
echo "게이트웨이 http://localhost:18080 · Keycloak http://localhost:18180   끄기: ./2-compose.sh down $b"
