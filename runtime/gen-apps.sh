#!/bin/bash
# profiles.txt → apps.yml (생성 파일, 직접 고치지 않는다). up.sh 가 profiles.txt 가 바뀌면 다시 부른다.
# - Native 앱: Distroless·scratch 실행 파일에 --spring.profiles.active=local, -Xmx
# - JVM 앱(versions.env 의 JVM_APPS, ADR-0053 OR-Tools): SPRING_PROFILES_ACTIVE·JAVA_TOOL_OPTIONS
# - netns 의 extra_hosts: 모든 앱 이름 → 127.0.0.1 (설정에 서비스 이름으로 적힌 주소용)
cd "$(dirname "$0")"; [ -f versions.env ] && . ./versions.env
# 이미지 태그는 앱마다 images.env(2026-11-28 "B") — 다시 빌드한 앱만 새 태그
tag() { awk -F= -v a="$1" '$1==a{print $2}' images.env; }
for a in $(grep -vE '^\s*(#|$)' profiles.txt | awk '{print $1}'); do [ -n "$(tag $a)" ] || { echo "images.env 에 $a 태그가 없다" >&2; exit 1; }; done
APPS=$(grep -vE '^\s*(#|$)' profiles.txt | awk '{print $1}')
{
echo "# 생성 파일(gen-apps.sh) — profiles.txt 를 고친다. 키는 \${변수}로만(값은 .env·up.sh)"
echo "name: pmart-home"
echo "services:"
echo "  netns:"
echo "    extra_hosts:"
for a in $APPS config-server; do echo "      - \"$a:127.0.0.1\""; done
grep -vE '^\s*(#|$)' profiles.txt | while read app profs; do
  jvm=""; case " ${JVM_APPS:-} " in *" $app "*) jvm=1;; esac
  env=()
  [ -n "$jvm" ] && env+=("SPRING_PROFILES_ACTIVE=local,home" "JAVA_TOOL_OPTIONS=-Xmx\${JVM_XMX:-512m}")
  case $app in
    payment-service) env+=("PMART_TOSS_SECRET_KEY=\${PMART_TOSS_SECRET_KEY:-}" "PMART_TOSS_CLIENT_KEY=\${PMART_TOSS_CLIENT_KEY:-}" "PMART_PAYMENT_TEST_AUTO=\${PMART_PAYMENT_TEST_AUTO:-true}");;
    delivery-serviceability-service) env+=("PMART_KAKAO_REST_API_KEY=\${PMART_KAKAO_REST_API_KEY:-}");;
    auth-service) env+=("PMART_AUTH_CUSTOMER_GOOGLE_CLIENTIDS=\${PMART_AUTH_CUSTOMER_GOOGLE_CLIENTIDS:-}" "PMART_KAKAO_ADMIN_KEY=\${PMART_KAKAO_ADMIN_KEY:-}" "PMART_DEV_CUSTOMER_ACCOUNTS=\${PMART_DEV_CUSTOMER_ACCOUNTS:-}");;
    # home 프로필(config-home/<앱>-home.yml)이 읽는 키 — 비면 그 기능만 꺼진다(2026-11-28)
    rider-auth-service) env+=("PMART_KAKAO_RIDER_ADMIN_KEY=\${PMART_KAKAO_RIDER_ADMIN_KEY:-}");;
    customer-service) env+=("PMART_OCTOMO_API_KEY=\${PMART_OCTOMO_API_KEY:-}");;
    rider-service) env+=("PMART_OCTOMO_API_KEY=\${PMART_OCTOMO_API_KEY:-}" "PMART_RIDER_PHONE_REQUIRED=\${PMART_RIDER_PHONE_REQUIRED:-false}" "PMART_RIDER_LICENSE_HASH_KEY=\${PMART_RIDER_LICENSE_HASH_KEY:-pmart-local-home-rider-license-hash-key}");;
    delivery-tracking-service) env+=("PMART_KAKAO_MOBILITY_REST_API_KEY=\${PMART_KAKAO_MOBILITY_REST_API_KEY:-}");;
    notification-service) env+=("PMART_FCM_SERVICE_ACCOUNT_JSON=\${PMART_FCM_SERVICE_ACCOUNT_JSON:-}");;
    search-service) env+=("PMART_SEARCH_SEARCHER_HASH_KEY=\${PMART_SEARCH_SEARCHER_HASH_KEY:-pmart-local-home-searcher-hash-key}");;
    employee-auth-service) env+=("PMART_EMPLOYEE_AUTH_CSRF_KEY=\${PMART_EMPLOYEE_AUTH_CSRF_KEY:-pmart-local-home-employee-auth-csrf-key-32b}");;
  esac
  echo "  $app:"
  echo "    image: \${IMAGE_REGISTRY:-docker.io/heeji4445}/pmart-native-$app:$(tag $app)"
  echo "    network_mode: service:netns"
  # employee-auth: Keycloak 토글 — up.sh 가 COMPOSE_PROFILES 에 keycloak 이 있으면 PMART_EMPLOYEE_AUTH_PROFILES=local,keycloak 을 넘긴다
  # 모든 앱: local + home(config-home/<앱>-home.yml — LAN 기능·운영 규칙, 2026-11-28)
  sp=local,home; [ $app = employee-auth-service ] && sp="\${PMART_EMPLOYEE_AUTH_PROFILES:-local,home}"
  [ -z "$jvm" ] && echo "    command: [\"--spring.profiles.active=$sp\", \"-Xmx\${APP_XMX:-256m}\"]"
  if [ ${#env[@]} -gt 0 ]; then echo "    environment:"; for e in "${env[@]}"; do echo "      - \"$e\""; done; fi
  [ "$profs" != "-" ] && echo "    profiles: [$(echo $profs | sed 's/ /, /g')]"
  # postgres·kafka 가 준비되기 전에 뜨면 Flyway 실패로 재시작 5번을 다 써 버린다(2026-11-28 checkout 실행). config-server 는 셸이 없어 healthcheck 를 못 둔다
  echo "    depends_on: { config-server: { condition: service_started }, postgres: { condition: service_healthy }, kafka: { condition: service_healthy } }"
  echo "    restart: on-failure:5"
done
} > apps.yml
