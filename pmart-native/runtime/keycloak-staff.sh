#!/bin/bash
# Keycloak 토글을 켠 뒤 시험 직원 계정을 employee-auth 에 만든다(한 번, 다시 해도 역할·센터만 바뀐다).
# realm 의 시험 직원(staff1·staff2@pmart.com / pmart-local)은 Keycloak 에만 있다. 로그인하면 employee-auth 가 pmart_operator_id 로
# 계정을 찾으므로, dev-tokens(local 전용)로 같은 운영자 ID 의 ACTIVE 계정을 먼저 만든다. hr 계정 발급은 메일 서버가 없어 로컬에서는 못 쓴다.
# 사용: ./keycloak-staff.sh [운영자ID] [역할,역할] [센터,센터]     기본: HOME-STAFF-1 MD (센터 없음)
#       예) ./keycloak-staff.sh HOME-STAFF-2 MFC_MANAGER MFC-GANGNAM
# 역할은 employee-auth 설정 pmart.employee-auth.roles 안에서만(runtime/pmart-config/employee-auth-service.yml)
set -eu
OP=${1:-HOME-STAFF-1}; ROLES=${2:-MD}; CENTERS=${3:-}
j() { [ -z "$1" ] && echo "[]" || echo "[\"$(echo "$1" | sed 's/,/","/g')\"]"; }
body="{\"operatorId\":\"$OP\",\"roles\":$(j "$ROLES"),\"centers\":$(j "$CENTERS")}"
# scratch 이미지에는 셸이 없어 같은 netns 의 postgres 컨테이너에서 부른다(내부 경로는 게이트웨이를 거치지 않는다)
out=$(docker exec pmart-home-postgres-1 wget -qO- -T 10 \
  --header "Content-Type: application/json" --header "Idempotency-Key: $(date +%s%N)" \
  --header "X-Source-System: pmart-native-home" --header "X-Device-Id: keycloak-staff" \
  --post-data "$body" http://localhost:8511/api/v1/internal/dev-tokens) || { echo "실패 — employee-auth 가 떠 있는지(mfc·cdc·backoffice·ai profile), 역할 이름이 맞는지 본다"; exit 1; }
echo "$out" | grep -q '"accessToken"' && echo "계정 준비: $OP 역할 $ROLES 센터 ${CENTERS:-없음} — 이제 Keycloak 로그인(staff 사용자의 pmart_operator_id 가 $OP)으로 들어갈 수 있다" || { echo "$out"; exit 1; }
