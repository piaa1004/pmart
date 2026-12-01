#!/bin/bash
# profiles.txt → apps.yml (생성 파일, 직접 고치지 않는다). up.sh 가 profiles.txt 가 바뀌면 다시 부른다.
# - Native 앱: Distroless·scratch 실행 파일에 --spring.profiles.active=local, -Xmx
# - JVM 앱(versions.env 의 JVM_APPS, ADR-0053 OR-Tools): SPRING_PROFILES_ACTIVE·JAVA_TOOL_OPTIONS
# - netns 의 extra_hosts: 모든 앱 이름 → 127.0.0.1 (설정에 서비스 이름으로 적힌 주소용)
cd "$(dirname "$0")"; [ -f versions.env ] && . ./versions.env
# 이미지 태그는 앱마다 images.env(2026-11-28 "B") — 다시 빌드한 앱만 새 태그
tag() { awk -F= -v a="$1" '$1==a{print $2}' images.env; }
# 태그가 없는 앱(아직 빌드 전 — 새로 넣은 앱)은 경고만 하고 apps.yml 에서 뺀다(2026-11-30 — mail-provisioner 첫 빌드가 막혔다)
for a in $(grep -vE '^\s*(#|$)' profiles.txt | awk '{print $1}'); do [ -n "$(tag $a)" ] || echo "images.env 에 $a 태그가 없다 — 빌드 전이라 apps.yml 에서 뺀다" >&2; done
APPS=$(grep -vE '^\s*(#|$)' profiles.txt | awk '{print $1}' | while read a; do [ -n "$(tag $a)" ] && echo $a; done)
{
echo "# 생성 파일(gen-apps.sh) — profiles.txt 를 고친다. 키는 \${변수}로만(값은 .env·up.sh)"
echo "name: pmart-home"
echo "services:"
echo "  netns:"
echo "    extra_hosts:"
for a in $APPS config-server; do echo "      - \"$a:127.0.0.1\""; done
grep -vE '^\s*(#|$)' profiles.txt | while read app profs; do
  [ -n "$(tag $app)" ] || continue
  jvm=""; case " ${JVM_APPS:-} " in *" $app "*) jvm=1;; esac
  env=()
  [ -n "$jvm" ] && env+=("SPRING_PROFILES_ACTIVE=local,home" "JAVA_TOOL_OPTIONS=-Xmx\${JVM_XMX:-512m}")
  # 비밀 키는 여기 두지 않는다 — Vault → config-server(vault-local.sh). 환경변수로 주면 Vault 값보다 우선한다. 여기는 비밀이 아닌 값만
  case $app in
    payment-service) env+=("PMART_PAYMENT_TEST_AUTO=\${PMART_PAYMENT_TEST_AUTO:-true}");;
    auth-service) env+=("PMART_AUTH_CUSTOMER_GOOGLE_CLIENTIDS=\${PMART_AUTH_CUSTOMER_GOOGLE_CLIENTIDS:-}" "PMART_DEV_CUSTOMER_ACCOUNTS=\${PMART_DEV_CUSTOMER_ACCOUNTS:-}");;
    rider-service) env+=("PMART_RIDER_PHONE_REQUIRED=\${PMART_RIDER_PHONE_REQUIRED:-false}");;
  esac
  echo "  $app:"
  echo "    image: \${IMAGE_REGISTRY:-docker.io/heeji4445}/pmart-native-$app:$(tag $app)"
  echo "    network_mode: service:netns"
  # employee-auth: Keycloak 토글 — up.sh 가 COMPOSE_PROFILES 에 keycloak 이 있으면 PMART_EMPLOYEE_AUTH_PROFILES=local,keycloak 을 넘긴다
  # 모든 앱: local + home(config-home/<앱>-home.yml — LAN 기능·운영 규칙, 2026-11-28)
  sp=local,home; [ $app = employee-auth-service ] && sp="\${PMART_EMPLOYEE_AUTH_PROFILES:-local,home}"
  # 힙 상한: 기본 256m(APP_XMX). 앱별 예외(2026-11-30) — product-content 는 상품 일괄 등록 zip(최대 300MB)을 받아 이미지를 줄이다
  # 256m 에서 OutOfMemoryError(seed-v2 1of4, 277MB). 상한일 뿐 평소에는 그만큼 쓰지 않는다. 바꾸려면 PMART_CONTENT_XMX
  xmx="\${APP_XMX:-256m}"; [ $app = product-content-service ] && xmx="\${PMART_CONTENT_XMX:-1g}"
  [ -z "$jvm" ] && echo "    command: [\"--spring.profiles.active=$sp\", \"-Xmx$xmx\"]"
  if [ ${#env[@]} -gt 0 ]; then echo "    environment:"; for e in "${env[@]}"; do echo "      - \"$e\""; done; fi
  [ "$profs" != "-" ] && echo "    profiles: [$(echo $profs | sed 's/ /, /g')]"
  # postgres·kafka 가 준비되기 전에 뜨면 Flyway 실패로 재시작 5번을 다 써 버린다(2026-11-28 checkout 실행). config-server 는 셸이 없어 healthcheck 를 못 둔다
  echo "    depends_on: { config-server: { condition: service_started }, postgres: { condition: service_healthy }, kafka: { condition: service_healthy } }"
  echo "    restart: on-failure:5"
  # mail-provisioner: 메일 서버 설정 볼륨의 계정 파일을 쓴다 — 파일 주인이 root 라 root 로(LAN render.sh 와 같음). docker.sock 은 붙이지 않는다
  [ $app = mail-provisioner ] && { echo "    user: \"0:0\""; echo "    volumes: [\"mail-config:/tmp/docker-mailserver\"]"; }
done
} > apps.yml
# 묶음별 compose 파일(compose.<묶음>.yml, 2026-12-01 사용자 "묶음별 파일 여러 개") — apps.yml 이 바뀌면 같이
./gen-compose.sh >/dev/null || echo "gen-compose.sh 실패 — compose.<묶음>.yml 이 옛것일 수 있다" >&2
