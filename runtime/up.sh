#!/bin/bash
# docker compose 래퍼(VM). 사용: COMPOSE_PROFILES=checkout ./up.sh up -d   (compose 인자를 그대로 넘긴다). 앱 묶음만 바꾸기: ./switch.sh <묶음>
# - 이미지 태그는 앱마다 images.env(gen-apps.sh 가 apps.yml 에), 설정 커밋은 versions.env
# - 인프라(DB·Kafka·Vault·Keycloak·ES·감시·로그)는 늘 켠다(42GB). COMPOSE_PROFILES 는 앱 묶음(+ web·sim-*)만 고른다
# - 외부 키는 runtime/.env(Git 제외, .env.example 참고) 또는 SECRETS_DIR(키 파일 폴더)가 원본 — `up` 때 compose 의 vault-setup 이 Vault 에 다시 채운다
set -eu
cd "$(dirname "$0")"
[ -f versions.env ] || { echo "versions.env 없음 — 저장소를 최신으로 받는다"; exit 1; }
set -a; . ./versions.env; set +a
envval() { [ -f .env ] && sed -n -E "s/^$1=([^[:space:]#]*).*/\1/p" .env | tail -1; }
[ -n "${PMART_PUBLIC_HOST:-}" ] || [ -n "$(envval PMART_PUBLIC_HOST)" ] || { echo "runtime/.env 에 PMART_PUBLIC_HOST=<VM 고정 IP> 가 없다(docs/vm-setup.md)"; exit 1; }
[ -d pmart-config ] || { echo "pmart-config 없음 — ./fetch-config.sh 먼저"; exit 1; }
[ -f apps.yml ] && [ apps.yml -nt profiles.txt ] && [ apps.yml -nt versions.env ] && [ apps.yml -nt images.env ] && [ apps.yml -nt gen-apps.sh ] || ./gen-apps.sh || exit 1
tagof() { awk -F= -v k="$1" '$1==k{print $2}' images.env; }
export CONFIG_SERVER_TAG="$(tagof config-server)" WEB_TAG="$(tagof web)" SIM_MFC_TAG="$(tagof sim-mfc)" SIM_CDC_TAG="$(tagof sim-cdc)" SIM_RIDER_TAG="$(tagof sim-rider)"
# 구글 로그인 client id 는 공개값 — 설정 저장소 lan 파일에서 읽는다(없으면 비워 둔다: 구글 로그인만 안 됨)
# 2026-12-03 앱별 GCP 프로젝트 — runtime/.env 의 값이 먼저(셸 변수 → .env → lan 파일 순)
[ -n "${PMART_AUTH_CUSTOMER_GOOGLE_CLIENTIDS:-}" ] || export PMART_AUTH_CUSTOMER_GOOGLE_CLIENTIDS="$(envval PMART_AUTH_CUSTOMER_GOOGLE_CLIENTIDS)"
if [ -z "${PMART_AUTH_CUSTOMER_GOOGLE_CLIENTIDS:-}" ] && [ -f pmart-config/auth-service-lan.yml ]; then
  export PMART_AUTH_CUSTOMER_GOOGLE_CLIENTIDS="$(grep -oE "client-ids: *'[^']+'" pmart-config/auth-service-lan.yml | sed -E "s/client-ids: *'([^']+)'/\1/" || true)"
fi
selected=",${COMPOSE_PROFILES:-},"
has() { local p; for p in "$@"; do case "$selected" in *",$p,"*) return 0;; esac; done; return 1; }
# logstash(검색 색인)는 product-content 가 뜨는 묶음에서만 — 꺼져 있는 동안 사건은 Kafka 에 남아 다음에 따라잡는다
if has indexer search all setup shop checkout delivery; then COMPOSE_PROFILES="${COMPOSE_PROFILES:+$COMPOSE_PROFILES,}indexer"; stop=(); else stop=(logstash); fi
# down 은 고른 묶음과 상관없이 전부 내린다
if [ "${1:-}" = down ]; then COMPOSE_PROFILES=all,web,sim-mfc,sim-cdc,sim-rider; fi
export COMPOSE_PROFILES
if [ "${1:-}" = up ]; then for s in ${stop[@]+"${stop[@]}"}; do docker stop "pmart-home-$s-1" >/dev/null 2>&1 || true; done; fi
exec docker compose -f infra.yml -f apps.yml "$@"
