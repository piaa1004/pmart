#!/bin/bash
# profiles.txt → apps.yml. IMAGE_TAG=native(기본)|jvm
cd "$(dirname "$0")"; TAG=${IMAGE_TAG:-native}
{
echo "# 생성 파일(gen-apps.sh). 키는 \${변수}로만 — 값은 up.sh 가 실행 시 .secrets 에서 주입"
echo "name: pmart-native"
echo "services:"
grep -vE '^\s*(#|$)' profiles.txt | while read app profs; do
  env=()
  [ "$TAG" = jvm ] && env+=("SPRING_PROFILES_ACTIVE=local" "JAVA_TOOL_OPTIONS=-Xmx\${APP_XMX:-256m}")
  case $app in
    payment-service) env+=("PMART_TOSS_SECRET_KEY=\${PMART_TOSS_SECRET_KEY:-}" "PMART_TOSS_CLIENT_KEY=\${PMART_TOSS_CLIENT_KEY:-}");;
    delivery-serviceability-service) env+=("PMART_KAKAO_REST_API_KEY=\${PMART_KAKAO_REST_API_KEY:-}");;
    auth-service) env+=("PMART_AUTH_CUSTOMER_GOOGLE_CLIENTIDS=\${PMART_AUTH_CUSTOMER_GOOGLE_CLIENTIDS:-}");;
  esac
  echo "  $app:"
  echo "    image: pmn/$app:$TAG"
  echo "    network_mode: service:netns"
  # eureka-server 네이티브는 실행 시 java.home 이 필요(Jersey 가 HijrahChronology 를 건드림)
  jh=""; [ "$app" = eureka-server ] && jh=", \"-Djava.home=/tmp\""
  [ "$TAG" = native ] && echo "    command: [\"--spring.profiles.active=local\", \"-Xmx\${APP_XMX:-256m}\"$jh]"
  if [ ${#env[@]} -gt 0 ]; then echo "    environment:"; for e in "${env[@]}"; do echo "      - \"$e\""; done; fi
  [ "$profs" != "-" ] && echo "    profiles: [$(echo $profs | sed 's/ /, /g')]"
  echo "    depends_on: [config-server]"
  echo "    restart: on-failure:5"
done
} > apps.yml
