#!/bin/bash
# docker compose 래퍼. 사용: COMPOSE_PROFILES=checkout ./up.sh up -d   (compose 인자를 그대로 넘긴다)
# - versions.env(고정 버전)의 IMAGE_REGISTRY·IMAGE_TAG 로 이미지를 고른다
# - 외부 키는 runtime/.env(Git 제외, .env.example 참고) 또는 SECRETS_DIR(키 파일 폴더)에서 읽어 이 프로세스 환경변수로만 넘긴다(화면·파일에 남기지 않음)
set -eu
cd "$(dirname "$0")"
[ -f versions.env ] || { echo "versions.env 없음 — 저장소를 최신으로 받는다"; exit 1; }
set -a; . ./versions.env; set +a
export IMAGE_REGISTRY=${IMAGE_REGISTRY:-docker.io/heeji4445}
[ -d pmart-config ] || { echo "pmart-config 없음 — ./fetch-config.sh 먼저"; exit 1; }
[ -f apps.yml ] && [ apps.yml -nt profiles.txt ] && [ apps.yml -nt versions.env ] || ./gen-apps.sh
if [ -n "${SECRETS_DIR:-}" ]; then   # 키 파일 폴더(예: LAN 빌드 PC 의 deploy/lan/.secrets) — 값 끝의 CR/LF 제거
  rd() { [ -f "$SECRETS_DIR/$1" ] && tr -d '\r\n' < "$SECRETS_DIR/$1" || true; }
  export PMART_TOSS_SECRET_KEY="$(rd toss-secret-key)" PMART_TOSS_CLIENT_KEY="$(rd toss-client-key)" PMART_KAKAO_REST_API_KEY="$(rd kakao-rest-api-key)"
fi
# 구글 로그인 client id 는 공개값 — 설정 저장소 lan 파일에서 읽는다(없으면 비워 둔다: 구글 로그인만 안 됨)
if [ -z "${PMART_AUTH_CUSTOMER_GOOGLE_CLIENTIDS:-}" ] && [ -f pmart-config/auth-service-lan.yml ]; then
  export PMART_AUTH_CUSTOMER_GOOGLE_CLIENTIDS="$(grep -oE "client-ids: *'[^']+'" pmart-config/auth-service-lan.yml | sed -E "s/client-ids: *'([^']+)'/\1/" || true)"
fi
exec docker compose -f infra.yml -f apps.yml "$@"
