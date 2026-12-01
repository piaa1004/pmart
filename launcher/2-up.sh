#!/usr/bin/env bash
# [켤 때마다] 인프라 + 고른 앱 묶음을 띄운다. 처음이면 Vault init 이 저절로 되고, 매번 키 폴더로 Vault 를 다시 채운다.
# 사용: ./2-up.sh <묶음>     예) ./2-up.sh backoffice     ./2-up.sh setup,backoffice     ./2-up.sh checkout
# 묶음: setup shop checkout delivery mfc cdc backoffice search ai mail all  (묶음마다 뜨는 앱 — pmart-native/docs/compose-profiles.md §3)
. "$(dirname "$0")/_common.sh"
[ -n "${1:-}" ] || { sed -n '2,4p' "$0"; exit 1; }
no_build_running
cd "$RT" && SECRETS_DIR="$KEYS" COMPOSE_PROFILES="$1" ./up.sh up -d || exit 1
echo "앱이 뜨기를 기다린다(최대 2분)…"
for i in $(seq 1 40); do ./check-apps.sh 2>/dev/null | grep -qv ' UP ' || break; sleep 3; done
./check-apps.sh
echo "게이트웨이 http://localhost:18080 · Keycloak http://localhost:18180"
