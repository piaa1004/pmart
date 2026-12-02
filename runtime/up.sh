#!/bin/bash
# docker compose 래퍼. 사용: COMPOSE_PROFILES=checkout ./up.sh up -d   (compose 인자를 그대로 넘긴다). 앱 묶음만 바꾸기: ./switch.sh <묶음>
# - 이미지 태그는 앱마다 images.env(gen-apps.sh 가 apps.yml 에), 설정 커밋은 versions.env
# - 외부 키는 runtime/.env(Git 제외, .env.example 참고) 또는 SECRETS_DIR(키 파일 폴더)가 원본 — `up` 때 compose 의 vault-setup 이 Vault 에 다시 채운다
set -eu
cd "$(dirname "$0")"
[ -f versions.env ] || { echo "versions.env 없음 — 저장소를 최신으로 받는다"; exit 1; }
set -a; . ./versions.env; set +a
# 이미지 계정: 셸 환경변수 → runtime/.env 의 IMAGE_REGISTRY= → 기본값. 위에서 export 하면 compose 가 .env 를 안 보므로 여기서 읽는다
# (2026-12-02 노트북 seo: .env 에 piaa73 을 적었는데 heeji4445 로 받으려다 not found)
if [ -z "${IMAGE_REGISTRY:-}" ] && [ -f .env ]; then
  IMAGE_REGISTRY="$(sed -n -E 's/^IMAGE_REGISTRY=([^[:space:]#]*).*/\1/p' .env | tail -1)"
fi
export IMAGE_REGISTRY=${IMAGE_REGISTRY:-docker.io/heeji4445}
[ -d pmart-config ] || { echo "pmart-config 없음 — ./fetch-config.sh 먼저"; exit 1; }
[ -f apps.yml ] && [ apps.yml -nt profiles.txt ] && [ apps.yml -nt versions.env ] && [ apps.yml -nt images.env ] && [ apps.yml -nt gen-apps.sh ] || ./gen-apps.sh || exit 1
# 이미지 태그는 앱마다 images.env — config-server 는 infra.yml 에 있어 여기서 넘긴다
export CONFIG_SERVER_TAG="$(awk -F= '$1=="config-server"{print $2}' images.env)"
# 시뮬레이터 컨테이너 태그(sim-* profile, 2026-12-01) — images.env 의 sim-<이름>(scripts/sim-build.sh)
export SIM_MFC_TAG="$(awk -F= '$1=="sim-mfc"{print $2}' images.env)" SIM_CDC_TAG="$(awk -F= '$1=="sim-cdc"{print $2}' images.env)" SIM_RIDER_TAG="$(awk -F= '$1=="sim-rider"{print $2}' images.env)"
# 백오피스 웹 컨테이너 태그(web profile, 2026-12-01) — images.env 의 web(scripts/web-build.sh)
export WEB_TAG="$(awk -F= '$1=="web"{print $2}' images.env)"
# SECRETS_DIR 는 셸 환경변수 또는 runtime/.env 의 한 줄(compose 는 .env 를 ${…} 채우기에만 쓰고 이 셸은 .env 를 읽지 않는다 — 2026-11-28 PC 6)
if [ -z "${SECRETS_DIR:-}" ] && [ -f .env ]; then
  SECRETS_DIR="$(sed -n -E 's/^SECRETS_DIR=([^[:space:]#]*).*/\1/p' .env | tail -1)"
fi
# 외부 키는 앱에 환경변수로 주지 않는다 — vault-setup(compose) 이 Vault 에 넣고 config-server 가 내려준다(2026-11-30)
export SECRETS_DIR="${SECRETS_DIR:-}"
# 구글 로그인 client id 는 공개값 — 설정 저장소 lan 파일에서 읽는다(없으면 비워 둔다: 구글 로그인만 안 됨)
if [ -z "${PMART_AUTH_CUSTOMER_GOOGLE_CLIENTIDS:-}" ] && [ -f pmart-config/auth-service-lan.yml ]; then
  export PMART_AUTH_CUSTOMER_GOOGLE_CLIENTIDS="$(grep -oE "client-ids: *'[^']+'" pmart-config/auth-service-lan.yml | sed -E "s/client-ids: *'([^']+)'/\1/" || true)"
fi
# 인프라는 기본으로 다 켠다(2026-11-29 사용자) — COMPOSE_PROFILES 는 앱 묶음만 고르면 된다.
# 끄기: PMART_OFF=es,keycloak,zipkin,pgvector (셸 환경변수 또는 runtime/.env). 고른 묶음이 꼭 쓰는 것은 끄라고 해도 켠다
# (search·shop·checkout·delivery·ai → es, ai → pgvector. 인프라 이름을 COMPOSE_PROFILES 에 직접 적거나 all 을 고른 경우도 켠다)
if [ -z "${PMART_OFF+x}" ] && [ -f .env ]; then PMART_OFF="$(sed -n -E 's/^PMART_OFF=([^[:space:]#]*).*/\1/p' .env | tail -1)"; fi
PMART_OFF="${PMART_OFF:-}"
for n in ${PMART_OFF//,/ }; do
  case $n in es|keycloak|zipkin|pgvector) ;; *) echo "PMART_OFF: 모르는 이름 '$n' (es keycloak zipkin pgvector)" >&2; exit 1;; esac
done
selected=",${COMPOSE_PROFILES:-},"
has() { local p; for p in "$@"; do case "$selected" in *",$p,"*) return 0;; esac; done; return 1; }
off() { case ",$PMART_OFF," in *",$1,"*) return 0;; esac; return 1; }
add() { COMPOSE_PROFILES="${COMPOSE_PROFILES:+$COMPOSE_PROFILES,}$1"; }
es_on=; kc_on=; stop=()
# 상품 검색·주문 목록이 hybrid-query(ES) 로 간다(2026-12-01) — shop·checkout·delivery·ai 도 es 를 끄라고 해도 켠다
if ! off es || has es search shop checkout delivery ai all; then es_on=1; add es; else stop+=(es-init elasticsearch); fi
if ! off keycloak || has keycloak all; then kc_on=1; add keycloak; else stop+=(keycloak); fi
if ! off zipkin || has zipkin observability all; then add zipkin; else stop+=(zipkin); fi
if ! off pgvector || has pgvector ai all; then add pgvector; else stop+=(ai-postgres); fi
# logstash(검색 색인)는 product-content 가 뜨는 묶음에서만 — 꺼져 있는 동안 사건은 Kafka 에 남아 다음에 따라잡는다
if has indexer search all || { [ -n "$es_on" ] && has setup shop checkout delivery; }; then add indexer; else stop+=(logstash); fi
# employee-auth: Keycloak 이 켜지면 Spring 프로필 keycloak(설정 config-home/employee-auth-service-keycloak.yml). 끄면 브라우저 로그인은 CONFIG_REQUIRED, dev-tokens 는 된다
export PMART_EMPLOYEE_AUTH_PROFILES=local,home${kc_on:+,keycloak}
# down 은 고른 묶음과 상관없이 전부 내린다
if [ "${1:-}" = down ]; then COMPOSE_PROFILES=all; fi
export COMPOSE_PROFILES
# 끈 profile 의 컨테이너는 compose 가 내리지 않는다 → up 일 때 멈춘다(데이터는 볼륨에 남는다)
if [ "${1:-}" = up ]; then for s in ${stop[@]+"${stop[@]}"}; do docker stop "pmart-home-$s-1" >/dev/null 2>&1 || true; done; fi
# Vault 준비(처음 init·풀기·비밀 채우기)는 compose 안의 vault-keys·vault-setup 이 한다(2026-12-01 — config-server 가 끝나기를 기다린다)
exec docker compose -f infra.yml -f apps.yml "$@"
