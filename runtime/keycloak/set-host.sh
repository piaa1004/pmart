#!/bin/bash
# Keycloak realm pmart-staff 의 브라우저 주소를 지금 PMART_PUBLIC_HOST 로 맞춘다(2026-12-03 — IP → DuckDNS 도메인 전환).
# realm 은 처음 한 번만 import 된다(--import-realm 은 있는 realm 을 덮지 않는다 — 직원 계정이 이미 들어 있어 다시 import 하지 않는다).
# 그래서 주소가 바뀌면 이 스크립트로 employee-auth-service 클라이언트의 redirect·로그아웃 주소만 고친다. KC_HOSTNAME(토큰 iss)은 compose 가 .env 로 넣는다.
# 사용(VM): runtime/keycloak/set-host.sh        (keycloak 컨테이너가 떠 있어야 한다. 관리자 계정은 infra.yml 의 로컬 고정값)
set -eu
RT="$(cd "$(dirname "$0")/.." && pwd)"
H="${PMART_PUBLIC_HOST:-$(sed -n -E 's/^PMART_PUBLIC_HOST=([^[:space:]#]*).*/\1/p' "$RT/.env" | tail -1)}"
[ -n "$H" ] || { echo "PMART_PUBLIC_HOST 가 없다(runtime/.env)" >&2; exit 1; }
C="${PMART_KEYCLOAK_CONTAINER:-pmart-home-keycloak-1}"
kc() { docker exec "$C" /opt/keycloak/bin/kcadm.sh "$@"; }
kc config credentials --server http://localhost:8180 --realm master --user admin --password pmart-local >/dev/null
id="$(kc get clients -r pmart-staff -q clientId=employee-auth-service --fields id --format csv --noquotes | head -1 | tr -d '\r')"
[ -n "$id" ] || { echo "employee-auth-service 클라이언트를 못 찾았다" >&2; exit 1; }
logout="https://$H/login##https://$H:8444/login##https://$H:8445/login##https://$H:8446/login##https://$H:8447/login"   # realm json 과 같은 목록
kc update "clients/$id" -r pmart-staff \
  -s "redirectUris=[\"https://$H:8443/api/v1/employee-auth/logins/callback\"]" \
  -s "attributes.\"post.logout.redirect.uris\"=$logout"
echo "Keycloak pmart-staff/employee-auth-service → $H"
kc get "clients/$id" -r pmart-staff --fields redirectUris | tr -d '\n ' ; echo
