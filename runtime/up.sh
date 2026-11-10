#!/bin/bash
# 사용: COMPOSE_PROFILES=checkout ./up.sh up -d   (compose 인자 그대로 전달)
# 키를 .secrets 에서 읽어 이 프로세스 환경변수로만 넘긴다(파일·화면에 남기지 않음)
cd "$(dirname "$0")"; S="${SECRETS_DIR:-../../pmart-backend/deploy/lan/.secrets}"   # 키 폴더(기본: pmart-native-check 옆의 pmart-backend)
rd() { [ -f "$S/$1" ] && tr -d '\r\n' < "$S/$1"; }
export PMART_TOSS_SECRET_KEY="$(rd toss-secret-key)" PMART_TOSS_CLIENT_KEY="$(rd toss-client-key)" PMART_KAKAO_REST_API_KEY="$(rd kakao-rest-api-key)"
export PMART_AUTH_CUSTOMER_GOOGLE_CLIENTIDS="$(grep -oE "client-ids: *'[^']+'" pmart-config/auth-service-lan.yml | sed -E "s/client-ids: *'([^']+)'/\1/")"
exec docker compose -f infra.yml -f apps.yml "$@"
