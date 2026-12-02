#!/bin/bash
# 빌드 PC 전용: 백엔드·pmart-config 커밋을 고정하고, 실행에 필요한 파일을 그 커밋에서 runtime/ 으로 가져온다.
# 원본 저장소는 읽기만 한다(git rev-parse·show·ls-tree·archive). 커밋하지 않은 원본 변경은 들어가지 않는다.
# 사용: scripts/sync-runtime.sh          (.env 의 BACKEND_DIR·BACKEND_REF·CONFIG_DIR·CONFIG_REF, 기본 HEAD)
# 결과: runtime/versions.env(다음 빌드가 쓸 백엔드·config 커밋, 커밋한다 — 이미지 태그는 앱마다 runtime/images.env), runtime/init·connectors·es-indices·logstash·vault·keycloak·api-docs(커밋), runtime/pmart-config(Git 제외)
set -euo pipefail
. "$(dirname "$0")/common.sh"
B=${BACKEND_DIR:?".env 에 BACKEND_DIR(백엔드 clone 경로)를 적는다"}
CFG=${CONFIG_DIR:-$B/deploy/lan/.config-repo}
BSHA=$(git -C "$B" rev-parse "${BACKEND_REF:-HEAD}^{commit}")
CSHA=$(git -C "$CFG" rev-parse "${CONFIG_REF:-HEAD}^{commit}")
show() { git -C "$B" show "$BSHA:$1"; }
R="$W/runtime"

# 1) 실행에 쓰는 백엔드 파일(그 커밋 그대로)
mkdir -p "$R/init" "$R/connectors" "$R/es-indices" "$R/logstash"
show deploy/local/init-db.sql                          > "$R/init/init-db.sql"
show deploy/local/ai-assistant/init-customer-db.sql    > "$R/init/init-customer-db.sql"
show deploy/local/connector-registrar.sh               > "$R/connector-registrar.sh"
show deploy/local/connectors/outbox-connector.template.json > "$R/connectors/outbox-connector.template.json"
show services/search-service/src/main/logstash/search-index.conf > "$R/logstash/search-index.conf"
rm -f "$R/es-indices/"*.json
for p in $(git -C "$B" ls-tree --name-only "$BSHA" services/search-service/src/main/resources/elasticsearch/ | grep '\.json$'); do
  show "$p" > "$R/es-indices/$(basename "$p")"
done

# 1-1) 직원 로그인 Keycloak: LAN realm → VM realm(scripts/home-realm.py — 콜백·로그아웃 주소 = ${PMART_PUBLIC_HOST} 자리), 로그인 화면 테마는 그대로
rm -rf "$R/keycloak"; mkdir -p "$R/keycloak/import"
show deploy/lan/keycloak/pmart-staff-realm.json | tr -d '\r' | python3 "$W/scripts/home-realm.py" > "$R/keycloak/import/pmart-staff-realm.json"
for p in $(git -C "$B" ls-tree -r --name-only "$BSHA" deploy/lan/keycloak/themes/); do
  f="$R/keycloak/${p#deploy/lan/keycloak/}"; mkdir -p "$(dirname "$f")"; show "$p" > "$f"
done

# 1-2) 로컬 Vault: 서버 설정·자동 unseal entrypoint·config-server 읽기 정책(백엔드 deploy/vault 그대로)
rm -rf "$R/vault"; mkdir -p "$R/vault/config" "$R/vault/policies"
for p in entrypoint-unseal.sh config/vault.hcl config/listener-local.hcl policies/config-server-read.hcl; do
  show "deploy/vault/$p" > "$R/vault/$p"
done


# 1-3) API 문서(Swagger UI, web 컨테이너 https://<IP>:8090 — LAN render.sh 의 api-docs 와 같은 방식): 계약 명세 + servers 를 게이트웨이 절대 주소로.
#      IP 자리 __PMART_PUBLIC_HOST__ 는 nginx 가 내줄 때 접속 호스트로 바꾼다(webs/pmart/host.conf)
rm -rf "$R/api-docs"; mkdir -p "$R/api-docs"; urls=""
for p in $(git -C "$B" ls-tree --name-only "$BSHA" contracts/openapi/ | grep '\.yaml$'); do
  b="$(basename "$p")"
  show "$p" | sed -E "s#^(  - url: )(/[^ ]*)#\1https://__PMART_PUBLIC_HOST__:8443\2#" > "$R/api-docs/$b"
  case "$b" in _*|redocly.yaml) continue ;; esac
  urls+="${urls:+,}{\"url\":\"/specs/$b\",\"name\":\"${b%.yaml}\"}"
done
printf '{"urls":[%s],"urls.primaryName":"api-gateway","deepLinking":true,"persistAuthorization":true,"displayRequestDuration":true}\n' "$urls" > "$R/api-docs/swagger-config.json"

# 2) ADR-0053: OR-Tools 의존 서비스 = JVM (판정은 의존성)
JVM=""
for d in $(git -C "$B" ls-tree -d --name-only "$BSHA" services/ platform-services/); do
  show "$d/build.gradle.kts" 2>/dev/null | grep -q 'ortools' && JVM="$JVM $(basename "$d")"
done
JVM=${JVM# }

# 3) profiles.txt 에 빠진 앱이 있는지(새 서비스가 생기면 여기서 알린다)
missing=""
for d in $(git -C "$B" ls-tree -d --name-only "$BSHA" services/ platform-services/); do
  a=$(basename "$d"); is_skipped "$a" && continue; [ "$a" = config-server ] && continue
  grep -qE "^$a\b" "$R/profiles.txt" || missing="$missing $a"
done

# 4) 고정 버전
cat > "$R/versions.env" <<EOF
# scripts/sync-runtime.sh 가 만든다 — 직접 고치지 않는다. 팀원 PC 는 이 값으로 이미지를 받고 pmart-config 를 맞춘다.
BACKEND_SHA=$BSHA
CONFIG_SHA=$CSHA
JVM_APPS="$JVM"
EOF

# 5) pmart-config 사본(그 커밋, Git 제외 — private 저장소라 이 저장소에 넣지 않는다)
rm -rf "$R/pmart-config"; mkdir -p "$R/pmart-config"
git -C "$CFG" archive "$CSHA" | tar -x -C "$R/pmart-config"

echo "backend $(git -C "$B" log --oneline -1 "$BSHA")"
echo "config  $(git -C "$CFG" log --oneline -1 "$CSHA")"
echo "JVM: $JVM — 다시 빌드할 앱 보기: PLAN=1 scripts/build-all.sh"
[ -n "$(git -C "$B" status --porcelain)" ] && echo "참고: 원본 백엔드에 커밋하지 않은 변경이 있다 — 고정 커밋에는 들어가지 않는다"
[ -z "$missing" ] || echo "경고: runtime/profiles.txt 에 없는 앱:$missing"
