#!/bin/bash
# profiles.txt → apps.yml (생성 파일, 직접 고치지 않는다). up.sh 가 profiles.txt 가 바뀌면 다시 부른다.
# - Native 앱: Distroless·scratch 실행 파일에 --spring.profiles.active=local, -Xmx
# - JVM 앱(versions.env 의 JVM_APPS, ADR-0053 OR-Tools): SPRING_PROFILES_ACTIVE·JAVA_TOOL_OPTIONS
# - netns 의 extra_hosts: 모든 앱 이름 → 127.0.0.1 (설정에 서비스 이름으로 적힌 주소용)
cd "$(dirname "$0")"; [ -f versions.env ] && . ./versions.env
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
  [ -n "$jvm" ] && env+=("SPRING_PROFILES_ACTIVE=local" "JAVA_TOOL_OPTIONS=-Xmx\${JVM_XMX:-512m}")
  case $app in
    payment-service) env+=("PMART_TOSS_SECRET_KEY=\${PMART_TOSS_SECRET_KEY:-}" "PMART_TOSS_CLIENT_KEY=\${PMART_TOSS_CLIENT_KEY:-}");;
    delivery-serviceability-service) env+=("PMART_KAKAO_REST_API_KEY=\${PMART_KAKAO_REST_API_KEY:-}");;
    auth-service) env+=("PMART_AUTH_CUSTOMER_GOOGLE_CLIENTIDS=\${PMART_AUTH_CUSTOMER_GOOGLE_CLIENTIDS:-}");;
  esac
  echo "  $app:"
  echo "    image: \${IMAGE_REGISTRY:-docker.io/heeji4445}/pmart-native-$app:\${IMAGE_TAG:?versions.env}"
  echo "    network_mode: service:netns"
  # employee-auth: Keycloak 토글 — up.sh 가 COMPOSE_PROFILES 에 keycloak 이 있으면 PMART_EMPLOYEE_AUTH_PROFILES=local,keycloak 을 넘긴다
  sp=local; [ $app = employee-auth-service ] && sp="\${PMART_EMPLOYEE_AUTH_PROFILES:-local}"
  [ -z "$jvm" ] && echo "    command: [\"--spring.profiles.active=$sp\", \"-Xmx\${APP_XMX:-256m}\"]"
  if [ ${#env[@]} -gt 0 ]; then echo "    environment:"; for e in "${env[@]}"; do echo "      - \"$e\""; done; fi
  [ "$profs" != "-" ] && echo "    profiles: [$(echo $profs | sed 's/ /, /g')]"
  # postgres·kafka 가 준비되기 전에 뜨면 Flyway 실패로 재시작 5번을 다 써 버린다(2026-11-28 checkout 실행). config-server 는 셸이 없어 healthcheck 를 못 둔다
  echo "    depends_on: { config-server: { condition: service_started }, postgres: { condition: service_healthy }, kafka: { condition: service_healthy } }"
  echo "    restart: on-failure:5"
done
} > apps.yml
